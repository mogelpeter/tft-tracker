defmodule TftTracker.Discord.Commands.Import do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  alias TftTracker.Discord.{Command, Permissions}
  alias TftTracker.{Store, Tracking}
  require Logger

  @max_bytes 1_000_000

  @impl true
  def description, do: "Load a database export file (bot owner only)"

  @impl true
  def options do
    [%{type: :attachment, name: "file", description: "File created by /export", required: true}]
  end

  @impl true
  def run(interaction) do
    if Permissions.bot_owner?(interaction) do
      %{"file" => id} = Command.options(interaction)
      file = interaction.data.resolved.attachments[id]

      if file.size > @max_bytes,
        do: answer("That file is too large for an export."),
        else: {:later, answer("Importing..."), fn -> answer(import_file(file.url)) end}
    else
      answer("Only the bot owner can import a database.")
    end
  end

  defp import_file(url) do
    with {:ok, %{status: 200, body: json}} <- Req.get(url, decode_body: false),
         {:ok, counts} <- Store.import(json) do
      Tracking.start_all()
      Logger.info("Database import: #{inspect(counts)}")

      "Imported #{counts.summoners} players, #{counts.channels} alert channels and " <>
        "#{counts.admins} bot admins. Players only work with the same Riot application " <>
        "they were exported from."
    else
      {:error, reason} when is_binary(reason) ->
        "Import failed: #{reason}"

      other ->
        Logger.error("Import failed: #{inspect(other)}")
        "Import failed: the file could not be downloaded."
    end
  end

  defp answer(text), do: %{content: text, ephemeral: true}
end
