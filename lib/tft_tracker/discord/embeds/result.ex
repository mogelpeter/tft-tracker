defmodule TftTracker.Discord.Embeds.Result do
  @moduledoc "Result of a finished game."

  import Nostrum.Struct.Embed
  import TftTracker.Discord.Embeds.Common

  alias Nostrum.Struct.Embed
  alias TftTracker.Riot.{Assets, GameResult, Placements, Queue}

  @gold 0xFFD700
  @silver 0xC0C0C0
  @bronze 0xCDAA7C
  @green 0x79CE4B
  @default 0xBC3D36
  @columns 3
  # Keeps a column free; Discord does not accept empty text.
  @blank "\u200b"

  @doc "`icon_id` is the icon the player had in the game, if known."
  def build(player, %GameResult{} = result, icon_id \\ nil) do
    name = result.name || player.name
    set = result.set_number || Assets.current_set()
    logo = Queue.logo_url(result.queue_id)
    place = GameResult.place(result)

    %Embed{}
    |> put_author("Game Results", "", logo)
    |> put_title(title(place, result.queue_id))
    |> put_url(profile_url(player.platform, name, result.tag || player.tag, set))
    |> put_thumbnail(Assets.icon_url(icon_id || player.icon_id))
    |> put_description(description(name, place, GameResult.top_half?(result)))
    |> put_grid(fields(result))
    |> put_partner(result.partner)
    |> put_timestamp(now())
    |> put_footer("TFT Set #{set}", logo)
    |> put_color(color(place, result.queue_id))
  end

  @doc "Closes the live message of a game whose result never appeared."
  def unavailable(player) do
    %Embed{}
    |> put_title("Game Results Unavailable")
    |> put_description(
      "**#{player.name}##{player.tag}** finished a TFT game, but its result could not be retrieved."
    )
    |> put_color(@default)
    |> put_timestamp(now())
    |> put_footer("TFT Set #{Assets.current_set()}", nil)
  end

  defp title(1, _), do: "1st Place - VICTORY!"
  defp title(2, _), do: "2nd Place - Silver"
  defp title(3, _), do: "3rd Place - Bronze"
  defp title(4, 1100), do: "4th Place - Top 4"
  defp title(place, _) when is_integer(place), do: "#{place}th Place"
  defp title(_, _), do: "Game finished"

  defp description(name, nil, _), do: "**#{name}** finished the game."
  defp description(name, 1, _), do: "**#{name}** won the game! Well played!"

  defp description(name, place, true),
    do: "**#{name}** finished the game in #{ordinal(place)} place! Good job!"

  defp description(name, place, false),
    do: "**#{name}** finished the game in #{ordinal(place)} place."

  defp ordinal(2), do: "2nd"
  defp ordinal(3), do: "3rd"
  defp ordinal(place), do: "#{place}th"

  defp color(1, _), do: @gold
  defp color(2, _), do: @silver
  defp color(3, _), do: @bronze
  # In Double Up 4th is last.
  defp color(4, 1100), do: @green
  defp color(_, _), do: @default

  # Short names and values, so nothing wraps next to the thumbnail.
  defp fields(result) do
    Enum.filter(
      [
        {"Queue", Queue.name(result.queue_id)},
        {"Level", "#{result.level || "?"}"},
        {"Gold left", "#{result.gold_left || 0}"},
        rank(result),
        lp_change(result.lp_change),
        record(result.rank),
        {"Rounds", "#{result.last_round || 0}"},
        damage(result.damage_dealt)
      ],
      & &1
    )
  end

  # Discord puts up to three inline fields side by side and spreads a shorter last row over
  # the whole width. Filling that row keeps the columns below each other.
  defp put_grid(embed, fields) do
    missing = rem(@columns - rem(length(fields), @columns), @columns)

    Enum.reduce(fields ++ List.duplicate({@blank, @blank}, missing), embed, fn {name, value},
                                                                               embed ->
      put_field(embed, name, value, true)
    end)
  end

  # Below the grid: a Riot ID does not fit into a column.
  defp put_partner(embed, nil), do: embed
  defp put_partner(embed, partner), do: put_field(embed, "Partner", partner)

  defp rank(%{rank: nil, placements: nil}), do: nil

  defp rank(%{rank: nil, placements: %{played: played}, queue_id: queue}),
    do: {"Rank", "#{rank_text(nil)}\n#{placements(played, queue)}"}

  # Tier and division on separate lines, so neither wraps.
  defp rank(%{rank: rank}) do
    {tier, division} =
      case String.split(rank_text(rank), " ") do
        [emoji, tier, division] -> {"#{emoji} #{tier}", "#{division} · "}
        _ -> {rank_text(rank), ""}
      end

    {"Rank", "#{tier}\n#{division}#{lp(rank)} LP"}
  end

  defp placements(nil, _), do: "In placements"

  # The number of placement games is only confirmed for Ranked.
  defp placements(played, queue) do
    if queue == Queue.solo(),
      do: "Placements #{played}/#{Placements.needed()}",
      else: "Placements: #{played} played"
  end

  defp record(nil), do: nil
  defp record(rank), do: {"W/L", "#{rank["wins"] || 0}/#{rank["losses"] || 0}"}

  defp lp_change(nil), do: nil
  defp lp_change(0), do: {"LP Change", "±0 LP"}
  defp lp_change(change), do: {"LP Change", "#{if change > 0, do: "+"}#{change} LP"}

  # Riot has been sending 0 for every player since set 19 at the latest.
  defp damage(damage) when damage in [nil, 0], do: nil
  defp damage(damage), do: {"Damage", "#{damage}"}
end
