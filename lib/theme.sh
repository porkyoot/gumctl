#!/usr/bin/env bash
# lib/theme.sh — Catppuccin Mocha / Caelestia Aesthetic for Charm Gum
set -euo pipefail

# Catppuccin Mocha Palette
export C_ROSEWATER="#f5e0dc"
export C_FLAMINGO="#f2cdcd"
export C_PINK="#f5c2e7"
export C_MAUVE="#cba6f7"
export C_RED="#f38ba8"
export C_MAROON="#eba0ac"
export C_PEACH="#fab387"
export C_YELLOW="#f9e2af"
export C_GREEN="#a6e3a1"
export C_TEAL="#94e2d5"
export C_SKY="#89dceb"
export C_SAPPHIRE="#74c7ec"
export C_BLUE="#89b4fa"
export C_LAVENDER="#b4befe"
export C_TEXT="#cdd6f4"
export C_SUBTEXT1="#bac2de"
export C_SUBTEXT0="#a6adc8"
export C_OVERLAY1="#7f849c"
export C_SURFACE2="#585b70"
export C_SURFACE1="#45475a"
export C_SURFACE0="#313244"
export C_BASE="#1e1e2e"
export C_MANTLE="#181825"
export C_CRUST="#11111b"

# Configure Charm Gum environment defaults
export GUM_CHOOSE_CURSOR_FOREGROUND="$C_MAUVE"
export GUM_CHOOSE_HEADER_FOREGROUND="$C_LAVENDER"
export GUM_CHOOSE_ITEM_FOREGROUND="$C_TEXT"
export GUM_CHOOSE_SELECTED_FOREGROUND="$C_TEAL"

export GUM_CONFIRM_PROMPT_FOREGROUND="$C_LAVENDER"
export GUM_CONFIRM_SELECTED_BACKGROUND="$C_MAUVE"
export GUM_CONFIRM_SELECTED_FOREGROUND="$C_CRUST"
export GUM_CONFIRM_UNSELECTED_BACKGROUND="$C_SURFACE0"
export GUM_CONFIRM_UNSELECTED_FOREGROUND="$C_TEXT"

export GUM_INPUT_CURSOR_FOREGROUND="$C_MAUVE"
export GUM_INPUT_PROMPT_FOREGROUND="$C_SAPPHIRE"
export GUM_INPUT_BORDER_FOREGROUND="$C_SURFACE2"

export GUM_FILTER_INDICATOR_FOREGROUND="$C_MAUVE"
export GUM_FILTER_MATCH_FOREGROUND="$C_TEAL"
export GUM_FILTER_HEADER_FOREGROUND="$C_LAVENDER"
export GUM_FILTER_PROMPT_FOREGROUND="$C_SAPPHIRE"

export GUM_SPIN_SPINNER="dot"
export GUM_SPIN_SPINNER_FOREGROUND="$C_MAUVE"
export GUM_SPIN_TITLE_FOREGROUND="$C_TEXT"

ui_banner() {
    local user_ctx="${USER:-unknown}"
    local host_ctx
    host_ctx="$(uname -n 2>/dev/null || echo "workstation")"

    gum style \
        --border rounded \
        --border-foreground "$C_MAUVE" \
        --foreground "$C_TEXT" \
        --margin "0 1" \
        --padding "0 3" \
        --align center \
        "$(gum style --foreground "$C_MAUVE" --bold "gumctl · Declarative System Controller")" \
        "$(gum style --foreground "$C_SUBTEXT0" --italic "Catppuccin Mocha / Caelestia · user: ${user_ctx}@${host_ctx}")"
}

ui_section() {
    local title="$1"
    local subtitle="${2:-}"
    if [[ -n "$subtitle" ]]; then
        gum style \
            --border normal \
            --border-foreground "$C_SURFACE2" \
            --padding "0 2" \
            --margin "0 1" \
            "$(gum style --foreground "$C_LAVENDER" --bold "$title")" \
            "$(gum style --foreground "$C_SUBTEXT0" "$subtitle")"
    else
        gum style \
            --border normal \
            --border-foreground "$C_SURFACE2" \
            --padding "0 2" \
            --margin "0 1" \
            "$(gum style --foreground "$C_LAVENDER" --bold "$title")"
    fi
}

ui_info() {
    gum log --level info "$@"
}

ui_ok() {
    gum style --foreground "$C_GREEN" "✔ $*"
}

ui_warn() {
    gum log --level warn "$@"
}

ui_err() {
    gum log --level error "$@"
}

ui_choose() {
    local header="$1"
    shift
    gum choose --header "$header" --cursor "▸ " "$@"
}

ui_confirm() {
    local prompt="$1"
    gum confirm "$prompt"
}

ui_pause() {
    echo ""
    gum style --foreground "$C_OVERLAY1" "Press [Enter] to return to menu..."
    read -r _
}

# Shared interactive menu loop: ui_module_menu TITLE SUBTITLE PROMPT DISPATCH_FN ITEM...
ui_module_menu() {
    local title="$1"
    local subtitle="$2"
    local prompt="$3"
    local dispatch_fn="$4"
    shift 4
    local choice
    while true; do
        clear
        ui_banner
        ui_section "$title" "$subtitle"
        choice="$(ui_choose "$prompt" "$@" "← Back to main menu")" || break
        [[ "$choice" == "← Back"* ]] && break
        "$dispatch_fn" "$choice"
    done
}
