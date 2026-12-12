defmodule Tft_tracker.GameResultsTest do
  use ExUnit.Case, async: true

  alias Tft_tracker.Embeds.ResultGame
  alias Tft_tracker.Helpers.EmbedConstants
  alias Tft_tracker.Structs.GameResults
  alias Tft_tracker.Types.Rank

  defp rank(tier, division, lp), do: %{"tier" => tier, "rank" => division, "leaguePoints" => lp}

  test "LP change across a promotion and a demotion" do
    assert Rank.lp_diff(rank("GOLD", "IV", 90), rank("GOLD", "III", 10)) == 20
    assert Rank.lp_diff(rank("PLATINUM", "IV", 10), rank("GOLD", "I", 80)) == -30
    assert Rank.lp_diff(rank("SILVER", "II", 40), rank("SILVER", "II", 12)) == -28
  end

  test "apex tiers share one LP ladder" do
    assert Rank.lp_diff(rank("MASTER", "I", 500), rank("GRANDMASTER", "I", 540)) == 40
    assert Rank.lp_diff(rank("DIAMOND", "I", 90), rank("MASTER", "I", 25)) == 35
  end

  test "result embed without a known pre-game rank has no LP change" do
    results = %GameResults{placement: 2, queue_id: 1100, rank_tier: "GOLD", rank_division: "I", lp: 5}
    names = ResultGame.create_embed(:euw1, "n", 1, results, "t").fields |> Enum.map(& &1.name)

    assert "Rank" in names
    refute "LP Change" in names
  end

  test "result embed survives missing participant data" do
    results = %GameResults{placement: nil, queue_id: 1100}
    assert ResultGame.create_embed(:euw1, "n", 1, results, "t").title == "Game finished"
  end

  test "lolchess uses its own region names" do
    assert EmbedConstants.get_lolchess_platform(:eun1) == "eune"
    assert EmbedConstants.get_lolchess_platform(:oc1) == "oce"
    assert EmbedConstants.get_lolchess_platform("euw1") == "euw"
  end
end
