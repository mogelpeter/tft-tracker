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
  """
  def call(circuit_breaker \\ __MODULE__, fun) when is_function(fun, 0) do
    GenServer.call(circuit_breaker, {:call, fun})
  end

  def handle_call({:call, fun}, _from, state) do
    case state.state do
      :open ->
        if should_attempt_reset?(state) do
          # Try to reset to half-open
          new_state = %{state | state: :half_open, half_open_requests: 0}
          execute_with_circuit_breaker(fun, new_state)
        else
          {:reply, {:error, :circuit_open}, state}
        end

      :half_open ->
        if state.half_open_requests < state.max_half_open_requests do
          new_state = %{state | half_open_requests: state.half_open_requests + 1}
          execute_with_circuit_breaker(fun, new_state)
        else
          {:reply, {:error, :circuit_open}, state}
        end

      :closed ->
        execute_with_circuit_breaker(fun, state)
    end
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

  defp execute_with_circuit_breaker(fun, state) do
    try do
      result = fun.()
      # Success - reset failure count or close circuit
      new_state = case state.state do
        :half_open -> %{state | state: :closed, failure_count: 0, half_open_requests: 0}
        _ -> %{state | failure_count: 0}
      end
      {:reply, result, new_state}
    rescue
      error ->
        Logger.warning("Circuit breaker rescued error: #{inspect(error)}")
        handle_failure(state)
    catch
      kind, reason ->
        Logger.warning("Circuit breaker caught #{kind}: #{inspect(reason)}")
        handle_failure(state)
    end
  end

  defp handle_failure(state) do
    failure_count = state.failure_count + 1

    new_state = cond do
      # Trip the circuit if we've exceeded the threshold
      failure_count >= state.failure_threshold ->
        Logger.warning("Circuit breaker opened due to #{failure_count} failures")
        %{state |
          state: :open,
          failure_count: failure_count,
          last_failure_time: System.monotonic_time(:millisecond)
        }

      # Stay in half-open but record failure
      state.state == :half_open ->
        Logger.warning("Circuit breaker moving back to open from half-open")
        %{state |
          state: :open,
          failure_count: failure_count,
          last_failure_time: System.monotonic_time(:millisecond)
        }

      # Stay closed but increment failure count
      true ->
        %{state | failure_count: failure_count}
    end

    {:reply, {:error, :function_failed}, new_state}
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