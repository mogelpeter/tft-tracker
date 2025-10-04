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
    metadata = %{
      node: node(),
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      version: get_app_version(),
      environment: get_environment()
    }

    message = "🚀 TFT Tracker started successfully with database protection enabled"

    Task.start(fn ->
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
end