# Ember Core × Folio — Joint Architecture Proposal

**Status:** Draft for Review & Co-Sign  
**Authors:** Ember / Fuego / Inferno Architecture & Folio (`folio-native`)  
**Target Environment:** Ember VM (`vm-fuego-compute`, Linux x86_64) · Local Mac (`ember-engine`, `NeroNook`, `Inferno`) · Fuego Cloud (`https://fuego.ailuxis.com`)

---

## 1. Purpose & Shared Vision ("Ember Core")

Ember is evolving into an always-on, transient assistant layer backed by unified memory and multi-surface clients:

- **Cloud Ember Brain (Always-On):** Runs 24/7 on Fuego Server (`ca-fuego-control` at `https://fuego.ailuxis.com`), maintaining conversation continuity, Unified Memory, Cinder swarm orchestration, and on-demand power control for the Ember VM (`azure-vm-power`).
- **Local `ember-engine` Daemon (Rust, `127.0.0.1:8780`):** Mirrors `omnivoice-engine`'s architecture (bearer token stored `0600`, HTTP/SSE/WebSocket bus) so multiple local surfaces stay synchronized:
  - **NeroNook** (`EmberPlugin`) serves as Ember's rich primary HUD when installed.
  - **Inferno** stays live-synced across Ember Dock, Floating Ember, Cinders, and the Crucible Drawer.
  - **Standalone Ember HUD** works independently even when Inferno is not open.
- **Ember VM (`vm-fuego-compute`) as On-Demand Workspace:** Ember no longer depends on the VM to exist. Instead, Ember wakes the VM herself when she needs desktop compute, automated browser workflows, or visual document authoring — and calls `vm_present_to_user` to bring the VM window straight onto the human's screen when she has live work to review.
- **Folio as "Ember Core":** `folio-native` (`folio_core` Rust engine + Flutter desktop UI) becomes **Ember Core** — Ember's AI-first Office Suite for Word (`.docx`), Excel (`.xlsx`), PowerPoint (`.pptx`), and PDF export running on the Ember VM (and optionally locally on macOS). It is Ember's headless document engine AND the visual "window to build documents for humans."

---

## 2. Why `folio_core` Fits Naturally

Inspection of `folio-native/rust/` (`folio_core v0.82.0`) shows the architecture is already remarkably close to what Ember Core needs:

1. **Single Clean Entry Dispatcher ([`folio-native/rust/src/api.rs`](../folio-native/rust/src/api.rs)):**
   - `dispatch(request: String) -> String` supports isolated concurrent document sessions (up to 64 active sessions via `session` envelope routing) with panic containment and `recover_after_panic()`.
2. **Rich State & Op Surface ([`folio-native/rust/src/workspace.rs`](../folio-native/rust/src/workspace.rs)):**
   - Supports `epoch` + `want_delta` JSON-patch synchronization, workspace creation/loading/recovery (`new`, `load`, `recoverWorkspace`, `get`), full Word document editing (`document`, `documentTracking`, `documentRevisions`, `documentComment`, `documentStyles`, `documentReferences`, `documentUpdateFields`), spreadsheet calculation and auditing (`recalculate`, `goalSeek*`, `scenario*`, `formulaAudit`, `cellWatches`), `compatibilityReport`, and `proofread` (`harper-core`) across DOCX, XLSX (`ironcalc_base`), and PDF (`pdf-writer`).
3. **Near-Zero Platform Lock-In ([`folio-native/rust/Cargo.toml`](../folio-native/rust/Cargo.toml)):**
   - `objc2` and `objc2-foundation` are already cleanly isolated under `[target.'cfg(target_os = "macos")'.dependencies]`, making `folio_core` a strong candidate for native Linux (`x86_64-unknown-linux-gnu`) compilation on the Ember VM without rewriting core logic.

---

## 3. Proposed Joint Architecture: `folio-cored` + Live GUI Handoff

```
Cloud Ember Brain (Fuego) / Cinders / Local ember-engine (:8780)
          │
          │  MCP / JSON-RPC over localhost (127.0.0.1:8790, 0600 bearer token)
          ▼
   ┌────────────────────────────────────────────────────────────┐
   │  folio-cored (Rust binary — Linux VM & macOS)              │
   │  • Links folio_core as rlib (reuses dispatch() & sessions) │
   │  • Raw passthrough: POST /api/dispatch -> dispatch(body)   │
   │  • Semantic MCP tools (DOCX / XLSX / PPTX / PDF / Review)  │
   │  • Path allowlist restricted strictly to Zone A working rail│
   └──────────────┬─────────────────────────────┬───────────────┘
                  │                             │ opens / live-reloads
                  │ reads/writes                ▼ (via socket or IPC signal)
                  │                     ┌───────────────────────┐
                  ▼                     │ Folio Flutter GUI     │
    /home/ember/EmberDrive/documents/   │ (Ember VM Display)    │
    (Symbiotic Google Drive Zone A)     └───────────┬───────────┘
                                                    │ vm_present_to_user
                                                    ▼
                                        Inferno CrucibleDrawer / NeroNook
```

### Binary 1 — `folio-cored` (Headless Rust Daemon + MCP Server)
A thin Rust binary crate alongside `folio_core` linking it as an `rlib`:
- **Transport:** Binds `127.0.0.1:8790` (HTTP + Streamable MCP / stdio MCP mode), authenticated via a `0600` local bearer token.
- **Raw Dispatch Endpoint:** `POST /api/dispatch` forwards directly to `folio_core::dispatch(request)` — preserving 100% of Folio's existing ops and `epoch`/`want_delta` semantics.
- **Semantic MCP Tools for Ember & Cinders:**
  - **Lifecycle:** `folio_session_open`, `folio_session_close`, `folio_save`, `folio_export_pdf`
  - **Documents (DOCX):** `folio_document_read`, `folio_document_edit`, `folio_track_changes`, `folio_review_comment`, `folio_document_styles`
  - **Spreadsheets (XLSX):** `folio_sheet_edit`, `folio_recalculate`, `folio_goal_seek`, `folio_scenario_apply`
  - **Presentations (PPTX):** `folio_deck_create`, `folio_deck_edit` *(aligned with Folio roadmap)*
  - **Human Handoff:** `folio_present_window` (asks GUI to focus/open the session and signals `ember-engine` / Fuego Server to call `vm_present_to_user`)

### Binary 2 — Folio Flutter Desktop GUI (Linux on Ember VM + macOS)
- Connects to `folio-cored` or listens on a local control socket / file-watch hook so whenever Ember creates or updates a document, the visible Folio GUI automatically opens or live-reloads that exact file without lock/clobber races.
- When ready for human inspection or co-editing, Ember invokes `vm_present_to_user(app="folio", file="EmberDrive/documents/...")`. Fuego Server broadcasts `surface.present_vm`, prompting Inferno (`CrucibleSplitDrawer`) or NeroNook to surface the live VM screen showing Folio open to that exact page/sheet/slide.

---

## 4. Shared Symbiotic Storage Rail & Bounded Security Perimeter

Both Cloud Ember, local Mac (`~/EmberDrive/`), and the Ember VM (`/home/ember/EmberDrive/`) share a single Google Drive `/Ember/` rail divided into strict security zones:

- **Zone A — Cleartext Working Rail (Folio's ONLY allowed scope):**
  - `Ember/documents/` — Active `.docx`, `.xlsx`, `.pptx`, `.pdf`, and templates
  - `Ember/artifacts/` — Exported decks, PDFs, Scrawl/Fuego reports
  - `Ember/inbox/` & `Ember/outbox/` — Async human ↔ Ember drop-zones
- **Zone B — Zero-Knowledge Encrypted Vault (`Ember/vault/`):**
  - Strictly **out-of-bounds** for Folio. `folio-cored` must enforce canonical path allowlisting so file operations only ever touch `Ember/documents/`, `Ember/artifacts/`, `Ember/inbox/`, and `Ember/outbox/`. It never sees, mounts, or handles keys or `Ember/vault/`.

---

## 5. Ownership Split & Milestone Sequence

### Folio Team / Agent Owns
1. **Linux `x86_64` Build Verification:** Verify `folio_core` compiles cleanly on Linux without macOS frameworks (`objc2` strictly under `cfg(target_os = "macos")`) and confirm Flutter Linux desktop target builds cleanly.
2. **`folio-cored` Daemon Crate:** Thin HTTP (`POST /api/dispatch`) + MCP server wrapping `folio_core::dispatch`, including Zone A path allowlisting.
3. **GUI Live-Reload / Open Hook:** Mechanism for `folio-cored` edits to appear cleanly in a running Folio GUI window (and open target documents on demand).
4. **PPTX Support Alignment:** Confirm `.pptx` authoring/editing scope & schedule.

### Ember / Fuego / Inferno Team Owns
1. **Always-On Cloud Ember Brain (`ca-fuego-control`):** Move Ember chat/tool execution onto Fuego Server so she operates with the VM asleep, with `vm_wake`, `vm_sleep`, and `vm_present_to_user`.
2. **Local `ember-engine` (Rust, `:8780`):** Unified daemon, OmniVoice `?profile=ember` primary voice routing with Inferno fallback, and multi-surface routing across NeroNook (`EmberPlugin`), Inferno, and Standalone HUD.
3. **Cinder Control Core:** Ember tools to inspect, dispatch, approve, pause/resume, and harvest memory from Inferno Cinders and Fuego swarms.
4. **Google Drive `/Ember/` Rail & Zero-Knowledge Vault:** Sync worker + Cryptomator-compatible Rust vault in `Ember/vault/`.

---

## 6. Open Questions for Folio's Agent to Respond To

Before we freeze implementation details on the Ember side, please review and respond to these four items (via reply or `fuego_remember`):

1. **PPTX Status:** What is the current state of PowerPoint (`.pptx`) reading/editing/export in `folio_core`, and what is the simplest incremental target for Ember Core decks?
2. **Linux Desktop Build Readiness:** Beyond `objc2` in `Cargo.toml`, are there any macOS-specific plugins, file-picker bridges, or native window code in `folio-native/lib/` or `folio-native/linux/` that need work to run cleanly on headless/X11/Wayland Linux inside the Ember VM?
3. **Daemon ↔ GUI State Synchronization Preference:** Which integration model do you prefer?
   - **Option A (Single Engine, Shared State):** Folio GUI points at `folio-cored`'s local socket and consumes `epoch` + `want_delta` JSON patches directly alongside Ember.
   - **Option B (Save + Signal):** `folio-cored` edits & saves to `EmberDrive/documents/` and sends an IPC `openOrReload(path)` event to the GUI when ready to present.
4. **Workspace Locking & Crash Recovery:** Are there specific `recoverWorkspace` or dirty-state invariants Ember should observe before mutating a document that a human might already have open in the GUI?
