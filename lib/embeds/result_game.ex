defmodule Tft_tracker.Embeds.ResultGame do
  @moduledoc """
  Embedded discord message for game result alerts.
  """

  alias Tft_tracker.Structs.GameResults
  alias Tft_tracker.Types.Platforms
  alias Tft_tracker.Types.Queues
  alias Tft_tracker.Types.Placement
  alias Tft_tracker.Helpers.EmbedConstants

  @spec create_embed(
          Platforms.t(),
          String.t(),
          integer(),
          GameResults.t(),
          String.t()
        ) :: Nostrum.Struct.Embed.t()
  def create_embed(platform, game_name, icon_id, game_result_data, tag_line \\ nil) do
    import Nostrum.Struct.Embed

    platform_str = EmbedConstants.get_lolchess_platform(platform)
    set_number = game_result_data.set_number || EmbedConstants.current_set()
    set_number_short = "set#{set_number}"

    {base_name, tag} = EmbedConstants.extract_name_and_tag(game_name, tag_line)
    lolchess_url = if tag do
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}-#{tag}/#{set_number_short}"
    else
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}/#{set_number_short}"
    end

    queue_logo = Queues.get_queue_logo_url(game_result_data.queue_id)

    %Nostrum.Struct.Embed{}
    |> put_author("Game Results", "", queue_logo)
    |> put_title(get_result_title(game_result_data.placement, game_result_data.queue_id))
    |> put_url(lolchess_url)
    |> put_thumbnail("#{EmbedConstants.profile_icon_url()}#{icon_id}.png")
    |> put_description(get_result_description(game_name, game_result_data.placement, game_result_data.queue_id))
    |> put_field("Queue", Queues.get_queue_string(game_result_data.queue_id), true)
    |> put_field("Gold remaining", "#{game_result_data.gold_left || 0}", true)
    |> put_field("Rounds survived", "#{game_result_data.last_round || 0}", true)
    |> add_damage_and_rank_fields(game_result_data)
    |> add_stats_field(game_result_data)
    |> add_partner_field(game_result_data)
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_footer("TFT Set #{set_number}", queue_logo)
    |> put_color(get_result_color(game_result_data.placement))
  end

  defp add_damage_and_rank_fields(embed, game_result_data) do
    import Nostrum.Struct.Embed
    if game_result_data.rank_tier do
      rank_emoji = EmbedConstants.rank_emoji(game_result_data.rank_tier)
      lp_change_text = cond do
        is_nil(game_result_data.lp_change) -> nil
        game_result_data.lp_change > 0 -> "+#{game_result_data.lp_change} LP"
        game_result_data.lp_change < 0 -> "#{game_result_data.lp_change} LP"
        true -> "±0 LP"
      end
      rank_text = "#{rank_emoji} #{game_result_data.rank_tier} #{game_result_data.rank_division} (#{game_result_data.lp} LP)"
      embed
      |> put_field("Damage dealt", "#{game_result_data.damage_dealt || 0}", true)
      |> put_field("Rank", rank_text, true)
      |> then(&if lp_change_text, do: put_field(&1, "LP Change", lp_change_text, true), else: &1)
    else
      put_field(embed, "Damage dealt", "#{game_result_data.damage_dealt || 0}", true)
    end
  end

  defp add_stats_field(embed, game_result_data) do
    import Nostrum.Struct.Embed
    if game_result_data.wins != nil do
      put_field(embed, "Stats", "W/L: #{game_result_data.wins}/#{game_result_data.losses}", false)
    else
      embed
    end
  end

  defp add_partner_field(embed, game_result_data) do
    import Nostrum.Struct.Embed
    if game_result_data.queue_id == 1160 && game_result_data.partner_name do
      put_field(embed, "Partner", game_result_data.partner_name, true)
    else
      embed
    end
  end

  defp get_result_title(nil, _queue_id), do: "Game finished"

  defp get_result_title(placement, queue_id) do
    if queue_id == 1160 do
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
    title = get_result_title(placement, queue_id)
    cond do
      placement == 1 ->
        "**#{game_name}** finished the game in #{title}! Well played!"
      Placement.is_winner?(placement) ->
        "**#{game_name}** finished the game in #{title}! Good job!"
      true ->
        "**#{game_name}** finished the game in #{title}."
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
