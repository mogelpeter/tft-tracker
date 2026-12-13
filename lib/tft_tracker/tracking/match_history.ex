defmodule TftTracker.Tracking.MatchHistory do
  @moduledoc """
  Finds finished games in the match history and posts their results.

  This works without the spectator API, which answers "not in game" for running TFT games
  (RiotGames/developer-relations#1195). Games the live alert did pick up are left to the
  result worker.

  The match history has no rank, so the rank after the last seen game is stored and compared
  with the rank after the next one.
  """

  alias TftTracker.Discord.{Embeds, Messages, Team}
  alias TftTracker.Riot.{Assets, Client, GameResult, Placements, Queue, Rank}
  alias TftTracker.Store
  require Logger

  # Older games are not worth an alert, e.g. after the bot was offline.
  @max_age :timer.hours(3)
  # How long Riot may take to count a finished game in the rank.
  @rank_grace :timer.minutes(10)
  # More games than this do not fit into @max_age.
  @fetch 5
  @keep 30

  @spec check(Store.puuid()) :: :ok | {:error, term()}
  def check(puuid) do
    with %{} = player <- Store.player(puuid),
         {:ok, ids} <- Client.match_ids(puuid, player.platform, @fetch) do
      case Store.history(puuid) do
        nil -> start_history(player, ids)
        history -> check_new(player, history, ids)
      end
    else
      {:error, reason} -> {:error, reason}
      _ -> :ok
    end
  end

  # Games from before tracking started are only remembered.
  defp start_history(player, ids) do
    with {:ok, ranks} <- Client.ranks(player.puuid, player.platform),
         do: save(player, ids, stored_ranks(ranks, Queue.ranked()))
  end

  defp check_new(%{puuid: puuid} = player, history, ids) do
    # Open before reported: the result worker marks a game before it closes it.
    open = Enum.map(Store.open_games(puuid), &elem(&1, 0))

    case Enum.reverse(ids) -- (history["ids"] ++ open) do
      [] ->
        :ok

      new ->
        {reported, new} = Enum.split_with(new, &Store.reported?(puuid, &1))
        report(player, history, reported, fetch_results(player, new))
    end
  end

  # A match that cannot be read is left out and tried again next time. It must not hold up
  # the others.
  defp fetch_results(player, ids) do
    Enum.flat_map(ids, fn id ->
      case Client.match(id, player.platform) do
        {:ok, body} ->
          [GameResult.parse(id, body, player.puuid)]

        other ->
          Logger.warning("Match #{id} is not readable yet: #{inspect(other)}")
          []
      end
    end)
  end

  defp report(player, history, reported, results) do
    with {:ok, ranks} <- Client.ranks(player.puuid, player.platform) do
      before = Map.new(Queue.ranked(), &{&1, history["ranks"][to_string(&1)]})
      games = Enum.frequencies_by(results, & &1.queue_id)

      {ready, waiting} =
        Enum.split_with(results, fn %{queue_id: queue} = result ->
          rank_counted?(before[queue], ranks[queue], games[queue]) or
            GameResult.age(result) > @rank_grace
        end)

      seen = Enum.reverse(reported) ++ history["ids"]

      # Saved after every message, so a crash in between cannot post a result twice.
      {seen, undelivered} =
        Enum.reduce(ready, {seen, []}, fn %{queue_id: queue} = result, {seen, undelivered} ->
          # With several new games the current rank belongs to none of them in particular.
          result =
            if games[queue] == 1,
              do:
                GameResult.put_rank(
                  result,
                  ranks[queue],
                  Rank.lp_change(before[queue], ranks[queue])
                ),
              else: result

          case post(player, result, ranks) do
            :ok ->
              seen = [result.match_id | seen]
              save(player, seen, history["ranks"])
              {seen, undelivered}

            :retry ->
              {seen, [result | undelivered]}
          end
        end)

      # A game the live alert delivered moved the rank of one of the queues.
      moved = if reported == [], do: Map.keys(games), else: Queue.ranked()
      unfinished = Enum.map(waiting ++ undelivered, & &1.queue_id)
      settled = Enum.filter(Queue.ranked(), &(&1 in moved and &1 not in unfinished))

      save(player, seen, Map.merge(history["ranks"], stored_ranks(ranks, settled)))
    end
  end

  # Without both ranks there is nothing to wait for.
  defp rank_counted?(before, now, games) do
    case Rank.games_between(before, now) do
      nil -> true
      counted -> counted >= games
    end
  end

  defp post(player, result, ranks) do
    if Queue.ranked?(result.queue_id) and GameResult.age(result) <= @max_age do
      Assets.put_set(result.set_number)
      Logger.info("Posting the result of #{result.match_id} for #{player.name}")

      result = Placements.mark(result, player, ranks)
      {embed, extras} = Team.attach(Embeds.Result.build(player, result), result)

      case Messages.post(Store.channels(player.puuid), embed, extras) do
        {[], [_ | _]} -> :retry
        _ -> :ok
      end
    else
      :ok
    end
  end

  # JSON has no integer keys.
  defp stored_ranks(ranks, queues), do: Map.new(queues, &{to_string(&1), ranks[&1]})

  defp save(player, ids, ranks),
    do: Store.put_history(player.puuid, %{"ids" => Enum.take(ids, @keep), "ranks" => ranks})
end
