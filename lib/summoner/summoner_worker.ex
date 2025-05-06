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
    Logger.info("Initializing Worker for Summoner #{init_args[:summoner_puuid]}... ")

    state = %{
      supervisor_pid: init_args[:supervisor_pid],
      summoner_puuid: init_args[:summoner_puuid],
      live_game_data: %LiveGameData{},
      poller_pid: nil,
      gametag_pid: nil
    }

    # Explizit die Worker starten, um sicherzustellen, dass sie ordnungsgemäß initialisiert werden
    GenServer.cast(self(), :initialize_live_worker)
    GenServer.cast(self(), :initialize_gametag_worker)

    {:ok, state}
  end

  @impl true
  def handle_cast(:initialize_live_worker, state) do
    Logger.debug("Initializing live worker for summoner: #{state.summoner_puuid}")
    
    poller_child_specs = %{
      id: "summoner_poller_live_#{state.summoner_puuid}",
      start: {Tft_tracker.SummonerLivePollerWorker, :start_link, [[worker_pid: self(), summoner_puuid: state.summoner_puuid]]}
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
      start: {Tft_tracker.SummonerGametagWorker, :start_link, [[worker_pid: self(), summoner_puuid: state.summoner_puuid]]}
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
  def handle_info({:live_response, new_game_data}, state) do
    Logger.debug("Received live response for summoner #{state.summoner_puuid}, in_game: #{new_game_data.in_game}, game_id: #{new_game_data.game_id || "none"}")
    
    # Die wichtigste Prüfung ist, ob wir eine neue Game-ID haben
    if state.live_game_data.game_id != new_game_data.game_id do
      Logger.debug("Detected new game ID for summoner #{state.summoner_puuid}")
      # Spieler ist jetzt in einem Spiel, benachrichtige verfolgte Guilds
      if new_game_data.in_game do
        if state.live_game_data.in_game do
          Logger.debug("Summoner is no longer in this game: #{state.live_game_data.game_id}")

          poller_child_specs = %{
            id: "poller_results_#{state.summoner_puuid}_#{state.live_game_data.game_id}",
            start: {Tft_tracker.SummonerResultWorker, :start_link, [[summoner_puuid: state[:summoner_puuid], game_id: state.live_game_data.game_id, icon_id: state.live_game_data.icon_id, queue_id: state.live_game_data.queue_id]]},
            restart: :temporary
          }
          DynamicSupervisor.start_child(state.supervisor_pid, poller_child_specs)
        end
        
        # Prüfe vorher, ob der Summoner noch in der Datenbank existiert
        if summoner_still_exists?(state.summoner_puuid) do
          Logger.debug("Summoner is now in a game: #{new_game_data.game_id}")
          guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, state[:summoner_puuid]})
          channel_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_ids_channels, guild_ids})
          
          # Spieler-Daten abrufen, inklusive Tag für vollständigen Namen
          game_tag = HttpClient.get_gametag_from_puuid(state[:summoner_puuid])
          Logger.debug("Preparing to send game alert for #{game_tag.game_name}##{game_tag.tag_line} to #{length(channel_ids)} channels")
          
          # Fetch summoner rank data from Redis or API, spezifisch für die aktuelle Queue
          summoner_id = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_id, state[:summoner_puuid]})
          platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, state[:summoner_puuid]})
          platform_atom = String.to_atom(platform)
          
          # Hier holen wir den Rang spezifisch für die aktuelle Queue
          rank_data = if summoner_id && platform do
            case HttpClient.get_summoner_rank(summoner_id, platform_atom, new_game_data.queue_id) do
              {:ok, data} -> 
                # Save current rank data with game ID to use for LP comparison when game ends
                GenServer.call(Tft_tracker.RedisWorker, {:set_summoner_pregame_rank, state[:summoner_puuid], new_game_data.game_id, data})
                Logger.info("Saved pre-game rank for #{state[:summoner_puuid]}: #{data["tier"]} #{data["rank"]} (#{data["leaguePoints"]} LP)")
                data
              _ -> 
                # Fallback auf den Solo-Queue Rang, wenn kein spezifischer Rang gefunden wird
                case HttpClient.get_summoner_rank(summoner_id, platform_atom) do
                  {:ok, data} -> 
                    # Save fallback rank data
                    GenServer.call(Tft_tracker.RedisWorker, {:set_summoner_pregame_rank, state[:summoner_puuid], new_game_data.game_id, data})
                    Logger.info("Saved fallback pre-game rank for #{state[:summoner_puuid]}: #{data["tier"]} #{data["rank"]} (#{data["leaguePoints"]} LP)")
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
            game_tag.game_name, 
            new_game_data.icon_id,
            game_tag.tag_line,
            rank_data,
            platform_atom
          )
          
          Tft_tracker.AlertsDispatcher.dispatch_embed(embed, channel_ids)
        end
      else
        Logger.debug("Summoner is no longer in this game: #{state.live_game_data.game_id}")

        poller_child_specs = %{
          id: "poller_results_#{state.summoner_puuid}_#{state.live_game_data.game_id}",
          start: {Tft_tracker.SummonerResultWorker, :start_link, [[summoner_puuid: state[:summoner_puuid], game_id: state.live_game_data.game_id, icon_id: state.live_game_data.icon_id, queue_id: state.live_game_data.queue_id]]},
          restart: :temporary
        }
        DynamicSupervisor.start_child(state.supervisor_pid, poller_child_specs)
      end

      new_state = %{state | live_game_data: new_game_data}
      {:noreply, new_state}
    else
      Logger.debug("No live game data changes for #{state.summoner_puuid}")
      {:noreply, state}
    end
  end
  
  @impl true
  def terminate(reason, state) do
    Logger.info("Terminating summoner worker for #{state.summoner_puuid} with reason: #{inspect(reason)}")
    
    # Beenden aller Worker, wenn sie existieren
    if state.poller_pid && Process.alive?(state.poller_pid) do
      Process.exit(state.poller_pid, :kill)
    end
    
    if state.gametag_pid && Process.alive?(state.gametag_pid) do
      Process.exit(state.gametag_pid, :kill)
    end
    
    :normal
  end

  # Hilfsfunktion, um zu prüfen, ob ein Summoner noch existiert
  defp summoner_still_exists?(puuid) do
    case GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, puuid}) do
      nil -> false
      _ -> true
    end
  end
end
