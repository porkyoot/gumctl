#!/usr/bin/env bash
# lib/core.sh — Multi-user isolation, XDG state, config loading, and privilege helpers
set -euo pipefail

export GUMCTL_VERSION="1.1.0"

# Multi-user guard: gumctl must ALWAYS run as the invoking regular user so that
# Chezmoi, Mise, Topgrade user hooks, and XDG state stay isolated per user.
ensure_non_root() {
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        echo "Error: Do not run gumctl as root or with sudo directly." >&2
        echo "gumctl runs under your user account to keep Chezmoi, Mise, and XDG state" >&2
        echo "strictly isolated per user, and automatically prompts via sudo only when" >&2
        echo "executing system-level operations (Snapper, pacman, pacdiff, lostfiles)." >&2
        exit 1
    fi
}

# Auto-detect an installed diff/merge program when DIFFPROG is not set
detect_diffprog() {
    if [[ -n "${DIFFPROG:-}" ]]; then
        printf '%s\n' "$DIFFPROG"
    elif command -v nvim >/dev/null 2>&1; then
        printf 'nvim -d\n'
    elif command -v vim >/dev/null 2>&1; then
        printf 'vim -d\n'
    elif command -v meld >/dev/null 2>&1; then
        printf 'meld\n'
    else
        printf 'diff -u\n'
    fi
}

# Initialize per-user XDG directories (mode 0700 for strict multi-user privacy)
init_user_env() {
    export GUMCTL_USER_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/gumctl"
    export GUMCTL_USER_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/gumctl"
    export GUMCTL_LOG_FILE="${GUMCTL_USER_STATE_DIR}/gumctl.log"

    mkdir -p "$GUMCTL_USER_CONFIG_DIR" "$GUMCTL_USER_STATE_DIR"
    chmod 0700 "$GUMCTL_USER_CONFIG_DIR" "$GUMCTL_USER_STATE_DIR"

    # Defaults before sourcing configs
    export GUMCTL_SNAPPER_CONFIG="root"
    export GUMCTL_SNAPPER_HOME_CONFIG=""
    export GUMCTL_DIFFPROG
    GUMCTL_DIFFPROG="$(detect_diffprog)"
    export GUMCTL_MANIFEST_SUBDIR="manifests"
    # Disable Topgrade's built-in config_update (pacdiff) step so gumctl can guard
    # CachyOS mirrorlists, pacman.conf, and resolv.conf before running pacdiff.
    export GUMCTL_TOPGRADE_FLAGS="--disable config_update"

    # 1. Load system-wide config if present (or local repo fallback)
    if [[ -f "/etc/gumctl/gumctl.conf" ]]; then
        # shellcheck source=/dev/null
        source "/etc/gumctl/gumctl.conf"
    elif [[ -n "${GUMCTL_SHARE_DIR:-}" && -f "${GUMCTL_SHARE_DIR}/etc/gumctl.conf" ]]; then
        # shellcheck source=/dev/null
        source "${GUMCTL_SHARE_DIR}/etc/gumctl.conf"
    fi

    # 2. Load per-user override config if present
    local user_conf="${GUMCTL_USER_CONFIG_DIR}/gumctl.conf"
    if [[ ! -f "$user_conf" ]]; then
        cat >"$user_conf" <<'EOF'
# ~/.config/gumctl/gumctl.conf
# Per-user overrides for gumctl (overrides /etc/gumctl/gumctl.conf)

# GUMCTL_DIFFPROG="vim -d"
# GUMCTL_MANIFEST_SUBDIR="manifests"
# GUMCTL_TOPGRADE_FLAGS="--disable config_update"
EOF
    fi
    # shellcheck source=/dev/null
    source "$user_conf"

    # Ensure GUMCTL_DIFFPROG falls back to an actually installed binary if set to a missing tool
    local diff_bin="${GUMCTL_DIFFPROG%% *}"
    if ! command -v "$diff_bin" >/dev/null 2>&1; then
        GUMCTL_DIFFPROG="$(detect_diffprog)"
    fi
}

log_action() {
    local msg="$*"
    local ts
    ts="$(date --iso-8601=seconds 2>/dev/null || date '+%Y-%m-%dT%H:%M:%S')"
    printf '[%s] [user:%s] %s\n' "$ts" "${USER:-unknown}" "$msg" >>"$GUMCTL_LOG_FILE"
}

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

require_cmd() {
    local cmd="$1"
    local pkg="${2:-$1}"
    if ! has_cmd "$cmd"; then
        ui_err "Missing required command: '$cmd' (package: $pkg)"
        return 1
    fi
    return 0
}

# Elevate strictly for a single system-level command
as_root() {
    log_action "ELEVATE: sudo $*"
    sudo "$@"
}
