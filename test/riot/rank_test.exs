defmodule TftTracker.Riot.RankTest do
  use ExUnit.Case, async: true

  alias TftTracker.Riot.Rank

  defp rank(tier, division, lp, games \\ 1),
    do: %{
      "tier" => tier,
      "rank" => division,
      "leaguePoints" => lp,
      "wins" => games,
      "losses" => 0
    }

  test "LP change across a promotion and a demotion" do
    assert Rank.lp_change(rank("GOLD", "IV", 90), rank("GOLD", "III", 10, 2)) == 20
    assert Rank.lp_change(rank("PLATINUM", "IV", 10), rank("GOLD", "I", 80, 2)) == -30
    assert Rank.lp_change(rank("SILVER", "II", 40), rank("SILVER", "II", 12, 2)) == -28
  end

  test "apex tiers share one LP ladder" do
    assert Rank.lp_change(rank("MASTER", "I", 500), rank("GRANDMASTER", "I", 540, 2)) == 40
    assert Rank.lp_change(rank("DIAMOND", "I", 90), rank("MASTER", "I", 25, 2)) == 35
  end

  test "unknown unless exactly one game was played" do
    assert Rank.lp_change(nil, rank("GOLD", "IV", 5)) == nil
    assert Rank.lp_change(rank("GOLD", "IV", 5), nil) == nil
    assert Rank.lp_change(rank("GOLD", "IV", 5), rank("GOLD", "IV", 5)) == nil
    assert Rank.lp_change(rank("GOLD", "IV", 5), rank("GOLD", "IV", 50, 3)) == nil
  end

  test "a tier Riot adds later does not crash" do
    assert Rank.lp_change(rank("OBSIDIAN", "IV", 5), rank("GOLD", "IV", 5, 2)) == nil
  end
end
