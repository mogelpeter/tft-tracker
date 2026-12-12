defmodule Tft_tracker.Summoner.GameTransition do
  @moduledoc """
  Turns consecutive spectator polls into what has to happen: a game ended, a game started.

  A player who is eliminated can leave and queue again while the old game is still running, so
  games that were left are remembered and never picked up a second time.
  """

  alias Tft_tracker.Structs.LiveGameData

  @remember 10

  @type action ::
          {:finish, LiveGameData.t()}
          | {:announce, LiveGameData.t(), previous :: LiveGameData.t() | nil}

  def new(puuid), do: %{current: %LiveGameData{puuid: puuid}, finished: []}

  @doc """
  `previous` of an announcement is the last finished game of the same queue: the rank before
  the new game is the rank after that one.
  """
  @spec step(map(), LiveGameData.t()) :: {[action()], map()}
  def step(%{current: current, finished: finished} = state, data) do
    data =
      if Enum.any?(finished, &(&1.game_id == data.game_id)),
        do: %LiveGameData{puuid: data.puuid},
        else: data

    if data.game_id == current.game_id do
      {[], %{state | current: data}}
    else
      {ended, finished} =
        if current.game_id,
          do: {[{:finish, current}], Enum.take([current | finished], @remember)},
          else: {[], finished}

      started =
        if data.game_id,
          do: [{:announce, data, Enum.find(finished, &(&1.queue_id == data.queue_id))}],
          else: []

      {ended ++ started, %{current: data, finished: finished}}
    end
  end
end
