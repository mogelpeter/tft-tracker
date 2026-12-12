defmodule Tft_tracker.MatchHistoryTest do
  @moduledoc """
  Results found through the match history, without any help from the spectator API.
  """
  use ExUnit.Case
  @moduletag :redis

  alias Tft_tracker.{CircuitBreaker, RedisWorker}
  alias Tft_tracker.Summoner.MatchHistory

  @puuid "history-puuid-0123456789"
  @guild 123_456_789_012_345_678

  defmodule FakeDiscord do
    def create_message(channel, embeds: [embed]) do
      send(:history_test, {:created, channel, embed})
      {:ok, %{id: System.unique_integer([:positive])}}
    end
  end

  setup do
    Process.register(self(), :history_test)
    Tft_tracker.TestRedis.start!()
    start_supervised!({Tft_tracker.Monitoring.MetricsCollector, []})
    start_supervised!({CircuitBreaker, [name: CircuitBreaker]})
    riot = start_supervised!({Agent, fn -> %{matches: [], ranks: []} end})

    Application.put_env(:tft_tracker, :discord_api, FakeDiscord)
    Tft_tracker.FakeHttp.use!(fn req -> respond(req.url.path, Agent.get(riot, & &1)) end)

    on_exit(fn ->
      for key <- [:discord_api, :req_options], do: Application.delete_env(:tft_tracker, key)
    end)

    :ok =
      GenServer.call(
        RedisWorker,
        {:register_summoner, @puuid, "euw1", @guild, "name", "tag", @puuid, 29, "111", false}
      )

    GenServer.call(RedisWorker, {:set_guild_channel, @guild, 555})
    rank(riot, "RANKED_TFT", "GOLD", "IV", 50, 10)

    %{riot: riot}
  end

  defp respond("/tft/match/v1/matches/by-puuid/" <> _, riot),
    do: Req.Response.new(status: 200, body: Enum.map(riot.matches, & &1.id))

  defp respond("/tft/match/v1/matches/" <> id, riot) do
    match = Enum.find(riot.matches, &(&1.id == id))

    Req.Response.new(
      status: 200,
      body: %{
        "metadata" => %{},
        "info" => %{
          "queueId" => match.queue,
          "game_datetime" => match.ended,
          "participants" => [%{"puuid" => @puuid, "placement" => match.placement}]
        }
      }
    )
  end

  defp respond("/tft/league/v1/by-puuid/" <> _, riot),
    do: Req.Response.new(status: 200, body: riot.ranks)

  defp respond("/riot/account/v1/accounts/by-puuid/" <> _, _),
    do: Req.Response.new(status: 200, body: %{"gameName" => "name", "tagLine" => "tag"})

  # Newest first, like Riot.
  defp play(riot, id, placement, opts \\ []) do
    match = %{
      id: id,
      placement: placement,
      queue: Keyword.get(opts, :queue, 1100),
      ended: System.os_time(:millisecond) - Keyword.get(opts, :minutes_ago, 1) * 60_000
    }

    Agent.update(riot, &%{&1 | matches: [match | &1.matches]})
  end

  defp rank(riot, queue_type, tier, division, lp, games) do
    entry = %{
      "queueType" => queue_type,
      "tier" => tier,
      "rank" => division,
      "leaguePoints" => lp,
      "wins" => games,
      "losses" => 0
    }

    Agent.update(riot, fn state ->
      %{state | ranks: [entry | Enum.reject(state.ranks, &(&1["queueType"] == queue_type))]}
    end)
  end

  defp check, do: MatchHistory.check(@puuid)
  defp field(embed, name), do: Enum.find(embed.fields, &(&1.name == name))

  test "games from before tracking are not posted", %{riot: riot} do
    play(riot, "EUW1_1", 1)

    check()
    check()

    refute_received {:created, _, _}
  end

  test "a finished ranked game is posted once, with the LP change", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)

    check()
    check()

    assert_received {:created, 555, embed}
    assert embed.title == "2nd Place - Silver"
    assert field(embed, "LP Change").value == "+35 LP"
    refute_received {:created, _, _}
  end

  test "the next game is compared with the rank after the previous one", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    check()
    assert_received {:created, 555, _}

    play(riot, "EUW1_3", 7)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 60, 12)
    check()

    assert_received {:created, 555, embed}
    assert field(embed, "LP Change").value == "-25 LP"
  end

  test "waits until Riot has updated the rank", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)

    check()
    refute_received {:created, _, _}

    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    check()
    assert_received {:created, 555, _}
  end

  test "posts without LP change when the rank never moves", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2, minutes_ago: 20)

    check()

    assert_received {:created, 555, embed}
    refute field(embed, "LP Change")
  end

  test "several missed games have no LP change of their own", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    play(riot, "EUW1_3", 3)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 12)

    check()

    assert_received {:created, 555, first}
    assert_received {:created, 555, second}
    assert [first.title, second.title] == ["2nd Place - Silver", "3rd Place - Bronze"]
    refute field(first, "LP Change")
    refute field(second, "LP Change")
  end

  test "unranked queues and old games are skipped", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 1, queue: 1090)
    play(riot, "EUW1_3", 1, minutes_ago: 600)

    check()

    refute_received {:created, _, _}
  end

  test "games handled by the live alert are not posted again", %{riot: riot} do
    check()
    GenServer.call(RedisWorker, {:store_pending_game, @puuid, "EUW1_2", %{queue_id: 1100, icon_id: 1}})
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)

    check()
    # The result worker delivered it.
    GenServer.call(RedisWorker, {:delete_game_message_ids, @puuid, "EUW1_2"})
    check()

    refute_received {:created, _, _}
  end

  test "untracking forgets the history", %{riot: riot} do
    check()
    GenServer.call(RedisWorker, {:unregister_summoner, @puuid, "euw1", @guild})

    assert Redix.command!(:redix, ["KEYS", "summoner:#{@puuid}:*"]) == []
  end
end
