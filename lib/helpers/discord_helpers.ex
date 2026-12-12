defmodule Tft_tracker.Helpers.DiscordHelpers do
  @moduledoc """
  Common Discord-related helper functions shared across command modules.
  """
  import Bitwise
  alias Nostrum.Api

  # Color constants
  @success_color 7982667   # Green for success
  @error_color 12336438    # Red/Orange for error
  @info_color 3447003     # Blue for info

  @doc """
  Get bot avatar URL for embeds footer.
  """
  @spec get_bot_avatar_url() :: String.t() | nil
  def get_bot_avatar_url() do
    # Cached user: a REST call per embed would eat into Discord's 3 second reply window.
    case Nostrum.Cache.Me.get() do
      nil -> nil
      user -> Nostrum.Struct.User.avatar_url(user, "png")
    end
  end

  @doc "Whether the interaction comes from the configured bot owner."
  def bot_owner?(interaction),
    do: "#{interaction.user.id}" == Application.get_env(:tft_tracker, :bot_owner_id)

  @doc """
  Check if user has admin permissions in the interaction.
  """
  @spec has_admin_permission?(map()) :: boolean()
  def has_admin_permission?(interaction) do
    admin_permission = 0x8  # Administrator permission bitflag

    case interaction.member do
      %{roles: member_roles, user_id: user_id} ->
        # Check if user is guild owner
        is_guild_owner? = case Api.get_guild(interaction.guild_id) do
          {:ok, guild} -> guild.owner_id == user_id
          _ -> false
        end

        # Check if user has admin roles
        has_admin_role? = case Api.get_guild_roles(interaction.guild_id) do
          {:ok, guild_roles} ->
            # Find user's roles
            user_roles = Enum.filter(guild_roles, fn role ->
              "#{role.id}" in Enum.map(member_roles, &"#{&1}")
            end)

            # Check if any role has admin permissions
            Enum.any?(user_roles, fn role ->
              (role.permissions &&& admin_permission) != 0
            end)
          _ -> false
        end

        is_guild_owner? || has_admin_role?
      _ -> false
    end
  end

  @doc """
  Get success color constant.
  """
  def success_color(), do: @success_color

  @doc """
  Get error color constant.
  """
  def error_color(), do: @error_color

  @doc """
  Get info color constant.
  """
  def info_color(), do: @info_color
end