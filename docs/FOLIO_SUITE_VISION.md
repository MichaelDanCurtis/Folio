# Folio Next — Pure Rust + Rune AI Office Suite Architecture & Vision

> **From a Word/Excel clone to an AI-native Semantic Truth Suite in pure Rust (`folio_core` + Rune GPU UI).**

---

## 1. The Core Thesis: The Unified Semantic Truth Graph

Traditional office suites trap knowledge inside four disconnected silos: dead prose (`.docx`), flat 2D grids (`.xlsx`), screenshot-ridden slide decks (`.pptx`), and amnesia-prone email threads (Outlook). Copying a number from Excel into Word, pasting a chart into PowerPoint, and summarizing it in Outlook creates four copies of the truth that drift out of sync the moment an assumption changes.

**Folio Next** replaces copy-paste with a single, reactive **Semantic Truth Graph** powered by `folio_core` (IronCalc + Harper + OOXML/PDF engines) and rendered natively at 120 Hz on Metal/wgpu by **Rune**:

- Every numeric figure, assumption, claim, chart, and email commitment carries a **cryptographic provenance umbilical** back to its authoritative source cell, notebook execution, or email thread.
- Switching a scenario layer in **Folio Sheet** (e.g., `Base Plan 2027` → `Tariff Shock +15%` → `AI Nearshore Hedge`) immediately propagates across:
  1. **Folio Write** (living assumption chips & claim verification badges)
  2. **Folio Sheet** (GPU onion-skin overlays & inline notebook outputs)
  3. **Folio Stage** (hero KPIs & AI Co-Presenter whisper alerts)
  4. **Folio Dispatch** (the *Outlook Stint* Shadow Reply Simulator catches contradictions before you hit Send)

---

## 2. Pillar I — Folio Write (Word++ with Wholly New Constructs)

Beyond full Microsoft Word parity (styles, sections, columns, headers/footers, nested tables, footnotes, TOC, tracked changes, Harper local proofing, DOCX/PDF export in `folio_core`), **Folio Write** introduces constructs never built into a word processor:

1. **The Dialectic Margin (Adversarial & Evidence Side-Channel):** Instead of passive yellow sticky-note comments, a dedicated right-hand margin runs continuous, scoped AI agents (`Fact Auditor`, `Steelman Critic`, `Legal Counsel`, `Executive Editor`). Every paragraph claim is mapped against attached Sheet models and threads, surfacing steelman counterarguments and missing citations before a human reviewer sees the draft.
2. **Living Assumption Chips:** Inline structured variables (`[Tariff Impact: +15%]`, `[Covenant Floor: 34.0%]`) live inside prose. Clicking or scrubbing a chip forks/switches the underlying IronCalc scenario layer and reflows downstream prose and numbers with one atomic Workspace Undo.
3. **Claim Provenance Umbilicals:** Every derived figure in the document carries a live badge (`🔗 Sheet1!F3 · Verified`) showing the exact formula chain and revision. Stale numbers flash amber rather than silently lying.
4. **Synchronized Audience Lenses:** Author one **Canonical Truth** document and switch lenses instantaneously (`Canonical Truth` ↔ `Board Brief` ↔ `Legal Redline` ↔ `Rust Engineering Spec`). Every lens stays factually bound to the same numeric anchors—no more maintaining four divergent Word files.
5. **Counterfactual Draft Forking:** Ask an agent *"What if we shift 35% of Tier-1 enclosures to Monterrey?"* Folio renders an inline **Variant A vs. Variant B** card directly in the document alongside the live spreadsheet layer fork (`+290 bps margin recovery`), letting you merge both prose and financial model in one click.
6. **Epistemic Confidence & Provenance Heatmaps:** Toggle a translucent overlay that tints sentences by backing: *Green* = deterministic IronCalc/CSV source, *Amber* = external citation, *Violet* = unverified hypothesis needing evidence.
7. **Temporal Playback & Semantic Diff:** Scrub a document timeline not just by character diffs, but by *meaning shifts* ("3:14 PM: Tariff assumption raised from +10% to +15%, reducing projected Q4 margin by 210 bps").
8. **Typed Agent Co-Authoring Protocol:** Agents never mutate text blindly; every proposal passes through `folio_core` revision-guarded patches with deterministic Harper proofing and atomic Undo/Redo.

---

## 3. Pillar II — Folio Sheet (Excel + Jupyter + 3D Onion-Skinning)

**Folio Sheet** unites IronCalc's Excel-compatible calculation engine with **Z-Stack Layered Onion-Skinning** and **Inline Polyglot Jupyter Cells**:

### Layered & Onion-Skinned Spreadsheets (`rune-sheet-layers`)
Think **Photoshop / Figma Layers + 2D Animation Onion-Skinning** inside a high-performance spreadsheet grid:
- **Stackable Layers:** Layer `L0: FY26 Actuals` (ERP Ledger), `L1: Base Plan 2027` (FP&A), `L2: Tariff Shock +15%` (AI Risk Agent), and `L3: AI Nearshore Hedge` (Scenario Synth Agent) sit on the exact same cell coordinates.
- **Four GPU Compositor Modes:**
  1. **Flat:** Classic clean Excel view of the active layer.
  2. **Onion-Skin:** Underlying visible layers render inside each cell as translucent color-tinted ghost chips (`layer_opacity`) alongside percentage deltas (`-4.4%`, `-$3.1M`).
  3. **Delta Heat:** Cells glow proportionally to divergence magnitude against the baseline layer so anomalies pop out in milliseconds.
  4. **Z-Peel 3D:** Offset translucent layer cards visually peel apart along the diagonal Z-axis so you can trace multi-scenario ripple effects across rows and columns at a glance.
- **Layer Algebra & AI Forking:** Click `+ Fork AI Scenario Layer` to branch any assumption without touching the master workbook, test counterfactuals, and collapse/merge winning deltas back to Base.

### Inline Jupyter Notebook Cells Inside the Grid
Instead of exporting CSVs out to a separate JupyterLab browser tab:
- **Anchored Between Rows:** Insert executable code cells (`Rust / IronCalc`, `SQL / Arrow`, `Python / NumPy`, `Luau Sandbox`, `AI Constraint Guardian`) directly below any table row (`after_row`).
- **Live Range Binding:** Cells bind declaratively to named ranges (`🔗 Sheet1!B2:E3`)—changing an upstream Excel cell marks downstream notebook cells `Stale` or auto-reruns them, streaming stdout, covenant assertions, and **GPU vector sparklines** directly inline inside the spreadsheet.

---

## 4. Pillar III — Folio Stage (PowerPoint++ Living Presentation Engine)

**Folio Stage** (`rune-stage`) eliminates dead slide decks and screenshot-pasting:
- **Zero-Screenshot Data Umbilicals:** Every Hero KPI card, chart, and claim bullet binds directly to `Sheet1` layers and `Write` claims. Update an assumption 5 minutes before a board meeting and every slide updates deterministically.
- **Non-Linear Narrative Branching Graph:** Instead of a rigid linear slide list, slides form a directed narrative graph (`Mainline` + `CFO Deep-Dive` + `Risk Detour` + `Tech Appendix`) rendered via `rune::canvas`. During Q&A, click any branch edge (`↳ Covenant risk?`) to jump smoothly to the exact proof slide and return without awkward "let me skip back 18 slides."
- **AI Co-Presenter Whisper Rail:** A private presenter side-rail predicts likely audience objections (*"CFO will ask: Does +15% tariff breach 34%?"*), pre-loads the exact Jump button (`Jump to S2b →`), and alerts you when live workbook metrics shift.

---

## 5. Pillar IV — Folio Dispatch ("The Outlook Stint")

**Folio Dispatch** lets you walk into any Microsoft 365 / Exchange corporate environment using a crisp, familiar Outlook-compatible client—while packing hidden Rust + AI superpowers the corporate server never sees:

### Stealth Corporate Interoperability Architecture
1. **Protocol Adapter Layer (Server sees a standard compliant client):**
   - **Microsoft 365 / Exchange Online:** Native OAuth2 PKCE + Microsoft Graph REST/Delta Sync (`Mail.ReadWrite`, `Calendars.ReadWrite`, `User.Read`) or EWS/IMAP+SMTP+CalDAV where Graph is restricted.
   - **Sidecar Mode (Optional):** Can also run alongside desktop Outlook via AppleScript / COM / `.eml` / local MAPI bridge when corporate Conditional Access pins a specific binary.
   - **Zero Telemetry Leakage:** All AI indexing, contradiction checking, thread crystallization, and local embeddings execute locally or via your private model endpoint—standard MIME/HTML leaves over TLS 1.3 just like Outlook.
2. **Hidden Superpowers Built into Dispatch:**
   - **Shadow Reply Simulator ("Before You Hit Send"):** Cross-checks every number, date, and commitment in your outgoing reply draft against your live **Folio Sheet** and **Folio Write** truth graph. Example caught live: *Draft cites `41.2%` margin while active `Sheet1!F3` computes `36.8%`—one click reconciles the reply before you embarrass yourself in front of the CFO.*
   - **Thread-to-Artifact Crystallizer:** Turn a chaotic 25-message email thread into a structured **Write** brief, an extracted **Sheet** scenario layer, or a **Stage** objection slide in one click.
   - **AI Commitment Ledger:** Automatically splits every thread into `You Owe` vs. `Owed To You` with deadlines and one-click follow-ups.

---

## 6. `RUNE_components` & Crate Layout

| Crate / Path | Role |
|---|---|
| `/Volumes/Main External/Development/RUNE_components/rune-ribbon` | Multi-tier Office suite switcher, contextual command ribbon, and AI Swarm intent bar |
| `/Volumes/Main External/Development/RUNE_components/rune-sheet-layers` | Layered onion-skinning spreadsheet grid + inline Jupyter notebook cells + Z-stack inspector |
| `/Volumes/Main External/Development/RUNE_components/rune-stage` | Living presentation stage + `rune::canvas` branching narrative graph + AI Whisper Rail |
| `folio-rune/` | Unified pure-Rust + Rune desktop app wiring all 4 pillars to `folio_core` (IronCalc + Harper) |
| `folio-native/rust` (`folio_core`) | Core Rust document/workbook/OOXML/PDF/IronCalc/Harper engine |
