#!/bin/bash

# Setup script for auto-pull system
# This script helps you install and configure the auto-pull monitoring system

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_step() {
    echo -e "${BLUE}==>${NC} $1"
}

print_success() {
    echo -e "${GREEN}✓${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}⚠${NC} $1"
}

print_error() {
    echo -e "${RED}✗${NC} $1"
}

# Check if running as root
if [ "$EUID" -eq 0 ]; then
    print_error "This setup script should NOT be run as root"
    print_error "Please run as your regular user"
    exit 1
fi

print_step "Auto-Pull Setup Script"
echo "This script will help you set up automatic GitHub repository monitoring"
echo "with Docker container management."
echo

# Get user input
print_step "Configuration"

# Default values
DEFAULT_REPO_DIR="$HOME/tft-tracker"
DEFAULT_CONTAINER_NAME="tft_tracker_bot"
DEFAULT_BRANCH="main"
DEFAULT_INTERVAL="30"

read -p "Repository directory [$DEFAULT_REPO_DIR]: " REPO_DIR
REPO_DIR=${REPO_DIR:-$DEFAULT_REPO_DIR}

read -p "Docker container name [$DEFAULT_CONTAINER_NAME]: " CONTAINER_NAME
CONTAINER_NAME=${CONTAINER_NAME:-$DEFAULT_CONTAINER_NAME}

read -p "Git branch to monitor [$DEFAULT_BRANCH]: " BRANCH
BRANCH=${BRANCH:-$DEFAULT_BRANCH}

read -p "Check interval in seconds [$DEFAULT_INTERVAL]: " INTERVAL
INTERVAL=${INTERVAL:-$DEFAULT_INTERVAL}

echo
print_step "Validating configuration..."

# Check if repository exists
if [ ! -d "$REPO_DIR" ]; then
    print_error "Repository directory does not exist: $REPO_DIR"
    echo "Please clone your repository first:"
    echo "  git clone git@github.com:YOUR_USERNAME/tft-tracker.git $REPO_DIR"
    exit 1
fi

if [ ! -d "$REPO_DIR/.git" ]; then
    print_error "Directory is not a git repository: $REPO_DIR"
    exit 1
fi

print_success "Repository found and valid"

# Check dependencies
print_step "Checking dependencies..."

missing_deps=()
command -v git >/dev/null 2>&1 || missing_deps+=("git")
command -v docker >/dev/null 2>&1 || missing_deps+=("docker")

if [ ${#missing_deps[@]} -ne 0 ]; then
    print_error "Missing dependencies: ${missing_deps[*]}"
    echo "Please install them with:"
    echo "  sudo apt update"
    echo "  sudo apt install git docker.io"
    exit 1
fi

print_success "Dependencies found"

# Check docker group membership
if ! groups | grep -q docker; then
    print_warning "User $(whoami) is not in the docker group"
    echo "You need to add your user to the docker group:"
    echo "  sudo usermod -aG docker $(whoami)"
    echo "  newgrp docker  # or logout and login again"
    echo
    read -p "Have you already added yourself to the docker group? (y/n): " DOCKER_GROUP
    if [[ ! "$DOCKER_GROUP" =~ ^[Yy]$ ]]; then
        print_error "Please add yourself to the docker group first"
        exit 1
    fi
fi

# Test docker access
if ! docker ps >/dev/null 2>&1; then
    print_error "Cannot access Docker. Make sure Docker is running and you're in the docker group"
    exit 1
fi

print_success "Docker access confirmed"

# Test SSH key
print_step "Testing Git SSH connection..."
cd "$REPO_DIR"
if git ls-remote --exit-code origin >/dev/null 2>&1; then
    print_success "Git SSH connection working"
else
    print_error "Cannot connect to GitHub via SSH"
    echo "Make sure your SSH key is added to your GitHub account:"
    echo "  ssh-keygen -t ed25519 -C \"your_email@example.com\""
    echo "  ssh-add ~/.ssh/id_ed25519"
    echo "  cat ~/.ssh/id_ed25519.pub  # Add this to GitHub"
    exit 1
fi

# Create auto-pull script
print_step "Installing auto-pull script..."

SCRIPT_PATH="$HOME/auto-pull.sh"

# Find the auto-pull.sh script - check if we're in the deployment directory
if [ -f "./auto-pull.sh" ]; then
    SCRIPT_SOURCE="./auto-pull.sh"
elif [ -f "./deployment/auto-pull/auto-pull.sh" ]; then
    SCRIPT_SOURCE="./deployment/auto-pull/auto-pull.sh"
else
    print_error "auto-pull.sh not found in current directory or deployment/auto-pull/"
    print_error "Please run this script from the repository root or deployment/auto-pull directory"
    exit 1
fi

# Copy and customize the script
cp "$SCRIPT_SOURCE" "$SCRIPT_PATH"

# Update configuration in the script
sed -i "s|REPO_DIR=\"\$HOME/tft-tracker\"|REPO_DIR=\"$REPO_DIR\"|" "$SCRIPT_PATH"
sed -i "s|CONTAINER_NAME=\"tft_tracker_bot\"|CONTAINER_NAME=\"$CONTAINER_NAME\"|" "$SCRIPT_PATH"
sed -i "s|BRANCH_NAME=\"main\"|BRANCH_NAME=\"$BRANCH\"|" "$SCRIPT_PATH"
sed -i "s|CHECK_INTERVAL=30|CHECK_INTERVAL=$INTERVAL|" "$SCRIPT_PATH"

chmod +x "$SCRIPT_PATH"
print_success "Auto-pull script installed to $SCRIPT_PATH"

# Test the script
print_step "Testing auto-pull script..."
if "$SCRIPT_PATH" --test; then
    print_success "Auto-pull script test passed"
else
    print_error "Auto-pull script test failed"
    exit 1
fi

# Create systemd service
print_step "Setting up systemd service..."

SERVICE_FILE="$HOME/auto-pull.service"

# Find the service template
if [ -f "./auto-pull.service" ]; then
    SERVICE_SOURCE="./auto-pull.service"
elif [ -f "./deployment/auto-pull/auto-pull.service" ]; then
    SERVICE_SOURCE="./deployment/auto-pull/auto-pull.service"
else
    print_warning "auto-pull.service template not found, skipping service creation"
    SERVICE_SOURCE=""
fi

if [ -n "$SERVICE_SOURCE" ]; then
    cp "$SERVICE_SOURCE" "$SERVICE_FILE"

    # Replace placeholders with actual username
    sed -i "s/YOUR_USERNAME/$(whoami)/g" "$SERVICE_FILE"

    echo "Systemd service file created: $SERVICE_FILE"
    echo "To install it, run:"
    echo "  sudo cp $SERVICE_FILE /etc/systemd/system/auto-pull.service"
    echo "  sudo systemctl daemon-reload"
    echo "  sudo systemctl enable auto-pull"
    echo "  sudo systemctl start auto-pull"
    echo
fi

# Final instructions
print_step "Setup Complete!"
echo
print_success "Auto-pull system is ready to use"
echo
echo "Manual Usage:"
echo "  $SCRIPT_PATH              # Start monitoring (runs forever)"
echo "  $SCRIPT_PATH --check-once # Check once and exit"
echo "  $SCRIPT_PATH --status     # Show current status"
echo "  $SCRIPT_PATH --help       # Show all options"
echo
echo "Service Management (after installing systemd service):"
echo "  sudo systemctl start auto-pull    # Start the service"
echo "  sudo systemctl stop auto-pull     # Stop the service"
echo "  sudo systemctl status auto-pull   # Check status"
echo "  journalctl -u auto-pull -f        # View logs"
echo
echo "Log file: $HOME/auto-pull.log"
echo
print_warning "Remember to test the system with a small change first!"
echo "You can make a test commit to verify everything works correctly."