defmodule TftTracker.Tracking.PlayerSupervisor do
  @moduledoc """
  All workers of one player. `:rest_for_one`, so the live worker resumes open games if the
  supervisor of the result workers had to restart.
  """
  use Supervisor, restart: :permanent

  alias TftTracker.Tracking.{HistoryWorker, LiveWorker, ProfileWorker, ResultWorker}

  def start_link(puuid),
    do: Supervisor.start_link(__MODULE__, puuid, name: via({__MODULE__, puuid}))

  @impl true
  def init(puuid) do
    children = [
      {DynamicSupervisor, name: results(puuid)},
      {LiveWorker, puuid},
      {HistoryWorker, puuid},
      {ProfileWorker, puuid}
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end

  @doc "Waits for the result of an announced game in the background."
  def start_result_worker(puuid, game_id, meta) do
    case DynamicSupervisor.start_child(results(puuid), {ResultWorker, {puuid, game_id, meta}}) do
      {:ok, _} -> :ok
      {:error, {:already_started, _}} -> :ok
    end
  end

  def results(puuid), do: via({:results, puuid})

  @doc "Name of a process in the registry."
  def via(key), do: {:via, Registry, {TftTracker.Registry, key}}
end
