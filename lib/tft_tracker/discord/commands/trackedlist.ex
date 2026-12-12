defmodule TftTracker.Discord.Commands.Trackedlist do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [private: 1]

  alias TftTracker.Discord.Commands.Untrack
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Discord.Permissions
  alias TftTracker.Store

  @impl true
  def description, do: "List all tracked players of this server (server admins only)"

  @impl true
  def options, do: []

  @impl true
  def run(%{guild_id: guild_id} = interaction) do
    if Permissions.server_admin?(interaction),
      do: private(list(guild_id, Store.guild_players(guild_id))),
      else: private(Reply.error("🚫 Access denied", "You need the Administrator permission."))
  end

  defp list(_guild_id, []), do: Reply.info("Tracked players", "Nobody is tracked on this server.")

  defp list(guild_id, puuids) do
    members =
      puuids
      |> Enum.group_by(&Store.owner(&1, guild_id))
      |> Enum.map_join("\n\n", fn {owner, puuids} ->
        "<@#{owner}>:\n" <> Enum.map_join(puuids, "\n", &"• **#{Untrack.label(&1)}**")
      end)

    Reply.info(
      "Tracked players (#{length(puuids)})",
      "Remove one with `/untrack` and the suggestions.\n\n#{members}"
    )
  end
end
