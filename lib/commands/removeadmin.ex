defmodule Tft_tracker.Commands.Removeadmin do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers

  @impl true
  def description(), do: "Remove a bot admin (Bot Owner only)"

  @impl true
  def command(interaction) do
    user_id = "#{interaction.user.id}"
    bot_owner_id = Application.get_env(:tft_tracker, :bot_owner_id)

    if user_id == bot_owner_id do
      # Bot owner can remove admins
      options = interaction.data.options
      |> Enum.map(&{&1.name, &1.value})
      |> Enum.into(%{})

      target_user = options["user"]
      target_user_id = "#{target_user}"

      # Check if user is actually an admin
      is_admin = GenServer.call(Tft_tracker.RedisWorker, {:is_bot_admin, target_user_id})

      if not is_admin do
        embed = create_not_admin_embed(target_user)
        [embeds: [embed], ephemeral: true]
      else
        # Remove the user as admin
        case GenServer.call(Tft_tracker.RedisWorker, {:remove_bot_admin, target_user_id}) do
          :ok ->
            embed = create_success_embed(target_user)
            [embeds: [embed], ephemeral: true]
          {:error, reason} ->
            embed = create_error_embed(reason)
            [embeds: [embed], ephemeral: true]
        end
      end
    else
      # Not bot owner
      embed = create_no_permission_embed()
      [embeds: [embed], ephemeral: true]
    end
  end

  # Create success embed
  defp create_success_embed(target_user) do
    %Nostrum.Struct.Embed{}
    |> put_title("✅ Admin Removed")
    |> put_description("Successfully removed <@#{target_user}> from bot admins.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.success_color())
  end

  # Create not admin embed
  defp create_not_admin_embed(target_user) do
    %Nostrum.Struct.Embed{}
    |> put_title("ℹ️ Not an Admin")
    |> put_description("<@#{target_user}> is not a bot admin.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(0xFFD700) # Gold
  end

  # Create error embed
  defp create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("❌ Error")
    |> put_description("Failed to remove admin: #{reason}")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  # Create no permission embed
  defp create_no_permission_embed() do
    %Nostrum.Struct.Embed{}
    |> put_title("🚫 Access Denied")
    |> put_description("Only the bot owner can add or remove bot admins.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.error_color())
  end

  @impl true
  def options() do
    [
      %{
        type: :user,
        name: "user",
        description: "The Discord user to remove from bot admins",
        required: true,
        autocomplete: true # Enable autocomplete for admin users
      }
    ]
  end

  @impl true
  def type(), do: :slash
end