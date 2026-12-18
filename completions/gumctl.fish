# completions/gumctl.fish — Fish shell tab-completions for gumctl

complete -c gumctl -f

complete -c gumctl -n "__fish_use_subcommand" -a "snapshots"      -d "Open 01_snapshots module (Snapper, restore, lazy-snapper, Btrfs diff/layout)"
complete -c gumctl -n "__fish_use_subcommand" -a "upgrade"        -d "Open 02_upgrade module (Pre/Post snapshot, Topgrade, guarded pacdiff)"
complete -c gumctl -n "__fish_use_subcommand" -a "dotfiles"       -d "Open 03_dotfiles module (Chezmoi git, Manifests, SHA256 sync)"
complete -c gumctl -n "__fish_use_subcommand" -a "hygiene"        -d "Open 04_hygiene module (Orphans, lostfiles, PEP 668/npm/Mise)"
complete -c gumctl -n "__fish_use_subcommand" -a "install"        -d "Install all dependencies (pacman + lazy-snapper), Btrfs layout & system-wide gumctl"
complete -c gumctl -n "__fish_use_subcommand" -a "recover"        -d "Restore /etc/pacman.conf, /etc/resolv.conf & mirrorlists from pre-upgrade snapshot"
complete -c gumctl -n "__fish_use_subcommand" -a "setup-btrfs"    -d "Provision top-level /@snapshots & /@docker subvolumes + /etc/fstab"
complete -c gumctl -n "__fish_use_subcommand" -a "sync-manifests" -d "Headless export of per-user package/tool manifests + SHA256SUMS"
complete -c gumctl -n "__fish_use_subcommand" -a "audit"          -d "Audit duplicate tools, unowned scripts, dangling links, Trash, Chezmoi & Docker"
complete -c gumctl -n "__fish_use_subcommand" -a "clean-docker"   -d "Prune Docker containers, volumes, cache & local-only images (keep online)"
complete -c gumctl -n "__fish_use_subcommand" -a "doctor"         -d "Verify multi-user XDG paths, Btrfs mounts, mirror/config health & tooling"

complete -c gumctl -n "__fish_seen_subcommand_from install" -a "--all"       -d "Install dependencies, Btrfs layout, and system-wide gumctl (default)"
complete -c gumctl -n "__fish_seen_subcommand_from install" -a "--deps"      -d "Install required pacman packages + lazy-snapper"
complete -c gumctl -n "__fish_seen_subcommand_from install" -a "--system"    -d "Install gumctl files to /usr/local and /etc/gumctl"
complete -c gumctl -n "__fish_seen_subcommand_from install" -a "--btrfs"     -d "Provision /@snapshots & /@docker subvolumes + /etc/fstab"
complete -c gumctl -n "__fish_seen_subcommand_from install" -a "--uninstall" -d "Remove gumctl from /usr/local"

complete -c gumctl -s h -l help    -d "Show help message"
complete -c gumctl -s v -l version -d "Show gumctl version"
