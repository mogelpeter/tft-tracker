defmodule TftTracker.Discord.Permissions do
  @moduledoc "Who may use which command."

  alias Nostrum.Cache.GuildCache
  alias Nostrum.Struct.Guild.Member
  alias TftTracker.Store

  def bot_owner?(interaction),
    do: "#{interaction.user.id}" == Application.get_env(:tft_tracker, :bot_owner_id)

  def bot_admin?(interaction), do: bot_owner?(interaction) or Store.admin?(interaction.user.id)

  @doc "Server owner or a member with the Administrator permission."
  def server_admin?(%{member: nil}), do: false

  def server_admin?(%{member: member, user: user, guild_id: guild_id}) do
    # The cache is kept up to date by the gateway, no request needed.
    case GuildCache.get(guild_id) do
      {:ok, guild} ->
        :administrator in Member.guild_permissions(%{member | user_id: user.id}, guild)

      _ ->
        false
    end
  end
end
