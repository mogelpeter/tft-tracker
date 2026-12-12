defmodule TftTracker.Heartbeat do
  @moduledoc "Logs every 30 minutes that the bot is alive, every 6 hours also to the webhook."
  use GenServer

  alias TftTracker.Webhook
  require Logger

  @interval :timer.minutes(30)
  @webhook_every 12

  def start_link(_), do: GenServer.start_link(__MODULE__, 1, name: __MODULE__)

  @impl true
  def init(beat) do
    :timer.send_interval(@interval, :beat)
    {:ok, beat}
  end

  @impl true
  def handle_info(:beat, beat) do
    {uptime_ms, _} = :erlang.statistics(:wall_clock)
    memory_mb = div(:erlang.memory(:total), 1024 * 1024)
    message = "Running for #{div(uptime_ms, 3_600_000)} h, using #{memory_mb} MB"

    Logger.info(message)
    if rem(beat, @webhook_every) == 0, do: Webhook.info("Heartbeat", message)
    {:noreply, beat + 1}
  end
end
