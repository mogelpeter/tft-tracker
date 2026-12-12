defmodule Tft_tracker.CircuitBreaker do
  @moduledoc """
  Simple circuit breaker implementation for API calls.
  Prevents cascading failures by temporarily stopping requests when error rate is high.
  """

  use GenServer
  require Logger

  @default_failure_threshold 5
  @default_timeout 30_000  # 30 seconds
  @default_half_open_requests 3

  defstruct [
    state: :closed,
    failure_count: 0,
    failure_threshold: @default_failure_threshold,
    timeout: @default_timeout,
    last_failure_time: nil,
    half_open_requests: 0,
    max_half_open_requests: @default_half_open_requests
  ]

  def start_link(opts \\ []) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @impl true
  def init(opts) do
    state = %__MODULE__{
      failure_threshold: Keyword.get(opts, :failure_threshold, @default_failure_threshold),
      timeout: Keyword.get(opts, :timeout, @default_timeout),
      max_half_open_requests: Keyword.get(opts, :half_open_requests, @default_half_open_requests)
    }
    {:ok, state}
  end

  @doc """
  Execute a function with circuit breaker protection.
  Returns {:error, :circuit_open} if circuit is open.

  The function runs in the calling process, so slow requests (retries, rate limit
  waits) neither block other callers nor run into the GenServer call timeout.
  """
  def call(circuit_breaker \\ __MODULE__, fun) when is_function(fun, 0) do
    case GenServer.call(circuit_breaker, :acquire) do
      :ok ->
        result = run(fun)
        GenServer.cast(circuit_breaker, {:report, match?({:ok, _}, result)})
        result

      :open ->
        {:error, :circuit_open}
    end
  end

  defp run(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("Circuit breaker rescued error: #{inspect(error)}")
      {:error, :function_failed}
  catch
    kind, reason ->
      Logger.warning("Circuit breaker caught #{kind}: #{inspect(reason)}")
      {:error, :function_failed}
  end

  @impl true
  def handle_call(:acquire, _from, %{state: :closed} = state), do: {:reply, :ok, state}

  def handle_call(:acquire, _from, %{state: :open} = state) do
    if should_attempt_reset?(state),
      do: {:reply, :ok, %{state | state: :half_open, half_open_requests: 1}},
      else: {:reply, :open, state}
  end

  def handle_call(:acquire, _from, %{state: :half_open} = state) do
    if state.half_open_requests < state.max_half_open_requests,
      do: {:reply, :ok, %{state | half_open_requests: state.half_open_requests + 1}},
      else: {:reply, :open, state}
  end

  def handle_call(:get_state, _from, state) do
    status = %{
      state: state.state,
      failure_count: state.failure_count,
      failure_threshold: state.failure_threshold,
      half_open_requests: state.half_open_requests
    }
    {:reply, status, state}
  end

  @impl true
  def handle_cast({:report, true}, state),
    do: {:noreply, %{state | state: :closed, failure_count: 0, half_open_requests: 0}}

  def handle_cast({:report, false}, state), do: {:noreply, handle_failure(state)}

  defp handle_failure(state) do
    failure_count = state.failure_count + 1

    cond do
      failure_count >= state.failure_threshold ->
        Logger.warning("Circuit breaker opened due to #{failure_count} failures")
        %{state |
          state: :open,
          failure_count: failure_count,
          last_failure_time: System.monotonic_time(:millisecond)
        }

      state.state == :half_open ->
        Logger.warning("Circuit breaker moving back to open from half-open")
        %{state |
          state: :open,
          failure_count: failure_count,
          last_failure_time: System.monotonic_time(:millisecond)
        }

      true ->
        %{state | failure_count: failure_count}
    end
  end

  defp should_attempt_reset?(state) do
    case state.last_failure_time do
      nil -> true
      last_failure ->
        System.monotonic_time(:millisecond) - last_failure > state.timeout
    end
  end

  @doc """
  Get current circuit breaker state for monitoring.
  """
  def get_state(circuit_breaker \\ __MODULE__) do
    GenServer.call(circuit_breaker, :get_state)
  end

end