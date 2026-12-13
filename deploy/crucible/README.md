# Folio on The Crucible

The Crucible is Ember’s Linux workstation, `azure-ubuntu-desktop` at `10.42.4.4`. The Nanobot HUD runs in its existing 1920×1080 graphical session. Operators view the desktop through [the Crucible viewer](https://fuego-desktop.curtishome.org/). Fuego owns the computer’s control state. [Fuego control plane](https://fuego.curtishome.org/)

| Component | Local listener | Role |
| --- | --- | --- |
| `folio-mcp.service` | `127.0.0.1:8790/mcp` over HTTP | Exposes 15 workspace tools to the local Ember client |
| `folio-sync.service` | `127.0.0.1:8791` | Syncs Zone A through the outbound Fuego relay connection |
| `omnidraw-sidecar.service` | `127.0.0.1:8792` | Runs the GPL-3.0 diagram engine in a separate process and service account |
| `folio-rune-hud.sh` | Graphical session | Opens Folio after checking the display and Fuego handoff |

## Install on Ubuntu

Run the first two commands from this directory to review the package offline. They require Bash and Python 3 and can run as an ordinary user.

```bash
./validate.sh
./install.sh --dry-run
```

Provision Linux builds in `/usr/local/bin`. The deployment expects these entry points. The installer checks for executable files. Confirm the following arguments with the release you install.

```text
folio-mcp --http 127.0.0.1:8790 --root /srv/ember
folio-sync daemon --listen 127.0.0.1:8791 --root /srv/ember
omnidraw-sidecar --listen 127.0.0.1:8792
folio-rune
```

Use a Linux desktop build of Rune with a backend for the active compositor. The launcher also uses `curl`, `python3-gi` and `gir1.2-gtk-3.0` from Ubuntu. The installer expects GNU coreutils, the system account utilities and systemd as PID 1.

1. Provision `/etc/folio/fuego.env` as a root-owned mode `0600` file when the sync relay requires credentials. Use the relay URL and token variable names supported by the installed sync daemon, one `NAME=value` per line. PID 1 reads this optional file for `folio-sync`. Keep real values in the host’s secret provisioning system.
2. Run `sudo ./install.sh`. It creates the service identities and Zone A directories, copies the three system units to `/etc/systemd/system/`, installs the manifest and HUD launcher, and enables and starts all three services. On repeat installation it restarts active services whose unit contents changed. After rotating credentials or replacing a binary, restart the affected service explicitly.
3. Configure the local Ember tool loader to read `/etc/folio/ember-tools.json`. Connect to the manifest’s MCP endpoint and compare MCP `tools/list` to its 15 entries. The loader must obtain human confirmation before invoking `folio_swarm_dispatch`. The mail integration must obtain separate confirmation for any external send. The two Dispatch tools audit drafts and crystallize threads.

## Zone A and Zone B

Zone A consists of `documents`, `artifacts`, `inbox` and `outbox` under `/srv/ember/Ember/`. MCP and sync have separate Linux identities and share the `folio-zone-a` group. The installer sets those four directories to `root:folio-zone-a`, mode `2770`. Setgid directories and the units’ `0007` umask support group access for new files. Existing file permissions are preserved. Grant the HUD user group access if it needs to open those files directly, then start a new login session.

Zone B is `/srv/ember/Ember/vault`. Every unit masks it with `InaccessiblePaths`, independently of the registry’s forbidden-path declaration. On a fresh host the installer creates an empty mode `0700` directory for the systemd mask. An existing vault keeps its owner, mode and contents. Keep the workspace parents administrator-controlled.

The MCP and sync mount namespaces make the four Zone A paths writable within an otherwise read-only system tree. Each unit has private temporary storage. The sidecar receives diagram requests over loopback, runs under its own dynamic identity and has no Zone A group membership or workspace write grant. Its executable is explicitly read-only. Keep the three service ports local to the VM.

## Nanobot HUD and human handoff

In the Nanobot graphical session, retain its existing `WAYLAND_DISPLAY` or `DISPLAY`. The launcher checks that GDK sees one 1920×1080 output. Rune manages its own window size. A mismatched display exits before the launcher contacts Fuego.

If Fuego requires authentication, provision a mode `0600` header file for the desktop user. Set `FUEGO_HUD_HEADERS` to its path. Use the host’s read-scoped `Authorization` header and, where required, its `CF-Access-Client-Id` and `CF-Access-Client-Secret` headers, one HTTP header per line.

```bash
/usr/local/bin/folio-rune-hud.sh
```

Immediately before launching Rune, the script reads `GET /api/v1/computers` from the Fuego control plane. It requires HTTP 200 and exactly one record whose `hostId` is `azure-ubuntu-desktop` and whose `controlMode` is `agent`. Human control, pause, an ambiguous record, failed authentication, and network or parse errors all defer launch. To hand the desktop back, the operator releases human control in Fuego and reruns the launcher. A human can take control of an already-open window. The check authorizes startup only. Fuego and Nanobot remain responsible for fencing subsequent agent input.

## Operate and verify

```bash
systemctl status folio-mcp folio-sync omnidraw-sidecar
sudo journalctl -b -u folio-mcp -u folio-sync -u omnidraw-sidecar
sudo ss -ltnp '( sport = :8790 or sport = :8791 or sport = :8792 )'
systemctl cat folio-mcp folio-sync omnidraw-sidecar
```

Expect three listening sockets on `127.0.0.1`, with the process and port assignments above. Inspect each running service’s mount namespace to confirm a distinct vault mask. The following check reads mount metadata.

```bash
for unit in folio-mcp folio-sync omnidraw-sidecar; do
    pid=$(systemctl show "$unit" --property=MainPID --value)
    sudo nsenter --target "$pid" --mount -- findmnt --mountpoint /srv/ember/Ember/vault
done
```

For a handoff check, select human control in Fuego and invoke the HUD launcher from the Nanobot session. Expect a deferred launch. Release control to the agent and invoke it again to open Folio. To restart sync after a relay credential change, use `sudo systemctl restart folio-sync`. To take the deployment offline across boots, use `sudo systemctl disable --now folio-mcp folio-sync omnidraw-sidecar`.
