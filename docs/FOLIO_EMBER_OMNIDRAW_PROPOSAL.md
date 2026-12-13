# Proposal: Folio + Ember (Dual-Machine Copilot) + OmniDraw 5th Pillar

**OmniPlan Project:** `proj_d4eda078` (`folio-ember-omnidraw-suite`) — Status: `draft` (awaiting `Q1–Q4` decisions before Readiness Gate & Wave 1 dispatch).

---

## 1. Dual-Machine Shared Topology

Folio runs natively on your local macOS workstation (**TheDarkBox**) AND on Ember's Linux workstation (**The Crucible**, `azure-ubuntu-desktop`, `10.42.4.4`, `https://fuego-desktop.curtishome.org/`), connected through the **Fuego v0.2.0 Control Plane** (`https://fuego.curtishome.org` over Cloudflare Zero Trust):

```mermaid
flowchart LR
    subgraph MAC["TheDarkBox · darkbox-inferno (macOS arm64)"]
        FR_MAC["folio-rune (Metal 120Hz)<br/>Write · Sheet · Stage · Dispatch · Draw"]
        ED_MAC["rune-ember-drawer (⌘E)"]
        FM_MAC["folio-mcp + folio-sync"]
        OD_MAC["omnidraw-sidecar (GPL-3.0, 127.0.0.1)"]
    end

    subgraph FUEGO["Fuego v0.2.0 Control Plane (Cloudflare Zero Trust)"]
        EMBER_API["/api/v1/ember/* · /api/v1/memory<br/>/api/v1/attention · /api/v1/computers"]
        SWARM["OmniPlan Master Plan &<br/>Shared Swarm Board"]
    end

    subgraph CRUCIBLE["The Crucible · azure-ubuntu-desktop (10.42.4.4)"]
        FM_CRU["folio-mcp + folio-sync (Headless Daemon)"]
        FR_CRU["folio-rune (1080p Nanobot HUD)"]
        OD_CRU["omnidraw-sidecar (Code & DB ERD)"]
    end

    MAC <-->|"Encrypted .folio Delta Sync + Rich Surfaces"| FUEGO
    CRUCIBLE <-->|"Ember Autonomous Tool Execution + Swarms"| FUEGO
    FR_MAC --- ED_MAC
    FM_MAC --- OD_MAC
    FM_CRU --- OD_CRU
```

### Zero-Overwrite Collaboration Rule
Because Michael and Ember may edit the same `.folio` bundle concurrently across TheDarkBox and The Crucible:
- **Sheet conflicts** materialize automatically as a new tinted **Ember Scenario Layer** (`onion-skin`) rather than clobbering your numbers.
- **Write conflicts** materialize as a **Counterfactual Paragraph Fork** in the document with one-click Merge or Keep.

---

## 2. Ember as Folio's Main Driver (O365 Copilot Equivalent + Swarm Dispatcher)

Instead of a bolted-on chat sidebar, Ember gets first-class **Tools (`folio-mcp`)**, **Native UI (`rune-ember-drawer`)**, **Long-Term Memory (`/api/v1/memory`)**, and **Swarm Orchestration**:

| Domain | MCP Tools (`folio-mcp`) | Capability |
|---|---|---|
| **Workspace** | `folio_workspace_open`, `folio_workspace_status` | Open/inspect `.folio` bundles across Write/Sheet/Stage/Dispatch/Draw |
| **Folio Write** | `folio_write_patch`, `folio_write_lens`, `folio_write_fork` | Revision-guarded prose edits, Audience Lens transforms, Counterfactual Forks, Harper proofing |
| **Folio Sheet** | `folio_sheet_cells`, `folio_sheet_fork_layer`, `folio_sheet_run_notebook` | IronCalc formula edits, stacked Onion-Skin layer forks, inline Rust/SQL/Python Jupyter runs |
| **Folio Stage** | `folio_stage_sync`, `folio_stage_branch_add` | Synthesize live KPI decks and CFO/Tech branch detour slides |
| **Folio Dispatch** | `folio_dispatch_audit_draft`, `folio_dispatch_crystallize` | Shadow Reply contradiction checks & thread-to-doc/sheet/deck crystallization |
| **OmniDraw** | `folio_draw_from_code`, `folio_draw_embed` | Generate Code/DB ERDs & embed live-linked diagrams in Write/Sheet/Stage |
| **Swarm & Voice** | `folio_swarm_dispatch`, OmniVoice (`profile=folio`) | Spawn multi-agent OmniPlan/Fuego waves (`omniplan_dispatch_wave`) & voice dictation |

Inside `folio-rune`, toggling **`⌘E`** opens `rune-ember-drawer`, which renders validated **`fuego.rich-surface.v1`** approval cards (e.g., *"Ember wants to send CFO reply / wake Crucible VM / dispatch 3-agent research swarm → [Approve] [Inspect Diff]"*).

---

## 3. OmniDraw (Pillar V — AI Software & Database Diagramming, "Draw In & Out")

OmniDraw brings your `drawio-ai` + `Inferno-DrawIO` stack directly into the suite while keeping **MIT (`folio_core`, `folio-rune`, `RUNE_components`) cleanly isolated from GPL-3.0 (`drawio-ai`)**:

1. **Out-of-Process GPL/MIT Boundary**: `folio-omnidraw-bridge` talks over stdio/loopback MCP to the isolated `drawio-ai` sidecar (`src/agent-bridge/`), translating `.drawio` XML ↔ clean MIT `rune_diagram::DiagramGraph` rendered natively at 120 Hz in `RUNE_components/rune-diagram`.
2. **Code & Database → Diagram**: Analyze TypeScript, JavaScript, Python, Java, C#, Kotlin, Go, SQL DDL, Prisma, Terraform, Docker Compose, and Kubernetes YAML to auto-generate layered architecture diagrams, class graphs, and database ERDs.
3. **Live Code Links & Stale Schema Radar**: When underlying SQL tables or Rust/TS modules change, affected shapes in `rune-diagram` display stale badges and offer one-click AI regeneration.
4. **Bidirectional "Draw In & Out" Across Folio**:
   - **Draw → Write**: Embed live-linked architecture/ERD figures into Word++ documents with automatic captioning and one-click code re-sync.
   - **Draw ↔ Sheet**: Convert database ERDs & cloud topology nodes into Folio Sheet cost/capacity tables, or render IronCalc formula dependency graphs as OmniDraw flowcharts.
   - **Draw → Stage**: Drop live architecture & ERD diagrams into presentation slides with interactive Q&A zoom regions.
   - **Dispatch → Draw**: Crystallize an architecture email thread into a starter `.drawio` diagram.
5. **Format Interoperability**: Full `.drawio`, `.drawio.svg`, `.drawio.png`, Visio `.vsdx`/`.vsd`, Gliffy, yEd `.graphml`, Lucidchart, Miro, CSV import, and `.vsdx`/300-dpi PDF/SVG export via the sidecar.

---

## 4. OmniPlan Master Plan DAG (3 Waves, 8 Tasks)

| Wave | Key | Title | Host | Harness | Ownership Scope |
|---|---|---|---|---|---|
| 1 | `T-01` | Build `folio-mcp` Rust MCP Server over `folio_core` | `darkbox-inferno` | `codex` | `folio-mcp/**` |
| 1 | `T-02` | Build `folio-ember` Fuego Client & Keychain Secret Store | `darkbox-inferno` | `codex` | `folio-ember/**` |
| 1 | `T-03` | Build `RUNE_components/rune-diagram` MIT GPU Vector Canvas | `darkbox-inferno` | `antigravity` | `../RUNE_components/rune-diagram/**` |
| 1 | `T-04` | Build `folio-omnidraw-bridge` Isolated GPL/MIT Sidecar Client | `darkbox-inferno` | `claude` | `folio-omnidraw-bridge/**` |
| 2 | `T-05` | Build `folio-sync` Dual-Machine Revision & Layer Sync Daemon | `darkbox-inferno` | `codex` | `folio-sync/**` |
| 2 | `T-06` | Build `RUNE_components/rune-ember-drawer` Copilot UI Crate | `darkbox-inferno` | `antigravity` | `../RUNE_components/rune-ember-drawer/**` |
| 3 | `T-07` | Wire Pillar V OmniDraw, Ember Drawer & Sync into `folio-rune` | `darkbox-inferno` | `antigravity` | `folio-rune/**` |
| 3 | `T-08` | Deploy Crucible Linux Daemon, OmniDraw Sidecar & Ember Tooling | `azure-cloud-compute` | `claude` | `deploy/crucible/**` |

---

## 5. Four Open Decisions to Confirm Before Publishing Wave 1

1. **`Q1` (Dual-Machine Sync Transport):** **(A)** Fuego Control Plane WebSocket + encrypted blob relay over Cloudflare Zero Trust *(Recommended)*, **(B)** Git-backed `.folio` auto-sync, or **(C)** Tailscale/SSH rsync + CRDT journal?
2. **`Q2` (Ember Autonomy Policy):** **(A)** Autonomous on local `.folio` edits, forks, layers, and email drafts, with 1-click confirmation before sending external mail or dispatching paid swarms *(Recommended)*, or **(B)** Autonomous send for allowlisted internal recipients?
3. **`Q3` (OmniDraw Rendering Mode):** **(A)** Pure-Rust MIT `rune-diagram` GPU canvas backed by isolated `drawio-ai` headless MCP sidecar *(Recommended)*, or **(B)** Embedded webview running draw.io directly inside `folio-rune`?
4. **`Q4` (Crucible Runtime Posture):** Run `folio-mcp` + `folio-sync` as persistent systemd services whenever Crucible (`azure-ubuntu-desktop`) is awake alongside a GUI `folio-rune` build on Crucible's 1080p Nanobot HUD?
