defmodule TftTracker.Discord.Commands.Addadmin do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [private: 1]

  alias TftTracker.Discord.{Command, Permissions}
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Store

  @impl true
  def description, do: "Add a bot admin (bot owner only)"

  @impl true
  def options,
    do: [%{type: :user, name: "user", description: "The new bot admin", required: true}]

  @impl true
  def run(interaction) do
    %{"user" => user} = Command.options(interaction)

    private(
      cond do
        not Permissions.bot_owner?(interaction) ->
          Reply.error("🚫 Access denied", "Only the bot owner can add bot admins.")

        Store.add_admin(user) ->
          Reply.success("✅ Admin added", "<@#{user}> is now a bot admin.")

        true ->
          Reply.info("Already an admin", "<@#{user}> is already a bot admin.")
      end
    )
  end
end
