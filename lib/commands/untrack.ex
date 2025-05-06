defmodule Tft_tracker.Commands.Untrack do
  require Logger
  @behaviour Nosedrum.ApplicationCommand
  
  import Nostrum.Struct.Embed
  alias Nostrum.Api

  # Color codes for embeds
  @info_color 3447003    # Blue
  @success_color 7982667 # Green 
  @error_color 12336438  # Red/Orange

  @impl true
  def description(), do: "Untrack TFT summoners that you are tracking"

  @impl true
  def command(interaction) do
    guild_id = interaction.guild_id
    user_id = "#{interaction.user.id}"
    
    # Update untrack command to show current summoner list
    # This happens asynchronously to not delay response time
    Task.start(fn ->
      Tft_tracker.CommandRegistryManager.update_untrack_command_for_user(guild_id, user_id)
    end)
    
    # Get summoners tracked by the user
    user_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, user_id, guild_id})
    
    if Enum.empty?(user_summoners) do
      # User is not tracking any summoners
      embed = %Nostrum.Struct.Embed{}
        |> put_title("No tracked summoners")
        |> put_description("You are not currently tracking any summoners on this server.")
        |> put_footer("TFT Tracker", get_bot_avatar_url())
        |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
        |> put_color(@info_color)
      
      [embeds: [embed], ephemeral: true]
    else
      # Check if options were provided
      options = case interaction.data.options do
        nil -> %{}  # If no options, use empty map
        options_list -> 
          options_list
          |> Enum.map(&{&1.name, &1.value})
          |> Enum.into(%{})
      end
      
      # Check if a summoner was specified or just showing the list
      response = case options do
        %{"summoner" => summoner_puuid} ->
          # Check if this summoner belongs to the user
          if summoner_puuid in user_summoners do
            untrack_summoner(summoner_puuid, guild_id)
          else
            # Summoner doesn't belong to this user
            embed = create_error_embed("You can only remove summoners that you are tracking.")
            [embeds: [embed]]
          end
          
        _ ->
          # If only one summoner is tracked, remove it automatically
          if length(user_summoners) == 1 do
            summoner_puuid = List.first(user_summoners)
            untrack_summoner(summoner_puuid, guild_id)
          else
            # Otherwise display list
            display_user_summoners(user_summoners)
          end
      end
      
      # Send response as ephemeral
      response ++ [ephemeral: true]
    end
  end
  
  defp display_user_summoners(user_summoners) do
    # Get data for each summoner
    summoners_info = Enum.map(user_summoners, fn puuid ->
      platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
      {name, tag} = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_nametag, puuid})
      {puuid, name, tag, platform}
    end)
    
    # Create embed with summoner information
    description = 
      """
      **Your tracked summoners:**
      
      #{format_summoners_list(summoners_info)}
      
      Use `/untrack summoner:<selection>` to remove a summoner.
      """
    
    embed = %Nostrum.Struct.Embed{}
      |> put_title("TFT Tracking List")
      |> put_description(description)
      |> put_footer("TFT Tracker", get_bot_avatar_url())
      |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
      |> put_color(@info_color)
    
    [embeds: [embed]]
  end
  
  defp format_summoners_list(summoners) do
    Enum.map_join(summoners, "\n", fn {_puuid, name, tag, platform} ->
      "**#{name}##{tag}** (#{String.upcase(platform)})"
    end)
  end

  defp untrack_summoner(puuid, guild_id) do
    platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
    {name, tag} = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_nametag, puuid})
    
    # Remove summoner
    case GenServer.call(Tft_tracker.RedisWorker, {:unregister_summoner, puuid, String.to_atom(platform), guild_id}) do
      :ok ->
        embed = create_success_embed(name, tag)
        [embeds: [embed]]
        
      {:error, reason} ->
        embed = create_error_embed(reason)
        [embeds: [embed]]
    end
  end

  # Create embed for successful removal
  defp create_success_embed(game_name, tag_line) do
    %Nostrum.Struct.Embed{}
    |> put_title("Summoner Untracked")
    |> put_description("Successfully stopped tracking \"**#{game_name}##{tag_line}**\".")
    |> put_footer("TFT Tracker", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(@success_color)
  end

  # Create embed for error
  defp create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("Error removing summoner")
    |> put_description(reason)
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
        name: "summoner",
        description: "The summoner to remove",
        required: false
      }
    ]
  end

  @impl true
  def type(), do: :slash
end
