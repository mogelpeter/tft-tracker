#!/bin/bash

# TFT Tracker Auto-Deployment Script
# This script monitors GitHub for new commits and automatically deploys updates

set -euo pipefail  # Exit on any error, undefined variable, or pipe failure

# =============================================================================
# CONFIGURATION
# =============================================================================

# Repository configuration
REPO_DIR="/opt/tft-tracker"
REPO_URL="git@github.com:mogelpeter/tft-tracker.git"  # SSH URL for authentication-free pulls
BRANCH="main"

# Docker configuration
CONTAINER_NAME="tft_tracker_bot"
COMPOSE_FILE="docker-compose.yml"

# Logging configuration
LOG_DIR="/var/log/tft-tracker"
LOG_FILE="$LOG_DIR/auto-deploy.log"
MAX_LOG_SIZE="10M"

# Notification configuration (optional)
WEBHOOK_URL=""  # Discord webhook URL for notifications (optional)
NOTIFICATION_ENABLED=false

# Health check configuration
HEALTH_CHECK_TIMEOUT=60  # seconds to wait for health check
HEALTH_CHECK_RETRIES=5

# =============================================================================
# FUNCTIONS
# =============================================================================

# Logging functions
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

log_error() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR: $1" | tee -a "$LOG_FILE" >&2
}

log_info() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] INFO: $1" | tee -a "$LOG_FILE"
}

log_success() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] SUCCESS: $1" | tee -a "$LOG_FILE"
}

# Setup logging
setup_logging() {
    mkdir -p "$LOG_DIR"
    touch "$LOG_FILE"

    # Rotate log if it's too large
    if [[ -f "$LOG_FILE" ]] && [[ $(stat -f%z "$LOG_FILE" 2>/dev/null || stat -c%s "$LOG_FILE" 2>/dev/null || echo 0) -gt 10485760 ]]; then
        mv "$LOG_FILE" "$LOG_FILE.old"
        touch "$LOG_FILE"
        log_info "Rotated log file"
    fi
}

# Send notification (Discord webhook)
send_notification() {
    local message="$1"
    local color="${2:-3447003}"  # Default blue color

    if [[ "$NOTIFICATION_ENABLED" == "true" ]] && [[ -n "$WEBHOOK_URL" ]]; then
        curl -H "Content-Type: application/json" \
             -X POST \
             -d "{\"embeds\": [{\"title\": \"TFT Tracker Deployment\", \"description\": \"$message\", \"color\": $color, \"timestamp\": \"$(date -u +%Y-%m-%dT%H:%M:%S.000Z)\"}]}" \
             "$WEBHOOK_URL" \
             --silent --output /dev/null || log_error "Failed to send notification"
    fi
}

# Check if script is running as root or with sudo
check_permissions() {
    if [[ $EUID -ne 0 ]] && ! groups | grep -q docker; then
        log_error "This script requires root privileges or docker group membership"
        exit 1
    fi
}

# Detect which Docker Compose command to use
get_docker_compose_cmd() {
    if command -v docker &> /dev/null && docker compose version &> /dev/null; then
        echo "docker compose"
    elif command -v docker-compose &> /dev/null; then
        echo "docker-compose"
    else
        return 1
    fi
}

# Check if required commands are available
check_dependencies() {
    local missing_deps=()

    for cmd in git docker curl; do
        if ! command -v "$cmd" &> /dev/null; then
            missing_deps+=("$cmd")
        fi
    done

    # Check for Docker Compose
    if ! get_docker_compose_cmd &> /dev/null; then
        missing_deps+=("docker-compose or docker compose")
    fi

    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        log_error "Missing required dependencies: ${missing_deps[*]}"
        exit 1
    fi
}

# Initialize repository if it doesn't exist
init_repository() {
    if [[ ! -d "$REPO_DIR" ]]; then
        log_info "Repository directory doesn't exist. Cloning..."

        # Test SSH connection first
        if ! ssh -T git@github.com -o StrictHostKeyChecking=no -o ConnectTimeout=10 2>&1 | grep -q "successfully authenticated"; then
            log_error "SSH key authentication to GitHub failed"
            log_error "Please ensure your SSH key is added to GitHub and the SSH agent is running"
            log_info "SSH key setup instructions:"
            log_info "1. Generate SSH key: ssh-keygen -t ed25519 -C \"your_email@example.com\""
            log_info "2. Add to SSH agent: ssh-add ~/.ssh/id_ed25519"
            log_info "3. Add public key to GitHub: https://github.com/settings/keys"
            log_info "4. Test connection: ssh -T git@github.com"
            exit 1
        fi

        git clone "$REPO_URL" "$REPO_DIR" || {
            log_error "Failed to clone repository"
            log_error "If authentication failed, check your SSH key setup"
            exit 1
        }
        cd "$REPO_DIR"
        git checkout "$BRANCH"
        log_success "Repository cloned successfully"
    fi
}

# Check for new commits
check_for_updates() {
    cd "$REPO_DIR"

    # Fetch latest changes
    git fetch origin "$BRANCH" &>/dev/null || {
        log_error "Failed to fetch from origin"
        return 1
    }

    # Get current and remote commit hashes
    local current_commit=$(git rev-parse HEAD)
    local remote_commit=$(git rev-parse "origin/$BRANCH")

    if [[ "$current_commit" != "$remote_commit" ]]; then
        log_info "New commits detected"
        log_info "Current: $current_commit"
        log_info "Remote:  $remote_commit"
        return 0
    else
        return 1
    fi
}

# Get commit information
get_commit_info() {
    cd "$REPO_DIR"
    local commit_hash=$(git rev-parse origin/$BRANCH)
    local commit_message=$(git log -1 --pretty=format:"%s" origin/$BRANCH)
    local commit_author=$(git log -1 --pretty=format:"%an" origin/$BRANCH)
    local commit_time=$(git log -1 --pretty=format:"%ci" origin/$BRANCH)

    echo "Hash: $commit_hash"
    echo "Message: $commit_message"
    echo "Author: $commit_author"
    echo "Time: $commit_time"
}

# Stop Docker containers
stop_containers() {
    cd "$REPO_DIR"

    log_info "Stopping Docker containers..."

    local compose_cmd=$(get_docker_compose_cmd)
    if $compose_cmd -f "$COMPOSE_FILE" ps | grep -q "Up"; then
        $compose_cmd -f "$COMPOSE_FILE" down --timeout 30 || {
            log_error "Failed to stop containers gracefully, forcing stop..."
            $compose_cmd -f "$COMPOSE_FILE" kill
            $compose_cmd -f "$COMPOSE_FILE" down
        }
        log_success "Containers stopped successfully"
    else
        log_info "Containers are already stopped"
    fi
}

# Pull latest changes
pull_changes() {
    cd "$REPO_DIR"

    log_info "Pulling latest changes..."

    # Stash any local changes
    if ! git diff --quiet; then
        log_info "Stashing local changes..."
        git stash push -m "Auto-stash before deployment $(date)"
    fi

    # Pull latest changes
    git pull origin "$BRANCH" || {
        log_error "Failed to pull latest changes"
        return 1
    }

    log_success "Latest changes pulled successfully"
}

# Build and start containers
start_containers() {
    cd "$REPO_DIR"

    log_info "Building and starting Docker containers..."

    # Build and start containers
    local compose_cmd=$(get_docker_compose_cmd)
    $compose_cmd -f "$COMPOSE_FILE" up -d --build || {
        log_error "Failed to start containers"
        return 1
    }

    log_success "Containers started successfully"
}

# Health check
perform_health_check() {
    log_info "Performing health check..."

    local retry_count=0
    while [[ $retry_count -lt $HEALTH_CHECK_RETRIES ]]; do
        if docker ps | grep -q "$CONTAINER_NAME.*Up"; then
            # Check if the bot is responding (you can customize this check)
            if docker logs "$CONTAINER_NAME" --tail 10 2>/dev/null | grep -q "System ready\|Application started\|ready to track"; then
                log_success "Health check passed"
                return 0
            fi
        fi

        retry_count=$((retry_count + 1))
        log_info "Health check attempt $retry_count/$HEALTH_CHECK_RETRIES failed, retrying in 10 seconds..."
        sleep 10
    done

    log_error "Health check failed after $HEALTH_CHECK_RETRIES attempts"
    return 1
}

# Rollback deployment
rollback_deployment() {
    log_error "Rolling back deployment..."

    cd "$REPO_DIR"

    # Get previous commit
    local previous_commit=$(git rev-parse HEAD~1)

    # Reset to previous commit
    git reset --hard "$previous_commit" || {
        log_error "Failed to reset to previous commit"
        return 1
    }

    # Restart containers with previous version
    stop_containers
    start_containers

    if perform_health_check; then
        log_success "Rollback completed successfully"
        send_notification "Deployment rolled back successfully to previous version" 16711680  # Red color
    else
        log_error "Rollback failed - manual intervention required"
        send_notification "CRITICAL: Rollback failed - manual intervention required" 16711680
    fi
}

# Main deployment function
deploy_update() {
    local commit_info=$(get_commit_info)

    log_info "Starting deployment process..."
    log_info "Commit information:"
    echo "$commit_info" | while read line; do log_info "$line"; done

    send_notification "Starting deployment...\n$commit_info"

    # Stop containers
    if ! stop_containers; then
        log_error "Failed to stop containers"
        send_notification "Deployment failed: Could not stop containers" 16711680
        return 1
    fi

    # Pull changes
    if ! pull_changes; then
        log_error "Failed to pull changes"
        send_notification "Deployment failed: Could not pull changes" 16711680
        start_containers  # Try to restart with old version
        return 1
    fi

    # Start containers
    if ! start_containers; then
        log_error "Failed to start containers"
        send_notification "Deployment failed: Could not start containers" 16711680
        rollback_deployment
        return 1
    fi

    # Health check
    if ! perform_health_check; then
        log_error "Health check failed"
        send_notification "Deployment failed: Health check failed" 16711680
        rollback_deployment
        return 1
    fi

    log_success "Deployment completed successfully"
    send_notification "Deployment completed successfully! 🚀\n$commit_info" 65280  # Green color
}

# Cleanup function
cleanup() {
    log_info "Cleaning up Docker resources..."

    # Remove unused images
    docker image prune -f &>/dev/null || true

    # Remove unused volumes (be careful with this)
    # docker volume prune -f &>/dev/null || true

    log_info "Cleanup completed"
}

# Signal handlers
handle_sigterm() {
    log_info "Received SIGTERM, shutting down gracefully..."
    exit 0
}

handle_sigint() {
    log_info "Received SIGINT, shutting down gracefully..."
    exit 0
}

# Main monitoring loop
monitor_and_deploy() {
    log_info "Starting auto-deployment monitoring..."
    log_info "Repository: $REPO_URL"
    log_info "Branch: $BRANCH"
    log_info "Check interval: ${CHECK_INTERVAL:-300} seconds"

    while true; do
        if check_for_updates; then
            if deploy_update; then
                cleanup
            fi
        else
            log_info "No updates found"
        fi

        # Wait before next check
        sleep "${CHECK_INTERVAL:-300}"  # Default 5 minutes
    done
}

# =============================================================================
# MAIN SCRIPT
# =============================================================================

# Set signal handlers
trap handle_sigterm SIGTERM
trap handle_sigint SIGINT

# Setup SSH agent for the service
setup_ssh_agent() {
    if [[ -z "${SSH_AUTH_SOCK:-}" ]]; then
        log_info "Setting up SSH agent..."
        eval "$(ssh-agent -s)" > /dev/null

        # Add SSH keys if they exist
        for key in ~/.ssh/id_rsa ~/.ssh/id_ed25519 ~/.ssh/id_ecdsa; do
            if [[ -f "$key" ]]; then
                ssh-add "$key" 2>/dev/null || log_warning "Failed to add SSH key: $key"
            fi
        done

        log_info "SSH agent configured"
    fi
}

# Main execution
main() {
    setup_logging
    log_info "TFT Tracker Auto-Deployment Script Starting..."

    check_permissions
    check_dependencies
    setup_ssh_agent
    init_repository

    # If running with --once flag, check and deploy once then exit
    if [[ "${1:-}" == "--once" ]]; then
        log_info "Running single deployment check..."
        if check_for_updates; then
            deploy_update
            cleanup
        else
            log_info "No updates found"
        fi
        exit 0
    fi

    # If running with --deploy flag, force deployment
    if [[ "${1:-}" == "--deploy" ]]; then
        log_info "Forcing deployment..."
        deploy_update
        cleanup
        exit 0
    fi

    # Start monitoring loop
    monitor_and_deploy
}

# Run main function with all arguments
main "$@"