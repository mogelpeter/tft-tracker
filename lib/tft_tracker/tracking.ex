defmodule TftTracker.Tracking do
  @moduledoc """
  Starts and stops tracking players: keeps the stored data and the running workers in step.
  """

  alias TftTracker.Riot.{Client, Platform}
  alias TftTracker.Tracking.PlayerSupervisor
  alias TftTracker.{Store, Webhook}
  require Logger

  @doc "Supervisor of all players. One of them must not be able to take the whole bot down."
  def supervisor_spec,
    do: {DynamicSupervisor, name: TftTracker.Players, max_restarts: 100, max_seconds: 60}

  @doc "Looks a player up by Riot ID."
  @spec find_player(String.t(), String.t(), Platform.t()) :: Client.result(Store.player())
  def find_player(name, tag, platform) do
    with {:ok, account} <- Client.account(String.trim(name), String.trim(tag)),
         {:ok, icon_id} <- Client.icon_id(account.puuid, platform) do
      {:ok, Map.merge(account, %{platform: platform, icon_id: icon_id})}
    end
  end

  @doc "Tracks a player for a member, see `Store.register/4` for the options."
  def register(player, guild_id, user_id, opts \\ []) do
    with :ok <- Store.register(player, guild_id, user_id, opts) do
      Logger.info("Tracking #{player.name}##{player.tag} (#{player.platform})")
      start(player.puuid)
    end
  end

  @spec unregister(Store.puuid(), integer()) :: :ok | {:error, :not_tracked}
  def unregister(puuid, guild_id) do
    with result when result in [:ok, :removed] <- Store.unregister(puuid, guild_id) do
      if result == :removed do
        stop(puuid)
        Store.forget(puuid)
      end

      Logger.info("Stopped tracking #{puuid} in server #{guild_id}")
      Webhook.audit("Player untracked", "`#{puuid}` in server #{guild_id}")
      :ok
    end
  end

  @doc "Starts all stored players that are not running yet and returns how many are stored."
  @spec start_all() :: non_neg_integer()
  def start_all do
    players = Store.players()
    Enum.each(players, &start/1)
    length(players)
  end

  defp start(puuid) do
    case DynamicSupervisor.start_child(TftTracker.Players, {PlayerSupervisor, puuid}) do
      {:ok, _} ->
        :ok

      {:error, {:already_started, _}} ->
        :ok

      {:error, reason} ->
        Logger.error("Could not start the workers of #{puuid}: #{inspect(reason)}")
        {:error, :workers_not_started}
    end
  end

  defp stop(puuid) do
    case Registry.lookup(TftTracker.Registry, {PlayerSupervisor, puuid}) do
      [{pid, _}] -> DynamicSupervisor.terminate_child(TftTracker.Players, pid)
      [] -> :ok
    end
  end
end
