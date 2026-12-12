defmodule Tft_tracker.SummonerHistoryWorker do
  @moduledoc """
  Checks the match history of one summoner for finished games, see `Summoner.MatchHistory`.
  """

  alias Tft_tracker.Summoner.MatchHistory
  require Logger
  use GenServer

  @poll_interval 60_000

  def start_link(init_args) do
    name = String.to_atom("#{Keyword.fetch!(init_args, :summoner_puuid)}_history")
    GenServer.start_link(__MODULE__, init_args, name: name)
  end

  @impl true
  def init(init_args) do
    # The history belongs to exactly one summoner worker; stop when that worker is gone.
    Process.monitor(Keyword.fetch!(init_args, :worker_pid))
    schedule_check(2_000)
    {:ok, %{puuid: Keyword.fetch!(init_args, :summoner_puuid)}}
  end

  @impl true
  def handle_info({:DOWN, _ref, :process, _pid, _reason}, state), do: {:stop, :normal, state}

  def handle_info(:check, state) do
    case MatchHistory.check(state.puuid) do
      {:error, reason} ->
        Logger.warning("Could not check the match history, will retry: #{inspect(reason)}")

      _ ->
        :ok
    end

    schedule_check(@poll_interval)
    {:noreply, state}
  end

  defp schedule_check(delay), do: Process.send_after(self(), :check, delay)
end
