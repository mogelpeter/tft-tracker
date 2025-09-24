defmodule Tft_tracker.Helpers.DiscordHelpers do
  @moduledoc """
  Common Discord-related helper functions shared across command modules.
  """
  require Logger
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
    case Api.get_current_user() do
      {:ok, user} ->
        avatar_hash = user.avatar
        user_id = user.id
        "https://cdn.discordapp.com/avatars/#{user_id}/#{avatar_hash}.png"
      _ ->
        nil
    end
  end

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