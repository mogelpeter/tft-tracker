import Config

config :nostrum,
  num_shards: :auto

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
