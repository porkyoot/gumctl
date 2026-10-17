#!/usr/bin/env bash
# modules/01_snapshots.sh — Snapper CLI, lazy-snapper TUI, and Btrfs diff orchestration

# Reusable helper called by 01_snapshots and 02_upgrade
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
    if [[ -n "${GUMCTL_SNAPPER_HOME_CONFIG:-}" ]]; then
        configs+=("$GUMCTL_SNAPPER_HOME_CONFIG")
    fi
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

snapshots_delete_interactive() {
    require_cmd snapper snapper || return 0
    local cfg
    cfg="$(select_snapper_config)" || return 0
    local snap_id
    snap_id="$(pick_snapshot_id "$cfg" "Select snapshot to DELETE:")" || return 0

    if [[ "$snap_id" == "0" ]]; then
        ui_err "Cannot delete snapshot #0 (current system)."
        ui_pause
        return 0
    fi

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
        as_root lazy-snapper
    elif has_cmd btrfs-assistant; then
        ui_warn "'lazy-snapper' not found; launching 'btrfs-assistant' instead."
        as_root btrfs-assistant
    else
        ui_warn "'lazy-snapper' is not installed on this workstation."
        ui_info "Install from AUR (e.g. paru -S lazy-snapper) or use the built-in Snapper CLI & Btrfs diff actions."
        ui_pause
    fi
}

snapshots_btrfs_layout() {
    ui_info "Checking Btrfs subvolumes (@snapshots, @docker) and /etc/fstab..."
    btrfs_layout_status | gum style --foreground "$C_TEXT" --margin "0 2"

    if check_fstab_has_mount "/.snapshots" && check_btrfs_subvol_mounted "/.snapshots" "@snapshots" &&
        check_fstab_has_mount "/var/lib/docker" && check_btrfs_subvol_mounted "/var/lib/docker" "@docker"; then
        ui_ok "Both /@snapshots (/.snapshots) and /@docker (/var/lib/docker) are properly configured and mounted."
    else
        if ui_confirm "Provision /@snapshots & /@docker subvolumes and update /etc/fstab now?"; then
            provision_btrfs_subvolumes_and_fstab
            ui_ok "Btrfs subvolumes and /etc/fstab updated."
        fi
    fi
    ui_pause
}

module_01_snapshots() {
    while true; do
        clear
        ui_banner
        ui_section "01_snapshots · Btrfs & Snapper Resilience" \
            "Create, inspect, diff, and manage reversible filesystem states"

        local choice
        choice="$(ui_choose "Select a snapshot action:" \
            "• Snapper CLI: List snapshots" \
            "• Snapper CLI: Create manual snapshot" \
            "• Snapper CLI: Delete a snapshot" \
            "• Btrfs diff: Compare two snapshots (status & diff)" \
            "• Btrfs layout: Provision @snapshots & @docker + fstab" \
            "• lazy-snapper: Launch interactive TUI" \
            "← Back to main menu")" || break

        case "$choice" in
            "• Snapper CLI: List snapshots") snapshots_list ;;
            "• Snapper CLI: Create manual snapshot") snapshots_create_interactive ;;
            "• Snapper CLI: Delete a snapshot") snapshots_delete_interactive ;;
            "• Btrfs diff: Compare two snapshots"*) snapshots_btrfs_diff ;;
            "• Btrfs layout:"*) snapshots_btrfs_layout ;;
            "• lazy-snapper:"*) snapshots_lazy_snapper ;;
            "← Back"*) break ;;
        esac
    done
}
