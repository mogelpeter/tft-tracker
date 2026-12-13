# TFT Tracker

[![License: MIT](https://img.shields.io/badge/license-MIT-718096?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Docker-4a5568?style=flat-square)](#installation)
[![Status](https://img.shields.io/badge/status-stable-b7791f?style=flat-square)](#)
[![Written in](https://img.shields.io/badge/written%20in-Elixir-b7791f?style=flat-square)](#)
[![Discord](https://img.shields.io/badge/Discord-join%20the%20server-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/Vb48qwrg9B)
[![Discord user](https://img.shields.io/badge/Discord-%40mogelpeter-5865F2?style=flat-square&logo=discord&logoColor=white)](https://discord.gg/Vb48qwrg9B)

A self-hosted Discord bot that follows Teamfight Tactics players. It posts a message when a tracked
player starts a ranked game and edits it into the result, with placement and LP change, when the game ends.

**Want to try it first?** The bot is running on [my Discord server](https://discord.gg/Vb48qwrg9B):
join, type `/track` with your Riot ID and play a ranked game.

Based on [TFT-LP-Tracker](https://github.com/SailorSnoW/TFT-LP-Tracker) by SailorSnoW, see [Credits](#credits).

## Features

- Live alerts for Ranked and Double Up games
- Results also come from the match history, because Riot's TFT spectator API currently misses running
  games ([developer-relations#1195](https://github.com/RiotGames/developer-relations/issues/1195))
- Results with placement, LP change, rank, level, gold and Double Up partner
- The final board as a picture with star levels (icons from Riot's Data Dragon)
- A *Copy Comp* button with the Team Planner code of that board (champion numbers from MetaTFT)
- Placement progress for players without a rank
- Profile lookup for any player
- Links to lolchess.gg
- All Riot platforms from BR to TR
- Per-server alert channel, one tracked player per member (admins are not limited)
- Database export and import to move the bot to another server
- Retries, rate limiting and a circuit breaker around the Riot API

## Commands

| Command | Parameters | Who | Description |
|---|---|---|---|
| `/track` | `game_name`, `tag_line`, `platform` | Everyone | Start tracking a player |
| `/untrack` | `summoner` (optional) | Everyone | Stop tracking; server admins can remove any player |
| `/profile` | `name`, `tag`, `region`, `queue_type` (optional) | Everyone | Show rank and statistics |
| `/set_channel` | `channel` | Server admins | Choose where alerts are posted |
| `/trackedlist` | | Server admins | List tracked players of this server |
| `/link` | `name`, `tag`, `region`, `user` | Bot admins | Track a player for another member |
| `/addadmin` | `user` | Bot owner | Add a bot admin |
| `/removeadmin` | `user` | Bot owner | Remove a bot admin |
| `/export` | | Bot owner | Download the database as a file |
| `/import` | `file` | Bot owner | Load an exported file |

## Installation

You need Docker with Compose, a [Discord bot token](https://discord.com/developers/applications) and a
[Riot API key](https://developer.riotgames.com/). Development keys expire after 24 hours, so apply for a
personal or production key for permanent use.

Invite the bot with the `bot` and `applications.commands` scopes and the permissions *Send Messages*,
*Embed Links* and *Attach Files*.

```bash
git clone https://github.com/mogelpeter/tft-tracker.git
cd tft-tracker
cp .env.template .env      # fill in your values
docker compose up -d --build
docker compose logs -f tft_tracker
```

Then run `/set_channel` in your server and add players with `/track`.

On a fresh Ubuntu server, `scripts/install.sh` does these steps interactively.

### Windows

Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) and Git, then in PowerShell:

```powershell
git clone https://github.com/mogelpeter/tft-tracker.git
cd tft-tracker
copy .env.template .env    # fill in your values
docker compose up -d --build
```

`scripts\deploy.bat`, run from the project folder, rebuilds from scratch and checks the configuration.

### Moving to another server

1. Run `/export` on the old bot and save the file.
2. Stop the old bot and start the new one with the same Discord token and the same Riot application.
3. Run `/import` and attach the file.

The import adds to what is already there; imported values win. Tracked players only work with the Riot
application they were added with, because Riot's player IDs differ between applications.

### Configuration

| Variable | Required | Default | Description |
|---|---|---|---|
| `DISCORD_BOT_TOKEN` | yes | | Bot token |
| `RIOT_API_KEY` | yes | | Riot Games API key |
| `BOT_OWNER_ID` | no | | Your Discord user ID; needed for the bot admin commands |
| `REDIS_HOST` | no | `redis` | Redis host |
| `REDIS_PORT` | no | `6379` | Redis port |

Variables set on the container take precedence over `.env`.

The rank and loading icons in the messages are custom emojis of the original bot application. For your own
bot, upload emojis to your application and replace the IDs in `lib/tft_tracker/discord/emojis.ex`.

### Updating

```bash
bash scripts/update.sh                     # update once if there are new commits
bash scripts/update.sh --install-service   # keep updating as a systemd service
```

## Development

`docker-compose.dev.yml` mounts the source tree into the container:

```bash
docker compose -f docker-compose.dev.yml up
```

### Tests

The tests run without Discord or Riot access. The Redis tests erase the database they use, so give them
a throwaway instance:

```bash
docker build -t tft-tracker-test .
docker network create tft_test
docker run -d --rm --name tft_test_redis --network tft_test redis:8
docker run --rm --network tft_test -e MIX_ENV=test -e REDIS_HOST=tft_test_redis tft-tracker-test mix test
docker stop tft_test_redis && docker network rm tft_test
```

Without `REDIS_HOST`, `mix test` skips the Redis tests, without ImageMagick the picture tests. It also runs outside Docker, on Linux and on
Windows, with Elixir 1.17 or newer: `mix deps.get`, then `mix test`.

## How it works

Every tracked player has a supervisor with its own workers:

| Worker | Task |
|---|---|
| `HistoryWorker` | Checks the match history every minute and posts results the live alert missed |
| `LiveWorker` | Asks the spectator API every 30 seconds and posts the live message |
| `ResultWorker` | One per announced game: waits for the finished match and edits the message |
| `ProfileWorker` | Refreshes Riot ID and icon every 12 hours |

State is kept in Redis, so tracking continues after a restart, and messages still waiting for a result
are completed. A player who is eliminated and queues again gets a second message; each one is edited with
the result of its own game. A failed check (Riot, Redis or Discord not reachable) is repeated in the next
round, and a result counts as posted only once Discord has accepted it.

```
lib/tft_tracker/
  application.ex   what is started, in which order
  store.ex         everything kept in Redis, with a list of the keys
  tracking.ex      starting and stopping players
  tracking/        the workers of a player
  riot/            Riot API client, request limits, matches, ranks, platforms, queues
  discord/         events, sending messages, permissions
    commands/      one file per slash command
    embeds/        how messages look
```

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `Riot API status 401` or `403` | The API key is wrong or expired |
| `Exception decrypting` | A PUUID was stored with a different API key; track the player again |
| `Redis cannot be written to` | `REDIS_HOST` points to a replica; use the master |
| No alerts | Run `/set_channel`; it posts a test message and tells you if permissions are missing |
| No live message, only results | Riot's spectator API does not report running TFT games at the moment, see [Features](#features). Results arrive a minute or two after the whole game is over |
| Commands are missing | Check the invite scopes and look for `Failed to register commands` in the logs |

`docker compose run --rm tft_tracker mix run --no-start validate_environment.exs` checks the configuration
and the Redis connection.

## Credits

This project started from [TFT-LP-Tracker](https://github.com/SailorSnoW/TFT-LP-Tracker) by
Loïs Lagoutte ([SailorSnoW](https://github.com/SailorSnoW)), released under the MIT License. This version is
maintained by [mogelpeter](https://github.com/mogelpeter).

## License

[MIT](LICENSE)

TFT Tracker is not endorsed by Riot Games and does not reflect the views or opinions of Riot Games or anyone
officially involved in producing or managing Riot Games properties. Teamfight Tactics and Riot Games are
trademarks or registered trademarks of Riot Games, Inc.
