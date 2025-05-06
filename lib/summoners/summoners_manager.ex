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

  # Verbesserte asynchrone Registrierung mit strukturierten Daten
  @impl true
  def handle_cast({:register_summoner_async, register_data}, state) do
    # Struct auspacken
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
          # Bei Erfolg das ursprüngliche Embed aktualisieren
          Logger.info("Successfully registered summoner #{game_name}##{tag_line}")
          success_embed = Tft_tracker.Commands.Track.create_success_embed(game_name, tag_line)
          # KORREKTUR: Map statt Tuple verwenden
          Api.edit_interaction_response(interaction_token, %{embeds: [success_embed]})
        
        {:error, reason} ->
          # Bei Fehler das Fehler-Embed anzeigen
          Logger.error("Error registering summoner #{game_name}##{tag_line}: #{reason}")
          error_embed = Tft_tracker.Commands.Track.create_error_embed(reason)
          # KORREKTUR: Map statt Tuple verwenden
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

  # Behalte den synchronen Handler für die Tests bei
  @impl true
  def handle_call({:register_summoner, puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id}, _from, state) do
    result = register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id)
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

  defp register_summoner(puuid, platform, guild_id, game_name, tag_line, summoner_id, user_id) do
    # Verbesserte Fehlerbehandlung mit Try/Rescue
    try do
      # DB writes
      Logger.info("Registering new summoner infos for #{puuid} on #{guild_id} to DB (tracked by user #{user_id})...")
      
      # Zeitintensive Operation mit Timeout-Handling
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
