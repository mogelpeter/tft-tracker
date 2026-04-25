defmodule Tft_tracker.Commands.SetChannel do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Tft_tracker.Helpers.DiscordHelpers
  
  @impl true
  def description(), do: "Set the current channel as the bot's alert posting channel."

  @impl true
  def command(interaction) do
    # Set the channel in Redis
    case GenServer.call(Tft_tracker.RedisWorker, {:set_guild_channel, interaction.guild_id, interaction.channel_id}) do
      "OK" ->
        # Verify the channel was saved correctly
        saved_channel = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_channel, interaction.guild_id})

        if saved_channel == "#{interaction.channel_id}" do
          Logger.info("Successfully set and verified notification channel #{interaction.channel_id} for guild #{interaction.guild_id}")
        else
          Logger.warning("Channel was set but verification failed. Expected: #{interaction.channel_id}, Got: #{saved_channel}")
        end

        # Create a beautiful embed with channel mention and visual indicators
        embed = %Nostrum.Struct.Embed{}
          |> put_title("🎯 TFT Alert Channel Configured")
          |> put_description("""
            **Channel successfully set up!**

            📍 **Alert Channel:** <##{interaction.channel_id}>
            🔔 **Notifications:** All TFT game alerts will be posted here
            🎮 **Ready to track:** Use `/track` to start monitoring players
            💾 **Persistent:** This setting is saved and will persist after bot restarts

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

      error ->
        Logger.error("Failed to set notification channel for guild #{interaction.guild_id}: #{inspect(error)}")

        # Provide specific error messages based on the error type
        {title, description} = case error do
          {:error, reason} when is_binary(reason) ->
            if String.contains?(reason, "read-only") do
              {"🔒 Database Read-Only Error",
               """
               **The database is currently in read-only mode.**

               This typically means the Redis instance is configured as a replica rather than the master server.

               **For administrators:**
               • Check that `REDIS_HOST` points to the master Redis instance
               • Verify Redis configuration allows write operations
               • Contact your system administrator if this persists

               **Error details:** #{reason}
               """}
            else
              {"❌ Configuration Failed",
               """
               **Failed to save the notification channel.**

               **Error details:** #{reason}

               This could be due to:
               • Temporary database connectivity issues
               • Configuration problems
               • Insufficient permissions

               Please try again in a few moments. If the problem persists, contact an administrator.
               """}
            end

          _ ->
            {"❌ Configuration Failed",
             """
             **Failed to save the notification channel.**

             This could be due to:
             • Temporary database connectivity issues
             • Configuration problems
             • Insufficient permissions

             Please try again in a few moments. If the problem persists, contact an administrator.

             **Error details:** #{inspect(error)}
             """}
        end

        error_embed = %Nostrum.Struct.Embed{}
          |> put_title(title)
          |> put_description(description)
          |> put_footer("TFT Tracker • Error Details", DiscordHelpers.get_bot_avatar_url())
          |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
          |> put_color(DiscordHelpers.error_color())

        [embeds: [error_embed]]
    end
  end
  

  @impl true
  def options(), do: []

  @impl true
  def type(), do: :slash
end
