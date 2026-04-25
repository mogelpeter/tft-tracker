defmodule Tft_tracker.SummonerWorker do
  @moduledoc """
  This worker is the general manager of the summoner and is in charge to start other workers under the summoner supervisor.
  """

  require Logger
  use GenServer

  alias Tft_tracker.HttpClient
  alias Tft_tracker.Embeds
  alias Tft_tracker.Structs.LiveGameData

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
      live_game_data: %LiveGameData{puuid: puuid},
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
    {:noreply, state}
  end

  @impl true
  def handle_info({:live_response, new_game_data}, state) do
    Logger.debug("Received live response for summoner #{state.summoner_puuid}, in_game: #{new_game_data.in_game}, game_id: #{new_game_data.game_id || "none"}")

    # Check if we need to start a result worker for a finished game
    should_start_result_worker = should_start_result_worker?(state.live_game_data, new_game_data)

    if should_start_result_worker do
      Logger.info("Starting result worker for finished game #{state.live_game_data.game_id} for summoner #{state.summoner_puuid}")

      poller_child_specs = %{
        id: "poller_results_#{state.summoner_puuid}_#{state.live_game_data.game_id}",
        start: {Tft_tracker.SummonerResultWorker, :start_link, [[summoner_puuid: state[:summoner_puuid], game_id: state.live_game_data.game_id, icon_id: state.live_game_data.icon_id, queue_id: state.live_game_data.queue_id]]},
        restart: :temporary
      }

      case DynamicSupervisor.start_child(state.supervisor_pid, poller_child_specs) do
        {:ok, _pid} ->
          Logger.debug("Successfully started result worker for game #{state.live_game_data.game_id}")
        {:error, reason} ->
          Logger.error("Failed to start result worker for game #{state.live_game_data.game_id}: #{inspect(reason)}")
      end
    end

    # Check if we need to send in-game notification
    should_send_in_game_notification = should_send_in_game_notification?(state.live_game_data, new_game_data)

    if should_send_in_game_notification do
      # Prüfe vorher, ob der Summoner noch in der Datenbank existiert
      if summoner_still_exists?(state.summoner_puuid) do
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
                    # Fallback to Solo Queue rank if no specific rank found
                    case HttpClient.get_summoner_rank(state[:summoner_puuid], platform_atom) do
                      {:ok, data} ->
                        # Save fallback rank data
                        try do
                          GenServer.call(Tft_tracker.RedisWorker, {:set_summoner_pregame_rank, state[:summoner_puuid], new_game_data.game_id, data}, 10000)
                          StructuredLogger.log(:info, "Saved fallback pre-game rank", context, [
                            tier: data["tier"],
                            rank: data["rank"],
                            lp: data["leaguePoints"]
                          ])
                        rescue
                          e -> StructuredLogger.log_error("Failed to save fallback rank", e, context)
                        end
                        data
                      _ -> nil
                    end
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

    new_state = %{state | live_game_data: new_game_data}
    {:noreply, new_state}
  end

  @impl true
  def handle_cast(:initialize_live_worker, state) do
    Logger.debug("Initializing live worker for summoner: #{state.summoner_puuid}")
    
    poller_child_specs = %{
      id: "summoner_poller_live_#{state.summoner_puuid}",
      start: {Tft_tracker.SummonerLivePollerWorker, :start_link, [[worker_pid: self(), summoner_puuid: state.summoner_puuid]]},
      restart: :temporary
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
      restart: :temporary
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

  # Helper function to determine if we should start a result worker
  defp should_start_result_worker?(old_game_data, new_game_data) do
    # Start result worker if we had a previous game that needs results fetched
    # This covers all cases where a game should have ended
    cond do
      # Case 1: We were in a game (had a game_id) and now we're not in game anymore
      old_game_data.in_game && !new_game_data.in_game && old_game_data.game_id != nil ->
        Logger.debug("Detected game end: was in game #{old_game_data.game_id}, now not in game")
        true

      # Case 2: Game ID changed from one game to another (direct transition between games)
      # This happens when player leaves early and starts a new game immediately
      old_game_data.game_id != nil && new_game_data.game_id != nil && old_game_data.game_id != new_game_data.game_id ->
        Logger.debug("Detected game change: from #{old_game_data.game_id} to #{new_game_data.game_id}")
        true

      # Case 3: We had a game_id but now it's nil (game ended without new game)
      old_game_data.game_id != nil && new_game_data.game_id == nil ->
        Logger.debug("Detected game end: had game #{old_game_data.game_id}, now no game")
        true

      # Case 4: We weren't in a game but had a game_id, and now we're in a new game
      # This can happen if the API was temporarily inconsistent
      !old_game_data.in_game && old_game_data.game_id != nil && new_game_data.in_game &&
      new_game_data.game_id != nil && old_game_data.game_id != new_game_data.game_id ->
        Logger.debug("Detected missed game end: had game #{old_game_data.game_id}, now in new game #{new_game_data.game_id}")
        true

      # No result worker needed
      true ->
        false
    end
  end

  # Helper function to determine if we should send an in-game notification
  defp should_send_in_game_notification?(old_game_data, new_game_data) do
    # Send notification ONLY if we're entering a NEW game (not the same game)
    cond do
      # Case 1: Wasn't in game, now in game with a game_id (brand new game)
      !old_game_data.in_game && new_game_data.in_game && new_game_data.game_id != nil ->
        Logger.debug("Detected new game start: #{new_game_data.game_id}")
        true

      # Case 2: Game ID changed to a different game (direct transition between different games)
      old_game_data.game_id != nil && new_game_data.game_id != nil &&
      old_game_data.game_id != new_game_data.game_id && new_game_data.in_game ->
        Logger.debug("Detected new game after previous game: #{old_game_data.game_id} -> #{new_game_data.game_id}")
        true

      # Case 3: We have the same game_id as before - DO NOT send notification (prevent spam)
      old_game_data.game_id == new_game_data.game_id && new_game_data.game_id != nil ->
        Logger.debug("Same game #{new_game_data.game_id} still ongoing, skipping notification")
        false

      # No notification needed for other cases
      true ->
        false
    end
  end

  # Hilfsfunktion, um zu prüfen, ob ein Summoner noch existiert
  defp summoner_still_exists?(puuid) do
    case GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid}, 10000) do
      nil -> false
      _ -> true
    end
  end
end
