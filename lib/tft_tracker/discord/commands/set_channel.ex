defmodule TftTracker.Discord.Commands.SetChannel do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [public: 1, private: 1]

  alias TftTracker.Discord.{Command, Messages, Permissions}
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Store

  @impl true
  def description, do: "Choose the channel for game alerts (server admins only)"

  @impl true
  def options do
    [
      %{
        type: :channel,
        name: "channel",
        description: "Channel to post alerts in",
        required: true,
        # Text and announcement channels.
        channel_types: [0, 5]
      }
    ]
  end

  @impl true
  def run(interaction) do
    if Permissions.server_admin?(interaction) do
      %{"channel" => channel_id} = Command.options(interaction)

      {:later, public(Reply.loading("Checking the channel...", "<##{channel_id}>")),
       fn -> public(set(interaction.guild_id, to_integer(channel_id))) end}
    else
      private(Reply.error("🚫 Access denied", "You need the Administrator permission."))
    end
  end

  # Posting is the only real test of the permissions. Without it, a wrong setup would only show
  # when alerts are missing.
  defp set(guild_id, channel_id) do
    test = Reply.plain("✅ Game results of tracked players will be posted here.")

    case Messages.post([channel_id], test) do
      {[_], []} ->
        Store.set_channel(guild_id, channel_id)
        Reply.success("Alert channel set", "Alerts will be posted in <##{channel_id}>.")

      _ ->
        Reply.error("Channel not set", """
        I cannot post in <##{channel_id}>. Please give me these permissions there and try again:
        **View Channel**, **Send Messages**, **Embed Links** and **Attach Files**.
        """)
    end
  end

  defp to_integer(id) when is_integer(id), do: id
  defp to_integer(id), do: String.to_integer(id)
end
