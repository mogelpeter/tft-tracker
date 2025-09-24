# TFT Tracker API Key Setup

## Getting a Riot Games API Key

1. Go to https://developer.riotgames.com/
2. Sign in with your Riot Games account
3. Go to "Personal API Key" section
4. Copy your API key (starts with `RGAPI-`)

## Important Notes

⚠️ **Personal API Keys expire every 24 hours!**

For production use, you'll need to:
1. Apply for a Production API Key through the Riot Developer Portal
2. This provides a permanent key with higher rate limits

## Updating Your API Key

### Method 1: Edit .env file directly
```bash
# Edit the .env file
nano .env

# Update the RIOT_API_KEY line:
RIOT_API_KEY=RGAPI-your-new-key-here
```

### Method 2: Using Docker environment variables
```bash
# Stop containers
docker compose down

# Update .env file with new key
# Then restart
docker compose up -d
```

## Troubleshooting API Issues

### 403 Forbidden Errors
- **Cause**: Expired or invalid API key
- **Solution**: Get a new API key and update your .env file

### Rate Limit Errors (429)
- **Cause**: Too many API requests
- **Solution**: The bot has built-in rate limiting, but if you hit limits:
  1. Wait a few minutes
  2. Consider getting a Production API key for higher limits

### Invalid Endpoint Errors
- **Solution**: Already fixed in the codebase - now uses correct endpoints:
  - `/tft/league/v1/by-puuid/{puuid}` for rank data
  - All endpoints now use `puuid` instead of `summoner_id`

## Current API Usage

The bot uses these Riot API endpoints:

**Account API:**
- `GET /riot/account/v1/accounts/by-riot-id/{gameName}/{tagLine}` - Get PUUID from name/tag

**TFT Summoner API:**
- `GET /tft/summoner/v1/summoners/by-puuid/{puuid}` - Get summoner info

**TFT League API:**
- `GET /tft/league/v1/by-puuid/{puuid}` - Get rank data ✅ **Fixed**

**Spectator API:**
- `GET /lol/spectator/tft/v5/active-games/by-puuid/{puuid}` - Check if player is in game

**Match API:**
- `GET /tft/match/v1/matches/{matchId}` - Get match results

## Testing API Connection

You can test if your API key is working by checking the container logs:

```bash
# Check if there are any 403 errors
docker compose logs tft_tracker | grep "403"

# If no output, your API key is working correctly
```