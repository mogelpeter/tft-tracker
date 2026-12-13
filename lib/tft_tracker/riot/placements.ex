defmodule TftTracker.Riot.Placements do
  @moduledoc """
  A player without a league entry is still in placements. Riot does not say how far, so the
  ranked games of the set are counted in the match history.
  """

  alias TftTracker.Riot.{Client, GameResult, Platform, Queue}

  @needed 5
  @listed 30
  # Keeps the request limit free for the other players.
  @max_fetches 10

  def needed, do: @needed

  @doc "Marks a ranked result of a player without a league entry."
  @spec mark(GameResult.t(), map(), %{Queue.id() => map()}) :: GameResult.t()
  def mark(%{queue_id: queue} = result, player, ranks) do
    if Queue.ranked?(queue) and not is_map_key(ranks, queue),
      do: %{result | placements: %{played: played(player.puuid, player.platform, result)}},
      else: result
  end

  @doc """
  Games of the result's queue and set up to and including this one, nil if that cannot be
  told.
  """
  @spec played(String.t(), Platform.t(), GameResult.t()) :: pos_integer() | nil
  def played(puuid, platform, result) do
    case Client.match_ids(puuid, platform, @listed) do
      {:ok, ids} -> count(ids, platform, result, 0, 0)
      _ -> nil
    end
  end

  # Newest first.
  defp count(_, _, _, @needed, _), do: @needed
  # A full list may have cut off older games.
  defp count([], _, _, found, fetched) when fetched < @listed, do: max(found, 1)
  defp count([], _, _, _, _), do: nil
  defp count(_, _, _, _, @max_fetches), do: nil

  defp count([id | ids], platform, result, found, fetched) do
    case Client.match(id, platform) do
      {:ok, %{"info" => info}} ->
        queue = info["queueId"] || info["queue_id"]

        cond do
          # The set before: nothing older counts.
          Queue.ranked?(queue) and info["tft_set_number"] < result.set_number ->
            max(found, 1)

          queue == result.queue_id and info["tft_set_number"] == result.set_number and
              info["game_datetime"] <= result.ended_at ->
            count(ids, platform, result, found + 1, fetched + 1)

          true ->
            count(ids, platform, result, found, fetched + 1)
        end

      _ ->
        nil
    end
  end
end
