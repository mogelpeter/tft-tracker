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

  @poll_interval 60000 # 60 seconds (reduced frequency to prevent rate limiting)

  def start_link(init_args) do
    name = String.to_atom("#{Keyword.fetch!(init_args, :summoner_puuid)}-#{init_args[:game_id]}_result_worker")
    GenServer.start_link(__MODULE__, init_args, name: name)
  end

  @impl true
  def init(init_args) do
    Logger.info("Initializing Result Worker for Summoner #{init_args[:summoner_puuid]}... ")

    # Store original rank data for comparison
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
        if new_state.poll_count > 40 do
          Logger.warning("Giving up on fetching results for game #{state[:game_id]} after #{new_state.poll_count} attempts", [])

          # Send a fallback message when we can't get results after many attempts
          # This ensures that users at least know the game ended, even without detailed results
          send_fallback_notification(state)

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
  
  # Retrieve current rank data for the player specific to the queue
  defp get_current_rank(puuid, platform, queue_id) do
    if puuid && platform do
      case HttpClient.get_summoner_rank(puuid, String.to_atom(platform), queue_id) do
        {:ok, rank_data} -> rank_data
        _ -> nil
      end
    else
      nil
    end
  end

  defp fetch_game_results(game_id, platform, puuid, _summoner_id, icon_id, pregame_rank, queue_id) do
    Logger.debug("Fetching results for game #{game_id}... ")

    if is_nil(platform) do
      Logger.error("Cannot fetch game results for #{game_id}: platform is nil (summoner may have been unregistered)")
      :not_found
    else
      case HttpClient.get_match_result(game_id, String.to_atom(platform)) do
        :not_found ->
          Logger.debug("Game #{game_id} results still not available, will retry.")
          :not_found

        body ->
          Logger.debug("Successfully got game #{game_id} results!")
          game_results = GameResults.parse_from_body_response(body, puuid)

          if game_results.set_number do
            Application.put_env(:tft_tracker, :current_tft_set, game_results.set_number)
          end

          Process.sleep(2000)
          current_rank = get_current_rank(puuid, platform, queue_id)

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

          {lp_change, game_results_with_rank} = case {pregame_rank, current_rank} do
            {nil, nil} ->
              {0, game_results}
            {nil, current} ->
              {current["leaguePoints"], GameResults.update_with_rank_info(game_results, current, current["leaguePoints"])}
            {_original, nil} ->
              {0, game_results}
            {original, current} ->
              lp_diff = calculate_lp_diff(original, current, game_results.placement)
              {lp_diff, GameResults.update_with_rank_info(game_results, current, lp_diff)}
          end

          if pregame_rank != nil && current_rank != nil do
            Logger.info("LP calculation for queue #{queue_id}: Original: #{pregame_rank["tier"]} #{pregame_rank["rank"]} (#{pregame_rank["leaguePoints"]} LP) -> " <>
                      "Current: #{current_rank["tier"]} #{current_rank["rank"]} (#{current_rank["leaguePoints"]} LP) = #{lp_change} LP")
          end

          # Retrieve message IDs first — before game_tag, so existing in-game embeds are
          # always updated even if the Riot gametag API call fails transiently.
          Logger.debug("Attempting to retrieve message IDs for game #{game_id} (puuid: #{puuid})")
          message_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_game_message_ids, puuid, game_id})
          Logger.debug("Retrieved #{length(message_ids)} message IDs for game #{game_id}: #{inspect(message_ids)}")

          guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, puuid})
          channel_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_ids_channels, guild_ids})
          game_tag = HttpClient.get_gametag_from_puuid(puuid)

          {game_name, tag_line} = case game_tag do
            %{game_name: gn, tag_line: tl} when is_binary(gn) and is_binary(tl) -> {gn, tl}
            _ -> {"Unknown", "TFT"}
          end

          embed = ResultGame.create_embed(
            String.to_atom(platform),
            game_name,
            icon_id,
            game_results_with_rank,
            tag_line
          )

          if game_tag && length(channel_ids) > 0 do
            Logger.info("Sending game result embed for #{game_name}##{tag_line}")

            if length(message_ids) > 0 do
              Logger.info("Editing #{length(message_ids)} existing in-game messages for game #{game_id}")
              AlertsDispatcher.edit_messages(message_ids, embed)
              GenServer.call(Tft_tracker.RedisWorker, {:delete_game_message_ids, puuid, game_id})
              Logger.info("Successfully edited existing messages and cleaned up message IDs for game #{game_id}")
            else
              Logger.info("No existing messages found for game #{game_id} (puuid: #{puuid}), sending new game result embed")
              case AlertsDispatcher.dispatch_embed(embed, channel_ids) do
                :no_valid_channels ->
                  Logger.warning("No valid channels found for dispatching game result embed")
                _ ->
                  Logger.debug("Game result embed dispatched successfully")
              end
            end
          else
            if length(message_ids) > 0 do
              Logger.warning("game_tag unavailable for #{puuid}, still editing #{length(message_ids)} existing embed(s) for game #{game_id}")
              AlertsDispatcher.edit_messages(message_ids, embed)
              GenServer.call(Tft_tracker.RedisWorker, {:delete_game_message_ids, puuid, game_id})
            else
              Logger.warning("Unable to send game result: missing game_tag (#{inspect(game_tag)}) or no channels (#{length(channel_ids)})")
            end
          end

          nil
      end
    end
  end
  
  # Improved LP difference calculation
  defp calculate_lp_diff(original, current, placement) do
    # If tier and division are the same, simple subtraction
    if original["tier"] == current["tier"] && original["rank"] == current["rank"] do
      current["leaguePoints"] - original["leaguePoints"]
    else
      # For promotion or demotion between divisions
      tier_values = %{
        "IRON" => 1, "BRONZE" => 2, "SILVER" => 3, "GOLD" => 4,
        "PLATINUM" => 5, "EMERALD" => 6, "DIAMOND" => 7, "MASTER" => 8, "GRANDMASTER" => 9, "CHALLENGER" => 10
      }
      rank_values = %{"I" => 4, "II" => 3, "III" => 2, "IV" => 1}
      
      original_tier_value = tier_values[original["tier"]] || 0
      current_tier_value = tier_values[current["tier"]] || 0
      
      original_rank_value = rank_values[original["rank"]] || 0
      current_rank_value = rank_values[current["rank"]] || 0

      # Compare overall rating (Tier + Division)
      original_total = original_tier_value * 10 + original_rank_value
      current_total = current_tier_value * 10 + current_rank_value

      cond do
        # Promotion (e.g. Gold IV -> Gold III or Gold I -> Platinum IV)
        current_total > original_total ->
          # For a promotion it's likely a good result
          # The exact LP change is hard to calculate since the systems differ
          # For a win (Top 4) it's likely a promotion with positive LP
          if placement <= 4 do
            # Estimate: for Top 4 +20 LP for normal ranks
            20
          else
            # Unlikely but possible: promotion despite bad placement
            10
          end

        # Demotion (e.g. Gold III -> Gold IV or Platinum IV -> Gold I)
        current_total < original_total ->
          # For a demotion it's likely a bad result
          if placement > 4 do
            # Estimate: for Bottom 4 -20 LP
            -20
          else
            # Unlikely: demotion despite good placement
            -10
          end

        # Stayed the same (shouldn't happen since we already checked they're different)
        true ->
          current["leaguePoints"] - original["leaguePoints"]
      end
    end
  end

  # Send fallback notification when game results cannot be fetched
  defp send_fallback_notification(state) do
    guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, state[:summoner_puuid]})
    channel_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_ids_channels, guild_ids})
    game_tag = HttpClient.get_gametag_from_puuid(state[:summoner_puuid])

    if game_tag && length(channel_ids) > 0 do
      Logger.info("Sending fallback 'game ended' message for #{game_tag.game_name}##{game_tag.tag_line}")

      fallback_embed = create_fallback_embed(game_tag.game_name, game_tag.tag_line, state[:game_id])

      case AlertsDispatcher.dispatch_embed(fallback_embed, channel_ids) do
        :no_valid_channels ->
          Logger.warning("No valid channels found for dispatching fallback embed")
        _ ->
          Logger.info("Fallback embed dispatched successfully")
      end
    else
      Logger.warning("Unable to send fallback notification: missing game_tag (#{inspect(game_tag)}) or no channels (#{length(channel_ids)})")
    end
  end

  defp create_fallback_embed(game_name, tag_line, _game_id) do
    import Nostrum.Struct.Embed

    %Nostrum.Struct.Embed{}
    |> put_author("Game Ended", "", nil)
    |> put_title("Game Results Unavailable")
    |> put_description("**#{game_name}##{tag_line}** finished a TFT game, but detailed results could not be retrieved.")
    |> put_color(12336438)
    |> put_timestamp("#{DateTime.utc_now() |> DateTime.to_iso8601()}")
    |> put_footer("TFT Set #{Tft_tracker.Helpers.EmbedConstants.current_set()}", nil)
  end
end
