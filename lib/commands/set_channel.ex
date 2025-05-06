defmodule Tft_tracker.Commands.SetChannel do
  require Logger
  @behaviour Nosedrum.ApplicationCommand

  import Nostrum.Struct.Embed
  alias Nostrum.Api
  
  @impl true
  def description(), do: "Set the current channel as the bot's alert posting channel."

  @impl true
  def command(interaction) do
    GenServer.call(Tft_tracker.RedisWorker, {:set_guild_channel, interaction.guild_id, interaction.channel_id})
    
    embed = %Nostrum.Struct.Embed{}
      |> put_title("Channel set up")
      |> put_description("Successfully set up ##{interaction.channel.name} as the TFT alert channel.")
      |> put_footer("TFT Tracker", get_bot_avatar_url())
      |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
      |> put_color(7982667) # Green color for success
    
    [embeds: [embed]]
  end
  
  # Get bot avatar URL
  defp get_bot_avatar_url() do
    case Api.get_current_user() do
      {:ok, user} ->
        avatar_hash = user.avatar
        user_id = user.id
        "https://cdn.discordapp.com/avatars/#{user_id}/#{avatar_hash}.png"
      _ ->
        nil  # If avatar URL cannot be retrieved
    end
  end

  @impl true
  def type(), do: :slash
end
