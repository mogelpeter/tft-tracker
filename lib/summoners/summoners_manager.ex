defmodule Tft_tracker.SummonersManager do
  require Logger
  use GenServer
  alias Nostrum.Api

  def start_link(init_arg) do
    GenServer.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @impl true
  def init(_init_arg) do
    Logger.notice("Initializing Summoners Manager... ")
    GenServer.cast(self(), :start_all_summoners)
    {:ok, %{}}
  end

  @impl true
  def handle_cast(:start_all_summoners, state) do
    children = Tft_tracker.SummonersDbFetcher.fetch_db_summoners()
    Enum.each(children, fn children_info ->
      start_summoner(children_info.puuid, children_info.child_spec)
    end)
    {:noreply, state}
  end

  # Improved asynchronous registration with structured data
  @impl true
  def handle_cast({:register_summoner_async, register_data}, state) do
    # Unpack struct
    %{
      puuid: puuid,
      platform: platform,
      guild_id: guild_id,
      game_name: game_name,
      tag_line: tag_line,
      summoner_id: summoner_id,
      user_id: user_id,
      interaction_token: interaction_token
    } = register_data
    
    # Start the registration in a separate process to avoid blocking the GenServer
    Task.start(fn ->
      Logger.info("Beginning registration for #{game_name}##{tag_line} (#{puuid})")
      case register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id) do
        :ok ->
          # On success, update the original embed
          Logger.info("Successfully registered summoner #{game_name}##{tag_line}")
          success_embed = Tft_tracker.Commands.Track.create_success_embed(game_name, tag_line)
          Api.edit_interaction_response(interaction_token, %{embeds: [success_embed]})

        {:error, reason} ->
          # On error, show error embed
          Logger.error("Error registering summoner #{game_name}##{tag_line}: #{reason}")
          error_embed = Tft_tracker.Commands.Track.create_error_embed(reason)
          Api.edit_interaction_response(interaction_token, %{embeds: [error_embed]})
      end
    end)
    
    {:noreply, state}
  end

  @impl true
  def handle_call({:start_summoner, puuid}, _from, state) do
    specs = %{
      id: "summoner_supervisor_#{puuid}",
      start: {Tft_tracker.SummonerSupervisor, :start_link, [[summoner_puuid: puuid]]}
    }
    result = start_summoner(puuid, specs)
    {:reply, result, state}
  end

  # Keep synchronous handler for tests
  @impl true
  def handle_call({:register_summoner, puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id}, _from, state) do
    result = register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:stop_summoner, puuid}, _from, state) do
    result = stop_summoner(puuid)
    {:reply, result, state}
  end

  @spec start_summoner(String.t(), Supervisor.child_spec()) :: :ok | {:error, String.t()}
  defp start_summoner(puuid, specs) do
    case DynamicSupervisor.start_child(Tft_tracker.SummonersSupervisor, specs) do
      {:ok, child} ->
        Logger.info("Started #{specs.id} successfully")
        start_summoner_worker(child, %{
          id: "summoner_worker_#{puuid}",
          start: {Tft_tracker.SummonerWorker, :start_link, [[summoner_puuid: puuid, supervisor_pid: child]]}
        })

      {:error, {:already_started, _pid}} ->
        Logger.notice("Supervisor for summoner #{puuid} is already started. Ignoring error.")
        :ok

      {:error, reason} ->
        Logger.error("Failed to start #{specs.id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @spec start_summoner_worker(pid(), Supervisor.child_spec()) :: :ok | {:error, String.t()}
  defp start_summoner_worker(supervisor_pid, specs) do
    case DynamicSupervisor.start_child(supervisor_pid, specs) do
      {:ok, _child} ->
        Logger.info("Started #{specs.id} successfully")
        :ok
      {:error, reason} ->
        Logger.error("Failed to start #{specs.id}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @spec stop_summoner(String.t()) :: :ok | {:error, String.t()}
  defp stop_summoner(puuid) do
    supervisor_name = String.to_atom("#{puuid}_supervisor")

    case Process.whereis(supervisor_name) do
      nil ->
        Logger.info("Supervisor for summoner #{puuid} not found, already stopped")
        :ok

      pid ->
        Logger.info("Stopping supervisor for summoner #{puuid}")
        case DynamicSupervisor.terminate_child(Tft_tracker.SummonersSupervisor, pid) do
          :ok ->
            Logger.info("Successfully stopped supervisor for summoner #{puuid}")
            :ok
          {:error, reason} ->
            Logger.error("Failed to stop supervisor for summoner #{puuid}: #{inspect(reason)}")
            {:error, reason}
        end
    end
  end

  defp register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id) do
    # Improved error handling with Try/Rescue
    try do
      # DB writes
      Logger.info("Registering new summoner infos for #{puuid} on #{guild_id} to DB (tracked by user #{user_id})...")

      # Time-intensive operation with timeout handling
      case GenServer.call(Tft_tracker.RedisWorker, {:register_summoner, puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id}, 10000) do
        :ok ->
          Logger.debug("Starting summoner workers for #{puuid}... ")
          # Start summoner work
          specs = %{
            id: "summoner_supervisor_#{puuid}",
            start: {Tft_tracker.SummonerSupervisor, :start_link, [[summoner_puuid: puuid]]}
          }
          start_summoner(puuid, specs)
          
        :error ->
          {:error, "Failed to register summoner in database"}
      end
    rescue
      e ->
        Logger.error("Exception during summoner registration: #{inspect(e)}")
        {:error, "An error occurred during registration: #{inspect(e)}"}
    end
  end
end
