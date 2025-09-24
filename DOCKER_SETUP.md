# TFT Tracker Docker Setup

## Fixed Docker Configuration

The Docker setup has been optimized to resolve dependency issues and improve development workflow.

## Files Changed

- **Dockerfile**: Improved layer caching and security
- **docker-compose.yml**: Production-ready setup
- **docker-compose.dev.yml**: Development setup with hot-reloading
- **.dockerignore**: Excludes unnecessary files from build context

## Usage

### Production Mode (Recommended)

Use the main docker-compose file for production or when you don't need code changes to reflect immediately:

```bash
# Build and start containers
docker compose up -d

# View logs
docker compose logs -f tft_tracker

# Stop containers
docker compose down

# Rebuild after code changes
docker compose up -d --build
```

### Development Mode

Use the development compose file when you want to make code changes and see them reflected:

```bash
# Start development environment
docker compose -f docker-compose.dev.yml up -d

# View logs
docker compose -f docker-compose.dev.yml logs -f tft_tracker

# Stop development environment
docker compose -f docker-compose.dev.yml down
```

## Key Improvements

### 1. Dependency Management
- Dependencies are installed in the Docker image during build
- No more "mix deps.get" errors at runtime
- Better layer caching for faster rebuilds

### 2. Volume Mounting Strategy
- **Production**: Only mounts essential files (.env)
- **Development**: Mounts source code with exclusions for compiled artifacts
- Prevents dependency conflicts

### 3. Security
- Added non-root user in production container
- Proper file permissions

### 4. Performance
- Better Docker layer caching
- Persistent Redis data with named volumes
- Optimized .dockerignore

## Troubleshooting

### If you get dependency errors:
```bash
# Force rebuild
docker compose down
docker compose up -d --build --force-recreate
```

### To see what's happening inside the container:
```bash
# Access container shell
docker compose exec tft_tracker sh

# View container environment
docker compose exec tft_tracker printenv
```

### To check if services are healthy:
```bash
# Check container status
docker compose ps

# Check logs
docker compose logs
```

## Environment Variables

Make sure you have a `.env` file with:
```env
RIOT_API_KEY=your_riot_api_key
DISCORD_BOT_TOKEN=your_discord_bot_token
REDIS_HOST=localhost
REDIS_PORT=6379
```

The Redis host will be automatically set to `redis` in Docker environment.