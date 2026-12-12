defmodule Tft_tracker.RedisWorker do
  @moduledoc """
  Lower level module that is reserved to interact with the Redis backend.
  This serve as a bridge between the Redis database and the higher level module of this application.
  """
  require Logger
  use GenServer
  alias Tft_tracker.Database.Transfer

  # Timeout for Redis operations
  @redis_timeout 5000

  def start_link(opts) do
    GenServer.start_link(__MODULE__, %{}, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(_init_arg) do
    Logger.notice("Initializing Redis Worker and Redix... ")
    host = Application.get_env(:tft_tracker, :redis_host)
    port = Application.get_env(:tft_tracker, :redis_port)

    case Redix.start_link(host: host, port: String.to_integer(port), name: :redix, timeout: @redis_timeout, sync_connect: true) do
      {:ok, redix_pid} ->
        case validate_redis_connection(redix_pid) do
          :ok ->
            Logger.info("Redis connection established and validated successfully - write permissions confirmed")
            {:ok, %{redix_pid: redix_pid}}
          {:error, reason} ->
            Logger.error("CRITICAL: Redis connection validation failed - stopping application startup")
            Logger.error("Redis validation error: #{reason}")

            # Send critical error to webhook if possible
            Task.start(fn ->
              case Application.get_env(:tft_tracker, :webhook_url) do
                nil -> :ok
                webhook_url when is_binary(webhook_url) ->
                  Tft_tracker.Logging.WebhookLogger.send_error(
                    "🚨 CRITICAL: TFT Tracker startup failed due to Redis configuration issue",
                    %{
                      error: reason,
                      solution: "Update REDIS_HOST environment variable to point to master Redis instance",
                      node: node(),
                      timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
                    }
                  )
                _ -> :ok
              end
            end)

            {:stop, {:redis_validation_failed, reason}}
        end
      {:error, reason} ->
        Logger.error("Failed to connect to Redis: #{inspect(reason)}")
        {:stop, {:redis_connection_failed, reason}}
    end
  end

  @impl true
  def handle_call({:ping}, _from, state) do
    result = case Redix.command(state.redix_pid, ["PING"], timeout: @redis_timeout) do
      {:ok, "PONG"} -> :pong
      {:error, reason} -> {:error, reason}
      _ -> {:error, :unexpected_response}
    end
    {:reply, result, state}
  end

  @impl true
  def handle_call({:register_summoner, puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id, allow_transfer}, _from, state) do
    # Checked inside this call, so nobody can claim the summoner between check and write.
    owner_id = get_summoner_owner(state.redix_pid, puuid, guild_id)

    result =
      if allow_transfer or owner_id in [nil, user_id] do
        register_summoner(state.redix_pid, puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id)
      else
        {:error, "This summoner is already tracked by another member of this server."}
      end

    {:reply, result, state}
  end

  @impl true
  def handle_call({:unregister_summoner, puuid, platform, guild_id}, _from, state) do
    # Get the owner for protection validation
    owner_id = get_summoner_owner(state.redix_pid, puuid, guild_id)

    case Tft_tracker.Database.Protection.validate_summoner_unregistration(
      puuid,
      to_string(platform),
      to_string(guild_id),
      owner_id || "unknown"
    ) do
      :ok ->
        result = unregister_summoner(state.redix_pid, puuid, platform, guild_id)
        {:reply, result, state}

      {:error, reason} ->
        Logger.warning("Database protection blocked summoner unregistration: #{reason}")
        {:reply, {:error, "Operation blocked by protection system: #{reason}"}, state}
    end
  end

  @impl true
  def handle_call({:get_tracked_summoners}, _from, state) do
    result = get_tracked_summoners(state.redix_pid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_user_tracked_summoners, user_id, guild_id}, _from, state) do
    result = get_user_tracked_summoners(state.redix_pid, user_id, guild_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_owner, puuid, guild_id}, _from, state) do
    result = get_summoner_owner(state.redix_pid, puuid, guild_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_platform, puuid}, _from, state) do
    result = get_summoner_platform(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:set_guild_channel, guild_id, channel_id}, _from, state) do
    result = set_guild_channel(state.redix_pid, guild_id, channel_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_guild_channel, guild_id}, _from, state) do
    result = get_guild_channel(state.redix_pid, guild_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_guild_ids_channels, guild_ids}, _from, state) do
    result = get_guild_ids_channels(state.redix_pid, guild_ids)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_guilds, puuid}, _from, state) do
    result = get_summoner_guilds(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:set_summoner_nametag, puuid, game_name, tag_line}, _from, state) do
    result = set_summoner_nametag(state.redix_pid, puuid, game_name, tag_line)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_nametag, puuid}, _from, state) do
    result = get_summoner_nametag(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_name, puuid}, _from, state) do
    result = get_summoner_name(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_tag, puuid}, _from, state) do
    result = get_summoner_tag(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:set_summoner_icon_id, puuid, icon_id}, _from, state) do
    result = set_summoner_icon_id(state.redix_pid, puuid, icon_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_icon_id, puuid}, _from, state) do
    result = get_summoner_icon_id(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:set_summoner_id, puuid, summoner_id}, _from, state) do
    result = set_summoner_id(state.redix_pid, puuid, summoner_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_id, puuid}, _from, state) do
    result = get_summoner_id(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:store_game_message_ids, puuid, game_id, message_ids}, _from, state) do
    result = store_game_message_ids(state.redix_pid, puuid, game_id, message_ids)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_game_message_ids, puuid, game_id}, _from, state) do
    result = get_game_message_ids(state.redix_pid, puuid, game_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:delete_game_message_ids, puuid, game_id}, _from, state) do
    result = delete_game_message_ids(state.redix_pid, puuid, game_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:add_bot_admin, user_id}, _from, state) do
    result = add_bot_admin(state.redix_pid, user_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:remove_bot_admin, user_id}, _from, state) do
    result = remove_bot_admin(state.redix_pid, user_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:is_bot_admin, user_id}, _from, state) do
    result = is_bot_admin(state.redix_pid, user_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_bot_admins}, _from, state) do
    result = get_bot_admins(state.redix_pid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_user_summoner_details, user_id, guild_id}, _from, state) do
    result = get_user_summoner_details(state.redix_pid, user_id, guild_id)
    {:reply, result, state}
  end
  
  @impl true
  def handle_call({:set_summoner_rank, puuid, rank_data}, _from, state) do
    result = set_summoner_rank(state.redix_pid, puuid, rank_data)
    {:reply, result, state}
  end
  
  @impl true
  def handle_call({:get_summoner_rank, puuid}, _from, state) do
    result = get_summoner_rank(state.redix_pid, puuid)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:set_summoner_pregame_rank, puuid, game_id, rank_data}, _from, state) do
    result = set_summoner_pregame_rank(state.redix_pid, puuid, game_id, rank_data)
    {:reply, result, state}
  end

  @impl true
  def handle_call({:get_summoner_pregame_rank, puuid, game_id}, _from, state) do
    result = get_summoner_pregame_rank(state.redix_pid, puuid, game_id)
    {:reply, result, state}
  end

  @impl true
  def handle_call(:export_database, _from, state),
    do: {:reply, Transfer.export(state.redix_pid), state}

  def handle_call({:import_database, json}, _from, state),
    do: {:reply, Transfer.import(state.redix_pid, json), state}

  # An announced game whose result is still missing; survives restarts.
  def handle_call({:store_pending_game, puuid, game_id, meta}, _from, state) do
    key = "game:#{puuid}:#{game_id}:meta"
    Redix.command!(state.redix_pid, ["SETEX", key, "86400", Jason.encode!(meta)])
    {:reply, :ok, state}
  end

  def handle_call({:get_pending_games, puuid}, _from, state) do
    prefix = "game:#{puuid}:"

    games =
      for key <- Redix.command!(state.redix_pid, ["KEYS", prefix <> "*:meta"]),
          json = Redix.command!(state.redix_pid, ["GET", key]),
          json != nil do
        game_id = key |> String.replace_prefix(prefix, "") |> String.replace_suffix(":meta", "")
        {game_id, Jason.decode!(json)}
      end

    {:reply, games, state}
  end

  def handle_call({:get_all_channels}, _from, state) do
    channels =
      for key <- Redix.command!(state.redix_pid, ["KEYS", "guild:*:channel"]),
          channel = Redix.command!(state.redix_pid, ["GET", key]),
          channel != nil,
          do: channel

    {:reply, channels, state}
  end

  # Match history state, see Summoner.MatchHistory.
  def handle_call({:get_history, puuid}, _from, state) do
    json = Redix.command!(state.redix_pid, ["GET", "summoner:#{puuid}:history"])
    {:reply, json && Jason.decode!(json), state}
  end

  def handle_call({:put_history, puuid, history}, _from, state) do
    Redix.command!(state.redix_pid, ["SET", "summoner:#{puuid}:history", Jason.encode!(history)])
    {:reply, :ok, state}
  end

  # Games the live alert has delivered.
  def handle_call({:reported?, puuid, game_id}, _from, state) do
    found = Redix.command!(state.redix_pid, ["SISMEMBER", "summoner:#{puuid}:reported", game_id])
    {:reply, found == 1, state}
  end

  # Rank right after a game, known once the player's next game starts.
  def handle_call({:set_postgame_rank, puuid, game_id, rank_data}, _from, state) do
    key = "summoner:#{puuid}:game:#{game_id}:postgame_rank"
    Redix.command!(state.redix_pid, ["SETEX", key, "86400", Jason.encode!(rank_data)])
    {:reply, :ok, state}
  end

  def handle_call({:get_postgame_rank, puuid, game_id}, _from, state) do
    key = "summoner:#{puuid}:game:#{game_id}:postgame_rank"
    json = Redix.command!(state.redix_pid, ["GET", key])
    {:reply, json && Jason.decode!(json), state}
  end

  defp register_summoner(redix_pid, puuid, platform, guild_id, game_name, tag_line, summoner_id, icon_id, user_id) do
    Logger.debug("Registering summoner #{puuid} with associated guild_id #{guild_id} and platform #{platform} ...")

    try do
      # One owner per server: take the summoner off the previous owner's list.
      owner_key = "guild:#{guild_id}:summoner:#{puuid}:owner"

      case Redix.command!(redix_pid, ["GET", owner_key], timeout: @redis_timeout) do
        previous when previous not in [nil, user_id] ->
          Redix.command!(redix_pid, ["SREM", "guild:#{guild_id}:user:#{previous}:summoners", puuid])

        _ ->
          :ok
      end

      case Redix.pipeline(redix_pid, [
        ["SADD", "summoner:#{puuid}:guilds", "#{guild_id}"],
        ["SET", "summoner:#{puuid}:platform", "#{platform}"],
        ["SET", "summoner:#{puuid}:name", game_name],
        ["SET", "summoner:#{puuid}:tag", tag_line],
        ["SET", "summoner:#{puuid}:id", summoner_id],
        ["SET", "summoner:#{puuid}:icon_id", icon_id],
        ["SET", "guild:#{guild_id}:summoner:#{puuid}:owner", user_id], # Store the owner
        ["SADD", "guild:#{guild_id}:user:#{user_id}:summoners", "#{puuid}"], # Store summoners per user in guild
        ["SADD", "summoners", "#{puuid}"],
        ], timeout: @redis_timeout) do
        {:ok, _results} ->
          Logger.debug("Successfully added guild_id #{guild_id} for summoner #{puuid} with platform #{platform} and owner #{user_id}")

          # Verify the summoner was added to the global set
          case Redix.command(redix_pid, ["SISMEMBER", "summoners", "#{puuid}"], timeout: @redis_timeout) do
            {:ok, 1} ->
              Logger.info("Successfully registered summoner #{puuid} - verified in global summoners set")
            {:ok, 0} ->
              Logger.error("Failed to add summoner #{puuid} to global summoners set")
            {:error, reason} ->
              Logger.error("Error verifying summoner registration: #{inspect(reason)}")
          end

          :ok
        {:error, %Redix.Error{message: message}} ->
          if String.contains?(message, "READONLY") do
            Logger.error("Redis is read-only during summoner registration: #{message}")
            {:error, "Redis instance is read-only. Please configure REDIS_HOST to point to the master Redis instance, not a replica."}
          else
            Logger.error("Redis error during summoner registration: #{message}")
            {:error, "Database error: #{message}"}
          end
        {:error, e} ->
          Logger.error("Redis error during summoner registration: #{inspect(e)}")
          {:error, "Database error: #{inspect(e)}"}
      end
    rescue
      e ->
        Logger.error("Exception during Redis operation: #{inspect(e)}")
        {:error, "Database connection error: #{inspect(e)}"}
    end
  end

  defp unregister_summoner(redix_pid, puuid, platform, guild_id) do
    Logger.debug("Unregistering summoner #{puuid} with associated guild_id #{guild_id} and platform #{platform} ...")

    metadata = %{
      puuid: puuid,
      platform: platform,
      guild_id: guild_id,
      operation: "SUMMONER_UNREGISTER"
    }

    try do
      # Read the owner before deleting data
      owner_id = Redix.command!(redix_pid, ["GET", "guild:#{guild_id}:summoner:#{puuid}:owner"], timeout: @redis_timeout)

      case Redix.pipeline(redix_pid, [
        ["SREM", "summoner:#{puuid}:guilds", "#{guild_id}"],
        ["DEL", "guild:#{guild_id}:summoner:#{puuid}:owner"], # Delete owner connection
        ["SREM", "guild:#{guild_id}:user:#{owner_id}:summoners", "#{puuid}"], # Remove from user's list
        ], timeout: @redis_timeout) do
        {:ok, _} ->
          Logger.info("Successfuly removed guild_id #{guild_id} for summoner #{puuid}")
          if Redix.command(redix_pid, ["SMEMBERS", "summoner:#{puuid}:guilds"], timeout: @redis_timeout) == {:ok, []} do
            Logger.info("No more tracking needed for #{puuid}, removing it entierly...")
            Redix.pipeline!(redix_pid, [
              ["SREM", "summoners", "#{puuid}"],
              ["DEL", "summoner:#{puuid}:platform"],
              ["DEL", "summoner:#{puuid}:name"],
              ["DEL", "summoner:#{puuid}:tag"],
              ["DEL", "summoner:#{puuid}:id"],
              ["DEL", "summoner:#{puuid}:icon_id"],
              ["DEL", "summoner:#{puuid}:rank"],
              ["DEL", "summoner:#{puuid}:history"],
              ["DEL", "summoner:#{puuid}:reported"],
            ], timeout: @redis_timeout)
            Logger.info("Successfuly removed #{puuid} and related stuff from tracking database!")

            # Stop the worker processes for this summoner
            Logger.info("Stopping worker processes for #{puuid}")
            # A cast: the manager may be waiting for this process right now.
            GenServer.cast(Tft_tracker.SummonersManager, {:stop_summoner, puuid})
          end

          # Log successful operation
          Tft_tracker.Database.Protection.log_database_success("SUMMONER_UNREGISTER", metadata)
          :ok

        {:error, e} ->
          # Log database error
          Tft_tracker.Database.Protection.log_database_error("SUMMONER_UNREGISTER", e, metadata)
          :error
      end
    rescue
      e ->
        # Log exception
        Tft_tracker.Database.Protection.log_database_error("SUMMONER_UNREGISTER", e, metadata)
        :error
    end
  end

  defp get_tracked_summoners(redix_pid) do
    Logger.info("Fetching all stored tracked summoners from Redis...")
    try do
      result = Redix.command!(redix_pid, ["SMEMBERS", "summoners"], timeout: @redis_timeout)
      Logger.info("Redis returned #{length(result)} tracked summoners")

      result
    rescue
      e ->
        Logger.error("Exception fetching tracked summoners: #{inspect(e)}")
        []
    catch
      :exit, reason ->
        Logger.error("Redis timeout or exit while fetching tracked summoners: #{inspect(reason)}")
        []
    end
  end

  defp get_user_tracked_summoners(redix_pid, user_id, guild_id) do
    Logger.debug("Fetching tracked summoners for user #{user_id} in guild #{guild_id}...")
    try do
      Redix.command!(redix_pid, ["SMEMBERS", "guild:#{guild_id}:user:#{user_id}:summoners"], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching user tracked summoners: #{inspect(e)}")
        []
    end
  end

  defp get_summoner_owner(redix_pid, puuid, guild_id) do
    Logger.debug("Fetching owner for summoner #{puuid} in guild #{guild_id}...")
    try do
      Redix.command!(redix_pid, ["GET", "guild:#{guild_id}:summoner:#{puuid}:owner"], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching summoner owner: #{inspect(e)}")
        nil
    end
  end

  defp get_summoner_platform(redix_pid, puuid) do
    Logger.debug("Fetching cached summoner platform for #{puuid}... ")
    try do
      Redix.command!(redix_pid, ["GET", "summoner:#{puuid}:platform"], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching summoner platform: #{inspect(e)}")
        nil
    end
  end

  defp set_guild_channel(redix_pid, guild_id, channel_id) do
    Logger.debug("Writing channel ID #{channel_id} for guild ID #{guild_id}...")
    try do
      case Redix.command(redix_pid, ["SET", "guild:#{guild_id}:channel", channel_id], timeout: @redis_timeout) do
        {:ok, result} -> result
        {:error, %Redix.Error{message: message}} ->
          if String.contains?(message, "READONLY") do
            Logger.error("Redis is read-only when setting guild channel: #{message}")
            {:error, "Redis instance is read-only. Please configure REDIS_HOST to point to the master Redis instance, not a replica."}
          else
            Logger.error("Redis error setting guild channel: #{message}")
            {:error, "Database error: #{message}"}
          end
        {:error, reason} ->
          Logger.error("Redis error setting guild channel: #{inspect(reason)}")
          {:error, "Database error: #{inspect(reason)}"}
      end
    rescue
      e ->
        Logger.error("Exception setting guild channel: #{inspect(e)}")
        {:error, "Database connection error: #{inspect(e)}"}
    end
  end

  defp get_guild_channel(redix_pid, guild_id) do
    Logger.debug("Fetching channel ID for guild ID #{guild_id}...")
    try do
      Redix.command!(redix_pid, ["GET", "guild:#{guild_id}:channel"], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching guild channel: #{inspect(e)}")
        nil
    end
  end

  defp get_guild_ids_channels(_redix_pid, []), do: []

  defp get_guild_ids_channels(redix_pid, guild_ids) do
    Logger.debug("Fetching channels IDs for #{length(guild_ids)} guilds...")
    try do
      keys = Enum.map(guild_ids, fn guild_id -> "guild:#{guild_id}:channel" end)
      Redix.command!(redix_pid, ["MGET" | keys], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching guild channels: #{inspect(e)}")
        []
    end
  end

  defp get_summoner_guilds(redix_pid, puuid) do
    Logger.debug("Fetching guilds IDs for summoner #{puuid}...")
    try do
      Redix.command!(redix_pid, ["SMEMBERS", "summoner:#{puuid}:guilds"], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching summoner guilds: #{inspect(e)}")
        []
    end
  end

  defp set_summoner_nametag(redix_pid, puuid, game_name, tag_line) do
    Logger.debug("Writing name #{game_name} and tag #{tag_line} for summoner #{puuid}...")
    try do
      Redix.pipeline!(redix_pid, [
        ["SET", "summoner:#{puuid}:name", game_name],
        ["SET", "summoner:#{puuid}:tag", tag_line]
      ], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception setting summoner nametag: #{inspect(e)}")
        nil
    end
  end

  defp get_summoner_nametag(redix_pid, puuid) do
    Logger.debug("Fetching cached name and tag for summoner #{puuid}...")
    try do
      [game_name, tag_line] = Redix.pipeline!(redix_pid, [
        ["GET", "summoner:#{puuid}:name"],
        ["GET", "summoner:#{puuid}:tag"]
      ], timeout: @redis_timeout)
      {game_name, tag_line}
    rescue
      e -> 
        Logger.error("Exception fetching summoner nametag: #{inspect(e)}")
        {nil, nil}
    end
  end

  defp set_summoner_icon_id(redix_pid, puuid, icon_id) do
    Logger.debug("Writing icon_id #{icon_id} for summoner #{puuid}...")
    try do
      Redix.command!(redix_pid, ["SET", "summoner:#{puuid}:icon_id", icon_id], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception setting summoner icon ID: #{inspect(e)}")
        nil
    end
  end

  defp get_summoner_icon_id(redix_pid, puuid) do
    Logger.debug("Fetching icon_id for summoner #{puuid}...")
    try do
      Redix.command!(redix_pid, ["GET", "summoner:#{puuid}:icon_id"], timeout: @redis_timeout)
    rescue
      e ->
        Logger.error("Exception fetching summoner icon ID: #{inspect(e)}")
        nil
    end
  end

  defp set_summoner_id(redix_pid, puuid, summoner_id) do
    Logger.debug("Writing summoner_id #{summoner_id} for summoner #{puuid}...")
    try do
      Redix.command!(redix_pid, ["SET", "summoner:#{puuid}:id", summoner_id], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception setting summoner ID: #{inspect(e)}")
        nil
    end
  end

  defp get_summoner_id(redix_pid, puuid) do
    Logger.debug("Fetching summoner_id for summoner #{puuid}...")
    try do
      Redix.command!(redix_pid, ["GET", "summoner:#{puuid}:id"], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception fetching summoner ID: #{inspect(e)}")
        nil
    end
  end
  
  defp set_summoner_rank(redix_pid, puuid, rank_data) do
    Logger.debug("Setting rank data for summoner #{puuid}...")
    try do
      # Serialize the rank data to JSON
      json_data = Jason.encode!(rank_data)
      Redix.command!(redix_pid, ["SET", "summoner:#{puuid}:rank", json_data], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception setting summoner rank: #{inspect(e)}")
        nil
    end
  end
  
  defp get_summoner_rank(redix_pid, puuid) do
    Logger.debug("Fetching rank data for summoner #{puuid}...")
    try do
      case Redix.command!(redix_pid, ["GET", "summoner:#{puuid}:rank"], timeout: @redis_timeout) do
        nil -> nil
        json_data -> 
          case Jason.decode(json_data) do
            {:ok, data} -> data
            {:error, _} -> nil
          end
      end
    rescue
      e -> 
        Logger.error("Exception fetching summoner rank: #{inspect(e)}")
        nil
    end
  end

  defp set_summoner_pregame_rank(redix_pid, puuid, game_id, rank_data) do
    Logger.debug("Storing pre-game rank data for summoner #{puuid}, game #{game_id}")
    try do
      # Serialize the rank data to JSON
      json_data = Jason.encode!(rank_data)
      # Store with key "summoner:{puuid}:game:{game_id}:pregame_rank"
      key = "summoner:#{puuid}:game:#{game_id}:pregame_rank"
      # Set with expiration (86400 seconds = 1 day)
      Redix.command!(redix_pid, ["SETEX", key, "86400", json_data], timeout: @redis_timeout)
    rescue
      e -> 
        Logger.error("Exception setting summoner pre-game rank: #{inspect(e)}")
        nil
    end
  end
  
  defp get_summoner_pregame_rank(redix_pid, puuid, game_id) do
    Logger.debug("Fetching pre-game rank data for summoner #{puuid}, game #{game_id}")
    try do
      key = "summoner:#{puuid}:game:#{game_id}:pregame_rank"
      case Redix.command!(redix_pid, ["GET", key], timeout: @redis_timeout) do
        nil -> nil
        json_data -> 
          case Jason.decode(json_data) do
            {:ok, data} -> data
            {:error, _} -> nil
          end
      end
    rescue
      e ->
        Logger.error("Exception fetching summoner pre-game rank: #{inspect(e)}")
        nil
    end
  end

  # Store message IDs for a game's in-game embed for later editing
  defp store_game_message_ids(redix_pid, puuid, game_id, message_ids) do
    Logger.debug("Storing #{length(message_ids)} message IDs for game #{game_id} of summoner #{puuid}: #{inspect(message_ids)}")
    try do
      # Tuples aren't JSON-serializable — convert to [[channel_id, message_id], ...]
      serializable = Enum.map(message_ids, fn {ch, msg} -> [ch, msg] end)
      json_data = Jason.encode!(serializable)
      case Redix.command!(redix_pid, ["SET", "game:#{puuid}:#{game_id}:messages", json_data], timeout: @redis_timeout) do
        "OK" ->
          # Set expiration to 24 hours in case the game never finishes
          Redix.command!(redix_pid, ["EXPIRE", "game:#{puuid}:#{game_id}:messages", 86400], timeout: @redis_timeout)
          Logger.debug("Successfully stored message IDs for game #{game_id}")
          :ok
        result ->
          Logger.error("Unexpected result storing message IDs: #{inspect(result)}")
          :error
      end
    rescue
      e ->
        Logger.error("Exception storing game message IDs: #{inspect(e)}")
        :error
    end
  end

  # Get message IDs for a game's in-game embed
  defp get_game_message_ids(redix_pid, puuid, game_id) do
    key = "game:#{puuid}:#{game_id}:messages"
    Logger.debug("Fetching message IDs for game #{game_id} of summoner #{puuid} (key: #{key})")
    try do
      case Redix.command!(redix_pid, ["GET", key], timeout: @redis_timeout) do
        nil ->
          Logger.debug("No message IDs found for key #{key}")
          []
        json_data ->
          Logger.debug("Found stored data for key #{key}: #{json_data}")
          case Jason.decode(json_data) do
            {:ok, message_ids} ->
              Logger.debug("Successfully decoded #{length(message_ids)} message IDs")
              Enum.map(message_ids, fn [ch, msg] -> {ch, msg} end)
            {:error, reason} ->
              Logger.error("Failed to decode JSON for key #{key}: #{inspect(reason)}")
              []
          end
      end
    rescue
      e ->
        Logger.error("Exception fetching game message IDs for key #{key}: #{inspect(e)}")
        []
    end
  end

  # Delete message IDs after game ends
  defp delete_game_message_ids(redix_pid, puuid, game_id) do
    Logger.debug("Deleting message IDs for game #{game_id} of summoner #{puuid}")
    try do
      # Marked before the game is closed, so the match history cannot post it again.
      Redix.pipeline!(redix_pid, [
        ["SADD", "summoner:#{puuid}:reported", game_id],
        ["EXPIRE", "summoner:#{puuid}:reported", "86400"],
        ["DEL", "game:#{puuid}:#{game_id}:messages", "game:#{puuid}:#{game_id}:meta"]
      ], timeout: @redis_timeout)
    rescue
      e ->
        Logger.error("Exception deleting game message IDs: #{inspect(e)}")
        nil
    end
  end

  # Get summoner name
  defp get_summoner_name(redix_pid, puuid) do
    Logger.debug("Fetching summoner name for #{puuid}")
    try do
      Redix.command!(redix_pid, ["GET", "summoner:#{puuid}:name"], timeout: @redis_timeout)
    rescue
      e ->
        Logger.error("Exception fetching summoner name: #{inspect(e)}")
        nil
    end
  end

  # Get summoner tag
  defp get_summoner_tag(redix_pid, puuid) do
    Logger.debug("Fetching summoner tag for #{puuid}")
    try do
      Redix.command!(redix_pid, ["GET", "summoner:#{puuid}:tag"], timeout: @redis_timeout)
    rescue
      e ->
        Logger.error("Exception fetching summoner tag: #{inspect(e)}")
        nil
    end
  end

  # Add bot admin
  defp add_bot_admin(redix_pid, user_id) do
    Logger.debug("Adding bot admin: #{user_id}")
    try do
      Redix.command!(redix_pid, ["SADD", "bot:admins", user_id], timeout: @redis_timeout)
      :ok
    rescue
      e ->
        Logger.error("Exception adding bot admin: #{inspect(e)}")
        {:error, "Failed to add admin"}
    end
  end

  # Remove bot admin
  defp remove_bot_admin(redix_pid, user_id) do
    Logger.debug("Removing bot admin: #{user_id}")
    try do
      Redix.command!(redix_pid, ["SREM", "bot:admins", user_id], timeout: @redis_timeout)
      :ok
    rescue
      e ->
        Logger.error("Exception removing bot admin: #{inspect(e)}")
        {:error, "Failed to remove admin"}
    end
  end

  # Check if user is bot admin
  defp is_bot_admin(redix_pid, user_id) do
    Logger.debug("Checking if #{user_id} is bot admin")
    try do
      case Redix.command!(redix_pid, ["SISMEMBER", "bot:admins", user_id], timeout: @redis_timeout) do
        1 -> true
        0 -> false
        _ -> false
      end
    rescue
      e ->
        Logger.error("Exception checking bot admin: #{inspect(e)}")
        false
    end
  end

  # Get all bot admins
  defp get_bot_admins(redix_pid) do
    Logger.debug("Fetching all bot admins")
    try do
      case Redix.command!(redix_pid, ["SMEMBERS", "bot:admins"], timeout: @redis_timeout) do
        admin_list when is_list(admin_list) -> admin_list
        _ -> []
      end
    rescue
      e ->
        Logger.error("Exception fetching bot admins: #{inspect(e)}")
        []
    end
  end

  # Get detailed summoner information for a user (for autocomplete)
  defp get_user_summoner_details(redix_pid, user_id, guild_id) do
    Logger.debug("Fetching summoner details for user #{user_id} in guild #{guild_id}")
    try do
      user_summoners = get_user_tracked_summoners(redix_pid, user_id, guild_id)

      Enum.map(user_summoners, fn puuid ->
        name = get_summoner_name(redix_pid, puuid) || "Unknown"
        tag = get_summoner_tag(redix_pid, puuid) || "0000"
        platform = get_summoner_platform(redix_pid, puuid) || "unknown"
        icon_id = get_summoner_icon_id(redix_pid, puuid)

        %{
          puuid: puuid,
          name: name,
          tag: tag,
          platform: platform,
          icon_id: icon_id,
          display_name: "#{name}##{tag} (#{String.upcase(platform)})"
        }
      end)
    rescue
      e ->
        Logger.error("Exception fetching user summoner details: #{inspect(e)}")
        []
    end
  end

  # Validate Redis connection and check for write permissions
  defp validate_redis_connection(redix_pid) do
    try do
      # Test basic connectivity
      case Redix.command(redix_pid, ["PING"], timeout: @redis_timeout) do
        {:ok, "PONG"} ->
          Logger.debug("Redis PING successful")

          # Test write permissions with a temporary key
          test_key = "tft_tracker:connection_test:#{System.system_time(:second)}"

          case Redix.command(redix_pid, ["SET", test_key, "test", "EX", "1"], timeout: @redis_timeout) do
            {:ok, "OK"} ->
              Logger.debug("Redis write test successful")
              # Clean up the test key
              Redix.command(redix_pid, ["DEL", test_key], timeout: @redis_timeout)
              :ok
            {:error, %Redix.Error{message: message}} ->
              if String.contains?(message, "READONLY") do
                {:error, "Redis instance is read-only. Please configure REDIS_HOST to point to the master Redis instance, not a replica."}
              else
                {:error, "Redis write test failed: #{inspect(message)}"}
              end
            {:error, reason} ->
              {:error, "Redis write test failed: #{inspect(reason)}"}
          end
        {:error, reason} ->
          {:error, "Redis connectivity test failed: #{inspect(reason)}"}
      end
    rescue
      e ->
        {:error, "Redis validation exception: #{inspect(e)}"}
    end
  end
end
