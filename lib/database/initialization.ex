defmodule Tft_tracker.Database.Initialization do
  @moduledoc """
  Database initialization and startup checks to ensure system integrity.
  """
  require Logger
  alias Tft_tracker.Database.Protection
  alias Tft_tracker.Logging.WebhookLogger

  @doc """
  Initialize database protection.
  Should be called during application startup.
  """
  @spec initialize() :: :ok | {:error, String.t()}
  def initialize() do
    Logger.info("Initializing database protection system...")

    # Run environment validation
    case Protection.validate_environment() do
      :ok ->
        Logger.info("Database protection system initialized successfully")
        :ok

      {:error, reason} ->
        Logger.error("Database protection initialization failed: #{reason}")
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
