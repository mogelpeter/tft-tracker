import Config

config :nostrum,
  num_shards: :auto

config :hammer,
  backend: {Hammer.Backend.ETS, [expiry_ms: 60_000 * 60 * 4, cleanup_interval_ms: 60_000 * 10]}

config :logger,
  handle_otp_reports: true,
  # Would log every started process.
  handle_sasl_reports: false

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:module, :summoner, :function, :line],
  colors: [enabled: true, debug: :cyan, info: :green, warning: :yellow, error: :red]

config :logger, :default_handler, level: :info
