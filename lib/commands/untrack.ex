defmodule Tft_tracker.Commands.Untrack do
  @behaviour Nosedrum.ApplicationCommand
  
  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers

  @impl true
  def description(), do: "Untrack TFT summoners that you are tracking"

  @impl true
  def command(interaction) do
    guild_id = interaction.guild_id
    user_id = "#{interaction.user.id}"
    
    # Get summoners tracked by the user
    user_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, user_id, guild_id})
    
    options = Map.new(interaction.data.options || [], &{&1.name, &1.value})

    case options do
      %{"summoner" => puuid} ->
        # Admins may remove any summoner of their own server.
        owner_id = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_owner, puuid, guild_id})

        if owner_id == user_id or
             (owner_id != nil and DiscordHelpers.has_admin_permission?(interaction)) do
          untrack_summoner(puuid, guild_id) ++ [ephemeral: true]
        else
          [embeds: [create_error_embed("You can only remove summoners that you are tracking.")], ephemeral: true]
        end

      _ ->
        case user_summoners do
          [] -> [embeds: [no_summoners_embed()], ephemeral: true]
          [puuid] -> untrack_summoner(puuid, guild_id) ++ [ephemeral: true]
          _ -> display_user_summoners(user_summoners) ++ [ephemeral: true]
        end
    end
  end

  @doc """
  Autocomplete choices: the user's own summoners, or all of the server's for admins.
  """
  def autocomplete(interaction) do
    guild_id = interaction.guild_id

    puuids =
      if DiscordHelpers.has_admin_permission?(interaction) do
        GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners})
        |> Enum.filter(fn puuid ->
          "#{guild_id}" in GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, puuid})
        end)
      else
        GenServer.call(
          Tft_tracker.RedisWorker,
          {:get_user_tracked_summoners, "#{interaction.user.id}", guild_id}
        )
      end

    typed =
      case interaction.data.options do
        [%{value: value} | _] when is_binary(value) -> String.downcase(value)
        _ -> ""
      end

    puuids
    |> Enum.map(fn puuid ->
      {name, tag} = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_nametag, puuid})
      platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
      %{name: "#{name}##{tag} (#{String.upcase(platform || "?")})", value: puuid}
    end)
    |> Enum.filter(&String.contains?(String.downcase(&1.name), typed))
    |> Enum.take(25)
  end

  defp no_summoners_embed() do
    %Nostrum.Struct.Embed{}
    |> put_title("No tracked summoners")
    |> put_description("You are not currently tracking any summoners on this server.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.info_color())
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
      
      Use `/untrack` and pick a summoner from the suggestions.
      """
    
    embed = %Nostrum.Struct.Embed{}
      |> put_title("TFT Tracking List")
      |> put_description(description)
      |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
      |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
      |> put_color(DiscordHelpers.info_color())
    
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
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.success_color())
  end

  # Create embed for error
  defp create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("Error removing summoner")
    |> put_description(reason)
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end
  

  @impl true
  def options() do
    [
      %{
        type: :string,
        name: "summoner",
        description: "The summoner to remove",
        required: false,
        autocomplete: true
      }
    ]
  end

  @impl true
  def type(), do: :slash
end
