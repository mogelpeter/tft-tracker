defmodule TftTracker.Discord.Embeds.Result do
  @moduledoc "Result of a finished game."

  import Nostrum.Struct.Embed
  import TftTracker.Discord.Embeds.Common

  alias Nostrum.Struct.Embed
  alias TftTracker.Riot.{Assets, GameResult, Queue}

  @gold 0xFFD700
  @silver 0xC0C0C0
  @bronze 0xCDAA7C
  @green 0x79CE4B
  @default 0xBC3D36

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
    |> put_field("Queue", Queue.name(result.queue_id), true)
    |> put_field("Gold remaining", "#{result.gold_left || 0}", true)
    |> put_field("Rounds survived", "#{result.last_round || 0}", true)
    |> put_field("Level", "#{result.level || "?"}", true)
    |> put_damage(result.damage_dealt)
    |> put_rank(result.rank)
    |> put_lp_change(result.lp_change)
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

  # Riot has been sending 0 for every player since set 19 at the latest.
  defp put_damage(embed, damage) when damage in [nil, 0], do: embed
  defp put_damage(embed, damage), do: put_field(embed, "Damage dealt", "#{damage}", true)

  defp put_rank(embed, nil), do: embed

  defp put_rank(embed, rank) do
    embed
    |> put_field("Rank", "#{rank_text(rank)} (#{lp(rank)} LP)", true)
    |> put_field("W/L", "#{rank["wins"] || 0}/#{rank["losses"] || 0}", true)
  end

  defp put_lp_change(embed, nil), do: embed
  defp put_lp_change(embed, 0), do: put_field(embed, "LP Change", "±0 LP", true)

  defp put_lp_change(embed, change),
    do: put_field(embed, "LP Change", "#{if change > 0, do: "+"}#{change} LP", true)

  defp put_partner(embed, nil), do: embed
  defp put_partner(embed, partner), do: put_field(embed, "Partner", partner, true)
end
