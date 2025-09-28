defmodule Tft_tracker.Commands.Addadmin do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers

  @impl true
  def description(), do: "Add a new bot admin (Bot Owner only)"

  @impl true
  def command(interaction) do
    user_id = "#{interaction.user.id}"
    bot_owner_id = Application.get_env(:tft_tracker, :bot_owner_id)

    if user_id == bot_owner_id do
      # Bot owner can add admins
      options = interaction.data.options
      |> Enum.map(&{&1.name, &1.value})
      |> Enum.into(%{})

      target_user = options["user"]
      target_user_id = "#{target_user}"

      # Check if user is already an admin
      is_already_admin = GenServer.call(Tft_tracker.RedisWorker, {:is_bot_admin, target_user_id})

      if is_already_admin do
        embed = create_already_admin_embed(target_user)
        [embeds: [embed], ephemeral: true]
      else
        # Add the user as admin
        case GenServer.call(Tft_tracker.RedisWorker, {:add_bot_admin, target_user_id}) do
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
    |> put_title("✅ Admin Added")
    |> put_description("Successfully added <@#{target_user}> as a bot admin.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(DiscordHelpers.success_color())
  end

  # Create already admin embed
  defp create_already_admin_embed(target_user) do
    %Nostrum.Struct.Embed{}
    |> put_title("ℹ️ Already Admin")
    |> put_description("<@#{target_user}> is already a bot admin.")
    |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_color(0xFFD700) # Gold
  end

  # Create error embed
  defp create_error_embed(reason) do
    %Nostrum.Struct.Embed{}
    |> put_title("❌ Error")
    |> put_description("Failed to add admin: #{reason}")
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
        description: "The Discord user to add as a bot admin",
        required: true
      }
    ]
  end

  @impl true
  def type(), do: :slash
end