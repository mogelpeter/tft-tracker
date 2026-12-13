defmodule TftTracker.Discord.EmbedsTest do
  use ExUnit.Case, async: true

  alias TftTracker.Discord.Embeds.{Common, LiveGame, Result}
  alias TftTracker.Riot.GameResult

  @player %{puuid: "p", platform: :eun1, name: "some name", tag: "t/1", icon_id: "29"}
  @rank %{"tier" => "GOLD", "rank" => "I", "leaguePoints" => 5, "wins" => 3, "losses" => 1}

  defp result(fields), do: Result.build(@player, struct!(%GameResult{queue_id: 1100}, fields))
  defp names(embed), do: Enum.map(embed.fields, & &1.name)

  test "the LP change is only shown if it is known" do
    assert "LP Change" in names(result(placement: 2, rank: @rank, lp_change: -3))

    embed = result(placement: 2, rank: @rank)
    assert "Rank" in names(embed)
    refute "LP Change" in names(embed)
    refute "Rank" in names(result(placement: 2))
  end

  test "Double Up shows the place of the team" do
    for {placement, title} <- [
          {2, "1st Place - VICTORY!"},
          {4, "2nd Place - Silver"},
          {6, "3rd Place - Bronze"},
          {8, "4th Place"}
        ] do
      assert result(queue_id: 1160, placement: placement).title == title
    end

    # Third team: a bronze place, but not in the top half.
    refute result(queue_id: 1160, placement: 5).description =~ "Good job"
    assert result(queue_id: 1160, placement: 3).color == result(placement: 2).color
  end

  test "damage is only shown if Riot sends it" do
    refute "Damage" in names(result(placement: 1, damage_dealt: 0))
    assert "Damage" in names(result(placement: 1, damage_dealt: 80))
  end

  test "the fields fill rows of three" do
    embed = result(placement: 2, rank: @rank, lp_change: -3, partner: "a#b")

    assert ["Queue", "Level", "Gold left", "Rank", "LP Change", "W/L", "Rounds", _, _, "Partner"] =
             names(embed)

    assert Enum.find(embed.fields, &(&1.name == "Rank")).value =~ "GOLD\nI · 5 LP"

    assert rem(length(names(result(placement: 2))), 3) == 0
  end

  test "placements are shown as long as there is no rank" do
    rank = fn fields -> Enum.find(result(fields).fields, &(&1.name == "Rank")) end

    assert rank.(queue_id: 1100, placements: %{played: 1}).value =~ "Placements 1/5"
    assert rank.(queue_id: 1160, placements: %{played: 2}).value =~ "Placements: 2 played"
    assert rank.(placements: %{played: nil}).value =~ "In placements"
    assert rank.([]) == nil
  end

  test "a button click shows nothing but the code" do
    assert TftTracker.Discord.Buttons.answer("comp:02abc") ==
             %{type: 4, data: %{content: "02abc", flags: 64}}

    assert TftTracker.Discord.Buttons.answer("other") == nil
  end

  test "a result without placement still makes an embed" do
    assert result(placement: nil).title == "Game finished"
  end

  test "the current name from the match wins over the stored one" do
    assert result(placement: 1, name: "new").description =~ "**new**"
    assert result(placement: 1).description =~ "**some name**"
  end

  test "lolchess links use its region names and encoded Riot IDs" do
    assert Common.profile_url(:eun1, "some name", "t/1", 19) ==
             "https://lolchess.gg/profile/eune/some%20name-t%2F1/set19"
  end

  test "ranks in words" do
    assert Common.rank_text(@rank) =~ "GOLD I"
    assert Common.rank_text(%{"tier" => "MASTER", "rank" => "I"}) =~ ~r/MASTER\z/
    assert Common.rank_text(nil) =~ "Unranked"
    assert Common.win_rate(@rank) == 75.0
    assert Common.win_rate(%{}) == 0.0
  end

  test "a live alert works with and without a rank" do
    game = %{id: "EUN1_1", queue_id: 1160, icon_id: nil}
    assert LiveGame.build(@player, game, @rank).description =~ "5 LP"
    assert LiveGame.build(@player, game, nil).description =~ "Unranked"
    assert LiveGame.build(@player, game, nil).title =~ "Double Up"
  end
end
