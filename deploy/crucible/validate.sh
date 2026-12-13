#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

for script in install.sh folio-rune-hud.sh validate.sh; do
    [[ -f $script && -x $script ]] || { echo "FAIL: missing or non-executable $script" >&2; exit 1; }
done
for script in *.sh; do
    bash -n "$script"
    echo "PASS bash -n $script"
done
python3 -m json.tool ember-tools.json >/dev/null
echo "PASS JSON syntax ember-tools.json"

python3 - <<'PY'
import configparser
import json
from pathlib import Path
import re
import shlex
import sys

def require(condition, message):
    if not condition:
        sys.exit("FAIL: " + message)

def unique_keys(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate JSON key {key!r}")
        result[key] = value
    return result

allowed = ["Ember/" + name for name in ("documents", "artifacts", "inbox", "outbox")]
vault = "/srv/ember/Ember/vault"
expected_tools = {
    "folio_workspace_open", "folio_workspace_status",
    "folio_write_patch", "folio_write_lens", "folio_write_fork",
    "folio_sheet_cells", "folio_sheet_fork_layer", "folio_sheet_run_notebook",
    "folio_stage_sync", "folio_stage_branch_add",
    "folio_dispatch_audit_draft", "folio_dispatch_crystallize",
    "folio_draw_from_code", "folio_draw_embed", "folio_swarm_dispatch",
}
manifest = json.loads(Path("ember-tools.json").read_text(), object_pairs_hook=unique_keys)
require(isinstance(manifest, dict), "expected a registry object")
require(manifest.get("mcpEndpoint") == "http://127.0.0.1:8790/mcp", "MCP endpoint")
require(manifest.get("zonePolicy") == {
    "allowedSubdirs": allowed, "forbiddenSubdirs": ["Ember/vault"],
}, "Zone A/B policy")
tools = manifest.get("tools")
require(isinstance(tools, list) and len(tools) == 15, "expected 15 tool declarations")
for tool in tools:
    require(isinstance(tool, dict) and isinstance(tool.get("name"), str), "tool name")
    name = tool["name"]
    require(tool.get("requiresConfirmation") is (name == "folio_swarm_dispatch"),
            f"invalid confirmation policy for {name}")
require({tool["name"] for tool in tools} == expected_tools, "missing, duplicate or unknown tool")
policy = manifest.get("confirmationPolicy")
mail = policy.get("externalMailSend") if isinstance(policy, dict) else None
require(isinstance(mail, dict) and mail.get("requiresConfirmation") is True,
        "external mail send must require confirmation")
print("PASS registry endpoint, zones, 15 tools, swarm and external mail confirmations")

commands = {
    "folio-mcp": ["--http", "127.0.0.1:8790", "--root", "/srv/ember"],
    "folio-sync": ["daemon", "--listen", "127.0.0.1:8791", "--root", "/srv/ember"],
    "omnidraw-sidecar": ["--listen", "127.0.0.1:8792"],
}
units = sorted(Path(".").glob("*.service"))
require({p.stem for p in units} == set(commands), "missing or unrecognized service file")
inline_secret = re.compile(
    r"\bbearer\s+\S|(?:token|secret|password|api[_-]?key)\s*[\"']?\s*=\s*\S|"
    r"--(?:[\w-]+-)?(?:token|secret|password|api-key)(?:\s|=)|"
    r"\b(?:SetCredential|SetCredentialEncrypted)\s*=", re.IGNORECASE)
for path in units:
    raw = path.read_text()
    require("0.0.0.0" not in raw, f"{path}: wildcard address")
    require(not inline_secret.search(raw), f"{path}: inline credential")
    unit = configparser.ConfigParser(interpolation=None, delimiters=("=",))
    unit.optionxform = str
    with path.open() as src:
        unit.read_file(src)
    service = unit["Service"]
    name = path.stem
    require(shlex.split(service.get("ExecStart", "")) ==
            ["/usr/local/bin/" + name, *commands[name]], f"{path}: command or loopback address")
    for key, value in {
        "Restart": "on-failure", "InaccessiblePaths": vault, "NoNewPrivileges": "yes",
        "ProtectSystem": "strict", "PrivateTmp": "yes",
    }.items():
        require(service.get(key) == value, f"{path}: {key}")
    require("Environment" not in service, f"{path}: unexpected inline environment")
    expected_env = "-/etc/folio/fuego.env" if name == "folio-sync" else None
    require(service.get("EnvironmentFile") == expected_env, f"{path}: EnvironmentFile")
    if name == "omnidraw-sidecar":
        require(service.get("DynamicUser") == "yes" and service.get("User") == name
                and service.get("ReadOnlyPaths") == "/usr/local/bin/" + name
                and "ReadWritePaths" not in service, f"{path}: sidecar sandbox")
    else:
        require(service.get("User") == name and service.get("Group") == "folio-zone-a",
                f"{path}: service identity")
        require(service.get("ReadWritePaths", "").split() == ["/srv/ember/" + p for p in allowed],
                f"{path}: Zone A write paths")
    print(f"PASS {path} loopback, restart, sandbox and credential checks")
PY

echo "PASS all offline checks"
