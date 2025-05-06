# TFT Tracker Docker Setup Fixes

Based on the issues we've identified with the Docker setup, I'll provide fixes to ensure your TFT Tracker project works correctly. Let's incorporate these changes into your project.

## 1. Updated README.md section on Docker commands

Add this section to your README.md to clarify the correct commands:

```markdown
## Docker Setup and Commands

### Important Note About Service Names
In this project's docker-compose.yml, the service names are `tft_tracker` and `redis`, which create containers named `tft_tracker_bot` and `tft_tracker_redis` respectively.

### Common Commands
Always use the **service name** (not container name) in docker-compose commands:

```bash
# Start the containers in detached mode
docker-compose up -d

# Install dependencies (must be done before first run)
docker-compose run --rm tft_tracker mix deps.get

# Run interactive Elixir shell for development
docker-compose run --rm tft_tracker iex -S mix

# View logs
docker-compose logs tft_tracker

# Stop all containers
docker-compose down
```

If the bot fails to start, check the logs for details: `docker-compose logs tft_tracker`
```

## 2. Initial Setup Script

Create a file called `setup.sh` in your project root to simplify the first-time setup:

```bash
#!/bin/bash

echo "TFT Tracker - Initial Setup Script"
echo "=================================="

# Check for .env file
if [ ! -f .env ]; then
  echo "Creating .env file template..."
  cat > .env << EOL
RIOT_API_KEY=your_riot_api_key_here
DISCORD_BOT_TOKEN=your_discord_bot_token_here
REDIS_HOST=redis
REDIS_PORT=6379
EOL
  echo "Please edit .env file with your actual API keys before proceeding."
  exit 1
fi

# Start containers
echo "Starting containers..."
docker-compose up -d

# Install dependencies
echo "Installing dependencies..."
docker-compose run --rm tft_tracker mix deps.get

echo "Setup complete! You can now interact with the bot using:"
echo "docker-compose run --rm tft_tracker iex -S mix"
```

Make it executable with: `chmod +x setup.sh`

## 3. Add a Troubleshooting Document

Create a file called `TROUBLESHOOTING.md` in your project:

```markdown
# TFT Tracker Troubleshooting Guide

## Common Issues and Solutions

### "No such service" errors

If you see errors like "no such service: tft_tracker_bot", you're using the container name instead of the service name.

**Incorrect:**
```
docker-compose run --rm tft_tracker_bot iex -S mix
```

**Correct:**
```
docker-compose run --rm tft_tracker iex -S mix
```

### Missing dependencies

If you see errors about missing dependencies (Hex packages):

```
docker-compose run --rm tft_tracker mix deps.get
```

### Bot crashes on startup

1. Check environment variables in `.env`
2. Verify Redis connection (REDIS_HOST should be `redis`)
3. Check logs: `docker-compose logs tft_tracker`

### Container won't build

Try rebuilding without cache:
```
docker-compose build --no-cache
docker-compose up -d
```

## Docker Commands Quick Reference

| Task | Command |
|------|---------|
| Start services | `docker-compose up -d` |
| Stop services | `docker-compose down` |
| View logs | `docker-compose logs tft_tracker` |
| Install dependencies | `docker-compose run --rm tft_tracker mix deps.get` |
| Interactive shell | `docker-compose run --rm tft_tracker iex -S mix` |
| Rebuild container | `docker-compose build --no-cache` |
```

These additions will help ensure users understand the correct service names and commands for the TFT Tracker project, preventing the issues you encountered.
