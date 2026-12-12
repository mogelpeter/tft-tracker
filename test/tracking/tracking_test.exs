defmodule TftTracker.TrackingTest do
  @moduledoc "Starting and stopping the workers of a player."
  use ExUnit.Case
  @moduletag :redis

  alias TftTracker.Riot.CircuitBreaker
  alias TftTracker.Tracking.{HistoryWorker, LiveWorker, PlayerSupervisor}
  alias TftTracker.{FakeDiscord, FakeHttp, Store, TestStore, Tracking}

  @puuid "tracking-puuid-0123456789"

  setup do
    FakeDiscord.use!()
    TestStore.start!()
    FakeHttp.use!(fn _ -> FakeHttp.response(404) end)
    start_supervised!(CircuitBreaker)
    start_supervised!({Registry, keys: :unique, name: TftTracker.Registry})
    start_supervised!(Tracking.supervisor_spec())
    :ok
  end

  defp pid(module) do
    case Registry.lookup(TftTracker.Registry, {module, @puuid}) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  defp eventually(fun, tries \\ 100) do
    cond do
      result = fun.() -> result
      tries == 0 -> flunk("condition never became true")
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  test "registering starts the workers, untracking stops them and leaves nothing behind" do
    assert Tracking.register(TestStore.player(@puuid), TestStore.guild(), 111) == :ok
    assert pid(LiveWorker)
    assert Tracking.start_all() == 1

    Store.put_history(@puuid, %{"ids" => [], "ranks" => %{}})
    Store.open_game(@puuid, "EUW1_1", %{})
    assert Tracking.unregister(@puuid, TestStore.guild()) == :ok

    eventually(fn -> pid(LiveWorker) == nil end)
    assert TestStore.keys("*#{@puuid}*") == []
    assert Tracking.unregister(@puuid, TestStore.guild()) == {:error, :not_tracked}
  end

  test "all workers come back after more crashes than one supervisor accepts" do
    Tracking.register(TestStore.player(@puuid), TestStore.guild(), 111)
    supervisor = pid(PlayerSupervisor)

    for _ <- 1..4 do
      worker = pid(LiveWorker)
      Process.exit(worker, :kill)
      eventually(fn -> pid(LiveWorker) not in [nil, worker] end)
    end

    eventually(fn -> pid(PlayerSupervisor) not in [nil, supervisor] end)
    eventually(fn -> pid(LiveWorker) && pid(HistoryWorker) end)
  end

  test "a worker survives a Redis outage and keeps its state" do
    :ok = stop_supervised(Store)
    state = LiveWorker.new(@puuid)
    assert LiveWorker.handle_info(:poll, state) == {:noreply, state}
  end
end
