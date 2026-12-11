# TFT Tracker Discord Bot

[![Status](https://img.shields.io/badge/status-stable-b7791f?style=flat-square)](#)
[![Written in](https://img.shields.io/badge/written%20in-Elixir-b7791f?style=flat-square)](#)
[![Discord](https://img.shields.io/badge/Discord-join%20the%20server-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/Vb48qwrg9B)
[![Discord user](https://img.shields.io/badge/Discord-%40mogelpeter-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/Vb48qwrg9B)

A comprehensive Discord bot for tracking Teamfight Tactics (TFT) players built with Elixir. This bot provides real-time game notifications, match results, and detailed player statistics with rich Discord embeds and admin management features.

## 🚀 Features

### Core Tracking Features
- **🔴 Live Game Tracking**: Real-time notifications when tracked players start TFT games
- **📊 Detailed Match Results**: Comprehensive game results with placement, LP changes, and statistics
- **🏆 Rank Information**: Display current rank, LP, wins/losses, and win rate
- **🌍 Multi-region Support**: Works with all major Riot Games regions (EUW, NA, KR, etc.)
- **🔗 lolchess.gg Integration**: Direct links to detailed player profiles
- **⚡ Auto-updating Embeds**: In-game notifications are edited to show final results

### Advanced Features
- **👑 Admin System**: Multi-tier admin permissions for bot management
- **🛡️ Rate Limiting**: Built-in protection against Riot API rate limits
- **🔄 Circuit Breaker**: Automatic failure protection for API calls
- **📈 Performance Monitoring**: Built-in metrics collection and structured logging
- **🎯 Smart Retry Logic**: Automatic retry with exponential backoff for failed requests
- **💾 Redis Caching**: Efficient data storage and session management
- **🔒 Secure Configuration**: Environment-based configuration management

### User Experience
- **📱 Slash Commands**: Modern Discord slash command interface
- **🎨 Rich Embeds**: Beautiful, informative Discord embeds with rank icons
- **⚡ Instant Responses**: Asynchronous processing for fast interactions
- **🎯 User Limits**: Configurable tracking limits per user (default: 1 summoner per user)
- **🚫 Permission Checks**: Admin-only commands with proper authorization

## 🏗️ Architecture

### Core Technologies
- **Language**: Elixir (v1.17+)
- **Discord Library**: Nostrum with Nosedrum command framework
- **Database**: Redis for caching and state management
- **HTTP Client**: Req with built-in retry and rate limiting
- **Container**: Docker with multi-stage builds
- **Process Management**: OTP supervision trees for fault tolerance

### System Components

#### Application Supervision Tree
```
Tft_tracker.Main (Application)
├── Tft_tracker.RedisWorker (Redis connection management)
├── Tft_tracker.Monitoring.MetricsCollector (Performance monitoring)
├── Hammer.Backend.ETS (Rate limiting)
├── Tft_tracker.CircuitBreaker (API protection)
├── Nosedrum.Storage.Dispatcher (Command handling)
├── Tft_tracker.CommandHandler (Discord event processing)
├── Tft_tracker.SummonersSupervisor (Dynamic summoner workers)
└── Tft_tracker.SummonersManager (Summoner lifecycle management)
```

#### Worker Architecture
Each tracked summoner gets its own supervision tree:
- **SummonerSupervisor**: Manages all workers for a summoner
- **SummonerWorker**: Main coordinator for summoner activities
- **SummonerLivePollerWorker**: Polls Riot API for live game status
- **SummonerGametagWorker**: Manages summoner name/tag updates
- **SummonerResultWorker**: Fetches and processes match results

#### Data Flow
1. **Command Input**: User executes slash command
2. **Verification**: Bot validates summoner via Riot API
3. **Registration**: Summoner data stored in Redis
4. **Worker Creation**: Dedicated workers started for summoner
5. **Live Polling**: Continuous monitoring of game status
6. **Notifications**: Discord embeds sent when games start/end
7. **Result Processing**: Match results fetched and embeds updated

## 🛠️ Installation & Setup

### Prerequisites
- Docker and Docker Compose
- Discord Bot Token
- Riot Games API Key
- Git

### Quick Start

1. **Clone the repository**
   ```bash
   git clone https://github.com/your-username/tft-tracker.git
   cd tft-tracker
   ```

2. **Configure environment**
   ```bash
   cp .env.example .env
   ```

   Edit `.env` with your credentials:
   ```env
   DISCORD_BOT_TOKEN=your_discord_bot_token_here
   RIOT_API_KEY=RGAPI-your-riot-api-key-here
   REDIS_HOST=redis
   REDIS_PORT=6379
   BOT_OWNER_ID=your_discord_user_id
   ```

3. **Start the bot**
   ```bash
   docker compose up -d
   ```

4. **Verify deployment**
   ```bash
   docker compose logs -f tft_tracker
   ```

### API Keys Setup

#### Discord Bot Token
1. Visit [Discord Developer Portal](https://discord.com/developers/applications)
2. Create a new application
3. Go to "Bot" section
4. Copy the bot token
5. Add bot to your server with appropriate permissions:
   - Send Messages
   - Use Slash Commands
   - Embed Links
   - Read Message History

#### Riot Games API Key
1. Visit [Riot Developer Portal](https://developer.riotgames.com/)
2. Sign in with your Riot Games account
3. Copy your Personal API Key (starts with `RGAPI-`)
4. **Important**: Personal API Keys expire every 24 hours
5. For production, apply for a Production API Key

## 📋 Commands

### User Commands
| Command | Description | Parameters |
|---------|-------------|------------|
| `/track` | Start tracking a TFT player | `game_name`, `tag_line`, `platform` |
| `/untrack` | Stop tracking a player | `summoner` (autocomplete) |
| `/trackedlist` | Show all tracked players in channel | None |
| `/profile` | Display detailed player profile | `summoner` (autocomplete) |
| `/set_channel` | Set current channel for notifications | None |

### Admin Commands
| Command | Description | Access Level |
|---------|-------------|--------------|
| `/addadmin` | Add a bot administrator | Bot Owner Only |
| `/removeadmin` | Remove a bot administrator | Bot Owner Only |
| `/link` | Link summoner to any user | Bot Admins |
| `/leaderboard` | Show tracked summoners sorted by rank + LP + win rate | Everyone |
| `/setlog [channel]` | Set a channel to receive live container logs (updates every 5 min) | Everyone |

### Command Examples
```
/track ニャンニャン たのし EUW
/track Faker Hide KR
/untrack [summoner selection from dropdown]
/profile [summoner selection from dropdown]
```

## 🎮 Supported Regions & Queues

### Regions
- **BR1** - Brazil
- **EUN1** - Europe Nordic & East
- **EUW1** - Europe West
- **JP1** - Japan
- **KR** - Korea
- **LA1** - Latin America North
- **LA2** - Latin America South
- **NA1** - North America
- **OC1** - Oceania
- **TR1** - Turkey
- **RU1** - Russia

### Tracked Game Modes
- **Ranked Solo Queue** (Queue ID: 1100)
- **Ranked Double Up** (Queue ID: 1160)

## 🐳 Docker Deployment

### Production Mode (Recommended)
```bash
# Start containers
docker compose up -d

# View logs
docker compose logs -f tft_tracker

# Stop containers
docker compose down

# Update after code changes
git pull origin main
docker compose down
docker compose up -d --build
```

### Development Mode
```bash
# Start development environment with hot-reloading
docker compose -f docker-compose.dev.yml up -d

# Access interactive shell
docker compose exec tft_tracker iex

# Stop development environment
docker compose -f docker-compose.dev.yml down
```

### Container Management
```bash
# Check container status
docker compose ps

# View container resource usage
docker stats

# Access container shell
docker compose exec tft_tracker sh

# Restart specific service
docker compose restart tft_tracker
```

## 📊 Monitoring & Logging

### Structured Logging
The bot implements comprehensive structured logging:
- **Debug**: Detailed operation traces
- **Info**: General application flow
- **Warning**: Recoverable errors and rate limits
- **Error**: Serious issues requiring attention

### Performance Metrics
Built-in metrics collection tracks:
- API response times
- Discord message send/edit performance
- Worker lifecycle events
- Error rates and patterns
- Circuit breaker state

### Health Monitoring
System health checks monitor:
- Redis connectivity
- Riot API availability
- Discord API status
- Worker process health
- Memory and CPU usage

## 🔧 Configuration

### Environment Variables
| Variable | Description | Default | Required |
|----------|-------------|---------|----------|
| `DISCORD_BOT_TOKEN` | Discord bot authentication token | - | ✅ |
| `RIOT_API_KEY` | Riot Games API key | - | ✅ |
| `BOT_OWNER_ID` | Discord user ID of bot owner | - | ✅ |
| `REDIS_HOST` | Redis server hostname | `redis` | ✅ |
| `REDIS_PORT` | Redis server port | `6379` | ✅ |
| `TZ` | Timezone for timestamps | `Europe/Berlin` | ❌ |

### Redis Configuration
Redis is configured for optimal performance:
- **Persistence**: AOF with fsync every second
- **Memory**: Optimized for caching summoner data
- **Backup**: Automatic snapshots every 60 seconds if 1000+ keys changed
- **Network**: Isolated Docker network for security

### Rate Limiting
Configurable rate limits protect against API abuse:
- **Riot API**: 20 requests per second (conservative)
- **Circuit Breaker**: 5 failures trigger 30-second timeout
- **Retry Logic**: Exponential backoff with maximum 3 retries

## 🔄 Data Management

### Redis Data Structure
```
summoners                              # Set of all tracked PUUIDs
summoner:{puuid}:guilds               # Set of guild IDs tracking this summoner
summoner:{puuid}:platform             # String: summoner's platform
summoner:{puuid}:name                 # String: summoner's game name
summoner:{puuid}:tag                  # String: summoner's tag line
summoner:{puuid}:id                   # String: summoner ID
summoner:{puuid}:icon_id              # String: profile icon ID
summoner:{puuid}:rank                 # JSON: cached rank data
guild:{guild_id}:channel              # String: notification channel ID
guild:{guild_id}:summoner:{puuid}:owner # String: user ID who tracks this summoner
guild:{guild_id}:user:{user_id}:summoners # Set: summoners tracked by user
bot:admins                            # Set: bot administrator user IDs
game:{puuid}:{game_id}:messages       # JSON: message IDs for game embeds (TTL: 24h)
summoner:{puuid}:game:{game_id}:pregame_rank # JSON: rank before game (TTL: 24h)
```

### Data Lifecycle
1. **Registration**: Summoner data written to Redis
2. **Tracking**: Continuous updates to summoner state
3. **Cleanup**: Automatic removal when no longer tracked
4. **Expiration**: Game-specific data expires after 24 hours

## 🚨 Troubleshooting

### Common Issues

#### Bot Not Responding
```bash
# Check container status
docker compose ps

# View recent logs
docker compose logs --tail=50 tft_tracker

# Restart bot
docker compose restart tft_tracker
```

#### API Errors
```bash
# Check for 403 errors (expired API key)
docker compose logs tft_tracker | grep "403"

# Check for rate limiting
docker compose logs tft_tracker | grep "429"
```

#### Redis Connection Issues
```bash
# Test Redis connectivity
docker compose exec redis redis-cli ping

# Check Redis logs
docker compose logs redis
```

### Redis READONLY error

If you see `READONLY You can't write against a read only replica`, your `REDIS_HOST`
points to a replica. Set it to the master instance and verify:

```bash
redis-cli -h $REDIS_HOST -p $REDIS_PORT INFO replication | grep role
```

#### Performance Issues
```bash
# Monitor resource usage
docker stats

# Check worker health
docker compose exec tft_tracker ps aux
```

### Error Codes & Solutions

| Error Code | Cause | Solution |
|------------|-------|----------|
| 403 Forbidden | Expired/invalid API key | Get new API key from Riot Developer Portal |
| 429 Rate Limited | Too many API requests | Wait or upgrade to Production API key |
| 404 Not Found | Summoner doesn't exist | Verify summoner name and region |
| 500 Server Error | Riot API issues | Wait for Riot to resolve server problems |

### Log Analysis
```bash
# Find specific errors
docker compose logs tft_tracker | grep ERROR

# Monitor API calls
docker compose logs tft_tracker | grep "Riot API"

# Track summoner events
docker compose logs tft_tracker | grep "summoner_puuid_here"
```

## 🔒 Security Considerations

### API Key Protection
- Store API keys in environment variables only
- Never commit `.env` files to version control
- Rotate API keys regularly
- Use Production API keys for production deployments

### Discord Security
- Grant minimal required permissions to bot
- Regularly audit admin list
- Monitor for unauthorized command usage
- Implement proper error handling to prevent information leakage

### Container Security
- Use official base images
- Regular security updates
- Isolated Docker networks
- Read-only filesystem where possible

## 🤝 Development

### Local Development Setup
```bash
# Clone repository
git clone https://github.com/your-username/tft-tracker.git
cd tft-tracker

# Install Elixir dependencies
mix deps.get

# Start Redis (via Docker)
docker run -d --name redis -p 6379:6379 redis:latest

# Configure environment
cp .env.example .env
# Edit .env with your credentials

# Start application
iex -S mix
```

### Code Structure
```
lib/
├── main.ex                    # Application entry point
├── commands/                  # Discord slash commands
│   ├── track.ex              # Track summoner command
│   ├── untrack.ex            # Untrack summoner command
│   ├── profile.ex            # Profile display command
│   └── ...
├── core/                     # Core system components
│   ├── command_handler.ex    # Discord event handling
│   └── command_registry_manager.ex # Command registration
├── summoner/                 # Summoner worker processes
│   ├── summoner_worker.ex    # Main summoner coordinator
│   ├── summoner_live_poller_worker.ex # Live game polling
│   └── ...
├── summoners/                # Summoner management
│   ├── summoners_manager.ex  # Lifecycle management
│   └── summoners_supervisor.ex # Process supervision
├── embeds/                   # Discord embed templates
│   ├── in_game.ex           # Live game notifications
│   └── result_game.ex       # Match result displays
├── helpers/                  # Utility functions
├── types/                    # Type definitions
└── ...
```

### Contributing Guidelines
1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Follow Elixir style conventions
4. Add tests for new functionality
5. Update documentation as needed
6. Commit changes (`git commit -m 'Add amazing feature'`)
7. Push to branch (`git push origin feature/amazing-feature`)
8. Open a Pull Request

### Testing
```bash
# Run all tests
mix test

# Run specific test file
mix test test/summoner/summoner_worker_test.exs

# Run with coverage
mix test --cover
```

## 📈 Performance & Scaling

### Performance Characteristics
- **Memory Usage**: ~50-100MB base, +5-10MB per tracked summoner
- **CPU Usage**: Low idle, spikes during API calls and Discord operations
- **Network**: Primarily outbound to Riot API and Discord
- **Storage**: Redis data grows with tracked summoners and cached data

### Scaling Considerations
- **Horizontal**: Multiple bot instances with shared Redis
- **Vertical**: Increase memory/CPU for more tracked summoners
- **Database**: Redis clustering for high-availability
- **API Limits**: Production API keys support higher request rates

### Optimization Tips
- Monitor Riot API rate limits
- Implement caching for frequently accessed data
- Use database connection pooling
- Optimize Discord embed generation
- Regular cleanup of expired data

## 📝 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## 🙏 Acknowledgments

- **Riot Games** for the comprehensive TFT API
- **Discord** for the powerful bot platform
- **Elixir Community** for excellent libraries and documentation
- **lolchess.gg** for detailed TFT statistics and profiles

## 📞 Support

For support and questions:
1. Check the [Troubleshooting](#-troubleshooting) section
2. Review [GitHub Issues](https://github.com/your-username/tft-tracker/issues)
3. Create a new issue with detailed information about your problem

---

**Disclaimer**: This project is not affiliated with Riot Games. TFT and Teamfight Tactics are trademarks of Riot Games, Inc.