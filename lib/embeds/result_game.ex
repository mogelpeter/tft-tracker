defmodule Tft_tracker.Embeds.ResultGame do
  @moduledoc """
  Embedded discord message for game result alerts.
  """

  alias Tft_tracker.Structs.GameResults
  alias Tft_tracker.Types.Platforms
  alias Tft_tracker.Types.Queues
  alias Tft_tracker.Types.Placement

  @profile_icon_url "https://ddragon.leagueoflegends.com/cdn/14.13.1/img/profileicon/"
  # Lolchess Profile URL instead of tracker.gg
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

  @spec create_embed(
          Platforms.t(),
          String.t(),
          integer(),
          GameResults.t(),
          String.t()
        ) :: Nostrum.Struct.Embed.t()
  def create_embed(
    platform,
    game_name,
    icon_id,
    game_result_data,
    tag_line \\ nil
    ) do
    import Nostrum.Struct.Embed
    
    # Bot-Avatar-URL for Footer-Icon
    footer_icon = case Nostrum.Api.get_current_user() do
      {:ok, user} -> "https://cdn.discordapp.com/avatars/#{user.id}/#{user.avatar}.png"
      _ -> nil
    end
    
    # Format platform for URL (e.g. euw1 -> euw)
    platform_str = get_lolchess_platform(platform)
    
    # Extract current set from game_result_data
    set_number = game_result_data.set_number || "14" # Fallback to Set 14 if not available
    set_number_short = set_number |> to_string() |> String.replace_prefix("", "set")
    
    # Extract base name and tag for URL
    {base_name, tag} = extract_name_and_tag(game_name, tag_line)
    
    # Create lolchess.gg URL with proper format
    lolchess_url = if tag != nil do
      "#{@lolchess_profile_url}/#{platform_str}/#{base_name}-#{tag}/#{set_number_short}"
    else
      "#{@lolchess_profile_url}/#{platform_str}/#{base_name}/#{set_number_short}"
    end
    
    # Create base embed
    embed = %Nostrum.Struct.Embed{}
    |> put_author("Game Results", "", Queues.get_queue_logo_url(game_result_data.queue_id))
    |> put_title("#{get_result_title(game_result_data.placement, game_result_data.queue_id)}")
    |> put_url(lolchess_url) # Lolchess URL instead of tracker.gg
    |> put_thumbnail("#{@profile_icon_url}#{icon_id}.png")
    |> put_description(get_result_description(game_name, game_result_data.placement, game_result_data.queue_id))
    
    # First row of fields: Queue, Gold, Rounds
    embed = embed
    |> put_field("Queue", Queues.get_queue_string(game_result_data.queue_id), true)
    |> put_field("Gold remaining", "#{game_result_data.gold_left}", true)
    |> put_field("Rounds survived", "#{game_result_data.last_round}", true)
    
    # Second row: Damage, Partner (if Double Up), Rank
    embed = embed
    |> put_field("Damage dealt", "#{game_result_data.damage_dealt}", true)
    
    # Show Double Up partner if available
    embed = if game_result_data.queue_id == 1160 do
      partner_name = if game_result_data.partner_name, do: game_result_data.partner_name, else: "Not available"
      put_field(embed, "Partner", partner_name, true)
    else
      embed
    end
    
    # Show rank information with emoji if available
    embed = if game_result_data.rank_tier do
      rank_emoji = @rank_emojis[game_result_data.rank_tier] || @rank_emojis["UNRANKED"]
      rank_text = "#{rank_emoji} #{game_result_data.rank_tier} #{game_result_data.rank_division} (#{game_result_data.lp} LP)"
      put_field(embed, "Rank", rank_text, true)
    else
      embed
    end
    
    # Third row: LP Change, Stats
    embed = if game_result_data.rank_tier do
      # CORRECTED LP change logic - ALWAYS show + or - sign
      lp_change_text = cond do
        game_result_data.lp_change > 0 -> "+#{game_result_data.lp_change} LP"
        game_result_data.lp_change < 0 -> "#{game_result_data.lp_change} LP"  # Minus is already part of the number
        true -> "±0 LP"  # Plus-minus symbol for 0
      end
      
      stats_text = "W/L: #{game_result_data.wins}/#{game_result_data.losses}"
      
      embed
      |> put_field("LP Change", lp_change_text, true)
      |> put_field("Stats", stats_text, true)
    else
      embed
    end
    
    # Add footer and timestamp
    embed
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_footer("TFT Set #{game_result_data.set_number}", footer_icon)
    |> put_color(get_result_color(game_result_data.placement))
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

  @spec get_result_title(Placement.t(), Queues.t()) :: String.t()
  defp get_result_title(placement, queue_id) do
    if queue_id == 1160 do
      # Double Up results format
      case placement do
        1 -> "1st Place - VICTORY!"
        2 -> "1st Place - VICTORY!"
        3 -> "2nd Place - Silver"
        4 -> "2nd Place - Silver"
        5 -> "3rd Place - Bronze"
        6 -> "3rd Place - Bronze"
        7 -> "4th Place"
        8 -> "4th Place"
      end
    else
      case placement do
        1 -> "1st Place - VICTORY!"
        2 -> "2nd Place - Silver"
        3 -> "3rd Place - Bronze"
        4 -> "4th Place - Top 4"
        5 -> "5th Place"
        6 -> "6th Place"
        7 -> "7th Place"
        8 -> "8th Place"
      end
    end
  end

  @spec get_result_description(String.t(), Placement.t(), Queues.t()) :: String.t()
  def get_result_description(game_name, placement, queue_id) do
    if Placement.is_winner?(placement) do
      if placement == 1 do
        "**#{game_name}** finished the game in #{get_result_title(placement, queue_id)}! Well played!"
      else
        "**#{game_name}** finished the game in #{get_result_title(placement, queue_id)}! Good job!"
      end
    else
      "**#{game_name}** finished the game in #{get_result_title(placement, queue_id)}."
    end
  end

  @spec get_result_color(Placement.t()) :: integer()
  def get_result_color(placement) do
    case placement do
      1 -> 16766720  # Gold
      2 -> 12632256  # Silver
      3 -> 13478524  # Bronze
      4 -> 7982667   # Green
      _ -> 12336438  # Red/Orange
    end
  end
end
