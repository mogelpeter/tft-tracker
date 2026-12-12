defmodule Tft_tracker.Types.Rank do
  @moduledoc """
  Turns a Riot league entry into a position on one LP ladder.
  """

  @tiers ~w(IRON BRONZE SILVER GOLD PLATINUM EMERALD DIAMOND)
  @divisions %{"IV" => 0, "III" => 1, "II" => 2, "I" => 3}
  # Master, Grandmaster and Challenger have no divisions and share the LP count.
  @apex ~w(MASTER GRANDMASTER CHALLENGER)
  @apex_base length(@tiers) * 400

  @doc "LP gained (positive) or lost (negative) between two league entries."
  def lp_diff(before_entry, after_entry), do: total(after_entry) - total(before_entry)

  defp total(%{"tier" => tier, "leaguePoints" => lp}) when tier in @apex, do: @apex_base + lp

  defp total(%{"tier" => tier, "rank" => division, "leaguePoints" => lp}) do
    Enum.find_index(@tiers, &(&1 == tier)) * 400 + @divisions[division] * 100 + lp
  end
end
