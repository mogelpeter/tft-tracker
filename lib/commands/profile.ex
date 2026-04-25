defmodule Tft_tracker.Commands.Profile do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers
  alias Tft_tracker.Helpers.EmbedConstants
  alias Tft_tracker.HttpClient
  alias Nostrum.Api

  @impl true
  def description(), do: "View any TFT summoner's profile with stats and information"

  @impl true
  def command(interaction) do
    # Parse the options
    options = case interaction.data.options do
      nil -> %{}
      options_list ->
        options_list
        |> Enum.map(&{&1.name, &1.value})
        |> Enum.into(%{})
    end

    # Validate required parameters
    case {options["name"], options["tag"], options["region"]} do
      {nil, _, _} ->
        [embeds: [create_error_embed("Missing required parameter: name")], flags: 64]

      {_, nil, _} ->
        [embeds: [create_error_embed("Missing required parameter: tag")], flags: 64]

      {_, _, nil} ->
        [embeds: [create_error_embed("Missing required parameter: region")], flags: 64]

      {name, tag, region} ->
        queue_type = Map.get(options, "queue_type", "solo")

        # Send immediate loading response
        initial_embed = create_loading_embed(name, tag, region)
        response = [embeds: [initial_embed], flags: 64] # EPHEMERAL

        # Process profile lookup in background
        Task.start(fn ->
          process_profile_async(interaction, name, tag, region, queue_type)
        end)

        response
    end
  end

  def show_summoner_profile(interaction, puuid) do
    try do
      game_tag = HttpClient.get_gametag_from_puuid(puuid)
      platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})

      if game_tag && platform do
        platform_atom = String.to_atom(platform)
        icon_id = case HttpClient.get_summoner_from_puuid(puuid, platform_atom) do
          {:ok, data} -> data["profileIconId"]
          _ -> "29"
        end
        rank_data = get_rank_data(puuid, platform_atom, "solo")
        embed = create_profile_embed(game_tag.game_name, game_tag.tag_line, platform, icon_id, rank_data, "solo")
        Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
      else
        embed = create_error_embed("Could not find summoner data.")
        Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
      end
    rescue
      e ->
        Logger.error("Error in show_summoner_profile: #{inspect(e)}")
        embed = create_error_embed("An error occurred while retrieving the profile.")
        Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
    end
  end

  # Process profile retrieval asynchronously
  defp process_profile_async(interaction, game_name, tag_line, region, queue_type) do
    # Short delay for initial response
    Process.sleep(500)

    try do
      # First, get the PUUID from Riot ID
      case HttpClient.get_riot_account_from_id(game_name, tag_line) do
        {:ok, puuid} ->
          # Get summoner data
          platform_atom = region_to_platform(region)

          case HttpClient.get_summoner_from_puuid(puuid, platform_atom) do
            {:ok, summoner_data} ->
              icon_id = summoner_data["profileIconId"]

              # Get rank data based on queue type
              rank_data = get_rank_data(puuid, platform_atom, queue_type)

              embed = create_profile_embed(game_name, tag_line, region, icon_id, rank_data, queue_type)
              Api.edit_interaction_response(interaction.token, %{embeds: [embed]})

            :not_exist ->
              embed = create_error_embed("Summoner not found in TFT on #{String.upcase(region)}. Make sure they have played TFT before.")
              Api.edit_interaction_response(interaction.token, %{embeds: [embed]})

            {:error, reason} ->
              embed = create_error_embed("Failed to get summoner data: #{reason}")
              Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
          end

        :not_exist ->
          embed = create_error_embed("Riot account not found. Check the name#tag format and try again.")
          Api.edit_interaction_response(interaction.token, %{embeds: [embed]})

        {:error, reason} ->
          embed = create_error_embed("Failed to lookup Riot account: #{reason}")
          Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
      end
    rescue
      e ->
        Logger.error("Error retrieving profile: #{inspect(e)}")
        embed = create_error_embed("An error occurred while retrieving the profile.")
        Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
    catch
      :exit, reason ->
        Logger.error("Exit when retrieving profile: #{inspect(reason)}")
        embed = create_error_embed("Timeout when retrieving profile data. Please try again later.")
        Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
    end
  end

  # Get rank data based on queue type preference
  defp get_rank_data(puuid, platform_atom, queue_type) do
    case queue_type do
      "solo" ->
        case HttpClient.get_summoner_rank(puuid, platform_atom, 1100) do
          {:ok, data} -> {:solo, data}
          _ ->
            # Fallback to any available rank
            case HttpClient.get_summoner_rank(puuid, platform_atom) do
              {:ok, data} -> {:solo, data}
              _ -> :not_ranked
            end
        end

      "doubleup" ->
        case HttpClient.get_summoner_rank(puuid, platform_atom, 1160) do
          {:ok, data} -> {:doubleup, data}
          _ ->
            # Fallback to any available rank
            case HttpClient.get_summoner_rank(puuid, platform_atom) do
              {:ok, data} -> {:doubleup, data}
              _ -> :not_ranked
            end
        end

      "both" ->
        solo_rank = HttpClient.get_summoner_rank(puuid, platform_atom, 1100)
        doubleup_rank = HttpClient.get_summoner_rank(puuid, platform_atom, 1160)
        {:both, solo_rank, doubleup_rank}

      _ ->
        # Default to solo
        case HttpClient.get_summoner_rank(puuid, platform_atom, 1100) do
          {:ok, data} -> {:solo, data}
          _ -> :not_ranked
        end
    end
  end

  # Convert region string to platform atom
  defp region_to_platform(region) do
    case String.downcase(region) do
      "na" -> :na1
      "euw" -> :euw1
      "eune" -> :eun1
      "kr" -> :kr
      "jp" -> :jp1
      "br" -> :br1
      "la1" -> :la1
      "la2" -> :la2
      "oc" -> :oc1
      "tr" -> :tr1
      "ru" -> :ru1
      # Handle full platform names
      "na1" -> :na1
      "euw1" -> :euw1
      "eun1" -> :eun1
      _ -> :euw1 # Default fallback
    end
  end

  # Create loading embed
  defp create_loading_embed(name, tag, region) do
    %Nostrum.Struct.Embed{}
    |> put_title("🔍 Looking up summoner...")
    |> put_description("Retrieving TFT profile data for **#{name}##{tag}** on **#{String.upcase(region)}**")
    |> put_footer("TFT Tracker • Based on TFT-LP-Tracker by SailorSnoW", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(0x3498DB) # Blue for loading
  end

  # Create error embed
  defp create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("❌ Profile Lookup Error")
    |> put_description(reason)
    |> put_footer("TFT Tracker • Based on TFT-LP-Tracker by SailorSnoW", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create main profile embed
  defp create_profile_embed(game_name, tag_line, region, icon_id, rank_data, queue_type) do
    # Format platform for URL
    platform_str = EmbedConstants.get_lolchess_platform(region_to_platform(region))
    set_number_short = EmbedConstants.current_set_short()

    # Extract base name and tag for URL
    {base_name, tag} = EmbedConstants.extract_name_and_tag(game_name, tag_line)

    # Create lolchess.gg URL
    lolchess_url = if tag != nil do
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}-#{tag}/#{set_number_short}"
    else
      "#{EmbedConstants.lolchess_profile_url()}/#{platform_str}/#{base_name}/#{set_number_short}"
    end

    # Build description with attribution
    description = """
    **Region:** #{String.upcase(region)}
    **Requested Stats:** #{format_queue_type(queue_type)}

    *This bot is an updated version of [TFT-LP-Tracker](https://github.com/SailorSnoW/TFT-LP-Tracker) by SailorSnoW*
    """

    embed = %Nostrum.Struct.Embed{}
    |> put_title("#{game_name}##{tag_line}")
    |> put_url(lolchess_url)
    |> put_thumbnail("#{EmbedConstants.profile_icon_url()}#{icon_id || "29"}.png")
    |> put_description(description)

    # Add rank fields based on requested data
    embed = add_rank_fields(embed, rank_data)

    # Add footer and timestamp
    embed
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_footer("TFT Tracker • Based on TFT-LP-Tracker by SailorSnoW", DiscordHelpers.get_bot_avatar_url())
    |> put_color(0x1ABC9C) # Turquoise for profile
  end

  # Add rank fields based on rank data type
  defp add_rank_fields(embed, rank_data) do
    case rank_data do
      {:solo, data} ->
        add_solo_rank_field(embed, data)

      {:doubleup, data} ->
        add_doubleup_rank_field(embed, data)

      {:both, solo_result, doubleup_result} ->
        embed = case solo_result do
          {:ok, solo_data} -> add_solo_rank_field(embed, solo_data)
          _ -> add_unranked_field(embed, "🏆 TFT Solo Ranked", "Solo")
        end

        case doubleup_result do
          {:ok, doubleup_data} -> add_doubleup_rank_field(embed, doubleup_data)
          _ -> add_unranked_field(embed, "👥 TFT Double Up", "Double Up")
        end

      :not_ranked ->
        embed
        |> put_field("🏆 Ranked Status", "#{EmbedConstants.rank_emoji("UNRANKED")} No ranked data found", false)
        |> put_field("ℹ️ Note", "This summoner may not have played ranked TFT yet this set.", false)
    end
  end

  # Add solo rank field
  defp add_solo_rank_field(embed, rank_data) do
    {rank_text, stats_text} = format_rank_data(rank_data)

    embed
    |> put_field("🏆 TFT Solo Ranked", rank_text, true)
    |> put_field("📊 Solo Stats", stats_text, true)
    |> put_field("⠀", "⠀", true) # Spacer for better formatting
  end

  # Add double up rank field
  defp add_doubleup_rank_field(embed, rank_data) do
    {rank_text, stats_text} = format_rank_data(rank_data)

    embed
    |> put_field("👥 TFT Double Up", rank_text, true)
    |> put_field("📈 Double Up Stats", stats_text, true)
    |> put_field("⠀", "⠀", true) # Spacer for better formatting
  end

  # Add unranked field
  defp add_unranked_field(embed, title, queue_name) do
    embed
    |> put_field(title, "#{EmbedConstants.rank_emoji("UNRANKED")} Unranked", true)
    |> put_field("📊 #{queue_name} Stats", "No games played", true)
    |> put_field("⠀", "⠀", true) # Spacer
  end

  # Format rank data into readable strings
  defp format_rank_data(rank_data) when is_map(rank_data) do
    rank_tier = rank_data["tier"] || "UNRANKED"
    rank_emoji = EmbedConstants.rank_emoji(rank_tier)
    rank_division = rank_data["rank"] || ""
    lp = rank_data["leaguePoints"] || 0
    wins = rank_data["wins"] || 0
    losses = rank_data["losses"] || 0

    # Calculate win rate
    total_games = wins + losses
    win_rate = if total_games > 0, do: (wins / total_games * 100) |> Float.round(1), else: 0.0

    rank_text = "#{rank_emoji} #{rank_tier} #{rank_division}\n💎 #{lp} LP"
    stats_text = "✅ #{wins} wins\n❌ #{losses} losses\n📈 #{win_rate}% WR"

    {rank_text, stats_text}
  end

  # Format queue type for display
  defp format_queue_type("solo"), do: "Solo Ranked TFT"
  defp format_queue_type("doubleup"), do: "Double Up TFT"
  defp format_queue_type("both"), do: "Both Solo & Double Up"
  defp format_queue_type(_), do: "Solo Ranked TFT"

  @impl true
  def options() do
    [
      %{
        type: :string,
        name: "name",
        description: "Summoner name (without the #tag)",
        required: true
      },
      %{
        type: :string,
        name: "tag",
        description: "Riot tag (the part after #)",
        required: true
      },
      %{
        type: :string,
        name: "region",
        description: "Region/platform (e.g., EUW, NA, KR)",
        required: true,
        choices: [
          %{name: "EUW (Europe West)", value: "euw"},
          %{name: "NA (North America)", value: "na"},
          %{name: "EUNE (Europe Nordic & East)", value: "eune"},
          %{name: "KR (Korea)", value: "kr"},
          %{name: "JP (Japan)", value: "jp"},
          %{name: "BR (Brazil)", value: "br"},
          %{name: "LA1 (Latin America North)", value: "la1"},
          %{name: "LA2 (Latin America South)", value: "la2"},
          %{name: "OCE (Oceania)", value: "oc"},
          %{name: "TR (Turkey)", value: "tr"},
          %{name: "RU (Russia)", value: "ru"}
        ]
      },
      %{
        type: :string,
        name: "queue_type",
        description: "Which ranked stats to show",
        required: false,
        choices: [
          %{name: "Solo Ranked TFT", value: "solo"},
          %{name: "Double Up TFT", value: "doubleup"},
          %{name: "Both (Solo & Double Up)", value: "both"}
        ]
      }
    ]
  end

  @impl true
  def type(), do: :slash
end