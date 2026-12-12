defmodule Tft_tracker.StartupNotice do
  @moduledoc "Tells every channel set with /set_channel that the bot is back."

  import Nostrum.Struct.Embed

  @green 0x00FF00

  def send_notice() do
    case GenServer.call(Tft_tracker.RedisWorker, {:get_all_channels}, 10_000) do
      [] ->
        :ok

      channel_ids ->
        count = length(GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners}, 10_000))

        embed =
          put_color(
            %Nostrum.Struct.Embed{
              description: "✅ TFT Tracker is online, tracking #{count} summoners."
            },
            @green
          )

        Tft_tracker.AlertsDispatcher.dispatch_embed_with_message_ids(embed, channel_ids)
    end
  end
end
