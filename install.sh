#!/usr/bin/env bash
# install.sh — Robust, idempotent multi-user installer for gumctl
set -Eeuo pipefail

PREFIX="${PREFIX:-/usr/local}"
SYSCONFDIR="${SYSCONFDIR:-/etc/gumctl}"
DESTDIR="${DESTDIR:-}"

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"

BIN_DEST="${DESTDIR}${PREFIX}/bin"
SHARE_DEST="${DESTDIR}${PREFIX}/share/gumctl"
CONF_DEST="${DESTDIR}${SYSCONFDIR}"

need_sudo() {
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        sudo "$@"
    else
        "$@"
    fi
}

install_deps() {
    echo "==> Installing official CachyOS / Arch dependencies via pacman..."
    need_sudo pacman -S --needed \
        gum \
        snapper \
        topgrade \
        pacman-contrib \
        chezmoi \
        mise \
        lostfiles

    if command -v paru >/dev/null 2>&1; then
        echo "==> Optional: To install lazy-snapper TUI from AUR, run: paru -S lazy-snapper"
    elif command -v yay >/dev/null 2>&1; then
        echo "==> Optional: To install lazy-snapper TUI from AUR, run: yay -S lazy-snapper"
    fi
}

install_system() {
    echo "==> Installing gumctl system-wide to ${PREFIX} (multi-user ready)..."

    need_sudo install -d -m 0755 "$BIN_DEST"
    need_sudo install -d -m 0755 "${SHARE_DEST}/lib"
    need_sudo install -d -m 0755 "${SHARE_DEST}/modules"
    need_sudo install -d -m 0755 "${SHARE_DEST}/etc"
    need_sudo install -d -m 0755 "$CONF_DEST"

    # Install executable
    need_sudo install -m 0755 "${REPO_DIR}/bin/gumctl" "${BIN_DEST}/gumctl"

    # Install libraries and modules (world-readable 0644 so all workstation users can source them)
    for libf in "${REPO_DIR}"/lib/*.sh; do
        need_sudo install -m 0644 "$libf" "${SHARE_DEST}/lib/$(basename "$libf")"
    done

    for mod in "${REPO_DIR}"/modules/*.sh; do
        need_sudo install -m 0644 "$mod" "${SHARE_DEST}/modules/$(basename "$mod")"
    done

    need_sudo install -m 0644 "${REPO_DIR}/etc/gumctl.conf" "${SHARE_DEST}/etc/gumctl.conf"

    if [[ -f "${REPO_DIR}/completions/gumctl.fish" ]]; then
        need_sudo install -d -m 0755 "${DESTDIR}${PREFIX}/share/fish/vendor_completions.d"
        need_sudo install -m 0644 "${REPO_DIR}/completions/gumctl.fish" \
            "${DESTDIR}${PREFIX}/share/fish/vendor_completions.d/gumctl.fish"
    fi

    # Preserve existing /etc/gumctl/gumctl.conf if customized
    if [[ ! -f "${CONF_DEST}/gumctl.conf" ]]; then
        need_sudo install -m 0644 "${REPO_DIR}/etc/gumctl.conf" "${CONF_DEST}/gumctl.conf"
        echo "==> Installed default system config: ${CONF_DEST}/gumctl.conf"
    elif ! cmp -s "${REPO_DIR}/etc/gumctl.conf" "${CONF_DEST}/gumctl.conf"; then
        need_sudo install -m 0644 "${REPO_DIR}/etc/gumctl.conf" "${CONF_DEST}/gumctl.conf.new"
        echo "==> Existing ${CONF_DEST}/gumctl.conf preserved (new template written to gumctl.conf.new)"
    fi

    echo "✔ gumctl installed to ${BIN_DEST}/gumctl"
    echo "  Any user on this machine can now run 'gumctl' with isolated ~/.config/gumctl state."
}

setup_btrfs() {
    "${REPO_DIR}/bin/gumctl" setup-btrfs
}

uninstall_system() {
    echo "==> Removing gumctl from ${PREFIX}..."
    need_sudo rm -f "${BIN_DEST}/gumctl"
    need_sudo rm -f "${DESTDIR}${PREFIX}/share/fish/vendor_completions.d/gumctl.fish"
    need_sudo rm -rf "$SHARE_DEST"
    echo "✔ Removed ${BIN_DEST}/gumctl and ${SHARE_DEST}"
    echo "  (Preserved ${CONF_DEST}/gumctl.conf and per-user ~/.config/gumctl directories)"
}

usage() {
    cat <<EOF
Usage: ./install.sh [OPTION]

Options:
  --install     Install gumctl system-wide to /usr/local and /etc/gumctl (default)
  --btrfs       Provision top-level /@snapshots (/.snapshots) & /@docker (/var/lib/docker) + /etc/fstab
  --deps        Install required packages via pacman (gum, snapper, topgrade, chezmoi, mise, lostfiles, pacman-contrib)
  --all         Install dependencies (--deps), provision Btrfs subvolumes (--btrfs), and install gumctl (--install)
  --uninstall   Remove gumctl from /usr/local
  --help        Show this help
EOF
}

case "${1:---install}" in
    --install) install_system ;;
    --btrfs) setup_btrfs ;;
    --deps) install_deps ;;
    --all) install_deps && setup_btrfs && install_system ;;
    --uninstall) uninstall_system ;;
    -h | --help) usage ;;
    *)
        echo "Unknown option: $1" >&2
        usage >&2
        exit 1
        ;;
esac
