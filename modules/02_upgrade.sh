#!/usr/bin/env bash
# modules/02_upgrade.sh — Pre-snapshot, Topgrade TTY, guarded pacdiff TUI, and mirror/config recovery
set -euo pipefail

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

    ui_info "Running Topgrade in interactive TTY for user '${USER}' (pacdiff guarded by gumctl)..."
    log_action "UPGRADE_TOPGRADE_START"
    local tg_rc=0
    run_topgrade_safe || tg_rc=$?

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

    upgrade_pacdiff_prompt "$pre_id"
    ui_pause
}

upgrade_topgrade_only() {
    require_cmd topgrade topgrade || {
        ui_pause
        return 0
    }
    ui_info "Running Topgrade TTY (without extra Snapper wrapper; pacdiff guarded by gumctl)..."
    log_action "TOPGRADE_ONLY_START"
    run_topgrade_safe || ui_warn "Topgrade exited with non-zero status."
    upgrade_pacdiff_prompt
    ui_pause
}

inspect_pending_pacnew_diffs() {
    local pending="$1"
    {
        while IFS= read -r pfile; do
            [[ -z "$pfile" ]] && continue
            local orig="${pfile%.pacnew}"
            orig="${orig%.pacsave}"
            echo "================================================================================"
            echo "DIFF: ${orig} (live) vs ${pfile} (incoming)"
            echo "================================================================================"
            diff -u "$orig" "$pfile" 2>/dev/null || true
            echo ""
        done <<<"$pending"
    } | gum pager
}

_handle_pending_pacnew() {
    local pending="$1"
    ui_warn "Pending configuration merges (.pacnew / .pacsave) found:"
    printf '%s\n' "$pending" | gum style --foreground "$C_YELLOW" --margin "0 2"
    gum style --foreground "$C_PEACH" --margin "0 2" \
        "CAUTION: Never press (O)verwrite on pacman.conf, *mirrorlist, or resolv.conf!" \
        "Upstream .pacnew templates comment out all mirrors, strip [cachyos*] repos, and blank resolv.conf."

    local action
    action="$(ui_choose "How would you like to handle pending .pacnew files?" \
        "• Inspect unified diffs in pager first (safe, read-only)" \
        "• Remove redundant installer .pacnew stubs (keep active CachyOS mirrorlists, pacman.conf & resolv.conf)" \
        "• Launch interactive pacdiff TUI (DIFFPROG='${GUMCTL_DIFFPROG}')" \
        "• Skip for now")" || action="• Skip for now"

    case "$action" in
        "• Inspect unified diffs"*) inspect_pending_pacnew_diffs "$pending" ;;
        "• Remove redundant installer"*)
            if ui_confirm "Remove redundant /etc/{pacman.conf,resolv.conf,pacman.d/*mirrorlist}.pacnew stubs?"; then
                log_action "PACNEW_SAFE_RM"
                as_root rm -f /etc/pacman.conf.pacnew /etc/resolv.conf.pacnew /etc/pacman.d/*mirrorlist.pacnew
                ui_ok "Removed redundant .pacnew stubs."
            fi
            ;;
        "• Launch interactive pacdiff"*)
            log_action "PACDIFF_RUN: DIFFPROG=$GUMCTL_DIFFPROG"
            as_root env DIFFPROG="$GUMCTL_DIFFPROG" pacdiff
            ;;
    esac
}

upgrade_pacdiff_prompt() {
    local pre_id="${1:-}"
    if ! has_cmd pacdiff; then
        ui_warn "'pacdiff' (from pacman-contrib) not found; skipping .pacnew check."
        return 0
    fi

    local pending
    pending="$(pacdiff -o 2>/dev/null || true)"
    if [[ -z "$pending" ]]; then
        ui_ok "No pending .pacnew / .pacsave files detected."
    else
        _handle_pending_pacnew "$pending"
    fi

    if ! check_system_config_health && ui_confirm "Restore broken /etc configs & mirrorlists from Snapper snapshot now?"; then
        recover_broken_mirrors_and_configs "$pre_id"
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
            "Pre-snapshot -> Topgrade TTY -> Post-snapshot -> Guarded pacdiff & Mirror Recovery"

        local choice
        choice="$(ui_choose "Select an upgrade action:" \
            "• Transactional Upgrade (Pre-snapshot + Topgrade TTY + Post-snapshot + guarded pacdiff)" \
            "• Recover broken mirrors & /etc configs from pre-upgrade snapshot (#65 / Snapper)" \
            "• Pre-snapshot only (create quick safety checkpoint)" \
            "• Topgrade TTY only (run without snapshot wrapper)" \
            "• pacdiff TUI (guarded inspect & merge .pacnew / .pacsave)" \
            "← Back to main menu")" || break

        case "$choice" in
            "• Transactional Upgrade"*) upgrade_pre_post_topgrade ;;
            "• Recover broken mirrors"*)
                recover_broken_mirrors_and_configs
                ui_pause
                ;;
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
