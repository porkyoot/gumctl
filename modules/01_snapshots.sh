#!/usr/bin/env bash
# modules/01_snapshots.sh — Snapper CLI, lazy-snapper TUI, and Btrfs diff/restore orchestration
set -euo pipefail

create_snapper_snapshot() {
    local description="$1"
    local snap_type="${2:-single}"
    local cfg="${3:-$GUMCTL_SNAPPER_CONFIG}"

    require_cmd snapper snapper || return 1

    local snap_id
    snap_id="$(as_root snapper -c "$cfg" create \
        --type "$snap_type" \
        --cleanup-algorithm number \
        --print-number \
        --description "${description}" \
        --userdata "user=${USER:-unknown},tool=gumctl")"

    log_action "SNAPSHOT_CREATE: config=$cfg type=$snap_type id=$snap_id desc='$description'"
    printf '%s\n' "$snap_id"
}

select_snapper_config() {
    local configs=("$GUMCTL_SNAPPER_CONFIG")
    [[ -n "${GUMCTL_SNAPPER_HOME_CONFIG:-}" ]] && configs+=("$GUMCTL_SNAPPER_HOME_CONFIG")
    if [[ "${#configs[@]}" -eq 1 ]]; then
        printf '%s\n' "${configs[0]}"
    else
        ui_choose "Select Snapper config:" "${configs[@]}"
    fi
}

pick_snapshot_id() {
    local cfg="$1"
    local prompt="$2"
    local lines
    lines="$(as_root snapper -c "$cfg" --csvout list --columns number,type,date,user,description 2>/dev/null | tail -n +2)"
    if [[ -z "$lines" ]]; then
        ui_warn "No snapshots found for config '$cfg'."
        return 1
    fi
    local chosen
    chosen="$(printf '%s\n' "$lines" | gum filter --header "$prompt (config: $cfg)")" || return 1
    printf '%s\n' "${chosen%%,*}"
}

snapshots_list() {
    require_cmd snapper snapper || return 0
    local cfg
    cfg="$(select_snapper_config)" || return 0
    ui_info "Listing Btrfs snapshots for config '$cfg'..."
    as_root snapper -c "$cfg" list
    ui_pause
}

snapshots_create_interactive() {
    require_cmd snapper snapper || return 0
    local cfg
    cfg="$(select_snapper_config)" || return 0
    local desc
    desc="$(gum input --placeholder "Snapshot description (e.g. before-hyprland-tweak)" --prompt "Description: ")" || return 0
    [[ -z "$desc" ]] && desc="manual-gumctl-${USER}"

    local snap_id
    snap_id="$(create_snapper_snapshot "$desc" "single" "$cfg")"
    ui_ok "Created snapshot #$snap_id on '$cfg' (${desc})"
    ui_pause
}

snapshots_btrfs_diff() {
    require_cmd snapper snapper || return 0
    local cfg
    cfg="$(select_snapper_config)" || return 0

    local id_from id_to
    id_from="$(pick_snapshot_id "$cfg" "Select BASE snapshot (older):")" || return 0
    id_to="$(pick_snapshot_id "$cfg" "Select TARGET snapshot (newer, or 0 for current live system):")" || return 0

    ui_info "Changed files between snapshot #${id_from} and #${id_to} on '$cfg':"
    as_root snapper -c "$cfg" status "${id_from}..${id_to}" | gum pager

    if ui_confirm "Inspect full unified file diff between #${id_from} and #${id_to}?"; then
        as_root snapper -c "$cfg" diff "${id_from}..${id_to}" | gum pager
    fi
}

_parse_snapper_paths() {
    local line path
    while IFS= read -r line; do
        path="${line#* }"
        path="${path#"${path%%[![:space:]]*}"}"
        [[ -n "$path" ]] && printf '%s\n' "$path"
    done
}

snapshots_undochange() {
    require_cmd snapper snapper || return 0
    local cfg snap_id status_lines selected
    cfg="$(select_snapper_config)" || return 0
    snap_id="$(pick_snapshot_id "$cfg" "Select snapshot to RESTORE files from:")" || return 0
    if [[ "$snap_id" == "0" ]]; then
        ui_warn "Snapshot #0 is already the current live system."
        ui_pause
        return 0
    fi

    status_lines="$(as_root snapper -c "$cfg" status "${snap_id}..0" 2>/dev/null || true)"
    if [[ -z "$status_lines" ]]; then
        ui_ok "No file differences found between snapshot #${snap_id} and live system."
        ui_pause
        return 0
    fi

    selected="$(printf '%s\n' "$status_lines" | gum choose --no-limit --header "Space to toggle files to restore from #${snap_id}, Enter to confirm:")" || return 0
    local files=()
    mapfile -t files < <(printf '%s\n' "$selected" | _parse_snapper_paths)

    if [[ "${#files[@]}" -gt 0 ]] && ui_confirm "Restore ${#files[@]} file(s) from snapshot #${snap_id}?"; then
        log_action "SNAPSHOT_UNDOCHANGE: config=$cfg range=${snap_id}..0 files=${files[*]}"
        as_root snapper -c "$cfg" undochange "${snap_id}..0" "${files[@]}"
        ui_ok "Restored ${#files[@]} file(s) from snapshot #${snap_id}."
    fi
    ui_pause
}

snapshots_delete_interactive() {
    require_cmd snapper snapper || return 0
    local cfg snap_id
    cfg="$(select_snapper_config)" || return 0
    snap_id="$(pick_snapshot_id "$cfg" "Select snapshot to DELETE:")" || return 0
    [[ "$snap_id" == "0" ]] && {
        ui_err "Cannot delete snapshot #0 (current system)."
        ui_pause
        return 0
    }

    if ui_confirm "Permanently delete snapshot #${snap_id} from '${cfg}'?"; then
        as_root snapper -c "$cfg" delete "$snap_id"
        log_action "SNAPSHOT_DELETE: config=$cfg id=$snap_id"
        ui_ok "Deleted snapshot #${snap_id} from '${cfg}'."
    fi
    ui_pause
}

snapshots_lazy_snapper() {
    if has_cmd lazy-snapper; then
        log_action "LAUNCH: lazy-snapper"
        as_root -v
        LAZY_SNAPPER_CONFIG="${GUMCTL_SNAPPER_CONFIG:-root}" lazy-snapper
    elif has_cmd btrfs-assistant; then
        ui_warn "'lazy-snapper' not found; launching 'btrfs-assistant' (or run 'gumctl install' to install lazy-snapper)."
        as_root btrfs-assistant
    else
        ui_warn "'lazy-snapper' is not installed (run: gumctl install)."
        ui_pause
    fi
}

snapshots_btrfs_layout() {
    ui_info "Checking Btrfs subvolumes (@snapshots, @docker) and /etc/fstab..."
    btrfs_layout_status | gum style --foreground "$C_TEXT" --margin "0 2"

    if check_fstab_has_mount "/.snapshots" && check_btrfs_subvol_mounted "/.snapshots" "@snapshots" &&
        check_fstab_has_mount "/var/lib/docker" && check_btrfs_subvol_mounted "/var/lib/docker" "@docker"; then
        ui_ok "Both /@snapshots (/.snapshots) and /@docker (/var/lib/docker) are properly configured and mounted."
    elif ui_confirm "Provision /@snapshots & /@docker subvolumes and update /etc/fstab now?"; then
        provision_btrfs_subvolumes_and_fstab
        ui_ok "Btrfs subvolumes and /etc/fstab updated."
    fi
    ui_pause
}

module_01_snapshots() {
    while true; do
        clear
        ui_banner
        ui_section "01_snapshots · Btrfs & Snapper Resilience" \
            "Create, inspect, diff, restore, and manage reversible filesystem states"

        local choice
        choice="$(ui_choose "Select a snapshot action:" \
            "• Snapper CLI: List snapshots" \
            "• Snapper CLI: Restore / revert files from snapshot (undochange)" \
            "• Snapper CLI: Create manual snapshot" \
            "• Snapper CLI: Delete a snapshot" \
            "• Btrfs diff: Compare two snapshots (status & diff)" \
            "• Btrfs layout: Provision @snapshots & @docker + fstab" \
            "• lazy-snapper: Launch interactive TUI" \
            "← Back to main menu")" || break

        case "$choice" in
            "• Snapper CLI: List snapshots") snapshots_list ;;
            "• Snapper CLI: Restore"*) snapshots_undochange ;;
            "• Snapper CLI: Create manual snapshot") snapshots_create_interactive ;;
            "• Snapper CLI: Delete a snapshot") snapshots_delete_interactive ;;
            "• Btrfs diff: Compare two snapshots"*) snapshots_btrfs_diff ;;
            "• Btrfs layout:"*) snapshots_btrfs_layout ;;
            "• lazy-snapper:"*) snapshots_lazy_snapper ;;
            "← Back"*) break ;;
        esac
    done
}
