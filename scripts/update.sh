#!/usr/bin/env bash
# TFT Tracker — Auto-Update & Restart Script
#
# Usage:
#   bash update.sh                  # check once, update if needed
#   bash update.sh --watch          # loop forever, check every 60s
#   bash update.sh --force          # pull and rebuild unconditionally
#   bash update.sh --status         # show current state
#   bash update.sh --install-service  # install as systemd service

set -euo pipefail

# ===== CONFIG (edit these if needed) =====
REPO_DIR="${REPO_DIR:-$HOME/tft-tracker}"
BRANCH="${BRANCH:-main}"
COMPOSE_FILE="$REPO_DIR/docker-compose.yml"
BOT_SERVICE="tft_tracker"         # service name inside docker-compose.yml
CHECK_INTERVAL="${CHECK_INTERVAL:-60}"  # seconds between checks in --watch mode
LOG_FILE="${LOG_FILE:-$HOME/tft-update.log}"
MAX_RETRIES=3
SERVICE_NAME="tft-tracker-update"

# ===== COLORS / LOGGING =====
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
_ts() { date '+%Y-%m-%d %H:%M:%S'; }
info()    { echo -e "$(_ts) ${BLUE}[INFO]${NC}  $*" | tee -a "$LOG_FILE"; }
ok()      { echo -e "$(_ts) ${GREEN}[OK]${NC}    $*" | tee -a "$LOG_FILE"; }
warn()    { echo -e "$(_ts) ${YELLOW}[WARN]${NC}  $*" | tee -a "$LOG_FILE"; }
err()     { echo -e "$(_ts) ${RED}[ERROR]${NC} $*" | tee -a "$LOG_FILE" >&2; }
die()     { err "$*"; exit 1; }

# ===== GUARDS =====
check_deps() {
    command -v git    &>/dev/null || die "git not found"
    command -v docker &>/dev/null || die "docker not found"
    docker info &>/dev/null 2>&1  || die "Cannot reach Docker daemon (check docker group membership)"
    [[ -d "$REPO_DIR/.git" ]]     || die "Not a git repo: $REPO_DIR"
    [[ -f "$COMPOSE_FILE" ]]      || die "docker-compose.yml not found: $COMPOSE_FILE"
}

# ===== GIT-SECRETS =====
run_git_secrets_scan() {
    if ! command -v git-secrets &>/dev/null; then
        return 0
    fi
    info "Running git-secrets scan on pulled changes..."
    cd "$REPO_DIR"
    if git secrets --scan; then
        ok "git-secrets scan passed"
    else
        err "git-secrets detected potential secrets in the repo — aborting update!"
        err "Review the flagged files before continuing."
        return 1
    fi
}

# ===== UPDATE LOGIC =====
current_commit() { git -C "$REPO_DIR" rev-parse HEAD; }
remote_commit()  { git -C "$REPO_DIR" ls-remote origin "$BRANCH" | cut -f1; }

has_update() {
    local local_commit remote
    local_commit=$(current_commit)
    remote=$(remote_commit)
    [[ -n "$remote" && "$local_commit" != "$remote" ]]
}

pull_changes() {
    info "Pulling latest changes from origin/$BRANCH..."
    local old
    old=$(current_commit)
    git -C "$REPO_DIR" pull --ff-only origin "$BRANCH"
    local new
    new=$(current_commit)
    if [[ "$old" != "$new" ]]; then
        info "Updated $old → $new"
        info "Changelog:"
        git -C "$REPO_DIR" log --oneline "${old}..${new}" | while IFS= read -r line; do
            info "  $line"
        done
    fi
}

rebuild_and_restart() {
    info "Rebuilding Docker image..."
    docker compose -f "$COMPOSE_FILE" build --no-cache "$BOT_SERVICE"

    info "Restarting $BOT_SERVICE..."
    docker compose -f "$COMPOSE_FILE" up -d --force-recreate "$BOT_SERVICE"
    ok "$BOT_SERVICE restarted"
}

do_update() {
    local attempt=1
    while (( attempt <= MAX_RETRIES )); do
        info "Update attempt $attempt/$MAX_RETRIES"
        if pull_changes && run_git_secrets_scan && rebuild_and_restart; then
            ok "Update complete"
            return 0
        fi
        warn "Attempt $attempt failed"
        (( attempt++ ))
        (( attempt <= MAX_RETRIES )) && { info "Retrying in 10s..."; sleep 10; }
    done
    err "All $MAX_RETRIES attempts failed"
    return 1
}

# ===== MODES =====
cmd_check_once() {
    check_deps
    if has_update; then
        info "Update available — starting deployment"
        do_update
    else
        ok "Already up to date ($(current_commit | cut -c1-8))"
    fi
}

cmd_force() {
    check_deps
    info "Force update requested"
    do_update
}

cmd_watch() {
    check_deps
    info "Watch mode started (interval: ${CHECK_INTERVAL}s, branch: $BRANCH)"
    info "Log: $LOG_FILE"
    trap 'info "Shutting down watch mode"; exit 0' INT TERM

    while true; do
        if has_update; then
            info "Update detected — deploying..."
            do_update || warn "Update failed, will retry next cycle"
        else
            info "Up to date ($(current_commit | cut -c1-8))"
        fi
        info "Next check in ${CHECK_INTERVAL}s..."
        sleep "$CHECK_INTERVAL"
    done
}

cmd_status() {
    check_deps
    local local_commit remote_commit
    local_commit=$(current_commit)
    remote_commit=$(remote_commit)

    echo "Repository : $REPO_DIR"
    echo "Branch     : $BRANCH"
    echo "Local      : ${local_commit:0:8}"
    echo "Remote     : ${remote_commit:0:8}"
    if [[ "$local_commit" == "$remote_commit" ]]; then
        ok "Up to date"
    else
        warn "Update available"
    fi

    echo
    echo "Container status:"
    docker compose -f "$COMPOSE_FILE" ps "$BOT_SERVICE" 2>/dev/null || echo "  (not running)"

    if command -v git-secrets &>/dev/null; then
        echo
        echo "git-secrets : installed"
        cd "$REPO_DIR"
        git secrets --list 2>/dev/null | head -5 || true
    else
        echo "git-secrets : not installed"
    fi
}

# ===== SYSTEMD SERVICE INSTALL =====
cmd_install_service() {
    [[ "$EUID" -eq 0 ]] && die "Run without sudo. The script will sudo only where needed."
    command -v systemctl &>/dev/null || die "systemd not found on this system"

    local script_path
    script_path="$(realpath "$0")"
    local service_file="/etc/systemd/system/${SERVICE_NAME}.service"

    info "Installing systemd service: $SERVICE_NAME"

    sudo tee "$service_file" > /dev/null <<EOF
[Unit]
Description=TFT Tracker Auto-Update
After=network-online.target docker.service
Wants=network-online.target
Requires=docker.service

[Service]
Type=simple
User=$USER
Environment=REPO_DIR=$REPO_DIR
Environment=BRANCH=$BRANCH
Environment=CHECK_INTERVAL=$CHECK_INTERVAL
Environment=LOG_FILE=$LOG_FILE
ExecStart=/usr/bin/env bash $script_path --watch
Restart=on-failure
RestartSec=30
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

    sudo systemctl daemon-reload
    sudo systemctl enable "$SERVICE_NAME"
    sudo systemctl start  "$SERVICE_NAME"

    ok "Service installed and started: $SERVICE_NAME"
    echo
    echo "  Status : sudo systemctl status $SERVICE_NAME"
    echo "  Logs   : sudo journalctl -u $SERVICE_NAME -f"
    echo "  Stop   : sudo systemctl stop $SERVICE_NAME"
    echo "  Disable: sudo systemctl disable $SERVICE_NAME"
}

# ===== HELP =====
show_help() {
    cat <<EOF
TFT Tracker — Auto-Update Script

USAGE:
  bash update.sh [option]

OPTIONS:
  (none)             Check once, update if new commits exist
  --watch            Loop forever, check every \${CHECK_INTERVAL}s (default: 60s)
  --force            Pull and rebuild unconditionally
  --status           Show local/remote commit, container state
  --install-service  Install as a systemd service (runs --watch on boot)
  --help             Show this help

ENVIRONMENT:
  REPO_DIR=$REPO_DIR
  BRANCH=$BRANCH
  CHECK_INTERVAL=$CHECK_INTERVAL  (seconds, --watch only)
  LOG_FILE=$LOG_FILE

EXAMPLES:
  REPO_DIR=/opt/tft-tracker bash update.sh --watch
  bash update.sh --install-service
EOF
}

# ===== ENTRYPOINT =====
case "${1:-}" in
    --watch)            cmd_watch ;;
    --force)            cmd_force ;;
    --status)           cmd_status ;;
    --install-service)  cmd_install_service ;;
    --help|-h)          show_help ;;
    "")                 cmd_check_once ;;
    *)                  die "Unknown option: $1  (use --help)" ;;
esac
