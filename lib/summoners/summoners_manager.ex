defmodule Tft_tracker.SummonersManager do
  require Logger
  use GenServer
  alias Nostrum.Api

  def start_link(init_arg) do
    GenServer.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @doc """
  Manually trigger a restart of all summoners from the database.
  Useful for recovery scenarios or debugging.
  """
  def restart_all_summoners() do
    GenServer.cast(__MODULE__, :restart_all_summoners)
  end

  @impl true
  def init(_init_arg) do
    Logger.notice("Initializing Summoners Manager... ")
    # Delay startup to ensure Redis is fully ready
    Process.send_after(self(), :start_all_summoners, 2000)
    {:ok, %{}}
  end

  @impl true
  def handle_info(:start_all_summoners, state) do
    Logger.info("Starting all summoners from database...")

    try do
      children = Tft_tracker.SummonersDbFetcher.fetch_db_summoners()
      Logger.info("Found #{length(children)} summoners to start")

      if length(children) > 0 do
        Enum.each(children, fn children_info ->
          Logger.info("Starting summoner: #{children_info.puuid}")
          case start_summoner(children_info.puuid, children_info.child_spec) do
            :ok ->
              Logger.info("Successfully started summoner: #{children_info.puuid}")
            {:error, {:already_started, _pid}} ->
              Logger.info("Summoner #{children_info.puuid} already started")
            {:error, reason} ->
              Logger.error("Failed to start summoner #{children_info.puuid}: #{inspect(reason)}")
          end
        end)
        Logger.info("Finished starting all summoners")
      else
        Logger.info("No summoners found in database to start")
      end
    rescue
      e ->
        Logger.error("Error during summoner startup: #{inspect(e)}")
        # Retry after 5 seconds if there was an error
        Process.send_after(self(), :start_all_summoners, 5000)
    end

    {:noreply, state}
  end

  # Keep the cast handler for backward compatibility but delegate to info handler
  @impl true
  def handle_cast(:start_all_summoners, state) do
    send(self(), :start_all_summoners)
    {:noreply, state}
  end

  # Manual trigger for restarting summoners (useful for debugging/recovery)
  @impl true
  def handle_cast(:restart_all_summoners, state) do
    Logger.info("Manual restart of all summoners requested")
    send(self(), :start_all_summoners)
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
      icon_id: icon_id,
      user_id: user_id,
      interaction_token: interaction_token
    } = register_data

    # Check if this is an admin link operation
    is_admin_link = Map.get(register_data, :is_admin_link, false)

    # Start the registration in a separate process to avoid blocking the GenServer
    Task.start(fn ->
      Logger.info("Beginning registration for #{game_name}##{tag_line} (#{puuid})")
      case register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id) do
        :ok ->
          # On success, update the original embed based on operation type
          Logger.info("Successfully registered summoner #{game_name}##{tag_line}")
          success_embed = if is_admin_link do
            Tft_tracker.Commands.Link.create_success_embed(game_name, tag_line, user_id)
          else
            Tft_tracker.Commands.Track.create_success_embed(game_name, tag_line)
          end
          Api.edit_interaction_response(interaction_token, %{embeds: [success_embed]})

        {:error, reason} ->
          # On error, show error embed based on operation type
          Logger.error("Error registering summoner #{game_name}##{tag_line}: #{reason}")
          error_embed = if is_admin_link do
            Tft_tracker.Commands.Link.create_error_embed("Registration failed: #{reason}")
          else
            Tft_tracker.Commands.Track.create_error_embed(reason)
          end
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
  def handle_call({:register_summoner, puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id}, _from, state) do
    result = register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id)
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

  defp register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id) do
    # Improved error handling with Try/Rescue
    try do
      # DB writes
      Logger.info("Registering new summoner infos for #{puuid} on #{guild_id} to DB (tracked by user #{user_id})...")

      # Time-intensive operation with timeout handling
      case GenServer.call(Tft_tracker.RedisWorker, {:register_summoner, puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id}, 10000) do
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
