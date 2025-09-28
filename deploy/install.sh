#!/bin/bash

# TFT Tracker Auto-Deployment Installation Script
# This script sets up the auto-deployment system on your Linux server

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
REPO_URL="git@github.com:mogelpeter/tft-tracker.git"  # SSH URL for authentication-free pulls
REPO_DIR="/opt/tft-tracker"
SERVICE_NAME="tft-tracker-deploy"

# Functions
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)"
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

check_ssh_access() {
    print_info "Checking SSH access to GitHub..."

    # Get the actual user who ran sudo (not root)
    local actual_user="${SUDO_USER:-$USER}"
    local user_home

    if [[ "$actual_user" != "root" ]]; then
        user_home=$(eval echo "~$actual_user")
        print_info "Checking SSH access for user: $actual_user"

        # Check if SSH keys exist first
        local ssh_key_found=""
        for key_type in id_ed25519 id_rsa id_ecdsa; do
            if [[ -f "$user_home/.ssh/$key_type" ]]; then
                ssh_key_found="$user_home/.ssh/$key_type"
                print_info "Found SSH key: $ssh_key_found"
                break
            fi
        done

        if [[ -z "$ssh_key_found" ]]; then
            print_error "No SSH keys found in $user_home/.ssh/"
            print_info "Available keys in directory:"
            ls -la "$user_home/.ssh/" 2>/dev/null || echo "  Directory doesn't exist or is empty"
        else
            # Test SSH connection with proper agent setup
            local ssh_test_cmd="
                eval \"\$(ssh-agent -s)\" > /dev/null 2>&1;
                ssh-add \"$ssh_key_found\" > /dev/null 2>&1;
                ssh -T git@github.com -o StrictHostKeyChecking=no -o ConnectTimeout=10 2>&1
            "

            local ssh_result
            ssh_result=$(sudo -u "$actual_user" bash -c "$ssh_test_cmd")

            if echo "$ssh_result" | grep -q "successfully authenticated"; then
                print_success "SSH key authentication to GitHub is working for user $actual_user"
                print_info "SSH key: $ssh_key_found"
                print_info "This key will be copied to /root/.ssh/ for the deployment service"
                return 0
            else
                print_warning "SSH connection failed. Debug info:"
                echo "$ssh_result" | head -5

                # Check if the key is in the correct format
                if [[ -f "$ssh_key_found.pub" ]]; then
                    print_info "Public key preview:"
                    head -c 50 "$ssh_key_found.pub" && echo "..."

                    print_info "Verify this key is added to GitHub:"
                    echo "  https://github.com/settings/keys"
                else
                    print_warning "Public key file not found: $ssh_key_found.pub"
                fi
            fi
        fi
    else
        # Running as actual root user
        if ssh -T git@github.com -o StrictHostKeyChecking=no -o ConnectTimeout=10 2>&1 | grep -q "successfully authenticated"; then
            print_success "SSH key authentication to GitHub is working"
            return 0
        fi
    fi

    print_warning "SSH key authentication to GitHub failed"

    if [[ "$actual_user" != "root" ]]; then
        print_info "Manual test commands:"
        echo "  ssh-add $ssh_key_found"
        echo "  ssh -T git@github.com"
        echo
    fi

    print_info "To set up SSH key authentication:"
    echo "1. Generate SSH key (if not exists): ssh-keygen -t ed25519 -C \"your_email@example.com\""
    echo "2. Add to SSH agent: ssh-add ~/.ssh/id_ed25519"
    echo "3. Copy public key: cat ~/.ssh/id_ed25519.pub"
    echo "4. Add to GitHub: https://github.com/settings/keys"
    echo "5. Test connection: ssh -T git@github.com"
    echo
    read -p "Do you want to continue anyway? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        exit 1
    fi
}

check_dependencies() {
    print_info "Checking dependencies..."

    local missing_deps=()

    for cmd in git docker curl systemctl ssh; do
        if ! command -v "$cmd" &> /dev/null; then
            missing_deps+=("$cmd")
        fi
    done

    # Check for Docker Compose
    if ! get_docker_compose_cmd &> /dev/null; then
        missing_deps+=("docker-compose or docker compose")
    fi

    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        print_error "Missing required dependencies: ${missing_deps[*]}"
        print_info "Please install them first:"

        if command -v apt-get &> /dev/null; then
            echo "sudo apt-get update"
            echo "sudo apt-get install -y git docker.io docker-compose curl systemd openssh-client"
        elif command -v yum &> /dev/null; then
            echo "sudo yum install -y git docker docker-compose curl systemd openssh-clients"
        elif command -v pacman &> /dev/null; then
            echo "sudo pacman -S git docker docker-compose curl systemd openssh"
        fi

        print_info "Note: Modern Docker installations include 'docker compose' as a built-in command"

        exit 1
    fi

    print_success "All dependencies are installed"
}

setup_docker() {
    print_info "Setting up Docker..."

    # Start and enable Docker service
    systemctl start docker
    systemctl enable docker

    # Add current user to docker group if not root
    if [[ -n "${SUDO_USER:-}" ]]; then
        usermod -aG docker "$SUDO_USER"
        print_info "Added $SUDO_USER to docker group (requires logout/login to take effect)"
    fi

    print_success "Docker setup completed"
}

clone_repository() {
    print_info "Setting up repository..."

    # Remove existing directory if it exists
    if [[ -d "$REPO_DIR" ]]; then
        print_warning "Repository directory already exists. Backing up..."
        mv "$REPO_DIR" "$REPO_DIR.backup.$(date +%Y%m%d_%H%M%S)"
    fi

    # Clone repository
    git clone "$REPO_URL" "$REPO_DIR" || {
        print_error "Failed to clone repository. Please check the URL: $REPO_URL"
        exit 1
    }

    cd "$REPO_DIR"

    # Make scripts executable
    chmod +x deploy/auto-deploy.sh
    chmod +x deploy/install.sh

    print_success "Repository cloned and configured"
}

copy_ssh_keys() {
    print_info "Configuring SSH keys for deployment service..."

    # Get the actual user who ran sudo
    local actual_user="${SUDO_USER:-$USER}"
    local user_home

    if [[ "$actual_user" != "root" ]]; then
        user_home=$(eval echo "~$actual_user")

        # Create root SSH directory if it doesn't exist
        mkdir -p /root/.ssh
        chmod 700 /root/.ssh

        # Copy SSH keys from user to root
        local keys_copied=false
        for key_type in id_ed25519 id_rsa id_ecdsa; do
            if [[ -f "$user_home/.ssh/$key_type" ]]; then
                print_info "Copying SSH key: $key_type"
                cp "$user_home/.ssh/$key_type"* /root/.ssh/ 2>/dev/null || true
                keys_copied=true
            fi
        done

        if [[ "$keys_copied" == "true" ]]; then
            # Set proper permissions
            chown -R root:root /root/.ssh/
            chmod 600 /root/.ssh/id_*
            chmod 644 /root/.ssh/id_*.pub 2>/dev/null || true

            # Copy SSH config if it exists
            if [[ -f "$user_home/.ssh/config" ]]; then
                cp "$user_home/.ssh/config" /root/.ssh/
                chown root:root /root/.ssh/config
                chmod 600 /root/.ssh/config
                print_info "Copied SSH config"
            fi

            # Test SSH connection as root with agent setup
            local root_ssh_test="
                eval \"\$(ssh-agent -s)\" > /dev/null 2>&1;
                for key in /root/.ssh/id_*; do
                    if [[ -f \"\$key\" ]] && [[ ! \"\$key\" =~ \\.pub$ ]]; then
                        ssh-add \"\$key\" > /dev/null 2>&1;
                    fi
                done;
                ssh -T git@github.com -o StrictHostKeyChecking=no -o ConnectTimeout=10 2>&1
            "

            local root_ssh_result
            root_ssh_result=$(bash -c "$root_ssh_test")

            if echo "$root_ssh_result" | grep -q "successfully authenticated"; then
                print_success "SSH keys successfully configured for root user"
            else
                print_warning "SSH keys copied but authentication test failed"
                print_info "Debug info:"
                echo "$root_ssh_result" | head -3
                print_info "Keys copied to /root/.ssh/:"
                ls -la /root/.ssh/id_* 2>/dev/null || echo "  No keys found"
            fi
        else
            print_warning "No SSH keys found to copy from $user_home/.ssh/"
        fi
    else
        print_info "Running as root user - SSH keys should already be available"
    fi
}

configure_script() {
    print_info "Configuring deployment script..."

    # Create log directory
    mkdir -p /var/log/tft-tracker
    chown root:docker /var/log/tft-tracker
    chmod 775 /var/log/tft-tracker

    print_success "Script configuration completed"
}

install_service() {
    print_info "Installing systemd service..."

    # Copy service file
    cp "$REPO_DIR/deploy/tft-tracker-deploy.service" "/etc/systemd/system/"

    # Reload systemd
    systemctl daemon-reload

    # Enable service
    systemctl enable "$SERVICE_NAME"

    print_success "Systemd service installed and enabled"
}

configure_webhook() {
    echo
    print_info "Discord Webhook Configuration (Optional)"
    echo "If you want to receive deployment notifications in Discord:"
    echo "1. Create a webhook in your Discord server"
    echo "2. Edit the service environment variables:"
    echo "   sudo systemctl edit $SERVICE_NAME"
    echo "3. Add the following content:"
    echo "   [Service]"
    echo "   Environment=WEBHOOK_URL=your_discord_webhook_url_here"
    echo "   Environment=NOTIFICATION_ENABLED=true"
    echo "4. Reload and restart the service:"
    echo "   sudo systemctl daemon-reload"
    echo "   sudo systemctl restart $SERVICE_NAME"
    echo
}

create_management_script() {
    print_info "Creating management script..."

    cat > /usr/local/bin/tft-deploy << 'EOF'
#!/bin/bash

SERVICE_NAME="tft-tracker-deploy"
REPO_DIR="/opt/tft-tracker"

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

case "${1:-}" in
    "start")
        echo "Starting TFT Tracker deployment service..."
        systemctl start "$SERVICE_NAME"
        ;;
    "stop")
        echo "Stopping TFT Tracker deployment service..."
        systemctl stop "$SERVICE_NAME"
        ;;
    "restart")
        echo "Restarting TFT Tracker deployment service..."
        systemctl restart "$SERVICE_NAME"
        ;;
    "status")
        systemctl status "$SERVICE_NAME"
        ;;
    "logs")
        journalctl -u "$SERVICE_NAME" -f
        ;;
    "deploy")
        echo "Forcing immediate deployment..."
        cd "$REPO_DIR"
        sudo ./deploy/auto-deploy.sh --deploy
        ;;
    "check")
        echo "Checking for updates..."
        cd "$REPO_DIR"
        sudo ./deploy/auto-deploy.sh --once
        ;;
    "health")
        echo "Checking application health..."
        compose_cmd=$(get_docker_compose_cmd)
        $compose_cmd -f "$REPO_DIR/docker-compose.yml" ps
        ;;
    *)
        echo "TFT Tracker Deployment Manager"
        echo "Usage: $0 {start|stop|restart|status|logs|deploy|check|health}"
        echo
        echo "Commands:"
        echo "  start   - Start the auto-deployment service"
        echo "  stop    - Stop the auto-deployment service"
        echo "  restart - Restart the auto-deployment service"
        echo "  status  - Show service status"
        echo "  logs    - Show service logs (follow mode)"
        echo "  deploy  - Force immediate deployment"
        echo "  check   - Check for updates once"
        echo "  health  - Check application health"
        exit 1
        ;;
esac
EOF

    chmod +x /usr/local/bin/tft-deploy
    print_success "Management script created at /usr/local/bin/tft-deploy"
}

main() {
    echo "TFT Tracker Auto-Deployment Installation"
    echo "========================================"
    echo

    # Prompt for repository URL if not changed
    if [[ "$REPO_URL" == "https://github.com/yourusername/tft-tracker.git" ]]; then
        print_warning "Please update the REPO_URL in this script before running!"
        read -p "Enter your GitHub repository URL: " REPO_URL
        if [[ -z "$REPO_URL" ]]; then
            print_error "Repository URL is required"
            exit 1
        fi
    fi

    print_info "Repository URL: $REPO_URL"
    print_info "Installation directory: $REPO_DIR"
    echo

    # Confirm installation
    read -p "Do you want to proceed with the installation? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        print_info "Installation cancelled"
        exit 0
    fi

    # Run installation steps
    check_root
    check_dependencies
    check_ssh_access
    setup_docker
    clone_repository
    copy_ssh_keys
    configure_script
    install_service
    create_management_script
    configure_webhook

    echo
    print_success "Installation completed successfully!"
    echo
    print_info "Next steps:"
    echo "1. Update your .env file in $REPO_DIR if needed"
    echo "2. Start the service: sudo tft-deploy start"
    echo "3. Check status: sudo tft-deploy status"
    echo "4. View logs: sudo tft-deploy logs"
    echo
    print_info "The service will automatically:"
    echo "- Check for GitHub updates every 5 minutes"
    echo "- Stop containers, pull changes, and restart on updates"
    echo "- Perform health checks after deployment"
    echo "- Rollback on failed deployments"
    echo
    print_warning "Note: If you added a user to the docker group, they need to logout and login again"
}

main "$@"