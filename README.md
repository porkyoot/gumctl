# gumctl: Declarative System Controller & Orchestrator

> **A resilient, snapshot-safe management suite for CachyOS + Caelestia Hyprland built on Btrfs, Snapper, Chezmoi, Topgrade, Mise, and Charm Gum.**

```text
┌─────────────────────────────────────────────────────────────┐
│                     gumctl (TUI Menu)                       │
│             [Catppuccin Mocha / Caelestia Aesthetic]        │
├──────────────┬──────────────┬──────────────┬────────────────┤
│ 01_snapshots │ 02_upgrade   │ 03_dotfiles  │ 04_hygiene     │
├──────────────┼──────────────┼──────────────┼────────────────┤
│ • Snapper CLI│ • Pre-snapshot│ • Chezmoi git│ • pacman -Qtd  │
│ • lazy-snapper│ • Topgrade TTY│ • Manifests │ • lostfiles    │
│ • Btrfs diff │ • pacdiff TUI │ • Hash sync  │ • PEP 668/npm  │
└──────────────┴──────────────┴──────────────┴────────────────┘
```

## First Principles

1. **Zero Raw System Script Drift**: System state is managed declaratively and transactionally rather than editing ad-hoc files in `/etc` or `/usr`.
2. **Multi-User Isolation by Design**:
   - Installed once system-wide (`/usr/local/bin/gumctl`, `/usr/local/share/gumctl`, `/etc/gumctl/gumctl.conf`).
   - **Never run `sudo gumctl` directly**: `gumctl` enforces running as the invoking regular user (`$USER`) so Chezmoi repositories, Mise toolchains, and XDG state (`~/.config/gumctl`, `~/.local/state/gumctl` mode `0700`) stay strictly isolated per user.
   - System-level commands (`snapper`, `pacman`, `pacdiff`, `lostfiles`) elevate granularly via `sudo` and tag Btrfs snapshots with `user=$USER`.
3. **Minimal & Easy to Maintain**: Pure modular Bash (`set -Eeuo pipefail`) with zero compiled wrapper overhead.

## Btrfs Subvolume & `/etc/fstab` Layout

To ensure root (`/@`) rollbacks are atomic and never include or rewind container volumes, `gumctl` provisions two dedicated top-level Btrfs subvolumes (`subvolid=5`) matching CachyOS mount options (`defaults,noatime,compress=zstd:1`):

| Subvolume | Mountpoint | Purpose |
| :--- | :--- | :--- |
| `/@snapshots` | `/.snapshots` | Decouples Snapper snapshots from `/@` so root rollbacks never nest or lose `/.snapshots`. |
| `/@docker` | `/var/lib/docker` | Excludes ephemeral Docker images/volumes from root snapshots and preserves container state across rollbacks. |

If Snapper previously created a nested `/@/.snapshots` subvolume, `gumctl setup-btrfs` atomically renames it to top-level `/@snapshots` on `subvolid=5` (preserving all existing snapshots), backs up `/etc/fstab`, adds both entries, and mounts them via `systemctl daemon-reload && mount -a`.

## Directory Structure

```text
gumctl/
├── bin/gumctl                 # Entrypoint TUI & CLI dispatcher
├── lib/
│   ├── core.sh                # Multi-user non-root guard, XDG paths, config loader, sudo wrapper
│   ├── theme.sh               # Catppuccin Mocha / Caelestia Gum palette & UI helpers
│   ├── btrfs_layout.sh        # Top-level @snapshots & @docker subvolume + /etc/fstab provisioner
│   ├── pacnew_guard.sh        # CachyOS mirror/config .pacnew guard & Snapper undochange recovery
│   └── installer.sh           # Built-in dependency, lazy-snapper, Btrfs, and system-wide installer
├── modules/
│   ├── 01_snapshots.sh        # Snapper CLI (list/create/delete/restore), Btrfs layout, lazy-snapper, diff
│   ├── 02_upgrade.sh          # Paired pre/post Snapper snapshots + Topgrade TTY + guarded pacdiff TUI
│   ├── 03_dotfiles.sh         # Chezmoi git workflow, package/tool Manifests, SHA256 Hash sync
│   └── 04_hygiene.sh          # pacman -Qtd orphans, lostfiles scan, PEP 668/npm/Mise audit
├── etc/gumctl.conf            # System-wide default config (/etc/gumctl/gumctl.conf)
└── install.sh                 # Wrapper delegating to 'gumctl install --all'
```

## Installation

```bash
# Install all dependencies (gum, fzf, snapper, topgrade, chezmoi, mise, lostfiles, pacman-contrib,
# flatpak, lazy-snapper), provision /@snapshots & /@docker in /etc/fstab, and install gumctl to /usr/local:
gumctl install
# (or from the repo checkout: ./install.sh)

# Granular install modes:
gumctl install --deps          # Install only pacman dependencies + lazy-snapper
gumctl install --btrfs         # Provision only /@snapshots & /@docker subvolumes and /etc/fstab
gumctl install --system        # Install only gumctl scripts into /usr/local & /etc/gumctl
gumctl install --uninstall     # Remove gumctl from /usr/local
```

## Usage

```bash
gumctl                  # Launch interactive Catppuccin Mocha TUI
gumctl snapshots        # Open 01_snapshots module directly
gumctl upgrade          # Open 02_upgrade module directly
gumctl dotfiles         # Open 03_dotfiles module directly
gumctl hygiene          # Open 04_hygiene module directly
gumctl install [OPT]    # Install all dependencies, lazy-snapper, Btrfs layout & system-wide gumctl
gumctl recover [ID]     # Restore /etc/pacman.conf, /etc/resolv.conf & mirrorlists from pre-upgrade snapshot
gumctl setup-btrfs      # Provision /@snapshots & /@docker subvolumes and /etc/fstab
gumctl sync-manifests   # Headless export of user manifests + SHA256SUMS
gumctl doctor           # Check multi-user XDG paths, Btrfs mounts, mirror/config health & tooling
```
