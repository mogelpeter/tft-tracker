#!/bin/bash

# TFT Tracker Monitoring Dashboard
# Simple monitoring script for the auto-deployment system

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

# Configuration
SERVICE_NAME="tft-tracker-deploy"
REPO_DIR="/opt/tft-tracker"
CONTAINER_NAME="tft_tracker_bot"

# Functions
print_header() {
    echo -e "${BOLD}${BLUE}$1${NC}"
    echo "=================================================="
}

print_status() {
    local status="$1"
    local message="$2"
    case $status in
        "OK")
            echo -e "${GREEN}✓${NC} $message"
            ;;
        "WARNING")
            echo -e "${YELLOW}⚠${NC} $message"
            ;;
        "ERROR")
            echo -e "${RED}✗${NC} $message"
            ;;
        "INFO")
            echo -e "${CYAN}ℹ${NC} $message"
            ;;
    esac
}

check_service_status() {
    print_header "Auto-Deployment Service Status"

    if systemctl is-active --quiet "$SERVICE_NAME"; then
        print_status "OK" "Service is running"

        # Get service uptime
        local uptime=$(systemctl show "$SERVICE_NAME" --property=ActiveEnterTimestamp --value)
        print_status "INFO" "Started: $uptime"

        # Check if service has any recent failures
        local failed_count=$(systemctl show "$SERVICE_NAME" --property=NRestarts --value)
        if [[ "$failed_count" -gt 0 ]]; then
            print_status "WARNING" "Service has restarted $failed_count times"
        fi
    else
        print_status "ERROR" "Service is not running"

        # Show last failure reason
        local last_status=$(systemctl show "$SERVICE_NAME" --property=Result --value)
        if [[ "$last_status" != "success" ]]; then
            print_status "ERROR" "Last exit status: $last_status"
        fi
    fi

    echo
}

check_docker_status() {
    print_header "Docker Container Status"

    if docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | grep -q "$CONTAINER_NAME"; then
        print_status "OK" "Container is running"

        # Show container details
        docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | grep "$CONTAINER_NAME" | while read line; do
            print_status "INFO" "$line"
        done

        # Check container health
        local health=$(docker inspect "$CONTAINER_NAME" --format='{{.State.Health.Status}}' 2>/dev/null || echo "none")
        if [[ "$health" != "none" ]]; then
            if [[ "$health" == "healthy" ]]; then
                print_status "OK" "Container health: $health"
            else
                print_status "WARNING" "Container health: $health"
            fi
        fi
    else
        print_status "ERROR" "Container is not running"

        # Check if container exists but is stopped
        if docker ps -a --format "{{.Names}}" | grep -q "$CONTAINER_NAME"; then
            local status=$(docker ps -a --format "{{.Names}}\t{{.Status}}" | grep "$CONTAINER_NAME")
            print_status "ERROR" "$status"
        fi
    fi

    echo
}

check_repository_status() {
    print_header "Repository Status"

    if [[ -d "$REPO_DIR" ]]; then
        cd "$REPO_DIR"

        # Check git status
        if git status &>/dev/null; then
            print_status "OK" "Repository is accessible"

            # Current branch and commit
            local branch=$(git branch --show-current)
            local commit=$(git rev-parse --short HEAD)
            local commit_msg=$(git log -1 --pretty=format:"%s" | head -c 50)

            print_status "INFO" "Branch: $branch"
            print_status "INFO" "Commit: $commit - $commit_msg"

            # Check for uncommitted changes
            if ! git diff --quiet; then
                print_status "WARNING" "Repository has uncommitted changes"
            fi

            # Check remote connectivity
            if git fetch --dry-run origin &>/dev/null; then
                print_status "OK" "Remote repository is accessible"

                # Check for pending updates
                local current_commit=$(git rev-parse HEAD)
                local remote_commit=$(git rev-parse origin/$(git branch --show-current))

                if [[ "$current_commit" != "$remote_commit" ]]; then
                    print_status "INFO" "Updates available in remote repository"
                else
                    print_status "OK" "Repository is up to date"
                fi
            else
                print_status "ERROR" "Cannot connect to remote repository"
            fi
        else
            print_status "ERROR" "Repository is not a valid git repository"
        fi
    else
        print_status "ERROR" "Repository directory not found: $REPO_DIR"
    fi

    echo
}

check_logs() {
    print_header "Recent Log Activity"

    # Service logs
    echo -e "${BOLD}Service Logs (last 10 lines):${NC}"
    journalctl -u "$SERVICE_NAME" --no-pager -n 10 --output=short-precise | sed 's/^/  /'
    echo

    # Container logs
    echo -e "${BOLD}Container Logs (last 10 lines):${NC}"
    if docker ps --format "{{.Names}}" | grep -q "$CONTAINER_NAME"; then
        docker logs "$CONTAINER_NAME" --tail 10 2>/dev/null | sed 's/^/  /' || print_status "WARNING" "Could not retrieve container logs"
    else
        print_status "INFO" "Container is not running"
    fi
    echo
}

check_system_resources() {
    print_header "System Resources"

    # Memory usage
    local memory_info=$(free -h | grep "Mem:")
    local memory_used=$(echo $memory_info | awk '{print $3}')
    local memory_total=$(echo $memory_info | awk '{print $2}')
    print_status "INFO" "Memory: $memory_used / $memory_total"

    # Disk usage
    local disk_usage=$(df -h "$REPO_DIR" | tail -1)
    local disk_used=$(echo $disk_usage | awk '{print $5}')
    local disk_mount=$(echo $disk_usage | awk '{print $6}')

    if [[ "${disk_used%?}" -gt 80 ]]; then
        print_status "WARNING" "Disk usage: $disk_used ($disk_mount)"
    else
        print_status "OK" "Disk usage: $disk_used ($disk_mount)"
    fi

    # Docker disk usage
    if command -v docker &> /dev/null; then
        local docker_images=$(docker images --format "table {{.Repository}}\t{{.Tag}}\t{{.Size}}" | grep -c "tft" || echo "0")
        print_status "INFO" "Docker images: $docker_images TFT-related images"
    fi

    echo
}

show_management_commands() {
    print_header "Management Commands"

    echo -e "${BOLD}Available commands:${NC}"
    echo "  tft-deploy start    - Start the deployment service"
    echo "  tft-deploy stop     - Stop the deployment service"
    echo "  tft-deploy restart  - Restart the deployment service"
    echo "  tft-deploy status   - Show detailed service status"
    echo "  tft-deploy logs     - Show live service logs"
    echo "  tft-deploy deploy   - Force immediate deployment"
    echo "  tft-deploy check    - Check for updates once"
    echo "  tft-deploy health   - Show container health"
    echo
    echo -e "${BOLD}Direct monitoring:${NC}"
    echo "  systemctl status $SERVICE_NAME"
    echo "  journalctl -u $SERVICE_NAME -f"
    echo "  docker logs $CONTAINER_NAME -f"
    echo
}

main() {
    clear
    echo -e "${BOLD}${CYAN}"
    echo "╔════════════════════════════════════════════════════════════╗"
    echo "║                TFT Tracker Monitoring Dashboard            ║"
    echo "╚════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
    echo "Last updated: $(date '+%Y-%m-%d %H:%M:%S')"
    echo

    check_service_status
    check_docker_status
    check_repository_status
    check_system_resources
    check_logs
    show_management_commands

    # If running in watch mode
    if [[ "${1:-}" == "--watch" ]]; then
        echo -e "${YELLOW}Refreshing in 30 seconds... (Press Ctrl+C to exit)${NC}"
        sleep 30
        exec "$0" --watch
    fi
}

# Handle watch mode
if [[ "${1:-}" == "--watch" ]]; then
    while true; do
        main --watch
    done
else
    main "$@"
fi