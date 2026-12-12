defmodule TftTracker.Discord.Commands.Link do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [public: 1, private: 1]

  alias TftTracker.Discord.{Command, Permissions}
  alias TftTracker.Discord.Commands.Track
  alias TftTracker.Discord.Embeds.Reply

  @impl true
  def description, do: "Track a TFT player for another member (bot admins only)"

  @impl true
  def options do
    Track.player_options("name", "tag", "region") ++
      [%{type: :user, name: "user", description: "Member to link the player to", required: true}]
  end

  @impl true
  def run(interaction) do
    if Permissions.bot_admin?(interaction) do
      %{"name" => name, "tag" => tag, "region" => region, "user" => user} =
        Command.options(interaction)

      # Only a bot admin may move a player from one member to another.
      opts = [transfer: true] ++ if(Permissions.bot_owner?(interaction), do: [], else: [limit: 1])

      loading =
        Reply.loading("Processing request...", "Linking \"**#{name}##{tag}**\" to <@#{user}>.")

      {:later, public(loading),
       fn ->
         public(
           Track.register(name, tag, region, interaction.guild_id, user, opts, fn player ->
             Reply.success("✅ Player linked", "Linked #{Track.title(player)} to <@#{user}>.")
           end)
         )
       end}
    else
      private(Reply.error("🚫 Access denied", "Only bot admins can link players to members."))
    end
  end
end
