defmodule TftTracker.Tracking.GameTransition do
  @moduledoc """
  Turns consecutive spectator polls into what has to happen: a game ended, a game started.

  A player who is eliminated can leave and queue again while the old game is still running, so
  games that were left are remembered and never picked up a second time.
  """

  alias TftTracker.Riot.LiveGame

  @remember 10

  @type state :: %{current: LiveGame.t() | nil, finished: [LiveGame.t()]}
  @type action ::
          {:finish, LiveGame.t()}
          | {:announce, LiveGame.t(), previous :: LiveGame.t() | nil}

  @spec new() :: state()
  def new, do: %{current: nil, finished: []}

  @doc """
  `polled` is the running game or nil. `previous` of an announcement is the last finished game
  of the same queue: the rank before the new game is the rank after that one.
  """
  @spec step(state(), LiveGame.t() | nil) :: {[action()], state()}
  def step(%{current: current, finished: finished} = state, polled) do
    polled = if polled && Enum.any?(finished, &(&1.id == polled.id)), do: nil, else: polled

    if id(polled) == id(current) do
      {[], state}
    else
      finished = if current, do: Enum.take([current | finished], @remember), else: finished
      ended = if current, do: [{:finish, current}], else: []

      started =
        if polled,
          do: [{:announce, polled, Enum.find(finished, &(&1.queue_id == polled.queue_id))}],
          else: []

      {ended ++ started, %{current: polled, finished: finished}}
    end
  end

  defp id(nil), do: nil
  defp id(game), do: game.id
end
