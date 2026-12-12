defmodule Tft_tracker.Commands.Trackedlist do
  @behaviour Nosedrum.ApplicationCommand
  
  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers

  @impl true
  def description(), do: "Display all tracked summoners on this server (Admin only)"

  @impl true
  def command(interaction) do
    guild_id = interaction.guild_id
    
    # Check admin permission
    if has_admin_permission?(interaction) do
      # Get all summoners and collect information
      embed = display_all_tracked_summoners(guild_id)
      
      # Send response as ephemeral
      [embeds: [embed], flags: 64] # 64 = EPHEMERAL flag
    else
      # No admin permissions
      embed = %Nostrum.Struct.Embed{}
        |> put_title("No permission")
        |> put_description("You need Administrator permissions to use this command.")
        |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
        |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
        |> put_color(DiscordHelpers.error_color())
      
      [embeds: [embed], flags: 64] # 64 = EPHEMERAL flag
    end
  end
  
  # Check if user has admin permissions
  defp has_admin_permission?(interaction) do
    DiscordHelpers.has_admin_permission?(interaction)
  end
  
  defp display_all_tracked_summoners(guild_id) do
    # Get all summoners
    all_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners})
    
    # Filter by server
    tracked_summoners = Enum.reduce(all_summoners, [], fn puuid, acc ->
      guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, puuid})
      
      if "#{guild_id}" in guild_ids do
        platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
        {name, tag} = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_nametag, puuid})
        
        # Get PUUID of owner
        owner_id = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_owner, puuid, guild_id})
        
        [{puuid, name, tag, platform, owner_id} | acc]
      else
        acc
      end
    end)
    
    # Create embed with detailed information
    create_trackedlist_embed(tracked_summoners)
  end

  defp create_trackedlist_embed(tracked_summoners) do
    description = if Enum.empty?(tracked_summoners) do
      "No summoners are being tracked on this server."
    else
      users_text =
        tracked_summoners
        |> Enum.group_by(fn {_, _, _, _, owner_id} -> owner_id end)
        |> Enum.map_join("\n\n", fn {owner_id, summoners} ->
          summoners_text =
            Enum.map_join(summoners, "\n", fn {_puuid, name, tag, platform, _} ->
              "• **#{name}##{tag}** (#{String.upcase(platform)})"
            end)

          "<@#{owner_id}>:\n#{summoners_text}"
        end)

      # Discord rejects descriptions above 4096 characters.
      String.slice("""
      **Tracked summoners on this server:**

      #{users_text}

      To remove one, use `/untrack` and pick it from the suggestions.
      """, 0, 4096)
    end

    # Number of tracked summoners and users
    unique_users = tracked_summoners 
      |> Enum.map(fn {_, _, _, _, owner_id} -> owner_id end) 
      |> Enum.uniq() 
      |> length()
    
    %Nostrum.Struct.Embed{}
    |> put_title("TFT Tracking Overview")
    |> put_description(description)
    |> put_footer("TFT Tracker • #{length(tracked_summoners)} Summoners • #{unique_users} Users", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.info_color())
  end
  

  @impl true
  def options(), do: []

  @impl true
  def type(), do: :slash
end
