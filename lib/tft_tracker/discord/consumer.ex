defmodule TftTracker.Discord.Consumer do
  @moduledoc "Handles the events Discord sends. Nostrum runs every event in its own process."
  use Nostrum.Consumer

  alias TftTracker.Discord.{Buttons, Commands}
  alias TftTracker.Safely
  require Logger

  @command 2
  @component 3
  @autocomplete 4

  # A crash here would restart the consumer and lose events.
  @impl true
  def handle_event({name, _, _} = event), do: Safely.run("Event #{name}", fn -> handle(event) end)

  defp handle({:READY, %{guilds: guilds}, _}) do
    Logger.notice("Logged in to Discord, #{length(guilds)} servers")
    Nostrum.Api.update_status(:online, "Teamfight Tactics")
    Commands.clear_global()
    Enum.each(guilds, &Commands.register(&1.id))
  end

  # The bot was invited while it was running.
  defp handle({:GUILD_CREATE, guild, _}), do: Commands.register(guild.id)

  defp handle({:INTERACTION_CREATE, %{type: @command} = interaction, _}),
    do: Commands.run(interaction)

  defp handle({:INTERACTION_CREATE, %{type: @autocomplete} = interaction, _}),
    do: Commands.autocomplete(interaction)

  defp handle({:INTERACTION_CREATE, %{type: @component} = interaction, _}),
    do: Buttons.press(interaction)

  defp handle(_), do: :noop
end
