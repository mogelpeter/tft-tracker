#!/usr/bin/env bash
# TFT Tracker — Quick VPS Install Script
# Usage: bash install.sh
# Run as a regular user with sudo access (NOT as root).

set -euo pipefail

# ===== CONFIG =====
DEFAULT_REPO_URL="https://github.com/mogelpeter/tft-tracker"
DEFAULT_BRANCH="main"
INSTALL_DIR="$HOME/tft-tracker"

# ===== COLORS =====
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
info()    { echo -e "${BLUE}[INFO]${NC}  $*"; }
ok()      { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
die()     { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# ===== GUARDS =====
[[ "$EUID" -eq 0 ]] && die "Do not run as root. Run as a regular user with sudo access."

# ===== APT LOCK =====
wait_for_apt_lock() {
    local timeout=300 elapsed=0
    # flock(1) ships with util-linux — always present on Ubuntu; non-blocking lock attempt
    while ! sudo flock -n /var/lib/dpkg/lock-frontend true 2>/dev/null; do
        [[ $elapsed -eq 0 ]] && warn "apt lock held — waiting up to ${timeout}s (unattended-upgrades?)"
        [[ $elapsed -ge $timeout ]] && die "apt lock held for >${timeout}s. Check: sudo lsof /var/lib/dpkg/lock-frontend"
        sleep 5; elapsed=$((elapsed + 5))
    done
    [[ $elapsed -gt 0 ]] && ok "apt lock released after ${elapsed}s"
}

# ===== DOCKER =====
install_docker() {
    wait_for_apt_lock
    info "Installing Docker via get.docker.com..."
    curl -fsSL https://get.docker.com | sh
    sudo usermod -aG docker "$USER"
    warn "Docker installed. You must log out and back in for group membership to take effect."
    warn "After re-login, re-run this script to continue."
    exit 0
}

check_docker() {
    if ! command -v docker &>/dev/null; then
        warn "Docker not found."
        read -rp "Install Docker now? [y/N] " yn
        [[ "$yn" =~ ^[Yy]$ ]] && install_docker
        die "Docker is required. Aborting."
    fi
    if ! docker info &>/dev/null 2>&1; then
        die "Cannot connect to Docker daemon. Are you in the 'docker' group? Try: sudo usermod -aG docker \$USER, then log out/in."
    fi
    ok "Docker $(docker --version | awk '{print $3}' | tr -d ',')"
}

# ===== GIT-SECRETS =====
install_git_secrets() {
    if command -v git-secrets &>/dev/null; then
        ok "git-secrets already installed"
        return
    fi

    info "Installing git-secrets..."
    local tmp_dir
    tmp_dir=$(mktemp -d)
    git clone --quiet https://github.com/awslabs/git-secrets.git "$tmp_dir/git-secrets"
    sudo make -C "$tmp_dir/git-secrets" install
    rm -rf "$tmp_dir"
    ok "git-secrets installed"
}

configure_git_secrets() {
    local repo_dir="$1"
    info "Configuring git-secrets hooks in repo..."
    cd "$repo_dir"

    git secrets --install -f

    # Patterns for secrets this project uses
    git secrets --add 'RIOT_API_KEY\s*=\s*[A-Za-z0-9_-]{10,}'
    git secrets --add 'DISCORD_BOT_TOKEN\s*=\s*[A-Za-z0-9._-]{50,}'

    # Allow template/empty placeholder lines
    git secrets --add --allowed 'RIOT_API_KEY=$'
    git secrets --add --allowed 'DISCORD_BOT_TOKEN=$'
    git secrets --add --allowed '\.env\.template'
    git secrets --add --allowed 'RIOT_API_KEY=<'
    git secrets --add --allowed 'DISCORD_BOT_TOKEN=<'

    ok "git-secrets configured (hooks: commit-msg, pre-commit, prepare-commit-msg)"
}

# ===== REPO CLONE =====
clone_repo() {
    if [[ -d "$INSTALL_DIR/.git" ]]; then
        warn "Repo already exists at $INSTALL_DIR — skipping clone."
        return
    fi

    local repo_url branch clone_url is_private ssh_key_path
    read -rp "Repo URL [$DEFAULT_REPO_URL]: " repo_url
    repo_url="${repo_url:-$DEFAULT_REPO_URL}"
    read -rp "Branch [$DEFAULT_BRANCH]: " branch
    branch="${branch:-$DEFAULT_BRANCH}"

    clone_url="$repo_url"
    is_private="n"
    ssh_key_path=""

    read -rp "Is this a private repository? [y/N] " is_private
    if [[ "$is_private" =~ ^[Yy]$ ]]; then
        echo
        echo "  SSH key required for private repo access."
        echo
        echo "  ── How to create an SSH key for GitHub ──────────────────────────────"
        echo "  1. Generate:    ssh-keygen -t ed25519 -C \"your@email.com\""
        echo "  2. Show pubkey: cat ~/.ssh/id_ed25519.pub"
        echo "  3. Add to GitHub: github.com → Settings → SSH and GPG keys → New SSH key"
        echo "  4. Test:        ssh -T git@github.com"
        echo "  ─────────────────────────────────────────────────────────────────────"
        echo

        local default_key="$HOME/.ssh/id_ed25519"
        read -rp "  Path to SSH private key [$default_key]: " ssh_key_path
        ssh_key_path="${ssh_key_path:-$default_key}"

        [[ ! -f "$ssh_key_path" ]] && die "SSH key not found: $ssh_key_path"
        chmod 600 "$ssh_key_path"

        # Convert HTTPS URL to SSH format: https://github.com/u/r → git@github.com:u/r.git
        clone_url=$(echo "$repo_url" | sed 's|https://github.com/|git@github.com:|')
        [[ "$clone_url" != *.git ]] && clone_url="${clone_url}.git"

        info "Testing SSH connection to GitHub..."
        local ssh_test
        ssh_test=$(ssh -i "$ssh_key_path" -o StrictHostKeyChecking=accept-new -T git@github.com 2>&1 || true)
        if echo "$ssh_test" | grep -q "successfully authenticated"; then
            ok "SSH connection verified"
        else
            warn "SSH test output: $ssh_test"
            warn "Make sure your public key is added to GitHub (Settings → SSH and GPG keys)."
            read -rp "Continue anyway? [y/N] " cont
            [[ ! "$cont" =~ ^[Yy]$ ]] && die "Aborted."
        fi

        # Persist SSH config so future git pulls use the right key
        local ssh_config="$HOME/.ssh/config"
        mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
        if ! grep -q "^Host github.com" "$ssh_config" 2>/dev/null; then
            printf '\nHost github.com\n    IdentityFile %s\n    StrictHostKeyChecking accept-new\n' \
                "$ssh_key_path" >> "$ssh_config"
            chmod 600 "$ssh_config"
            ok "SSH config updated: always use $ssh_key_path for github.com"
        fi
    fi

    info "Cloning $repo_url (branch: $branch) → $INSTALL_DIR ..."
    if [[ -n "$ssh_key_path" ]]; then
        GIT_SSH_COMMAND="ssh -i $ssh_key_path -o StrictHostKeyChecking=accept-new" \
            git clone --branch "$branch" "$clone_url" "$INSTALL_DIR"
    else
        git clone --branch "$branch" "$clone_url" "$INSTALL_DIR"
    fi

    ok "Repository cloned to $INSTALL_DIR"
}

# ===== ENV SETUP =====
setup_env() {
    cd "$INSTALL_DIR"

    if [[ -f ".env" ]]; then
        warn ".env already exists — skipping. Edit manually if needed: $INSTALL_DIR/.env"
        return
    fi

    [[ ! -f ".env.template" ]] && die ".env.template not found in $INSTALL_DIR"

    cp .env.template .env
    info "Created .env from template."

    echo
    echo "  Please enter your API credentials:"
    read -rsp "  Riot API Key: " riot_key; echo
    [[ -z "$riot_key" ]] && warn "Riot API key is empty — edit $INSTALL_DIR/.env manually."

    read -rsp "  Discord Bot Token: " discord_token; echo
    [[ -z "$discord_token" ]] && warn "Discord token is empty — edit $INSTALL_DIR/.env manually."

    read -rp "  Your Discord user ID (bot owner, optional): " owner_id

    # Replace values in .env (handle both empty= and key=<placeholder> formats)
    sed -i "s|^RIOT_API_KEY=.*|RIOT_API_KEY=${riot_key}|" .env
    sed -i "s|^DISCORD_BOT_TOKEN=.*|DISCORD_BOT_TOKEN=${discord_token}|" .env

    sed -i "s|^BOT_OWNER_ID=.*|BOT_OWNER_ID=${owner_id}|" .env
    chmod 600 .env

    unset riot_key discord_token
    ok ".env configured"
}

# ===== START =====
start_bot() {
    cd "$INSTALL_DIR"
    info "Building and starting TFT Tracker (this may take a few minutes)..."
    docker compose up -d --build
    ok "TFT Tracker is running!"
    echo
    echo "  Useful commands:"
    echo "    Logs:    docker compose -f $INSTALL_DIR/docker-compose.yml logs -f tft_tracker"
    echo "    Stop:    docker compose -f $INSTALL_DIR/docker-compose.yml down"
    echo "    Update:  bash $INSTALL_DIR/scripts/update.sh"
    echo "    Auto-update service: bash $INSTALL_DIR/scripts/update.sh --install-service"
}

# ===== MAIN =====
main() {
    echo "================================================"
    echo "     TFT Tracker — VPS Quick Install"
    echo "================================================"
    echo

    check_docker
    install_git_secrets
    clone_repo
    configure_git_secrets "$INSTALL_DIR"
    setup_env
    start_bot

    echo
    echo "================================================"
    ok "Installation complete!"
    echo "================================================"
}

main "$@"
