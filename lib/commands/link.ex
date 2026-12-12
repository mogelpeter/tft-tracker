defmodule Tft_tracker.Commands.Link do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.SummonerVerifier
  alias Tft_tracker.Helpers.DiscordHelpers
  alias Nostrum.Api

  @impl true
  def description(), do: "Link a TFT summoner to another Discord user (Admin only)"

  @impl true
  def command(interaction) do
    user_id = "#{interaction.user.id}"
    bot_owner_id = Application.get_env(:tft_tracker, :bot_owner_id)
    is_bot_owner = user_id == bot_owner_id
    is_bot_admin = GenServer.call(Tft_tracker.RedisWorker, {:is_bot_admin, user_id})

    if is_bot_owner || is_bot_admin do
      # User has admin permissions
      options = interaction.data.options
      |> Enum.map(&{&1.name, &1.value})
      |> Enum.into(%{})

      game_name = options["name"]
      tag_line = options["tag"]
      platform = options["region"]
      target_user = options["user"]
      target_user_id = "#{target_user}"
      guild_id = interaction.guild_id

      # Check if target user already has a tracked summoner (unless admin is bypassing)
      if not is_bot_owner do
        user_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, target_user_id, guild_id})
        if length(user_summoners) >= 1 do
          embed = create_limit_error_embed(target_user)
          [embeds: [embed], ephemeral: true]
        else
          # Continue with normal processing
          # Send immediate response first
          initial_embed = create_processing_embed(game_name, tag_line, target_user)
          response = [embeds: [initial_embed]]

          # Then process summoner in background
          Task.start(fn ->
            process_link_async(interaction, game_name, tag_line, platform, target_user_id, guild_id, user_id)
          end)

          # Respond immediately
          response
        end
      else
        # Bot owner can bypass limits
        # Send immediate response first
        initial_embed = create_processing_embed(game_name, tag_line, target_user)
        response = [embeds: [initial_embed]]

        # Then process summoner in background
        Task.start(fn ->
          process_link_async(interaction, game_name, tag_line, platform, target_user_id, guild_id, user_id)
        end)

        # Respond immediately
        response
      end
    else
      # No admin permissions
      embed = create_no_permission_embed()
      [embeds: [embed], ephemeral: true]
    end
  end

  # Process summoner linking asynchronously
  defp process_link_async(interaction, game_name, tag_line, platform, target_user_id, guild_id, admin_user_id) do
    # Short delay for initial response
    Process.sleep(500)

    case SummonerVerifier.verify_from_riot_name(game_name, tag_line, String.to_atom(platform)) do
      {:ok, puuid, summoner_id, icon_id} ->
        try do
          Logger.info("Admin #{admin_user_id} linking summoner #{game_name}##{tag_line} to user #{target_user_id}")

          # Prepare data for registration
          register_data = %{
            puuid: puuid,
            platform: platform,
            guild_id: guild_id,
            game_name: game_name,
            tag_line: tag_line,
            summoner_id: summoner_id,
            icon_id: icon_id,
            user_id: target_user_id, # Link to target user, not admin
            interaction_token: interaction.token,
            is_admin_link: true
          }

          # Use cast instead of call to avoid timeouts
          GenServer.cast(Tft_tracker.SummonersManager, {:register_summoner_async, register_data})

          # Don't update here, the SummonersManager will handle success updates
        catch
          :exit, reason ->
            Logger.error("Exit when linking summoner: #{inspect(reason)}")
            fail_embed = create_error_embed("Timeout when linking summoner. Please try again later.")
            Api.edit_interaction_response(interaction.token, %{embeds: [fail_embed]})
        end

      {:error, reason} ->
        Api.edit_interaction_response(interaction.token, %{embeds: [create_error_embed(reason)]})

      :no_summoner_found ->
        Logger.info("Summoner #{game_name}##{tag_line} not found on platform #{platform}")
        fail_embed = create_not_found_embed(game_name, tag_line, platform)
        Api.edit_interaction_response(interaction.token, %{embeds: [fail_embed]})
    end
  end

  # Create embed for processing
  defp create_processing_embed(game_name, tag_line, target_user) do
    %Nostrum.Struct.Embed{}
    |> put_title("<a:loading:1421800357494784083> Processing admin link...")
    |> put_description("Verifying and linking summoner \"**#{game_name}##{tag_line}**\" to <@#{target_user}>.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(0x3498DB) # Blue for processing
  end

  # Create embed for limit error
  defp create_limit_error_embed(target_user) do
    %Nostrum.Struct.Embed{}
    |> put_title("Tracking limit reached")
    |> put_description("<@#{target_user}> is already tracking one summoner. Only bot owners can override this limit.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create embed for successful linking
  def create_success_embed(game_name, tag_line, target_user) do
    %Nostrum.Struct.Embed{}
    |> put_title("✅ Admin Link Successful")
    |> put_description("Successfully linked summoner \"**#{game_name}##{tag_line}**\" to <@#{target_user}>.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.success_color())
  end

  # Create embed for linking error
  def create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("❌ Admin Link Error")
    |> put_description(reason)
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create embed when summoner not found
  defp create_not_found_embed(game_name, tag_line, platform) do
    %Nostrum.Struct.Embed{}
    |> put_title("Summoner not found")
    |> put_description("Summoner \"**#{game_name}##{tag_line}**\" was not found in **#{String.upcase(platform)}**.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create no permission embed
  defp create_no_permission_embed() do
    %Nostrum.Struct.Embed{}
    |> put_title("🚫 Access Denied")
    |> put_description("Only bot admins can link summoners to other users.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  @impl true
  def options() do
    [
      %{
        type: :string,
        name: "name",
        description: "The riot username before the tag name (e.g: abcdef#1234 => abcdef)",
        required: true
      },
      %{
        type: :string,
        name: "tag",
        description: "The riot tag after the username and the # (e.g: abcdef#1234 => 1234)",
        required: true
      },
      %{
        type: :string,
        name: "region",
        description: "The platform/region of the account",
        required: true,
        choices: [
          %{name: "BR", value: :br1},
          %{name: "EUNE", value: :eun1},
          %{name: "EUW", value: :euw1},
          %{name: "JP", value: :jp1},
          %{name: "KR", value: :kr},
          %{name: "LA1", value: :la1},
          %{name: "LA2", value: :la2},
          %{name: "NA", value: :na1},
          %{name: "OCE", value: :oc1},
          %{name: "TR", value: :tr1},
          %{name: "RU", value: :ru}
        ]
      },
      %{
        type: :user,
        name: "user",
        description: "The Discord user to link this summoner to",
        required: true
      }
    ]
  end

  @impl true
  def type(), do: :slash
end