defmodule TftTracker.Riot.CircuitBreakerTest do
  use ExUnit.Case, async: true

  alias TftTracker.Riot.CircuitBreaker

  setup do
    name = :"breaker_#{System.unique_integer([:positive])}"
    start_supervised!({CircuitBreaker, name: name, threshold: 2, timeout: 200})
    %{breaker: name}
  end

  defp fail(breaker, host), do: CircuitBreaker.call(breaker, host, fn -> {:error, :boom} end)
  defp succeed(breaker, host), do: CircuitBreaker.call(breaker, host, fn -> {:ok, 1} end)

  test "a slow request does not block other requests", %{breaker: breaker} do
    test_pid = self()

    slow =
      Task.async(fn ->
        CircuitBreaker.call(breaker, :euw, fn ->
          send(test_pid, :started)

          receive do
            :finish -> {:ok, :slow}
          end
        end)
      end)

    assert_receive :started
    assert succeed(breaker, :euw) == {:ok, 1}
    send(slow.pid, :finish)
    assert Task.await(slow) == {:ok, :slow}
  end

  test "pauses only the host that fails", %{breaker: breaker} do
    for _ <- 1..2, do: fail(breaker, :kr)

    assert succeed(breaker, :kr) == {:error, :circuit_open}
    assert succeed(breaker, :euw) == {:ok, 1}
  end

  test "a success resets the count", %{breaker: breaker} do
    fail(breaker, :euw)
    succeed(breaker, :euw)
    fail(breaker, :euw)
    assert succeed(breaker, :euw) == {:ok, 1}
  end

  test "recovers after the pause, even if a probe never reported back", %{breaker: breaker} do
    for _ <- 1..2, do: fail(breaker, :euw)
    Process.sleep(300)

    test_pid = self()

    probe =
      spawn(fn ->
        CircuitBreaker.call(breaker, :euw, fn ->
          send(test_pid, :probing)
          Process.sleep(:infinity)
        end)
      end)

    assert_receive :probing
    Process.exit(probe, :kill)
    assert succeed(breaker, :euw) == {:error, :circuit_open}

    Process.sleep(300)
    assert succeed(breaker, :euw) == {:ok, 1}
    assert succeed(breaker, :euw) == {:ok, 1}
  end

  test "a raising function is an error", %{breaker: breaker} do
    assert CircuitBreaker.call(breaker, :euw, fn -> raise "boom" end) ==
             {:error, :request_crashed}
  end
end
