defmodule Tft_tracker.SummonerGametagWorker do
  @moduledoc """
  This module serve as a worker to fetch and cache a potential game name change at a regular interval.
  """
  alias Tft_tracker.HttpClient
  require Logger
  use GenServer

  @fetch_interval 43200000 # 12 hours

  def start_link(init_args) do
    name = String.to_atom("#{Keyword.fetch!(init_args, :summoner_puuid)}_gametag_worker")
    GenServer.start_link(__MODULE__, init_args, name: name)
  end

  @impl true
  def init(init_args) do
    Logger.notice("Initializing GameTag Worker for Summoner #{init_args[:summoner_puuid]}... ")

    state = %{
      summoner_puuid: init_args[:summoner_puuid],
    }

    schedule_fetch()

    {:ok, state}
  end

  @impl true
  def handle_info(:fetch, state) do
    Logger.notice("Starting a new GameTag fetching for #{state[:summoner_puuid]}.")

    # Check if the summoner still exists in the database
    platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, state[:summoner_puuid]})

    if platform do
      # Continue normally
      fetch_gametag(state[:summoner_puuid])
      schedule_fetch()
      {:noreply, state}
    else
      # Summoner no longer exists, stop worker
      Logger.info("Stopping gametag worker for #{state[:summoner_puuid]} - Summoner no longer exists")
      {:stop, :normal, state}
    end
  end

  defp schedule_fetch() do
    Process.send_after(self(), :fetch, @fetch_interval)
  end

  defp fetch_gametag(puuid) do
    case HttpClient.get_gametag_from_puuid(puuid) do
      %{game_name: game_name, tag_line: tag_line} ->
        Logger.debug("Got GameTag #{game_name}##{tag_line} for #{puuid}")
        GenServer.call(Tft_tracker.RedisWorker, {:set_summoner_nametag, puuid, game_name, tag_line})

      :not_found ->
        Logger.error(
          "GameTag for account #{puuid} wasn't found! This could mean the account no longer exists and should be removed."
        )

      {:error, reason} ->
        Logger.warning("Could not refresh GameTag for #{puuid}: #{reason}")
    end
  end
end
