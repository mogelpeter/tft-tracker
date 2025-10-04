defmodule Tft_tracker.Embeds.InGame do
  @moduledoc """
  Embedded discord message for currently in game Alerts.
  """
  alias Tft_tracker.Types.Queues
  alias Tft_tracker.Helpers.EmbedConstants

  @spec create_embed(Queues.t(), String.t(), String.t(), String.t(), map() | nil, atom()) :: Nostrum.Struct.Embed.t()
  def create_embed(queue_id, game_name, icon_id, tag_line \\ nil, rank_data \\ nil, platform \\ :euw1) do
    import Nostrum.Struct.Embed
    
    # Bot avatar URL for footer icon
    footer_icon = case Nostrum.Api.get_current_user() do
      {:ok, user} -> "https://cdn.discordapp.com/avatars/#{user.id}/#{user.avatar}.png"
      _ -> nil
    end
    
    # Create timestamp
    timestamp = "#{DateTime.utc_now() |> DateTime.to_iso8601()}"
    
    # Queue name for better readability
    queue_name = Queues.get_queue_string(queue_id)
    
    # Full summoner name with tag if available
    full_name = if tag_line do
      "#{game_name}##{tag_line}"
    else
      game_name
    end
    
    # Format platform for URL (e.g. euw1 -> euw)
    platform_str = get_lolchess_platform(platform)
    
    # Current set
    set_number_short = EmbedConstants.current_set_short()
    
    # Extract base name and tag
    {base_name, tag} = EmbedConstants.extract_name_and_tag(game_name, tag_line)
    
    # Create lolchess.gg URL with proper format
    lolchess_url = if tag != nil do
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}-#{tag}/#{set_number_short}"
    else
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}/#{set_number_short}"
    end
    
    # Create enhanced description with better formatting
    description = if rank_data do
      rank_tier = rank_data["tier"] || "UNRANKED"
      rank_emoji = EmbedConstants.rank_emoji(rank_tier)
      rank_division = rank_data["rank"] || ""
      lp = rank_data["leaguePoints"] || 0
      wins = rank_data["wins"] || 0
      losses = rank_data["losses"] || 0

      # Calculate win rate
      total_games = wins + losses
      win_rate = if total_games > 0, do: (wins / total_games * 100) |> Float.round(1), else: 0.0

      """
      🏆 **#{rank_emoji} #{rank_tier} #{rank_division}** • **#{lp} LP**

      📊 **W/L:** #{wins}/#{losses} • **#{win_rate}% WR** • **#{total_games} games**

      *This bot is an updated version of [TFT-LP-Tracker](https://github.com/SailorSnoW/TFT-LP-Tracker) by SailorSnoW*
      """
    else
      """
      🏆 **#{EmbedConstants.rank_emoji("UNRANKED")} Unranked**

      *This bot is an updated version of [TFT-LP-Tracker](https://github.com/SailorSnoW/TFT-LP-Tracker) by SailorSnoW*
      """
    end
    
    %Nostrum.Struct.Embed{}
    |> put_title("🔴 **#{full_name} is currently playing TFT (#{queue_name})**")
    |> put_url(lolchess_url)  # Add Lolchess.gg link
    |> put_thumbnail("#{EmbedConstants.profile_icon_url()}#{icon_id}.png")
    |> put_description(description)
    |> put_timestamp(timestamp)
    |> put_footer("TFT Tracker • Based on TFT-LP-Tracker by SailorSnoW", footer_icon)
    |> put_color(16711680) # Bright red for "LIVE"
  end
  
  # Convert platform to lolchess.gg format
  defp get_lolchess_platform(platform) do
    EmbedConstants.get_lolchess_platform(platform)
  end
end
