defmodule Tft_tracker.CommandHandler do
  use Nostrum.Consumer
  require Logger

  alias Tft_tracker.Consumer
  alias Nosedrum.Storage.Dispatcher

  # Because we're shifting almost all the work of handling commands off to Nosedrum
  # we don't need to do anything more than load our commands, then pass any interaction_create
  # messages off to Nosedrum.Storage.Dispatcher
  def handle_event({:READY, data, _ws_state}), do: Consumer.Ready.handle(data)
  
  def handle_event({:INTERACTION_CREATE, interaction, _}) do
    case interaction.type do
      4 -> # APPLICATION_COMMAND_AUTOCOMPLETE
        handle_autocomplete(interaction)

      2 -> # APPLICATION_COMMAND
        # If it's an untrack command, update command registration
        if interaction.data.name == "untrack" && interaction.data.type == 1 do # CHAT_INPUT type
          # Update the command registry to show current tracked summoners
          Task.start(fn ->
            Tft_tracker.CommandRegistryManager.update_untrack_command_for_user(
              interaction.guild_id,
              "#{interaction.user.id}"
            )
          end)
        end

        # Continue with normal handling via Nosedrum
        Dispatcher.handle_interaction(interaction)

      _ ->
        # Other interaction types, handle normally
        Dispatcher.handle_interaction(interaction)
    end
  end

  # Handle autocomplete requests
  defp handle_autocomplete(interaction) do
    command_name = interaction.data.name
    user_id = "#{interaction.user.id}"
    guild_id = interaction.guild_id

    case command_name do
      "profile" ->
        handle_profile_autocomplete(interaction, user_id, guild_id)

      "removeadmin" ->
        handle_removeadmin_autocomplete(interaction, user_id)

      _ ->
        # No autocomplete for this command
        Nostrum.Api.create_interaction_response(interaction, %{
          type: 8, # APPLICATION_COMMAND_AUTOCOMPLETE_RESULT
          data: %{choices: []}
        })
    end
  end

  # Handle profile command autocomplete for summoner selection
  defp handle_profile_autocomplete(interaction, user_id, guild_id) do
    summoner_details = GenServer.call(Tft_tracker.RedisWorker, {:get_user_summoner_details, user_id, guild_id})

    choices = Enum.map(summoner_details, fn summoner ->
      %{
        name: summoner.display_name,
        value: summoner.puuid
      }
    end)

    Nostrum.Api.create_interaction_response(interaction, %{
      type: 8, # APPLICATION_COMMAND_AUTOCOMPLETE_RESULT
      data: %{choices: choices}
    })
  end

  # Handle removeadmin command autocomplete for admin selection
  defp handle_removeadmin_autocomplete(interaction, user_id) do
    bot_owner_id = Application.get_env(:tft_tracker, :bot_owner_id)

    if user_id == bot_owner_id do
      admin_list = GenServer.call(Tft_tracker.RedisWorker, {:get_bot_admins})

      choices = Enum.map(admin_list, fn admin_id ->
        # Try to get user info, fallback to ID if not available
        display_name = case Nostrum.Api.get_user(admin_id) do
          {:ok, user} -> "#{user.username}##{user.discriminator}"
          _ -> admin_id
        end

        %{
          name: display_name,
          value: admin_id
        }
      end)

      Nostrum.Api.create_interaction_response(interaction, %{
        type: 8, # APPLICATION_COMMAND_AUTOCOMPLETE_RESULT
        data: %{choices: choices}
      })
    else
      # Not bot owner, no choices
      Nostrum.Api.create_interaction_response(interaction, %{
        type: 8, # APPLICATION_COMMAND_AUTOCOMPLETE_RESULT
        data: %{choices: []}
      })
    end
  end
  
  def handle_event(_), do: :noop
end
