defmodule TftTracker.Discord.Commands.Track do
  @moduledoc false
  @behaviour TftTracker.Discord.Command

  import TftTracker.Discord.Command, only: [public: 1]

  alias TftTracker.Discord.{Command, Permissions}
  alias TftTracker.Discord.Embeds.Reply
  alias TftTracker.Riot.{Client, Platform}
  alias TftTracker.Tracking

  @limit 1

  @impl true
  def description, do: "Start tracking a TFT player"

  @impl true
  def options, do: player_options("game_name", "tag_line", "platform")

  @doc "Options that describe a player, shared by several commands."
  def player_options(name, tag, platform) do
    [
      %{
        type: :string,
        name: name,
        description: "Riot ID before the # (Name#1234 => Name)",
        required: true
      },
      %{
        type: :string,
        name: tag,
        description: "Riot ID after the # (Name#1234 => 1234)",
        required: true
      },
      %{
        type: :string,
        name: platform,
        description: "Server the account plays on",
        required: true,
        choices: Platform.choices()
      }
    ]
  end

  @impl true
  def run(interaction) do
    %{"game_name" => name, "tag_line" => tag, "platform" => platform} =
      Command.options(interaction)

    opts = if Permissions.server_admin?(interaction), do: [], else: [limit: @limit]
    loading = Reply.loading("Processing request...", "Looking for \"**#{name}##{tag}**\".")

    {:later, public(loading),
     fn ->
       public(
         register(
           name,
           tag,
           platform,
           interaction.guild_id,
           interaction.user.id,
           opts,
           fn player ->
             Reply.success("Player tracking started", "Now tracking #{title(player)}.")
           end
         )
       )
     end}
  end

  @doc "Finds and registers a player. Returns the embed of `success`, or one with the error."
  def register(name, tag, platform, guild_id, user_id, opts, success) do
    platform = Platform.parse(platform)

    with {:ok, player} <- Tracking.find_player(name, tag, platform),
         :ok <- Tracking.register(player, guild_id, user_id, opts) do
      success.(player)
    else
      :not_found -> not_found(name, tag, platform)
      {:error, reason} -> Reply.error("Tracking failed", explain(reason))
    end
  end

  def not_found(name, tag, platform) do
    Reply.error(
      "Player not found",
      "\"**#{name}##{tag}**\" has no TFT account on **#{Platform.label(platform)}**."
    )
  end

  def title(player), do: "\"**#{player.name}##{player.tag}**\""

  defp explain(:owned_by_other),
    do: "This player is already tracked by another member of this server."

  defp explain(:limit_reached),
    do: "Only one player per member. Remove the current one with `/untrack` first."

  defp explain(:workers_not_started),
    do: "The player was saved, but tracking could not be started. Please tell the bot owner."

  defp explain(reason), do: Client.describe_error(reason)
end
