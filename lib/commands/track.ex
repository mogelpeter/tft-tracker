defmodule Tft_tracker.Commands.Track do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.SummonerVerifier
  alias Nostrum.Api

  # Color codes for embeds
  @success_color 7982667   # Green for success
  @error_color 12336438    # Red/Orange for error

  @impl true
  def description(), do: "Register and start tracking a TFT summoner from his Riot ID"

  @impl true
  def command(interaction) do
    options = interaction.data.options
    |> Enum.map(&{&1.name, &1.value})
    |> Enum.into(%{})

    game_name = options["game_name"]
    tag_line = options["tag_line"]
    user_id = "#{interaction.user.id}"
    guild_id = interaction.guild_id

    # Check if user has reached limit (except for admins)
    if !is_admin?(interaction) && has_reached_limit?(user_id, guild_id) do
      embed = create_limit_error_embed()
      [embeds: [embed]]
    else
      # Send immediate response first
      initial_embed = create_processing_embed(game_name, tag_line)
      response = [embeds: [initial_embed]]
      
      # Then process summoner in background
      Task.start(fn ->
        process_summoner_async(interaction, game_name, tag_line, options["platform"], user_id) 
      end)
      
      # Respond immediately
      response
    end
  end

  # Process summoner registration asynchronously
  defp process_summoner_async(interaction, game_name, tag_line, platform, user_id) do
    # Short delay for initial response
    Process.sleep(500)
    
    case SummonerVerifier.verify_from_riot_name(game_name, tag_line, String.to_atom(platform)) do
      {:ok, puuid, summoner_id} ->
        # Since we already sent an initial response, we must now use edit_interaction_response
        try do
          Logger.info("Verified summoner #{game_name}##{tag_line}, now registering...")
          
          # Prepare data for registration
          register_data = %{
            puuid: puuid,
            platform: platform,
            guild_id: interaction.guild_id,
            game_name: game_name,
            tag_line: tag_line,
            summoner_id: summoner_id,
            user_id: user_id,
            interaction_token: interaction.token
          }
          
          # Use cast instead of call to avoid timeouts
          GenServer.cast(Tft_tracker.SummonersManager, {:register_summoner_async, register_data})
          
          # Don't update here, the SummonersManager will handle success updates
        catch
          :exit, reason ->
            # On error, respond to user
            Logger.error("Exit when registering summoner: #{inspect(reason)}")
            fail_embed = create_error_embed("Timeout when registering summoner. Please try again later.")
            # CORRECTION: Pass as Map instead of tuple
            Api.edit_interaction_response(interaction.token, %{embeds: [fail_embed]})
        end
        
      :no_summoner_found ->
        # Summoner not found, update response
        Logger.info("Summoner #{game_name}##{tag_line} not found on platform #{platform}")
        fail_embed = create_not_found_embed(game_name, tag_line, platform)
        # CORRECTION: Pass as Map instead of tuple
        Api.edit_interaction_response(interaction.token, %{embeds: [fail_embed]})
    end
  end

  # Check if user has reached limit (1 summoner per user)
  defp has_reached_limit?(user_id, guild_id) do
    tracked_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, user_id, guild_id})
    length(tracked_summoners) >= 1
  end

  # Check if user has admin permissions
  defp is_admin?(interaction) do
    admin_permission = 0x8  # Bitflag for Administrator permission (8 decimal)
    
    case interaction.member do
      %{roles: member_roles, user_id: user_id} ->
        # Check if user is guild owner
        is_guild_owner? = case Api.get_guild(interaction.guild_id) do
          {:ok, guild} -> guild.owner_id == user_id
          _ -> false
        end
        
        # Check if user has admin roles
        has_admin_role? = case Api.get_guild_roles(interaction.guild_id) do
          {:ok, guild_roles} ->
            # Find user's roles
            user_roles = Enum.filter(guild_roles, fn role ->
              "#{role.id}" in Enum.map(member_roles, &"#{&1}")
            end)
            
            # Check if any role has admin permissions
            Enum.any?(user_roles, fn role ->
              import Bitwise
              (role.permissions &&& admin_permission) != 0
            end)
          _ -> false
        end
        
        is_guild_owner? || has_admin_role?
      _ -> false
    end
  end

  # Create embed for processing
  defp create_processing_embed(game_name, tag_line) do
    %Nostrum.Struct.Embed{}
    |> put_title("Processing request...")
    |> put_description("Verifying and registering summoner \"**#{game_name}##{tag_line}**\".")
    |> put_footer("TFT Tracker", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(0x3498DB) # Blue for processing
  end

  # Create embed for limit error
  defp create_limit_error_embed() do
    %Nostrum.Struct.Embed{}
    |> put_title("Tracking limit reached")
    |> put_description("You're already tracking one summoner. Please remove your current summoner with `/untrack` before adding a new one.")
    |> put_footer("TFT Tracker", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(@error_color)
  end

  # These functions must be public so SummonersManager can access them
  
  # Create embed for successful tracking activation
  @doc """
  Creates a success embed for tracking activation.
  """
  def create_success_embed(game_name, tag_line) do
    %Nostrum.Struct.Embed{}
    |> put_title("Summoner tracking started")
    |> put_description("Successfully started tracking \"**#{game_name}##{tag_line}**\".")
    |> put_footer("TFT Tracker", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(@success_color)
  end

  # Create embed for tracking error
  @doc """
  Creates an error embed for tracking failure.
  """
  def create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("Tracking error")
    |> put_description(reason)
    |> put_footer("TFT Tracker", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(@error_color)
  end

  # Create embed when player not found
  defp create_not_found_embed(game_name, tag_line, platform) do
    %Nostrum.Struct.Embed{}
    |> put_title("Summoner not found")
    |> put_description("Summoner \"**#{game_name}##{tag_line}**\" was not found in **#{String.upcase(platform)}**.")
    |> put_footer("TFT Tracker", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(@error_color)
  end
  
  # Get bot avatar URL
  defp get_bot_avatar_url() do
    case Api.get_current_user() do
      {:ok, user} ->
        avatar_hash = user.avatar
        user_id = user.id
        "https://cdn.discordapp.com/avatars/#{user_id}/#{avatar_hash}.png"
      _ ->
        nil  # If avatar URL cannot be retrieved
    end
  end

  @impl true
  def options() do
    [
      %{
        type: :string,
        name: "game_name",
        description: "The riot username before the tag name to start to track. (e.g: abcdef#1234 => abcdef)",
        required: true
      },
      %{
        type: :string,
        name: "tag_line",
        description: "The riot tag after the username and the # to start to track. (e.g: abcdef#1234 => 1234)",
        required: true
      },
      %{
        type: :string,
        name: "platform",
        description: "The platform/region of the account to track.",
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
          %{name: "RU", value: :ru1}
        ]
      }
    ]
  end

  @impl true
  def type(), do: :slash
end
