defmodule Tft_tracker.SummonerWorker do
  @moduledoc """
  This worker is the general manager of the summoner and is in charge to start other workers under the summoner supervisor.
  """

  require Logger
  use GenServer

  alias Tft_tracker.HttpClient
  alias Tft_tracker.Embeds
  alias Tft_tracker.Summoner.GameTransition

  def start_link(init_args) do
    name = String.to_atom("#{Keyword.fetch!(init_args, :summoner_puuid)}_worker")
    GenServer.start_link(__MODULE__, init_args, name: name)
  end

  @impl true
  def init(init_args) do
    alias Tft_tracker.Logging.StructuredLogger
    alias Tft_tracker.Monitoring.MetricsCollector

    puuid = init_args[:summoner_puuid]
    context = StructuredLogger.create_context(
      module: __MODULE__,
      function: :init,
      puuid: puuid
    )

    StructuredLogger.log_worker_event(:started, "Initializing summoner worker", context)

    state = %{
      supervisor_pid: init_args[:supervisor_pid],
      summoner_puuid: puuid,
      games: GameTransition.new(puuid),
      poller_pid: nil,
      gametag_pid: nil
    }

    # Use send_after to avoid race conditions and ensure the process is fully initialized
    Process.send_after(self(), :initialize_workers, 100)

    MetricsCollector.record_worker_event(:summoner_worker, :started, puuid)
    {:ok, state}
  end

  @impl true
  def handle_info(:initialize_workers, state) do
    GenServer.cast(self(), :initialize_live_worker)
    GenServer.cast(self(), :initialize_gametag_worker)
    GenServer.cast(self(), :initialize_history_worker)
    resume_pending_games(state)
    {:noreply, state}
  end

  @impl true
  def handle_info({:live_response, data}, state) do
    Logger.debug("Received live response for summoner #{state.summoner_puuid}, game_id: #{data.game_id || "none"}")

    {actions, games} = GameTransition.step(state.games, data)

    Enum.each(actions, fn
      {:finish, game} ->
        start_result_worker(state, game.game_id, game.icon_id, game.queue_id)

      {:announce, game, previous} ->
        announce(state, game, previous)
    end)

    {:noreply, %{state | games: games}}
  end

  @doc """
  Starts result workers for announced games whose result is missing, e.g. after a restart.
  """
  def resume_pending_games(state) do
    GenServer.call(Tft_tracker.RedisWorker, {:get_pending_games, state.summoner_puuid}, 10000)
    |> Enum.each(fn {game_id, meta} ->
      start_result_worker(state, game_id, meta["icon_id"], meta["queue_id"])
    end)
  end

  defp start_result_worker(state, game_id, icon_id, queue_id) do
    args = [summoner_puuid: state.summoner_puuid, game_id: game_id, icon_id: icon_id, queue_id: queue_id]

    specs = %{
      id: "poller_results_#{state.summoner_puuid}_#{game_id}",
      start: {Tft_tracker.SummonerResultWorker, :start_link, [args]},
      restart: :transient
    }

    case DynamicSupervisor.start_child(state.supervisor_pid, specs) do
      {:ok, _pid} -> Logger.info("Waiting for the result of game #{game_id}")
      {:error, {:already_started, _}} -> :ok
      {:error, reason} -> Logger.error("Failed to start result worker for #{game_id}: #{inspect(reason)}")
    end
  end

  defp announce(state, new_game_data, previous) do
    # Stored message ids mean this game was announced before (bot restart).
    if summoner_still_exists?(state.summoner_puuid) and
         not already_announced?(state.summoner_puuid, new_game_data.game_id) do
      alias Tft_tracker.Logging.StructuredLogger

      context = StructuredLogger.create_context(
        module: __MODULE__,
        function: :handle_info,
        puuid: state.summoner_puuid,
        game_id: new_game_data.game_id
      )

      StructuredLogger.log_summoner_event(state.summoner_puuid, "Summoner entered game", new_game_data.game_id, context)

      try do
        guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, state[:summoner_puuid]}, 10000)
        channel_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_ids_channels, guild_ids}, 10000)

        # Spieler-Daten abrufen, inklusive Tag für vollständigen Namen
        game_tag = HttpClient.get_gametag_from_puuid(state[:summoner_puuid])

        case game_tag do
          %{game_name: game_name, tag_line: tag_line} when is_binary(game_name) and is_binary(tag_line) ->
            StructuredLogger.log(:debug, "Preparing to send game alert", context, [
              summoner_name: "#{game_name}##{tag_line}",
              channel_count: length(channel_ids)
            ])

            # Fetch summoner rank data from Redis or API, specific for the current queue
            platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, state[:summoner_puuid]}, 10000)
            platform_atom = if platform, do: String.to_atom(platform), else: nil

            # Get rank specifically for the current queue using puuid
            rank_data = if platform_atom do
              case HttpClient.get_summoner_rank(state[:summoner_puuid], platform_atom, new_game_data.queue_id) do
                {:ok, data} ->
                  if previous do
                    GenServer.call(Tft_tracker.RedisWorker, {:set_postgame_rank, state[:summoner_puuid], previous.game_id, data}, 10000)
                  end

                  # Save current rank data with game ID to use for LP comparison when game ends
                  try do
                    GenServer.call(Tft_tracker.RedisWorker, {:set_summoner_pregame_rank, state[:summoner_puuid], new_game_data.game_id, data}, 10000)
                    StructuredLogger.log(:info, "Saved pre-game rank", context, [
                      tier: data["tier"],
                      rank: data["rank"],
                      lp: data["leaguePoints"]
                    ])
                  rescue
                    e -> StructuredLogger.log_error("Failed to save pre-game rank", e, context)
                  end
                  data
                _ ->
                  nil
              end
            else
              nil
            end

            # Embed erstellen mit vollständigem Namen (inkl. Tag) und Rank-Daten
            # Übergeben der Platform für lolchess.gg Link
            embed = Embeds.InGame.create_embed(
              new_game_data.queue_id,
              game_name,
              new_game_data.icon_id,
              tag_line,
              rank_data,
              platform_atom
            )

            # Remember the game first, so a restart cannot lose its result
            GenServer.call(Tft_tracker.RedisWorker, {:store_pending_game, new_game_data.puuid, new_game_data.game_id,
              %{queue_id: new_game_data.queue_id, icon_id: new_game_data.icon_id}}, 10000)

            # Send embed and store message IDs for later editing
            Logger.debug("Attempting to dispatch in-game embed to #{length(channel_ids)} channels for game #{new_game_data.game_id}")
            case Tft_tracker.AlertsDispatcher.dispatch_embed_with_message_ids(embed, channel_ids) do
              {:ok, message_ids} ->
                Logger.info("Successfully dispatched in-game embed to #{length(message_ids)} channels for game #{new_game_data.game_id}")
                # Store message IDs for later editing when game ends
                case GenServer.call(Tft_tracker.RedisWorker, {:store_game_message_ids, new_game_data.puuid, new_game_data.game_id, message_ids}, 10000) do
                  :ok ->
                    Logger.info("Successfully stored #{length(message_ids)} message IDs for game #{new_game_data.game_id} (puuid: #{new_game_data.puuid})")
                  result ->
                    Logger.error("Failed to store message IDs for game #{new_game_data.game_id}: #{inspect(result)}")
                end
              {:error, reason} ->
                Logger.error("Failed to dispatch in-game embed for game #{new_game_data.game_id}: #{inspect(reason)}")
            end

          _ ->
            StructuredLogger.log(:warning, "Failed to get valid game tag for summoner", context)
        end
      rescue
        e ->
          error_details = [
            error_type: e.__struct__,
            error_message: Exception.message(e),
            game_id: new_game_data.game_id,
            queue_id: new_game_data.queue_id,
            summoner_puuid: state[:summoner_puuid]
          ]
          StructuredLogger.log_error("Error processing in-game notification", e, context, error_details)
      catch
        :exit, {:timeout, {GenServer, :call, [Tft_tracker.RedisWorker, operation | _]}} ->
          StructuredLogger.log(:error, "Redis timeout during in-game notification", context, [
            operation: operation,
            game_id: new_game_data.game_id,
            summoner_puuid: state[:summoner_puuid]
          ])
        :exit, reason ->
          StructuredLogger.log(:error, "Process exit during in-game notification", context, [
            reason: reason,
            game_id: new_game_data.game_id,
            summoner_puuid: state[:summoner_puuid]
          ])
      end
    end
  end

  @impl true
  def handle_cast(:initialize_live_worker, state) do
    Logger.debug("Initializing live worker for summoner: #{state.summoner_puuid}")
    
    poller_child_specs = %{
      id: "summoner_poller_live_#{state.summoner_puuid}",
      start: {Tft_tracker.SummonerLivePollerWorker, :start_link, [[worker_pid: self(), summoner_puuid: state.summoner_puuid]]},
      restart: :transient
    }
    
    case DynamicSupervisor.start_child(state.supervisor_pid, poller_child_specs) do
      {:ok, pid} ->
        Logger.debug("Successfully started live poller worker for summoner: #{state.summoner_puuid}")
        {:noreply, %{state | poller_pid: pid}}
      {:error, reason} ->
        Logger.error("Failed to start live poller worker for summoner: #{state.summoner_puuid} with reason: #{inspect(reason)}")
        {:noreply, state}
    end
  end
  
  @impl true
  def handle_cast(:initialize_gametag_worker, state) do
    Logger.debug("Initializing GameTag worker for summoner: #{state.summoner_puuid}")
    
    gametag_child_specs = %{
      id: "summoner_gametag_#{state.summoner_puuid}",
      start: {Tft_tracker.SummonerGametagWorker, :start_link, [[worker_pid: self(), summoner_puuid: state.summoner_puuid]]},
      restart: :transient
    }
    
    case DynamicSupervisor.start_child(state.supervisor_pid, gametag_child_specs) do
      {:ok, pid} ->
        Logger.debug("Successfully started GameTag worker for summoner: #{state.summoner_puuid}")
        {:noreply, %{state | gametag_pid: pid}}
      {:error, reason} ->
        Logger.error("Failed to start GameTag worker for summoner: #{state.summoner_puuid} with reason: #{inspect(reason)}")
        {:noreply, state}
    end
  end

  def handle_cast(:initialize_history_worker, state) do
    specs = %{
      id: "summoner_history_#{state.summoner_puuid}",
      start: {Tft_tracker.SummonerHistoryWorker, :start_link, [[worker_pid: self(), summoner_puuid: state.summoner_puuid]]},
      restart: :transient
    }

    case DynamicSupervisor.start_child(state.supervisor_pid, specs) do
      {:ok, _pid} -> :ok
      {:error, reason} -> Logger.error("Failed to start history worker: #{inspect(reason)}")
    end

    {:noreply, state}
  end

  @impl true
  def terminate(reason, state) do
    alias Tft_tracker.Logging.StructuredLogger
    alias Tft_tracker.Monitoring.MetricsCollector

    context = StructuredLogger.create_context(
      module: __MODULE__,
      function: :terminate,
      puuid: state.summoner_puuid
    )

    StructuredLogger.log(:info, "Terminating summoner worker", context, [
      reason: reason,
      poller_alive: state.poller_pid && Process.alive?(state.poller_pid),
      gametag_alive: state.gametag_pid && Process.alive?(state.gametag_pid)
    ])

    # Gracefully terminate child workers via supervisor
    if state.supervisor_pid && Process.alive?(state.supervisor_pid) do
      children = DynamicSupervisor.which_children(state.supervisor_pid)
      Enum.each(children, fn {_id, child_pid, _type, _modules} ->
        if is_pid(child_pid) && child_pid != self() do
          DynamicSupervisor.terminate_child(state.supervisor_pid, child_pid)
        end
      end)
    end

    MetricsCollector.record_worker_event(:summoner_worker, :stopped, state.summoner_puuid)
    :normal
  end

  defp already_announced?(puuid, game_id) do
    GenServer.call(Tft_tracker.RedisWorker, {:get_game_message_ids, puuid, game_id}, 10000) != []
  end

  # Hilfsfunktion, um zu prüfen, ob ein Summoner noch existiert
  defp summoner_still_exists?(puuid) do
    case GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid}, 10000) do
      nil -> false
      _ -> true
    end
  end
end
