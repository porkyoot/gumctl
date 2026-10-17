#!/usr/bin/env bash
# modules/03_dotfiles.sh — Chezmoi git orchestration, declarative Manifests, and SHA256 Hash sync

get_chezmoi_source_dir() {
    if has_cmd chezmoi; then
        local src
        src="$(chezmoi source-path 2>/dev/null || true)"
        if [[ -n "$src" && -d "$src" ]]; then
            printf '%s\n' "$src"
            return 0
        fi
    fi
    # Fallback to user's XDG data dir so Manifests & Hash sync work even before `chezmoi init`
    local fallback="${XDG_DATA_HOME:-$HOME/.local/share}/chezmoi"
    mkdir -p "$fallback"
    chmod 0700 "$fallback"
    printf '%s\n' "$fallback"
}

generate_live_manifests_to_dir() {
    local target_dir="$1"
    mkdir -p "$target_dir"

    if has_cmd pacman; then
        pacman -Qqen 2>/dev/null | LC_ALL=C sort >"${target_dir}/pacman-native.txt" || true
        pacman -Qqem 2>/dev/null | LC_ALL=C sort >"${target_dir}/pacman-aur.txt" || true
    fi

    if has_cmd flatpak; then
        flatpak list --app --columns=application 2>/dev/null | LC_ALL=C sort -u >"${target_dir}/flatpak-apps.txt" || true
    else
        : >"${target_dir}/flatpak-apps.txt"
    fi

    if has_cmd mise; then
        mise ls --installed 2>/dev/null | awk '{print $1 "@" $2}' | LC_ALL=C sort -u >"${target_dir}/mise-tools.txt" || true
    else
        : >"${target_dir}/mise-tools.txt"
    fi

    (
        cd "$target_dir" || exit 1
        LC_ALL=C sha256sum pacman-native.txt pacman-aur.txt flatpak-apps.txt mise-tools.txt >SHA256SUMS 2>/dev/null || true
    )
}

dotfiles_export_manifests() {
    local src_dir manifest_dir
    src_dir="$(get_chezmoi_source_dir)"
    manifest_dir="${src_dir}/${GUMCTL_MANIFEST_SUBDIR:-manifests}"

    ui_info "Exporting declarative manifests for user '${USER}' to ${manifest_dir}..."
    generate_live_manifests_to_dir "$manifest_dir"

    cp -f "${manifest_dir}/SHA256SUMS" "${GUMCTL_USER_STATE_DIR}/manifests.sha256" 2>/dev/null || true
    log_action "MANIFEST_EXPORT: dir=$manifest_dir"

    ui_ok "Manifests exported and hashed:"
    gum style --foreground "$C_TEAL" --margin "0 2" <"${manifest_dir}/SHA256SUMS"
    ui_pause
}

dotfiles_hash_sync_check() {
    local src_dir manifest_dir tmp_dir
    src_dir="$(get_chezmoi_source_dir)"
    manifest_dir="${src_dir}/${GUMCTL_MANIFEST_SUBDIR:-manifests}"

    if [[ ! -f "${manifest_dir}/SHA256SUMS" ]]; then
        ui_warn "No baseline manifests found in ${manifest_dir}."
        if ui_confirm "Generate initial declarative manifests now?"; then
            dotfiles_export_manifests
        fi
        return 0
    fi

    tmp_dir="$(mktemp -d "${GUMCTL_USER_STATE_DIR}/hashcheck.XXXXXX")"
    generate_live_manifests_to_dir "$tmp_dir"

    ui_info "Comparing live workstation state against tracked SHA256SUMS..."
    if cmp -s "${manifest_dir}/SHA256SUMS" "${tmp_dir}/SHA256SUMS"; then
        ui_ok "HASH SYNC OK — Live packages & tools match tracked manifests 100%."
        gum style --foreground "$C_GREEN" --margin "0 2" <"${manifest_dir}/SHA256SUMS"
    else
        ui_warn "DRIFT DETECTED — Live workstation differs from tracked manifests!"
        for f in pacman-native.txt pacman-aur.txt flatpak-apps.txt mise-tools.txt; do
            if [[ -f "${manifest_dir}/${f}" && -f "${tmp_dir}/${f}" ]] && ! cmp -s "${manifest_dir}/${f}" "${tmp_dir}/${f}"; then
                ui_info "Changes in ${f} (-tracked / +live):"
                diff -u "${manifest_dir}/${f}" "${tmp_dir}/${f}" | tail -n +3 | gum style --foreground "$C_YELLOW" --margin "0 2" || true
            fi
        done

        if ui_confirm "Update tracked manifests to match current live system?"; then
            rm -rf "$tmp_dir"
            dotfiles_export_manifests
            return 0
        fi
    fi

    rm -rf "$tmp_dir"
    ui_pause
}

dotfiles_chezmoi_status_diff() {
    require_cmd chezmoi chezmoi || {
        ui_pause
        return 0
    }
    ui_info "Chezmoi status for user '${USER}':"
    chezmoi status || true
    if ui_confirm "View full chezmoi diff?"; then
        chezmoi diff | gum pager
    fi
    ui_pause
}

dotfiles_chezmoi_apply() {
    require_cmd chezmoi chezmoi || {
        ui_pause
        return 0
    }
    if ui_confirm "Apply declarative dotfiles from Chezmoi source to ~ (${HOME})?"; then
        log_action "CHEZMOI_APPLY"
        chezmoi apply -v
        ui_ok "Chezmoi state applied."
    fi
    ui_pause
}

dotfiles_chezmoi_sync_git() {
    require_cmd chezmoi chezmoi || {
        ui_pause
        return 0
    }
    local src_dir
    src_dir="$(get_chezmoi_source_dir)"

    ui_info "Re-adding modified tracked dotfiles into Chezmoi..."
    chezmoi re-add

    if ui_confirm "Also refresh declarative manifests & SHA256SUMS before git status?"; then
        generate_live_manifests_to_dir "${src_dir}/${GUMCTL_MANIFEST_SUBDIR:-manifests}"
        ui_ok "Manifests refreshed."
    fi

    ui_info "Git status in ${src_dir}:"
    git -C "$src_dir" status --short

    if [[ -n "$(git -C "$src_dir" status --porcelain 2>/dev/null)" ]]; then
        if ui_confirm "Commit changes in Chezmoi git repository?"; then
            local msg
            msg="$(gum input --placeholder "chore(gumctl): sync dotfiles & manifests (${USER})" --prompt "Commit message: ")" || return 0
            [[ -z "$msg" ]] && msg="chore(gumctl): sync dotfiles & manifests (${USER})"
            git -C "$src_dir" add -A
            git -C "$src_dir" commit -m "$msg"
            log_action "CHEZMOI_GIT_COMMIT: $msg"
            ui_ok "Committed to Chezmoi repository."

            if git -C "$src_dir" remote >/dev/null 2>&1 && [[ -n "$(git -C "$src_dir" remote)" ]]; then
                if ui_confirm "Push commit to remote origin?"; then
                    git -C "$src_dir" push
                    log_action "CHEZMOI_GIT_PUSH"
                    ui_ok "Pushed to remote."
                fi
            fi
        fi
    else
        ui_ok "Chezmoi git working tree is clean."
    fi
    ui_pause
}

module_03_dotfiles() {
    while true; do
        clear
        ui_banner
        ui_section "03_dotfiles · Chezmoi Git, Declarative Manifests & Hash Sync" \
            "Per-user reproducible dotfiles and SHA256-verified package manifests (${USER})"

        local choice
        choice="$(ui_choose "Select a dotfiles / manifest action:" \
            "• Hash sync: Verify live workstation vs tracked SHA256 manifests" \
            "• Manifests: Export declarative manifests (pacman, AUR, Flatpak, Mise)" \
            "• Chezmoi git: Status & diff (live ~ vs source)" \
            "• Chezmoi git: Re-add, commit & push changes" \
            "• Chezmoi git: Apply declarative state (chezmoi apply)" \
            "← Back to main menu")" || break

        case "$choice" in
            "• Hash sync:"*) dotfiles_hash_sync_check ;;
            "• Manifests:"*) dotfiles_export_manifests ;;
            "• Chezmoi git: Status"*) dotfiles_chezmoi_status_diff ;;
            "• Chezmoi git: Re-add"*) dotfiles_chezmoi_sync_git ;;
            "• Chezmoi git: Apply"*) dotfiles_chezmoi_apply ;;
            "← Back"*) break ;;
        esac
    done
}
