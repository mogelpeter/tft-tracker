defmodule TftTracker.Discord.Commands.Removeadmin do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [private: 1]

  alias TftTracker.Discord.{Command, Permissions}
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Store

  @impl true
  def description, do: "Remove a bot admin (bot owner only)"

  @impl true
  def options,
    do: [%{type: :user, name: "user", description: "The bot admin to remove", required: true}]

  @impl true
  def run(interaction) do
    %{"user" => user} = Command.options(interaction)

    private(
      cond do
        not Permissions.bot_owner?(interaction) ->
          Reply.error("🚫 Access denied", "Only the bot owner can remove bot admins.")

        Store.remove_admin(user) ->
          Reply.success("✅ Admin removed", "<@#{user}> is no longer a bot admin.")

        true ->
          Reply.info("Not an admin", "<@#{user}> is not a bot admin.")
      end
    )
  end
end
