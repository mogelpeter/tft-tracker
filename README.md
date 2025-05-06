# TFT Tracker Discord Bot

A Discord bot that tracks Teamfight Tactics (TFT) players and notifies your server when they start a game, finish a game, and displays their results.

## Features

- Track TFT summoners across multiple regions
- Receive real-time notifications when tracked players start a game
- Get detailed match results when players finish a game
- Admin commands to manage tracked summoners
- Support for different queue types (Ranked, Hyper Roll, Double Up)

## Requirements

- Docker and Docker Compose
- Riot Games API Key
- Discord Bot Token

## Setup

### 1. Clone the repository

```bash
git clone https://github.com/yourusername/tft-tracker.git
cd tft-tracker
```

### 2. Create a `.env` file

Create a `.env` file in the root directory with the following variables:

```
RIOT_API_KEY=your_riot_api_key
DISCORD_BOT_TOKEN=your_discord_bot_token
REDIS_HOST=redis
REDIS_PORT=6379
```

Replace `your_riot_api_key` with your Riot Games API key and `your_discord_bot_token` with your Discord bot token.

### 3. Install dependencies

```bash
docker-compose run --rm tft_tracker_bot mix deps.get
```

### 4. Start the bot

```bash
docker-compose up -d
```

## Discord Commands

The bot uses slash commands for interacting with it:

- `/set_channel` - Sets the current channel as the bot's alert posting channel
- `/track game_name:name tag_line:tag platform:region` - Register and start tracking a TFT summoner
  - Example: `/track game_name:PlayerName tag_line:EUW platform:EUW`
- `/untrack` - Displays all tracked summoners on the server (admin only)
- `/untrack index:number` - Removes a summoner from tracking by index (admin only)

## How it works

1. Set up a channel for the bot to post alerts using `/set_channel`
2. Add players to track using the `/track` command
3. The bot will notify your server when tracked players:
   - Start a TFT game
   - Finish a TFT game (with detailed results)

## Regions Supported

- BR (Brazil)
- EUNE (Europe Nordic & East)
- EUW (Europe West)
- JP (Japan)
- KR (Korea)
- LA1 (Latin America North)
- LA2 (Latin America South)
- NA (North America)
- OCE (Oceania)
- TR (Turkey)
- RU (Russia)

## Development

### Project Structure

- `lib/commands/` - Discord slash commands
- `lib/embeds/` - Discord message embeds
- `lib/summoner/` - Summoner tracking and monitoring logic
- `lib/types/` - Data type definitions

### Running in development mode

To run the bot in development mode with interactive shell:

```bash
docker-compose run --rm tft_tracker_bot iex -S mix
```

## Troubleshooting

- Make sure your Discord bot has the proper permissions (Send Messages, Embed Links)
- Ensure your Riot API key is valid and has the necessary permissions
- Check the logs for any errors using `docker-compose logs -f`

## License

[MIT License](LICENSE)
