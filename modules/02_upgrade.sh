#!/usr/bin/env bash
# modules/02_upgrade.sh — Pre-snapshot, Topgrade TTY, and pacdiff TUI

upgrade_pre_post_topgrade() {
    require_cmd topgrade topgrade || {
        ui_pause
        return 0
    }

    local cfg="$GUMCTL_SNAPPER_CONFIG"
    local pre_id=""

    if has_cmd snapper; then
        ui_info "Creating pre-upgrade Btrfs snapshot on '$cfg'..."
        pre_id="$(as_root snapper -c "$cfg" create \
            --type pre \
            --cleanup-algorithm number \
            --print-number \
            --description "gumctl: pre-topgrade (${USER})" \
            --userdata "user=${USER},tool=gumctl")"
        log_action "UPGRADE_PRE_SNAPSHOT: config=$cfg id=$pre_id"
        ui_ok "Pre-upgrade snapshot #${pre_id} created."
    else
        ui_warn "Snapper not installed — proceeding without Btrfs pre-snapshot."
    fi

    ui_info "Running Topgrade in interactive TTY for user '${USER}'..."
    log_action "UPGRADE_TOPGRADE_START"
    local tg_rc=0
    # Run topgrade as the invoking user so user-scoped managers (Mise, Flatpak, Chezmoi)
    # stay strictly inside $HOME while system steps use Topgrade's sudo escalation.
    # shellcheck disable=SC2086
    topgrade $GUMCTL_TOPGRADE_FLAGS || tg_rc=$?

    if [[ -n "$pre_id" ]]; then
        local post_id
        post_id="$(as_root snapper -c "$cfg" create \
            --type post \
            --pre-number "$pre_id" \
            --cleanup-algorithm number \
            --print-number \
            --description "gumctl: post-topgrade (${USER}, rc=${tg_rc})" \
            --userdata "user=${USER},tool=gumctl,rc=${tg_rc}")"
        log_action "UPGRADE_POST_SNAPSHOT: config=$cfg pre=$pre_id post=$post_id rc=$tg_rc"
        ui_ok "Paired post-upgrade snapshot #${post_id} created (linked to pre #${pre_id})."
    fi

    if [[ "$tg_rc" -ne 0 ]]; then
        ui_warn "Topgrade exited with status ${tg_rc}. You can inspect changes or rollback snapshot #${pre_id}."
    else
        ui_ok "Topgrade completed cleanly."
    fi

    upgrade_pacdiff_prompt
    ui_pause
}

upgrade_topgrade_only() {
    require_cmd topgrade topgrade || {
        ui_pause
        return 0
    }
    ui_info "Running Topgrade TTY (without extra Snapper wrapper)..."
    log_action "TOPGRADE_ONLY_START"
    # shellcheck disable=SC2086
    topgrade $GUMCTL_TOPGRADE_FLAGS || ui_warn "Topgrade exited with non-zero status."
    ui_pause
}

upgrade_pacdiff_prompt() {
    if ! has_cmd pacdiff; then
        ui_warn "'pacdiff' (from pacman-contrib) not found; skipping .pacnew check."
        return 0
    fi

    local pending
    pending="$(pacdiff -o 2>/dev/null || true)"
    if [[ -z "$pending" ]]; then
        ui_ok "No pending .pacnew / .pacsave files detected."
        return 0
    fi

    ui_warn "Pending configuration merges (.pacnew / .pacsave) found:"
    printf '%s\n' "$pending" | gum style --foreground "$C_YELLOW" --margin "0 2"

    if ui_confirm "Launch pacdiff TUI now (DIFFPROG='${GUMCTL_DIFFPROG}')?"; then
        log_action "PACDIFF_RUN: DIFFPROG=$GUMCTL_DIFFPROG"
        as_root env DIFFPROG="$GUMCTL_DIFFPROG" pacdiff
    fi
}

upgrade_pacdiff_tui() {
    require_cmd pacdiff pacman-contrib || {
        ui_pause
        return 0
    }
    upgrade_pacdiff_prompt
    ui_pause
}

module_02_upgrade() {
    while true; do
        clear
        ui_banner
        ui_section "02_upgrade · Transactional System & User Upgrade" \
            "Pre-snapshot -> Topgrade TTY -> Post-snapshot -> pacdiff TUI"

        local choice
        choice="$(ui_choose "Select an upgrade action:" \
            "• Transactional Upgrade (Pre-snapshot + Topgrade TTY + Post-snapshot + pacdiff)" \
            "• Pre-snapshot only (create quick safety checkpoint)" \
            "• Topgrade TTY only (run without snapshot wrapper)" \
            "• pacdiff TUI (inspect & merge .pacnew / .pacsave)" \
            "← Back to main menu")" || break

        case "$choice" in
            "• Transactional Upgrade"*) upgrade_pre_post_topgrade ;;
            "• Pre-snapshot only"*)
                local sid
                sid="$(create_snapper_snapshot "gumctl: pre-upgrade manual (${USER})")" &&
                    ui_ok "Safety snapshot #${sid} created."
                ui_pause
                ;;
            "• Topgrade TTY only"*) upgrade_topgrade_only ;;
            "• pacdiff TUI"*) upgrade_pacdiff_tui ;;
            "← Back"*) break ;;
        esac
    done
}
