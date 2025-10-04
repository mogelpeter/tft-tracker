defmodule Tft_tracker.Main do
  use Application
  require Logger

  def start(_type, _args) do
    # Start Redis first as it's a critical dependency
    children = [
      Tft_tracker.RedisWorker,
      # Monitoring and metrics collection
      Tft_tracker.Monitoring.MetricsCollector,
      # Rate limiting for API calls
      {Hammer.Backend.ETS, [
        ets_table_name: :hammer_backend_ets_buckets,
        expiry_ms: 60_000 * 60 * 2,  # 2 hours
        cleanup_interval_ms: 60_000 * 10  # 10 minutes
      ]},
      # Circuit breaker for API protection
      {Tft_tracker.CircuitBreaker, [
        name: Tft_tracker.CircuitBreaker,
        failure_threshold: 5,
        timeout: 30_000,  # 30 seconds
        half_open_requests: 3
      ]},
      # Make sure Dispatcher is fully initialized before any consumers
      {Nosedrum.Storage.Dispatcher, []},
      # Add the CommandHandler directly to the supervision tree
      Tft_tracker.CommandHandler,
      # Then start other components
      Tft_tracker.SummonersSupervisor,
      Tft_tracker.SummonersManager
    ]

    options = [strategy: :one_for_one, name: Tft_tracker.Supervisor]
    
    # Start the Supervisor
    result = Supervisor.start_link(children, options)
    
    # Initialize database protection and send startup notifications
    spawn(fn ->
      Process.sleep(5000)

      # Initialize database protection system
      case Tft_tracker.Database.Initialization.initialize() do
        :ok ->
          Logger.info("TFT Tracker application started successfully")
          Logger.notice("System ready to track summoners")

          # Test webhook functionality
          Tft_tracker.Database.Initialization.test_webhook()

        {:error, reason} ->
          Logger.error("Failed to initialize database protection: #{reason}")
          # Still allow the application to start, but with warnings
      end

      # Heartbeat every 30 minutes with webhook notification
      :timer.apply_interval(1_800_000, fn ->
        Logger.info("System heartbeat - Application is running normally")

        # Send heartbeat to webhook every 6 hours (every 12th interval)
        if rem(:erlang.system_time(:second), 21_600) < 1800 do
          Tft_tracker.Logging.WebhookLogger.send_info(
            "💓 System heartbeat - TFT Tracker is running normally",
            %{
              uptime_seconds: :erlang.system_time(:second),
              node: node(),
              memory_mb: :erlang.memory(:total) |> div(1024 * 1024)
            }
          )
        end
      end)
    end)
    
    result
  end
end
