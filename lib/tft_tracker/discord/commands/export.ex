defmodule TftTracker.Discord.Commands.Export do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  alias TftTracker.Discord.Permissions
  alias TftTracker.Store

  @impl true
  def description, do: "Download the database as a file (bot owner only)"

  @impl true
  def options, do: []

  @impl true
  def run(interaction) do
    if Permissions.bot_owner?(interaction) do
      {:ok, json} = Store.export()

      %{
        content: "Database export. Load it on the other bot with `/import`.",
        files: [%{name: "tft-tracker-export-#{Date.utc_today()}.json", body: json}],
        ephemeral: true
      }
    else
      %{content: "Only the bot owner can export the database.", ephemeral: true}
    end
  end
end
