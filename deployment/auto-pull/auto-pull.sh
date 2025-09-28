#!/bin/bash

# Auto-pull script for GitHub repository with Docker container management
# This script checks for new commits, pulls changes, and rebuilds the Docker container
# Usage: ./auto-pull.sh [options]

set -e  # Exit on any error

# ===== CONFIGURATION =====
# These variables can be customized for your setup

# Repository configuration
REPO_DIR="$HOME/tft-tracker"  # Path to your git repository
REMOTE_NAME="origin"          # Git remote name
BRANCH_NAME="main"            # Branch to monitor

# Docker configuration
CONTAINER_NAME="tft_tracker_bot"     # Docker container name
COMPOSE_FILE="docker-compose.yml"   # Docker compose file name
BUILD_CONTEXT="."                    # Docker build context

# Monitoring configuration
CHECK_INTERVAL=30                    # Check interval in seconds
MAX_RETRIES=3                       # Max retries for failed operations
LOG_FILE="$HOME/auto-pull.log"     # Log file location

# ===== LOGGING FUNCTIONS =====
log() {
    local level="$1"
    shift
    local message="$*"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [$level] $message" | tee -a "$LOG_FILE"
}

log_info() { log "INFO" "$@"; }
log_warn() { log "WARN" "$@"; }
log_error() { log "ERROR" "$@"; }
log_success() { log "SUCCESS" "$@"; }

# ===== UTILITY FUNCTIONS =====
check_dependencies() {
    local missing_deps=()

    command -v git >/dev/null 2>&1 || missing_deps+=("git")
    command -v docker >/dev/null 2>&1 || missing_deps+=("docker")

    if [ ${#missing_deps[@]} -ne 0 ]; then
        log_error "Missing dependencies: ${missing_deps[*]}"
        log_error "Please install the missing dependencies and try again"
        exit 1
    fi

    # Check if user is in docker group (to avoid sudo)
    if ! groups | grep -q docker; then
        log_error "User $(whoami) is not in the docker group"
        log_error "Add user to docker group with: sudo usermod -aG docker $(whoami)"
        log_error "Then logout and login again"
        exit 1
    fi
}

check_root() {
    if [ "$EUID" -eq 0 ]; then
        log_error "This script should NOT be run as root or with sudo"
        log_error "Please run as a regular user who has docker group access"
        exit 1
    fi
}

validate_repo() {
    if [ ! -d "$REPO_DIR" ]; then
        log_error "Repository directory not found: $REPO_DIR"
        log_error "Please clone the repository first or update REPO_DIR in the script"
        exit 1
    fi

    cd "$REPO_DIR"

    if [ ! -d ".git" ]; then
        log_error "Not a git repository: $REPO_DIR"
        exit 1
    fi

    # Test SSH connection
    if ! git ls-remote --exit-code "$REMOTE_NAME" >/dev/null 2>&1; then
        log_error "Cannot connect to remote repository. Check your SSH key setup"
        exit 1
    fi
}

# ===== CORE FUNCTIONS =====
get_current_commit() {
    git rev-parse HEAD
}

get_remote_commit() {
    git ls-remote "$REMOTE_NAME" "$BRANCH_NAME" | cut -f1
}

check_for_updates() {
    log_info "Checking for updates..."

    local current_commit=$(get_current_commit)
    local remote_commit=$(get_remote_commit)

    if [ "$current_commit" != "$remote_commit" ]; then
        log_info "New commits found!"
        log_info "Current: $current_commit"
        log_info "Remote:  $remote_commit"
        return 0  # Updates available
    else
        log_info "Repository is up to date"
        return 1  # No updates
    fi
}

stop_container() {
    log_info "Stopping Docker container..."

    if docker ps --format "table {{.Names}}" | grep -q "^$CONTAINER_NAME$"; then
        if docker stop "$CONTAINER_NAME"; then
            log_success "Container stopped successfully"
        else
            log_error "Failed to stop container"
            return 1
        fi
    elif docker ps -a --format "table {{.Names}}" | grep -q "^$CONTAINER_NAME$"; then
        log_info "Container is already stopped"
    else
        log_warn "Container '$CONTAINER_NAME' not found"
    fi
}

pull_changes() {
    log_info "Pulling latest changes..."

    local old_commit=$(get_current_commit)

    if git pull "$REMOTE_NAME" "$BRANCH_NAME"; then
        local new_commit=$(get_current_commit)
        log_success "Successfully pulled changes"
        log_info "Updated from $old_commit to $new_commit"

        # Show what changed
        log_info "Changes in this update:"
        git log --oneline "$old_commit..$new_commit" | while read line; do
            log_info "  $line"
        done

        return 0
    else
        log_error "Failed to pull changes"
        return 1
    fi
}

rebuild_and_start() {
    log_info "Rebuilding and starting Docker container..."

    # Remove existing container if it exists
    if docker ps -a --format "table {{.Names}}" | grep -q "^$CONTAINER_NAME$"; then
        log_info "Removing existing container..."
        docker rm -f "$CONTAINER_NAME" 2>/dev/null || true
    fi

    # Check if docker-compose.yml exists
    if [ -f "$COMPOSE_FILE" ]; then
        log_info "Using Docker Compose..."
        if docker compose -f "$COMPOSE_FILE" up -d --build; then
            log_success "Container rebuilt and started with Docker Compose"
        else
            log_error "Failed to start container with Docker Compose"
            return 1
        fi
    else
        log_info "Using Docker build..."
        # Build new image
        if docker build -t tft-tracker "$BUILD_CONTEXT"; then
            log_success "Docker image built successfully"
        else
            log_error "Failed to build Docker image"
            return 1
        fi

        # Start new container
        if docker run -d --name "$CONTAINER_NAME" tft-tracker; then
            log_success "Container started successfully"
        else
            log_error "Failed to start container"
            return 1
        fi
    fi
}

update_deployment() {
    local attempt=1

    while [ $attempt -le $MAX_RETRIES ]; do
        log_info "Update attempt $attempt of $MAX_RETRIES"

        if stop_container && pull_changes && rebuild_and_start; then
            log_success "Deployment updated successfully!"
            return 0
        else
            log_warn "Update attempt $attempt failed"
            if [ $attempt -lt $MAX_RETRIES ]; then
                log_info "Retrying in 10 seconds..."
                sleep 10
            fi
        fi

        ((attempt++))
    done

    log_error "All update attempts failed!"
    return 1
}

# ===== MAIN MONITORING LOOP =====
monitor_repository() {
    log_info "Starting auto-pull monitor for $REPO_DIR"
    log_info "Monitoring branch: $BRANCH_NAME"
    log_info "Check interval: ${CHECK_INTERVAL}s"
    log_info "Container name: $CONTAINER_NAME"

    while true; do
        cd "$REPO_DIR"

        if check_for_updates; then
            log_info "Updates detected, starting deployment process..."

            if update_deployment; then
                log_success "Auto-pull completed successfully!"
            else
                log_error "Auto-pull failed, will retry on next check"
            fi
        fi

        log_info "Next check in ${CHECK_INTERVAL} seconds..."
        sleep "$CHECK_INTERVAL"
    done
}

# ===== COMMAND LINE INTERFACE =====
show_help() {
    cat << EOF
Auto-Pull Script for GitHub Repository with Docker Management

USAGE:
    $0 [options]

OPTIONS:
    -h, --help          Show this help message
    -c, --check-once    Check for updates once and exit
    -f, --force-update  Force update even if no changes detected
    -s, --status        Show current status
    -t, --test          Test configuration without making changes

CONFIGURATION:
    Edit the configuration section at the top of this script to customize:
    - Repository path: $REPO_DIR
    - Container name: $CONTAINER_NAME
    - Check interval: ${CHECK_INTERVAL}s
    - Branch: $BRANCH_NAME

EXAMPLES:
    $0                  # Start monitoring (runs indefinitely)
    $0 --check-once     # Check once and exit
    $0 --force-update   # Force update regardless of changes
    $0 --test          # Test configuration

LOGS:
    Logs are written to: $LOG_FILE
    View logs: tail -f $LOG_FILE

EOF
}

show_status() {
    log_info "=== AUTO-PULL STATUS ==="
    log_info "Repository: $REPO_DIR"
    log_info "Branch: $BRANCH_NAME"
    log_info "Container: $CONTAINER_NAME"

    cd "$REPO_DIR"
    local current_commit=$(get_current_commit)
    local remote_commit=$(get_remote_commit)

    log_info "Current commit: $current_commit"
    log_info "Remote commit:  $remote_commit"

    if [ "$current_commit" = "$remote_commit" ]; then
        log_success "Repository is up to date"
    else
        log_warn "Repository has pending updates"
    fi

    # Check container status
    if docker ps --format "table {{.Names}}" | grep -q "^$CONTAINER_NAME$"; then
        log_success "Container is running"
    elif docker ps -a --format "table {{.Names}}" | grep -q "^$CONTAINER_NAME$"; then
        log_warn "Container exists but is not running"
    else
        log_error "Container not found"
    fi
}

test_configuration() {
    log_info "=== TESTING CONFIGURATION ==="

    log_info "Checking dependencies..."
    check_dependencies
    log_success "Dependencies OK"

    log_info "Validating repository..."
    validate_repo
    log_success "Repository OK"

    log_info "Testing Git SSH connection..."
    cd "$REPO_DIR"
    if git ls-remote --exit-code "$REMOTE_NAME" >/dev/null 2>&1; then
        log_success "Git SSH connection OK"
    else
        log_error "Git SSH connection failed"
        return 1
    fi

    log_info "Checking Docker access..."
    if docker ps >/dev/null 2>&1; then
        log_success "Docker access OK"
    else
        log_error "Docker access failed"
        return 1
    fi

    log_success "All tests passed! Configuration is valid."
}

# ===== SIGNAL HANDLING =====
cleanup() {
    log_info "Received interrupt signal, shutting down gracefully..."
    exit 0
}

trap cleanup INT TERM

# ===== MAIN SCRIPT =====
main() {
    # Parse command line arguments
    case "${1:-}" in
        -h|--help)
            show_help
            exit 0
            ;;
        -s|--status)
            check_root
            check_dependencies
            validate_repo
            show_status
            exit 0
            ;;
        -t|--test)
            check_root
            test_configuration
            exit $?
            ;;
        -c|--check-once)
            check_root
            check_dependencies
            validate_repo
            cd "$REPO_DIR"
            if check_for_updates; then
                log_info "Updates available"
                exit 0
            else
                log_info "No updates available"
                exit 1
            fi
            ;;
        -f|--force-update)
            check_root
            check_dependencies
            validate_repo
            cd "$REPO_DIR"
            log_info "Forcing update..."
            update_deployment
            exit $?
            ;;
        "")
            # No arguments - start monitoring
            check_root
            check_dependencies
            validate_repo
            monitor_repository
            ;;
        *)
            log_error "Unknown option: $1"
            log_error "Use --help for usage information"
            exit 1
            ;;
    esac
}

# Run main function with all arguments
main "$@"