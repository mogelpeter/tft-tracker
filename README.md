# TFT Tracker Discord Bot

A Discord bot for tracking Teamfight Tactics (TFT) players, providing live game notifications and match results.

## Features

- 🎯 **Live Game Tracking**: Get notified when tracked players start TFT games
- 📊 **Rank Information**: Display current rank, LP, and win/loss statistics
- 🌍 **Multi-region Support**: Works with all major regions (EUW, NA, KR, etc.)
- 🔗 **lolchess.gg Integration**: Direct links to player profiles
- 🐳 **Docker Support**: Easy deployment with Docker Compose

## Quick Start

### Prerequisites

- Docker and Docker Compose
- Discord Bot Token
- Riot Games API Key

### Setup

1. **Clone the repository**
   ```bash
   git clone <repository-url>
   cd tft-tracker
   ```

2. **Create environment file**
   ```bash
   cp .env.example .env
   ```

   Edit `.env` with your credentials:
   ```env
   RIOT_API_KEY=RGAPI-your-riot-api-key-here
   DISCORD_BOT_TOKEN=your-discord-bot-token-here
   REDIS_HOST=redis
   REDIS_PORT=6379
   ```

3. **Start the bot**
   ```bash
   docker compose up -d
   ```

## API Keys Setup

### Discord Bot Token

1. Go to https://discord.com/developers/applications
2. Create a new application
3. Go to "Bot" section
4. Copy the bot token
5. Add to `.env` file

### Riot Games API Key

1. Go to https://developer.riotgames.com/
2. Sign in with your Riot Games account
3. Go to "Personal API Key" section
4. Copy your API key (starts with `RGAPI-`)
5. Add to `.env` file

⚠️ **Important**: Personal API Keys expire every 24 hours! For production use, apply for a Production API Key.

## Docker Usage

### Production Mode (Recommended)
```bash
# Start containers
docker compose up -d

# View logs
docker compose logs -f tft_tracker

# Stop containers
docker compose down

# Rebuild after code changes
docker compose up -d --build
```

### Development Mode
```bash
# Start development environment (with hot-reloading)
docker compose -f docker-compose.dev.yml up -d

# View logs
docker compose -f docker-compose.dev.yml logs -f tft_tracker

# Stop development environment
docker compose -f docker-compose.dev.yml down
```

## Bot Commands

- `/track <player_name> <tag_line>` - Start tracking a TFT player
- `/untrack <player_name> <tag_line>` - Stop tracking a player
- `/trackedlist` - Show all tracked players in this channel
- `/set_channel` - Set the current channel for notifications

### Command Examples
```
/track ニャンニャン たのし
/track Faker Hide
/untrack ニャンニャン たのし
```

## Technical Details

### Architecture
- **Language**: Elixir
- **Discord Library**: Nostrum
- **Database**: Redis for caching and state management
- **APIs**: Riot Games API for TFT data
- **Container**: Docker with multi-stage builds

### API Endpoints Used
- Account API: Get PUUID from name/tag
- TFT Summoner API: Get summoner information
- TFT League API: Get rank data
- Spectator API: Check if player is in game
- Match API: Get match results

### Rate Limiting
The bot implements proper rate limiting for Riot API calls to prevent 429 errors.

## Troubleshooting

### Common Issues

**"No such service" errors**
```bash
# Use service names, not container names
docker compose run --rm tft_tracker mix deps.get  # ✅ Correct
docker compose run --rm tft_tracker_bot mix deps.get  # ❌ Wrong
```

**Missing dependencies**
```bash
docker compose run --rm tft_tracker mix deps.get
```

**Bot crashes on startup**
1. Check environment variables in `.env`
2. Verify Redis connection (REDIS_HOST should be `redis`)
3. Check logs: `docker compose logs tft_tracker`

**Container won't build**
```bash
docker compose build --no-cache
docker compose up -d
```

**API Issues**
- **403 Forbidden**: Expired/invalid API key - get a new one
- **429 Rate Limit**: Wait a few minutes or get Production API key
- **Invalid Endpoints**: Already fixed in current version

### Testing API Connection
```bash
# Check for API errors in logs
docker compose logs tft_tracker | grep "403"
# No output means API key is working correctly
```

## Command Reference

| Task | Command |
|------|---------|
| Start services | `docker compose up -d` |
| Stop services | `docker compose down` |
| View logs | `docker compose logs -f tft_tracker` |
| Install dependencies | `docker compose run --rm tft_tracker mix deps.get` |
| Interactive shell | `docker compose run --rm tft_tracker iex -S mix` |
| Rebuild container | `docker compose build --no-cache` |
| Access container shell | `docker compose exec tft_tracker sh` |

## File Structure

```
tft-tracker/
├── lib/
│   ├── commands/          # Discord bot commands
│   ├── embeds/           # Discord embed formatting
│   ├── helpers/          # Utility functions
│   ├── summoner/         # Player tracking logic
│   ├── types/            # Type definitions
│   └── main.ex           # Application entry point
├── config/               # Elixir configuration
├── test/                 # Test files
├── docker-compose.yml    # Production Docker setup
├── docker-compose.dev.yml # Development Docker setup
├── Dockerfile            # Container definition
└── README.md             # This file
```

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Test with development Docker setup
5. Submit a pull request

## License

This project is licensed under the MIT License.

## Support

For issues and questions, please create an issue on the GitHub repository.