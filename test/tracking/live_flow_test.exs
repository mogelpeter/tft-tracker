defmodule TftTracker.Tracking.LiveFlowTest do
  @moduledoc """
  Plays through alerts and result edits with a fake Discord and a fake Riot API.
  """
  use ExUnit.Case
  @moduletag :redis

  import TftTracker.FakeHttp, only: [response: 1, response: 2]

  alias TftTracker.Riot.CircuitBreaker
  alias TftTracker.Tracking.{LiveWorker, PlayerSupervisor}
  alias TftTracker.{FakeDdragon, FakeDiscord, FakeHttp, Store, TestStore}

  @puuid "flow-puuid-0123456789"

  setup do
    FakeDiscord.use!()
    TestStore.start!()
    TestStore.track!(@puuid)
    start_supervised!(CircuitBreaker)
    start_supervised!({Registry, keys: :unique, name: TftTracker.Registry})

    Application.put_env(:tft_tracker, :result_poll_interval, 50)
    on_exit(fn -> Application.delete_env(:tft_tracker, :result_poll_interval) end)

    riot = start_supervised!({Agent, fn -> %{live: nil, finished: %{}, rank: nil, units: []} end})
    FakeHttp.use!(fn req -> respond(req.url.path, Agent.get(riot, & &1)) end)
    rank(riot, "GOLD", "IV", 50, 1)
    # Last, so the workers stop before what they need.
    start_supervised!({DynamicSupervisor, name: PlayerSupervisor.results(@puuid)})

    %{riot: riot, state: LiveWorker.new(@puuid)}
  end

  defp set(riot, values), do: Agent.update(riot, &Map.merge(&1, Map.new(values)))

  defp finish(riot, id, placement),
    do: Agent.update(riot, &put_in(&1.finished[id], placement))

  defp rank(riot, tier, division, lp, games) do
    set(riot,
      rank: %{
        "queueType" => "RANKED_TFT",
        "tier" => tier,
        "rank" => division,
        "leaguePoints" => lp,
        "wins" => games,
        "losses" => 0
      }
    )
  end

  defp respond("/lol/spectator/tft/v5/active-games/by-puuid/" <> _, %{live: live}) do
    case live do
      nil ->
        response(404)

      :outage ->
        response(403)

      {number, queue} ->
        response(200, %{
          "platformId" => "EUW1",
          "gameId" => number,
          "gameQueueConfigId" => queue,
          "participants" => [%{"puuid" => @puuid, "profileIconId" => 1}]
        })
    end
  end

  defp respond("/tft/league/v1/by-puuid/" <> _, riot), do: response(200, [riot.rank])

  defp respond("/cdn/" <> _ = path, _), do: FakeDdragon.respond(path)
  defp respond("/lookups/" <> _ = path, _), do: FakeDdragon.respond(path)

  defp respond("/tft/match/v1/matches/" <> id, riot) do
    case riot.finished[id] do
      nil ->
        response(404)

      placement ->
        response(200, %{
          "info" => %{
            "queueId" => 1100,
            "tft_set_number" => 19,
            "game_datetime" => System.os_time(:millisecond),
            "participants" => [
              %{"puuid" => @puuid, "placement" => placement, "units" => riot.units}
            ]
          }
        })
    end
  end

  defp poll(state, riot, live) do
    set(riot, live: live)
    {:noreply, state} = LiveWorker.handle_info(:poll, state)
    state
  end

  defp field(embed, name), do: Enum.find(embed.fields, &(&1.name == name)).value

  test "leaving a lost game and queueing again keeps both messages apart",
       %{state: state, riot: riot} do
    state = poll(state, riot, {1, 1100})
    assert_receive {:created, 555, message_a, _}

    # Eliminated, left the game (LP already lost) and queued again.
    state = poll(state, riot, nil)
    rank(riot, "GOLD", "IV", 10, 2)
    state = poll(state, riot, {2, 1100})
    assert_receive {:created, 555, message_b, _}

    # The second game is lost too before the first one shows up in the match history.
    state = poll(state, riot, nil)
    rank(riot, "SILVER", "I", 80, 3)
    finish(riot, "EUW1_1", 8)

    assert_receive {:edited, 555, ^message_a, embed_a}, 5000
    assert embed_a.title == "8th Place"
    assert field(embed_a, "LP Change") == "-40 LP"

    finish(riot, "EUW1_2", 7)
    assert_receive {:edited, 555, ^message_b, embed_b}, 5000
    assert field(embed_b, "LP Change") == "-30 LP"
    refute_received {:created, _, _, _}
    assert state.games.current == nil
  end

  test "the result waits until Riot has updated the rank", %{state: state, riot: riot} do
    state = poll(state, riot, {1, 1100})
    assert_receive {:created, 555, message, _}
    finish(riot, "EUW1_1", 1)
    poll(state, riot, nil)
    refute_receive {:edited, _, _, _}, 300

    rank(riot, "GOLD", "IV", 90, 2)
    assert_receive {:edited, 555, ^message, embed}, 5000
    assert field(embed, "LP Change") == "+40 LP"
  end

  @tag :imagemagick
  test "the live message gets the team picture with the result", %{state: state, riot: riot} do
    FakeDdragon.use!()
    set(riot, units: [FakeDdragon.unit()])
    state = poll(state, riot, {1, 1100})
    assert_receive {:created, 555, message, _}
    rank(riot, "GOLD", "IV", 90, 2)
    finish(riot, "EUW1_1", 1)
    poll(state, riot, nil)

    assert_receive {:files, 555, ["team.png"]}, 5000
    assert_receive {:button, 555, "comp:02407" <> _}, 5000
    assert_receive {:edited, 555, ^message, embed}, 5000
    assert embed.image.url == "attachment://team.png"
  end

  test "a failed edit is retried", %{state: state, riot: riot} do
    state = poll(state, riot, {1, 1100})
    assert_receive {:created, 555, message, _}

    # More failures than one round can absorb.
    FakeDiscord.fail(List.duplicate(:timeout, 4))
    rank(riot, "GOLD", "IV", 90, 2)
    finish(riot, "EUW1_1", 1)
    poll(state, riot, nil)

    assert_receive {:edited, 555, ^message, _}, 5000
    refute_received {:created, _, _, _}
  end

  test "an outage is not the end of a game", %{state: state, riot: riot} do
    state = poll(state, riot, {1, 1100})
    assert_receive {:created, 555, _, _}

    state = poll(state, riot, :outage)
    assert state.games.current.id == "EUW1_1"

    poll(state, riot, {1, 1100})
    refute_received {:created, _, _, _}
  end

  test "other queues are not announced", %{state: state, riot: riot} do
    assert poll(state, riot, {1, 1090}).games.current == nil
    refute_received {:created, _, _, _}
  end

  test "a restart neither repeats the alert nor loses the result", %{state: state, riot: riot} do
    poll(state, riot, {1, 1100})
    assert_receive {:created, 555, message, _}

    # The process restarts and has forgotten the game.
    poll(LiveWorker.new(@puuid), riot, {1, 1100})
    refute_received {:created, _, _, _}

    rank(riot, "GOLD", "IV", 90, 2)
    finish(riot, "EUW1_1", 2)
    {:noreply, _} = LiveWorker.handle_continue(:resume, LiveWorker.new(@puuid))

    assert_receive {:edited, 555, ^message, _}, 5000
    # Closed a moment after the edit.
    Process.sleep(50)
    assert Store.open_games(@puuid) == []
    assert Store.reported?(@puuid, "EUW1_1")
  end
end
