defmodule Tft_tracker.SummonerResultWorker do
  @moduledoc """
  This worker is invoked when the player isn't detected as in-game anymore and results of the game should then be fetched.
  Each game waiting his results to be fetched have his unique worker.
  """

  alias Tft_tracker.Embeds.ResultGame
  alias Tft_tracker.AlertsDispatcher
  alias Tft_tracker.Structs.GameResults
  alias Tft_tracker.HttpClient
  require Logger
  use GenServer

  @poll_interval 30000 # 30 seconds

  def start_link(init_args) do
    name = String.to_atom("#{Keyword.fetch!(init_args, :summoner_puuid)}-#{init_args[:game_id]}_result_worker")
    GenServer.start_link(__MODULE__, init_args, name: name)
  end

  @impl true
  def init(init_args) do
    Logger.info("Initializing Result Worker for Summoner #{init_args[:summoner_puuid]}... ")

    # Wir speichern ursprüngliche Rangdaten für den Vergleich
    summoner_id = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_id, init_args[:summoner_puuid]})
    platform = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_platform, init_args[:summoner_puuid]})
    queue_id = init_args[:queue_id]
    
    # Get pregame rank data from Redis
    pregame_rank = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_pregame_rank, init_args[:summoner_puuid], init_args[:game_id]})
    
    if pregame_rank do
      Logger.info("Retrieved pre-game rank data from Redis for #{init_args[:summoner_puuid]}: #{pregame_rank["tier"]} #{pregame_rank["rank"]} (#{pregame_rank["leaguePoints"]} LP)")
    else
      Logger.info("No pre-game rank data found for #{init_args[:summoner_puuid]}, game #{init_args[:game_id]}")
    end
    
    state = %{
      summoner_puuid: init_args[:summoner_puuid],
      summoner_id: summoner_id,
      game_id: init_args[:game_id],
      icon_id: init_args[:icon_id],
      platform: platform,
      queue_id: queue_id,
      pregame_rank: pregame_rank,
      poll_count: 0
    }

    first_schedule_poll()

    {:ok, state}
  end

  @impl true
  def handle_info(:poll, state) do
    new_state = Map.update(state, :poll_count, 1, &(&1 + 1))
    Logger.debug("Polling attempt #{new_state.poll_count} for game results - #{state[:game_id]}")
    
    case fetch_game_results(
      state[:game_id], 
      state[:platform], 
      state[:summoner_puuid], 
      state[:summoner_id],
      state[:icon_id], 
      state[:pregame_rank],
      state[:queue_id]
    ) do
      :not_found ->
        if new_state.poll_count > 20 do
          Logger.warning("Giving up on fetching results for game #{state[:game_id]} after #{new_state.poll_count} attempts", [])
          {:stop, :normal, new_state}
        else
          schedule_poll()
          {:noreply, new_state}
        end
      _ ->
        Logger.debug("Game results successfully retrieved and alerts dispatched, shutting down.")
        {:stop, :normal, new_state}
    end
  end

  defp schedule_poll() do
    Process.send_after(self(), :poll, @poll_interval)
  end

  defp first_schedule_poll() do
    Process.send_after(self(), :poll, 1000)
  end
  
  # Ruft die aktuellen Rangdaten des Spielers ab spezifisch für die Queue
  defp get_current_rank(summoner_id, platform, queue_id) do
    if summoner_id && platform do
      case HttpClient.get_summoner_rank(summoner_id, String.to_atom(platform), queue_id) do
        {:ok, rank_data} ->
          # Wir speichern nicht im Redis, da wir immer den queue-spezifischen Rang abrufen wollen
          rank_data
        _ -> 
          # Wenn kein queue-spezifischer Rang gefunden wurde, versuchen wir den Standard-Rang
          case HttpClient.get_summoner_rank(summoner_id, String.to_atom(platform)) do
            {:ok, rank_data} -> rank_data
            _ -> nil
          end
      end
    else
      nil
    end
  end

  @spec fetch_game_results(String.t(), String.t(), String.t(), String.t(), String.t(), map(), integer() | nil) :: :not_found | nil
defp fetch_game_results(game_id, platform, puuid, summoner_id, icon_id, pregame_rank, queue_id) do
  Logger.debug("Fetching results for game #{game_id}... ")
  case HttpClient.get_match_result(game_id, String.to_atom(platform)) do
    :not_found ->
      Logger.debug("Game #{game_id} results still not available, will retry.")
      :not_found
    body ->
      Logger.debug("Successfully got game #{game_id} results!")
      game_results = GameResults.parse_from_body_response(body, puuid)
      
      # Neue Rangdaten abrufen - mit Verzögerung, da Riot API manchmal verzögert aktualisiert
      Process.sleep(2000)  # 2 Sekunden warten vor dem Abrufen neuer Rangdaten
      current_rank = get_current_rank(summoner_id, platform, queue_id)
      
      # Log original and current rank data for debugging
      if pregame_rank do
        Logger.info("Pre-game rank: #{pregame_rank["tier"]} #{pregame_rank["rank"]} (#{pregame_rank["leaguePoints"]} LP)")
      else
        Logger.info("No pre-game rank data available")
      end
      
      if current_rank do
        Logger.info("Current rank after game: #{current_rank["tier"]} #{current_rank["rank"]} (#{current_rank["leaguePoints"]} LP)")
      else
        Logger.info("No current rank data available")
      end
      
      # LP-Änderung berechnen, wenn Rangdaten vorhanden sind
      {lp_change, game_results_with_rank} = case {pregame_rank, current_rank} do
        {nil, nil} ->
          {0, game_results}
        {nil, current} ->
          # Wir haben jetzt Rangdaten, hatten aber keine zuvor
          {current["leaguePoints"], GameResults.update_with_rank_info(game_results, current, current["leaguePoints"])}
        {_original, nil} ->
          # Wir hatten Rangdaten, haben aber jetzt keine - Fixed unused variable warning by adding underscore
          {0, game_results}
        {original, current} ->
          # Beide Rangdaten vorhanden, LP-Änderung berechnen
          lp_diff = calculate_lp_diff(original, current, game_results.placement)
          
          {lp_diff, GameResults.update_with_rank_info(game_results, current, lp_diff)}
      end
      
      # Logge Details zur LP-Berechnung
      if pregame_rank != nil && current_rank != nil do
        Logger.info("LP calculation for queue #{queue_id}: Original: #{pregame_rank["tier"]} #{pregame_rank["rank"]} (#{pregame_rank["leaguePoints"]} LP) -> " <>
                  "Current: #{current_rank["tier"]} #{current_rank["rank"]} (#{current_rank["leaguePoints"]} LP) = #{lp_change} LP")
      end

      guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, puuid})
      channel_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_ids_channels, guild_ids})
      game_tag = HttpClient.get_gametag_from_puuid(puuid)
      
      AlertsDispatcher.dispatch_embed(
        ResultGame.create_embed(
          String.to_atom(platform),
          game_tag.game_name,
          icon_id,
          game_results_with_rank,
          game_tag.tag_line  # Add the tag_line parameter here
        ),
        channel_ids
      )
      nil
  end
end
  
  # Verbesserte LP-Differenzberechnung
  defp calculate_lp_diff(original, current, placement) do
    # Wenn Tier und Division gleich sind, einfache Subtraktion
    if original["tier"] == current["tier"] && original["rank"] == current["rank"] do
      current["leaguePoints"] - original["leaguePoints"]
    else
      # Bei Auf- oder Abstieg zwischen Divisionen
      tier_values = %{
        "IRON" => 1, "BRONZE" => 2, "SILVER" => 3, "GOLD" => 4,
        "PLATINUM" => 5, "EMERALD" => 6, "DIAMOND" => 7, "MASTER" => 8, "GRANDMASTER" => 9, "CHALLENGER" => 10
      }
      rank_values = %{"I" => 4, "II" => 3, "III" => 2, "IV" => 1}
      
      original_tier_value = tier_values[original["tier"]] || 0
      current_tier_value = tier_values[current["tier"]] || 0
      
      original_rank_value = rank_values[original["rank"]] || 0
      current_rank_value = rank_values[current["rank"]] || 0
      
      # Vergleiche die Gesamtwertung (Tier + Division)
      original_total = original_tier_value * 10 + original_rank_value
      current_total = current_tier_value * 10 + current_rank_value
      
      cond do
        # Aufstieg (z.B. Gold IV -> Gold III oder Gold I -> Platinum IV)
        current_total > original_total ->
          # Bei einem Aufstieg ist es wahrscheinlich ein gutes Ergebnis
          # Die genaue LP-Änderung ist schwer zu berechnen, da die Systeme unterschiedlich sind
          # Bei einem Sieg (Top 4) ist es wahrscheinlich ein Aufstieg mit positiven LP
          if placement <= 4 do
            # Schätzung: bei Top 4 +20 LP für normale Ränge
            20
          else
            # Unwahrscheinlich, aber möglich: Aufstieg trotz schlechter Platzierung
            10
          end
          
        # Abstieg (z.B. Gold III -> Gold IV oder Platinum IV -> Gold I)
        current_total < original_total ->
          # Bei einem Abstieg ist es wahrscheinlich ein schlechtes Ergebnis
          if placement > 4 do
            # Schätzung: bei Bottom 4 -20 LP
            -20
          else
            # Unwahrscheinlich: Abstieg trotz guter Platzierung
            -10
          end
          
        # Gleich geblieben (sollte nicht vorkommen, da wir bereits überprüft haben, dass sie unterschiedlich sind)
        true ->
          current["leaguePoints"] - original["leaguePoints"]
      end
    end
  end
end
