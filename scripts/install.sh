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

# ===== DOCKER =====
install_docker() {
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

    local repo_url branch clone_url
    read -rp "Repo URL [$DEFAULT_REPO_URL]: " repo_url
    repo_url="${repo_url:-$DEFAULT_REPO_URL}"
    read -rp "Branch [$DEFAULT_BRANCH]: " branch
    branch="${branch:-$DEFAULT_BRANCH}"

    clone_url="$repo_url"

    read -rp "Is this a private repository? [y/N] " is_private
    if [[ "$is_private" =~ ^[Yy]$ ]]; then
        read -rsp "GitHub Personal Access Token (PAT): " GH_TOKEN
        echo
        [[ -z "$GH_TOKEN" ]] && die "Token cannot be empty."
        # Embed token for clone only
        clone_url="${repo_url/https:\/\//https:\/\/${GH_TOKEN}@}"
    fi

    info "Cloning $repo_url (branch: $branch) → $INSTALL_DIR ..."
    git clone --branch "$branch" "$clone_url" "$INSTALL_DIR"

    # Strip token from remote — store credentials via helper instead
    if [[ "$is_private" =~ ^[Yy]$ ]]; then
        cd "$INSTALL_DIR"
        git remote set-url origin "$repo_url"
        # Store token for future pulls (git credential store)
        local cred_host
        cred_host=$(echo "$repo_url" | sed 's|https://||; s|/.*||')
        git config credential.helper store
        printf 'https://%s:x-oauth-basic@%s\n' "$GH_TOKEN" "$cred_host" >> "$HOME/.git-credentials"
        chmod 600 "$HOME/.git-credentials"
        ok "Token stored in ~/.git-credentials for future pulls"
        unset GH_TOKEN clone_url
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

    # Replace values in .env (handle both empty= and key=<placeholder> formats)
    sed -i "s|^RIOT_API_KEY=.*|RIOT_API_KEY=${riot_key}|" .env
    sed -i "s|^DISCORD_BOT_TOKEN=.*|DISCORD_BOT_TOKEN=${discord_token}|" .env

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
