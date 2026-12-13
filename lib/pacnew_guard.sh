#!/usr/bin/env bash
# lib/pacnew_guard.sh — CachyOS / Arch mirrorlist & config integrity checks and Snapper recovery
set -euo pipefail

# Find the most recent gumctl pre-topgrade snapshot ID from the user log (if any)
get_last_pre_upgrade_snapshot() {
    if [[ -f "${GUMCTL_LOG_FILE:-}" ]]; then
        awk -F'id=' '/UPGRADE_PRE_SNAPSHOT:/ { val=$2 } END { if (val != "") print val }' "$GUMCTL_LOG_FILE"
    fi
}

# Print System Config & Mirror Integrity section for 'gumctl doctor'
print_config_health_doctor() {
    printf 'System Config & Mirror Integrity:\n'
    local arch_servers=0
    if [[ -f /etc/pacman.d/mirrorlist ]]; then
        arch_servers="$(grep -cE '^[[:space:]]*Server[[:space:]]*=' /etc/pacman.d/mirrorlist 2>/dev/null || true)"
    fi
    if [[ "$arch_servers" -gt 0 ]]; then
        printf '  [✔] /etc/pacman.d/mirrorlist -> %s active Server(s)\n' "$arch_servers"
    else
        printf '  [✘] /etc/pacman.d/mirrorlist -> 0 active Servers (clobbered by .pacnew! Run: gumctl recover)\n'
    fi

    if [[ -f /etc/pacman.d/cachyos-mirrorlist ]]; then
        if grep -q '^\[cachyos' /etc/pacman.conf 2>/dev/null; then
            printf '  [✔] /etc/pacman.conf         -> CachyOS repositories active\n'
        else
            printf '  [✘] /etc/pacman.conf         -> MISSING [cachyos*] repos (clobbered by .pacnew! Run: gumctl recover)\n'
        fi
    fi

    local dns_servers=0
    if [[ -f /etc/resolv.conf ]]; then
        dns_servers="$(grep -cE '^[[:space:]]*nameserver[[:space:]]+' /etc/resolv.conf 2>/dev/null || true)"
    fi
    if [[ "$dns_servers" -gt 0 ]]; then
        printf '  [✔] /etc/resolv.conf         -> %s active nameserver(s)\n' "$dns_servers"
    else
        printf '  [✘] /etc/resolv.conf         -> 0 nameservers (clobbered by .pacnew! Run: gumctl recover)\n'
    fi
}

# Verify critical CachyOS / Arch config & mirror files were not clobbered by .pacnew
check_system_config_health() {
    local broken=()

    if [[ -f /etc/pacman.d/mirrorlist ]] && ! grep -qE '^[[:space:]]*Server[[:space:]]*=' /etc/pacman.d/mirrorlist 2>/dev/null; then
        broken+=("/etc/pacman.d/mirrorlist (0 active Server lines — overwritten by .pacnew!)")
    fi

    if [[ -f /etc/pacman.d/cachyos-mirrorlist && -f /etc/pacman.conf ]] && ! grep -q '^\[cachyos' /etc/pacman.conf 2>/dev/null; then
        broken+=("/etc/pacman.conf (missing [cachyos*] repositories — overwritten by vanilla .pacnew!)")
    fi

    if [[ -f /etc/resolv.conf ]] && ! grep -qE '^[[:space:]]*nameserver[[:space:]]+' /etc/resolv.conf 2>/dev/null; then
        broken+=("/etc/resolv.conf (0 active nameserver lines — overwritten by empty .pacnew stub!)")
    fi

    [[ "${#broken[@]}" -eq 0 ]] && return 0

    ui_err "CRITICAL CONFIG / MIRROR DAMAGE DETECTED:"
    printf '  • %s\n' "${broken[@]}" | gum style --foreground "$C_RED" --margin "0 2"
    return 1
}

_resolve_recovery_snapshot() {
    local snap_id="$1"
    local cfg="$2"
    [[ -z "$snap_id" ]] && snap_id="$(get_last_pre_upgrade_snapshot)"
    if [[ -n "$snap_id" ]]; then
        ui_info "Candidate Btrfs snapshot #${snap_id} on config '${cfg}'."
        if ! has_cmd gum || ui_confirm "Restore /etc/pacman.conf, /etc/resolv.conf & mirrorlists from snapshot #${snap_id} (or auto-locate last healthy snapshot)?"; then
            printf '%s\n' "$snap_id"
            return 0
        fi
    else
        require_cmd snapper snapper || return 1
    fi
    pick_snapshot_id "$cfg" "Select snapshot to restore /etc configs & mirrors from:"
}

_recovery_root_script() {
    cat <<'ROOT_EOF'
set -Eeuo pipefail
SNAP_ID="$1"
REPO_CONF="$2"
shift 2
FILES=("$@")

is_healthy_snap() {
    local sid="$1"
    local sroot="/.snapshots/${sid}/snapshot"
    [[ -d "$sroot" ]] || return 1
    grep -qE '^[[:space:]]*Server[[:space:]]*=' "${sroot}/etc/pacman.d/mirrorlist" 2>/dev/null || return 1
    [[ -f "${sroot}/etc/pacman.d/cachyos-mirrorlist" ]] && { grep -q '^\[cachyos' "${sroot}/etc/pacman.conf" 2>/dev/null || return 1; }
    return 0
}

if ! is_healthy_snap "$SNAP_ID"; then
    for dir in $(find /.snapshots -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null | sort -rn); do
        if is_healthy_snap "$dir"; then
            echo "==> Snapshot #${SNAP_ID} did not contain healthy mirrorlists; auto-selected healthy snapshot #${dir}."
            SNAP_ID="$dir"
            break
        fi
    done
fi

SROOT="/.snapshots/${SNAP_ID}/snapshot"
[[ -d "$SROOT" ]] || { echo "Error: Snapshot directory ${SROOT} not found." >&2; exit 1; }

RESTORED=0
UNCHANGED=0
for f in "${FILES[@]}"; do
    [[ -e "${SROOT}${f}" ]] || continue
    if cmp -s "${SROOT}${f}" "$f" 2>/dev/null; then
        UNCHANGED=$((UNCHANGED + 1))
    else
        cp -a "${SROOT}${f}" "$f"
        echo "  [✔] Restored ${f} from snapshot #${SNAP_ID}"
        RESTORED=$((RESTORED + 1))
    fi
done
echo "==> Snapshot #${SNAP_ID}: ${RESTORED} file(s) restored, ${UNCHANGED} file(s) already identical."

if [[ -f /etc/resolv.conf ]] && ! grep -qE '^[[:space:]]*nameserver[[:space:]]+' /etc/resolv.conf 2>/dev/null; then
    systemctl is-active --quiet NetworkManager 2>/dev/null && { systemctl reload-or-restart NetworkManager || true; }
fi
[[ -f "$REPO_CONF" && -d /etc/gumctl ]] && install -m 0644 "$REPO_CONF" /etc/gumctl/gumctl.conf
ROOT_EOF
}

# Restore clobbered /etc/pacman.conf, /etc/resolv.conf, and /etc/pacman.d/*mirrorlist from pre-upgrade snapshot
recover_broken_mirrors_and_configs() {
    local snap_id="${1:-}"
    local cfg="${GUMCTL_SNAPPER_CONFIG:-root}"

    if [[ -z "$snap_id" ]] && check_system_config_health; then
        ui_ok "Live /etc/pacman.conf, /etc/resolv.conf, and mirrorlists are already healthy!"
        has_cmd gum && ! ui_confirm "Force-restore /etc configs from a Btrfs snapshot anyway?" && return 0
    fi

    snap_id="$(_resolve_recovery_snapshot "$snap_id" "$cfg")" || return 1

    local target_files=(
        "/etc/pacman.conf"
        "/etc/resolv.conf"
        "/etc/pacman.d/mirrorlist"
        "/etc/pacman.d/cachyos-mirrorlist"
        "/etc/pacman.d/cachyos-v3-mirrorlist"
        "/etc/pacman.d/cachyos-v4-mirrorlist"
    )

    ui_info "Checking & restoring CachyOS / Arch configs from Btrfs snapshot (single sudo authentication)..."
    log_action "RECOVER_CONFIGS: config=$cfg snap_id=$snap_id files=${target_files[*]}"

    _recovery_root_script | as_root bash -s -- "$snap_id" "${GUMCTL_SHARE_DIR}/etc/gumctl.conf" "${target_files[@]}"

    if check_system_config_health; then
        ui_ok "Verified: /etc/pacman.conf, /etc/resolv.conf, and /etc/pacman.d/*mirrorlist are healthy!"
    else
        ui_warn "Some files may still need attention. Check 'gumctl doctor' or run 'sudo cachyos-rate-mirrors'."
    fi
}

run_topgrade_safe() {
    local flags=("--disable" "config_update")

    local agy_path
    agy_path="$(command -v agy 2>/dev/null || true)"
    [[ "$agy_path" == /usr/* ]] && flags+=("--disable" "antigravity_cli")

    local cz_dir="${XDG_DATA_HOME:-$HOME/.local/share}/chezmoi"
    if [[ -z "$(git -C "$cz_dir" remote 2>/dev/null || true)" ]]; then
        flags+=("--disable" "chezmoi")
    fi

    if [[ -n "${GUMCTL_TOPGRADE_FLAGS:-}" ]]; then
        local extra=()
        read -r -a extra <<<"${GUMCTL_TOPGRADE_FLAGS}"
        for f in "${extra[@]}"; do
            [[ "$f" == "--disable" || "$f" == "config_update" ]] && continue
            flags+=("$f")
        done
    fi
    env DIFFPROG="$GUMCTL_DIFFPROG" topgrade "${flags[@]}"
}
