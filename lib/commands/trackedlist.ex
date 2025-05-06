defmodule Tft_tracker.Commands.Trackedlist do
  require Logger
  @behaviour Nosedrum.ApplicationCommand
  
  import Nostrum.Struct.Embed
  import Bitwise  # Import Bitwise module for bit operations
  alias Nostrum.Api

  # Color codes for embeds
  @info_color 3447003    # Blue
  @error_color 12336438  # Red/Orange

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
      [embeds: [embed], ephemeral: true]
    else
      # No admin permissions
      embed = %Nostrum.Struct.Embed{}
        |> put_title("No permission")
        |> put_description("You need Administrator permissions to use this command.")
        |> put_footer("TFT Tracker", get_bot_avatar_url())
        |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
        |> put_color(@error_color)
      
      [embeds: [embed], ephemeral: true]
    end
  end
  
  # Check if user has admin permissions
  defp has_admin_permission?(interaction) do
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
              (role.permissions &&& admin_permission) != 0
            end)
          _ -> false
        end
        
        is_guild_owner? || has_admin_role?
      _ -> false
    end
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
        
        # Get username if possible
        owner_name = case Api.get_user(String.to_integer(owner_id)) do
          {:ok, user} -> "#{user.username}"
          _ -> owner_id  # Fallback to ID if user not found
        end
        
        [{puuid, name, tag, platform, owner_id, owner_name} | acc]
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
      # Sort by users
      summoners_by_user = Enum.group_by(tracked_summoners, fn {_, _, _, _, owner_id, _} -> owner_id end)
      
      # Format information about each user and their summoners
      users_text = Enum.map_join(summoners_by_user, "\n\n", fn {owner_id, summoners} ->
        # Use username of first summoner (all have same owner)
        {_, _, _, _, _, owner_name} = List.first(summoners)
        
        # Format summoners for this user
        summoners_text = Enum.map_join(summoners, "\n", fn {puuid, name, tag, platform, _, _} ->
          "• **#{name}##{tag}** (#{String.upcase(platform)}) - `/untrack summoner:#{puuid}`"
        end)
        
        # Information about user and their summoners
        "<@#{owner_id}> (#{owner_name}):\n#{summoners_text}"
      end)
      
      """
      **Tracked summoners on this server:**
      
      #{users_text}
      
      To remove a summoner, copy the corresponding command from the list.
      """
    end
    
    # Number of tracked summoners and users
    unique_users = tracked_summoners 
      |> Enum.map(fn {_, _, _, _, owner_id, _} -> owner_id end) 
      |> Enum.uniq() 
      |> length()
    
    %Nostrum.Struct.Embed{}
    |> put_title("TFT Tracking Overview")
    |> put_description(description)
    |> put_footer("TFT Tracker • #{length(tracked_summoners)} Summoners • #{unique_users} Users", get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(@info_color)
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
  def options(), do: []

  @impl true
  def type(), do: :slash
end
