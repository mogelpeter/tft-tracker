defmodule Tft_tracker.Embeds.InGame do
  @moduledoc """
  Embedded discord message for currently in game Alerts.
  """
  alias Tft_tracker.Types.Queues

  @profile_icon_url "https://ddragon.leagueoflegends.com/cdn/14.13.1/img/profileicon/"
  # Lolchess Profile URL for hyperlink
  @lolchess_profile_url "https://lolchess.gg/profile"

  # Rank Emojis - Using Discord custom emoji IDs
  @rank_emojis %{
    "IRON" => "<:iron:1348063613973069864>",
    "BRONZE" => "<:bronze:1348063612786311289>",
    "SILVER" => "<:silver:1348063617030819963>",
    "GOLD" => "<:gold:1348063611293143253>",
    "PLATINUM" => "<:platinum:1348063615474864159>",
    "EMERALD" => "<:emerald:1348065041504796703>",
    "DIAMOND" => "<:diamond:1348063610152157195>",
    "MASTER" => "<:master:1348063619904049152>",
    "GRANDMASTER" => "<:grandmaster:1348063622470832140>",
    "CHALLENGER" => "<:challenger:1348063621112004730>",
    "UNRANKED" => ":grey_question:"
  }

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
    
    # Current set - we use "set14" as default
    set_number_short = "set14"  # Current set
    
    # Extract base name and tag
    {base_name, tag} = extract_name_and_tag(game_name, tag_line)
    
    # Create lolchess.gg URL with proper format
    lolchess_url = if tag != nil do
      "#{@lolchess_profile_url}/#{platform_str}/#{base_name}-#{tag}/#{set_number_short}"
    else
      "#{@lolchess_profile_url}/#{platform_str}/#{base_name}/#{set_number_short}"
    end
    
    # Create description with rank info if available
    description = if rank_data do
      rank_tier = rank_data["tier"] || "UNRANKED"
      rank_emoji = @rank_emojis[rank_tier] || @rank_emojis["UNRANKED"]
      rank_division = rank_data["rank"] || ""
      lp = rank_data["leaguePoints"] || 0
      wins = rank_data["wins"] || 0 
      losses = rank_data["losses"] || 0
      
      # Calculate win rate
      total_games = wins + losses
      win_rate = if total_games > 0, do: (wins / total_games * 100) |> Float.round(1), else: 0.0
      
      "**Rank:** #{rank_emoji} #{rank_tier} #{rank_division} (#{lp} LP)\n**Stats:** W/L: #{wins}/#{losses} (#{win_rate}% WR)"
    else
      "**Rank:** #{@rank_emojis["UNRANKED"]} Unranked"
    end
    
    %Nostrum.Struct.Embed{}
    |> put_title("**#{full_name} is currently playing TFT (#{queue_name})**")
    |> put_url(lolchess_url)  # Add Lolchess.gg link
    |> put_thumbnail("#{@profile_icon_url}#{icon_id}.png")
    |> put_description(description)
    |> put_timestamp(timestamp)
    |> put_footer("TFT Tracker", footer_icon)
    |> put_color(16711680) # Bright red for "LIVE"
  end
  
  # Convert platform to lolchess.gg format
  defp get_lolchess_platform(platform) do
    platform_str = to_string(platform)
    # Remove numeric parts (e.g. euw1 -> euw)
    Regex.replace(~r/\d+$/, platform_str, "")
  end
  
  # Extract base name and tag for URL
  defp extract_name_and_tag(game_name, tag_line) do
    # If we have a tag_line parameter, use it
    if tag_line do
      {format_for_url(game_name), format_for_url(tag_line)}
    else
      # Otherwise, check if game_name contains a tag
      case String.split(game_name, "#", parts: 2) do
        [name, tag] -> {format_for_url(name), format_for_url(tag)}
        [name] -> {format_for_url(name), nil}
      end
    end
  end
  
  # Format player name for URL
  defp format_for_url(text) do
    text
    |> String.trim()
    |> String.replace(" ", "-") # Spaces to hyphens
    |> String.replace(~r/[^a-zA-Z0-9\-]/, "") # Remove invalid URL characters
  end
end
