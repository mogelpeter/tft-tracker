defmodule Tft_tracker.Commands.Export do
  @behaviour Nosedrum.ApplicationCommand

  @impl true
  def description(), do: "Download the database as a file (Bot Owner only)"

  @impl true
  def command(interaction) do
    if Tft_tracker.Helpers.DiscordHelpers.bot_owner?(interaction) do
      {:ok, json} = GenServer.call(Tft_tracker.RedisWorker, :export_database)
      name = "tft-tracker-export-#{Date.utc_today()}.json"

      [
        content: "Database export. Load it on the other bot with `/import`.",
        files: [%{name: name, body: json}],
        ephemeral: true
      ]
    else
      [content: "Only the bot owner can export the database.", ephemeral: true]
    end
  end

  @impl true
  def options(), do: []

  @impl true
  def type(), do: :slash
end
