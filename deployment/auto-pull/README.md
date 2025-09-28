# Auto-Pull System for GitHub + Docker

This system automatically monitors your GitHub repository for new commits and updates your Docker container with the latest changes.

## Features

- 🔄 **Automatic monitoring** - Continuously checks for new commits
- 🐳 **Docker integration** - Stops, rebuilds, and restarts your container
- 🔑 **SSH key support** - Uses your existing GitHub SSH key
- 🚫 **No root required** - Runs as regular user with docker group access
- 📝 **Comprehensive logging** - All actions are logged with timestamps
- 🔄 **Retry mechanism** - Automatically retries failed operations
- ⚙️ **Configurable** - Easy to customize for your setup

## Quick Setup

1. **Navigate to deployment directory:**
   ```bash
   cd deployment/auto-pull
   ```

2. **Make setup script executable:**
   ```bash
   chmod +x setup-auto-pull.sh
   ```

3. **Run the setup:**
   ```bash
   ./setup-auto-pull.sh
   ```

4. **Follow the prompts** to configure your repository path, container name, etc.

## Manual Installation

If you prefer to set up manually:

1. **Copy the script:**
   ```bash
   cp deployment/auto-pull/auto-pull.sh ~/auto-pull.sh
   chmod +x ~/auto-pull.sh
   ```

2. **Edit configuration** (top of the script):
   ```bash
   nano ~/auto-pull.sh
   ```
   Update these variables:
   - `REPO_DIR` - Path to your git repository
   - `CONTAINER_NAME` - Your Docker container name
   - `BRANCH_NAME` - Git branch to monitor (usually "main")
   - `CHECK_INTERVAL` - How often to check (in seconds)

3. **Test the configuration:**
   ```bash
   ~/auto-pull.sh --test
   ```

## Usage

### Command Line Options

```bash
~/auto-pull.sh                  # Start monitoring (runs forever)
~/auto-pull.sh --check-once     # Check once and exit
~/auto-pull.sh --force-update   # Force update regardless of changes
~/auto-pull.sh --status         # Show current status
~/auto-pull.sh --test          # Test configuration
~/auto-pull.sh --help          # Show help
```

### Running as a Service

To run automatically on system startup:

1. **Install systemd service:**
   ```bash
   sudo cp ~/auto-pull.service /etc/systemd/system/auto-pull.service
   sudo systemctl daemon-reload
   sudo systemctl enable auto-pull
   ```

2. **Start the service:**
   ```bash
   sudo systemctl start auto-pull
   ```

3. **Check status:**
   ```bash
   sudo systemctl status auto-pull
   ```

4. **View logs:**
   ```bash
   journalctl -u auto-pull -f
   ```

## How It Works

1. **Monitor Phase:**
   - Script checks GitHub every X seconds (configurable)
   - Compares local commit hash with remote commit hash
   - If they differ, updates are available

2. **Update Phase:**
   - Stops the running Docker container
   - Pulls latest changes from GitHub
   - Rebuilds the Docker image using `docker compose` (if docker-compose.yml exists) or `docker build`
   - Starts the updated container

3. **Error Handling:**
   - Retries failed operations up to 3 times
   - Logs all actions and errors
   - Continues monitoring even after failures

## Requirements

- **Git** with SSH key configured for GitHub
- **Docker** with Compose V2 (`docker compose` command)
- **Linux** with bash
- **Non-root user** (script refuses to run as root)
- **User must be in docker group**

## Security Features

- ✅ Refuses to run as root
- ✅ Uses SSH keys (no passwords stored)
- ✅ No sudo required during operation
- ✅ Limited file system access
- ✅ Process isolation

## Logging

Logs are written to `~/auto-pull.log` and include:

- Timestamp for each action
- Git commit hashes
- Docker operation results
- Error messages and retry attempts

**View logs:**
```bash
tail -f ~/auto-pull.log
```

## Configuration Examples

### For TFT Tracker Project
```bash
REPO_DIR="$HOME/tft-tracker"
CONTAINER_NAME="tft_tracker_bot"
BRANCH_NAME="main"
CHECK_INTERVAL=30  # Check every 30 seconds
```

### For Other Projects
```bash
REPO_DIR="$HOME/my-project"
CONTAINER_NAME="my_app_container"
BRANCH_NAME="production"
CHECK_INTERVAL=60  # Check every minute
```

## Docker Compose Support

The script automatically detects if you have a `docker-compose.yml` file:

- **With docker-compose.yml**: Uses `docker compose up -d --build`
- **Without docker-compose.yml**: Uses `docker build` + `docker run`

**Note**: This script uses Docker Compose V2 (`docker compose`) not the legacy `docker-compose` command.

## Troubleshooting

### SSH Key Issues
```bash
# Test SSH connection to GitHub
ssh -T git@github.com

# Add SSH key if not added
ssh-add ~/.ssh/id_ed25519
```

### Docker Permission Issues
```bash
# Add user to docker group
sudo usermod -aG docker $USER

# Apply group changes
newgrp docker
# OR logout and login again
```

### Docker Compose Issues
```bash
# Check Docker Compose version (should be V2)
docker compose version

# If you only have legacy docker-compose, install Docker Compose V2:
sudo apt update && sudo apt install docker-compose-plugin
```

### Container Not Starting
```bash
# Check Docker logs
docker logs CONTAINER_NAME

# Check if docker-compose file exists
ls -la docker-compose.yml

# Manual test
docker build -t test-image .
docker run --rm test-image
```

### Script Not Working
```bash
# Test configuration
~/auto-pull.sh --test

# Check current status
~/auto-pull.sh --status

# View detailed logs
cat ~/auto-pull.log
```

## Support

The script includes comprehensive error messages and logging. If you encounter issues:

1. Run `~/auto-pull.sh --test` to verify configuration
2. Check the log file `~/auto-pull.log`
3. Ensure SSH keys are properly configured
4. Verify Docker access without sudo
5. Make sure you're using Docker Compose V2

## Example Workflow

1. **You push changes** to your GitHub repository
2. **Script detects** the new commit within 30 seconds (or your configured interval)
3. **Container stops** gracefully
4. **Git pulls** the latest changes
5. **Docker rebuilds** the image with new code using `docker compose`
6. **Container starts** with the updated code
7. **Success logged** and monitoring continues

This provides a fully automated CI/CD pipeline for your personal projects!