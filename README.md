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

> **Note**: This project supports both `docker compose` (modern Docker CLI plugin) and `docker-compose` (standalone tool). Use whichever is available on your system. Modern Docker installations include `docker compose` built-in.

### Production Mode (Recommended)
```bash
# Start containers (use either command based on your Docker installation)
docker compose up -d
# OR
docker-compose up -d

# View logs
docker compose logs -f tft_tracker
# OR
docker-compose logs -f tft_tracker

# Stop containers
docker compose down
# OR
docker-compose down

# Rebuild after code changes
docker compose up -d --build
# OR
docker-compose up -d --build
```

### Development Mode
```bash
# Start development environment (with hot-reloading)
docker compose -f docker-compose.dev.yml up -d
# OR
docker-compose -f docker-compose.dev.yml up -d

# View logs
docker compose -f docker-compose.dev.yml logs -f tft_tracker
# OR
docker-compose -f docker-compose.dev.yml logs -f tft_tracker

# Stop development environment
docker compose -f docker-compose.dev.yml down
# OR
docker-compose -f docker-compose.dev.yml down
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
# OR
docker-compose run --rm tft_tracker mix deps.get  # ✅ Correct
docker compose run --rm tft_tracker_bot mix deps.get  # ❌ Wrong
```

**Missing dependencies**
```bash
docker compose run --rm tft_tracker mix deps.get
# OR
docker-compose run --rm tft_tracker mix deps.get
```

**Bot crashes on startup**
1. Check environment variables in `.env`
2. Verify Redis connection (REDIS_HOST should be `redis`)
3. Check logs: `docker compose logs tft_tracker` OR `docker-compose logs tft_tracker`

**Container won't build**
```bash
docker compose build --no-cache && docker compose up -d
# OR
docker-compose build --no-cache && docker-compose up -d
```

**API Issues**
- **403 Forbidden**: Expired/invalid API key - get a new one
- **429 Rate Limit**: Wait a few minutes or get Production API key
- **Invalid Endpoints**: Already fixed in current version

### Testing API Connection
```bash
# Check for API errors in logs
docker compose logs tft_tracker | grep "403"
# OR
docker-compose logs tft_tracker | grep "403"
# No output means API key is working correctly
```

## Command Reference

| Task | Command |
|------|---------|
| Start services | `docker compose up -d` OR `docker-compose up -d` |
| Stop services | `docker compose down` OR `docker-compose down` |
| View logs | `docker compose logs -f tft_tracker` OR `docker-compose logs -f tft_tracker` |
| Install dependencies | `docker compose run --rm tft_tracker mix deps.get` OR `docker-compose run --rm tft_tracker mix deps.get` |
| Interactive shell | `docker compose run --rm tft_tracker iex -S mix` OR `docker-compose run --rm tft_tracker iex -S mix` |
| Rebuild container | `docker compose build --no-cache` OR `docker-compose build --no-cache` |
| Access container shell | `docker compose exec tft_tracker sh` OR `docker-compose exec tft_tracker sh` |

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

## Linux Server Deployment Tutorial

### Step-by-Step Guide for Ubuntu/Debian Servers

This tutorial will walk you through deploying the TFT Tracker bot on a Linux server.

#### Prerequisites

- Ubuntu 20.04+ or Debian 10+ server with sudo access
- Minimum 1GB RAM, 10GB disk space
- Internet connection

#### 1. Initial Server Setup

```bash
# Update system packages
sudo apt update && sudo apt upgrade -y

# Install required packages
sudo apt install -y git curl wget unzip

# Create a dedicated user for the bot (optional but recommended)
sudo useradd -m -s /bin/bash tfttracker
sudo usermod -aG sudo tfttracker
sudo su - tfttracker
```

#### 2. Install Docker and Docker Compose

```bash
# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Add current user to docker group
sudo usermod -aG docker $USER

# Install Docker Compose (if not already included with Docker)
# Note: Modern Docker installations include 'docker compose' built-in
# For legacy installations, install standalone docker-compose:
sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
sudo chmod +x /usr/local/bin/docker-compose

# Verify installations
docker --version
# Check for built-in Docker Compose (recommended)
docker compose version
# OR check for standalone docker-compose
docker-compose --version

# Log out and back in to apply group changes
exit
sudo su - tfttracker
```

#### 3. Setup SSH Key Authentication

```bash
# Generate SSH key (if you don't have one)
ssh-keygen -t ed25519 -C "your_email@example.com"

# Add to SSH agent
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/id_ed25519

# Copy public key content
cat ~/.ssh/id_ed25519.pub
# Copy the output and add it to GitHub: https://github.com/settings/keys

# Test SSH connection
ssh -T git@github.com
# You should see: "Hi username! You've successfully authenticated"
```

#### 4. Clone and Setup the Project

```bash
# Clone the repository using SSH
git clone git@github.com:mogelpeter/tft-tracker.git
cd tft-tracker

# Create environment file
cp .env.example .env
```

#### 5. Configure Environment Variables

Edit the `.env` file with your credentials:

```bash
nano .env
```

Add your API keys:
```env
RIOT_API_KEY=RGAPI-your-riot-api-key-here
DISCORD_BOT_TOKEN=your-discord-bot-token-here
REDIS_HOST=redis
REDIS_PORT=6379
```

**Get your API keys:**
- **Discord Bot Token**: https://discord.com/developers/applications
- **Riot API Key**: https://developer.riotgames.com/

#### 6. Deploy the Bot

```bash
# Build and start containers
docker-compose up -d

# Check container status
docker-compose ps

# View logs
docker-compose logs -f tft_tracker
```

#### 7. Configure Firewall (if using UFW)

```bash
# Allow SSH (if not already done)
sudo ufw allow ssh

# Allow Redis port (only from localhost)
sudo ufw allow from 127.0.0.1 to any port 6379

# Enable firewall
sudo ufw enable
```

#### 8. Configure SSH Keys for Root User

The auto-deployment service runs as root and needs SSH key access:

```bash
# Copy your SSH key to root user
sudo cp ~/.ssh/id_ed25519* /root/.ssh/
sudo chown root:root /root/.ssh/id_ed25519*
sudo chmod 600 /root/.ssh/id_ed25519
sudo chmod 644 /root/.ssh/id_ed25519.pub

# Test SSH connection as root
sudo ssh -T git@github.com
```

#### 9. Setup Auto-restart on Boot

Create a systemd service:

```bash
sudo nano /etc/systemd/system/tft-tracker.service
```

Add the following content (replace `/home/tfttracker/tft-tracker` with your actual path):

```ini
[Unit]
Description=TFT Tracker Discord Bot
Requires=docker.service
After=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
User=tfttracker
WorkingDirectory=/home/tfttracker/tft-tracker
ExecStart=/usr/local/bin/docker-compose up -d
ExecStop=/usr/local/bin/docker-compose down
TimeoutStartSec=0

[Install]
WantedBy=multi-user.target
```

Enable and start the service:

```bash
sudo systemctl enable tft-tracker.service
sudo systemctl start tft-tracker.service
```

#### 10. Monitoring and Maintenance

**Check bot status:**
```bash
cd /home/tfttracker/tft-tracker
docker-compose ps
docker-compose logs -f tft_tracker
```

**Update the bot:**
```bash
cd /home/tfttracker/tft-tracker
git pull origin main
docker-compose down
docker-compose up -d --build
```

**Backup Redis data:**
```bash
# Create backup
docker-compose exec redis redis-cli BGSAVE
docker cp tft_tracker_redis:/data/dump.rdb ./backup-$(date +%Y%m%d).rdb

# Restore backup (stop container first)
docker-compose down
cp backup-YYYYMMDD.rdb redis-volume/dump.rdb
docker-compose up -d
```

#### 11. Troubleshooting

**Container won't start:**
```bash
# Check logs
docker-compose logs tft_tracker

# Rebuild from scratch
docker-compose down
docker-compose build --no-cache
docker-compose up -d
```

**Bot not responding in Discord:**
1. Check Discord bot token in `.env`
2. Verify bot has necessary permissions in your Discord server
3. Check if bot is online in Discord

**API errors (403/401):**
1. Check Riot API key in `.env`
2. Ensure API key hasn't expired (personal keys expire every 24h)
3. Consider getting a Production API key for permanent deployment

**Memory issues:**
```bash
# Check resource usage
docker stats

# Increase swap if needed
sudo fallocate -l 2G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
```

#### 12. Security Best Practices

```bash
# Secure SSH (optional)
sudo nano /etc/ssh/sshd_config
# Set: PasswordAuthentication no
# Set: PermitRootLogin no

# Setup automatic security updates
sudo apt install unattended-upgrades
sudo dpkg-reconfigure unattended-upgrades

# Regular maintenance
echo "0 2 * * * docker system prune -f" | crontab -
```

#### 13. Domain Setup (Optional)

If you want to monitor your bot via a web interface:

```bash
# Install nginx (optional, for reverse proxy)
sudo apt install nginx

# You can add a simple status page or monitoring dashboard
```

### Production Deployment Checklist

- [ ] Server has adequate resources (1GB+ RAM)
- [ ] Docker and Docker Compose installed
- [ ] Environment variables configured
- [ ] Firewall configured properly
- [ ] Auto-restart service enabled
- [ ] Backup strategy in place
- [ ] Monitoring set up
- [ ] Production Riot API key obtained
- [ ] Discord bot permissions verified

## Support

For issues and questions, please create an issue on the GitHub repository.