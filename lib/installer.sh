#!/usr/bin/env bash
# lib/installer.sh — Built-in dependency, lazy-snapper, Btrfs, and system-wide installer for gumctl
set -euo pipefail

GUMCTL_PACMAN_DEPS=(
    gum
    fzf
    snapper
    pacman-contrib
    chezmoi
    mise
    lostfiles
    flatpak
)

install_copy_if_diff_path() {
    local mode="$1" src="$2" dst="$3"
    local src_real dst_real
    src_real="$(readlink -f "$src" 2>/dev/null || printf '%s' "$src")"
    dst_real="$(readlink -f "$dst" 2>/dev/null || printf '%s' "$dst")"
    if [[ "$src_real" != "$dst_real" ]]; then
        as_root install -m "$mode" "$src" "$dst"
    fi
}

install_topgrade_if_missing() {
    if has_cmd topgrade; then
        echo "✔ topgrade is already installed ($(command -v topgrade))"
        return 0
    fi
    echo "==> Installing topgrade..."
    if pacman -Si topgrade >/dev/null 2>&1; then
        as_root pacman -S --needed topgrade
    elif has_cmd paru; then
        paru -S --needed topgrade-bin || paru -S --needed topgrade
    elif has_cmd yay; then
        yay -S --needed topgrade-bin || yay -S --needed topgrade
    elif has_cmd mise; then
        mise use -g ubi:topgrade-rs/topgrade
    else
        echo "Warning: Could not find paru/yay/mise to install AUR package 'topgrade'." >&2
    fi
}

gumctl_install_deps() {
    echo "==> 1. Installing official CachyOS / Arch dependencies via pacman..."
    as_root pacman -Sy --needed "${GUMCTL_PACMAN_DEPS[@]}"

    install_topgrade_if_missing

    if ! has_cmd lazy-snapper; then
        echo "==> Installing lazy-snapper (apapamarkou/lazy-snapper) to /usr/local..."
        local tmp_dir
        tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/lazy-snapper.XXXXXX")"
        if git clone --depth=1 https://github.com/apapamarkou/lazy-snapper.git "$tmp_dir"; then
            as_root install -d -m 0755 /usr/local/share/lazy-snapper/bin /usr/local/share/lazy-snapper/lib /usr/local/bin
            as_root install -m 0755 "${tmp_dir}/bin/lazy-snapper" /usr/local/share/lazy-snapper/bin/lazy-snapper
            for lf in "${tmp_dir}"/lib/*.sh; do
                as_root install -m 0644 "$lf" "/usr/local/share/lazy-snapper/lib/$(basename "$lf")"
            done
            as_root ln -sfn /usr/local/share/lazy-snapper/bin/lazy-snapper /usr/local/bin/lazy-snapper
            echo "✔ Installed lazy-snapper to /usr/local/bin/lazy-snapper"
        else
            echo "Warning: Could not clone lazy-snapper from GitHub." >&2
        fi
        rm -rf "$tmp_dir"
    else
        echo "✔ lazy-snapper is already installed ($(command -v lazy-snapper))"
    fi

    # Scaffold per-user lazy-snapper config pointing to GUMCTL_SNAPPER_CONFIG ("root")
    local ls_conf_dir="${XDG_CONFIG_HOME:-$HOME/.config}/lazy-snapper"
    if [[ ! -f "${ls_conf_dir}/config" ]]; then
        mkdir -p "$ls_conf_dir"
        cat >"${ls_conf_dir}/config" <<EOF
# lazy-snapper configuration managed by gumctl
LAZY_SNAPPER_CONFIG=${GUMCTL_SNAPPER_CONFIG:-root}
EOF
    fi
    log_action "INSTALL_DEPS: ${GUMCTL_PACMAN_DEPS[*]} + topgrade + lazy-snapper"
}

gumctl_install_system() {
    local prefix="${PREFIX:-/usr/local}"
    local sysconfdir="${SYSCONFDIR:-/etc/gumctl}"
    local destdir="${DESTDIR:-}"
    local bin_dest="${destdir}${prefix}/bin"
    local share_dest="${destdir}${prefix}/share/gumctl"
    local conf_dest="${destdir}${sysconfdir}"

    echo "==> Installing gumctl system-wide to ${prefix} (multi-user ready)..."
    as_root install -d -m 0755 "$bin_dest" "${share_dest}/lib" "${share_dest}/modules" "${share_dest}/etc" "$conf_dest"

    install_copy_if_diff_path 0755 "${GUMCTL_SHARE_DIR}/bin/gumctl" "${bin_dest}/gumctl"

    for libf in "${GUMCTL_SHARE_DIR}"/lib/*.sh; do
        install_copy_if_diff_path 0644 "$libf" "${share_dest}/lib/$(basename "$libf")"
    done

    for mod in "${GUMCTL_SHARE_DIR}"/modules/*.sh; do
        install_copy_if_diff_path 0644 "$mod" "${share_dest}/modules/$(basename "$mod")"
    done

    install_copy_if_diff_path 0644 "${GUMCTL_SHARE_DIR}/etc/gumctl.conf" "${share_dest}/etc/gumctl.conf"

    if [[ -f "${GUMCTL_SHARE_DIR}/completions/gumctl.fish" ]]; then
        as_root install -d -m 0755 "${destdir}${prefix}/share/fish/vendor_completions.d"
        install_copy_if_diff_path 0644 "${GUMCTL_SHARE_DIR}/completions/gumctl.fish" \
            "${destdir}${prefix}/share/fish/vendor_completions.d/gumctl.fish"
    fi

    if [[ ! -f "${conf_dest}/gumctl.conf" ]]; then
        as_root install -m 0644 "${GUMCTL_SHARE_DIR}/etc/gumctl.conf" "${conf_dest}/gumctl.conf"
    elif ! cmp -s "${GUMCTL_SHARE_DIR}/etc/gumctl.conf" "${conf_dest}/gumctl.conf"; then
        as_root install -m 0644 "${GUMCTL_SHARE_DIR}/etc/gumctl.conf" "${conf_dest}/gumctl.conf"
    fi

    log_action "INSTALL_SYSTEM: prefix=$prefix"
    echo "✔ gumctl installed to ${bin_dest}/gumctl"
}

gumctl_uninstall_system() {
    local prefix="${PREFIX:-/usr/local}"
    local destdir="${DESTDIR:-}"
    echo "==> Removing gumctl from ${prefix}..."
    as_root rm -f "${destdir}${prefix}/bin/gumctl"
    as_root rm -f "${destdir}${prefix}/share/fish/vendor_completions.d/gumctl.fish"
    as_root rm -rf "${destdir}${prefix}/share/gumctl"
    log_action "UNINSTALL_SYSTEM: prefix=$prefix"
    echo "✔ Removed gumctl from ${prefix}"
}

run_gumctl_install() {
    local sub="${1:---all}"
    case "$sub" in
        --all | "")
            gumctl_install_deps
            provision_btrfs_subvolumes_and_fstab
            gumctl_install_system
            ;;
        --deps | deps) gumctl_install_deps ;;
        --system | --install | system) gumctl_install_system ;;
        --btrfs | btrfs) provision_btrfs_subvolumes_and_fstab ;;
        --uninstall | uninstall) gumctl_uninstall_system ;;
        -h | --help | help)
            cat <<EOF
Usage: gumctl install [OPTION]

Options:
  --all         Install all dependencies (pacman + AUR/lazy-snapper), provision Btrfs subvolumes, and install gumctl (default)
  --deps        Install required packages (gum, fzf, snapper, topgrade, chezmoi, mise, lostfiles, pacman-contrib, flatpak, lazy-snapper)
  --system      Install gumctl files system-wide to /usr/local and /etc/gumctl
  --btrfs       Provision top-level /@snapshots (/.snapshots) & /@docker (/var/lib/docker) + /etc/fstab
  --uninstall   Remove gumctl from /usr/local
EOF
            ;;
        *)
            echo "Unknown install option: $sub" >&2
            return 1
            ;;
    esac
}
