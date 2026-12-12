defmodule TftTracker.Tracking.GameTransitionTest do
  use ExUnit.Case, async: true

  alias TftTracker.Riot.LiveGame
  alias TftTracker.Tracking.GameTransition

  defp game(id, queue \\ 1100), do: %LiveGame{id: id, queue_id: queue}

  # Feeds the polls one by one and returns the actions of each as short tuples.
  defp run(polls) do
    {actions, _} =
      Enum.map_reduce(polls, GameTransition.new(), fn poll, state ->
        {actions, state} = GameTransition.step(state, poll)

        {Enum.map(actions, fn
           {:finish, game} -> {:finish, game.id}
           {:announce, game, previous} -> {:announce, game.id, previous && previous.id}
         end), state}
      end)

    actions
  end

  test "dead in last place, left early and queued again" do
    assert run([game("A"), nil, game("B"), game("B")]) == [
             [{:announce, "A", nil}],
             [{:finish, "A"}],
             [{:announce, "B", "A"}],
             []
           ]
  end

  test "the next game is found without an empty poll in between" do
    assert run([game("A"), game("B")]) == [
             [{:announce, "A", nil}],
             [{:finish, "A"}, {:announce, "B", "A"}]
           ]
  end

  test "a left game that Riot reports again is ignored" do
    assert run([game("A"), nil, game("A"), game("B"), game("A"), game("B")]) == [
             [{:announce, "A", nil}],
             [{:finish, "A"}],
             [],
             [{:announce, "B", "A"}],
             [{:finish, "B"}],
             []
           ]
  end

  test "the rank before a game only closes a game of the same queue" do
    assert [_, _, [{:announce, "B", nil}]] = run([game("A"), nil, game("B", 1160)])
  end
end
