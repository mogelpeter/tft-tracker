defmodule TftTracker.Tracking.HistoryWorker do
  @moduledoc "Checks the match history of one player every minute, see `MatchHistory`."
  use GenServer

  alias TftTracker.Safely
  alias TftTracker.Tracking.{MatchHistory, PlayerSupervisor}
  require Logger

  @interval :timer.minutes(1)

  def start_link(puuid),
    do: GenServer.start_link(__MODULE__, puuid, name: PlayerSupervisor.via({__MODULE__, puuid}))

  @impl true
  def init(puuid) do
    Process.send_after(self(), :check, 1_000 + :rand.uniform(5_000))
    {:ok, puuid}
  end

  @impl true
  def handle_info(:check, puuid) do
    with {:error, reason} <- Safely.run("Match history", fn -> MatchHistory.check(puuid) end),
         do: Logger.warning("Match history not available, trying again: #{inspect(reason)}")

    Process.send_after(self(), :check, @interval)
    {:noreply, puuid}
  end
end
