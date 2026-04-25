defmodule Tft_tracker.Embeds.InGame do
  @moduledoc """
  Embedded discord message for currently in-game alerts.
  """
  alias Tft_tracker.Types.Queues
  alias Tft_tracker.Helpers.EmbedConstants

  @spec create_embed(Queues.t(), String.t(), String.t(), String.t(), map() | nil, atom()) :: Nostrum.Struct.Embed.t()
  def create_embed(queue_id, game_name, icon_id, tag_line \\ nil, rank_data \\ nil, platform \\ :euw1) do
    import Nostrum.Struct.Embed

    queue_name = Queues.get_queue_string(queue_id)
    queue_logo = Queues.get_queue_logo_url(queue_id)

    full_name = if tag_line, do: "#{game_name}##{tag_line}", else: game_name

    platform_str = EmbedConstants.get_lolchess_platform(platform)
    {base_name, tag} = EmbedConstants.extract_name_and_tag(game_name, tag_line)
    lolchess_url = if tag do
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}-#{tag}/#{EmbedConstants.current_set_short()}"
    else
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}/#{EmbedConstants.current_set_short()}"
    end

    description = if rank_data do
      rank_tier = rank_data["tier"] || "UNRANKED"
      rank_emoji = EmbedConstants.rank_emoji(rank_tier)
      rank_division = rank_data["rank"] || ""
      lp = rank_data["leaguePoints"] || 0
      wins = rank_data["wins"] || 0
      losses = rank_data["losses"] || 0
      total_games = wins + losses
      win_rate = if total_games > 0, do: (wins / total_games * 100) |> Float.round(1), else: 0.0

      "#{rank_emoji} **#{rank_tier} #{rank_division}** • **#{lp} LP**\n📊 **W/L:** #{wins}/#{losses} • **#{win_rate}% WR**"
    else
      "#{EmbedConstants.rank_emoji("UNRANKED")} **Unranked**"
    end

    %Nostrum.Struct.Embed{}
    |> put_author("#{full_name} is in a TFT game", lolchess_url, queue_logo)
    |> put_title("🔴 Live — #{queue_name}")
    |> put_thumbnail("#{EmbedConstants.profile_icon_url()}#{icon_id}.png")
    |> put_description(description)
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_footer("TFT Set #{EmbedConstants.current_set()}", queue_logo)
    |> put_color(16711680)
  end
end
