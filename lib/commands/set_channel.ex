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
    
    embed = %Nostrum.Struct.Embed{}
      |> put_title("Channel set up")
      |> put_description("Successfully set up ##{interaction.channel.name} as the TFT alert channel.")
      |> put_footer("TFT Tracker", DiscordHelpers.get_bot_avatar_url())
      |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
      |> put_color(DiscordHelpers.success_color())
    
    [embeds: [embed]]
  end
  

  @impl true
  def type(), do: :slash
end
