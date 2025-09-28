defmodule Tft_tracker.SummonerLivePollerWorker do
  @moduledoc """
  This worker keep monitoring on the Riot Spectator API the state of the player.
  If the player is detected in a game, game data are parsed then transfered to the general summoner worker.
  """

  alias Tft_tracker.Types.Queues
  alias Tft_tracker.Structs.LiveGameData
  require Logger
  use GenServer

  @poll_interval 30000 # 30 secondes

  def start_link(init_args) do
    name = String.to_atom("#{Keyword.fetch!(init_args, :summoner_puuid)}_live_poller")
    GenServer.start_link(__MODULE__, init_args, name: name)
  end

  @impl true
  def init(init_args) do
    Logger.info("Initializing live poller worker for Summoner #{Keyword.fetch!(init_args, :summoner_puuid)}... ")
    
    unless Keyword.has_key?(init_args, :worker_pid) do
      Logger.error("Live poller worker initialization failed: worker_pid is missing from init_args")
      {:stop, :missing_worker_pid}
    else
      state = %{
        worker_pid: Keyword.fetch!(init_args, :worker_pid),
        summoner_puuid: Keyword.fetch!(init_args, :summoner_puuid),
        icon_id: "0",
        last_poll_time: nil,
        poll_count: 0
      }
      
      Logger.debug("Live poller worker for Summoner #{state.summoner_puuid} initialized with worker_pid: #{inspect(state.worker_pid)}")
      first_schedule_poll()
      {:ok, state}
    end
  end

  @impl true
  def handle_info(:poll, state) do
    now = :os.system_time(:millisecond)
    
    # Aktualisiere Zustandsinformationen
    new_state = state
      |> Map.put(:last_poll_time, now)
      |> Map.update(:poll_count, 1, &(&1 + 1))
    
    Logger.debug("Polling for live game, count: #{new_state.poll_count}, summoner: #{state.summoner_puuid}")
    
    result = poll_live_api(new_state)
    
    case result do
      :stop_worker ->
        # Summoner existiert nicht mehr, Worker beenden ohne neuen zu starten
        Logger.info("Stopping live poller for #{state.summoner_puuid} - Summoner no longer exists")
        {:stop, :normal, new_state}
      :not_in_game ->
        Logger.debug("Summoner #{state.summoner_puuid} is not in game, sending signal to worker")
        # Prüfen, ob der Worker-Prozess noch lebt
        if Process.alive?(state.worker_pid) do
          send(state.worker_pid, {:live_response, %LiveGameData{puuid: state.summoner_puuid}})
        else
          Logger.warning("Worker process #{inspect(state.worker_pid)} is no longer alive, cannot send message", [])
        end
        schedule_poll()
        {:noreply, new_state}
      body ->
        Logger.debug("Summoner #{state.summoner_puuid} is in game, parsing response")
        data = parse_live_response(body, state.summoner_puuid)
        # Ensure we deal with a compatible queue mode else we just ignore it
        if Queues.is_ranked_queue?(data.queue_id) do
          Logger.debug("Sending new live game data to worker for summoner #{state.summoner_puuid}, game_id: #{data.game_id}, queue: #{data.queue_id}")
          # Prüfen, ob der Worker-Prozess noch lebt
          if Process.alive?(state.worker_pid) do
            send(state.worker_pid, {:live_response, data})
          else
            Logger.warning("Worker process #{inspect(state.worker_pid)} is no longer alive, cannot send message", [])
          end
        else
          Logger.debug("Ignoring non-ranked queue #{data.queue_id} for summoner #{state.summoner_puuid}")
        end
        schedule_poll()
        {:noreply, Map.put(new_state, :icon_id, data.icon_id)}
    end
  end

  defp schedule_poll() do
    Process.send_after(self(), :poll, @poll_interval)
  end

  defp first_schedule_poll() do
    Process.send_after(self(), :poll, 1000)
  end

  @spec poll_live_api(map()) :: map() | :not_in_game | :stop_worker
  defp poll_live_api(state) do
    platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, state.summoner_puuid})
    
    # Prüfen, ob die Platform nicht nil ist
    if platform do
      try do
        Logger.debug("Polling Riot API for summoner #{state.summoner_puuid} on platform #{platform}")
        Tft_tracker.HttpClient.get_current_game_infos(state.summoner_puuid, String.to_atom(platform))
      rescue
        e ->
          Logger.error("Error polling Riot API: #{inspect(e)}")
          :not_in_game
      catch
        :exit, reason ->
          Logger.error("Exit when polling Riot API: #{inspect(reason)}")
          :not_in_game
      end
    else
      # Summoner existiert nicht mehr
      Logger.debug("Summoner #{state.summoner_puuid} platform is nil, stopping worker")
      :stop_worker
    end
  end

  @spec parse_live_response(map(), String.t()) :: LiveGameData.t()
  # Parse the full response body of the Riot TFT-Spectator API into the summoner worker cached data.
  defp parse_live_response(body, puuid) do
    %LiveGameData{
      timestamp: :os.system_time(:millisecond),
      game_id: "#{body["platformId"]}_#{body["gameId"]}",
      puuid: puuid,
      in_game: true,
      icon_id: get_profile_icon_id(body, puuid),
      queue_id: body["gameQueueConfigId"]
    }
  end

  defp get_profile_icon_id(game_data, puuid) do
    game_data["participants"]
    |> Enum.find(fn participant -> participant["puuid"] == puuid end)
    |> case do
      nil -> "0"
      participant -> participant["profileIconId"]
    end
  end
end
