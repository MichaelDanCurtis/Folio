#!/usr/bin/env bash
set -euo pipefail
umask 0022

src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
case "${1:-}" in
    --dry-run) dry_run=1 ;;
    '') dry_run=0 ;;
    *) echo "Usage: $0 [--dry-run]" >&2; exit 2 ;;
esac
(( $# <= 1 )) || { echo "Usage: $0 [--dry-run]" >&2; exit 2; }

run() {
    if (( dry_run )); then
        printf '  %q' "$@"
        printf '\n'
    else
        "$@"
    fi
}

units=(omnidraw-sidecar.service folio-mcp.service folio-sync.service)
base=/srv/ember/Ember
zones=(documents artifacts inbox outbox)
bash "$src/validate.sh"
if (( ! dry_run )); then
    [[ $(uname -s) == Linux && $EUID == 0 && -d /run/systemd/system ]] || {
        echo "Run as root on a Linux host booted with systemd." >&2
        exit 1
    }
    for bin in folio-mcp folio-sync omnidraw-sidecar folio-rune; do
        [[ -f /usr/local/bin/$bin && -x /usr/local/bin/$bin ]] || {
            echo "Install the Linux executable /usr/local/bin/$bin first." >&2
            exit 1
        }
    done
    for path in /srv/ember "$base" "$base/vault" "${zones[@]/#/$base/}"; do
        [[ ! -L $path && ( ! -e $path || -d $path ) ]] || {
            echo "Expected a directory at $path. Resolve the path before installation." >&2
            exit 1
        }
    done
fi

if (( dry_run )) || ! getent group folio-zone-a >/dev/null; then
    run groupadd --system folio-zone-a
fi
for account in folio-mcp folio-sync; do
    if (( dry_run )) || ! getent passwd "$account" >/dev/null; then
        run useradd --system --no-create-home --home-dir /nonexistent \
            --gid folio-zone-a --shell /usr/sbin/nologin "$account"
    fi
done
run mkdir -p "$base"
# The mandatory systemd mask needs an existing path, including on a new host.
if [[ ! -d $base/vault ]]; then
    run mkdir -m 0700 "$base/vault"
fi
for zone in "${zones[@]}"; do
    run install -d -o root -g folio-zone-a -m 2770 "$base/$zone"
done
run mkdir -p /etc/folio /usr/local/bin /etc/systemd/system
run install -C -m 0644 "$src/ember-tools.json" /etc/folio/ember-tools.json
run install -C -m 0755 "$src/folio-rune-hud.sh" /usr/local/bin/folio-rune-hud.sh

changed=()
for unit in "${units[@]}"; do
    dest=/etc/systemd/system/$unit
    if (( dry_run )) || ! cmp -s "$src/$unit" "$dest"; then
        if (( dry_run )) || systemctl is-active --quiet "$unit"; then
            changed+=("$unit")
        fi
        run install -m 0644 "$src/$unit" "$dest"
    fi
done
run systemctl daemon-reload
if (( ${#changed[@]} )); then
    run systemctl try-restart "${changed[@]}"
fi
run systemctl enable --now "${units[@]}"
