defmodule Tft_tracker.Commands.Import do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  alias Nostrum.Api

  @max_bytes 1_000_000

  @impl true
  def description(), do: "Load a database export file (Bot Owner only)"

  @impl true
  def command(interaction) do
    if Tft_tracker.Helpers.DiscordHelpers.bot_owner?(interaction) do
      [%{value: id} | _] = interaction.data.options
      attachment = interaction.data.resolved.attachments[id]

      if attachment.size > @max_bytes do
        [content: "That file is too large for an export.", ephemeral: true]
      else
        # Downloading can exceed Discord's 3 second reply window, so answer first.
        Task.start(fn -> run(interaction.token, attachment.url) end)
        [content: "Importing...", ephemeral: true]
      end
    else
      [content: "Only the bot owner can import a database.", ephemeral: true]
    end
  end

  defp run(token, url) do
    Process.sleep(500)

    message =
      with {:ok, %{status: 200, body: body}} <- Req.get(url, decode_body: false),
           {:ok, counts} <- GenServer.call(Tft_tracker.RedisWorker, {:import_database, body}, 15_000) do
        Tft_tracker.SummonersManager.restart_all_summoners()
        Logger.info("Database import: #{inspect(counts)}")

        "Imported #{counts.summoners} players, #{counts.channels} alert channels and " <>
          "#{counts.admins} bot admins. Players only work with the same Riot application " <>
          "they were exported from."
      else
        {:error, reason} when is_binary(reason) -> "Import failed: #{reason}"
        other ->
          Logger.error("Import failed: #{inspect(other)}")
          "Import failed: the file could not be downloaded."
      end

    Api.edit_interaction_response(token, %{content: message})
  end

  @impl true
  def options() do
    [%{type: :attachment, name: "file", description: "File created by /export", required: true}]
  end

  @impl true
  def type(), do: :slash
end
