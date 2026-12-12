defmodule TftTracker.Riot.Rank do
  @moduledoc """
  Works with Riot league entries (`"tier"`, `"rank"`, `"leaguePoints"`, `"wins"`, `"losses"`).
  """

  @type entry :: map()

  @tiers ~w(IRON BRONZE SILVER GOLD PLATINUM EMERALD DIAMOND)
  @tier_base Map.new(Enum.with_index(@tiers), fn {tier, index} -> {tier, index * 400} end)
  @divisions %{"IV" => 0, "III" => 100, "II" => 200, "I" => 300}
  # Master, Grandmaster and Challenger have no divisions and share the LP count.
  @apex ~w(MASTER GRANDMASTER CHALLENGER)
  @apex_base length(@tiers) * 400

  @doc """
  LP won or lost by a game, given the entries before and after it. Nil if that is unknown:
  an entry is missing, or not exactly one game lies between them.
  """
  @spec lp_change(entry() | nil, entry() | nil) :: integer() | nil
  def lp_change(before, now) do
    with true <- games_between(before, now) == 1,
         from when from != nil <- total(before),
         to when to != nil <- total(now) do
      to - from
    else
      _ -> nil
    end
  end

  @doc "Number of games counted between two entries, nil if one is missing."
  @spec games_between(entry() | nil, entry() | nil) :: integer() | nil
  def games_between(%{} = before, %{} = now), do: games(now) - games(before)
  def games_between(_, _), do: nil

  @spec games(entry()) :: non_neg_integer()
  def games(entry), do: (entry["wins"] || 0) + (entry["losses"] || 0)

  defp total(%{"tier" => tier, "leaguePoints" => lp}) when tier in @apex, do: @apex_base + lp

  defp total(%{"tier" => tier, "rank" => division, "leaguePoints" => lp})
       when is_map_key(@tier_base, tier) and is_map_key(@divisions, division),
       do: @tier_base[tier] + @divisions[division] + lp

  defp total(_), do: nil
end
