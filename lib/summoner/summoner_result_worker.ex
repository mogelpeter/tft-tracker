defmodule Tft_tracker.SummonerResultWorker do
  @moduledoc """
  This worker is invoked when the player isn't detected as in-game anymore and results of the game should then be fetched.
  Each game waiting his results to be fetched have his unique worker.
  """

  alias Tft_tracker.Embeds.ResultGame
  alias Tft_tracker.AlertsDispatcher
  alias Tft_tracker.Structs.GameResults
  alias Tft_tracker.HttpClient
  alias Tft_tracker.Types.Rank
  require Logger
  use GenServer

  @poll_interval 60_000
  # A match appears when its last player is out; a player who left early waits longest.
  @max_polls 90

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
    
    platform = state[:platform]

    outcome =
      fetch_game_results(
        state[:game_id], platform, state[:summoner_puuid], state[:summoner_id],
        state[:icon_id], state[:pregame_rank], state[:queue_id]
      )

    cond do
      outcome == :done ->
        {:stop, :normal, new_state}

      new_state.poll_count <= @max_polls ->
        schedule_poll()
        {:noreply, new_state}

      true ->
        Logger.warning("Giving up on game #{state[:game_id]} after #{new_state.poll_count} attempts")
        send_fallback_notification(state)
        {:stop, :normal, new_state}
    end
  end

  defp schedule_poll() do
    Process.send_after(self(), :poll, Application.get_env(:tft_tracker, :result_poll_interval, @poll_interval))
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
      Logger.info("Dropping result of game #{game_id}: summoner is no longer tracked")
      :done
    else
      case HttpClient.get_match_result(game_id, String.to_atom(platform)) do
        :not_found ->
          Logger.debug("Game #{game_id} results still not available, will retry.")
          :not_found

        {:error, reason} ->
          Logger.warning("Could not fetch game #{game_id}, will retry: #{reason}")
          :not_found

        body ->
          Logger.debug("Successfully got game #{game_id} results!")
          game_results = GameResults.parse_from_body_response(body, puuid)

          if game_results.set_number do
            Application.put_env(:tft_tracker, :current_tft_set, game_results.set_number)
          end

          Process.sleep(2000)
          # If the player already started another game, the rank at that moment is the
          # rank after this one; the live rank may include later games by now.
          current_rank =
            GenServer.call(Tft_tracker.RedisWorker, {:get_postgame_rank, puuid, game_id}) ||
              get_current_rank(puuid, platform, queue_id)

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

          {lp_change, game_results_with_rank} =
            if current_rank do
              # Without a pre-game entry (placements, restart) the change is unknown.
              diff = pregame_rank && Rank.lp_diff(pregame_rank, current_rank)
              {diff, GameResults.update_with_rank_info(game_results, current_rank, diff)}
            else
              {nil, game_results}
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

          deliver(puuid, game_id, message_ids, embed, channel_ids)
      end
    end
  end

  # Edits the live messages of this game; sends a new one only if there is none.
  defp deliver(puuid, game_id, [], embed, channel_ids) do
    AlertsDispatcher.dispatch_embed(embed, channel_ids)
    forget(puuid, game_id)
  end

  defp deliver(puuid, game_id, message_ids, embed, _channel_ids) do
    case AlertsDispatcher.edit_messages(message_ids, embed) do
      [] ->
        forget(puuid, game_id)

      failed ->
        # Keep only what is still to do and try again on the next poll.
        GenServer.call(Tft_tracker.RedisWorker, {:store_game_message_ids, puuid, game_id, failed})
        :retry
    end
  end

  defp forget(puuid, game_id) do
    GenServer.call(Tft_tracker.RedisWorker, {:delete_game_message_ids, puuid, game_id})
    :done
  end

  # The result never showed up: still close the live message.
  defp send_fallback_notification(state) do
    puuid = state[:summoner_puuid]
    game_id = state[:game_id]

    {game_name, tag_line} =
      case HttpClient.get_gametag_from_puuid(puuid) do
        %{game_name: name, tag_line: tag} -> {name, tag}
        _ -> {"Unknown", "TFT"}
      end

    embed = create_fallback_embed(game_name, tag_line, game_id)
    message_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_game_message_ids, puuid, game_id})
    guild_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_summoner_guilds, puuid})
    channel_ids = GenServer.call(Tft_tracker.RedisWorker, {:get_guild_ids_channels, guild_ids})

    deliver(puuid, game_id, message_ids, embed, channel_ids)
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
