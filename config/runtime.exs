import Config
import Dotenvy

if config_env() == :test do
  # Tests never talk to Discord or Riot; only Redis is real.
  config :tft_tracker,
    api_key: "test-api-key",
    bot_token: "test-bot-token",
    bot_owner_id: "1",
    redis_host: System.get_env("REDIS_HOST", "localhost"),
    redis_port: System.get_env("REDIS_PORT", "6379"),
    webhook_url: ""

  config :nostrum, token: "test-bot-token"
else
  # Later sources win: variables set on the container override .env.
  source!([".env", System.get_env()])

  config :tft_tracker,
    api_key: env!("RIOT_API_KEY", :string),
    bot_token: env!("DISCORD_BOT_TOKEN", :string),
    bot_owner_id: env!("BOT_OWNER_ID", :string, ""),
    redis_host: env!("REDIS_HOST", :string, "redis"),
    redis_port: env!("REDIS_PORT", :string, "6379"),
    webhook_url: env!("WEBHOOK", :string, "")

  config :nostrum, token: env!("DISCORD_BOT_TOKEN", :string)
end
