#!/usr/bin/env bash
# lib/btrfs_layout.sh — Declarative Btrfs subvolume (@snapshots, @docker) & /etc/fstab provisioner

# Extract the root Btrfs device (e.g. /dev/mapper/luks-... or UUID=...) from /etc/fstab
get_fstab_root_device() {
    awk '$1 !~ /^#/ && $2 == "/" && $3 == "btrfs" { print $1; exit }' /etc/fstab
}

# Extract base Btrfs mount options from the root entry in /etc/fstab (stripping subvol=... and subvolid=...)
get_fstab_root_opts() {
    local raw_opts
    raw_opts="$(awk '$1 !~ /^#/ && $2 == "/" && $3 == "btrfs" { print $4; exit }' /etc/fstab)"
    if [[ -z "$raw_opts" ]]; then
        printf 'defaults,noatime,compress=zstd:1\n'
        return 0
    fi
    # Remove subvol=[^,]* and subvolid=[^,]*
    local cleaned
    cleaned="$(printf '%s' "$raw_opts" | sed -E 's/(^|,)subvol(id)?=[^,]*//g; s/^,//; s/,$//')"
    if [[ -z "$cleaned" ]]; then
        cleaned="defaults,noatime,compress=zstd:1"
    fi
    printf '%s\n' "$cleaned"
}

check_btrfs_subvol_mounted() {
    local mountpoint="$1"
    local expected_subvol="$2"
    local actual_src
    actual_src="$(findmnt -n -o SOURCE --target "$mountpoint" 2>/dev/null || true)"
    [[ "$actual_src" == *"[/${expected_subvol}]"* ]]
}

check_fstab_has_mount() {
    local mountpoint="$1"
    awk -v mp="$mountpoint" '$1 !~ /^#/ && $2 == mp { found=1; exit } END { exit !found }' /etc/fstab
}

btrfs_layout_status() {
    local root_dev base_opts
    root_dev="$(get_fstab_root_device)"
    base_opts="$(get_fstab_root_opts)"

    printf 'Btrfs Root Device : %s\n' "${root_dev:-NOT FOUND}"
    printf 'Base Mount Opts   : %s\n' "$base_opts"

    if check_fstab_has_mount "/.snapshots" && check_btrfs_subvol_mounted "/.snapshots" "@snapshots"; then
        printf '  [✔] /.snapshots     -> mounted from /@snapshots (in /etc/fstab)\n'
    else
        printf '  [✘] /.snapshots     -> NOT mounted from top-level /@snapshots\n'
    fi

    if check_fstab_has_mount "/var/lib/docker" && check_btrfs_subvol_mounted "/var/lib/docker" "@docker"; then
        printf '  [✔] /var/lib/docker -> mounted from /@docker (in /etc/fstab)\n'
    else
        printf '  [✘] /var/lib/docker -> NOT mounted from top-level /@docker\n'
    fi
}

# Root helper script executed via sudo to atomically provision /@snapshots and /@docker
provision_btrfs_subvolumes_and_fstab() {
    local root_dev base_opts
    root_dev="$(get_fstab_root_device)"
    base_opts="$(get_fstab_root_opts)"

    if [[ -z "$root_dev" ]]; then
        echo "Error: Could not detect a Btrfs '/' entry in /etc/fstab." >&2
        return 1
    fi

    echo "==> Root Btrfs device : $root_dev"
    echo "==> Base mount options: $base_opts"

    # Run the privileged provisioning steps in a single sudo bash transaction
    as_root bash -s -- "$root_dev" "$base_opts" <<'ROOT_EOF'
set -Eeuo pipefail
ROOT_DEV="$1"
BASE_OPTS="$2"

TOP_MNT="$(mktemp -d /run/gumctl-btrfs-top.XXXXXX)"
cleanup() {
    if mountpoint -q "$TOP_MNT" 2>/dev/null; then
        umount "$TOP_MNT" || true
    fi
    rmdir "$TOP_MNT" 2>/dev/null || true
}
trap cleanup EXIT

echo "==> Mounting Btrfs top-level (subvolid=5) to $TOP_MNT..."
mount -t btrfs -o subvolid=5 "$ROOT_DEV" "$TOP_MNT"

# 1. Provision @snapshots top-level subvolume
if [[ ! -d "${TOP_MNT}/@snapshots" ]]; then
    if [[ -d "${TOP_MNT}/@/.snapshots" ]] && [[ "$(stat -c '%i' "${TOP_MNT}/@/.snapshots")" == "256" ]]; then
        echo "==> Migrating existing nested /@/.snapshots subvolume to top-level /@snapshots..."
        if mountpoint -q /.snapshots 2>/dev/null; then
            umount /.snapshots
        fi
        # Atomic Btrfs subvolume rename on subvolid=5 preserves all existing Snapper snapshots!
        mv "${TOP_MNT}/@/.snapshots" "${TOP_MNT}/@snapshots"
        mkdir -p -m 0750 "${TOP_MNT}/@/.snapshots"
    else
        echo "==> Creating top-level Btrfs subvolume /@snapshots..."
        btrfs subvolume create "${TOP_MNT}/@snapshots"
    fi
else
    echo "==> Top-level subvolume /@snapshots already exists."
    # If /@/.snapshots is still an empty nested subvolume, replace it with a plain mountpoint dir
    if [[ -d "${TOP_MNT}/@/.snapshots" ]] && [[ "$(stat -c '%i' "${TOP_MNT}/@/.snapshots")" == "256" ]]; then
        if mountpoint -q /.snapshots 2>/dev/null; then
            umount /.snapshots
        fi
        btrfs subvolume delete "${TOP_MNT}/@/.snapshots"
        mkdir -p -m 0750 "${TOP_MNT}/@/.snapshots"
    fi
fi
chmod 0750 "${TOP_MNT}/@snapshots"

# Ensure /.snapshots mountpoint exists on live root
mkdir -p -m 0750 /.snapshots

# 2. Provision @docker top-level subvolume
if [[ ! -d "${TOP_MNT}/@docker" ]]; then
    echo "==> Creating top-level Btrfs subvolume /@docker..."
    btrfs subvolume create "${TOP_MNT}/@docker"
else
    echo "==> Top-level subvolume /@docker already exists."
fi
chmod 0710 "${TOP_MNT}/@docker"

# If /var/lib/docker already exists on live root (and isn't mounted yet), preserve any existing files
if [[ -d /var/lib/docker ]] && ! mountpoint -q /var/lib/docker 2>/dev/null; then
    if [[ -n "$(ls -A /var/lib/docker 2>/dev/null)" ]]; then
        echo "==> Migrating existing /var/lib/docker contents into /@docker..."
        cp -a /var/lib/docker/. "${TOP_MNT}/@docker/"
        rm -rf /var/lib/docker/*
    fi
fi
mkdir -p -m 0710 /var/lib/docker

# 3. Backup and update /etc/fstab idempotently
FSTAB_CHANGED=0
BACKUP="/etc/fstab.gumctl.bak.$(date '+%Y%m%d-%H%M%S')"

if ! awk '$1 !~ /^#/ && $2 == "/.snapshots" { found=1; exit } END { exit !found }' /etc/fstab; then
    if [[ "$FSTAB_CHANGED" -eq 0 ]]; then
        cp -a /etc/fstab "$BACKUP"
        echo "==> Backed up /etc/fstab to $BACKUP"
        FSTAB_CHANGED=1
    fi
    printf '%-41s %-14s %-7s %s 0 0\n' \
        "$ROOT_DEV" "/.snapshots" "btrfs" "subvol=/@snapshots,${BASE_OPTS}" >> /etc/fstab
    echo "==> Added /.snapshots (subvol=/@snapshots) to /etc/fstab"
fi

if ! awk '$1 !~ /^#/ && $2 == "/var/lib/docker" { found=1; exit } END { exit !found }' /etc/fstab; then
    if [[ "$FSTAB_CHANGED" -eq 0 ]]; then
        cp -a /etc/fstab "$BACKUP"
        echo "==> Backed up /etc/fstab to $BACKUP"
        FSTAB_CHANGED=1
    fi
    printf '%-41s %-14s %-7s %s 0 0\n' \
        "$ROOT_DEV" "/var/lib/docker" "btrfs" "subvol=/@docker,${BASE_OPTS}" >> /etc/fstab
    echo "==> Added /var/lib/docker (subvol=/@docker) to /etc/fstab"
fi

# 4. Reload systemd mount units and mount both subvolumes
systemctl daemon-reload
mount /.snapshots 2>/dev/null || mount -a
mount /var/lib/docker 2>/dev/null || mount -a
chmod 0750 /.snapshots
chmod 0710 /var/lib/docker

echo "==> Active Btrfs mounts:"
findmnt -t btrfs
ROOT_EOF

    log_action "BTRFS_PROVISION: @snapshots -> /.snapshots, @docker -> /var/lib/docker"
}
