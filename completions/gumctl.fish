# completions/gumctl.fish — Fish shell tab-completions for gumctl

complete -c gumctl -f

complete -c gumctl -n "__fish_use_subcommand" -a "snapshots"      -d "Open 01_snapshots module (Snapper, lazy-snapper, Btrfs diff/layout)"
complete -c gumctl -n "__fish_use_subcommand" -a "upgrade"        -d "Open 02_upgrade module (Pre/Post snapshot, Topgrade, pacdiff)"
complete -c gumctl -n "__fish_use_subcommand" -a "dotfiles"       -d "Open 03_dotfiles module (Chezmoi git, Manifests, SHA256 sync)"
complete -c gumctl -n "__fish_use_subcommand" -a "hygiene"        -d "Open 04_hygiene module (Orphans, lostfiles, PEP 668/npm/Mise)"
complete -c gumctl -n "__fish_use_subcommand" -a "setup-btrfs"    -d "Provision top-level /@snapshots & /@docker subvolumes + /etc/fstab"
complete -c gumctl -n "__fish_use_subcommand" -a "sync-manifests" -d "Headless export of per-user package/tool manifests + SHA256SUMS"
complete -c gumctl -n "__fish_use_subcommand" -a "doctor"         -d "Verify multi-user XDG paths, Btrfs mounts, and installed tooling"

complete -c gumctl -s h -l help    -d "Show help message"
complete -c gumctl -s v -l version -d "Show gumctl version"
