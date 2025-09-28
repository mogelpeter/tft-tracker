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

      3 -> # MESSAGE_COMPONENT
        handle_component_interaction(interaction)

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

  # Handle component interactions (buttons, select menus, etc.)
  defp handle_component_interaction(interaction) do
    custom_id = interaction.data.custom_id

    case custom_id do
      "profile_summoner_select" ->
        handle_profile_summoner_select(interaction)

      _ ->
        # Unknown component interaction
        Nostrum.Api.create_interaction_response(interaction, %{
          type: 4, # CHANNEL_MESSAGE_WITH_SOURCE
          data: %{content: "Unknown interaction.", flags: 64} # EPHEMERAL
        })
    end
  end

  # Handle profile summoner selection from dropdown
  defp handle_profile_summoner_select(interaction) do
    selected_puuid = List.first(interaction.data.values)

    # Acknowledge the component interaction first
    Nostrum.Api.create_interaction_response(interaction, %{
      type: 6 # DEFERRED_UPDATE_MESSAGE
    })

    # Then process the profile display in background
    Task.start(fn ->
      Tft_tracker.Commands.Profile.show_summoner_profile(interaction, selected_puuid)
    end)
  end
  
  def handle_event(_), do: :noop
end
