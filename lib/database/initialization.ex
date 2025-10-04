defmodule Tft_tracker.Database.Initialization do
  @moduledoc """
  Database initialization and startup checks to ensure system integrity.
  """
  require Logger
  alias Tft_tracker.Database.Protection
  alias Tft_tracker.Logging.{StructuredLogger, WebhookLogger}

  @doc """
  Initialize database protection and send startup notification.
  Should be called during application startup.
  """
  @spec initialize() :: :ok | {:error, String.t()}
  def initialize() do
    Logger.info("Initializing database protection system...")

    # Run environment validation
    case Protection.validate_environment() do
      :ok ->
        send_startup_notification()
        Logger.info("Database protection system initialized successfully")
        :ok

      {:error, reason} ->
        Logger.error("Database protection initialization failed: #{reason}")
        {:error, reason}
    end
  end

  @doc """
  Send a test webhook to verify configuration.
  """
  @spec test_webhook() :: :ok | {:error, String.t()}
  def test_webhook() do
    metadata = %{
      test: true,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      version: get_app_version()
    }

    case WebhookLogger.send_info("🧪 TFT Tracker webhook test - system is online", metadata) do
      :ok ->
        Logger.info("Webhook test successful")
        :ok
      {:error, reason} ->
        Logger.error("Webhook test failed: #{reason}")
        {:error, reason}
    end
  end

  @doc """
  Send database operation summary for monitoring.
  """
  @spec send_operation_summary(map()) :: :ok
  def send_operation_summary(summary) do
    WebhookLogger.send_database_alert(
      "DAILY_SUMMARY",
      format_summary(summary),
      summary
    )
  end

  # Private functions

  defp send_startup_notification() do
    # Gather comprehensive system information
    Task.start(fn ->
      # Give the system a moment to fully initialize
      Process.sleep(2000)

      # Collect database statistics
      database_stats = collect_database_stats()

      # Collect system information
      system_info = collect_system_info()

      metadata = %{
        node: node(),
        timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
        version: get_app_version(),
        environment: get_environment(),
        database_stats: database_stats,
        system_info: system_info
      }

      message = format_startup_message(database_stats, system_info)

      WebhookLogger.send_info(message, metadata)
    end)
  end

  defp get_app_version() do
    case Application.spec(:tft_tracker, :vsn) do
      nil -> "unknown"
      vsn -> List.to_string(vsn)
    end
  end

  defp get_environment() do
    Application.get_env(:tft_tracker, :environment, :development)
  end

  defp format_summary(summary) do
    """
    **Database Operations Summary:**
    • Summoners registered: #{Map.get(summary, :registrations, 0)}
    • Summoners unregistered: #{Map.get(summary, :unregistrations, 0)}
    • Errors detected: #{Map.get(summary, :errors, 0)}
    • Protection blocks: #{Map.get(summary, :protection_blocks, 0)}
    """
  end

  # Collect database statistics
  defp collect_database_stats() do
    try do
      # Get tracked summoners count
      tracked_summoners = GenServer.call(Tft_tracker.RedisWorker, {:get_tracked_summoners}, 10000)
      summoner_count = length(tracked_summoners)

      # Get bot admins count
      bot_admins = GenServer.call(Tft_tracker.RedisWorker, {:get_bot_admins}, 10000)
      admin_count = length(bot_admins)

      # Test Redis connection
      redis_status = case GenServer.call(Tft_tracker.RedisWorker, {:ping}, 5000) do
        :pong -> "connected"
        _ -> "disconnected"
      end

      %{
        tracked_summoners: summoner_count,
        bot_admins: admin_count,
        redis_status: redis_status
      }
    rescue
      e ->
        Logger.error("Failed to collect database stats: #{inspect(e)}")
        %{
          tracked_summoners: "error",
          bot_admins: "error",
          redis_status: "error"
        }
    end
  end

  # Collect system information
  defp collect_system_info() do
    memory_mb = :erlang.memory(:total) |> div(1024 * 1024)
    process_count = :erlang.system_info(:process_count)
    uptime_seconds = :erlang.statistics(:wall_clock) |> elem(0) |> div(1000)

    %{
      memory_mb: memory_mb,
      process_count: process_count,
      uptime_seconds: uptime_seconds,
      node_name: node(),
      otp_release: :erlang.system_info(:otp_release) |> List.to_string()
    }
  end

  # Format comprehensive startup message
  defp format_startup_message(database_stats, system_info) do
    """
    🚀 **TFT Tracker Started Successfully**

    **Database Status:**
    • **Redis:** #{database_stats.redis_status}
    • **Tracked Summoners:** #{database_stats.tracked_summoners}
    • **Bot Admins:** #{database_stats.bot_admins}
    • **Protection System:** Enabled ✅

    **System Information:**
    • **Memory Usage:** #{system_info.memory_mb} MB
    • **Process Count:** #{system_info.process_count}
    • **Node:** #{system_info.node_name}
    • **OTP Release:** #{system_info.otp_release}

    **Application Details:**
    • **Version:** #{get_app_version()}
    • **Environment:** #{get_environment()}
    • **Features:** Profile Lookup, Game Tracking, Webhook Monitoring

    *This bot is an updated version of [TFT-LP-Tracker](https://github.com/SailorSnoW/TFT-LP-Tracker) by SailorSnoW*
    """
  end
end