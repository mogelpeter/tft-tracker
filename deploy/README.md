# TFT Tracker Auto-Deployment System

This directory contains scripts for automatically deploying the TFT Tracker bot when new commits are pushed to GitHub.

## Features

- 🔄 **Automatic Updates**: Monitors GitHub for new commits every 5 minutes
- 🐳 **Docker Integration**: Handles container lifecycle management
- 🚀 **Zero-Downtime Deployment**: Graceful container restarts
- 🔙 **Automatic Rollback**: Reverts to previous version on deployment failure
- 💊 **Health Checks**: Validates deployment success
- 📊 **Monitoring**: Comprehensive logging and metrics
- 🔔 **Notifications**: Optional Discord webhook notifications
- 🛡️ **Error Handling**: Robust failure recovery

## Quick Setup

### 1. SSH Key Setup (Required)

The deployment system uses SSH for authentication-free Git operations. Set up your SSH key first:

```bash
# Generate SSH key (if you don't have one)
ssh-keygen -t ed25519 -C "your_email@example.com"

# Add to SSH agent
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/id_ed25519

# Copy public key and add to GitHub
cat ~/.ssh/id_ed25519.pub
# Go to https://github.com/settings/keys and add the public key

# Test SSH connection
ssh -T git@github.com
```

### 2. Repository Configuration

The scripts are already configured to use SSH authentication:

```bash
REPO_URL="git@github.com:mogelpeter/tft-tracker.git"
```

### 3. Run Installation

```bash
# Clone your repository using SSH
git clone git@github.com:mogelpeter/tft-tracker.git
cd tft-tracker/deploy

# Make scripts executable
chmod +x *.sh

# Run installation (requires sudo)
sudo ./install.sh
```

### 4. Start the Service

```bash
sudo tft-deploy start
```

## Files Overview

### Core Scripts

- **`auto-deploy.sh`** - Main deployment script that monitors GitHub and manages deployments
- **`install.sh`** - One-time setup script for configuring the auto-deployment system
- **`monitor.sh`** - Monitoring dashboard for system status
- **`tft-tracker-deploy.service`** - Systemd service configuration

### Configuration

- **Repository**: `/opt/tft-tracker`
- **Logs**: `/var/log/tft-tracker/auto-deploy.log`
- **Service**: `tft-tracker-deploy`
- **Management**: `/usr/local/bin/tft-deploy`

## Management Commands

After installation, use the `tft-deploy` command:

```bash
# Service management
sudo tft-deploy start      # Start auto-deployment service
sudo tft-deploy stop       # Stop auto-deployment service
sudo tft-deploy restart    # Restart auto-deployment service
sudo tft-deploy status     # Show service status

# Deployment management
sudo tft-deploy deploy     # Force immediate deployment
sudo tft-deploy check      # Check for updates once
sudo tft-deploy health     # Show container health

# Monitoring
sudo tft-deploy logs       # Show live service logs
./deploy/monitor.sh        # Show monitoring dashboard
./deploy/monitor.sh --watch # Live monitoring dashboard
```

## Monitoring Dashboard

The monitoring dashboard provides real-time system status:

```bash
cd /opt/tft-tracker
./deploy/monitor.sh

# For live monitoring (auto-refresh every 30 seconds)
./deploy/monitor.sh --watch
```

### Dashboard Sections

- ✅ **Service Status** - Auto-deployment service health
- 🐳 **Docker Status** - Container running status
- 📁 **Repository Status** - Git repository and remote connectivity
- 💾 **System Resources** - Memory, disk, and Docker usage
- 📋 **Recent Logs** - Latest service and container logs
- 🔧 **Management Commands** - Available control commands

## Discord Notifications (Optional)

To receive deployment notifications in Discord:

1. **Create a Discord Webhook**:
   - Go to your Discord server
   - Server Settings → Integrations → Webhooks
   - Create New Webhook
   - Copy the webhook URL

2. **Configure the Service**:
   ```bash
   sudo systemctl edit tft-tracker-deploy
   ```

3. **Add Environment Variables**:
   ```ini
   [Service]
   Environment=WEBHOOK_URL=https://discord.com/api/webhooks/YOUR_WEBHOOK_URL
   Environment=NOTIFICATION_ENABLED=true
   ```

4. **Restart the Service**:
   ```bash
   sudo systemctl daemon-reload
   sudo systemctl restart tft-tracker-deploy
   ```

## Deployment Process

When new commits are detected, the system:

1. **🛑 Stops** the current Docker containers
2. **📥 Pulls** the latest changes from GitHub
3. **🔨 Builds** and starts the updated containers
4. **🔍 Performs** health checks for 60 seconds
5. **✅ Completes** deployment or **🔙 Rolls back** on failure

### Health Check Criteria

The system considers deployment successful when:
- Container is running (`docker ps` shows "Up" status)
- Application logs show ready status
- Container responds within timeout period

### Rollback Triggers

Automatic rollback occurs when:
- Container fails to start
- Health checks fail after 5 attempts
- Application doesn't respond within 60 seconds

## Configuration Options

### Environment Variables

Edit the systemd service to customize behavior:

```bash
sudo systemctl edit tft-tracker-deploy
```

Available variables:

```ini
[Service]
Environment=CHECK_INTERVAL=300           # Check frequency (seconds)
Environment=WEBHOOK_URL=                 # Discord webhook URL
Environment=NOTIFICATION_ENABLED=false   # Enable Discord notifications
Environment=HEALTH_CHECK_TIMEOUT=60     # Health check timeout (seconds)
Environment=HEALTH_CHECK_RETRIES=5      # Health check retry attempts
```

### Script Configuration

Edit `/opt/tft-tracker/deploy/auto-deploy.sh` for advanced options:

- `BRANCH` - Git branch to monitor (default: main)
- `CONTAINER_NAME` - Docker container name
- `COMPOSE_FILE` - Docker Compose file path
- `MAX_LOG_SIZE` - Maximum log file size before rotation

## Troubleshooting

### Common Issues

#### Service Not Starting

```bash
# Check service status
sudo systemctl status tft-tracker-deploy

# Check service logs
sudo journalctl -u tft-tracker-deploy -f

# Verify permissions
ls -la /opt/tft-tracker/deploy/auto-deploy.sh
```

#### Deployment Failures

```bash
# Check deployment logs
sudo tail -f /var/log/tft-tracker/auto-deploy.log

# Manual deployment test
cd /opt/tft-tracker
sudo ./deploy/auto-deploy.sh --deploy

# Check Docker status
docker ps -a
docker logs tft_tracker_bot
```

#### GitHub Connectivity Issues

```bash
# Test Git connectivity
cd /opt/tft-tracker
git fetch origin main

# Check repository status
git status
git remote -v
```

### Log Locations

- **Service Logs**: `journalctl -u tft-tracker-deploy`
- **Deployment Logs**: `/var/log/tft-tracker/auto-deploy.log`
- **Container Logs**: `docker logs tft_tracker_bot`

### Manual Recovery

If automatic deployment fails:

```bash
# Stop the service
sudo tft-deploy stop

# Manual deployment
cd /opt/tft-tracker
git pull origin main
docker compose down  # OR docker-compose down
docker compose up -d --build  # OR docker-compose up -d --build

# Check status
docker ps
docker logs tft_tracker_bot

# Restart service
sudo tft-deploy start
```

## Security Considerations

- Service runs as root (required for Docker management)
- Repository directory has restricted permissions
- No new privileges for security
- Private tmp directory for isolation
- Protected system directories

## Maintenance

### Log Rotation

Logs are automatically rotated when they exceed 10MB.

### Docker Cleanup

The system automatically cleans up unused Docker images after successful deployments.

### Manual Cleanup

```bash
# Clean Docker resources
docker system prune -f

# Clean old log files
sudo find /var/log/tft-tracker -name "*.log.old" -mtime +7 -delete
```

## SSH Key Configuration for Service

The auto-deployment service runs as root and needs access to your SSH keys for GitHub authentication.

### Option 1: Copy SSH Keys to Root User (Recommended)

```bash
# Copy your SSH key to root user
sudo cp ~/.ssh/id_ed25519* /root/.ssh/
sudo chown root:root /root/.ssh/id_ed25519*
sudo chmod 600 /root/.ssh/id_ed25519
sudo chmod 644 /root/.ssh/id_ed25519.pub

# Test SSH connection as root
sudo ssh -T git@github.com
```

### Option 2: Use SSH Agent Forwarding

```bash
# Edit the systemd service to use your SSH agent
sudo systemctl edit tft-tracker-deploy

# Add the following:
[Service]
Environment=SSH_AUTH_SOCK=/tmp/ssh-agent-socket
```

Then set up SSH agent forwarding in your session.

## Advanced Usage

### Custom Health Checks

Modify the `perform_health_check()` function in `auto-deploy.sh` to add custom validation logic.

### Multiple Environment Support

Create separate branches and configure different instances:

```bash
# Development instance
sudo systemctl edit tft-tracker-deploy@dev
# Add: Environment=BRANCH=development

# Staging instance
sudo systemctl edit tft-tracker-deploy@staging
# Add: Environment=BRANCH=staging
```

### Integration with CI/CD

The auto-deployment system works well with GitHub Actions:

```yaml
# .github/workflows/deploy.yml
name: Deploy
on:
  push:
    branches: [main]
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - name: Trigger Server Deployment
        run: |
          # Server will automatically detect and deploy the changes
          echo "Deployment triggered by push to main branch"
```

## Support

For issues or questions:

1. Check the monitoring dashboard: `./deploy/monitor.sh`
2. Review logs: `sudo tft-deploy logs`
3. Test manual deployment: `sudo tft-deploy deploy`
4. Check system health: `sudo tft-deploy health`

The auto-deployment system is designed to be robust and self-healing, but manual intervention may occasionally be required for complex issues.