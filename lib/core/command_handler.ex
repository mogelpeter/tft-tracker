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
    # Wenn es sich um einen untrack-Befehl handelt, aktualisieren wir die Befehlsregistrierung
    if interaction.data.name == "untrack" && interaction.data.type == 1 do # CHAT_INPUT type
      # Aufruf des CommandRegistryManager, um den Befehl zu aktualisieren
      Task.start(fn ->
        Tft_tracker.CommandRegistryManager.update_untrack_command_for_user(
          interaction.guild_id, 
          "#{interaction.user.id}"
        )
      end)
    end
    
    # Normales Handling durch Nosedrum fortsetzen
    Dispatcher.handle_interaction(interaction)
  end
  
  def handle_event(_), do: :noop
end
