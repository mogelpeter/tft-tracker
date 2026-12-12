defmodule TftTracker.Riot.GameResultTest do
  use ExUnit.Case, async: true

  alias TftTracker.Riot.{GameResult, LiveGame, Platform}

  defp player(puuid, placement, extra \\ %{}) do
    Map.merge(
      %{
        "puuid" => puuid,
        "placement" => placement,
        "riotIdGameName" => puuid,
        "riotIdTagline" => "EUW"
      },
      extra
    )
  end

  defp parse(queue, players) do
    info = %{"queueId" => queue, "participants" => players}
    GameResult.parse("EUW1_1", %{"info" => info}, "me")
  end

  test "the partner is the one with the same group" do
    players = [
      player("me", 3, %{"partner_group_id" => 2}),
      player("other", 4, %{"partner_group_id" => 1}),
      player("mate", 5, %{"partner_group_id" => 2})
    ]

    assert parse(1160, players).partner == "mate#EUW"
    assert parse(1100, players).partner == nil
  end

  test "without groups the partner has the neighbouring placement" do
    assert parse(1160, [player("x", 5), player("me", 3), player("mate", 4)]).partner == "mate#EUW"
  end

  test "Double Up teams share a place" do
    places = for placement <- 1..8, do: GameResult.place(parse(1160, [player("me", placement)]))
    assert places == [1, 1, 2, 2, 3, 3, 4, 4]
    assert GameResult.place(parse(1100, [player("me", 5)])) == 5
  end

  test "a match without the player does not crash" do
    for queue <- [1100, 1160] do
      result = parse(queue, [player("x", 1)])
      assert result.partner == nil
      assert GameResult.place(result) == nil
    end
  end

  test "a live game has the id of the later match" do
    body = %{
      "platformId" => "EUW1",
      "gameId" => 12,
      "gameQueueConfigId" => 1100,
      "participants" => [%{"puuid" => "me", "profileIconId" => 7}]
    }

    assert LiveGame.parse(body, "me") == %LiveGame{id: "EUW1_12", queue_id: 1100, icon_id: 7}
    assert LiveGame.parse(body, "someone").icon_id == nil
  end

  test "platforms are only parsed from known names" do
    for platform <- Platform.ids(), do: assert(Platform.parse("#{platform}") == platform)
    assert Platform.parse("mars") == nil
    assert Platform.parse(nil) == nil
    assert Platform.region_url(:oc1) == "https://sea.api.riotgames.com"
  end
end
