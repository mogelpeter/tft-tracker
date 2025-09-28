defmodule Tft_tracker.Health.SystemHealth do
  @moduledoc """
  System health monitoring and diagnostics.
  Provides comprehensive health checks and system status reporting.
  """

  require Logger
  alias Tft_tracker.Logging.StructuredLogger
  alias Tft_tracker.Monitoring.MetricsCollector

  @doc """
  Perform comprehensive system health check.
  """
  def full_health_check() do
    context = StructuredLogger.create_context(module: __MODULE__, function: :full_health_check)

    StructuredLogger.log(:info, "Starting full system health check", context)

    checks = [
      {:redis_connectivity, &check_redis_connectivity/0},
      {:summoner_workers, &check_summoner_workers/0},
      {:api_health, &check_api_health/0},
      {:memory_usage, &check_memory_usage/0},
      {:process_health, &check_process_health/0},
      {:circuit_breaker_status, &check_circuit_breaker/0}
    ]

    results = Enum.map(checks, fn {name, check_fn} ->
      try do
        result = check_fn.()
        {name, result}
      rescue
        e ->
          StructuredLogger.log_error("Health check failed", e, context, [check: name])
          {name, %{status: :error, error: inspect(e)}}
      end
    end)

    overall_status = determine_overall_status(results)

    health_report = %{
      timestamp: System.system_time(:second),
      overall_status: overall_status,
      checks: Map.new(results),
      system_info: get_system_info()
    }

    StructuredLogger.log(:info, "Health check completed", context, [
      overall_status: overall_status,
      failed_checks: count_failed_checks(results)
    ])

    health_report
  end

  @doc """
  Quick health check for basic functionality.
  """
  def quick_health_check() do
    checks = [
      redis_connectivity: check_redis_connectivity(),
      basic_metrics: check_basic_metrics()
    ]

    overall_status = if Enum.all?(checks, fn {_name, result} -> result.status == :healthy end) do
      :healthy
    else
      :unhealthy
    end

    %{
      timestamp: System.system_time(:second),
      status: overall_status,
      checks: Map.new(checks)
    }
  end

  # Private health check functions

  defp check_redis_connectivity() do
    try do
      case GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners}, 5000) do
        summoners when is_list(summoners) ->
          %{
            status: :healthy,
            summoner_count: length(summoners),
            response_time_ms: measure_redis_response_time()
          }
        _ ->
          %{status: :unhealthy, error: "Invalid response from Redis"}
      end
    rescue
      e ->
        %{status: :unhealthy, error: inspect(e)}
    catch
      :exit, reason ->
        %{status: :unhealthy, error: "Redis timeout: #{inspect(reason)}"}
    end
  end

  defp check_summoner_workers() do
    try do
      health_report = Tft_tracker.SummonersHealthCheck.health_report()

      status = if health_report.mismatch do
        :warning
      else
        :healthy
      end

      %{
        status: status,
        redis_summoners: health_report.redis_summoners_count,
        running_supervisors: health_report.running_supervisors_count,
        mismatch: health_report.mismatch
      }
    rescue
      e ->
        %{status: :unhealthy, error: inspect(e)}
    end
  end

  defp check_api_health() do
    metrics = MetricsCollector.get_metrics()

    api_health = Enum.reduce(metrics.api_calls, %{total_calls: 0, error_rate: 0}, fn {_endpoint, stats}, acc ->
      %{
        total_calls: acc.total_calls + stats.total_calls,
        error_rate: calculate_error_rate(stats)
      }
    end)

    status = cond do
      api_health.error_rate > 0.5 -> :unhealthy
      api_health.error_rate > 0.1 -> :warning
      true -> :healthy
    end

    %{
      status: status,
      total_api_calls: api_health.total_calls,
      error_rate: api_health.error_rate,
      endpoints_monitored: map_size(metrics.api_calls)
    }
  end

  defp check_memory_usage() do
    memory_info = :erlang.memory()
    total_mb = div(memory_info[:total], 1_000_000)
    process_mb = div(memory_info[:processes], 1_000_000)

    status = cond do
      total_mb > 1000 -> :unhealthy  # > 1GB
      total_mb > 500 -> :warning     # > 500MB
      true -> :healthy
    end

    %{
      status: status,
      total_memory_mb: total_mb,
      process_memory_mb: process_mb,
      system_memory_mb: div(memory_info[:system], 1_000_000)
    }
  end

  defp check_process_health() do
    process_count = length(Process.list())
    port_count = length(Port.list())

    status = cond do
      process_count > 10000 -> :warning
      port_count > 1000 -> :warning
      true -> :healthy
    end

    %{
      status: status,
      process_count: process_count,
      port_count: port_count
    }
  end

  defp check_circuit_breaker() do
    try do
      cb_state = Tft_tracker.CircuitBreaker.get_state()

      status = case cb_state.state do
        :closed -> :healthy
        :half_open -> :warning
        :open -> :unhealthy
      end

      %{
        status: status,
        circuit_state: cb_state.state,
        failure_count: cb_state.failure_count,
        failure_threshold: cb_state.failure_threshold
      }
    rescue
      e ->
        %{status: :unhealthy, error: inspect(e)}
    end
  end

  defp check_basic_metrics() do
    try do
      metrics = MetricsCollector.get_metrics()
      %{status: :healthy, uptime_seconds: metrics.uptime_seconds}
    rescue
      e ->
        %{status: :unhealthy, error: inspect(e)}
    end
  end

  # Helper functions

  defp measure_redis_response_time() do
    start_time = System.monotonic_time(:millisecond)

    try do
      GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners}, 2000)
      System.monotonic_time(:millisecond) - start_time
    rescue
      _ -> nil
    catch
      :exit, _ -> nil
    end
  end

  defp calculate_error_rate(stats) do
    if stats.total_calls > 0 do
      stats.error_calls / stats.total_calls
    else
      0
    end
  end

  defp determine_overall_status(results) do
    statuses = Enum.map(results, fn {_name, result} -> result.status end)

    cond do
      Enum.any?(statuses, &(&1 == :unhealthy)) -> :unhealthy
      Enum.any?(statuses, &(&1 == :warning)) -> :warning
      Enum.any?(statuses, &(&1 == :error)) -> :error
      true -> :healthy
    end
  end

  defp count_failed_checks(results) do
    Enum.count(results, fn {_name, result} ->
      result.status in [:unhealthy, :error]
    end)
  end

  defp get_system_info() do
    %{
      elixir_version: System.version(),
      otp_version: System.otp_release(),
      node: node(),
      uptime_seconds: :erlang.statistics(:wall_clock) |> elem(0) |> div(1000)
    }
  end
end