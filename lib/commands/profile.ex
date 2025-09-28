defmodule Tft_tracker.Commands.Profile do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers
  alias Tft_tracker.Helpers.EmbedConstants
  alias Tft_tracker.HttpClient
  alias Nostrum.Api

  @impl true
  def description(), do: "View your linked TFT profile with stats and information"

  @impl true
  def command(interaction) do
    guild_id = interaction.guild_id
    user_id = "#{interaction.user.id}"

    # Get selected summoner if provided
    options = interaction.data.options
    |> Enum.map(&{&1.name, &1.value})
    |> Enum.into(%{})

    selected_summoner = options["summoner"]

    # Send immediate response first
    initial_embed = create_loading_embed()
    response = [embeds: [initial_embed]]

    # Then process profile data in background
    Task.start(fn ->
      process_profile_async(interaction, guild_id, user_id, selected_summoner)
    end)

    # Respond immediately
    response
  end

  # Process profile retrieval asynchronously
  defp process_profile_async(interaction, guild_id, user_id, selected_summoner \\ nil) do
    # Short delay for initial response
    Process.sleep(500)

    # Get user's tracked summoners
    user_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, user_id, guild_id})

    if Enum.empty?(user_summoners) do
      # User has no tracked summoners
      embed = create_no_profile_embed()
      Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
    else
      # Get the selected summoner or first one if not specified
      puuid = if selected_summoner && selected_summoner in user_summoners do
        selected_summoner
      else
        List.first(user_summoners)
      end

      try do
        # Get summoner data
        game_name = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_name, puuid})
        tag_line = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_tag, puuid})
        platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
        icon_id = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_icon_id, puuid})

        if game_name && tag_line && platform do
          # Get rank data for both Solo and Double Up
          solo_rank = HttpClient.get_summoner_rank(puuid, String.to_atom(platform), 1100) # TFT Ranked Solo
          double_up_rank = HttpClient.get_summoner_rank(puuid, String.to_atom(platform), 1160) # TFT Double Up

          embed = create_profile_embed(game_name, tag_line, platform, icon_id, solo_rank, double_up_rank)
          Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
        else
          embed = create_error_embed("Failed to retrieve profile data. Please try tracking your summoner again.")
          Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
        end
      catch
        :exit, reason ->
          Logger.error("Exit when retrieving profile: #{inspect(reason)}")
          embed = create_error_embed("Timeout when retrieving profile data. Please try again later.")
          Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
      rescue
        e ->
          Logger.error("Error retrieving profile: #{inspect(e)}")
          embed = create_error_embed("An error occurred while retrieving your profile.")
          Api.edit_interaction_response(interaction.token, %{embeds: [embed]})
      end
    end
  end

  # Create loading embed
  defp create_loading_embed() do
    %Nostrum.Struct.Embed{}
    |> put_title("<a:loading:1421800357494784083> Loading your profile...")
    |> put_description("Retrieving your TFT profile data and statistics.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(0x3498DB) # Blue for loading
  end

  # Create embed when user has no tracked summoners
  defp create_no_profile_embed() do
    %Nostrum.Struct.Embed{}
    |> put_title("No linked profile")
    |> put_description("You don't have a linked TFT profile yet. Use `/track` to link your summoner account first.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create error embed
  defp create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("Profile Error")
    |> put_description(reason)
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create main profile embed
  defp create_profile_embed(game_name, tag_line, platform, icon_id, solo_rank, double_up_rank) do
    # Format platform for URL (e.g. euw1 -> euw)
    platform_str = EmbedConstants.get_lolchess_platform(String.to_atom(platform))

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

    # Build description with region info
    description = "**Region:** #{String.upcase(platform)}"

    embed = %Nostrum.Struct.Embed{}
    |> put_title("#{game_name}##{tag_line}")
    |> put_url(lolchess_url)
    |> put_thumbnail("#{EmbedConstants.profile_icon_url()}#{icon_id || "0"}.png")
    |> put_description(description)

    # Add TFT Solo Ranked stats
    embed = case solo_rank do
      {:ok, rank_data} when is_map(rank_data) ->
        rank_tier = rank_data["tier"] || "UNRANKED"
        rank_emoji = EmbedConstants.rank_emoji(rank_tier)
        rank_division = rank_data["rank"] || ""
        lp = rank_data["leaguePoints"] || 0
        wins = rank_data["wins"] || 0
        losses = rank_data["losses"] || 0

        # Calculate win rate
        total_games = wins + losses
        win_rate = if total_games > 0, do: (wins / total_games * 100) |> Float.round(1), else: 0.0

        rank_text = "#{rank_emoji} #{rank_tier} #{rank_division} (#{lp} LP)"
        stats_text = "W/L: #{wins}/#{losses} (#{win_rate}% WR)"

        embed
        |> put_field("🏆 TFT Solo Ranked", rank_text, false)
        |> put_field("📊 Solo Stats", stats_text, false)

      _ ->
        embed
        |> put_field("🏆 TFT Solo Ranked", "#{EmbedConstants.rank_emoji("UNRANKED")} Unranked", false)
    end

    # Add TFT Double Up stats
    embed = case double_up_rank do
      {:ok, rank_data} when is_map(rank_data) ->
        rank_tier = rank_data["tier"] || "UNRANKED"
        rank_emoji = EmbedConstants.rank_emoji(rank_tier)
        rank_division = rank_data["rank"] || ""
        lp = rank_data["leaguePoints"] || 0
        wins = rank_data["wins"] || 0
        losses = rank_data["losses"] || 0

        # Calculate win rate
        total_games = wins + losses
        win_rate = if total_games > 0, do: (wins / total_games * 100) |> Float.round(1), else: 0.0

        rank_text = "#{rank_emoji} #{rank_tier} #{rank_division} (#{lp} LP)"
        stats_text = "W/L: #{wins}/#{losses} (#{win_rate}% WR)"

        embed
        |> put_field("👥 TFT Double Up", rank_text, false)
        |> put_field("📈 Double Up Stats", stats_text, false)

      _ ->
        embed
        |> put_field("👥 TFT Double Up", "#{EmbedConstants.rank_emoji("UNRANKED")} Unranked", false)
    end

    # Add footer and timestamp
    embed
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_color(0x1ABC9C) # Turquoise for profile
  end

  @impl true
  def options() do
    [
      %{
        type: :string,
        name: "summoner",
        description: "Select which linked summoner to view (optional)",
        required: false,
        autocomplete: true
      }
    ]
  end

  @impl true
  def type(), do: :slash
end