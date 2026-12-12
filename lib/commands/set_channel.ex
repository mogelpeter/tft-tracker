defmodule Tft_tracker.Commands.SetChannel do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers
  
  @impl true
  def description(), do: "Set the channel for the bot's alerts (Admin only)"

  @impl true
  def command(interaction) do
    if DiscordHelpers.has_admin_permission?(interaction) do
      set_channel(interaction)
    else
      embed = %Nostrum.Struct.Embed{}
        |> put_title("No permission")
        |> put_description("You need Administrator permissions to use this command.")
        |> put_color(DiscordHelpers.error_color())

      [embeds: [embed], ephemeral: true]
    end
  end

  defp set_channel(interaction) do
    channel_id = interaction.data.options
      |> Enum.find(&(&1.name == "channel"))
      |> then(& &1.value)

    case GenServer.call(Tft_tracker.RedisWorker, {:set_guild_channel, interaction.guild_id, channel_id}) do
      "OK" ->
        saved_channel = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_channel, interaction.guild_id})

        if saved_channel == "#{channel_id}" do
          Logger.info("Set notification channel #{channel_id} for guild #{interaction.guild_id}")
        else
          Logger.warning("Channel set but verify failed. Expected: #{channel_id}, Got: #{saved_channel}")
        end

        embed = %Nostrum.Struct.Embed{}
          |> put_title("Alert channel set")
          |> put_description("Alerts will be posted in <##{channel_id}>.")
          |> put_field("Set by", "<@#{interaction.user.id}>", true)
          |> put_color(DiscordHelpers.success_color())
          |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
          |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())

        [embeds: [embed]]

      error ->
        Logger.error("Failed to set notification channel for guild #{interaction.guild_id}: #{inspect(error)}")

        description = case error do
          {:error, reason} when is_binary(reason) and byte_size(reason) > 0 -> reason
          _ -> "Database error — try again in a moment."
        end

        error_embed = %Nostrum.Struct.Embed{}
          |> put_title("Failed to set channel")
          |> put_description(description)
          |> put_color(DiscordHelpers.error_color())
          |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
          |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())

        [embeds: [error_embed]]
    end
  end
  

  @impl true
  def options() do
    [
      %{
        type: :channel,
        name: "channel",
        description: "Channel to post TFT alerts in",
        required: true
      }
    ]
  end

  @impl true
  def type(), do: :slash
end
