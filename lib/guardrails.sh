#!/usr/bin/env bash
# lib/guardrails.sh — Declarative system guardrails & home hygiene auditor
set -euo pipefail

GUMCTL_AUDIT_WARNINGS=0

_guardrail_ok() {
    printf '  [✔] %s\n' "$1"
}

_guardrail_warn() {
    GUMCTL_AUDIT_WARNINGS=$((GUMCTL_AUDIT_WARNINGS + 1))
    printf '  [!] %s\n' "$1"
}

_check_single_tool_sources() {
    local tool="$1"
    local raw real unique_list=() count
    while IFS= read -r raw; do
        [[ -n "$raw" && "$raw" != */mise/shims/* ]] || continue
        real="$(readlink -f "$raw" 2>/dev/null || printf '%s' "$raw")"
        [[ " ${unique_list[*]} " == *" ${real} "* ]] || unique_list+=("$real")
    done < <(type -ap "$tool" 2>/dev/null || true)

    count="${#unique_list[@]}"
    if ((count > 1)); then
        _guardrail_warn "Duplicate '${tool}' binaries on PATH (${count}): ${unique_list[*]}"
    elif ((count == 1)); then
        _guardrail_ok "Single '${tool}' source -> ${unique_list[0]}"
    fi
}

_audit_duplicate_path_tools() {
    local tools=("gumctl" "globaltheme" "mise" "garde")
    local tool
    for tool in "${tools[@]}"; do
        _check_single_tool_sources "$tool"
    done
}

_audit_unmanaged_user_bins() {
    local stray=() f base
    for f in "${HOME}/.local/bin/mise" "${HOME}/.local/bin/pip" "${HOME}/.local/bin/pip3" "${HOME}/.local/bin/pip3."*; do
        [[ -e "$f" || -L "$f" ]] && stray+=("$f")
    done

    if [[ -d "${HOME}/.cargo/bin" ]]; then
        for f in "${HOME}/.cargo/bin"/*; do
            [[ -f "$f" && ! -L "$f" ]] || continue
            base="$(basename "$f")"
            [[ "$base" == "rustup" ]] || stray+=("$f")
        done
    fi

    if ((${#stray[@]} > 0)); then
        _guardrail_warn "Unmanaged local/cargo binaries (use mise instead): ${stray[*]}"
    else
        _guardrail_ok "No stray unmanaged binaries in ~/.local/bin or ~/.cargo/bin"
    fi
}

_audit_usr_local_scripts() {
    if ! has_cmd pacman || [[ ! -d /usr/local/bin ]]; then
        return 0
    fi

    local unowned=() f base
    for f in /usr/local/bin/*; do
        [[ -e "$f" || -L "$f" ]] || continue
        base="$(basename "$f")"
        [[ "$base" == "lazy-snapper" ]] && continue
        if ! pacman -Qo "$f" >/dev/null 2>&1; then
            unowned+=("$base")
        fi
    done

    if ((${#unowned[@]} > 0)); then
        _guardrail_warn "Unowned /usr/local/bin scripts (prefer generic tool or local PKGBUILD): ${unowned[*]}"
    else
        _guardrail_ok "No unowned homemade scripts in /usr/local/bin"
    fi
}

_audit_user_pollution() {
    local user_py dead_links trash_mb
    user_py="$(compgen -G "${HOME}/.local/lib/python*/site-packages/*" 2>/dev/null || true)"
    if [[ -n "$user_py" ]]; then
        _guardrail_warn "PEP 668 bypass: pip --user packages in ~/.local/lib/python*/site-packages"
    else
        _guardrail_ok "No pip --user packages in ~/.local/lib/python*"
    fi

    dead_links="$(find "${HOME}/.config/quickshell/caelestia" \
        "${HOME}/.local/state/mise/trusted-configs" \
        "${HOME}/.local/state/mise/tracked-configs" \
        -maxdepth 3 -xtype l 2>/dev/null || true)"
    if [[ -n "$dead_links" ]]; then
        _guardrail_warn "Dangling symlinks in quickshell or mise state ($(printf '%s\n' "$dead_links" | wc -l) found)"
    else
        _guardrail_ok "No dangling symlinks in quickshell or mise state"
    fi

    if [[ -d "${HOME}/.local/share/Trash" ]]; then
        trash_mb="$(du -sm "${HOME}/.local/share/Trash" 2>/dev/null | awk '{print $1}')"
        if [[ "${trash_mb:-0}" -gt 1024 ]]; then
            _guardrail_warn "Trash exceeds 1 GiB (${trash_mb} MiB) in ~/.local/share/Trash"
        else
            _guardrail_ok "Trash size healthy (${trash_mb:-0} MiB)"
        fi
    fi
}

_audit_chezmoi_sync() {
    if ! has_cmd chezmoi; then
        return 0
    fi

    local drift src_dir dirty
    drift="$(chezmoi status 2>/dev/null || true)"
    if [[ -n "$drift" ]]; then
        _guardrail_warn "Chezmoi drift detected ($(printf '%s\n' "$drift" | wc -l) file(s)) — run 'chezmoi diff'"
    else
        _guardrail_ok "Chezmoi target matches source (0 drift)"
    fi

    src_dir="$(get_chezmoi_source_dir)"
    if [[ -d "${src_dir}/.git" ]]; then
        dirty="$(git -C "$src_dir" status --porcelain 2>/dev/null || true)"
        if [[ -n "$dirty" ]]; then
            _guardrail_warn "Uncommitted changes in Chezmoi source (${src_dir})"
        else
            _guardrail_ok "Chezmoi source git tree is clean"
        fi
    fi
}

_docker_sock_uri() {
    local uid sock
    uid="$(id -u)"
    sock="${XDG_RUNTIME_DIR:-/run/user/${uid}}/docker.sock"
    if [[ -n "${DOCKER_HOST:-}" ]]; then
        printf '%s\n' "$DOCKER_HOST"
    elif [[ -S "$sock" ]]; then
        printf 'unix://%s\n' "$sock"
    fi
}

_count_local_docker_images() {
    local host="$1"
    local count=0 id digests
    while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        digests="$(DOCKER_HOST="$host" docker image inspect --format '{{len .RepoDigests}}' "$id" 2>/dev/null || echo 1)"
        [[ "$digests" == "0" ]] && count=$((count + 1))
    done < <(DOCKER_HOST="$host" docker images -q 2>/dev/null | sort -u)
    printf '%d\n' "$count"
}

_audit_docker_state() {
    local host local_imgs containers volumes
    host="$(_docker_sock_uri)"
    if ! has_cmd docker || [[ -z "$host" ]]; then
        return 0
    fi
    DOCKER_HOST="$host" docker info >/dev/null 2>&1 || return 0

    local_imgs="$(_count_local_docker_images "$host")"
    containers="$(DOCKER_HOST="$host" docker ps -aq 2>/dev/null | wc -l)"
    volumes="$(DOCKER_HOST="$host" docker volume ls -q 2>/dev/null | wc -l)"
    if ((local_imgs > 0 || containers > 0 || volumes > 0)); then
        _guardrail_warn "Rootless Docker has ${containers} container(s), ${volumes} volume(s), ${local_imgs} local-only image(s) (run 'gumctl clean-docker')"
    else
        _guardrail_ok "Rootless Docker clean (no containers, volumes, or local-only images)"
    fi
}

clean_docker_keep_online_images() {
    local host
    host="$(_docker_sock_uri)"
    if ! has_cmd docker || [[ -z "$host" ]]; then
        echo "Rootless Docker socket not active for user '${USER}'."
        return 0
    fi

    local cids=() id digests
    mapfile -t cids < <(DOCKER_HOST="$host" docker ps -aq 2>/dev/null || true)
    if ((${#cids[@]} > 0)); then
        DOCKER_HOST="$host" docker rm -f "${cids[@]}"
    fi
    DOCKER_HOST="$host" docker volume prune -af
    DOCKER_HOST="$host" docker builder prune -af

    while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        digests="$(DOCKER_HOST="$host" docker image inspect --format '{{len .RepoDigests}}' "$id" 2>/dev/null || echo 1)"
        if [[ "$digests" == "0" ]]; then
            DOCKER_HOST="$host" docker rmi -f "$id" || true
        fi
    done < <(DOCKER_HOST="$host" docker images -q 2>/dev/null | sort -u)

    DOCKER_HOST="$host" docker image prune -f
    log_action "HYGIENE_DOCKER_CLEAN: kept online registry images only"
    DOCKER_HOST="$host" docker system df
}

run_guardrails_audit() {
    local strict="${1:-}"
    GUMCTL_AUDIT_WARNINGS=0

    printf 'gumctl v%s — Guardrails & Home Hygiene Audit (%s)\n' "$GUMCTL_VERSION" "${USER:-unknown}"
    printf '========================================================\n'
    _audit_duplicate_path_tools
    _audit_unmanaged_user_bins
    _audit_usr_local_scripts
    _audit_user_pollution
    _audit_chezmoi_sync
    _audit_docker_state
    printf -- '--------------------------------------------------------\n'

    log_action "GUARDRAILS_AUDIT: warnings=${GUMCTL_AUDIT_WARNINGS}"
    if ((GUMCTL_AUDIT_WARNINGS == 0)); then
        printf 'Result: PASS (0 warnings)\n'
        return 0
    fi
    printf 'Result: %d warning(s) detected\n' "$GUMCTL_AUDIT_WARNINGS"
    [[ "$strict" == "--strict" ]] && return 1
    return 0
}
