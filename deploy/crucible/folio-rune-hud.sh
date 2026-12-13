#!/usr/bin/env bash
set -euo pipefail

export FOLIO_HOST_ID=azure-ubuntu-desktop
if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
    backend=wayland
elif [[ -n ${DISPLAY:-} ]]; then
    backend=x11
else
    echo "Start this launcher inside the Nanobot graphical session." >&2
    exit 1
fi

# Inspect the existing output. A probe must never switch modes or steal focus.
GDK_BACKEND="$backend" python3 - <<'PY'
import os
import sys
import gi
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk

display = Gdk.Display.open(os.environ.get("WAYLAND_DISPLAY") or os.environ["DISPLAY"])
if display is None or display.get_n_monitors() != 1:
    sys.exit("Expected the dedicated Nanobot session with one active output.")
monitor = display.get_monitor(0)
rect = monitor.get_geometry()
scale = monitor.get_scale_factor()
size = rect.width * scale, rect.height * scale
if size != (1920, 1080):
    sys.exit(f"Nanobot output reports {size[0]}x{size[1]}. Expected 1920x1080.")
PY

headers=(--header 'Accept: application/json' --header 'Cache-Control: no-cache')
if [[ -n ${FUEGO_HUD_HEADERS:-} ]]; then
    [[ -f $FUEGO_HUD_HEADERS && -r $FUEGO_HUD_HEADERS ]] || {
        echo "Cannot read the configured Fuego header file." >&2
        exit 1
    }
    headers+=(--header "@$FUEGO_HUD_HEADERS")
fi

# Use a read-only GET against the control plane. Keep credentials out of argv.
response=$(curl -q --silent --show-error --fail --proto '=https' \
    --connect-timeout 3 --max-time 8 \
    "${headers[@]}" --write-out $'\n%{http_code}' \
    'https://fuego.curtishome.org/api/v1/computers')
if [[ ${response##*$'\n'} != 200 ]]; then
    echo "Fuego did not return HTTP 200. HUD launch deferred." >&2
    exit 1
fi

python3 -c '
import json, os, sys
try:
    computers = json.load(sys.stdin)["computers"]
    if not isinstance(computers, list):
        raise ValueError
    matches = [c for c in computers if c.get("hostId") == os.environ["FOLIO_HOST_ID"]]
    if len(matches) != 1:
        sys.exit("Fuego must identify exactly one computer for this host.")
    mode = matches[0].get("controlMode")
    if mode != "agent":
        label = mode if mode in ("human_control", "paused") else "unknown"
        sys.exit(f"Fuego controlMode is {label}. HUD launch deferred.")
except (ValueError, TypeError, KeyError, AttributeError):
    sys.exit("Invalid Fuego computer list. HUD launch deferred.")
' <<< "${response%$'\n'*}"

exec /usr/local/bin/folio-rune
