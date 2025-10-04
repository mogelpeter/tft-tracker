defmodule Tft_tracker.Monitoring.MetricsCollector do
  @moduledoc """
  Metrics collection and monitoring for TFT Tracker.
  Tracks system performance, API calls, and worker health.
  """

  use GenServer
  require Logger
  alias Tft_tracker.Logging.StructuredLogger

  defstruct [
    api_calls: %{},
    worker_counts: %{},
    error_counts: %{},
    performance_metrics: %{},
    system_health: %{},
    start_time: nil
  ]

  # Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Record an API call metric.
  """
  def record_api_call(api_name, endpoint, duration_ms, status) do
    GenServer.cast(__MODULE__, {:api_call, api_name, endpoint, duration_ms, status})
  end

  @doc """
  Record worker lifecycle event.
  """
  def record_worker_event(worker_type, event, puuid \\ nil) do
    GenServer.cast(__MODULE__, {:worker_event, worker_type, event, puuid})
  end

  @doc """
  Record an error.
  """
  def record_error(error_type, module, context \\ %{}) do
    GenServer.cast(__MODULE__, {:error, error_type, module, context})
  end

  @doc """
  Record performance metric.
  """
  def record_performance(operation, duration_ms, context \\ %{}) do
    GenServer.cast(__MODULE__, {:performance, operation, duration_ms, context})
  end

  @doc """
  Get current metrics summary.
  """
  def get_metrics() do
    GenServer.call(__MODULE__, :get_metrics)
  end

  @doc """
  Get health status.
  """
  def get_health() do
    GenServer.call(__MODULE__, :get_health)
  end

  # GenServer Implementation

  @impl true
  def init(_opts) do
    # Schedule periodic health checks
    Process.send_after(self(), :health_check, 30_000)  # 30 seconds
    Process.send_after(self(), :log_metrics, 300_000)  # 5 minutes

    state = %__MODULE__{
      start_time: System.system_time(:second)
    }

    StructuredLogger.log(:info, "MetricsCollector started", %{module: __MODULE__})
    {:ok, state}
  end

  @impl true
  def handle_cast({:api_call, api_name, endpoint, duration_ms, status}, state) do
    key = {api_name, endpoint}

    api_stats = Map.get(state.api_calls, key, %{
      total_calls: 0,
      success_calls: 0,
      error_calls: 0,
      total_duration: 0,
      avg_duration: 0,
      min_duration: nil,
      max_duration: 0,
      last_call: nil
    })

    updated_stats = %{
      total_calls: api_stats.total_calls + 1,
      success_calls: api_stats.success_calls + (if status == :success, do: 1, else: 0),
      error_calls: api_stats.error_calls + (if status == :error, do: 1, else: 0),
      total_duration: api_stats.total_duration + duration_ms,
      avg_duration: (api_stats.total_duration + duration_ms) / (api_stats.total_calls + 1),
      min_duration: min(api_stats.min_duration || duration_ms, duration_ms),
      max_duration: max(api_stats.max_duration, duration_ms),
      last_call: System.system_time(:second)
    }

    new_api_calls = Map.put(state.api_calls, key, updated_stats)
    {:noreply, %{state | api_calls: new_api_calls}}
  end

  @impl true
  def handle_cast({:worker_event, worker_type, event, puuid}, state) do
    current_count = Map.get(state.worker_counts, worker_type, 0)

    new_count = case event do
      :started -> current_count + 1
      :stopped -> max(0, current_count - 1)
      :crashed -> max(0, current_count - 1)
      _ -> current_count
    end

    new_worker_counts = Map.put(state.worker_counts, worker_type, new_count)

    StructuredLogger.log_worker_event(event, "Worker #{worker_type} #{event}", %{
      worker_type: worker_type,
      puuid: puuid
    }, [current_count: new_count])

    {:noreply, %{state | worker_counts: new_worker_counts}}
  end

  @impl true
  def handle_cast({:error, error_type, module, context}, state) do
    key = {error_type, module}
    current_count = Map.get(state.error_counts, key, 0)
    new_error_counts = Map.put(state.error_counts, key, current_count + 1)

    StructuredLogger.log(:warning, "Error recorded", Map.merge(context, %{
      error_type: error_type,
      module: module,
      total_count: current_count + 1
    }))

    {:noreply, %{state | error_counts: new_error_counts}}
  end

  @impl true
  def handle_cast({:performance, operation, duration_ms, _context}, state) do
    perf_stats = Map.get(state.performance_metrics, operation, %{
      count: 0,
      total_duration: 0,
      avg_duration: 0,
      min_duration: nil,
      max_duration: 0
    })

    updated_stats = %{
      count: perf_stats.count + 1,
      total_duration: perf_stats.total_duration + duration_ms,
      avg_duration: (perf_stats.total_duration + duration_ms) / (perf_stats.count + 1),
      min_duration: min(perf_stats.min_duration || duration_ms, duration_ms),
      max_duration: max(perf_stats.max_duration, duration_ms)
    }

    new_performance_metrics = Map.put(state.performance_metrics, operation, updated_stats)

    {:noreply, %{state | performance_metrics: new_performance_metrics}}
  end

  @impl true
  def handle_call(:get_metrics, _from, state) do
    metrics = %{
      api_calls: state.api_calls,
      worker_counts: state.worker_counts,
      error_counts: state.error_counts,
      performance_metrics: state.performance_metrics,
      uptime_seconds: System.system_time(:second) - state.start_time
    }
    {:reply, metrics, state}
  end

  @impl true
  def handle_call(:get_health, _from, state) do
    health = calculate_health_status(state)
    {:reply, health, state}
  end

  @impl true
  def handle_info(:health_check, state) do
    health = calculate_health_status(state)
    updated_state = %{state | system_health: health}

    # Log critical health issues
    if health.status != :healthy do
      StructuredLogger.log(:warning, "System health check", %{module: __MODULE__}, [
        health_status: health.status,
        issues: health.issues
      ])
    end

    # Schedule next health check
    Process.send_after(self(), :health_check, 30_000)
    {:noreply, updated_state}
  end

  @impl true
  def handle_info(:log_metrics, state) do
    metrics = %{
      api_calls: map_size(state.api_calls),
      worker_counts: state.worker_counts,
      error_counts: map_size(state.error_counts),
      performance_operations: map_size(state.performance_metrics),
      uptime_seconds: System.system_time(:second) - state.start_time
    }

    StructuredLogger.log(:info, "Periodic metrics report", %{module: __MODULE__}, [
      metrics: metrics
    ])

    # Schedule next metrics log
    Process.send_after(self(), :log_metrics, 300_000)
    {:noreply, state}
  end

  # Private functions

  defp calculate_health_status(state) do
    issues = []

    # Check for high error rates
    issues = check_error_rates(state.api_calls, issues)

    # Check worker counts
    issues = check_worker_health(state.worker_counts, issues)

    # Check memory usage
    issues = check_memory_usage(issues)

    status = cond do
      length(issues) == 0 -> :healthy
      Enum.any?(issues, &(&1.severity == :critical)) -> :critical
      true -> :warning
    end

    %{
      status: status,
      issues: issues,
      checked_at: System.system_time(:second)
    }
  end

  defp check_error_rates(api_calls, issues) do
    high_error_apis = Enum.filter(api_calls, fn {_key, stats} ->
      error_rate = stats.error_calls / stats.total_calls
      error_rate > 0.1  # More than 10% error rate
    end)

    if length(high_error_apis) > 0 do
      issue = %{
        type: :high_error_rate,
        severity: :warning,
        description: "High error rate detected in #{length(high_error_apis)} API endpoints"
      }
      [issue | issues]
    else
      issues
    end
  end

  defp check_worker_health(worker_counts, issues) do
    total_workers = Enum.sum(Map.values(worker_counts))

    if total_workers == 0 do
      issue = %{
        type: :no_workers,
        severity: :critical,
        description: "No workers are running"
      }
      [issue | issues]
    else
      issues
    end
  end

  defp check_memory_usage(issues) do
    memory_info = :erlang.memory()
    total_memory = memory_info[:total]

    # Check if memory usage is over 500MB
    if total_memory > 500_000_000 do
      issue = %{
        type: :high_memory_usage,
        severity: :warning,
        description: "High memory usage detected: #{div(total_memory, 1_000_000)}MB"
      }
      [issue | issues]
    else
      issues
    end
  end
end