defmodule Tft_tracker.ResultFlowTest do
  @moduledoc """
  Plays through alerts and result edits with a fake Discord and a fake Riot API.
  """
  use ExUnit.Case
  @moduletag :redis

  alias Tft_tracker.{CircuitBreaker, RedisWorker, SummonerWorker}
  alias Tft_tracker.Structs.LiveGameData
  alias Tft_tracker.Summoner.GameTransition

  @puuid "flow-puuid-0123456789"
  @guild 123_456_789_012_345_678

  defmodule FakeDiscord do
    def create_message(channel, embeds: [embed]) do
      id = System.unique_integer([:positive])
      send(:flow_test, {:created, channel, id, embed})
      {:ok, %{id: id}}
    end

    def edit_message(channel, message, embeds: [embed]) do
      failures = Application.get_env(:tft_tracker, :fail_edits, 0)

      if failures > 0 do
        Application.put_env(:tft_tracker, :fail_edits, failures - 1)
        {:error, :timeout}
      else
        send(:flow_test, {:edited, channel, message, embed})
        {:ok, %{id: message}}
      end
    end
  end

  setup do
    Process.register(self(), :flow_test)
    start_supervised!(RedisWorker)
    start_supervised!({Tft_tracker.Monitoring.MetricsCollector, []})
    start_supervised!({CircuitBreaker, [name: CircuitBreaker]})
    supervisor = start_supervised!({DynamicSupervisor, strategy: :one_for_one})
    Redix.command!(:redix, ["FLUSHDB"])

    finished = :ets.new(:finished_matches, [:public])

    Application.put_env(:tft_tracker, :discord_api, FakeDiscord)
    Application.put_env(:tft_tracker, :result_poll_interval, 50)

    Application.put_env(:tft_tracker, :req_options,
      adapter: fn req -> {req, riot(req.url.path, finished)} end
    )

    on_exit(fn ->
      for key <- [:discord_api, :result_poll_interval, :req_options, :fail_edits],
          do: Application.delete_env(:tft_tracker, key)
    end)

    :ok =
      GenServer.call(
        RedisWorker,
        {:register_summoner, @puuid, "euw1", @guild, "name", "tag", @puuid, 29, "111", false}
      )

    GenServer.call(RedisWorker, {:set_guild_channel, @guild, 555})
    rank("GOLD", "IV", 50)

    state = %{
      supervisor_pid: supervisor,
      summoner_puuid: @puuid,
      games: GameTransition.new(@puuid),
      poller_pid: nil,
      gametag_pid: nil
    }

    %{state: state, finished: finished}
  end

  defp rank(tier, division, lp) do
    Application.put_env(:tft_tracker, :fake_rank, %{
      "queueType" => "RANKED_TFT",
      "tier" => tier,
      "rank" => division,
      "leaguePoints" => lp,
      "wins" => 1,
      "losses" => 1
    })
  end

  defp riot("/riot/account/v1/accounts/by-puuid/" <> _, _),
    do: Req.Response.new(status: 200, body: %{"gameName" => "name", "tagLine" => "tag"})

  defp riot("/tft/league/v1/by-puuid/" <> _, _),
    do: Req.Response.new(status: 200, body: [Application.get_env(:tft_tracker, :fake_rank)])

  defp riot("/tft/match/v1/matches/" <> id, finished) do
    case :ets.lookup(finished, id) do
      [{^id, placement}] ->
        Req.Response.new(
          status: 200,
          body: %{
            "metadata" => %{},
            "info" => %{
              "queueId" => 1100,
              "participants" => [%{"puuid" => @puuid, "placement" => placement}]
            }
          }
        )

      [] ->
        Req.Response.new(status: 404, body: %{})
    end
  end

  defp poll(state, game_id) do
    data = %LiveGameData{puuid: @puuid, game_id: game_id, in_game: game_id != nil, icon_id: 1}
    {:noreply, state} = SummonerWorker.handle_info({:live_response, data}, state)
    state
  end

  defp field(embed, name), do: Enum.find(embed.fields, &(&1.name == name)).value

  test "leaving a lost game and queueing again keeps both messages apart",
       %{state: state, finished: finished} do
    state = poll(state, "EUW1_A")
    assert_receive {:created, 555, message_a, _}

    # Eliminated, left the game (LP already lost) and queued again.
    state = poll(state, nil)
    rank("GOLD", "IV", 10)
    state = poll(state, "EUW1_B")
    assert_receive {:created, 555, message_b, _}

    # Game B is lost too before match A shows up in the match history.
    state = poll(state, nil)
    rank("SILVER", "I", 80)
    :ets.insert(finished, {"EUW1_A", 8})

    assert_receive {:edited, 555, ^message_a, embed_a}, 5000
    assert embed_a.title == "8th Place"
    assert field(embed_a, "LP Change") == "-40 LP"

    :ets.insert(finished, {"EUW1_B", 7})
    assert_receive {:edited, 555, ^message_b, embed_b}, 5000
    assert field(embed_b, "LP Change") == "-30 LP"
    refute_received {:created, _, _, _}
    assert state.games.current.game_id == nil
  end

  test "a failed edit is retried", %{state: state, finished: finished} do
    state = poll(state, "EUW1_A")
    assert_receive {:created, 555, message_a, _}

    # More failures than one attempt with its retries can absorb.
    Application.put_env(:tft_tracker, :fail_edits, 4)
    :ets.insert(finished, {"EUW1_A", 1})
    poll(state, nil)

    assert_receive {:edited, 555, ^message_a, _}, 20_000
    refute_received {:created, _, _, _}
  end

  test "an open message is finished after a restart", %{state: state, finished: finished} do
    poll(state, "EUW1_A")
    assert_receive {:created, 555, message_a, _}

    # The process restarts and has forgotten the game.
    :ets.insert(finished, {"EUW1_A", 2})
    SummonerWorker.resume_pending_games(state)

    assert_receive {:edited, 555, ^message_a, _}, 5000
  end
end
