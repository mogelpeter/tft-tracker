defmodule TftTracker.Discord.Embeds.LiveGame do
  @moduledoc "Alert for a running game."

  import Nostrum.Struct.Embed
  import TftTracker.Discord.Embeds.Common

  alias Nostrum.Struct.Embed
  alias TftTracker.Riot.{Assets, Queue}

  @red 0xFF0000

  @doc "`rank` is the league entry before the game, nil if unknown."
  def build(player, game, rank) do
    set = Assets.current_set()
    logo = Queue.logo_url(game.queue_id)

    %Embed{}
    |> put_author(
      "#{player.name}##{player.tag} is in a TFT game",
      profile_url(player.platform, player.name, player.tag, set),
      logo
    )
    |> put_title("🔴 Live — #{Queue.name(game.queue_id)}")
    |> put_thumbnail(Assets.icon_url(game.icon_id || player.icon_id))
    |> put_description(rank_line(rank))
    |> put_timestamp(now())
    |> put_footer("TFT Set #{set}", logo)
    |> put_color(@red)
  end

  defp rank_line(nil), do: rank_text(nil)

  defp rank_line(rank) do
    "#{rank_text(rank)} • **#{lp(rank)} LP**\n" <>
      "📊 **W/L:** #{rank["wins"] || 0}/#{rank["losses"] || 0} • **#{win_rate(rank)}% WR**"
  end
end
