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
    
    # Delay logging notification
    spawn(fn ->
      Process.sleep(5000)
      Logger.info("TFT Tracker application started successfully")
      Logger.notice("System ready to track summoners")
      
      # Heartbeat every 30 minutes
      :timer.apply_interval(1_800_000, Logger, :info, ["System heartbeat - Application is running normally"])
    end)
    
    result
  end
end
