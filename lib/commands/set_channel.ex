defmodule Tft_tracker.Commands.SetChannel do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers
  
  @impl true
  def description(), do: "Set the current channel as the bot's alert posting channel."

  @impl true
  def command(interaction) do
    GenServer.call(Tft_tracker.RedisWorker, {:set_guild_channel, interaction.guild_id, interaction.channel_id})

    # Create a beautiful embed with channel mention and visual indicators
    embed = %Nostrum.Struct.Embed{}
      |> put_title("🎯 TFT Alert Channel Configured")
      |> put_description("""
        **Channel successfully set up!**

        📍 **Alert Channel:** <##{interaction.channel_id}>
        🔔 **Notifications:** All TFT game alerts will be posted here
        🎮 **Ready to track:** Use `/track` to start monitoring players

        **What happens next:**
        • Live game notifications will appear in this channel
        • Match results and rank changes will be posted here
        • Only tracked players will trigger alerts
      """)
      |> put_footer("TFT Tracker • Channel Configuration", DiscordHelpers.get_bot_avatar_url())
      |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
      |> put_color(DiscordHelpers.success_color())
      |> put_field("Server ID", "#{interaction.guild_id}", true)
      |> put_field("Channel ID", "#{interaction.channel_id}", true)
      |> put_field("Configured by", "<@#{interaction.user.id}>", true)

    [embeds: [embed]]
  end
  

  @impl true
  def type(), do: :slash
end
