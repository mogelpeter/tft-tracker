defmodule Tft_tracker.CircuitBreakerTest do
  use ExUnit.Case, async: true

  alias Tft_tracker.CircuitBreaker

  setup do
    name = :"breaker_#{System.unique_integer([:positive])}"
    start_supervised!({CircuitBreaker, [name: name, failure_threshold: 2]})
    %{breaker: name}
  end

  test "a slow request does not block other requests", %{breaker: breaker} do
    test_pid = self()

    slow =
      Task.async(fn ->
        CircuitBreaker.call(breaker, fn ->
          send(test_pid, :started)

          receive do
            :finish -> {:ok, :slow}
          end
        end)
      end)

    assert_receive :started
    fast = Task.async(fn -> CircuitBreaker.call(breaker, fn -> {:ok, :fast} end) end)
    assert Task.yield(fast, 1000) == {:ok, {:ok, :fast}}

    send(slow.pid, :finish)
    assert Task.await(slow) == {:ok, :slow}
  end

  test "opens after repeated failures", %{breaker: breaker} do
    for _ <- 1..2, do: CircuitBreaker.call(breaker, fn -> {:error, :boom} end)
    assert CircuitBreaker.call(breaker, fn -> {:ok, 1} end) == {:error, :circuit_open}
  end

  test "a raising function counts as a failure", %{breaker: breaker} do
    assert CircuitBreaker.call(breaker, fn -> raise "boom" end) == {:error, :function_failed}
    assert CircuitBreaker.get_state(breaker).failure_count == 1
  end
end
