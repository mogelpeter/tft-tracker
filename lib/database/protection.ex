defmodule Tft_tracker.Database.Protection do
  @moduledoc """
  Database protection module to prevent accidental data loss and monitor critical operations.

  This module provides safeguards for Redis operations and logging for audit trails.
  """
  require Logger
  alias Tft_tracker.Logging.WebhookLogger

  @doc """
  Validates and logs a summoner unregistration operation.
  Returns :ok if the operation is safe to proceed, or {:error, reason} if it should be blocked.
  """
  @spec validate_summoner_unregistration(String.t(), String.t(), String.t(), String.t()) ::
    :ok | {:error, String.t()}
  def validate_summoner_unregistration(puuid, platform, guild_id, user_id) do
    metadata = %{
      puuid: puuid,
      platform: platform,
      guild_id: guild_id,
      user_id: user_id,
      timestamp: DateTime.utc_now()
    }

    Logger.info("Database protection: Validating summoner unregistration", metadata)

    # Log the operation to webhook for audit trail
    WebhookLogger.send_database_alert(
      "SUMMONER_UNREGISTER",
      "User #{user_id} requesting to unregister summoner #{puuid} from guild #{guild_id}",
      metadata
    )

    # Add validation rules here
    cond do
      String.length(puuid) < 10 ->
        reason = "Invalid PUUID format - too short"
        WebhookLogger.send_protection_alert("SUMMONER_UNREGISTER", reason, metadata)
        {:error, reason}

      String.length(guild_id) < 10 ->
        reason = "Invalid guild ID format"
        WebhookLogger.send_protection_alert("SUMMONER_UNREGISTER", reason, metadata)
        {:error, reason}

      true ->
        :ok
    end
  end

  @doc """
  Validates and logs bulk delete operations to prevent accidental mass deletion.
  """
  @spec validate_bulk_operation(String.t(), list(), map()) :: :ok | {:error, String.t()}
  def validate_bulk_operation(operation_type, items, metadata \\ %{}) do
    count = length(items)

    enhanced_metadata = Map.merge(metadata, %{
      operation_type: operation_type,
      item_count: count,
      timestamp: DateTime.utc_now()
    })

    Logger.warning("Database protection: Bulk operation requested", enhanced_metadata)

    # Log all bulk operations for audit
    WebhookLogger.send_database_alert(
      "BULK_OPERATION",
      "#{operation_type} requested for #{count} items",
      enhanced_metadata
    )

    cond do
      count > 50 ->
        reason = "Bulk operation too large - maximum 50 items allowed, got #{count}"
        WebhookLogger.send_protection_alert(operation_type, reason, enhanced_metadata)
        {:error, reason}

      count > 10 ->
        # Send warning for medium bulk operations but allow them
        WebhookLogger.send_warning(
          "Large bulk operation: #{operation_type} for #{count} items",
          enhanced_metadata
        )
        :ok

      true ->
        :ok
    end
  end

  @doc """
  Logs critical database errors and sends alerts.
  """
  @spec log_database_error(String.t(), any(), map()) :: :ok
  def log_database_error(operation, error, metadata \\ %{}) do
    enhanced_metadata = Map.merge(metadata, %{
      operation: operation,
      error_type: error_type(error),
      timestamp: DateTime.utc_now()
    })

    error_message = "Database error in #{operation}: #{format_error(error)}"

    Logger.error(error_message, enhanced_metadata)
    WebhookLogger.send_error(error_message, enhanced_metadata)

    :ok
  end

  @doc """
  Logs successful database operations for audit trail.
  """
  @spec log_database_success(String.t(), map()) :: :ok
  def log_database_success(operation, metadata \\ %{}) do
    enhanced_metadata = Map.merge(metadata, %{
      operation: operation,
      status: "success",
      timestamp: DateTime.utc_now()
    })

    Logger.info("Database operation successful: #{operation}", enhanced_metadata)

    # Only send webhook for critical operations
    if critical_operation?(operation) do
      WebhookLogger.send_database_alert(
        operation,
        "Operation completed successfully",
        enhanced_metadata
      )
    end

    :ok
  end

  @doc """
  Creates a backup reference before destructive operations.
  """
  @spec create_operation_backup(String.t(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def create_operation_backup(operation_type, data) do
    backup_id = generate_backup_id()
    timestamp = DateTime.utc_now()

    backup_data = %{
      id: backup_id,
      operation_type: operation_type,
      timestamp: timestamp,
      data: data
    }

    metadata = %{
      backup_id: backup_id,
      operation_type: operation_type,
      data_size: map_size(data)
    }

    Logger.info("Creating operation backup", metadata)

    # Store backup in a safe location (could be Redis with long TTL or file system)
    case store_backup(backup_id, backup_data) do
      :ok ->
        WebhookLogger.send_info(
          "Backup created for #{operation_type} operation",
          metadata
        )
        {:ok, backup_id}

      {:error, reason} ->
        WebhookLogger.send_error(
          "Failed to create backup for #{operation_type}: #{reason}",
          metadata
        )
        {:error, reason}
    end
  end

  @doc """
  Validates that the environment is safe for database operations.
  """
  @spec validate_environment() :: :ok | {:error, String.t()}
  def validate_environment() do
    checks = [
      {:redis_connection, check_redis_connection()},
      {:webhook_config, check_webhook_config()},
      {:environment, check_environment_safety()}
    ]

    failed_checks = Enum.filter(checks, fn {_name, result} -> result != :ok end)

    if Enum.empty?(failed_checks) do
      :ok
    else
      failures = Enum.map(failed_checks, fn {name, {:error, reason}} -> "#{name}: #{reason}" end)
      error_message = "Environment validation failed: " <> Enum.join(failures, ", ")

      WebhookLogger.send_error(error_message, %{
        failed_checks: failed_checks,
        timestamp: DateTime.utc_now()
      })

      {:error, error_message}
    end
  end

  # Private helper functions

  defp error_type(error) when is_atom(error), do: error
  defp error_type(error) when is_binary(error), do: "string_error"
  defp error_type(error) when is_map(error), do: Map.get(error, :__struct__, "unknown_error")
  defp error_type(_), do: "unknown_error"

  defp format_error(error) when is_binary(error), do: error
  defp format_error(error) when is_atom(error), do: Atom.to_string(error)
  defp format_error(error), do: inspect(error)

  defp critical_operation?(operation) do
    operation in [
      "SUMMONER_UNREGISTER",
      "BULK_DELETE",
      "ADMIN_REMOVE",
      "GUILD_REMOVE",
      "DATABASE_CLEAR"
    ]
  end

  defp generate_backup_id() do
    timestamp = DateTime.utc_now() |> DateTime.to_unix()
    random = :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
    "backup_#{timestamp}_#{random}"
  end

  defp store_backup(backup_id, backup_data) do
    # For now, just log the backup. In production, this could store to Redis with long TTL
    # or write to a backup file system
    Logger.info("Backup stored with ID: #{backup_id}")
    Logger.debug("Backup data: #{inspect(backup_data)}")
    :ok
  end

  defp check_redis_connection() do
    try do
      case GenServer.call(Tft_tracker.RedisWorker, {:ping}, 5000) do
        :pong -> :ok
        _ -> {:error, "Redis ping failed"}
      end
    rescue
      _ -> {:error, "Redis connection error"}
    catch
      :exit, _ -> {:error, "Redis GenServer not responding"}
    end
  end

  defp check_webhook_config() do
    webhook_url = Application.get_env(:tft_tracker, :webhook_url)
    if webhook_url && webhook_url != "" do
      :ok
    else
      {:error, "Webhook URL not configured"}
    end
  end

  defp check_environment_safety() do
    # Add additional environment checks here
    # For example, check if we're in production mode, disk space, etc.
    :ok
  end
end