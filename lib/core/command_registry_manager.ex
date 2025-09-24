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
    
    # Get current tracked summoners for the user
    user_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_user_tracked_summoners, user_id, guild_id})

    # Create choices for the dropdown list
    choices = create_summoner_choices(user_summoners)

    # Create command structure with updated choices
    command = %{
      name: "untrack",
      description: Untrack.description(),
      type: 1, # CHAT_INPUT
      options: [
        %{
          name: "summoner",
          description: "The summoner to remove",
          type: 3, # STRING
          required: false,
          choices: choices
        }
      ]
    }
    
    # Re-register command for the guild
    register_command_for_guild(command, guild_id)
  end
  
  defp create_summoner_choices(user_summoners) do
    # Maximum 25 choices allowed by Discord
    Enum.reduce(Enum.take(user_summoners, 25), [], fn puuid, acc ->
      {name, tag} = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_nametag, puuid})
      platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid})

      display_name = "#{name}##{tag} (#{String.upcase(platform)})"

      # Maximum 100 characters for the name
      display_name = if String.length(display_name) > 100 do
        String.slice(display_name, 0, 97) <> "..."
      else
        display_name
      end

      # Add choice
      [%{name: display_name, value: puuid} | acc]
    end)
    |> Enum.reverse() # Latest first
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
