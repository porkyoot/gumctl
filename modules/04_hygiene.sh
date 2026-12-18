#!/usr/bin/env bash
# modules/04_hygiene.sh — Orphan packages (pacman -Qtd), lostfiles, and PEP 668/npm/Mise isolation audit
set -euo pipefail

hygiene_pacman_orphans() {
    require_cmd pacman pacman || {
        ui_pause
        return 0
    }

    local orphan_list=()
    mapfile -t orphan_list < <(pacman -Qtdq 2>/dev/null || true)
    if [[ "${#orphan_list[@]}" -eq 0 ]]; then
        ui_ok "Zero orphaned packages found (pacman -Qtdq is clean)."
        ui_pause
        return 0
    fi

    local count="${#orphan_list[@]}"
    ui_warn "Found ${count} orphaned package(s):"
    printf '%s\n' "${orphan_list[@]}" | gum style --foreground "$C_YELLOW" --margin "0 2"

    if ui_confirm "Remove all ${count} orphaned packages with 'sudo pacman -Rns'?"; then
        log_action "HYGIENE_ORPHANS_REMOVE: ${orphan_list[*]}"
        as_root pacman -Rns "${orphan_list[@]}"
        ui_ok "Orphaned packages purged."
    fi
    ui_pause
}

hygiene_lostfiles() {
    if ! has_cmd lostfiles; then
        ui_warn "'lostfiles' is not installed (install with: sudo pacman -S lostfiles)."
        ui_pause
        return 0
    fi

    ui_info "Scanning filesystem for files not owned by any pacman package (sudo lostfiles)..."
    log_action "HYGIENE_LOSTFILES_SCAN"
    local out
    out="$(as_root lostfiles 2>/dev/null || true)"

    if [[ -z "$out" ]]; then
        ui_ok "No untracked system files reported by lostfiles."
    else
        local count
        count="$(printf '%s\n' "$out" | wc -l)"
        ui_warn "Found ${count} untracked file(s)/directories. Opening in pager..."
        printf '%s\n' "$out" | gum pager
    fi
    ui_pause
}

_audit_python_isolation() {
    local ext_managed user_py_libs
    ext_managed="$(compgen -G "/usr/lib/python*/EXTERNALLY-MANAGED" || true)"
    if [[ -n "$ext_managed" ]]; then
        ui_ok "PEP 668 EXTERNALLY-MANAGED marker is active on system Python."
    else
        ui_warn "PEP 668 marker missing in /usr/lib/python* — system Python may be vulnerable to 'sudo pip' pollution!"
    fi

    user_py_libs="$(compgen -G "${HOME}/.local/lib/python*/site-packages/*" 2>/dev/null || true)"
    if [[ -z "$user_py_libs" ]]; then
        ui_ok "No ad-hoc 'pip install --user' packages polluting ~/.local/lib/python*."
    else
        ui_warn "Detected packages in ~/.local/lib/python*/site-packages (prefer 'mise', 'uv tool', or 'pipx'):"
        compgen -G "${HOME}/.local/lib/python*/site-packages" | gum style --foreground "$C_YELLOW" --margin "0 2"
    fi
}

_audit_npm_and_mise() {
    if [[ -d "/usr/local/lib/node_modules" ]] && [[ -n "$(ls -A /usr/local/lib/node_modules 2>/dev/null)" ]]; then
        ui_warn "Detected unmanaged global npm packages in /usr/local/lib/node_modules (prefer Mise npm backend):"
        find /usr/local/lib/node_modules -mindepth 1 -maxdepth 1 -printf '%f\n' | gum style --foreground "$C_YELLOW" --margin "0 2"
    else
        ui_ok "No unmanaged npm globals in /usr/local/lib/node_modules."
    fi

    if ! has_cmd mise; then
        ui_warn "'mise' is not installed (install with: sudo pacman -S mise)."
        return 0
    fi

    ui_ok "Mise is installed ($(mise --version 2>/dev/null | head -n1))."
    if ui_confirm "View 'mise ls' & 'mise doctor' output for user '${USER}'?"; then
        {
            echo "=== mise ls ==="
            mise ls 2>&1 || true
            echo ""
            echo "=== mise doctor ==="
            mise doctor 2>&1 || true
        } | gum pager
    fi
}

hygiene_pep668_isolation_audit() {
    ui_info "Running PEP 668 Python & Node/Mise Isolation Audit for user '${USER}'..."
    echo ""
    _audit_python_isolation
    _audit_npm_and_mise
    log_action "HYGIENE_ISOLATION_AUDIT"
    ui_pause
}

hygiene_guardrails_audit() {
    run_guardrails_audit "" | gum style --foreground "$C_TEXT" --margin "0 2"
    ui_pause
}

hygiene_docker_clean() {
    if ui_confirm "Prune all Docker containers, volumes, build cache & local-only images (keeping online registry images)?"; then
        clean_docker_keep_online_images
        ui_ok "Docker cleaned (online registry images preserved)."
    fi
    ui_pause
}

hygiene_paccache() {
    if ! has_cmd paccache; then
        ui_warn "'paccache' (from pacman-contrib) is not installed."
        ui_pause
        return 0
    fi

    ui_info "Checking pacman package cache (keeping last 2 versions)..."
    as_root paccache -dv -k 2
    if ui_confirm "Clean pacman cache (keep last 2 versions, remove uninstalled)?"; then
        log_action "HYGIENE_PACCACHE_CLEAN"
        as_root paccache -rvk2
        as_root paccache -ruk0
        ui_ok "Pacman cache cleaned."
    fi
    ui_pause
}

_dispatch_hygiene_choice() {
    case "$1" in
        "• guardrails:"*) hygiene_guardrails_audit ;;
        "• docker:"*) hygiene_docker_clean ;;
        "• pacman -Qtd:"*) hygiene_pacman_orphans ;;
        "• lostfiles:"*) hygiene_lostfiles ;;
        "• PEP 668 / Mise:"*) hygiene_pep668_isolation_audit ;;
        "• paccache:"*) hygiene_paccache ;;
    esac
}

module_04_hygiene() {
    ui_module_menu \
        "04_hygiene · System Purity & Runtime Isolation" \
        "Guardrails audit, Docker pruning, orphan removal, lostfiles drift scan, and PEP 668 / Mise isolation" \
        "Select a hygiene action:" \
        _dispatch_hygiene_choice \
        "• guardrails: Audit duplicate tools, scripts, links, Trash & Chezmoi" \
        "• docker: Prune cache, volumes, containers & local images (keep online)" \
        "• pacman -Qtd: Inspect & purge orphaned packages" \
        "• lostfiles: Scan for untracked system files (/etc, /usr, /var)" \
        "• PEP 668 / Mise: Audit Python, Node & Mise runtime isolation" \
        "• paccache: Trim old pacman package cache"
}
