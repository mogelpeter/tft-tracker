defmodule Tft_tracker.Summoner.MatchHistory do
  @moduledoc """
  Finds finished games in the match history and posts their results.

  This works without the spectator API, which answers "not in game" for running TFT games
  (RiotGames/developer-relations#1195). Games the live alert did pick up are left to the
  result worker.

  The match history has no rank, so the rank after the last seen game is kept to compute the
  LP change of the next one.
  """

  alias Tft_tracker.AlertsDispatcher
  alias Tft_tracker.Embeds.ResultGame
  alias Tft_tracker.HttpClient
  alias Tft_tracker.RedisWorker
  alias Tft_tracker.Structs.GameResults
  alias Tft_tracker.Types.Queues
  alias Tft_tracker.Types.Rank

  require Logger

  @queues [1100, 1160]
  # Older games are not worth an alert, e.g. after the bot was offline.
  @max_age_ms :timer.hours(3)
  # How long to wait for Riot to count a finished game in the rank.
  @rank_grace_ms :timer.minutes(10)
  @keep_ids 20

  @spec check(String.t()) :: :ok | {:error, term()}
  def check(puuid) do
    with platform when is_binary(platform) <- redis({:get_summoner_platform, puuid}),
         platform = String.to_atom(platform),
         {:ok, ids} <- HttpClient.get_match_ids(puuid, platform) do
      case redis({:get_history, puuid}) do
        nil -> start_history(puuid, platform, ids)
        history -> report_new(puuid, platform, history, ids)
      end
    else
      nil -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # Games from before tracking started are only remembered.
  defp start_history(puuid, platform, ids) do
    with {:ok, ranks} <- fetch_ranks(puuid, platform, @queues) do
      redis({:put_history, puuid, %{"ids" => ids, "ranks" => ranks}})
    end
  end

  defp report_new(puuid, platform, history, ids) do
    # Pending before reported: the result worker marks a game before it closes it.
    pending = Enum.map(redis({:get_pending_games, puuid}), &elem(&1, 0))
    new = Enum.reverse(ids) -- (history["ids"] ++ pending)
    {reported, unreported} = Enum.split_with(new, &redis({:reported?, puuid, &1}))

    with {:ok, matches} <- fetch_matches(unreported, platform),
         queues = Enum.uniq(Enum.map(matches, & &1.queue)),
         # A game the live alert delivered moved the rank of one of the queues.
         queues = if(reported == [], do: queues, else: @queues),
         {:ok, ranks} <- fetch_ranks(puuid, platform, Enum.filter(queues, &(&1 in @queues))) do
      {ready, waiting} = Enum.split_with(matches, &ready?(&1, matches, history, ranks))

      Enum.each(ready, &post(puuid, platform, &1, matches, history, ranks))

      seen = reported ++ Enum.map(ready, & &1.id)
      waiting_queues = Enum.map(waiting, &to_string(&1.queue))

      redis(
        {:put_history, puuid,
         %{
           "ids" => Enum.take(Enum.reverse(seen) ++ history["ids"], @keep_ids),
           "ranks" => Map.merge(history["ranks"], Map.drop(ranks, waiting_queues))
         }}
      )
    end
  end

  defp fetch_matches(ids, platform) do
    Enum.reduce_while(ids, {:ok, []}, fn id, {:ok, matches} ->
      case HttpClient.get_match_result(id, platform) do
        %{"info" => info} = body ->
          match = %{id: id, queue: info["queueId"], ended: info["game_datetime"], body: body}
          {:cont, {:ok, matches ++ [match]}}

        other ->
          {:halt, {:error, {:match, id, other}}}
      end
    end)
  end

  defp fetch_ranks(puuid, platform, queues) do
    Enum.reduce_while(queues, {:ok, %{}}, fn queue, {:ok, ranks} ->
      case HttpClient.get_summoner_rank(puuid, platform, queue) do
        {:ok, entry} -> {:cont, {:ok, Map.put(ranks, to_string(queue), entry)}}
        :not_ranked -> {:cont, {:ok, Map.put(ranks, to_string(queue), nil)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp ready?(match, matches, history, ranks) do
    games_since(match.queue, history, ranks) >= count(matches, match.queue) or
      age(match) > @rank_grace_ms
  end

  # Ranked games counted since the stored rank; without both ranks there is nothing to wait for.
  defp games_since(queue, history, ranks) do
    case {history["ranks"][to_string(queue)], ranks[to_string(queue)]} do
      {%{} = before, %{} = now} -> games(now) - games(before)
      _ -> @keep_ids
    end
  end

  defp games(entry), do: (entry["wins"] || 0) + (entry["losses"] || 0)
  defp count(matches, queue), do: Enum.count(matches, &(&1.queue == queue))
  defp age(match), do: System.os_time(:millisecond) - (match.ended || 0)

  defp post(puuid, platform, match, matches, history, ranks) do
    if Queues.is_ranked_queue?(match.queue) and age(match) <= @max_age_ms do
      results = GameResults.parse_from_body_response(match.body, puuid)
      results = add_rank(results, match.queue, matches, history, ranks)

      {game_name, tag_line} =
        case HttpClient.get_gametag_from_puuid(puuid) do
          %{game_name: name, tag_line: tag} when is_binary(name) and is_binary(tag) -> {name, tag}
          _ -> {"Unknown", "TFT"}
        end

      icon_id = redis({:get_summoner_icon_id, puuid})
      embed = ResultGame.create_embed(platform, game_name, icon_id, results, tag_line)
      channel_ids = redis({:get_guild_ids_channels, redis({:get_summoner_guilds, puuid})})

      if results.set_number,
        do: Application.put_env(:tft_tracker, :current_tft_set, results.set_number)

      Logger.info("Posting result of game #{match.id} from the match history")
      # Synchronous, so several games arrive in the order they were played.
      AlertsDispatcher.dispatch_embed_with_message_ids(embed, channel_ids)
    end
  end

  # The LP change is only known if exactly one game lies between the two ranks.
  defp add_rank(results, queue, matches, history, ranks) do
    now = ranks[to_string(queue)]

    if now do
      diff =
        if count(matches, queue) == 1 and history["ranks"][to_string(queue)] != nil and
             games_since(queue, history, ranks) == 1,
           do: Rank.lp_diff(history["ranks"][to_string(queue)], now)

      # Several missed games: the current rank does not belong to any single one of them.
      if count(matches, queue) == 1,
        do: GameResults.update_with_rank_info(results, now, diff),
        else: results
    else
      results
    end
  end

  defp redis(request), do: GenServer.call(RedisWorker, request, 10_000)
end
