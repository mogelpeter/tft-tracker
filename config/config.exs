import Config

config :nostrum,
  num_shards: :auto

config :hammer,
  backend: {Hammer.Backend.ETS, [expiry_ms: 60_000 * 60 * 4, cleanup_interval_ms: 60_000 * 10]}

config :logger, 
  backends: [:console], # Removed {LoggerFileBackend, :file_log}
  handle_otp_reports: true,
  handle_sasl_reports: true

config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:module, :summoner, :function, :line],
  level: :info,
  colors: [enabled: true]

# Removed config :logger, :file_log configuration
