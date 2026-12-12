defmodule TftTracker.Tracking.LiveWorker do
  @moduledoc """
  Asks the spectator API for running games, announces them and hands finished ones to a
  `ResultWorker`.
  """
  use GenServer

  alias TftTracker.Discord.{Embeds, Messages}
  alias TftTracker.Riot.{Client, Queue}
  alias TftTracker.{Safely, Store}
  alias TftTracker.Tracking.{GameTransition, PlayerSupervisor}
  require Logger

  @interval :timer.seconds(30)

  def start_link(puuid),
    do: GenServer.start_link(__MODULE__, puuid, name: PlayerSupervisor.via({__MODULE__, puuid}))

  @impl true
  def init(puuid), do: {:ok, new(puuid), {:continue, :resume}}

  @doc false
  def new(puuid), do: %{puuid: puuid, games: GameTransition.new()}

  # Games that were announced before a restart.
  @impl true
  def handle_continue(:resume, state) do
    Safely.run("Resuming games", fn ->
      for {game_id, meta} <- Store.open_games(state.puuid),
          do: PlayerSupervisor.start_result_worker(state.puuid, game_id, meta)
    end)

    # Spread the players, they all start at the same moment.
    Process.send_after(self(), :poll, 1_000 + :rand.uniform(5_000))
    {:noreply, state}
  end

  @impl true
  def handle_info(:poll, state) do
    Process.send_after(self(), :poll, @interval)

    # After a failure the last known state stays, an outage is not the end of a game.
    case Safely.run("Live check", fn -> poll(state) end) do
      :failed -> {:noreply, state}
      games -> {:noreply, %{state | games: games}}
    end
  end

  defp poll(%{puuid: puuid, games: games}) do
    with %{} = player <- Store.player(puuid),
         {:ok, game} <- running_game(player) do
      {actions, games} = GameTransition.step(games, game)
      Enum.each(actions, &handle_action(&1, player))
      games
    else
      _ -> games
    end
  end

  # Other queues count as "no game": any earlier ranked game is over then.
  defp running_game(player) do
    case Client.live_game(player.puuid, player.platform) do
      {:ok, game} -> {:ok, if(Queue.ranked?(game.queue_id), do: game)}
      :not_found -> {:ok, nil}
      {:error, reason} -> {:error, reason}
    end
  end

  defp handle_action({:finish, game}, player),
    do: PlayerSupervisor.start_result_worker(player.puuid, game.id, meta(game))

  defp handle_action({:announce, game, previous}, %{puuid: puuid} = player) do
    # Stored messages mean the game was announced before a restart.
    if Store.messages(puuid, game.id) == [] do
      rank = current_rank(player, game.queue_id)

      if rank do
        if previous, do: Store.put_rank(puuid, previous.id, :postgame, rank)
        Store.put_rank(puuid, game.id, :pregame, rank)
      end

      # First, so that a restart right after sending cannot lose the result.
      Store.open_game(puuid, game.id, meta(game))

      Logger.info("Announcing game #{game.id} of #{player.name}")
      embed = Embeds.LiveGame.build(player, game, rank)
      {sent, _failed} = Messages.post(Store.channels(puuid), embed)
      Store.put_messages(puuid, game.id, sent)
    end
  end

  defp current_rank(player, queue_id) do
    case Client.ranks(player.puuid, player.platform) do
      {:ok, ranks} -> ranks[queue_id]
      {:error, _} -> nil
    end
  end

  defp meta(game), do: %{"queue_id" => game.queue_id, "icon_id" => game.icon_id}
end
