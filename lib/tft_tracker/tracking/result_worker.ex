defmodule TftTracker.Tracking.ResultWorker do
  @moduledoc """
  Waits until an announced game shows up in the match API and edits its messages into the
  result. One worker per game.
  """
  use GenServer, restart: :transient

  alias TftTracker.Discord.{Embeds, Messages, Team}
  alias TftTracker.Riot.{Client, GameResult, Placements, Rank}
  alias TftTracker.{Safely, Store}
  alias TftTracker.Tracking.PlayerSupervisor
  require Logger

  @interval :timer.minutes(1)
  # A match appears when its last player is out; a player who left early waits longest.
  @max_polls 90
  # How long Riot may take to count a finished game in the rank.
  @rank_grace :timer.minutes(10)

  def start_link({puuid, game_id, _meta} = args) do
    name = PlayerSupervisor.via({__MODULE__, puuid, game_id})
    GenServer.start_link(__MODULE__, args, name: name)
  end

  @impl true
  def init({puuid, game_id, meta}) do
    send(self(), :poll)
    {:ok, %{puuid: puuid, game_id: game_id, icon_id: meta["icon_id"], polls: 0}}
  end

  @impl true
  def handle_info(:poll, state) do
    state = %{state | polls: state.polls + 1}

    case Safely.run("Result of #{state.game_id}", fn -> poll(state) end) do
      :done ->
        {:stop, :normal, state}

      _ when state.polls >= @max_polls ->
        Logger.warning("Giving up on the result of #{state.game_id}")
        {:stop, :normal, state}

      _ ->
        Process.send_after(self(), :poll, interval())
        {:noreply, state}
    end
  end

  defp poll(state) do
    case Store.player(state.puuid) do
      nil -> :done
      player -> poll(state, player)
    end
  end

  defp poll(%{game_id: game_id, polls: polls} = state, player) do
    case Client.match(game_id, player.platform) do
      {:ok, body} ->
        result = GameResult.parse(game_id, body, player.puuid)

        with {:ok, result} <- add_rank(result, player) do
          embed = Embeds.Result.build(player, result, state.icon_id)
          deliver(state, Team.attach(embed, result))
        end

      _ when polls >= @max_polls ->
        deliver(state, {Embeds.Result.unavailable(player), []})

      _ ->
        :retry
    end
  end

  defp add_rank(%{queue_id: queue_id} = result, %{puuid: puuid} = player) do
    before = Store.rank(puuid, result.match_id, :pregame)

    # If the next game has started, the rank at that moment is the one after this game; the
    # current rank may include later games by now.
    current =
      with nil <- Store.rank(puuid, result.match_id, :postgame),
           {:ok, ranks} <- Client.ranks(puuid, player.platform),
           do: {:fetched, ranks}

    now =
      case current do
        {:fetched, ranks} -> ranks[queue_id]
        {:error, _} -> nil
        entry -> entry
      end

    outdated? = match?({:error, _}, current) or Rank.games_between(before, now) == 0

    if outdated? and GameResult.age(result) < @rank_grace do
      :retry
    else
      result = GameResult.put_rank(result, now, Rank.lp_change(before, now))

      case current do
        {:fetched, ranks} -> {:ok, Placements.mark(result, player, ranks)}
        _ -> {:ok, result}
      end
    end
  end

  # Edits the messages of this game; sends a new one only if there is none.
  defp deliver(%{puuid: puuid, game_id: game_id}, {embed, extras}) do
    case Store.messages(puuid, game_id) do
      [] ->
        case Messages.post(Store.channels(puuid), embed, extras) do
          {[], [_ | _]} -> :retry
          _ -> close(puuid, game_id)
        end

      messages ->
        case Messages.edit(messages, embed, extras) do
          [] ->
            close(puuid, game_id)

          failed ->
            # Only these are tried again on the next poll.
            Store.put_messages(puuid, game_id, failed)
            :retry
        end
    end
  end

  defp close(puuid, game_id) do
    Store.close_game(puuid, game_id)
    :done
  end

  defp interval, do: Application.get_env(:tft_tracker, :result_poll_interval, @interval)
end
