#!/usr/bin/env bash
# install.sh — Multi-user installer wrapper delegating to 'gumctl install'
set -Eeuo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "Error: Run ./install.sh as your regular user (never with sudo)." >&2
    echo "gumctl install automatically elevates via sudo only for system-level steps." >&2
    exit 1
fi

exec "${REPO_DIR}/bin/gumctl" install "${1:---all}"
