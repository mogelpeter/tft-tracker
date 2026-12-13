defmodule TftTracker.Tracking.MatchHistoryTest do
  @moduledoc """
  Results found through the match history, without any help from the spectator API.
  """
  use ExUnit.Case
  @moduletag :redis

  import TftTracker.FakeHttp, only: [response: 1, response: 2]

  alias TftTracker.Riot.CircuitBreaker
  alias TftTracker.Tracking.MatchHistory
  alias TftTracker.{FakeDdragon, FakeDiscord, FakeHttp, Store, TestStore}

  @puuid "history-puuid-0123456789"

  setup do
    FakeDiscord.use!()
    TestStore.start!()
    TestStore.track!(@puuid)
    start_supervised!(CircuitBreaker)

    riot = start_supervised!({Agent, fn -> %{matches: [], ranks: [], broken: []} end})
    FakeHttp.use!(fn req -> respond(req.url.path, Agent.get(riot, & &1)) end)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 50, 10)

    %{riot: riot}
  end

  defp respond("/tft/match/v1/matches/by-puuid/" <> _, riot),
    do: response(200, riot.matches |> Enum.map(& &1.id) |> Enum.take(5))

  defp respond("/tft/match/v1/matches/" <> id, riot) do
    match = Enum.find(riot.matches, &(&1.id == id))

    if id in riot.broken do
      response(404)
    else
      response(200, %{
        "info" => %{
          "queueId" => match.queue,
          "tft_set_number" => 19,
          "game_datetime" => match.ended,
          "participants" => [
            %{"puuid" => @puuid, "placement" => match.placement, "units" => match.units}
          ]
        }
      })
    end
  end

  defp respond("/tft/league/v1/by-puuid/" <> _, riot), do: response(200, riot.ranks)
  defp respond("/cdn/" <> _ = path, _), do: FakeDdragon.respond(path)
  defp respond("/lookups/" <> _ = path, _), do: FakeDdragon.respond(path)

  # Newest first, like Riot.
  defp play(riot, id, placement, opts \\ []) do
    match = %{
      id: id,
      placement: placement,
      units: Keyword.get(opts, :units, []),
      queue: Keyword.get(opts, :queue, 1100),
      ended: System.os_time(:millisecond) - Keyword.get(opts, :minutes_ago, 1) * 60_000
    }

    Agent.update(riot, &%{&1 | matches: [match | &1.matches]})
  end

  defp unrank(riot), do: Agent.update(riot, &%{&1 | ranks: []})

  defp broken(riot, ids), do: Agent.update(riot, &%{&1 | broken: ids})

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

    refute_received {:created, _, _, _}
  end

  @tag :imagemagick
  test "the post carries the team picture", %{riot: riot} do
    FakeDdragon.use!()
    check()
    play(riot, "EUW1_2", 2, units: [FakeDdragon.unit()])
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    check()

    assert_received {:files, 555, ["team.png"]}
    assert_received {:button, 555, "comp:02407" <> rest}
    assert rest == String.duplicate("000", 9) <> "TFTSet19"
    assert_received {:created, 555, _, embed}
    assert embed.image.url == "attachment://team.png"
  end

  @tag :imagemagick
  test "without the right to attach files the result is posted without picture", %{riot: riot} do
    FakeDdragon.use!()
    check()
    play(riot, "EUW1_2", 2, units: [FakeDdragon.unit()])
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    FakeDiscord.fail([%{status_code: 403}])
    check()

    assert_received {:created, 555, _, embed}
    assert embed.image == nil
    assert field(embed, "Team").value == "Jax"
  end

  test "a player without a rank is shown in placements", %{riot: riot} do
    unrank(riot)
    check()
    play(riot, "EUW1_2", 2)
    check()

    assert_received {:created, 555, _, embed}
    assert field(embed, "Rank").value =~ "Placements 1/5"
  end

  test "two games at once do not put a ranked player into placements", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    play(riot, "EUW1_3", 3)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 12)
    check()

    for _ <- 1..2 do
      assert_received {:created, 555, _, embed}
      assert field(embed, "Rank") == nil
    end
  end

  test "a finished ranked game is posted once, with the LP change", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)

    check()
    check()

    assert_received {:created, 555, _, embed}
    assert embed.title == "2nd Place - Silver"
    assert embed.description =~ "**name**"
    assert field(embed, "LP Change").value == "+35 LP"
    refute_received {:created, _, _, _}
  end

  test "the next game is compared with the rank after the previous one", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    check()
    assert_received {:created, 555, _, _}

    play(riot, "EUW1_3", 7)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 60, 12)
    check()

    assert_received {:created, 555, _, embed}
    assert field(embed, "LP Change").value == "-25 LP"
  end

  test "waits until Riot has updated the rank", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)

    check()
    refute_received {:created, _, _, _}

    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    check()
    assert_received {:created, 555, _, embed}
    assert field(embed, "LP Change").value == "+35 LP"
  end

  test "posts without LP change when the rank never moves", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2, minutes_ago: 20)

    check()

    assert_received {:created, 555, _, embed}
    refute field(embed, "LP Change")
  end

  test "several missed games have no LP change of their own", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    play(riot, "EUW1_3", 3)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 12)

    check()

    assert_received {:created, 555, _, first}
    assert_received {:created, 555, _, second}
    assert [first.title, second.title] == ["2nd Place - Silver", "3rd Place - Bronze"]
    refute field(first, "LP Change")
    refute field(second, "LP Change")
  end

  test "both queues keep their own LP", %{riot: riot} do
    rank(riot, "RANKED_TFT_DOUBLE_UP", "IRON", "I", 10, 3)
    check()
    play(riot, "EUW1_2", 2)
    play(riot, "EUW1_3", 8, queue: 1160)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)
    rank(riot, "RANKED_TFT_DOUBLE_UP", "IRON", "I", 5, 4)

    check()

    assert_received {:created, 555, _, solo}
    assert_received {:created, 555, _, double_up}
    assert field(solo, "LP Change").value == "+35 LP"
    assert double_up.title == "4th Place"
    assert field(double_up, "LP Change").value == "-5 LP"
  end

  test "unranked queues and old games are skipped", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 1, queue: 1090)
    play(riot, "EUW1_3", 1, minutes_ago: 600)

    check()

    refute_received {:created, _, _, _}
  end

  test "an unreadable match does not hold up later ones", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2, minutes_ago: 20)
    play(riot, "EUW1_3", 3)
    broken(riot, ["EUW1_2"])
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 12)

    check()
    assert_received {:created, 555, _, %{title: "3rd Place - Bronze"}}

    broken(riot, [])
    check()
    assert_received {:created, 555, _, %{title: "2nd Place - Silver"}}
    refute_received {:created, _, _, _}
  end

  test "a result Discord did not take is sent again", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)

    # All attempts of the first round.
    FakeDiscord.fail([:timeout, :timeout, :timeout])
    check()
    refute_received {:created, _, _, _}

    check()
    assert_received {:created, 555, _, embed}
    assert field(embed, "LP Change").value == "+35 LP"

    check()
    refute_received {:created, _, _, _}
  end

  test "a channel without permission is not tried forever", %{riot: riot} do
    check()
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)

    FakeDiscord.fail([%{status_code: 403}])
    check()
    check()

    refute_received {:created, _, _, _}
  end

  test "games handled by the live alert are not posted again", %{riot: riot} do
    check()
    Store.open_game(@puuid, "EUW1_2", %{"queue_id" => 1100, "icon_id" => 1})
    play(riot, "EUW1_2", 2)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 85, 11)

    check()
    # The result worker delivered it.
    Store.close_game(@puuid, "EUW1_2")
    check()
    refute_received {:created, _, _, _}

    # The next game still gets the right LP change.
    play(riot, "EUW1_3", 8)
    rank(riot, "RANKED_TFT", "GOLD", "IV", 60, 12)
    check()
    assert_received {:created, 555, _, embed}
    assert field(embed, "LP Change").value == "-25 LP"
  end
end
