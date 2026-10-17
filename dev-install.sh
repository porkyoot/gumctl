#!/usr/bin/env bash
# dev-install.sh — Zero-sudo developer setup & live-symlink installer for gumctl
set -Eeuo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
USER_BIN_DIR="${HOME}/.local/bin"
FISH_COMP_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/fish/completions"

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "Error: Run ./dev-install.sh as your regular user (never with sudo)." >&2
    exit 1
fi

setup_dev() {
    echo "==> 1. Checking Mise & installing isolated quality-gate tools..."
    if ! command -v mise >/dev/null 2>&1; then
        echo "Error: 'mise' is required for developer tooling (sudo pacman -S mise)." >&2
        exit 1
    fi
    mise trust "$REPO_DIR"
    (cd "$REPO_DIR" && mise install)

    echo "==> 2. Installing Lefthook git hooks (pre-commit & commit-msg)..."
    (cd "$REPO_DIR" && mise exec -- lefthook install)

    echo "==> 3. Creating live symlinks in ${USER_BIN_DIR} and ${FISH_COMP_DIR}..."
    mkdir -p "$USER_BIN_DIR" "$FISH_COMP_DIR"
    ln -sfn "${REPO_DIR}/bin/gumctl" "${USER_BIN_DIR}/gumctl"
    ln -sfn "${REPO_DIR}/completions/gumctl.fish" "${FISH_COMP_DIR}/gumctl.fish"

    echo "✔ Symlinked ${USER_BIN_DIR}/gumctl -> ${REPO_DIR}/bin/gumctl"
    echo "✔ Symlinked ${FISH_COMP_DIR}/gumctl.fish -> ${REPO_DIR}/completions/gumctl.fish"
    echo "  (Edits in the repository take effect immediately without reinstalling)"

    echo "==> 4. Running pre-commit quality gates..."
    (cd "$REPO_DIR" && mise exec -- lefthook run pre-commit --all-files)
}

unlink_dev() {
    echo "==> Removing developer symlinks..."
    rm -f "${USER_BIN_DIR}/gumctl" "${FISH_COMP_DIR}/gumctl.fish"
    echo "✔ Removed ${USER_BIN_DIR}/gumctl and ${FISH_COMP_DIR}/gumctl.fish"
}

case "${1:---link}" in
    --link | --install) setup_dev ;;
    --unlink | --uninstall) unlink_dev ;;
    -h | --help)
        echo "Usage: ./dev-install.sh [--link | --unlink]"
        ;;
    *)
        echo "Unknown option: $1" >&2
        exit 1
        ;;
esac
