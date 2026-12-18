# `gumctl` Guardrails Architecture

`lib/guardrails.sh` implements `gumctl audit [--strict]` and `gumctl clean-docker` (also exposed in `modules/04_hygiene.sh`).

## What `gumctl audit` Enforces

1. **Single tool source on `PATH`** (`_audit_duplicate_path_tools`):
   - Inspects `gumctl`, `globaltheme`, `mise`, and `garde` across `PATH` (ignoring `*/mise/shims/*` dispatchers).
   - Flags duplicate installations (e.g. `/usr/local/bin/gumctl` alongside a `mise` release, or `~/.local/bin/mise` shadowing `/usr/bin/mise`).
2. **Unmanaged user binaries** (`_audit_unmanaged_user_bins`):
   - Flags `~/.local/bin/{mise,pip,pip3,pip3.*}` and non-symlink binaries in `~/.cargo/bin/*` other than `rustup`.
3. **Unowned `/usr/local/bin` scripts** (`_audit_usr_local_scripts`):
   - Flags any binary/script in `/usr/local/bin` not owned by a `pacman` package (excluding `lazy-snapper`).
4. **User-space pollution & bloat** (`_audit_user_pollution`):
   - Flags `pip install --user` packages in `~/.local/lib/python*/site-packages/*`.
   - Flags dangling symlinks in `~/.config/quickshell/caelestia` and `~/.local/state/mise/{trusted,tracked}-configs`.
   - Warns when `~/.local/share/Trash` exceeds `1024 MiB`.
5. **Chezmoi sync integrity** (`_audit_chezmoi_sync`):
   - Flags live target drift (`chezmoi status`) and uncommitted changes in the Chezmoi source repo.
6. **Rootless Docker hygiene** (`_audit_docker_state` & `clean_docker_keep_online_images`):
   - Detects leftover containers, volumes, or local-only images (`len .RepoDigests == 0`).
   - `gumctl clean-docker` prunes containers, volumes, build cache, and local-only images while keeping pulled online registry images intact.

## Quality-Gate Compliance

- `gumctl` is governed by `garde-fou` (`0.7.0`) via `mise.toml` (`mise exec -- garde check --no-cache`).
- All shell scripts follow `set -euo pipefail`, `shfmt -i 4 -ci`, `shellcheck -x`, and `garde-fou.toml` limits (`max_file_lines = 250`, `max_function_lines = 50`, `max_cyclomatic_complexity = 10`, `max_cognitive_complexity = 10`).
