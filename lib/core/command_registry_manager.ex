defmodule Tft_tracker.CommandRegistryManager do
  @moduledoc """
  Manages the dynamic registration of slash commands based on user context.
  """
  require Logger
  alias Nostrum.Api
  alias Tft_tracker.Commands.Untrack

  @doc """
  Updates the untrack command for a specific guild and user, adding choices based on their tracked summoners.
  """
  def update_untrack_command_for_user(guild_id, user_id) do
    Logger.info("Updating untrack command for user #{user_id} in guild #{guild_id}")
    
    # Holen der aktuellen vom Benutzer getrackten Summoners
    user_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, user_id, guild_id})
    
    # Erstellen der Auswahlmöglichkeiten für die Dropdown-Liste
    choices = create_summoner_choices(user_summoners)
    
    # Erstellen der Command-Struktur mit den aktualisierten Auswahlmöglichkeiten
    command = %{
      name: "untrack",
      description: Untrack.description(),
      type: 1, # CHAT_INPUT
      options: [
        %{
          name: "summoner",
          description: "Der zu entfernende Summoner",
          type: 3, # STRING
          required: false,
          choices: choices
        }
      ]
    }
    
    # Command für die Guild neu registrieren
    register_command_for_guild(command, guild_id)
  end
  
  defp create_summoner_choices(user_summoners) do
    # Maximal 25 Choices erlaubt von Discord
    Enum.reduce(Enum.take(user_summoners, 25), [], fn puuid, acc ->
      {name, tag} = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_nametag, puuid})
      platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})
      
      display_name = "#{name}##{tag} (#{String.upcase(platform)})"
      
      # Maximal 100 Zeichen für den Namen
      display_name = if String.length(display_name) > 100 do
        String.slice(display_name, 0, 97) <> "..."
      else
        display_name
      end
      
      # Eine Choice hinzufügen
      [%{name: display_name, value: puuid} | acc]
    end)
    |> Enum.reverse() # Die neuesten zuerst
  end
  
  defp register_command_for_guild(command, guild_id) do
    application_id = Nostrum.Cache.Me.get().id
    url = "/applications/#{application_id}/guilds/#{guild_id}/commands"
    
    case Api.request(:post, url, command) do
      {:ok, _response} ->
        Logger.info("Successfully updated untrack command for guild #{guild_id}")
        :ok
      {:error, error} ->
        Logger.error("Failed to update untrack command: #{inspect(error)}")
        {:error, error}
    end
  end
end
