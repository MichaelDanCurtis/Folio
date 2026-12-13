use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

mod diagram_bridge;
mod peer_sync;

use folio_ember::rich_surface::{
    ActionImpact, ApprovalDecision, ApprovalPolicy, SurfaceAction, parse_sse_events,
};
use folio_omnidraw_bridge::{
    code_links::{check_stale_links, sha256_hex},
    graph::{DiagramGraph, DiagramNodeKind as BridgeKind},
    xml_codec::to_drawio_xml,
};
use folio_sync::{conflict::MergeOutcome, transport::DeltaFrame, vector_clock::VectorClock};

use rune_exchange::{
    ComposeMailRequest, DeviceCodePrompt, EwsAuthMode, ExchangeAccountConfig,
    ExchangeCalendarEvent, ExchangeContact, ExchangeFolder, ExchangeMessage, ExchangeProtocol,
    ExchangeWorker, MailCommand, MailEvent, MailTipInfo, TokenStore,
};

use rune::{Block, Mark, TextEdit};
use rune_diagram::{DiagramDoc, DiagramEdge, DiagramNode, DiagramNodeKind, StencilCategory};
use rune_ember_drawer::{EmberDrawerState, EmberMessage, EmberSender, RichSurfaceCard};
use rune_ribbon::{
    AiCommandBar, IconKind, RibbonCommand, RibbonGroup, RibbonGroupLayout, RibbonModel, RibbonTab,
    StyleGalleryItem, SuiteMode,
};
use rune_sheet_layers::{
    CellFormatRole, CellRunStatus, CellValue, LayeredSheet, NotebookCell, NotebookLang,
    OnionSkinMode, SheetLayer,
};
use rune_stage::{
    NarrativeTrack, SlideEdge, SlideNode, SlideWidget, StageDeck, WhisperHint, WhisperKind,
};
use serde_json::{Value, json};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Pillar {
    Write,
    Sheet,
    Stage,
    Dispatch,
    Draw,
}

impl Pillar {
    pub fn id(self) -> &'static str {
        match self {
            Self::Write => "write",
            Self::Sheet => "sheet",
            Self::Stage => "stage",
            Self::Dispatch => "dispatch",
            Self::Draw => "draw",
        }
    }

    pub fn from_id(id: &str) -> Self {
        match id {
            "write" => Self::Write,
            "sheet" => Self::Sheet,
            "stage" => Self::Stage,
            "dispatch" => Self::Dispatch,
            "draw" => Self::Draw,
            _ => Self::Write,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AudienceLens {
    Canonical,
    BoardBrief,
    LegalRedline,
    EngineeringSpec,
}

impl AudienceLens {
    pub fn label(self) -> &'static str {
        match self {
            Self::Canonical => "Canonical Truth",
            Self::BoardBrief => "Board Brief",
            Self::LegalRedline => "Legal Redline",
            Self::EngineeringSpec => "Rust Spec",
        }
    }

    pub const ALL: [Self; 4] = [
        Self::Canonical,
        Self::BoardBrief,
        Self::LegalRedline,
        Self::EngineeringSpec,
    ];
}

#[derive(Clone, Debug)]
pub struct ProofingSummary {
    pub issue_count: usize,
    pub sample_suggestion: String,
    pub first_orig: Option<String>,
    pub first_fix: Option<String>,
}

#[derive(Clone, Debug)]
pub struct DialecticNote {
    pub agent: String,
    pub role_badge: String,
    pub accent_hex: u32,
    pub headline: String,
    pub detail: String,
    pub provenance: String,
}

#[derive(Clone, Debug)]
pub struct MailThread {
    pub id: String,
    pub folder: String,
    pub folder_id: String,
    pub sender: String,
    pub sender_email: String,
    pub to_emails: Vec<String>,
    pub cc_emails: Vec<String>,
    pub role: String,
    pub subject: String,
    pub time: String,
    pub unread: bool,
    pub focused: bool,
    pub priority_tag: String,
    pub tag_hex: u32,
    pub has_attachments: bool,
    pub attachment_names: Vec<String>,
    pub is_flagged: bool,
    pub remote_synced: bool,
    pub change_key: Option<String>,
    pub body_lines: Vec<String>,
    pub draft_reply: String,
}

#[derive(Clone, Debug)]
pub struct WorkspaceDoc {
    pub id: String,
    pub filename: String,
    pub format_badge: String,
    pub pillar: Pillar,
    pub subtitle: String,
}

#[derive(Clone, Debug)]
pub struct CommitmentItem {
    pub owner: String,
    pub task: String,
    pub due: String,
    pub inbound: bool,
    pub done: bool,
}

#[derive(Clone, Default, Debug)]
pub struct ScrollTracker(std::sync::Arc<std::sync::Mutex<rune::ScrollPos>>);

impl ScrollTracker {
    pub fn get(&self) -> rune::ScrollPos {
        self.0.lock().map(|g| *g).unwrap_or_default()
    }

    pub fn set(&self, pos: rune::ScrollPos) {
        if let Ok(mut g) = self.0.lock() {
            *g = pos;
        }
    }
}

pub struct FolioApp {
    pub dark_mode: bool,
    pub theme_registry: rune_theme::ThemeRegistry,
    pub theme_studio_open: bool,
    pub zoom_pct: u32,
    pub zoom_f32: f32,
    pub write_scroll: ScrollTracker,
    pub sheet_scroll: ScrollTracker,
    pub stage_scroll: ScrollTracker,
    pub draw_scroll: ScrollTracker,
    pub workspace_path: PathBuf,
    pub workspace_docs: Vec<WorkspaceDoc>,
    pub active_doc_id: String,
    pub left_rail_open: bool,
    pub right_rail_open: bool,
    pub acc_files_open: bool,
    pub acc_outline_open: bool,
    pub acc_lens_open: bool,
    pub acc_harper_open: bool,
    pub acc_sheets_open: bool,
    pub acc_ranges_open: bool,
    pub acc_show_slides_open: bool,
    pub acc_mail_acct_open: bool,
    pub acc_mail_folders_open: bool,
    pub acc_draw_stencils_open: bool,
    pub acc_ai_review_open: bool,
    pub pillar: Pillar,
    pub active_tab_id: String,
    pub ember_open: bool,
    pub show_dialectic_margin: bool,
    pub show_word_nav: bool,
    pub show_word_ruler: bool,
    pub word_read_mode: bool,
    pub active_outline_idx: usize,
    pub bold_active: bool,
    pub italic_active: bool,
    pub underline_active: bool,
    pub strike_active: bool,
    pub doc_highlight: bool,
    pub doc_block_border: bool,
    pub doc_font_family: String,
    pub doc_font_size: f32,
    pub doc_line_height: f32,
    pub doc_margin_px: f32,
    pub doc_align: &'static str,
    pub active_style: String,
    pub doc_extra_table_rows: Vec<(String, String, String, String)>,
    pub clipboard_text: String,
    pub format_painter_armed: bool,
    pub active_sheet_tab: usize,
    pub worksheet_names: Vec<String>,
    pub worksheet_store: Vec<LayeredSheet>,
    pub sheet_clipboard: Option<String>,
    pub sheet_bold: bool,
    pub sheet_italic: bool,
    pub sheet_align: &'static str,
    pub sheet_wrap: bool,
    pub sheet_num_fmt_idx: usize,
    pub sheet_filter_active: bool,
    pub sheet_table_banded: bool,
    pub outlook_focused_only: bool,
    pub outlook_nav_tab: String,
    pub exchange_config: ExchangeAccountConfig,
    pub exchange_connected: bool,
    pub exchange_syncing: bool,
    pub exchange_status_label: String,
    pub exchange_last_sync: Option<String>,
    pub exchange_delta_link: Option<String>,
    pub exchange_error: Option<String>,
    pub exchange_device_prompt: Option<DeviceCodePrompt>,
    pub exchange_pkce_url: Option<String>,
    pub exchange_setup_open: bool,
    pub exchange_folders: Vec<ExchangeFolder>,
    pub exchange_events: Vec<ExchangeCalendarEvent>,
    pub exchange_contacts: Vec<ExchangeContact>,
    pub exchange_mail_tips: Vec<MailTipInfo>,
    pub mail_worker: ExchangeWorker,
    pub ex_email_edit: TextEdit,
    pub ex_tenant_edit: TextEdit,
    pub ex_client_id_edit: TextEdit,
    pub ex_ews_url_edit: TextEdit,
    pub ex_ews_password_edit: TextEdit,
    pub mail_search_edit: TextEdit,
    pub mail_search_query: String,
    pub mail_compose_mode: bool,
    pub mail_compose_to: TextEdit,
    pub mail_compose_cc: TextEdit,
    pub mail_compose_subject: TextEdit,
    pub mail_reply_all: bool,
    pub audience_lens: AudienceLens,
    pub fork_accepted: Option<bool>,
    pub embedded_diagram_in_write: bool,
    pub doc_title: TextEdit,
    pub doc_body: TextEdit,
    pub formula_edit: TextEdit,
    pub mail_reply_edit: TextEdit,
    pub ember_prompt_edit: TextEdit,
    pub folio_session_id: String,
    pub folio_session_sheet_id: String,
    pub status_toast: String,
    pub mail_sent_notice: Option<String>,
    pub ironcalc_eval_margin: String,
    pub ironcalc_eval_rev: String,
    pub harper_summary: ProofingSummary,
    pub dialectic_notes: Vec<DialecticNote>,
    pub sheet: LayeredSheet,
    pub stage: StageDeck,
    pub diagram: DiagramDoc,
    diagram_source_hashes: BTreeMap<String, String>,
    pub sync_clock: VectorClock,
    pub last_sync_summary: String,
    sync_merge: MergeOutcome,
    sync_bundle: PathBuf,
    sync_layer_ids: Vec<String>,
    local_sync_outbox: Vec<DeltaFrame>,
    pending_ember_action: Option<String>,
    pub ember: EmberDrawerState,
    pub mail_folder: String,
    pub selected_mail_id: String,
    pub mail_threads: Vec<MailThread>,
    pub commitments: Vec<CommitmentItem>,
    pub contradiction_fixed: bool,
    pub crystallized_banner: Option<String>,
}

impl FolioApp {
    pub fn new() -> Self {
        static NEXT_SESSION_ID: AtomicUsize = AtomicUsize::new(1);
        let session_id = format!("folio-rune-{}", NEXT_SESSION_ID.fetch_add(1, Ordering::Relaxed));
        let (sheet_id, eval_rev, eval_margin) = seed_ironcalc_via_folio_core(&session_id);
        let initial_prose = "Under the active Tariff Shock (+15%) operating scenario, FY27 Total Net Revenue projects to $39.7M at a 36.8% Gross Margin (-7.8% vs. Base Plan). Despite direct tariff pressure across Q2–Q3 hardware deliveries, our deterministic IronCalc model and 10,000-path Monte Carlo covenant check confirm that P05 downside gross margin remains at 34.2% — comfortably clearing our 34.0% credit facility floor.\n\nEvery numeric figure and summary row in this OmniWrite document maintains a live revision umbilical to Sheet1 in OmniSheet. Clicking the assumption field above or editing any quarterly driver cell in OmniSheet immediately recalculates downstream revenue, margin, EBITDA, OmniShow KPIs, and OmniMail pre-send verification.";
        let harper_summary = run_harper_via_folio_core(
            "Our FY27 gross margin remains resilient under tariff pressure, and our Rust core can definately eliminate manual spreadsheet reconciliation.",
        );

        let sheet = build_initial_sheet(&eval_rev, &eval_margin);
        let worksheet_store = build_initial_worksheets(sheet.clone());
        let worksheet_names = vec![
            "Sheet1 (FY27 Model)".into(),
            "Assumptions".into(),
            "Sensitivity".into(),
            "ERD Schema".into(),
        ];
        let workspace_docs = vec![
            WorkspaceDoc {
                id: "doc_write".into(),
                filename: "FY27_Strategic_Outlook.folio".into(),
                format_badge: ".folio/.docx".into(),
                pillar: Pillar::Write,
                subtitle: "OmniWrite · Board Memo".into(),
            },
            WorkspaceDoc {
                id: "doc_sheet".into(),
                filename: "FY27_Operating_Model.xlsx".into(),
                format_badge: ".xlsx".into(),
                pillar: Pillar::Sheet,
                subtitle: "OmniSheet · 10x10 Model".into(),
            },
            WorkspaceDoc {
                id: "doc_show".into(),
                filename: "FY27_Board_Deck.pptx".into(),
                format_badge: ".pptx".into(),
                pillar: Pillar::Stage,
                subtitle: "OmniShow · 3 Slides".into(),
            },
            WorkspaceDoc {
                id: "doc_draw".into(),
                filename: "Crucible_Truth_Graph.drawio".into(),
                format_badge: ".drawio".into(),
                pillar: Pillar::Draw,
                subtitle: "OmniDraw · 5 Nodes".into(),
            },
        ];
        let initial_formula = sheet.selected_raw_or_formula();
        let mail_threads = build_mail_threads();
        let initial_reply = mail_threads
            .first()
            .map(|m| m.draft_reply.clone())
            .unwrap_or_default();
        let workspace_path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("exports")
            .join(Self::SYNC_WORKSPACE_ID);

        let mut theme_registry = rune_theme::ThemeRegistry::new();
        let theme_cfg_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports/theme.json");
        if theme_cfg_path.exists() {
            let _ = theme_registry.load_config(&theme_cfg_path);
        }
        let initial_dark = theme_registry.active().is_dark;

        let mut exchange_config = ExchangeAccountConfig::default();
        let exchange_cfg_path =
            PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports/omnimail_account.json");
        if exchange_cfg_path.exists()
            && let Ok(loaded) = ExchangeAccountConfig::load_from_path(&exchange_cfg_path)
        {
            exchange_config = loaded;
        }
        let ex_email_edit = TextEdit::new(exchange_config.email.clone());
        let ex_tenant_edit = TextEdit::new(exchange_config.tenant_id.clone());
        let ex_client_id_edit = TextEdit::new(exchange_config.client_id.clone());
        let ex_ews_url_edit = TextEdit::new(exchange_config.ews_url.clone());

        let mut app = Self {
            dark_mode: initial_dark,
            theme_registry,
            theme_studio_open: false,
            zoom_pct: 100,
            zoom_f32: 100.0,
            write_scroll: ScrollTracker::default(),
            sheet_scroll: ScrollTracker::default(),
            stage_scroll: ScrollTracker::default(),
            draw_scroll: ScrollTracker::default(),
            sync_bundle: workspace_path.clone(),
            workspace_path,
            workspace_docs,
            active_doc_id: "doc_write".into(),
            left_rail_open: true,
            right_rail_open: true,
            acc_files_open: true,
            acc_outline_open: true,
            acc_lens_open: true,
            acc_harper_open: true,
            acc_sheets_open: true,
            acc_ranges_open: true,
            acc_show_slides_open: true,
            acc_mail_acct_open: true,
            acc_mail_folders_open: true,
            acc_draw_stencils_open: true,
            acc_ai_review_open: true,
            pillar: Pillar::Write,
            active_tab_id: "home".into(),
            ember_open: false,
            show_dialectic_margin: true,
            show_word_nav: true,
            show_word_ruler: true,
            word_read_mode: false,
            active_outline_idx: 0,
            bold_active: true,
            italic_active: false,
            underline_active: false,
            strike_active: false,
            doc_highlight: false,
            doc_block_border: false,
            doc_font_family: "Aptos".into(),
            doc_font_size: 11.5,
            doc_line_height: 17.5,
            doc_margin_px: 64.0,
            doc_align: "left",
            active_style: "Heading 1".into(),
            doc_extra_table_rows: Vec::new(),
            clipboard_text: String::new(),
            format_painter_armed: false,
            active_sheet_tab: 0,
            worksheet_names,
            sync_layer_ids: worksheet_store
                .iter()
                .map(|sheet| sheet.active().expect("seeded worksheet").id.clone())
                .collect(),
            worksheet_store,
            sheet_clipboard: None,
            sheet_bold: false,
            sheet_italic: false,
            sheet_align: "right",
            sheet_wrap: false,
            sheet_num_fmt_idx: 0,
            sheet_filter_active: false,
            sheet_table_banded: true,
            outlook_focused_only: true,
            outlook_nav_tab: "Mail".into(),
            exchange_config,
            exchange_connected: false,
            exchange_syncing: false,
            exchange_status_label: "Demo Mailbox · Not Connected".into(),
            exchange_last_sync: None,
            exchange_delta_link: None,
            exchange_error: None,
            exchange_device_prompt: None,
            exchange_pkce_url: None,
            exchange_setup_open: false,
            exchange_folders: Vec::new(),
            exchange_events: Vec::new(),
            exchange_contacts: Vec::new(),
            exchange_mail_tips: Vec::new(),
            mail_worker: ExchangeWorker::new_default(),
            ex_email_edit,
            ex_tenant_edit,
            ex_client_id_edit,
            ex_ews_url_edit,
            ex_ews_password_edit: TextEdit::new(""),
            mail_search_edit: TextEdit::new(""),
            mail_search_query: String::new(),
            mail_compose_mode: false,
            mail_compose_to: TextEdit::new(""),
            mail_compose_cc: TextEdit::new(""),
            mail_compose_subject: TextEdit::new(""),
            mail_reply_all: false,
            audience_lens: AudienceLens::Canonical,
            fork_accepted: None,
            embedded_diagram_in_write: false,
            doc_title: TextEdit::new("FY27 Strategic Operating Outlook & Tariff Resilience Memo"),
            doc_body: TextEdit::new(initial_prose).rich(),
            formula_edit: TextEdit::new(initial_formula),
            mail_reply_edit: TextEdit::new(initial_reply),
            ember_prompt_edit: TextEdit::new(""),
            folio_session_id: session_id,
            folio_session_sheet_id: sheet_id,
            status_toast: format!(
                "Zone A /Ember/ Rail Synced · IronCalc {eval_rev} / {eval_margin} · Harper: {}",
                harper_summary.sample_suggestion
            ),
            mail_sent_notice: None,
            ironcalc_eval_margin: eval_margin,
            ironcalc_eval_rev: eval_rev,
            harper_summary,
            dialectic_notes: vec![
                DialecticNote {
                    agent: "Fact Auditor".into(),
                    role_badge: "VERIFIED".into(),
                    accent_hex: 0x107C41,
                    headline: "Sheet1!F8 matches IronCalc".into(),
                    detail: "Every inline figure and summary table cell is bound to Sheet1 Rev #4.".into(),
                    provenance: "Sheet1!F5:F8".into(),
                },
                DialecticNote {
                    agent: "Steelman Critic".into(),
                    role_badge: "CHALLENGE".into(),
                    accent_hex: 0x6D28D9,
                    headline: "Q3 working capital (+14 days)".into(),
                    detail: "Monterrey reshoring raises inventory days in Q3 before Q4 margin recovery.".into(),
                    provenance: "Cell #1 · P05 = 34.2%".into(),
                },
                DialecticNote {
                    agent: "OmniMail Guard".into(),
                    role_badge: "DRIFT".into(),
                    accent_hex: 0xC42B1C,
                    headline: "CFO draft cites stale 41.2% margin".into(),
                    detail: "Switch to OmniMail tab to reconcile draft before hitting Send.".into(),
                    provenance: "Draft #1 vs Sheet1!F8".into(),
                },
            ],
            sheet,
            stage: build_stage_for_layer("Tariff Shock +15%", "$39.7M", "36.8%", "-7.8%"),
            diagram: build_initial_diagram(),
            diagram_source_hashes: BTreeMap::from([
                (
                    "sql/001_workspaces.sql".into(),
                    sha256_hex(include_bytes!("../sql/001_workspaces.sql")),
                ),
                (
                    "sql/002_layers.sql".into(),
                    sha256_hex(include_bytes!("../sql/002_layers.sql")),
                ),
            ]),
            sync_clock: VectorClock::default(),
            last_sync_summary: String::new(),
            sync_merge: MergeOutcome::new(Self::SYNC_WORKSPACE_ID),
            local_sync_outbox: Vec::new(),
            pending_ember_action: None,
            ember: build_initial_ember_state(),
            mail_folder: "Inbox".into(),
            selected_mail_id: "m1".into(),
            mail_threads,
            commitments: vec![
                CommitmentItem {
                    owner: "You → Elena Rostova (CFO)".into(),
                    task: "Send tariff-adjusted FY27 gross margin bridge".into(),
                    due: "Today 4:00 PM".into(),
                    inbound: false,
                    done: false,
                },
                CommitmentItem {
                    owner: "You → Board Audit".into(),
                    task: "Confirm 34.0% debt covenant headroom under P05".into(),
                    due: "Tomorrow 9:00 AM".into(),
                    inbound: false,
                    done: false,
                },
                CommitmentItem {
                    owner: "Marcus Chen (Supply Chain) → You".into(),
                    task: "Deliver Monterrey dual-sourcing unit cost quote".into(),
                    due: "Thu 2:00 PM".into(),
                    inbound: true,
                    done: false,
                },
            ],
            contradiction_fixed: false,
            crystallized_banner: None,
        };
        app.sync_cross_pillar_views();
        app
    }

    pub fn active_layer_metrics(&self) -> (String, String, String, String) {
        let name = self
            .sheet
            .active()
            .map_or("Base Plan", |l| l.name.as_str())
            .to_owned();
        let rev = self
            .sheet
            .composite_cell(4, 5)
            .primary
            .map_or_else(|| "$42.8M".into(), |c| c.display);
        let margin = self
            .sheet
            .composite_cell(7, 5)
            .primary
            .map_or_else(|| "41.2%".into(), |c| c.display);
        let delta = self
            .sheet
            .composite_cell(7, 5)
            .delta_label
            .unwrap_or_else(|| "Baseline".into());
        (name, rev, margin, delta)
    }

    pub fn sync_formula_bar_to_selection(&mut self) {
        self.formula_edit = TextEdit::new(self.sheet.selected_raw_or_formula());
    }

    /// Commits the current Formula Bar edit through `folio_core` IronCalc + updates the active layer cell.
    pub fn commit_formula_bar(&mut self) {
        let raw = self.formula_edit.text.trim().to_owned();
        if raw.is_empty() {
            return;
        }
        let addr = self.sheet.selected_address();
        let req = json!({
            "op": "cells",
            "session": self.folio_session_id,
            "cells": [{"sheetId": self.folio_session_sheet_id, "address": addr, "value": raw}]
        });
        let resp: Value =
            serde_json::from_str(&folio_core::api::dispatch(req.to_string())).unwrap_or_default();
        let display = extract_cell_display(&resp["value"], &self.folio_session_sheet_id, &addr)
            .unwrap_or_else(|| raw.clone());
        let numeric = display
            .trim_start_matches('$')
            .trim_end_matches(['M', '%'])
            .parse::<f64>()
            .ok()
            .or_else(|| raw.parse::<f64>().ok());
        let formula = raw.starts_with('=').then(|| raw.clone());

        let sel = self.sheet.selected;
        if let Some(layer) = self.sheet.active_mut() {
            layer.cells.insert(
                sel,
                CellValue {
                    raw: raw.clone(),
                    display: display.clone(),
                    numeric,
                    formula,
                    provenance: Some("User / IronCalc".into()),
                    role: CellFormatRole::Normal,
                },
            );
            // Cascade IronCalc-computed FY27 totals for the edited row only.
            if self.active_sheet_tab == 0 && sel.0 == 4 && (1..=4).contains(&sel.1) {
                if let Some(f5_raw) =
                    extract_cell_display(&resp["value"], &self.folio_session_sheet_id, "F5")
                    && let Ok(n) = f5_raw.parse::<f64>()
                {
                    layer.cells.insert(
                        (4, 5),
                        CellValue::number(format!("${n:.1}M"), n, Some("=SUM(B5:E5)"))
                            .with_role(CellFormatRole::Subtotal),
                    );
                }
            } else if self.active_sheet_tab == 0
                && sel.0 == 7
                && (1..=4).contains(&sel.1)
                && let Some(f8_raw) =
                    extract_cell_display(&resp["value"], &self.folio_session_sheet_id, "F8")
                && let Ok(n) = f8_raw.parse::<f64>()
            {
                layer.cells.insert(
                    (7, 5),
                    CellValue::number(format!("{n:.1}%"), n, Some("=AVERAGE(B8:E8)"))
                        .with_role(CellFormatRole::GrandTotal),
                );
            }
        }
        if let Some(slot) = self.worksheet_store.get_mut(self.active_sheet_tab) {
            *slot = self.sheet.clone();
        }
        self.sync_cross_pillar_views();
        self.status_toast = format!("Committed {addr} = {display} via folio_core IronCalc");
    }

    pub fn cancel_formula_bar(&mut self) {
        self.sync_formula_bar_to_selection();
        self.status_toast = format!("Cancelled formula edit at {}", self.sheet.selected_address());
    }

    pub fn insert_formula_helper(&mut self) {
        let suggested = if self.sheet.selected.0 == 7 {
            "=AVERAGE(B8:E8)"
        } else {
            "=SUM(B5:E5)"
        };
        self.formula_edit = TextEdit::new(suggested);
        self.status_toast = format!("Inserted function template {suggested}");
    }

    pub fn run_autosum(&mut self) {
        let (r, c) = self.sheet.selected;
        let col_letter = self
            .sheet
            .col_headers
            .get(c)
            .map_or("F", String::as_str)
            .to_owned();
        let formula = if c == 5 {
            format!("=SUM(B{}:E{})", r + 1, r + 1)
        } else if r >= 2 {
            format!("=SUM({col_letter}2:{col_letter}{r})")
        } else {
            "=SUM(B5:E5)".into()
        };
        self.formula_edit = TextEdit::new(&formula);
        self.commit_formula_bar();
    }

    pub fn switch_sheet_tab(&mut self, idx: usize) {
        if idx >= self.worksheet_store.len() {
            return;
        }
        if let Some(slot) = self.worksheet_store.get_mut(self.active_sheet_tab) {
            *slot = self.sheet.clone();
        }
        self.active_sheet_tab = idx;
        self.sheet = self.worksheet_store[idx].clone();
        self.sheet.zoom_scale = (self.zoom_f32 / 100.0).clamp(0.5, 2.5);
        self.sync_formula_bar_to_selection();
        self.status_toast = format!(
            "Switched worksheet → {}",
            self.worksheet_names
                .get(idx)
                .map_or("Sheet", String::as_str)
        );
    }

    pub fn add_new_worksheet(&mut self) {
        let idx = self.worksheet_names.len() + 1;
        let name = format!("Sheet{idx}");
        let _ = folio_core::api::dispatch(
            json!({
                "op": "addSheet",
                "session": self.folio_session_id,
                "name": name
            })
            .to_string(),
        );
        let blank = build_blank_worksheet(&name);
        self.worksheet_names.push(name.clone());
        self.sync_layer_ids
            .push(blank.layers[blank.active_layer].id.clone());
        self.worksheet_store.push(blank);
        self.switch_sheet_tab(self.worksheet_store.len() - 1);
        self.status_toast = format!("Added worksheet {name} via folio_core");
    }

    pub fn undo_active(&mut self) {
        match self.pillar {
            Pillar::Write => {
                self.doc_body.undo();
                self.status_toast = "Undo applied to Word document".into();
            }
            Pillar::Sheet => {
                let resp: Value = serde_json::from_str(&folio_core::api::dispatch(
                    json!({"op": "undo", "session": self.folio_session_id}).to_string(),
                ))
                .unwrap_or_default();
                let addr = self.sheet.selected_address();
                if let Some(val) =
                    extract_cell_display(&resp["value"], &self.folio_session_sheet_id, &addr)
                {
                    let sel = self.sheet.selected;
                    if let Some(layer) = self.sheet.active_mut() {
                        layer.cells.insert(sel, CellValue::text(val));
                    }
                    self.sync_formula_bar_to_selection();
                }
                self.status_toast = format!("Undo applied to Excel ({addr}) via folio_core");
            }
            _ => {
                self.status_toast = "Nothing to undo in current pillar".into();
            }
        }
    }

    pub fn redo_active(&mut self) {
        match self.pillar {
            Pillar::Write => {
                self.doc_body.redo();
                self.status_toast = "Redo applied to Word document".into();
            }
            Pillar::Sheet => {
                let resp: Value = serde_json::from_str(&folio_core::api::dispatch(
                    json!({"op": "redo", "session": self.folio_session_id}).to_string(),
                ))
                .unwrap_or_default();
                let addr = self.sheet.selected_address();
                if let Some(val) =
                    extract_cell_display(&resp["value"], &self.folio_session_sheet_id, &addr)
                {
                    let sel = self.sheet.selected;
                    if let Some(layer) = self.sheet.active_mut() {
                        layer.cells.insert(sel, CellValue::text(val));
                    }
                    self.sync_formula_bar_to_selection();
                }
                self.status_toast = format!("Redo applied to Excel ({addr}) via folio_core");
            }
            _ => {
                self.status_toast = "Nothing to redo in current pillar".into();
            }
        }
    }

    pub fn sync_document_to_folio_core(&self) {
        let _ = folio_core::api::dispatch(
            json!({
                "op": "title",
                "session": self.folio_session_id,
                "title": self.doc_title.text
            })
            .to_string(),
        );
        let paragraphs: Vec<Value> = self
            .doc_body
            .text
            .split("\n\n")
            .filter(|p| !p.trim().is_empty())
            .map(|p| {
                json!({
                    "type": "paragraph",
                    "content": [{"type": "text", "text": p}]
                })
            })
            .collect();
        let doc_json = if paragraphs.is_empty() {
            json!({"type":"doc","content":[{"type":"paragraph"}]})
        } else {
            json!({"type":"doc","content": paragraphs})
        };
        let _ = folio_core::api::dispatch(
            json!({
                "op": "document",
                "session": self.folio_session_id,
                "document": doc_json
            })
            .to_string(),
        );
    }

    pub fn save_workspace(&mut self) -> Result<PathBuf, String> {
        if let Some(parent) = self.workspace_path.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        self.sync_document_to_folio_core();
        let path_str = self.workspace_path.to_string_lossy().into_owned();
        let resp: Value = serde_json::from_str(&folio_core::api::dispatch(
            json!({
                "op": "save",
                "session": self.folio_session_id,
                "path": path_str
            })
            .to_string(),
        ))
        .map_err(|e| e.to_string())?;
        if resp["ok"] != true {
            let err = resp["error"].as_str().unwrap_or("Save failed").to_owned();
            self.status_toast = format!("Save error: {err}");
            return Err(err);
        }
        let bytes = std::fs::metadata(&self.workspace_path)
            .map(|m| m.len())
            .unwrap_or(0);
        let fname = self
            .workspace_path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("workspace.folio");
        self.status_toast = format!("Saved {fname} ({bytes} bytes) via folio_core");
        Ok(self.workspace_path.clone())
    }

    pub fn export_office_file(&mut self, format: &str) -> Result<PathBuf, String> {
        let dir = self
            .workspace_path
            .parent()
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports"));
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        self.sync_document_to_folio_core();
        let out_path = dir.join(format!("FY27_Strategic_Outlook.{format}"));
        let resp: Value = serde_json::from_str(&folio_core::api::dispatch(
            json!({
                "op": "exportOffice",
                "session": self.folio_session_id,
                "format": format,
                "path": out_path.to_string_lossy()
            })
            .to_string(),
        ))
        .map_err(|e| e.to_string())?;
        if resp["ok"] != true {
            let err = resp["error"].as_str().unwrap_or("Export failed").to_owned();
            self.status_toast = format!("Export {format} error: {err}");
            return Err(err);
        }
        let bytes = resp["value"]["bytes"].as_u64().unwrap_or(0);
        self.status_toast = format!("Exported FY27_Strategic_Outlook.{format} ({bytes} bytes)");
        Ok(out_path)
    }

    pub fn export_csv_file(&mut self) -> Result<PathBuf, String> {
        let dir = self
            .workspace_path
            .parent()
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports"));
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        let resp: Value = serde_json::from_str(&folio_core::api::dispatch(
            json!({
                "op": "exportCsv",
                "session": self.folio_session_id,
                "sheetId": self.folio_session_sheet_id
            })
            .to_string(),
        ))
        .map_err(|e| e.to_string())?;
        let csv = resp["value"]["text"]
            .as_str()
            .ok_or_else(|| "CSV text missing".to_owned())?;
        let out_path = dir.join("Sheet1_FY27_Model.csv");
        std::fs::write(&out_path, csv).map_err(|e| e.to_string())?;
        self.status_toast = format!("Exported Sheet1_FY27_Model.csv ({} bytes)", csv.len());
        Ok(out_path)
    }

    pub const SYNC_WORKSPACE_ID: &str = "FY27_Strategic_Outlook.folio";

    /// Peers address the bundle by its portable filename, independent of the mount point.
    pub fn sync_workspace_id(&self) -> Result<&str, String> {
        self.workspace_path.file_name().and_then(|name| name.to_str())
            .ok_or_else(|| "Workspace needs a UTF-8 bundle name".into())
    }

    pub fn push_local_sync_tick(&mut self) -> Result<(), String> {
        self.record_local_tick()
    }

    /// Drain local revisions in causal order, including edits captured on peer arrival.
    pub fn take_local_sync_frames(&mut self) -> Vec<DeltaFrame> {
        std::mem::take(&mut self.local_sync_outbox)
    }

    pub fn apply_peer_sync_delta(&mut self, frame: DeltaFrame) -> Result<(), String> {
        self.merge_peer_frame(frame)
    }

    pub fn export_diagram_graph(&self) -> DiagramGraph {
        diagram_bridge::graph(&self.diagram, &self.diagram_source_hashes)
    }

    /// Inspect linked SQL files without accepting drift as a new baseline.
    pub fn run_omnidraw_sql_link_check(&mut self, workspace_root: &Path) -> Vec<String> {
        let mut graph = self.export_diagram_graph();
        graph.nodes.retain(|n| {
            matches!(n.kind, BridgeKind::DatabaseTable { .. }) && n.code_link.is_some()
        });
        check_stale_links(&mut graph, workspace_root);
        let mut stale = Vec::new();
        for checked in graph.nodes {
            let mut reason = checked.stale_reason;
            let link = checked.code_link.expect("filtered to SQL links");
            // The bridge checks CREATE baselines. A previously accepted ADD
            // migration may supply the remaining columns in the same file.
            if reason.is_some()
                && let Ok(ddl) = diagram_bridge::read_sql(workspace_root, &link.source_path)
                && sha256_hex(ddl.as_bytes()) == link.sha256
                && let BridgeKind::DatabaseTable { columns } = &checked.kind
                && let Ok(changes) = diagram_bridge::SchemaChanges::parse(&ddl)
            {
                let mut expected = columns.clone();
                if changes.reconcile(&checked.label, &mut expected) == Ok(true)
                    && expected == *columns
                {
                    reason = None;
                }
            }
            if reason.is_some() {
                stale.push(checked.id.clone());
            }
            if let Some(node) = self.diagram.nodes.iter_mut().find(|n| n.id == checked.id) {
                node.stale_reason = reason;
            }
        }
        stale
    }

    /// Apply the supplied table definitions and additive migrations to matching ERD nodes.
    pub fn reconcile_diagram_with_sql(&mut self, sql_ddl: &str) -> Result<(), String> {
        self.reconcile_sql_source(sql_ddl, None)
    }

    fn reconcile_sql_source(&mut self, ddl: &str, source_path: Option<&str>) -> Result<(), String> {
        let changes = diagram_bridge::SchemaChanges::parse(ddl)?;
        let graph = self.export_diagram_graph();
        for (node, source) in self.diagram.nodes.iter_mut().zip(graph.nodes) {
            if source_path.is_some() && node.code_link.as_deref() != source_path {
                continue;
            }
            let BridgeKind::DatabaseTable { mut columns } = source.kind else {
                continue;
            };
            match changes.reconcile(&source.label, &mut columns) {
                Ok(true) => {
                    if let Some(path) = &node.code_link {
                        self.diagram_source_hashes
                            .insert(path.clone(), sha256_hex(ddl.as_bytes()));
                    }
                    node.kind = diagram_bridge::rune_columns(&columns);
                    node.stale_reason = None;
                }
                Ok(false) if source_path.is_some() => {
                    node.stale_reason = Some(format!("Table missing: {}", source.label))
                }
                Ok(false) => {}
                Err(reason) => node.stale_reason = Some(reason),
            }
        }
        Ok(())
    }

    fn reconcile_linked_sql(&mut self, root: &Path) {
        let stale = self.run_omnidraw_sql_link_check(root);
        let paths: std::collections::BTreeSet<_> = self
            .diagram
            .nodes
            .iter()
            .filter(|n| stale.contains(&n.id))
            .filter_map(|n| n.code_link.clone())
            .collect();
        for relative in paths {
            let result = diagram_bridge::read_sql(root, &relative)
                .and_then(|ddl| self.reconcile_sql_source(&ddl, Some(&relative)));
            if let Err(reason) = result {
                for node in &mut self.diagram.nodes {
                    if node.code_link.as_ref() == Some(&relative) {
                        node.stale_reason = Some(reason.clone());
                    }
                }
            }
        }
        self.status_toast = format!(
            "OmniDraw SQL links checked · {} stale",
            self.diagram.stale_count()
        );
    }

    pub fn export_diagram_file(&mut self, ext: &str) -> Result<PathBuf, String> {
        let dir = self
            .workspace_path
            .parent()
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports"));
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        let out_path = dir.join(format!("folio_truth_graph.{ext}"));
        let content = if ext == "svg" {
            let mut body = String::from(
                "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"960\" height=\"420\" viewBox=\"0 0 960 420\"><rect width=\"960\" height=\"420\" fill=\"#ffffff\"/>",
            );
            for n in &self.diagram.nodes {
                let x = 40 + n.col_slot * 280;
                let y = 40 + n.row_slot * 160;
                body.push_str(&format!(
                    "<rect x=\"{x}\" y=\"{y}\" width=\"230\" height=\"96\" rx=\"8\" fill=\"#f8fafc\" stroke=\"#{:06x}\" stroke-width=\"2\"/><text x=\"{}\" y=\"{}\" font-family=\"sans-serif\" font-size=\"14\" font-weight=\"bold\">{}</text>",
                    n.accent_hex,
                    x + 14,
                    y + 34,
                    n.title.replace('&', "&amp;").replace('<', "&lt;")
                ));
            }
            body.push_str("</svg>");
            body
        } else {
            let graph = self.export_diagram_graph();
            graph.validate()?;
            to_drawio_xml(&graph)
        };
        std::fs::write(&out_path, &content).map_err(|e| e.to_string())?;
        self.status_toast = format!(
            "Exported OmniDraw {} ({} bytes)",
            out_path
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("diagram"),
            content.len()
        );
        Ok(out_path)
    }

    pub fn run_live_harper_proofread(&mut self) {
        self.harper_summary = run_harper_via_folio_core(&self.doc_body.text);
        self.status_toast = format!(
            "Harper live check: {} issues · {}",
            self.harper_summary.issue_count, self.harper_summary.sample_suggestion
        );
    }

    pub fn apply_harper_fix(&mut self) {
        if let (Some(orig), Some(fix)) = (
            self.harper_summary.first_orig.clone(),
            self.harper_summary.first_fix.clone(),
        ) && self.doc_body.text.contains(&orig)
        {
            let updated = self.doc_body.text.replacen(&orig, &fix, 1);
            self.doc_body.replace_text(updated);
            self.run_live_harper_proofread();
            self.status_toast = format!("Harper replaced \"{orig}\" → \"{fix}\"");
            return;
        }
        self.run_live_harper_proofread();
    }

    pub fn resolve_dialectic_note(&mut self, idx: usize) {
        if idx < self.dialectic_notes.len() {
            let removed = self.dialectic_notes.remove(idx);
            self.status_toast = format!("Resolved review comment from {}", removed.agent);
        }
    }

    pub fn active_theme_tokens(&self) -> rune_theme::ThemeTokens {
        self.theme_registry.active()
    }

    fn persist_theme_config_if_dir(&self) {
        if let Some(dir) = self.workspace_path.parent()
            && dir.exists()
        {
            let _ = self.theme_registry.save_config(&dir.join("theme.json"));
        }
    }

    pub fn select_theme(&mut self, id: &str) {
        if self.theme_registry.select(id) {
            let t = self.theme_registry.active();
            self.dark_mode = t.is_dark;
            self.persist_theme_config_if_dir();
            self.status_toast = format!("Theme: {}", t.name);
        }
    }

    pub fn cycle_theme(&mut self) {
        let name = self.theme_registry.cycle_next();
        let t = self.theme_registry.active();
        self.dark_mode = t.is_dark;
        self.persist_theme_config_if_dir();
        self.status_toast = format!("Theme: {name}");
    }

    pub fn toggle_keep_paper_light(&mut self) {
        self.theme_registry.keep_paper_light = !self.theme_registry.keep_paper_light;
        self.persist_theme_config_if_dir();
        self.status_toast = if self.theme_registry.keep_paper_light {
            "Document paper locked to crisp white".into()
        } else {
            "Document paper follows active theme".into()
        };
    }

    pub fn set_accent_override(&mut self, hex: Option<u32>) {
        self.theme_registry.accent_override = hex;
        self.persist_theme_config_if_dir();
        self.status_toast = match hex {
            Some(c) => format!("Accent override: #{c:06X}"),
            None => "Accent reset to Pillar Auto".into(),
        };
    }

    pub fn export_active_theme_json(&mut self) -> Result<PathBuf, String> {
        let dir = self
            .workspace_path
            .parent()
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports"));
        let out_path = dir.join(format!("{}.theme.json", self.theme_registry.active_id));
        let bytes = self.theme_registry.export_active_json(&out_path)?;
        self.status_toast = format!(
            "Exported {} ({bytes} bytes)",
            out_path
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("theme.json")
        );
        Ok(out_path)
    }

    pub fn set_zoom_f32(&mut self, z: f32) {
        let clamped = z.clamp(50.0, 250.0);
        self.zoom_f32 = clamped;
        self.zoom_pct = clamped.round() as u32;
        let scale = clamped / 100.0;
        self.sheet.zoom_scale = scale;
        for ws in &mut self.worksheet_store {
            ws.zoom_scale = scale;
        }
        self.stage.zoom_scale = scale;
        self.diagram.zoom_scale = scale;
        self.status_toast = format!("Zoom: {}%", self.zoom_pct);
    }

    pub fn adjust_zoom(&mut self, delta: i32) {
        self.set_zoom_f32((self.zoom_pct as i32 + delta) as f32);
    }

    pub fn apply_magnify_zoom(&mut self, delta: f32) {
        let factor = (1.0 + delta).clamp(0.5, 2.0);
        self.set_zoom_f32(self.zoom_f32 * factor);
    }

    pub fn apply_wheel_zoom(&mut self, dy: f32) {
        let factor = (1.0 + dy / 220.0).clamp(0.75, 1.35);
        self.set_zoom_f32(self.zoom_f32 * factor);
    }

    pub fn attach_exchange_store_for_test(&mut self, store: Arc<dyn TokenStore>) {
        self.mail_worker.set_token_store(store);
    }

    pub fn sync_config_from_edits(&mut self) {
        let email = self.ex_email_edit.text.trim().to_owned();
        if !email.is_empty() {
            self.exchange_config.email = email;
        }
        let tenant = self.ex_tenant_edit.text.trim().to_owned();
        self.exchange_config.tenant_id = if tenant.is_empty() {
            "common".into()
        } else {
            tenant
        };
        self.exchange_config.client_id = self.ex_client_id_edit.text.trim().to_owned();
        let ews = self.ex_ews_url_edit.text.trim().to_owned();
        if !ews.is_empty() {
            self.exchange_config.ews_url = ews;
        }
    }

    fn persist_exchange_config(&self) {
        let dir = self
            .workspace_path
            .parent()
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports"));
        if dir.exists() {
            let _ = self
                .exchange_config
                .save_to_path(&dir.join("omnimail_account.json"));
        }
    }

    pub fn set_exchange_protocol(&mut self, protocol: ExchangeProtocol) {
        self.sync_config_from_edits();
        self.exchange_config.protocol = protocol;
        self.persist_exchange_config();
        self.status_toast = format!("OmniMail protocol → {}", protocol.label());
    }

    pub fn toggle_ews_auth_mode(&mut self) {
        self.exchange_config.ews_auth_mode = match self.exchange_config.ews_auth_mode {
            EwsAuthMode::OAuth2Bearer => EwsAuthMode::BasicHttps,
            EwsAuthMode::BasicHttps => EwsAuthMode::OAuth2Bearer,
        };
        self.persist_exchange_config();
    }

    pub fn start_exchange_autodiscover(&mut self) {
        self.sync_config_from_edits();
        self.exchange_error = None;
        self.exchange_syncing = true;
        self.exchange_status_label = "Discovering Exchange endpoints…".into();
        self.mail_worker.send(MailCommand::Autodiscover {
            config: self.exchange_config.clone(),
        });
    }

    pub fn start_exchange_device_login(&mut self, open_browser: bool) {
        self.sync_config_from_edits();
        self.persist_exchange_config();
        self.exchange_error = None;
        self.exchange_pkce_url = None;
        self.exchange_syncing = true;
        self.exchange_status_label = "Requesting Microsoft Device Code…".into();
        self.mail_worker.send(MailCommand::StartDeviceLogin {
            config: self.exchange_config.clone(),
            open_browser,
        });
    }

    pub fn start_exchange_pkce_login(&mut self, open_browser: bool) {
        self.sync_config_from_edits();
        self.persist_exchange_config();
        self.exchange_error = None;
        self.exchange_device_prompt = None;
        self.exchange_syncing = true;
        self.exchange_status_label = "Waiting for Microsoft Browser Sign-In…".into();
        self.mail_worker.send(MailCommand::StartPkceBrowserLogin {
            config: self.exchange_config.clone(),
            open_browser,
        });
    }

    pub fn trigger_exchange_sync(&mut self) {
        self.sync_config_from_edits();
        self.persist_exchange_config();
        self.exchange_error = None;
        self.exchange_syncing = true;
        self.exchange_status_label =
            format!("Syncing {}…", self.exchange_config.protocol.short_badge());
        let folder_id = self
            .exchange_folders
            .iter()
            .find(|f| f.display_name == self.mail_folder)
            .map(|f| f.id.clone())
            .unwrap_or_else(|| "inbox".into());
        let pw = (!self.ex_ews_password_edit.text.is_empty())
            .then(|| self.ex_ews_password_edit.text.clone());
        self.mail_worker.send(MailCommand::SyncAll {
            config: self.exchange_config.clone(),
            folder_id,
            folder_name: self.mail_folder.clone(),
            delta_link: self.exchange_delta_link.clone(),
            ews_password: pw,
        });
    }

    pub fn disconnect_exchange(&mut self) {
        self.mail_worker.send(MailCommand::Disconnect {
            email: self.exchange_config.email.clone(),
        });
        self.exchange_connected = false;
        self.exchange_syncing = false;
        self.exchange_device_prompt = None;
        self.exchange_pkce_url = None;
        self.exchange_delta_link = None;
        self.exchange_error = None;
        self.exchange_folders.clear();
        self.exchange_events.clear();
        self.exchange_contacts.clear();
        self.exchange_mail_tips.clear();
        self.mail_threads = build_mail_threads();
        self.mail_folder = "Inbox".into();
        self.selected_mail_id = "m1".into();
        self.mail_compose_mode = false;
        if let Some(m) = self.mail_threads.first() {
            self.mail_reply_edit = TextEdit::new(m.draft_reply.clone());
        }
        self.exchange_status_label = "Demo Mailbox · Not Connected".into();
        self.status_toast = "Disconnected M365 / Exchange account; restored offline demo".into();
    }

    pub fn poll_exchange_events(&mut self) -> bool {
        let events = self.mail_worker.drain_events();
        if events.is_empty() {
            return false;
        }
        for ev in events {
            match ev {
                MailEvent::DiscoveryReady(res) => {
                    self.exchange_syncing = false;
                    self.exchange_config.protocol = res.recommended_protocol;
                    if let Some(ews) = res.ews_url {
                        self.exchange_config.ews_url = ews.clone();
                        self.ex_ews_url_edit = TextEdit::new(ews);
                    }
                    if let Some(tid) = res.tenant_id {
                        self.exchange_config.tenant_id = tid.clone();
                        self.ex_tenant_edit = TextEdit::new(tid);
                    }
                    self.persist_exchange_config();
                    self.exchange_status_label = res.notes.clone();
                    self.status_toast = format!("Autodiscover: {}", res.notes);
                }
                MailEvent::DeviceCodeIssued(prompt) => {
                    self.exchange_syncing = true;
                    self.exchange_status_label = format!(
                        "Enter code {} at {}",
                        prompt.user_code, prompt.verification_uri
                    );
                    self.status_toast =
                        format!("Microsoft Device Code ready: {}", prompt.user_code);
                    self.exchange_device_prompt = Some(prompt);
                }
                MailEvent::PkceAuthUrlReady { authorize_url, .. } => {
                    self.exchange_syncing = true;
                    self.exchange_pkce_url = Some(authorize_url);
                    self.exchange_status_label =
                        "Complete sign-in in your browser (PKCE loopback ready)…".into();
                }
                MailEvent::AuthSucceeded {
                    display_name,
                    email,
                    protocol,
                } => {
                    self.exchange_connected = true;
                    self.exchange_device_prompt = None;
                    self.exchange_pkce_url = None;
                    self.exchange_error = None;
                    if !display_name.trim().is_empty() {
                        self.exchange_config.display_name = display_name;
                    }
                    if !email.trim().is_empty() {
                        self.exchange_config.email = email;
                    }
                    self.exchange_status_label =
                        format!("Connected · {} (Syncing…)", protocol.short_badge());
                    self.status_toast = "Signed in to Microsoft 365; syncing mailbox…".into();
                }
                MailEvent::Synced {
                    display_name,
                    email,
                    folder_id: _,
                    folder_name,
                    folders,
                    messages,
                    events,
                    contacts,
                    delta_link,
                    mail_tips,
                } => {
                    self.exchange_connected = true;
                    self.exchange_syncing = false;
                    self.exchange_error = None;
                    if let Some(name) = display_name.filter(|s| !s.trim().is_empty()) {
                        self.exchange_config.display_name = name;
                    }
                    if let Some(em) = email.filter(|s| !s.trim().is_empty()) {
                        self.exchange_config.email = em.clone();
                        self.ex_email_edit = TextEdit::new(em);
                    }
                    self.persist_exchange_config();
                    if !folders.is_empty() {
                        self.exchange_folders = folders;
                    }
                    self.exchange_events = events;
                    self.exchange_contacts = contacts;
                    self.exchange_mail_tips = mail_tips;
                    if delta_link.is_some() {
                        self.exchange_delta_link = delta_link;
                    }
                    self.merge_exchange_messages(&folder_name, messages);
                    self.exchange_last_sync = Some("Synced just now".into());
                    self.exchange_status_label = format!(
                        "Connected · {}",
                        self.exchange_config.protocol.short_badge()
                    );
                    self.status_toast = format!(
                        "Synced {} messages from {}",
                        self.mail_threads.len(),
                        self.exchange_config.protocol.short_badge()
                    );
                }
                MailEvent::FolderLoaded {
                    folder_id: _,
                    folder_name,
                    messages,
                } => {
                    self.exchange_syncing = false;
                    self.merge_exchange_messages(&folder_name, messages);
                    self.exchange_last_sync = Some("Folder refreshed".into());
                }
                MailEvent::MailSent { summary } => {
                    self.exchange_syncing = false;
                    self.mail_sent_notice = Some(summary.clone());
                    self.status_toast = summary;
                }
                MailEvent::DraftSaved { draft_id } => {
                    self.exchange_syncing = false;
                    self.status_toast = format!("Saved draft to Exchange Drafts ({draft_id})");
                }
                MailEvent::MailTipsReady(tips) => {
                    self.exchange_mail_tips = tips;
                }
                MailEvent::Disconnected => {
                    self.exchange_connected = false;
                    self.exchange_syncing = false;
                    self.exchange_status_label = "Demo Mailbox · Not Connected".into();
                }
                MailEvent::Error(err) => {
                    self.exchange_syncing = false;
                    self.exchange_error = Some(err.clone());
                    self.exchange_status_label = "Exchange Error".into();
                    self.status_toast = format!("Exchange error: {err}");
                }
            }
        }
        true
    }

    fn merge_exchange_messages(&mut self, folder_name: &str, messages: Vec<ExchangeMessage>) {
        // Keep local offline threads out once live Exchange data arrives
        self.mail_threads.retain(|t| t.remote_synced);
        for msg in messages {
            let thread = exchange_message_to_thread(msg, folder_name);
            if let Some(existing) = self.mail_threads.iter_mut().find(|t| t.id == thread.id) {
                let keep_draft = existing.draft_reply.clone();
                *existing = thread;
                if !keep_draft.is_empty() {
                    existing.draft_reply = keep_draft;
                }
            } else {
                self.mail_threads.push(thread);
            }
        }
        if !self
            .mail_threads
            .iter()
            .any(|m| m.id == self.selected_mail_id && m.folder == self.mail_folder)
            && let Some(first_in_folder) = self
                .mail_threads
                .iter()
                .find(|m| m.folder == self.mail_folder)
                .or_else(|| self.mail_threads.first())
                .cloned()
        {
            self.selected_mail_id = first_in_folder.id;
            self.mail_reply_edit = TextEdit::new(first_in_folder.draft_reply);
        }
    }

    pub fn switch_mail_folder(&mut self, folder_id: &str, folder_name: &str) {
        self.outlook_nav_tab = "Mail".into();
        self.mail_folder = folder_name.to_owned();
        self.mail_compose_mode = false;
        if let Some(first) = self
            .mail_threads
            .iter()
            .find(|m| m.folder == self.mail_folder)
            .cloned()
        {
            self.select_mail_thread(&first.id);
        }
        if self.exchange_connected && folder_name != "Commitments Ledger" {
            self.exchange_syncing = true;
            let search = (!self.mail_search_query.trim().is_empty())
                .then(|| self.mail_search_query.clone());
            self.mail_worker.send(MailCommand::LoadFolder {
                config: self.exchange_config.clone(),
                folder_id: folder_id.to_owned(),
                folder_name: folder_name.to_owned(),
                search,
                ews_password: (!self.ex_ews_password_edit.text.is_empty())
                    .then(|| self.ex_ews_password_edit.text.clone()),
            });
        }
    }

    pub fn apply_mail_search(&mut self) {
        self.mail_search_query = self.mail_search_edit.text.trim().to_owned();
        if self.exchange_connected {
            let folder_id = self
                .exchange_folders
                .iter()
                .find(|f| f.display_name == self.mail_folder)
                .map(|f| f.id.clone())
                .unwrap_or_else(|| "inbox".into());
            self.exchange_syncing = true;
            self.mail_worker.send(MailCommand::LoadFolder {
                config: self.exchange_config.clone(),
                folder_id,
                folder_name: self.mail_folder.clone(),
                search: (!self.mail_search_query.is_empty())
                    .then(|| self.mail_search_query.clone()),
                ews_password: (!self.ex_ews_password_edit.text.is_empty())
                    .then(|| self.ex_ews_password_edit.text.clone()),
            });
        }
        self.status_toast = if self.mail_search_query.is_empty() {
            "Cleared OmniMail search filter".into()
        } else {
            format!("Filtered OmniMail: \"{}\"", self.mail_search_query)
        };
    }

    pub fn select_mail_thread(&mut self, id: &str) {
        let cur_id = self.selected_mail_id.clone();
        let cur_draft = self.mail_reply_edit.text.clone();
        if let Some(prev) = self.mail_threads.iter_mut().find(|m| m.id == cur_id) {
            prev.draft_reply = cur_draft;
        }
        if let Some(next) = self.mail_threads.iter_mut().find(|m| m.id == id) {
            let was_unread = next.unread;
            let remote = next.remote_synced;
            let change_key = next.change_key.clone();
            next.unread = false;
            self.selected_mail_id = next.id.clone();
            self.mail_compose_mode = false;
            self.mail_reply_all = false;
            self.mail_reply_edit = TextEdit::new(next.draft_reply.clone());
            self.mail_sent_notice = None;
            if self.exchange_connected && remote && was_unread {
                self.mail_worker.send(MailCommand::MarkRead {
                    config: self.exchange_config.clone(),
                    message_id: id.to_owned(),
                    change_key,
                    is_read: true,
                    ews_password: (!self.ex_ews_password_edit.text.is_empty())
                        .then(|| self.ex_ews_password_edit.text.clone()),
                });
            }
        }
    }

    pub fn toggle_selected_mail_read(&mut self) {
        let id = self.selected_mail_id.clone();
        if let Some(m) = self.mail_threads.iter_mut().find(|m| m.id == id) {
            m.unread = !m.unread;
            let is_read = !m.unread;
            let remote = m.remote_synced;
            let ck = m.change_key.clone();
            self.status_toast = if is_read {
                "Marked thread Read".into()
            } else {
                "Marked thread Unread".into()
            };
            if self.exchange_connected && remote {
                self.mail_worker.send(MailCommand::MarkRead {
                    config: self.exchange_config.clone(),
                    message_id: id,
                    change_key: ck,
                    is_read,
                    ews_password: (!self.ex_ews_password_edit.text.is_empty())
                        .then(|| self.ex_ews_password_edit.text.clone()),
                });
            }
        }
    }

    pub fn archive_selected_mail(&mut self) {
        let id = self.selected_mail_id.clone();
        if let Some(m) = self.mail_threads.iter_mut().find(|m| m.id == id) {
            let remote = m.remote_synced;
            m.folder = "Archive".into();
            m.folder_id = "archive".into();
            m.priority_tag = "ARCHIVED".into();
            self.status_toast = format!("Archived '{}'", m.subject);
            if self.exchange_connected && remote {
                let dest = self
                    .exchange_folders
                    .iter()
                    .find(|f| f.well_known_name.as_deref() == Some("archive"))
                    .map(|f| f.id.clone())
                    .unwrap_or_else(|| "archive".into());
                self.mail_worker.send(MailCommand::MoveMessage {
                    config: self.exchange_config.clone(),
                    message_id: id,
                    dest_folder_id: dest,
                    ews_password: (!self.ex_ews_password_edit.text.is_empty())
                        .then(|| self.ex_ews_password_edit.text.clone()),
                });
            }
        }
    }

    pub fn delete_selected_mail(&mut self) {
        let id = self.selected_mail_id.clone();
        let remote = self
            .mail_threads
            .iter()
            .find(|m| m.id == id)
            .is_some_and(|m| m.remote_synced);
        if self.mail_threads.len() > 1 {
            self.mail_threads.retain(|m| m.id != id);
            if let Some(next) = self
                .mail_threads
                .iter()
                .find(|m| m.folder == self.mail_folder)
                .or_else(|| self.mail_threads.first())
                .cloned()
            {
                self.selected_mail_id = next.id;
                self.mail_reply_edit = TextEdit::new(next.draft_reply);
            }
        }
        self.status_toast = "Moved message to Deleted Items".into();
        if self.exchange_connected && remote {
            self.mail_worker.send(MailCommand::DeleteMessage {
                config: self.exchange_config.clone(),
                message_id: id,
            });
        }
    }

    pub fn open_reply_mode(&mut self, reply_all: bool) {
        self.outlook_nav_tab = "Mail".into();
        self.exchange_setup_open = false;
        self.mail_compose_mode = false;
        self.mail_reply_all = reply_all;
        if let Some(m) = self
            .mail_threads
            .iter()
            .find(|m| m.id == self.selected_mail_id)
        {
            if self.mail_reply_edit.text.trim().is_empty() {
                self.mail_reply_edit = TextEdit::new(format!(
                    "Hi {},\n\n",
                    m.sender.split_whitespace().next().unwrap_or(&m.sender)
                ));
            }
            self.status_toast = if reply_all {
                format!("Reply All to {}", m.sender)
            } else {
                format!("Replying to {}", m.sender)
            };
        }
    }

    pub fn open_forward_mode(&mut self) {
        self.outlook_nav_tab = "Mail".into();
        self.exchange_setup_open = false;
        if let Some(m) = self
            .mail_threads
            .iter()
            .find(|m| m.id == self.selected_mail_id)
            .cloned()
        {
            self.mail_compose_mode = true;
            self.mail_compose_to = TextEdit::new("");
            self.mail_compose_cc = TextEdit::new("");
            self.mail_compose_subject = TextEdit::new(format!("FW: {}", m.subject));
            let quoted = m.body_lines.join("\n");
            self.mail_reply_edit = TextEdit::new(format!(
                "FYI — forwarding thread below:\n\n---------- Forwarded message ----------\nFrom: {}\nSubject: {}\n\n{quoted}",
                m.sender, m.subject
            ));
            self.status_toast = format!("Forwarding '{}'", m.subject);
        }
    }

    pub fn start_compose_to(&mut self, email: &str, name: &str) {
        self.outlook_nav_tab = "Mail".into();
        self.exchange_setup_open = false;
        self.compose_new_mail();
        self.mail_compose_to = TextEdit::new(email);
        if !name.trim().is_empty() {
            self.mail_reply_edit = TextEdit::new(format!(
                "Hi {},\n\n",
                name.split_whitespace().next().unwrap_or(name)
            ));
        }
        if self.exchange_connected && !email.trim().is_empty() {
            self.mail_worker.send(MailCommand::FetchMailTips {
                config: self.exchange_config.clone(),
                recipients: vec![email.to_owned()],
            });
        }
    }

    pub fn compose_new_mail(&mut self) {
        let new_id = format!("m_draft_{}", self.mail_threads.len() + 1);
        let (_, rev, margin, _) = self.active_layer_metrics();
        let draft = format!(
            "Hi Team — Sharing our updated FY27 numbers ({rev} revenue / {margin} gross margin) linked directly to Sheet1!F5:F8."
        );
        self.mail_threads.insert(
            0,
            MailThread {
                id: new_id.clone(),
                folder: "Drafts".into(),
                folder_id: "drafts".into(),
                sender: "Draft to Executive Committee".into(),
                sender_email: self.exchange_config.email.clone(),
                to_emails: vec!["elena@corp-enterprise.com".into()],
                cc_emails: Vec::new(),
                role: "Compose".into(),
                subject: "FY27 Scenario Update — Board Readout".into(),
                time: "Just now".into(),
                unread: false,
                focused: true,
                priority_tag: "DRAFT".into(),
                tag_hex: 0x0F6CBD,
                has_attachments: false,
                attachment_names: Vec::new(),
                is_flagged: false,
                remote_synced: false,
                change_key: None,
                body_lines: vec![
                    "Compose your message below. All financial numbers are cross-checked against Sheet1!F5:F8.".into(),
                ],
                draft_reply: draft.clone(),
            },
        );
        self.outlook_nav_tab = "Mail".into();
        self.exchange_setup_open = false;
        self.mail_compose_mode = true;
        self.mail_compose_to = TextEdit::new("elena@corp-enterprise.com");
        self.mail_compose_cc = TextEdit::new("");
        self.mail_compose_subject = TextEdit::new("FY27 Scenario Update — Board Readout");
        self.mail_folder = "Drafts".into();
        self.selected_mail_id = new_id;
        self.mail_reply_edit = TextEdit::new(draft);
        self.mail_sent_notice = None;
        self.status_toast = "Opened new OmniMail compose draft".into();
    }

    pub fn save_active_mail_draft(&mut self) {
        let to = parse_email_csv(&self.mail_compose_to.text);
        let cc = parse_email_csv(&self.mail_compose_cc.text);
        let subject = if self.mail_compose_subject.text.trim().is_empty() {
            "FY27 Draft".into()
        } else {
            self.mail_compose_subject.text.trim().to_owned()
        };
        let body = self.mail_reply_edit.text.clone();
        if self.exchange_connected {
            self.mail_worker.send(MailCommand::SaveDraft {
                config: self.exchange_config.clone(),
                request: ComposeMailRequest {
                    to,
                    cc,
                    subject: subject.clone(),
                    body,
                    importance: "normal".into(),
                    save_to_sent_items: false,
                },
                ews_password: (!self.ex_ews_password_edit.text.is_empty())
                    .then(|| self.ex_ews_password_edit.text.clone()),
            });
        }
        self.status_toast = format!("Saved draft '{subject}'");
    }

    pub fn send_active_mail_reply(&mut self) {
        let cur_id = self.selected_mail_id.clone();
        let draft_text = self.mail_reply_edit.text.clone();
        let (_, _, active_margin, _) = self.active_layer_metrics();
        let has_stale_draft = (cur_id == "m1" && !self.contradiction_fixed)
            || (!self.contradiction_fixed
                && draft_text.contains("41.2%")
                && active_margin != "41.2%");
        if has_stale_draft {
            self.status_toast =
                "Blocked by MailTip Guard: reconcile 41.2% drift with Sheet1!F8 before sending"
                    .into();
            return;
        }

        let is_compose = self.mail_compose_mode;
        let to_addrs = parse_email_csv(&self.mail_compose_to.text);
        let cc_addrs = parse_email_csv(&self.mail_compose_cc.text);
        let compose_subject = self.mail_compose_subject.text.trim().to_owned();
        let reply_all = self.mail_reply_all;

        let mut dispatch_cmd: Option<MailCommand> = None;
        let mut target_label = String::new();

        if let Some(m) = self.mail_threads.iter_mut().find(|m| m.id == cur_id) {
            m.draft_reply = draft_text.clone();
            m.folder = "Sent Items".into();
            m.time = "Sent just now".into();
            m.priority_tag = "SENT".into();
            m.tag_hex = 0x107C41;

            target_label = if is_compose && !to_addrs.is_empty() {
                to_addrs.join(", ")
            } else if !m.sender_email.is_empty() {
                m.sender_email.clone()
            } else {
                m.sender.clone()
            };

            if self.exchange_connected {
                if is_compose || !m.remote_synced {
                    let final_to = if to_addrs.is_empty() {
                        if !m.sender_email.is_empty() {
                            vec![m.sender_email.clone()]
                        } else {
                            m.to_emails.clone()
                        }
                    } else {
                        to_addrs
                    };
                    let final_subj = if compose_subject.is_empty() {
                        if m.subject.starts_with("RE:") {
                            m.subject.clone()
                        } else {
                            format!("RE: {}", m.subject)
                        }
                    } else {
                        compose_subject
                    };
                    dispatch_cmd = Some(MailCommand::SendMail {
                        config: self.exchange_config.clone(),
                        request: ComposeMailRequest {
                            to: final_to,
                            cc: cc_addrs,
                            subject: final_subj,
                            body: draft_text.clone(),
                            importance: "normal".into(),
                            save_to_sent_items: true,
                        },
                        ews_password: (!self.ex_ews_password_edit.text.is_empty())
                            .then(|| self.ex_ews_password_edit.text.clone()),
                    });
                } else {
                    dispatch_cmd = Some(MailCommand::ReplyMail {
                        config: self.exchange_config.clone(),
                        message_id: m.id.clone(),
                        comment: draft_text.clone(),
                        reply_all,
                    });
                }
            }
        }

        if let Some(cmd) = dispatch_cmd {
            self.exchange_syncing = true;
            self.mail_worker.send(cmd);
        }
        self.mail_compose_mode = false;
        let proto = self.exchange_config.protocol.short_badge();
        self.mail_sent_notice = Some(format!(
            "Sent via {proto} to {target_label} ({} chars)",
            draft_text.len()
        ));
        self.status_toast = format!("Sent reply to {target_label} over {proto}");
    }

    pub fn toggle_commitment_done(&mut self, idx: usize) {
        if let Some(c) = self.commitments.get_mut(idx) {
            c.done = !c.done;
            self.status_toast = format!(
                "{} commitment: {}",
                if c.done { "Completed" } else { "Reopened" },
                c.task
            );
        }
    }

    pub fn add_new_slide(&mut self) {
        let num = self.stage.slides.len() + 1;
        let new_id = format!("S{num}");
        let (layer, rev, margin, delta) = self.active_layer_metrics();
        let from_id = self.stage.active_slide_id.clone();
        self.stage.slides.push(SlideNode {
            id: new_id.clone(),
            index_label: format!("{num}"),
            title: format!("Scenario Deep-Dive: {layer}"),
            subtitle: format!("Auto-bound to Sheet1 ({rev} / {margin}, {delta})"),
            track: NarrativeTrack::RiskMitigation,
            graph_pos: [40.0 + ((num as f32 - 1.0) * 52.0).min(180.0), 74.0],
            widgets: vec![SlideWidget::HeroKpi {
                label: "LIVE REVENUE".into(),
                value: rev,
                delta,
                source_binding: "Sheet1!F5 (IronCalc)".into(),
                accent_hex: 0x0F766E,
            }],
            speaker_notes: "Live slide inserted from PowerPoint ribbon.".into(),
            duration_sec: 60,
        });
        self.stage.edges.push(SlideEdge {
            from_id,
            to_id: new_id.clone(),
            trigger_question: "Deep-dive".into(),
        });
        self.stage.jump_to(&new_id);
        self.status_toast = format!("Added PowerPoint slide {new_id}");
    }

    pub fn cycle_slide_layout(&mut self) {
        let active_id = self.stage.active_slide_id.clone();
        if let Some(s) = self.stage.slides.iter_mut().find(|s| s.id == active_id) {
            s.track = match s.track {
                NarrativeTrack::Mainline => NarrativeTrack::CfoDeepDive,
                NarrativeTrack::CfoDeepDive => NarrativeTrack::TechAppendix,
                NarrativeTrack::TechAppendix => NarrativeTrack::RiskMitigation,
                NarrativeTrack::RiskMitigation => NarrativeTrack::Mainline,
            };
            let (lbl, _) = s.track.meta();
            self.status_toast = format!("Switched slide {active_id} layout → {lbl}");
        }
    }

    pub fn add_diagram_stencil(&mut self, stencil_label: &str) {
        let count = self.diagram.nodes.len();
        let new_id = format!("node_{}", count + 1);
        let row_slot = count / 3;
        let col_slot = count % 3;
        let is_db = stencil_label.contains("Table") || stencil_label.contains("View");
        let is_sidecar = stencil_label.contains("Tunnel")
            || stencil_label.contains("Crucible")
            || stencil_label.contains("Rail");
        let kind = if is_db {
            DiagramNodeKind::DatabaseTable {
                columns: vec![
                    ("id".into(), "uuid PK".into(), true),
                    ("updated_at".into(), "timestamptz".into(), false),
                ],
            }
        } else if is_sidecar {
            DiagramNodeKind::Sidecar
        } else {
            DiagramNodeKind::Service
        };
        let layer = if is_db {
            "Database ERD"
        } else if is_sidecar {
            "Sidecars"
        } else {
            "Rust Core"
        };
        let parent_id = self.diagram.selected_node_id.clone();
        self.diagram.nodes.push(DiagramNode {
            id: new_id.clone(),
            title: stencil_label.to_owned(),
            subtitle: "Added from OmniDraw stencil".into(),
            kind,
            row_slot,
            col_slot,
            accent_hex: 0x0F766E,
            code_link: Some(format!("src/generated_{}.rs", count + 1)),
            stale_reason: None,
            layer: layer.into(),
        });
        if !parent_id.is_empty() {
            self.diagram.edges.push(DiagramEdge {
                from_id: parent_id,
                to_id: new_id.clone(),
                label: "links".into(),
                accent_hex: 0x0F766E,
            });
        }
        self.diagram.select(&new_id);
        self.status_toast = format!("Added OmniDraw node: {stencil_label}");
    }

    pub fn submit_ember_prompt(&mut self) {
        let raw = self.ember_prompt_edit.text.trim().to_owned();
        if raw.is_empty() {
            return;
        }
        self.ember.messages.push(EmberMessage {
            sender: EmberSender::User,
            body: raw.clone(),
            tool_badge: None,
            timestamp: "Now".into(),
        });
        self.ember_prompt_edit = TextEdit::new("");

        let lower = raw.to_lowercase();
        let (reply, tool) = if let Some(theme_id) = lower
            .contains("theme")
            .then(|| self.theme_registry.find_by_query(&lower))
            .flatten()
            .or_else(|| {
                (lower.contains("switch to ") || lower.contains("enable ") || lower.contains("use "))
                    .then(|| self.theme_registry.find_by_query(&lower))
                    .flatten()
            })
        {
            self.select_theme(&theme_id);
            let tname = self.theme_registry.active().name;
            (
                format!("Switched workspace theme to {tname} across all 5 Omni pillars."),
                "folio_theme_select",
            )
        } else if lower.contains("hedge") || lower.contains("fork") {
            self.fork_ai_scenario_layer();
            (
                "Forked AI Nearshore Hedge in Sheet1 and updated Word + PowerPoint bindings."
                    .into(),
                "folio_sheet_fork_layer",
            )
        } else if lower.contains("connect m365")
            || lower.contains("connect outlook")
            || lower.contains("exchange setup")
        {
            self.switch_pillar(Pillar::Dispatch);
            self.exchange_setup_open = true;
            (
                "Opened OmniMail Microsoft 365 & Exchange connection panel.".into(),
                "omnimail_exchange_setup",
            )
        } else if lower.contains("sync mail") || lower.contains("check inbox") {
            self.switch_pillar(Pillar::Dispatch);
            self.trigger_exchange_sync();
            (
                format!(
                    "Triggered Exchange {} sync for {}.",
                    self.exchange_config.protocol.short_badge(),
                    self.exchange_config.email
                ),
                "omnimail_sync_all",
            )
        } else if lower.contains("erd") || lower.contains("schema") || lower.contains("scan") {
            self.handle_ember_action("reconcile_erd");
            (self.status_toast.clone(), "folio_draw_reconcile")
        } else if lower.contains("reconcile") || lower.contains("drift") || lower.contains("mail") {
            self.fix_outlook_contradiction();
            (
                "Reconciled Elena's CFO reply draft against active Sheet1!F8.".into(),
                "folio_outlook_reconcile",
            )
        } else if lower.contains("proof") || lower.contains("harper") {
            self.run_live_harper_proofread();
            (
                format!(
                    "Harper finished local proofing: {} ({} issues).",
                    self.harper_summary.sample_suggestion, self.harper_summary.issue_count
                ),
                "folio_harper_check",
            )
        } else if lower.contains("save") {
            let msg = match self.save_workspace() {
                Ok(p) => format!("Saved workspace bundle to {}.", p.display()),
                Err(e) => format!("Save failed: {e}"),
            };
            (msg, "folio_save")
        } else if lower.contains("slide") {
            self.add_new_slide();
            (
                "Inserted a new live data-bound slide into PowerPoint Stage.".into(),
                "folio_stage_add_slide",
            )
        } else if lower.contains("swarm") {
            self.dispatch_ember_swarm();
            return;
        } else {
            let (layer, rev, margin, delta) = self.active_layer_metrics();
            (
                format!(
                    "Grounded check on active layer [{layer}]: FY27 Net Rev is {rev} at {margin} margin ({delta}). Say 'fork', 'reconcile', 'scan', 'proof', 'slide', or 'save' to run a tool."
                ),
                "folio_context_inspect",
            )
        };
        self.ember.messages.push(EmberMessage {
            sender: EmberSender::Ember,
            body: reply,
            tool_badge: Some(tool.into()),
            timestamp: "Now".into(),
        });
    }

    pub fn toggle_right_rail(&mut self) {
        if self.ember_open {
            self.ember_open = false;
            self.right_rail_open = false;
        } else {
            self.right_rail_open = !self.right_rail_open;
        }
        self.sync_cross_pillar_views();
    }

    pub fn toggle_ember_section(&mut self, section: &'static str) {
        match section {
            "cards" => self.ember.cards_open = !self.ember.cards_open,
            "chat" => self.ember.chat_open = !self.ember.chat_open,
            "memory" => self.ember.memory_open = !self.ember.memory_open,
            _ => {}
        }
    }

    pub fn open_workspace_doc(&mut self, doc_id: &str) {
        if let Some(doc) = self.workspace_docs.iter().find(|d| d.id == doc_id).cloned() {
            self.active_doc_id = doc.id;
            self.switch_pillar(doc.pillar);
            self.status_toast = format!("Opened {} ({})", doc.filename, doc.format_badge);
        }
    }

    pub fn create_new_workspace_doc(&mut self) {
        let idx = self.workspace_docs.len() + 1;
        let (ext, badge, sub) = match self.pillar {
            Pillar::Write => ("folio", ".folio/.docx", "OmniWrite · New Memo"),
            Pillar::Sheet => ("xlsx", ".xlsx", "OmniSheet · New Workbook"),
            Pillar::Stage => ("pptx", ".pptx", "OmniShow · New Deck"),
            Pillar::Dispatch => ("eml", ".eml", "OmniMail · New Brief"),
            Pillar::Draw => ("drawio", ".drawio", "OmniDraw · New Canvas"),
        };
        let id = format!("doc_{idx}");
        let filename = format!("Untitled_{idx}.{ext}");
        self.workspace_docs.push(WorkspaceDoc {
            id: id.clone(),
            filename: filename.clone(),
            format_badge: badge.into(),
            pillar: self.pillar,
            subtitle: sub.into(),
        });
        self.active_doc_id = id;
        self.status_toast = format!("Created {filename}");
    }

    pub fn export_pptx_file(&mut self) -> Result<PathBuf, String> {
        let dir = self
            .workspace_path
            .parent()
            .map(PathBuf::from)
            .unwrap_or_else(|| PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("exports"));
        let out_path = dir.join("FY27_Board_Deck.pptx");
        let bytes = crate::pptx_export::export_stage_to_pptx(&self.stage, &out_path)?;
        self.status_toast = format!("Exported FY27_Board_Deck.pptx ({bytes} bytes)");
        Ok(out_path)
    }

    pub fn sync_cross_pillar_views(&mut self) {
        let (layer_name, rev, margin, delta) = self.active_layer_metrics();
        let zoom_scale = (self.zoom_f32 / 100.0).clamp(0.5, 2.5);
        self.stage = build_stage_for_layer(&layer_name, &rev, &margin, &delta);
        self.stage.zoom_scale = zoom_scale;
        self.sheet.zoom_scale = zoom_scale;
        self.diagram.zoom_scale = zoom_scale;
        self.sheet.show_layers_rail = self.right_rail_open && !self.ember_open;
        self.stage.show_left_rail = false;
        self.stage.show_right_rail = self.right_rail_open && !self.ember_open;
        self.diagram.show_left_rail = false;
        self.diagram.show_right_rail = self.right_rail_open && !self.ember_open;

        if let Some(nb) = self.sheet.notebooks.first_mut() {
            nb.output_lines = vec![
                format!("Active Layer [{layer_name}]: Net Rev {rev}  |  Margin {margin} ({delta})"),
                "Monte Carlo P05 Margin: 34.2% (Above 34.0% covenant floor)".into(),
            ];
            nb.status = CellRunStatus::Synced;
        }
    }

    pub fn switch_pillar(&mut self, pillar: Pillar) {
        self.pillar = pillar;
        self.active_tab_id = "home".into();
        if let Some(d) = self.workspace_docs.iter().find(|d| d.pillar == pillar) {
            self.active_doc_id = d.id.clone();
        }
        self.sync_cross_pillar_views();
    }

    pub fn switch_audience_lens(&mut self, lens: AudienceLens) {
        self.audience_lens = lens;
        let (layer_name, rev, margin, delta) = self.active_layer_metrics();
        let prose = match lens {
            AudienceLens::Canonical => format!(
                "Under the active {layer_name} operating scenario, FY27 Total Net Revenue projects to {rev} at a {margin} Gross Margin ({delta} vs. Base Plan). Despite direct tariff pressure across Q2–Q3 hardware deliveries, our deterministic IronCalc model and 10,000-path Monte Carlo covenant check confirm that P05 downside gross margin remains at 34.2% — comfortably clearing our 34.0% credit facility floor.\n\nEvery numeric figure and summary row in this OmniWrite document maintains a live revision umbilical to Sheet1 in OmniSheet. Clicking the assumption field above or editing any quarterly driver cell in OmniSheet immediately recalculates downstream revenue, margin, EBITDA, OmniShow KPIs, and OmniMail pre-send verification."
            ),
            AudienceLens::BoardBrief => format!(
                "BOARD ACTION SUMMARY: Management recommends immediate authorization of the Monterrey 35% dual-sourcing fork. Under the {layer_name} stress case ({rev} revenue / {margin} gross margin, {delta}), P05 downside stays above the 34.0% debt covenant while nearshoring recovers +290 bps by Q4."
            ),
            AudienceLens::LegalRedline => format!(
                "DISCLOSURE & AUDIT PROVENANCE [LOCKED]: Projected {rev} revenue and {margin} gross margin metrics under [{layer_name}] are deterministically evaluated by IronCalc revision #4 (Sheet1!F5:F8). Zero ungrounded generative estimates appear in this filing."
            ),
            AudienceLens::EngineeringSpec => format!(
                "ARCHITECTURE NOTE: folio_core (IronCalc + Harper) executes off-thread while Rune 120Hz Metal compositor renders live TextEdit prose alongside deterministic Sheet1!F5={rev} and Sheet1!F8={margin} bindings."
            ),
        };
        self.doc_body.replace_text(prose);
    }

    pub fn cycle_scenario_layer(&mut self) {
        let next = (self.sheet.active_layer + 1) % self.sheet.layers.len();
        self.sheet.set_active_layer(next);
        self.sync_formula_bar_to_selection();
        self.switch_audience_lens(self.audience_lens);
        self.sync_cross_pillar_views();
        let (name, rev, margin, _) = self.active_layer_metrics();
        self.status_toast = format!("Switched active truth layer → {name} ({rev}, {margin} margin)");
    }

    pub fn fork_ai_scenario_layer(&mut self) {
        if let Some(idx) = self.sheet.layers.iter().position(|l| l.id == "ai_hedge") {
            self.sheet.set_active_layer(idx);
            self.sync_formula_bar_to_selection();
            self.switch_audience_lens(self.audience_lens);
            self.sync_cross_pillar_views();
            return;
        }
        let cells = build_model_cells(
            [2.4, 2.5, 2.7, 2.9, 10.5],
            [4.5, 4.7, 5.0, 5.3, 19.5],
            [2.8, 2.9, 3.1, 3.2, 12.0],
            [39.1, 39.4, 39.8, 40.6, 39.7],
            Some("=NearshoreMix(Sheet1!B2:E9)"),
            "$42.0M",
            "39.7%",
        );
        self.sheet.layers.push(SheetLayer {
            id: "ai_hedge".into(),
            name: "AI Nearshore Hedge".into(),
            author: "Ember (Crucible)".into(),
            visible: true,
            opacity: 1.0,
            tint_hex: 0x6D28D9,
            cells,
        });
        let idx = self.sheet.layers.len() - 1;
        self.sheet.set_active_layer(idx);
        self.sync_formula_bar_to_selection();
        self.switch_audience_lens(self.audience_lens);
        self.sync_cross_pillar_views();
        self.status_toast =
            "Ember forked new Excel layer: AI Nearshore Hedge (+290 bps margin recovery)".into();
    }

    pub fn fix_outlook_contradiction(&mut self) {
        let (layer_name, rev, margin, _) = self.active_layer_metrics();
        if let Some(m) = self.mail_threads.iter_mut().find(|m| m.id == "m1") {
            m.draft_reply = format!(
                "Hi Elena — Per our live Folio model ({layer_name}), FY27 Net Revenue projects to {rev} at {margin} gross margin (P05 downside 34.2%, safely above our 34.0% covenant). Attaching the live Sheet1!B2:F10 bridge and Monterrey mitigation fork."
            );
            if self.selected_mail_id == "m1" {
                self.mail_reply_edit = TextEdit::new(m.draft_reply.clone());
            }
        }
        self.contradiction_fixed = true;
        self.status_toast =
            format!("MailTip Shadow Simulator reconciled Outlook draft with Sheet1!F8 ({margin})");
    }

    pub fn export_erd_to_sheet(&mut self) {
        self.fork_ai_scenario_layer();
        self.switch_pillar(Pillar::Sheet);
        self.status_toast =
            "OmniDraw exported Postgres ERD tables & cost estimates into Excel".into();
    }

    pub fn embed_diagram_in_write(&mut self) {
        self.embedded_diagram_in_write = true;
        self.switch_pillar(Pillar::Write);
        self.status_toast =
            "OmniDraw embedded live code-linked Architecture & ERD figure into Word §1".into();
    }

    pub fn evaluate_ember_action_policy(
        &self,
        action_id: &str,
        approved: bool,
    ) -> ApprovalDecision {
        let impact = match action_id {
            "dispatch_swarm" => ActionImpact::PaidSwarm,
            "crucible_power" => ActionImpact::VmPower,
            "send_external_mail" => ActionImpact::ExternalSend,
            "apply_hedge" | "reconcile_erd" => ActionImpact::LocalMutation,
            _ => ActionImpact::ReadOnly,
        };
        ApprovalPolicy::decide(impact, approved)
    }

    /// Accept complete Ember stream frames. Incoming cards can offer an action;
    /// only a subsequent local gesture can run it.
    pub fn ingest_ember_sse(&mut self, stream: &str) -> Result<(), String> {
        for event in parse_sse_events(stream) {
            let body = match event.event.as_str() {
                "delta" => event.data,
                "surface" => {
                    let surface = event.parse_surface().map_err(|e| e.to_string())?;
                    let card = surface.card();
                    // The drawer supports one primary action. Use the trusted capability
                    // mapping, never the server-provided action ID as a local command.
                    let action = card.actions.iter().find_map(|action: &SurfaceAction| {
                        let id = match action.impact()? {
                            ActionImpact::PaidSwarm => "dispatch_swarm",
                            ActionImpact::ExternalSend => "send_external_mail",
                            ActionImpact::VmPower => "crucible_power",
                            _ => return None,
                        };
                        Some((id, &action.label))
                    });
                    let card_id = format!("surface/{}", card.surface_id);
                    self.ember.rich_cards.retain(|c| c.id != card_id);
                    if let Some((id, label)) = action {
                        self.ember.rich_cards.push(RichSurfaceCard {
                            id: card_id,
                            title: card.title.clone().unwrap_or_default(),
                            badge: "fuego.rich-surface.v1".into(),
                            accent_hex: 0x6D28D9,
                            metrics: Vec::new(),
                            summary: card.fallback.text.clone(),
                            primary_action_label: label.clone(),
                            primary_action_id: id.into(),
                        });
                    }
                    card.fallback.text.clone()
                }
                _ => continue,
            };
            self.ember.messages.push(EmberMessage {
                sender: EmberSender::Ember,
                body,
                tool_badge: None,
                timestamp: "Now".into(),
            });
        }
        Ok(())
    }

    pub fn handle_ember_action(&mut self, action_id: &str) {
        if action_id == "confirm_ember_action" {
            if let Some(pending) = self.pending_ember_action.take() {
                self.ember
                    .rich_cards
                    .retain(|card| card.id != "local-confirmation");
                self.perform_ember_action(&pending, true);
            }
        } else {
            self.perform_ember_action(action_id, false);
        }
    }

    fn perform_ember_action(&mut self, action_id: &str, approved: bool) {
        if self.evaluate_ember_action_policy(action_id, approved)
            == ApprovalDecision::RequiresConfirmation
        {
            let label = match action_id {
                "dispatch_swarm" => "Dispatch paid swarm",
                "crucible_power" => "Change Crucible VM power",
                _ => "Send external mail",
            };
            self.pending_ember_action = Some(action_id.to_owned());
            self.ember
                .rich_cards
                .retain(|card| card.id != "local-confirmation");
            self.ember.rich_cards.push(RichSurfaceCard {
                id: "local-confirmation".into(),
                title: "Confirm Ember action".into(),
                badge: "Approval".into(),
                accent_hex: 0x6D28D9,
                metrics: Vec::new(),
                summary: label.into(),
                primary_action_label: format!("Confirm · {label}"),
                primary_action_id: "confirm_ember_action".into(),
            });
            self.status_toast = format!("Confirmation required: {label}");
            self.ember.messages.push(EmberMessage {
                sender: EmberSender::Ember,
                body: self.status_toast.clone(),
                tool_badge: None,
                timestamp: "Now".into(),
            });
            return;
        }
        match action_id {
            "dispatch_swarm" => self.dispatch_approved_swarm(),
            "send_external_mail" => self.send_active_mail_reply(),
            "crucible_power" => {
                self.status_toast = "No Crucible power connection configured".into()
            }
            "apply_hedge" => {
                self.fork_accepted = Some(true);
                self.fork_ai_scenario_layer();
                self.ember.messages.push(EmberMessage {
                    sender: EmberSender::Ember,
                    body: "Applied AI Nearshore Hedge layer to Sheet1 and synced Word §2 + PowerPoint KPIs.".into(),
                    tool_badge: Some("folio_sheet_fork_layer · folio_write_fork".into()),
                    timestamp: "Now".into(),
                });
            }
            "reconcile_erd" => {
                let bundled = Path::new(env!("CARGO_MANIFEST_DIR"));
                let mut root = self.workspace_path.parent().unwrap_or(bundled).to_owned();
                if root == bundled.join("exports") && !root.join("sql").exists() {
                    root = bundled.to_owned();
                }
                self.reconcile_linked_sql(&root);
            }
            _ => {}
        }
    }

    pub fn dispatch_ember_swarm(&mut self) {
        self.handle_ember_action("dispatch_swarm");
    }

    fn dispatch_approved_swarm(&mut self) {
        self.ember.messages.push(EmberMessage {
            sender: EmberSender::Swarm,
            body: "Dispatched OmniPlan Wave 1 (T-01..T-04) across darkbox-inferno & Crucible."
                .into(),
            tool_badge: Some("omniplan_dispatch_wave (proj_d4eda078)".into()),
            timestamp: "Now".into(),
        });
        self.status_toast =
            "Ember dispatched OmniPlan Swarm on proj_d4eda078 (Shared Board updated)".into();
    }

    pub fn ribbon_model(&self) -> RibbonModel {
        let (layer_name, _, margin, _) = self.active_layer_metrics();
        let conflict_count = if self.contradiction_fixed { 0 } else { 1 };
        let theme_tokens = self.theme_registry.active();
        let modes = vec![
            SuiteMode {
                id: "write".into(),
                label: "OmniWrite".into(),
                subtitle: "Write".into(),
                accent_hex: theme_tokens.write_accent,
                badge: None,
            },
            SuiteMode {
                id: "sheet".into(),
                label: "OmniSheet".into(),
                subtitle: "Sheet".into(),
                accent_hex: theme_tokens.sheet_accent,
                badge: None,
            },
            SuiteMode {
                id: "stage".into(),
                label: "OmniShow".into(),
                subtitle: "Show".into(),
                accent_hex: theme_tokens.stage_accent,
                badge: None,
            },
            SuiteMode {
                id: "dispatch".into(),
                label: "OmniMail".into(),
                subtitle: "Mail".into(),
                accent_hex: theme_tokens.mail_accent,
                badge: if conflict_count > 0 {
                    Some("1".into())
                } else {
                    None
                },
            },
            SuiteMode {
                id: "draw".into(),
                label: "OmniDraw".into(),
                subtitle: "Draw".into(),
                accent_hex: theme_tokens.draw_accent,
                badge: None,
            },
        ];

        let tabs = match self.pillar {
            Pillar::Write => vec![
                RibbonTab {
                    id: "home".into(),
                    label: "Home".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "CLIPBOARD".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("paste", "Paste")
                                        .with_icon(IconKind::Paste),
                                ],
                                rows: vec![
                                    vec![
                                        RibbonCommand::simple("cut", "Cut")
                                            .with_icon(IconKind::Cut),
                                    ],
                                    vec![
                                        RibbonCommand::simple("copy", "Copy")
                                            .with_icon(IconKind::Copy),
                                    ],
                                    vec![
                                        RibbonCommand::simple("painter", "Painter")
                                            .with_icon(IconKind::FormatPainter),
                                    ],
                                ],
                            },
                        },
                        RibbonGroup {
                            title: "FONT".into(),
                            layout: RibbonGroupLayout::StackedRows(vec![
                                vec![
                                    RibbonCommand::simple("font-family", "Aptos  ▾"),
                                    RibbonCommand::simple("font-size", "11 ▾"),
                                    RibbonCommand::simple("font-grow", "")
                                        .with_icon(IconKind::FontGrow),
                                    RibbonCommand::simple("font-shrink", "")
                                        .with_icon(IconKind::FontShrink),
                                ],
                                vec![
                                    RibbonCommand::simple("toggle-bold", "B")
                                        .active(self.bold_active),
                                    RibbonCommand::simple("toggle-italic", "I")
                                        .active(self.italic_active),
                                    RibbonCommand::simple("toggle-underline", "U")
                                        .active(self.underline_active),
                                    RibbonCommand::simple("toggle-strike", "abc"),
                                    RibbonCommand::simple("font-fill", "")
                                        .with_icon(IconKind::FillBucket),
                                ],
                            ]),
                        },
                        RibbonGroup {
                            title: "PARAGRAPH".into(),
                            layout: RibbonGroupLayout::StackedRows(vec![
                                vec![
                                    RibbonCommand::simple("bullets", "")
                                        .with_icon(IconKind::BulletList),
                                    RibbonCommand::simple("numbers", "")
                                        .with_icon(IconKind::NumberList),
                                    RibbonCommand::simple("borders", "")
                                        .with_icon(IconKind::Borders),
                                ],
                                vec![
                                    RibbonCommand::simple("align-left", "")
                                        .with_icon(IconKind::AlignLeft)
                                        .active(true),
                                    RibbonCommand::simple("align-center", "")
                                        .with_icon(IconKind::AlignCenter),
                                    RibbonCommand::simple("align-right", "")
                                        .with_icon(IconKind::AlignRight),
                                    RibbonCommand::simple("align-justify", "")
                                        .with_icon(IconKind::AlignJustify),
                                ],
                            ]),
                        },
                        RibbonGroup {
                            title: "STYLES".into(),
                            layout: RibbonGroupLayout::StylesGallery(vec![
                                StyleGalleryItem {
                                    id: "style-normal".into(),
                                    preview: "AaBbCc".into(),
                                    label: "Normal".into(),
                                    preview_size: 11.5,
                                    preview_weight: 500.0,
                                    preview_hex: None,
                                    active: self.active_style == "Normal",
                                },
                                StyleGalleryItem {
                                    id: "style-h1".into(),
                                    preview: "AaBbC".into(),
                                    label: "Heading 1".into(),
                                    preview_size: 12.5,
                                    preview_weight: 700.0,
                                    preview_hex: Some(0x185ABD),
                                    active: self.active_style == "Heading 1",
                                },
                                StyleGalleryItem {
                                    id: "style-h2".into(),
                                    preview: "AaBbC".into(),
                                    label: "Heading 2".into(),
                                    preview_size: 11.5,
                                    preview_weight: 640.0,
                                    preview_hex: Some(0x185ABD),
                                    active: self.active_style == "Heading 2",
                                },
                            ]),
                        },
                        RibbonGroup {
                            title: "EMBER GENIUS".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("cycle-layer", "Scenario")
                                        .with_icon(IconKind::LayersStack)
                                        .active(true)
                                        .accent(0x107C41)
                                        .badge(margin.clone()),
                                    RibbonCommand::simple("toggle-margin", "Comments")
                                        .with_icon(IconKind::CommentBubble)
                                        .active(self.show_dialectic_margin)
                                        .accent(0x6D28D9),
                                ],
                                rows: vec![],
                            },
                        },
                    ],
                },
                RibbonTab {
                    id: "insert".into(),
                    label: "Insert".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "TABLES & FIELDS".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("word-add-table-row", "Add Row")
                                        .with_icon(IconKind::TableGrid),
                                    RibbonCommand::simple("word-insert-chip", "Live Chip")
                                        .with_icon(IconKind::LayersStack),
                                    RibbonCommand::simple("draw-embed-word", "Embed ERD")
                                        .with_icon(IconKind::DiagramNodes)
                                        .accent(0x0F766E),
                                ],
                                rows: vec![
                                    vec![RibbonCommand::simple("word-page-break", "Page Break")],
                                    vec![RibbonCommand::simple("word-add-comment", "+ Comment")
                                        .with_icon(IconKind::CommentBubble)],
                                ],
                            },
                        },
                    ],
                },
                RibbonTab {
                    id: "layout".into(),
                    label: "Layout".into(),
                    groups: vec![RibbonGroup {
                        title: "PAGE SETUP".into(),
                        layout: RibbonGroupLayout::StackedRows(vec![
                            vec![
                                RibbonCommand::simple("margin-normal", "Margins: Normal")
                                    .active((self.doc_margin_px - 64.0).abs() < 1.0),
                                RibbonCommand::simple("margin-narrow", "Narrow")
                                    .active((self.doc_margin_px - 36.0).abs() < 1.0),
                                RibbonCommand::simple("margin-wide", "Wide")
                                    .active((self.doc_margin_px - 92.0).abs() < 1.0),
                            ],
                            vec![
                                RibbonCommand::simple("spacing-tight", "1.0x"),
                                RibbonCommand::simple("spacing-relaxed", "1.5x"),
                                RibbonCommand::simple("toggle-ruler", "Ruler")
                                    .active(self.show_word_ruler),
                            ],
                        ]),
                    }],
                },
                RibbonTab {
                    id: "references".into(),
                    label: "References".into(),
                    groups: vec![RibbonGroup {
                        title: "GROUNDING & UMBILICALS".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("sync-write", "Update Fields")
                                    .with_icon(IconKind::JupyterPlay)
                                    .accent(0x185ABD),
                                RibbonCommand::simple("cycle-layer", "Switch Layer")
                                    .with_icon(IconKind::LayersStack)
                                    .accent(0x107C41),
                                RibbonCommand::simple("toggle-margin", "Audit Trail")
                                    .with_icon(IconKind::CommentBubble)
                                    .active(self.show_dialectic_margin),
                            ],
                            rows: vec![],
                        },
                    }],
                },
                RibbonTab {
                    id: "review".into(),
                    label: "Review".into(),
                    groups: vec![RibbonGroup {
                        title: "PROOFING & CHANGES".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("harper-check", "Harper Check")
                                    .with_icon(IconKind::ShieldCheck)
                                    .accent(0x107C41),
                                RibbonCommand::simple("harper-fix", "Fix Spelling")
                                    .with_icon(IconKind::FormatPainter)
                                    .accent(0x185ABD),
                                RibbonCommand::simple("fork-layer", "Accept Fork")
                                    .with_icon(IconKind::ForkBranch)
                                    .accent(0x6D28D9),
                            ],
                            rows: vec![
                                vec![RibbonCommand::simple("qat-save", "Save .folio")
                                    .with_icon(IconKind::SaveDisk)],
                                vec![RibbonCommand::simple("export-docx", "Export .docx")
                                    .with_icon(IconKind::ExportDoc)],
                            ],
                        },
                    }],
                },
                RibbonTab {
                    id: "view".into(),
                    label: "View".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "DOCUMENT VIEWS".into(),
                            layout: RibbonGroupLayout::StackedRows(vec![
                                vec![
                                    RibbonCommand::simple("view-read", "Read Mode")
                                        .active(self.word_read_mode),
                                    RibbonCommand::simple("view-print", "Print Layout")
                                        .active(!self.word_read_mode),
                                    RibbonCommand::simple("toggle-nav", "Navigation Pane")
                                        .active(self.show_word_nav),
                                ],
                                vec![
                                    RibbonCommand::simple("zoom-out", "Zoom −"),
                                    RibbonCommand::simple(
                                        "zoom-reset",
                                        format!("{}%", self.zoom_pct),
                                    ),
                                    RibbonCommand::simple("zoom-in", "Zoom +"),
                                ],
                            ]),
                        },
                        RibbonGroup {
                            title: "THEMES".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("theme-studio", "Theme Studio")
                                        .with_icon(IconKind::FillBucket)
                                        .active(self.theme_studio_open),
                                ],
                                rows: vec![
                                    vec![RibbonCommand::simple("theme-cycle", "Cycle Preset")],
                                    vec![
                                        RibbonCommand::simple("theme-paper-mode", "White Paper")
                                            .active(self.theme_registry.keep_paper_light),
                                    ],
                                ],
                            },
                        },
                    ],
                },
            ],
            Pillar::Sheet => vec![
                RibbonTab {
                    id: "home".into(),
                    label: "Home".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "CLIPBOARD".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("paste", "Paste")
                                        .with_icon(IconKind::Paste),
                                ],
                                rows: vec![
                                    vec![
                                        RibbonCommand::simple("cut", "Cut")
                                            .with_icon(IconKind::Cut),
                                    ],
                                    vec![
                                        RibbonCommand::simple("copy", "Copy")
                                            .with_icon(IconKind::Copy),
                                    ],
                                ],
                            },
                        },
                        RibbonGroup {
                            title: "FONT & ALIGNMENT".into(),
                            layout: RibbonGroupLayout::StackedRows(vec![
                                vec![
                                    RibbonCommand::simple("font-family", "Calibri 11 ▾"),
                                    RibbonCommand::simple("bold", "B"),
                                    RibbonCommand::simple("italic", "I"),
                                    RibbonCommand::simple("borders", "")
                                        .with_icon(IconKind::Borders),
                                    RibbonCommand::simple("fill", "")
                                        .with_icon(IconKind::FillBucket),
                                ],
                                vec![
                                    RibbonCommand::simple("align-l", "")
                                        .with_icon(IconKind::AlignLeft),
                                    RibbonCommand::simple("align-c", "")
                                        .with_icon(IconKind::AlignCenter),
                                    RibbonCommand::simple("align-r", "")
                                        .with_icon(IconKind::AlignRight)
                                        .active(true),
                                    RibbonCommand::simple("wrap", "Wrap")
                                        .with_icon(IconKind::WrapText),
                                    RibbonCommand::simple("merge", "Merge")
                                        .with_icon(IconKind::MergeCenter),
                                ],
                            ]),
                        },
                        RibbonGroup {
                            title: "NUMBER & STYLES".into(),
                            layout: RibbonGroupLayout::StackedRows(vec![
                                vec![
                                    RibbonCommand::simple("num-fmt", "Currency ▾"),
                                    RibbonCommand::simple("fmt-pct", "%"),
                                    RibbonCommand::simple("fmt-comma", ","),
                                ],
                                vec![
                                    RibbonCommand::simple("cond-fmt", "Cond. Fmt")
                                        .with_icon(IconKind::ConditionalBars),
                                    RibbonCommand::simple("fmt-table", "Table")
                                        .with_icon(IconKind::TableGrid),
                                ],
                            ]),
                        },
                        RibbonGroup {
                            title: "EDITING".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("autosum", "AutoSum")
                                        .with_icon(IconKind::AutoSum),
                                    RibbonCommand::simple("filter", "Filter")
                                        .with_icon(IconKind::FilterFunnel),
                                ],
                                rows: vec![],
                            },
                        },
                        RibbonGroup {
                            title: "ONION-SKIN & JUPYTER".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("mode-onion", "Onion-Skin")
                                        .with_icon(IconKind::LayersStack)
                                        .active(self.sheet.onion_mode == OnionSkinMode::OnionOverlay)
                                        .accent(0x107C41),
                                    RibbonCommand::simple("mode-heat", "Delta Heat")
                                        .with_icon(IconKind::DeltaHeat)
                                        .active(self.sheet.onion_mode == OnionSkinMode::DeltaHeatmap)
                                        .accent(0xC42B1C),
                                    RibbonCommand::simple("mode-zpeel", "Z-Peel 3D")
                                        .with_icon(IconKind::ZPeel)
                                        .active(self.sheet.onion_mode == OnionSkinMode::ZPeel)
                                        .accent(0x6D28D9),
                                ],
                                rows: vec![
                                    vec![
                                        RibbonCommand::simple("fork-layer", "+ Fork AI Layer")
                                            .with_icon(IconKind::ForkBranch)
                                            .accent(0x6D28D9),
                                    ],
                                    vec![
                                        RibbonCommand::simple("sync-write", "Sync → OmniWrite & Show")
                                            .with_icon(IconKind::JupyterPlay)
                                            .active(true)
                                            .accent(0x185ABD),
                                    ],
                                ],
                            },
                        },
                    ],
                },
                RibbonTab {
                    id: "insert".into(),
                    label: "Insert".into(),
                    groups: vec![RibbonGroup {
                        title: "SHEETS & NOTEBOOKS".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("sheet-new", "New Sheet")
                                    .with_icon(IconKind::NewSlide)
                                    .accent(0x107C41),
                                RibbonCommand::simple("sync-write", "Run Notebook")
                                    .with_icon(IconKind::JupyterPlay)
                                    .accent(0x185ABD),
                                RibbonCommand::simple("draw-export-excel", "Pull ERD")
                                    .with_icon(IconKind::DiagramNodes)
                                    .accent(0x0F766E),
                            ],
                            rows: vec![],
                        },
                    }],
                },
                RibbonTab {
                    id: "formulas".into(),
                    label: "Formulas".into(),
                    groups: vec![RibbonGroup {
                        title: "FUNCTION LIBRARY".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("autosum", "AutoSum")
                                    .with_icon(IconKind::AutoSum),
                                RibbonCommand::simple("sheet-fx", "Insert fx")
                                    .with_icon(IconKind::CodeScan),
                            ],
                            rows: vec![
                                vec![RibbonCommand::simple("toggle-formulas", "Show Formulas")
                                    .active(self.sheet.show_formulas)],
                                vec![RibbonCommand::simple("sync-write", "Recalculate Now")],
                            ],
                        },
                    }],
                },
                RibbonTab {
                    id: "data".into(),
                    label: "Data".into(),
                    groups: vec![RibbonGroup {
                        title: "IMPORT, SORT & EXPORT".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("filter", "Filter")
                                    .with_icon(IconKind::FilterFunnel)
                                    .active(self.sheet_filter_active),
                                RibbonCommand::simple("export-csv", "Export CSV")
                                    .with_icon(IconKind::ExportDoc)
                                    .accent(0x107C41),
                                RibbonCommand::simple("export-xlsx", "Export .xlsx")
                                    .with_icon(IconKind::TableGrid)
                                    .accent(0x107C41),
                            ],
                            rows: vec![],
                        },
                    }],
                },
                RibbonTab {
                    id: "review".into(),
                    label: "Review".into(),
                    groups: vec![RibbonGroup {
                        title: "Z-STACK AUDIT".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("toggle-layers-rail", "Layers Rail")
                                    .with_icon(IconKind::LayersStack)
                                    .active(self.sheet.show_layers_rail),
                                RibbonCommand::simple("fork-layer", "Fork Layer")
                                    .with_icon(IconKind::ForkBranch)
                                    .accent(0x6D28D9),
                            ],
                            rows: vec![],
                        },
                    }],
                },
                RibbonTab {
                    id: "view".into(),
                    label: "View".into(),
                    groups: vec![RibbonGroup {
                        title: "ONION MODES & ZOOM".into(),
                        layout: RibbonGroupLayout::StackedRows(vec![
                            vec![
                                RibbonCommand::simple("mode-flat", "Flat")
                                    .active(self.sheet.onion_mode == OnionSkinMode::Flat),
                                RibbonCommand::simple("mode-onion", "Onion-Skin")
                                    .active(self.sheet.onion_mode == OnionSkinMode::OnionOverlay),
                                RibbonCommand::simple("mode-heat", "Delta Heat")
                                    .active(self.sheet.onion_mode == OnionSkinMode::DeltaHeatmap),
                                RibbonCommand::simple("mode-zpeel", "Z-Peel")
                                    .active(self.sheet.onion_mode == OnionSkinMode::ZPeel),
                            ],
                            vec![
                                RibbonCommand::simple("zoom-out", "Zoom −"),
                                RibbonCommand::simple(
                                    "zoom-reset",
                                    format!("{}%", self.zoom_pct),
                                ),
                                RibbonCommand::simple("zoom-in", "Zoom +"),
                            ],
                        ]),
                    }],
                },
            ],
            Pillar::Stage => vec![
                RibbonTab {
                    id: "home".into(),
                    label: "Home".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "SLIDES".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("new-slide", "New Slide")
                                        .with_icon(IconKind::NewSlide),
                                    RibbonCommand::simple("layout-slide", "Layout")
                                        .with_icon(IconKind::LayoutGrid),
                                ],
                                rows: vec![],
                            },
                        },
                        RibbonGroup {
                            title: "LIVING DATA & NARRATIVE".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("cycle-layer", "Live Scenario")
                                        .with_icon(IconKind::LayersStack)
                                        .active(true)
                                        .accent(0xC43E1C)
                                        .badge(margin),
                                    RibbonCommand::simple("jump-cfo", "CFO Branch")
                                        .with_icon(IconKind::ForkBranch)
                                        .active(self.stage.active_slide_id == "S2b")
                                        .accent(0x107C41),
                                    RibbonCommand::simple("present", "Slide Show")
                                        .with_icon(IconKind::PresentScreen),
                                    RibbonCommand::simple("export-pptx", "Export .pptx")
                                        .with_icon(IconKind::ExportDoc)
                                        .accent(0xC43E1C),
                                ],
                                rows: vec![],
                            },
                        },
                    ],
                },
                RibbonTab {
                    id: "insert".into(),
                    label: "Insert".into(),
                    groups: vec![RibbonGroup {
                        title: "SLIDES & OBJECTS".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("new-slide", "New Slide")
                                    .with_icon(IconKind::NewSlide)
                                    .accent(0xC43E1C),
                                RibbonCommand::simple("draw-embed-word", "Embed Diagram")
                                    .with_icon(IconKind::DiagramNodes),
                            ],
                            rows: vec![],
                        },
                    }],
                },
                RibbonTab {
                    id: "design".into(),
                    label: "Design".into(),
                    groups: vec![RibbonGroup {
                        title: "THEMES & TRACK".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("layout-slide", "Cycle Track")
                                    .with_icon(IconKind::LayoutGrid),
                                RibbonCommand::simple("toggle-dark", "Dark / Light")
                                    .with_icon(IconKind::FillBucket),
                            ],
                            rows: vec![],
                        },
                    }],
                },
                RibbonTab {
                    id: "transitions".into(),
                    label: "Transitions".into(),
                    groups: vec![RibbonGroup {
                        title: "NAVIGATION".into(),
                        layout: RibbonGroupLayout::StackedRows(vec![vec![
                            RibbonCommand::simple("slide-prev", "◀ Prev Slide"),
                            RibbonCommand::simple("slide-next", "Next Slide ▶"),
                            RibbonCommand::simple("jump-cfo", "CFO Branch"),
                        ]]),
                    }],
                },
                RibbonTab {
                    id: "slideshow".into(),
                    label: "Slide Show".into(),
                    groups: vec![RibbonGroup {
                        title: "START SLIDE SHOW".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("present", "From Current")
                                    .with_icon(IconKind::PresentScreen)
                                    .active(self.stage.present_mode)
                                    .accent(0xC43E1C),
                                RibbonCommand::simple("slide-first", "From Start")
                                    .with_icon(IconKind::JupyterPlay),
                            ],
                            rows: vec![],
                        },
                    }],
                },
            ],
            Pillar::Dispatch => vec![
                RibbonTab {
                    id: "home".into(),
                    label: "Home".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "NEW & RESPOND".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("new-mail", "New Email")
                                        .with_icon(IconKind::MailCompose)
                                        .active(true)
                                        .accent(0x0F6CBD),
                                    RibbonCommand::simple("reply", "Reply")
                                        .with_icon(IconKind::ReplyArrow),
                                ],
                                rows: vec![
                                    vec![
                                        RibbonCommand::simple("reply-all", "Reply All"),
                                        RibbonCommand::simple("forward-mail", "Forward"),
                                        RibbonCommand::simple("archive-mail", "Archive"),
                                        RibbonCommand::simple("delete-mail", "Delete"),
                                    ],
                                    vec![
                                        RibbonCommand::simple(
                                            "exchange-connect",
                                            if self.exchange_connected {
                                                "Exchange ● Live"
                                            } else {
                                                "Connect M365"
                                            },
                                        )
                                        .active(self.exchange_connected || self.exchange_setup_open)
                                        .accent(0x0F6CBD),
                                        RibbonCommand::simple(
                                            "exchange-sync",
                                            if self.exchange_syncing {
                                                "Syncing…"
                                            } else {
                                                "Sync Now"
                                            },
                                        )
                                        .with_icon(IconKind::ShieldCheck)
                                        .active(self.exchange_connected)
                                        .accent(0x107C41),
                                    ],
                                ],
                            },
                        },
                        RibbonGroup {
                            title: "FOLIO + OUTLOOK GUARD".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("cryst-write", "→ OmniWrite")
                                        .with_icon(IconKind::ExportDoc)
                                        .accent(0x185ABD),
                                    RibbonCommand::simple("cryst-stage", "→ OmniShow")
                                        .with_icon(IconKind::PresentScreen)
                                        .accent(0xC43E1C),
                                    RibbonCommand::simple(
                                        "fix-contradiction",
                                        if self.contradiction_fixed {
                                            "Verified"
                                        } else {
                                            "Fix Drift"
                                        },
                                    )
                                    .with_icon(IconKind::ShieldCheck)
                                    .active(!self.contradiction_fixed)
                                    .accent(0xC42B1C),
                                ],
                                rows: vec![],
                            },
                        },
                    ],
                },
                RibbonTab {
                    id: "send".into(),
                    label: "Send / Receive".into(),
                    groups: vec![RibbonGroup {
                        title: "EXCHANGE SYNC & PROTOCOL".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("exchange-sync", "Send / Receive All")
                                    .with_icon(IconKind::JupyterPlay)
                                    .active(true)
                                    .accent(0x0F6CBD),
                                RibbonCommand::simple("exchange-connect", "Account & OAuth2")
                                    .with_icon(IconKind::ShieldCheck)
                                    .accent(0x107C41),
                            ],
                            rows: vec![vec![
                                RibbonCommand::simple("toggle-read", "Mark Unread/Read"),
                                RibbonCommand::simple("save-draft", "Save Draft"),
                            ]],
                        },
                    }],
                },
                RibbonTab {
                    id: "view".into(),
                    label: "View".into(),
                    groups: vec![RibbonGroup {
                        title: "MAILBOX VIEWS".into(),
                        layout: RibbonGroupLayout::StackedRows(vec![vec![
                            RibbonCommand::simple("mail-focused", "Focused")
                                .active(self.outlook_focused_only),
                            RibbonCommand::simple("mail-all", "All Mail")
                                .active(!self.outlook_focused_only),
                            RibbonCommand::simple("mail-commitments", "Commitments")
                                .active(self.mail_folder == "Commitments Ledger"),
                            RibbonCommand::simple("theme-studio", "Themes"),
                        ]]),
                    }],
                },
                RibbonTab {
                    id: "help".into(),
                    label: "Help".into(),
                    groups: vec![RibbonGroup {
                        title: "EXCHANGE PROTOCOL & GUARD".into(),
                        layout: RibbonGroupLayout::TallAndStack {
                            tall: vec![
                                RibbonCommand::simple("fix-contradiction", "Run Drift Check")
                                    .with_icon(IconKind::ShieldCheck)
                                    .accent(0x0F6CBD),
                                RibbonCommand::simple("exchange-connect", "Setup Guide")
                                    .with_icon(IconKind::CodeScan)
                                    .accent(0x107C41),
                            ],
                            rows: vec![],
                        },
                    }],
                },
            ],
            Pillar::Draw => vec![
                RibbonTab {
                    id: "home".into(),
                    label: "Home".into(),
                    groups: vec![
                        RibbonGroup {
                            title: "CODE & DATABASE AI".into(),
                            layout: RibbonGroupLayout::TallAndStack {
                                tall: vec![
                                    RibbonCommand::simple("draw-reconcile", "Scan Code")
                                        .with_icon(IconKind::CodeScan)
                                        .active(self.diagram.stale_count() > 0)
                                        .accent(0x0F766E)
                                        .badge(format!("{} stale", self.diagram.stale_count())),
                                    RibbonCommand::simple("draw-embed-word", "→ OmniWrite")
                                        .with_icon(IconKind::ExportDoc)
                                        .accent(0x185ABD),
                                    RibbonCommand::simple("draw-export-excel", "→ OmniSheet")
                                        .with_icon(IconKind::TableGrid)
                                        .accent(0x107C41),
                                ],
                                rows: vec![],
                            },
                        },
                        RibbonGroup {
                            title: "EXCHANGE (SIDECAR)".into(),
                            layout: RibbonGroupLayout::StackedRows(vec![
                                vec![
                                    RibbonCommand::simple("vsdx", "Export Visio (.vsdx)")
                                        .with_icon(IconKind::DiagramNodes),
                                ],
                                vec![
                                    RibbonCommand::simple("pdf", "Export 300dpi PDF / SVG")
                                        .with_icon(IconKind::ExportDoc),
                                ],
                            ]),
                        },
                    ],
                },
                RibbonTab {
                    id: "arrange".into(),
                    label: "Arrange".into(),
                    groups: vec![RibbonGroup {
                        title: "QUICK INSERT".into(),
                        layout: RibbonGroupLayout::StackedRows(vec![vec![
                            RibbonCommand::simple("draw-add-service", "+ Rust Crate"),
                            RibbonCommand::simple("draw-add-table", "+ Table (PK/FK)"),
                            RibbonCommand::simple("draw-add-sidecar", "+ Crucible VM"),
                        ]]),
                    }],
                },
                RibbonTab {
                    id: "layers".into(),
                    label: "Layers".into(),
                    groups: vec![RibbonGroup {
                        title: "FILTER & EXPORT".into(),
                        layout: RibbonGroupLayout::StackedRows(vec![vec![
                            RibbonCommand::simple("draw-layer-all", "All Layers")
                                .active(self.diagram.active_layer_filter.is_none()),
                            RibbonCommand::simple("draw-layer-rust", "Rust Core"),
                            RibbonCommand::simple("draw-layer-db", "Database ERD"),
                            RibbonCommand::simple("draw-layer-sidecar", "Sidecars"),
                        ]]),
                    }],
                },
            ],
        };

        let active_title = self
            .workspace_docs
            .iter()
            .find(|d| d.id == self.active_doc_id)
            .map_or("FY27_Strategic_Outlook.folio", |d| d.filename.as_str())
            .to_owned();

        RibbonModel {
            workspace_title: active_title,
            sync_badge: "Zone A Synced".into(),
            modes,
            active_mode_id: self.pillar.id().into(),
            tabs,
            active_tab_id: self.active_tab_id.clone(),
            ai_bar: AiCommandBar {
                prompt_hint: "Search commands, files, or ask Ember…".into(),
                active_agents: 4,
                status_label: format!("Scenario: {layer_name}"),
                live_sync_label: "⌘K".into(),
            },
            ember_open: self.ember_open,
            dark_mode: self.dark_mode,
            theme_label: theme_tokens.name,
            leading_inset: 0.0,
            trailing_inset: 0.0,
        }
    }

    pub fn handle_command(&mut self, cmd: &str) {
        match cmd {
            // Quick Access Toolbar & Global
            "qat-save" => {
                let _ = self.save_workspace();
            }
            "qat-undo" => self.undo_active(),
            "qat-redo" => self.redo_active(),
            "toggle-dark" => {
                let target = if self.dark_mode {
                    "office-light"
                } else {
                    "office-dark"
                };
                self.select_theme(target);
            }
            "theme-studio" => {
                self.theme_studio_open = !self.theme_studio_open;
            }
            "theme-cycle" => self.cycle_theme(),
            "theme-paper-mode" => self.toggle_keep_paper_light(),
            "theme-export" => {
                let _ = self.export_active_theme_json();
            }
            "zoom-in" => self.adjust_zoom(10),
            "zoom-out" => self.adjust_zoom(-10),
            "zoom-reset" => {
                self.set_zoom_f32(100.0);
                self.status_toast = "Zoom reset to 100%".into();
            }

            // Clipboard & Format Painter across Word / Sheet / Dispatch
            "copy" => {
                if self.pillar == Pillar::Sheet {
                    self.sheet_clipboard = Some(self.sheet.selected_raw_or_formula());
                    self.status_toast =
                        format!("Copied cell {}", self.sheet.selected_address());
                } else {
                    let sel = self.doc_body.selected();
                    self.clipboard_text = if sel.is_empty() {
                        self.doc_body
                            .text
                            .lines()
                            .next()
                            .unwrap_or_default()
                            .to_owned()
                    } else {
                        sel.to_owned()
                    };
                    self.status_toast =
                        format!("Copied {} chars to Folio clipboard", self.clipboard_text.len());
                }
            }
            "cut" => {
                if self.pillar == Pillar::Sheet {
                    self.sheet_clipboard = Some(self.sheet.selected_raw_or_formula());
                    self.formula_edit = TextEdit::new("0");
                    self.commit_formula_bar();
                    self.status_toast =
                        format!("Cut cell {}", self.sheet.selected_address());
                } else {
                    let sel = self.doc_body.selected().to_owned();
                    if !sel.is_empty() {
                        self.clipboard_text = sel;
                        self.doc_body.insert("");
                    } else {
                        self.clipboard_text = self
                            .doc_body
                            .text
                            .lines()
                            .last()
                            .unwrap_or_default()
                            .to_owned();
                    }
                    self.status_toast = "Cut selection to Folio clipboard".into();
                }
            }
            "paste" => {
                if self.pillar == Pillar::Sheet {
                    if let Some(val) = self.sheet_clipboard.clone() {
                        self.formula_edit = TextEdit::new(val);
                        self.commit_formula_bar();
                    } else {
                        self.status_toast = "Sheet clipboard empty".into();
                    }
                } else if !self.clipboard_text.is_empty() {
                    let clip = self.clipboard_text.clone();
                    self.doc_body.insert(&format!(" {clip}"));
                    self.status_toast = format!("Pasted {} chars into Word", clip.len());
                } else {
                    self.doc_body.insert(" [Pasted summary note]");
                    self.status_toast = "Inserted snippet into Word".into();
                }
            }
            "painter" => {
                self.format_painter_armed = !self.format_painter_armed;
                if !self.format_painter_armed && self.bold_active {
                    self.doc_body.toggle_mark(Mark::Bold);
                }
                self.status_toast = if self.format_painter_armed {
                    "Format Painter armed (click target text)".into()
                } else {
                    "Format Painter applied".into()
                };
            }

            // Word Home + Secondary Tabs
            "toggle-bold" => {
                self.bold_active = !self.bold_active;
                self.doc_body.toggle_mark(Mark::Bold);
                self.status_toast = format!(
                    "Bold {}",
                    if self.bold_active { "On" } else { "Off" }
                );
            }
            "toggle-italic" => {
                self.italic_active = !self.italic_active;
                self.doc_body.toggle_mark(Mark::Italic);
                self.status_toast = format!(
                    "Italic {}",
                    if self.italic_active { "On" } else { "Off" }
                );
            }
            "toggle-underline" => {
                self.underline_active = !self.underline_active;
                self.doc_body.toggle_mark(Mark::Underline);
                self.status_toast = format!(
                    "Underline {}",
                    if self.underline_active { "On" } else { "Off" }
                );
            }
            "toggle-strike" => {
                self.strike_active = !self.strike_active;
                self.doc_body.toggle_mark(Mark::Strike);
                self.status_toast = format!(
                    "Strikethrough {}",
                    if self.strike_active { "On" } else { "Off" }
                );
            }
            "font-family" => {
                self.doc_font_family = match self.doc_font_family.as_str() {
                    "Aptos" => "Calibri".into(),
                    "Calibri" => "Georgia".into(),
                    "Georgia" => "Inter".into(),
                    _ => "Aptos".into(),
                };
                self.status_toast = format!("Document font → {}", self.doc_font_family);
            }
            "font-size" => {
                self.doc_font_size = match self.doc_font_size as i32 {
                    11 => 12.0,
                    12 => 14.0,
                    14 => 10.5,
                    _ => 11.5,
                };
                self.status_toast = format!("Font size → {} pt", self.doc_font_size);
            }
            "font-grow" => {
                self.doc_font_size = (self.doc_font_size + 1.0).min(20.0);
                self.status_toast = format!("Font size → {} pt", self.doc_font_size);
            }
            "font-shrink" => {
                self.doc_font_size = (self.doc_font_size - 1.0).max(9.0);
                self.status_toast = format!("Font size → {} pt", self.doc_font_size);
            }
            "font-fill" => {
                self.doc_highlight = !self.doc_highlight;
                self.status_toast = format!(
                    "Text highlight {}",
                    if self.doc_highlight { "On" } else { "Off" }
                );
            }
            "bullets" => {
                self.doc_body.toggle_block(Block::Bullet(0));
                self.status_toast = "Toggled bullet list".into();
            }
            "numbers" => {
                self.doc_body.toggle_block(Block::Numbered(0));
                self.status_toast = "Toggled numbered list".into();
            }
            "borders" => {
                if self.pillar == Pillar::Sheet {
                    self.sheet_table_banded = !self.sheet_table_banded;
                    self.status_toast = "Toggled Excel cell borders".into();
                } else {
                    self.doc_block_border = !self.doc_block_border;
                    self.status_toast = format!(
                        "Paragraph border {}",
                        if self.doc_block_border { "On" } else { "Off" }
                    );
                }
            }
            "align-left" => {
                self.doc_align = "left";
                self.status_toast = "Paragraph alignment: Left".into();
            }
            "align-center" => {
                self.doc_align = "center";
                self.status_toast = "Paragraph alignment: Center".into();
            }
            "align-right" => {
                self.doc_align = "right";
                self.status_toast = "Paragraph alignment: Right".into();
            }
            "align-justify" => {
                self.doc_align = "justify";
                self.status_toast = "Paragraph alignment: Justify".into();
            }
            "style-normal" => {
                self.active_style = "Normal".into();
                self.doc_font_size = 11.5;
                self.status_toast = "Style → Normal".into();
            }
            "style-h1" => {
                self.active_style = "Heading 1".into();
                self.doc_font_size = 13.5;
                self.status_toast = "Style → Heading 1".into();
            }
            "style-h2" => {
                self.active_style = "Heading 2".into();
                self.doc_font_size = 12.5;
                self.status_toast = "Style → Heading 2".into();
            }
            "word-add-table-row" => {
                let (_, rev, margin, _) = self.active_layer_metrics();
                let n = self.doc_extra_table_rows.len() + 1;
                self.doc_extra_table_rows.push((
                    format!("Sensitivity Scenario #{n}"),
                    "Sheet1!B2:E9".into(),
                    rev,
                    format!("Margin {margin}"),
                ));
                self.status_toast = "Added linked row to Word FY27 Summary Table".into();
            }
            "word-insert-chip" => {
                let (name, rev, margin, _) = self.active_layer_metrics();
                self.doc_body
                    .insert(&format!(" [{name}: {rev} / {margin}]"));
                self.status_toast = "Inserted live scenario field into Word body".into();
            }
            "word-page-break" => {
                self.doc_body.insert("\n\n--- Page Break ---\n\n");
                self.status_toast = "Inserted page break into Word document".into();
            }
            "word-add-comment" => {
                let n = self.dialectic_notes.len() + 1;
                self.show_dialectic_margin = true;
                self.dialectic_notes.push(DialecticNote {
                    agent: "Reviewer".into(),
                    role_badge: "NOTE".into(),
                    accent_hex: 0x185ABD,
                    headline: format!("Review Comment #{n}"),
                    detail: "Verify Monterrey Q3 working capital assumptions before Board distribution.".into(),
                    provenance: "Word §1".into(),
                });
                self.status_toast = "Added Modern Comment card".into();
            }
            "margin-normal" => {
                self.doc_margin_px = 64.0;
                self.status_toast = "Page margins: Normal (1 in)".into();
            }
            "margin-narrow" => {
                self.doc_margin_px = 36.0;
                self.status_toast = "Page margins: Narrow (0.5 in)".into();
            }
            "margin-wide" => {
                self.doc_margin_px = 92.0;
                self.status_toast = "Page margins: Wide (1.5 in)".into();
            }
            "spacing-tight" => {
                self.doc_line_height = 15.0;
                self.status_toast = "Line spacing: Single (1.0x)".into();
            }
            "spacing-relaxed" => {
                self.doc_line_height = 22.0;
                self.status_toast = "Line spacing: 1.5x".into();
            }
            "toggle-ruler" => {
                self.show_word_ruler = !self.show_word_ruler;
            }
            "harper-check" => self.run_live_harper_proofread(),
            "harper-fix" => self.apply_harper_fix(),
            "export-docx" => {
                let _ = self.export_office_file("docx");
            }
            "view-read" => {
                self.word_read_mode = true;
                self.status_toast = "Switched to Word Read Mode".into();
            }
            "view-print" => {
                self.word_read_mode = false;
                self.status_toast = "Switched to Print Layout".into();
            }
            "toggle-nav" => {
                self.show_word_nav = !self.show_word_nav;
            }
            "toggle-margin" => self.show_dialectic_margin = !self.show_dialectic_margin,

            // Excel Home + Secondary Tabs
            "bold" => {
                self.sheet_bold = !self.sheet_bold;
                self.status_toast = format!(
                    "Excel cell Bold {}",
                    if self.sheet_bold { "On" } else { "Off" }
                );
            }
            "italic" => {
                self.sheet_italic = !self.sheet_italic;
                self.status_toast = format!(
                    "Excel cell Italic {}",
                    if self.sheet_italic { "On" } else { "Off" }
                );
            }
            "fill" => {
                let modes = OnionSkinMode::ALL;
                let idx = modes
                    .iter()
                    .position(|&m| m == self.sheet.onion_mode)
                    .unwrap_or(0);
                self.sheet.onion_mode = modes[(idx + 1) % modes.len()];
                self.status_toast = format!("Sheet visual fill → {}", self.sheet.onion_mode.label());
            }
            "align-l" => {
                self.sheet_align = "left";
                self.status_toast = "Excel alignment: Left".into();
            }
            "align-c" => {
                self.sheet_align = "center";
                self.status_toast = "Excel alignment: Center".into();
            }
            "align-r" => {
                self.sheet_align = "right";
                self.status_toast = "Excel alignment: Right".into();
            }
            "wrap" => {
                self.sheet_wrap = !self.sheet_wrap;
                self.status_toast = format!(
                    "Wrap Text {}",
                    if self.sheet_wrap { "On" } else { "Off" }
                );
            }
            "merge" => {
                let addr = self.sheet.selected_address();
                self.status_toast = format!("Toggled Merge & Center on {addr}");
            }
            "num-fmt" => {
                self.sheet_num_fmt_idx = (self.sheet_num_fmt_idx + 1) % 3;
                let label = ["Currency ($M)", "Percent (%)", "General"][self.sheet_num_fmt_idx];
                self.status_toast = format!("Number Format → {label}");
            }
            "fmt-pct" => {
                let sel = self.sheet.selected;
                if let Some(layer) = self.sheet.active_mut()
                    && let Some(cell) = layer.cells.get_mut(&sel)
                    && let Some(n) = cell.numeric
                {
                    cell.display = format!("{n:.1}%");
                }
                self.status_toast = format!("Formatted {} as %", self.sheet.selected_address());
            }
            "fmt-comma" => {
                let sel = self.sheet.selected;
                if let Some(layer) = self.sheet.active_mut()
                    && let Some(cell) = layer.cells.get_mut(&sel)
                    && let Some(n) = cell.numeric
                {
                    cell.display = format!("{n:.2}");
                }
                self.status_toast = format!(
                    "Applied comma decimal style to {}",
                    self.sheet.selected_address()
                );
            }
            "cond-fmt" => {
                self.sheet.onion_mode = if self.sheet.onion_mode == OnionSkinMode::DeltaHeatmap {
                    OnionSkinMode::OnionOverlay
                } else {
                    OnionSkinMode::DeltaHeatmap
                };
                self.status_toast = format!(
                    "Conditional Formatting → {}",
                    self.sheet.onion_mode.label()
                );
            }
            "fmt-table" => {
                self.sheet_table_banded = !self.sheet_table_banded;
                self.status_toast = format!(
                    "Excel Table Style {}",
                    if self.sheet_table_banded { "Applied" } else { "Cleared" }
                );
            }
            "autosum" => self.run_autosum(),
            "sheet-fx" => self.insert_formula_helper(),
            "toggle-formulas" => {
                self.sheet.show_formulas = !self.sheet.show_formulas;
                self.status_toast = format!(
                    "Show Formulas {}",
                    if self.sheet.show_formulas { "On" } else { "Off" }
                );
            }
            "filter" => {
                self.sheet_filter_active = !self.sheet_filter_active;
                self.status_toast = format!(
                    "AutoFilter {}",
                    if self.sheet_filter_active { "Enabled" } else { "Disabled" }
                );
            }
            "sheet-new" => self.add_new_worksheet(),
            "toggle-layers-rail" => {
                self.sheet.show_layers_rail = !self.sheet.show_layers_rail;
            }
            "export-csv" => {
                let _ = self.export_csv_file();
            }
            "export-xlsx" => {
                let _ = self.export_office_file("xlsx");
            }
            "cycle-layer" => self.cycle_scenario_layer(),
            "mode-flat" => self.sheet.onion_mode = OnionSkinMode::Flat,
            "mode-onion" => self.sheet.onion_mode = OnionSkinMode::OnionOverlay,
            "mode-heat" => self.sheet.onion_mode = OnionSkinMode::DeltaHeatmap,
            "mode-zpeel" => self.sheet.onion_mode = OnionSkinMode::ZPeel,
            "fork-layer" => self.fork_ai_scenario_layer(),
            "sync-write" => {
                self.sync_cross_pillar_views();
                self.status_toast = match self.push_local_sync_tick() {
                    Ok(()) => "Synced Sheet1 active layer → Word & PowerPoint".into(),
                    Err(reason) => format!("Could not record local sync revision: {reason}"),
                };
            }

            // PowerPoint Stage
            "new-slide" => self.add_new_slide(),
            "layout-slide" => self.cycle_slide_layout(),
            "jump-cfo" => self.stage.jump_to("S2b"),
            "slide-prev" => {
                self.stage.step_slide(-1);
                self.status_toast = format!("Slide → {}", self.stage.active_slide_id);
            }
            "slide-next" => {
                self.stage.step_slide(1);
                self.status_toast = format!("Slide → {}", self.stage.active_slide_id);
            }
            "slide-first" => {
                self.stage.jump_to("S1");
                self.stage.present_mode = true;
                self.status_toast = "Started Slide Show from Slide 1".into();
            }
            "present" => {
                self.stage.present_mode = !self.stage.present_mode;
                self.status_toast = if self.stage.present_mode {
                    "Entered OmniShow presentation mode".into()
                } else {
                    "Exited OmniShow presentation mode".into()
                };
            }
            "export-pptx" => {
                let _ = self.export_pptx_file();
            }

            // Outlook / OmniMail
            "new-mail" => self.compose_new_mail(),
            "reply" => self.open_reply_mode(false),
            "reply-all" => self.open_reply_mode(true),
            "forward-mail" => self.open_forward_mode(),
            "archive-mail" => self.archive_selected_mail(),
            "delete-mail" => self.delete_selected_mail(),
            "toggle-read" => self.toggle_selected_mail_read(),
            "save-draft" => self.save_active_mail_draft(),
            "exchange-connect" => {
                self.exchange_setup_open = !self.exchange_setup_open;
                self.outlook_nav_tab = "Mail".into();
            }
            "exchange-sync" => self.trigger_exchange_sync(),
            "mail-focused" => {
                self.outlook_focused_only = true;
                self.mail_folder = "Inbox".into();
                self.outlook_nav_tab = "Mail".into();
            }
            "mail-all" => {
                self.outlook_focused_only = false;
                self.outlook_nav_tab = "Mail".into();
            }
            "mail-commitments" => {
                self.mail_folder = "Commitments Ledger".into();
            }
            "cryst-write" => {
                self.crystallized_banner =
                    Some("Crystallized CFO thread into §1 Executive Summary in Word.".into());
                self.switch_pillar(Pillar::Write);
            }
            "cryst-stage" => {
                self.crystallized_banner =
                    Some("Generated S2b CFO Objection slide from thread context.".into());
                self.switch_pillar(Pillar::Stage);
                self.stage.jump_to("S2b");
            }
            "fix-contradiction" => self.fix_outlook_contradiction(),

            // OmniDraw
            "draw-reconcile" => self.handle_ember_action("reconcile_erd"),
            "draw-embed-word" => self.embed_diagram_in_write(),
            "draw-export-excel" => self.export_erd_to_sheet(),
            "vsdx" => {
                let _ = self.export_diagram_file("drawio");
            }
            "pdf" => {
                let _ = self.export_diagram_file("svg");
            }
            "draw-add-service" => self.add_diagram_stencil("Rust Crate"),
            "draw-add-table" => self.add_diagram_stencil("Table (PK/FK)"),
            "draw-add-sidecar" => self.add_diagram_stencil("Crucible VM"),
            "draw-layer-all" => self.diagram.active_layer_filter = None,
            "draw-layer-rust" => self.diagram.active_layer_filter = Some("Rust Core".into()),
            "draw-layer-db" => self.diagram.active_layer_filter = Some("Database ERD".into()),
            "draw-layer-sidecar" => self.diagram.active_layer_filter = Some("Sidecars".into()),
            _ => {}
        }
    }
}

impl Default for FolioApp {
    fn default() -> Self {
        Self::new()
    }
}

fn extract_cell_display(snapshot: &Value, sheet_id: &str, addr: &str) -> Option<String> {
    if let Some(txt) = snapshot["formatted"][sheet_id][addr]["text"]
        .as_str()
        .filter(|s| !s.is_empty())
    {
        return Some(txt.to_owned());
    }
    let calc = &snapshot["calculated"][sheet_id][addr];
    if let Some(n) = calc.as_f64() {
        if (n - n.round()).abs() < 1e-9 {
            return Some(format!("{}", n.round() as i64));
        }
        return Some(format!("{n:.1}"));
    }
    if let Some(s) = calc.as_str() {
        return Some(s.to_owned());
    }
    if let Some(b) = calc.as_bool() {
        return Some(if b { "TRUE" } else { "FALSE" }.to_owned());
    }
    None
}

fn seed_ironcalc_via_folio_core(session: &str) -> (String, String, String) {
    let get_resp: Value = serde_json::from_str(&folio_core::api::dispatch(
        json!({"op":"get","session":session}).to_string(),
    ))
    .unwrap_or_default();
    let sheet_id = get_resp["value"]["workspace"]["sheets"][0]["id"]
        .as_str()
        .unwrap_or("sheet-1")
        .to_owned();

    let cells_req = json!({
        "op": "cells",
        "session": session,
        "cells": [
            {"sheetId": sheet_id, "address": "B5", "value": "9.8"},
            {"sheetId": sheet_id, "address": "C5", "value": "10.4"},
            {"sheetId": sheet_id, "address": "D5", "value": "11.1"},
            {"sheetId": sheet_id, "address": "E5", "value": "11.5"},
            {"sheetId": sheet_id, "address": "F5", "value": "=SUM(B5:E5)"},
            {"sheetId": sheet_id, "address": "B8", "value": "40.8"},
            {"sheetId": sheet_id, "address": "C8", "value": "41.0"},
            {"sheetId": sheet_id, "address": "D8", "value": "41.4"},
            {"sheetId": sheet_id, "address": "E8", "value": "41.6"},
            {"sheetId": sheet_id, "address": "F8", "value": "=AVERAGE(B8:E8)"}
        ]
    });
    let cells_resp: Value =
        serde_json::from_str(&folio_core::api::dispatch(cells_req.to_string())).unwrap_or_default();

    let rev = extract_cell_display(&cells_resp["value"], &sheet_id, "F5")
        .map(|s| format!("${s}M"))
        .unwrap_or_else(|| "$42.8M".into());
    let margin = extract_cell_display(&cells_resp["value"], &sheet_id, "F8")
        .map(|s| format!("{s}%"))
        .unwrap_or_else(|| "41.2%".into());
    (sheet_id, rev, margin)
}

fn run_harper_via_folio_core(sample_text: &str) -> ProofingSummary {
    let resp: Value = serde_json::from_str(&folio_core::api::dispatch(
        json!({
            "op": "proofread",
            "text": sample_text,
            "language": "en-US"
        })
        .to_string(),
    ))
    .unwrap_or_default();
    let issues = resp["value"]["issues"].as_array();
    let count = issues.map_or(0, Vec::len);
    let mut first_orig = None;
    let mut first_fix = None;
    let suggestion = issues
        .and_then(|arr| {
            arr.iter().find_map(|i| {
                let orig = i["text"].as_str().unwrap_or("");
                let rep = i["suggestions"]
                    .as_array()
                    .and_then(|s| s.first())
                    .and_then(Value::as_str)
                    .unwrap_or("");
                if !orig.is_empty() && !rep.is_empty() {
                    first_orig = Some(orig.to_owned());
                    first_fix = Some(rep.to_owned());
                    Some(format!("\"{orig}\" → \"{rep}\""))
                } else {
                    None
                }
            })
        })
        .unwrap_or_else(|| "Harper local check clean".into());
    ProofingSummary {
        issue_count: count,
        sample_suggestion: suggestion,
        first_orig,
        first_fix,
    }
}

fn build_model_cells(
    amer: [f64; 5],
    emea: [f64; 5],
    apac: [f64; 5],
    gm: [f64; 5],
    formula_override: Option<&str>,
    eval_rev_override: &str,
    eval_margin_override: &str,
) -> BTreeMap<(usize, usize), CellValue> {
    let mut cells = BTreeMap::new();
    let headers = [
        "Operating Line Item",
        "Q1 '27",
        "Q2 '27",
        "Q3 '27",
        "Q4 '27",
        "FY27 Total",
        "YoY Δ",
        "Driver Note",
    ];
    for (c, h) in headers.iter().enumerate() {
        cells.insert(
            (0, c),
            CellValue::text(*h).with_role(CellFormatRole::TableHeader),
        );
    }

    cells.insert(
        (1, 0),
        CellValue::text("Americas Enterprise ($M)").with_role(CellFormatRole::Normal),
    );
    cells.insert(
        (2, 0),
        CellValue::text("EMEA Commercial ($M)").with_role(CellFormatRole::Normal),
    );
    cells.insert(
        (3, 0),
        CellValue::text("APAC & Hardware ($M)").with_role(CellFormatRole::Normal),
    );
    cells.insert(
        (4, 0),
        CellValue::text("Total Net Revenue ($M)").with_role(CellFormatRole::Subtotal),
    );
    cells.insert(
        (5, 0),
        CellValue::text("Direct COGS & Tariffs ($M)").with_role(CellFormatRole::Normal),
    );
    cells.insert(
        (6, 0),
        CellValue::text("Gross Profit ($M)").with_role(CellFormatRole::Subtotal),
    );
    cells.insert(
        (7, 0),
        CellValue::text("Gross Margin (%)").with_role(CellFormatRole::GrandTotal),
    );
    cells.insert(
        (8, 0),
        CellValue::text("R&D + Cloud Compute ($M)").with_role(CellFormatRole::Normal),
    );
    cells.insert(
        (9, 0),
        CellValue::text("Operating EBITDA ($M)").with_role(CellFormatRole::GrandTotal),
    );

    for i in 0..5 {
        let rev = amer[i] + emea[i] + apac[i];
        let gp = rev * (gm[i] / 100.0);
        let cogs = rev - gp;
        let rnd = rev * 0.16;
        let ebitda = gp - rnd - rev * 0.04;

        cells.insert(
            (1, i + 1),
            CellValue::number(format!("${:.1}M", amer[i]), amer[i], None),
        );
        cells.insert(
            (2, i + 1),
            CellValue::number(format!("${:.1}M", emea[i]), emea[i], None),
        );
        cells.insert(
            (3, i + 1),
            CellValue::number(format!("${:.1}M", apac[i]), apac[i], None),
        );

        let rev_disp = if i == 4 && !eval_rev_override.is_empty() {
            eval_rev_override.to_owned()
        } else {
            format!("${rev:.1}M")
        };
        cells.insert(
            (4, i + 1),
            CellValue::number(
                rev_disp,
                rev,
                if i == 4 {
                    Some(formula_override.unwrap_or("=SUM(B5:E5)"))
                } else {
                    Some("=SUM(B2:B4)")
                },
            )
            .with_role(CellFormatRole::Subtotal),
        );
        cells.insert(
            (5, i + 1),
            CellValue::number(format!("${cogs:.1}M"), cogs, None),
        );
        cells.insert(
            (6, i + 1),
            CellValue::number(format!("${gp:.1}M"), gp, Some("=B5-B6"))
                .with_role(CellFormatRole::Subtotal),
        );

        let gm_disp = if i == 4 && !eval_margin_override.is_empty() {
            eval_margin_override.to_owned()
        } else {
            format!("{:.1}%", gm[i])
        };
        cells.insert(
            (7, i + 1),
            CellValue::number(
                gm_disp,
                gm[i],
                if i == 4 {
                    Some(formula_override.unwrap_or("=AVERAGE(B8:E8)"))
                } else {
                    Some("=B7/B5")
                },
            )
            .with_role(CellFormatRole::GrandTotal),
        );
        cells.insert(
            (8, i + 1),
            CellValue::number(format!("${rnd:.1}M"), rnd, None),
        );
        cells.insert(
            (9, i + 1),
            CellValue::number(format!("${ebitda:.1}M"), ebitda, Some("=B7-B9-S&M"))
                .with_role(CellFormatRole::GrandTotal),
        );
    }

    cells.insert((1, 6), CellValue::text("+11.2%"));
    cells.insert((2, 6), CellValue::text("+8.4%"));
    cells.insert((3, 6), CellValue::text("+6.1%"));
    cells.insert((4, 6), CellValue::text("+8.8%").with_role(CellFormatRole::Subtotal));
    cells.insert((7, 6), CellValue::text("Floor 34%").with_role(CellFormatRole::GrandTotal));

    cells.insert((4, 7), CellValue::text("OmniWrite §1").with_role(CellFormatRole::Subtotal));
    cells.insert((7, 7), CellValue::text("Covenant KPI").with_role(CellFormatRole::GrandTotal));

    cells
}

fn build_initial_sheet(eval_rev: &str, eval_margin: &str) -> LayeredSheet {
    let actuals = build_model_cells(
        [2.0, 2.1, 2.2, 2.3, 8.6],
        [4.2, 4.3, 4.4, 4.5, 17.4],
        [2.7, 2.8, 2.9, 3.0, 11.4],
        [39.5, 39.8, 40.0, 40.1, 39.9],
        None,
        "",
        "",
    );
    let base = build_model_cells(
        [2.5, 2.6, 2.8, 3.0, 10.9],
        [4.6, 4.9, 5.2, 5.4, 20.1],
        [2.7, 2.9, 3.1, 3.1, 11.8],
        [40.8, 41.0, 41.4, 41.6, 41.2],
        None,
        eval_rev,
        eval_margin,
    );
    let shock = build_model_cells(
        [2.4, 2.4, 2.5, 2.6, 9.9],
        [4.5, 4.6, 4.8, 5.0, 18.9],
        [2.6, 2.7, 2.8, 2.8, 10.9],
        [38.2, 37.5, 36.4, 35.1, 36.8],
        Some("=(Rev-COGS_Tariff)/Rev"),
        "$39.7M",
        "36.8%",
    );

    LayeredSheet {
        sheet_name: "FY27 Operating Model".into(),
        col_headers: [
            "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N",
        ]
        .into_iter()
        .map(String::from)
        .collect(),
        row_count: 42,
        layers: vec![
            SheetLayer {
                id: "actuals".into(),
                name: "FY26 Actuals".into(),
                author: "ERP Ledger".into(),
                visible: true,
                opacity: 0.45,
                tint_hex: 0x616161,
                cells: actuals,
            },
            SheetLayer {
                id: "base".into(),
                name: "Base Plan 2027".into(),
                author: "FP&A (IronCalc)".into(),
                visible: true,
                opacity: 0.70,
                tint_hex: 0x185ABD,
                cells: base,
            },
            SheetLayer {
                id: "shock".into(),
                name: "Tariff Shock +15%".into(),
                author: "AI Risk Agent".into(),
                visible: true,
                opacity: 1.0,
                tint_hex: 0xC42B1C,
                cells: shock,
            },
        ],
        active_layer: 2,
        onion_mode: OnionSkinMode::OnionOverlay,
        selected: (7, 5),
        notebooks: vec![NotebookCell {
            id: "nb-mc".into(),
            after_row: 9,
            language: NotebookLang::Rust,
            title: "Monte Carlo Margin & Covenant Check (10,000 paths)".into(),
            code_lines: vec![
                "let dist = ironcalc::sample_range(\"Sheet1!B5:E8\", Tariff::Normal(0.15, 0.04));"
                    .into(),
                "let p05 = dist.percentile(0.05); assert!(p05 >= 0.34, \"Covenant floor 34%\");"
                    .into(),
            ],
            bound_ranges: vec!["Sheet1!B5:E8".into(), "Sheet1!F8".into()],
            output_lines: vec![
                "P50 Margin: 36.8% | P05 Downside: 34.2% (Pass)".into(),
                "Bound directly to Word §1 and PowerPoint Slide 1".into(),
            ],
            sparkline: vec![40.8, 39.4, 38.2, 37.5, 36.4, 35.1, 36.0, 36.8, 37.4],
            status: CellRunStatus::Synced,
            expanded: true,
        }],
        show_layers_rail: true,
        show_formulas: false,
        zoom_scale: 1.0,
    }
}

fn build_blank_worksheet(name: &str) -> LayeredSheet {
    let mut cells = BTreeMap::new();
    cells.insert(
        (0, 0),
        CellValue::text(format!("{name} · Line Item")).with_role(CellFormatRole::TableHeader),
    );
    cells.insert(
        (0, 1),
        CellValue::text("Value").with_role(CellFormatRole::TableHeader),
    );
    cells.insert((1, 0), CellValue::text("Input A"));
    cells.insert((1, 1), CellValue::number("100", 100.0, None));
    LayeredSheet {
        sheet_name: name.into(),
        col_headers: [
            "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N",
        ]
        .into_iter()
        .map(String::from)
        .collect(),
        row_count: 42,
        layers: vec![SheetLayer {
            id: "base".into(),
            name: "Active".into(),
            author: "User".into(),
            visible: true,
            opacity: 1.0,
            tint_hex: 0x107C41,
            cells,
        }],
        active_layer: 0,
        onion_mode: OnionSkinMode::Flat,
        selected: (1, 1),
        notebooks: vec![],
        show_layers_rail: false,
        show_formulas: false,
        zoom_scale: 1.0,
    }
}

fn build_initial_worksheets(primary: LayeredSheet) -> Vec<LayeredSheet> {
    let mut assumptions_cells = BTreeMap::new();
    for (c, h) in ["Assumption Driver", "Base Plan", "Tariff +15%", "AI Hedge", "Owner"]
        .iter()
        .enumerate()
    {
        assumptions_cells.insert(
            (0, c),
            CellValue::text(*h).with_role(CellFormatRole::TableHeader),
        );
    }
    let assumption_rows = [
        ("Section 301 Hardware Tariff", "0.0%", "15.0%", "9.8%", "Trade Desk"),
        ("Monterrey Nearshore Split", "0%", "0%", "35%", "Ops / Marcus"),
        ("Q3 Inventory Buffer Days", "42 d", "42 d", "56 d", "Supply Chain"),
        ("Credit Facility P05 Floor", "34.0%", "34.0%", "34.0%", "Treasury"),
    ];
    for (idx, (k, b, t, h, o)) in assumption_rows.iter().enumerate() {
        assumptions_cells.insert((idx + 1, 0), CellValue::text(*k));
        assumptions_cells.insert((idx + 1, 1), CellValue::text(*b));
        assumptions_cells.insert((idx + 1, 2), CellValue::text(*t));
        assumptions_cells.insert((idx + 1, 3), CellValue::text(*h));
        assumptions_cells.insert((idx + 1, 4), CellValue::text(*o));
    }
    let assumptions = LayeredSheet {
        sheet_name: "Assumptions".into(),
        col_headers: [
            "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N",
        ]
        .into_iter()
        .map(String::from)
        .collect(),
        row_count: 14,
        layers: vec![SheetLayer {
            id: "assump".into(),
            name: "Assumptions".into(),
            author: "FP&A".into(),
            visible: true,
            opacity: 1.0,
            tint_hex: 0x185ABD,
            cells: assumptions_cells,
        }],
        active_layer: 0,
        onion_mode: OnionSkinMode::Flat,
        selected: (1, 2),
        notebooks: vec![],
        show_layers_rail: false,
        show_formulas: false,
        zoom_scale: 1.0,
    };

    let mut sens_cells = BTreeMap::new();
    for (c, h) in ["Tariff Rate \\ Nearshore", "0% Nearshore", "20% Nearshore", "35% Nearshore", "50% Nearshore"]
        .iter()
        .enumerate()
    {
        sens_cells.insert(
            (0, c),
            CellValue::text(*h).with_role(CellFormatRole::TableHeader),
        );
    }
    let sens_rows = [
        ("10% Tariff", "38.1%", "39.0%", "40.1%", "40.8%"),
        ("15% Tariff", "36.8%", "38.2%", "39.7%", "40.4%"),
        ("20% Tariff", "35.1%", "36.9%", "38.6%", "39.5%"),
    ];
    for (idx, (r0, c1, c2, c3, c4)) in sens_rows.iter().enumerate() {
        sens_cells.insert((idx + 1, 0), CellValue::text(*r0).with_role(CellFormatRole::Subtotal));
        sens_cells.insert((idx + 1, 1), CellValue::text(*c1));
        sens_cells.insert((idx + 1, 2), CellValue::text(*c2));
        sens_cells.insert((idx + 1, 3), CellValue::text(*c3));
        sens_cells.insert((idx + 1, 4), CellValue::text(*c4));
    }
    let sensitivity = LayeredSheet {
        sheet_name: "Sensitivity".into(),
        col_headers: [
            "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N",
        ]
        .into_iter()
        .map(String::from)
        .collect(),
        row_count: 14,
        layers: vec![SheetLayer {
            id: "sens".into(),
            name: "2D Margin Matrix".into(),
            author: "IronCalc".into(),
            visible: true,
            opacity: 1.0,
            tint_hex: 0x107C41,
            cells: sens_cells,
        }],
        active_layer: 0,
        onion_mode: OnionSkinMode::Flat,
        selected: (2, 3),
        notebooks: vec![],
        show_layers_rail: false,
        show_formulas: false,
        zoom_scale: 1.0,
    };

    let mut erd_cells = BTreeMap::new();
    for (c, h) in ["Table", "Column", "Type", "Constraint", "Source DDL"]
        .iter()
        .enumerate()
    {
        erd_cells.insert(
            (0, c),
            CellValue::text(*h).with_role(CellFormatRole::TableHeader),
        );
    }
    let erd_rows = [
        ("workspaces", "id", "uuid", "PRIMARY KEY", "sql/001_workspaces.sql"),
        ("workspaces", "rev_vector", "jsonb", "NOT NULL", "sql/001_workspaces.sql"),
        ("sheet_layers", "layer_id", "uuid", "PRIMARY KEY", "sql/002_layers.sql"),
        ("sheet_layers", "peel_z", "real", "DEFAULT 1.0", "sql/002_layers.sql"),
    ];
    for (idx, (t, col_n, ty, cn, src)) in erd_rows.iter().enumerate() {
        erd_cells.insert((idx + 1, 0), CellValue::text(*t));
        erd_cells.insert((idx + 1, 1), CellValue::text(*col_n));
        erd_cells.insert((idx + 1, 2), CellValue::text(*ty));
        erd_cells.insert((idx + 1, 3), CellValue::text(*cn));
        erd_cells.insert((idx + 1, 4), CellValue::text(*src));
    }
    let erd = LayeredSheet {
        sheet_name: "ERD Schema".into(),
        col_headers: [
            "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N",
        ]
        .into_iter()
        .map(String::from)
        .collect(),
        row_count: 14,
        layers: vec![SheetLayer {
            id: "erd".into(),
            name: "OmniDraw ERD".into(),
            author: "OmniDraw Sidecar".into(),
            visible: true,
            opacity: 1.0,
            tint_hex: 0x0F766E,
            cells: erd_cells,
        }],
        active_layer: 0,
        onion_mode: OnionSkinMode::Flat,
        selected: (4, 1),
        notebooks: vec![],
        show_layers_rail: false,
        show_formulas: false,
        zoom_scale: 1.0,
    };

    vec![primary, assumptions, sensitivity, erd]
}

fn build_stage_for_layer(layer: &str, rev: &str, margin: &str, delta: &str) -> StageDeck {
    StageDeck {
        deck_title: "FY27 Board Strategy".into(),
        active_layer_label: layer.into(),
        slides: vec![
            SlideNode {
                id: "S1".into(),
                index_label: "1".into(),
                title: format!("FY27 Outlook: {layer}"),
                subtitle: "Live data bindings from OmniSheet & OmniWrite §1 — zero pasted screenshots"
                    .into(),
                track: NarrativeTrack::Mainline,
                graph_pos: [24.0, 30.0],
                widgets: vec![
                    SlideWidget::HeroKpi {
                        label: "FY27 NET REVENUE".into(),
                        value: rev.into(),
                        delta: format!("Layer: {layer}"),
                        source_binding: "Sheet1!F5 (IronCalc)".into(),
                        accent_hex: 0x185ABD,
                    },
                    SlideWidget::HeroKpi {
                        label: "GROSS MARGIN".into(),
                        value: margin.into(),
                        delta: delta.into(),
                        source_binding: "Sheet1!F8 (IronCalc)".into(),
                        accent_hex: 0x107C41,
                    },
                    SlideWidget::MiniChart {
                        title: "Quarterly Margin Trajectory (Live Layer Curve)".into(),
                        points: vec![40.8, 38.6, 37.5, 36.4, 35.1, 36.8, 38.4],
                        accent_hex: 0xC43E1C,
                    },
                    SlideWidget::ClaimBullet {
                        text: "Monterrey nearshore shift recovers +290 bps by Q4 with zero debt covenant breach.".into(),
                        verified_source: "OmniWrite §2 · Sheet1!B8:F8".into(),
                    },
                ],
                speaker_notes: "Numbers update live as we switch between Base Plan, Tariff Shock, and AI Nearshore Hedge.".into(),
                duration_sec: 75,
            },
            SlideNode {
                id: "S2b".into(),
                index_label: "2b".into(),
                title: "CFO Deep-Dive: Debt Covenant & Working Capital".into(),
                subtitle: "Branch slide ready for Elena Rostova's margin sensitivity challenge".into(),
                track: NarrativeTrack::CfoDeepDive,
                graph_pos: [115.0, 68.0],
                widgets: vec![
                    SlideWidget::HeroKpi {
                        label: "P05 MONTE CARLO FLOOR".into(),
                        value: "34.2%".into(),
                        delta: "+20 bps vs 34% covenant".into(),
                        source_binding: "Notebook Cell #1".into(),
                        accent_hex: 0x107C41,
                    },
                    SlideWidget::CalloutCard {
                        kicker: "MITIGATION PLAYBOOK".into(),
                        body: "Forking the AI Nearshore Hedge layer restores gross margin from 36.8% to 39.7% across Q1–Q4.".into(),
                        accent_hex: 0x6D28D9,
                    },
                ],
                speaker_notes: "Jump here if the CFO probes downside tail risk.".into(),
                duration_sec: 90,
            },
            SlideNode {
                id: "S3".into(),
                index_label: "3".into(),
                title: "Dual-Machine Rust + Ember + OmniDraw Architecture".into(),
                subtitle: "TheDarkBox (macOS) ↔ Crucible (10.42.4.4) · Live Code-Linked Diagrams".into(),
                track: NarrativeTrack::TechAppendix,
                graph_pos: [204.0, 30.0],
                widgets: vec![SlideWidget::ClaimBullet {
                    text: "Ember drives all 5 pillars via folio-mcp while OmniDraw keeps SQL/code diagrams in sync.".into(),
                    verified_source: "proj_d4eda078 · Master Plan".into(),
                }],
                speaker_notes: "Transition to technical rollout milestone.".into(),
                duration_sec: 60,
            },
        ],
        edges: vec![
            SlideEdge {
                from_id: "S1".into(),
                to_id: "S2b".into(),
                trigger_question: "Covenant risk?".into(),
            },
            SlideEdge {
                from_id: "S1".into(),
                to_id: "S3".into(),
                trigger_question: "Architecture".into(),
            },
        ],
        active_slide_id: "S1".into(),
        whispers: vec![
            WhisperHint {
                kind: WhisperKind::AnticipatedObjection,
                headline: "CFO will ask: Does +15% tariff breach 34%?".into(),
                detail: "Jump to S2b for Monte Carlo P05 = 34.2% proof.".into(),
                suggested_jump_slide_id: Some("S2b".into()),
            },
            WhisperHint {
                kind: WhisperKind::LiveDataShift,
                headline: format!("Live Excel Binding: {layer}"),
                detail: format!("KPIs auto-hydrated: {rev} revenue / {margin} margin."),
                suggested_jump_slide_id: None,
            },
        ],
        present_mode: false,
        show_left_rail: false,
        show_right_rail: true,
        zoom_scale: 1.0,
    }
}

fn build_initial_diagram() -> DiagramDoc {
    DiagramDoc {
        title: "Folio + Ember + Postgres Truth Graph (Live Code & SQL DDL Links)".into(),
        active_layer_filter: None,
        layers: vec!["Rust Core".into(), "Database ERD".into(), "Sidecars".into()],
        nodes: vec![
            DiagramNode {
                id: "core".into(),
                title: "folio_core".into(),
                subtitle: "IronCalc + Harper + OOXML/PDF".into(),
                kind: DiagramNodeKind::Service,
                row_slot: 0,
                col_slot: 0,
                accent_hex: 0x185ABD,
                code_link: Some("folio-native/rust/src/api.rs".into()),
                stale_reason: None,
                layer: "Rust Core".into(),
            },
            DiagramNode {
                id: "mcp".into(),
                title: "folio-mcp".into(),
                subtitle: "Ember Driver (:8790, Zone A)".into(),
                kind: DiagramNodeKind::Service,
                row_slot: 0,
                col_slot: 1,
                accent_hex: 0x6D28D9,
                code_link: Some("folio-mcp/src/tools.rs".into()),
                stale_reason: None,
                layer: "Rust Core".into(),
            },
            DiagramNode {
                id: "sidecar".into(),
                title: "omnidraw-sidecar".into(),
                subtitle: "drawio-ai GPL-3.0 MCP".into(),
                kind: DiagramNodeKind::Sidecar,
                row_slot: 0,
                col_slot: 2,
                accent_hex: 0x0F766E,
                code_link: Some("drawio-ai/src/agent-bridge".into()),
                stale_reason: None,
                layer: "Sidecars".into(),
            },
            DiagramNode {
                id: "tbl_ws".into(),
                title: "workspaces (ERD)".into(),
                subtitle: "Shared .folio bundles".into(),
                kind: DiagramNodeKind::DatabaseTable {
                    columns: vec![
                        ("id".into(), "uuid PK".into(), true),
                        ("rev_vector".into(), "jsonb".into(), false),
                        ("zone".into(), "enum('A')".into(), false),
                    ],
                },
                row_slot: 1,
                col_slot: 0,
                accent_hex: 0x107C41,
                code_link: Some("sql/001_workspaces.sql".into()),
                stale_reason: None,
                layer: "Database ERD".into(),
            },
            DiagramNode {
                id: "tbl_layers".into(),
                title: "sheet_layers (ERD)".into(),
                subtitle: "Onion-skin scenario rows".into(),
                kind: DiagramNodeKind::DatabaseTable {
                    columns: vec![
                        ("layer_id".into(), "uuid PK".into(), true),
                        ("workspace_id".into(), "uuid FK".into(), false),
                        ("opacity".into(), "real".into(), false),
                    ],
                },
                row_slot: 1,
                col_slot: 1,
                accent_hex: 0xC43E1C,
                code_link: Some("sql/002_layers.sql".into()),
                stale_reason: Some("New column `peel_z` in schema".into()),
                layer: "Database ERD".into(),
            },
        ],
        edges: vec![
            DiagramEdge {
                from_id: "mcp".into(),
                to_id: "core".into(),
                label: "dispatch()".into(),
                accent_hex: 0x185ABD,
            },
            DiagramEdge {
                from_id: "mcp".into(),
                to_id: "sidecar".into(),
                label: "stdio MCP".into(),
                accent_hex: 0x0F766E,
            },
            DiagramEdge {
                from_id: "core".into(),
                to_id: "tbl_ws".into(),
                label: "reads/writes".into(),
                accent_hex: 0x107C41,
            },
            DiagramEdge {
                from_id: "tbl_ws".into(),
                to_id: "tbl_layers".into(),
                label: "1:N layers".into(),
                accent_hex: 0xC43E1C,
            },
        ],
        selected_node_id: "tbl_layers".into(),
        stencils: vec![
            StencilCategory {
                name: "Software & Code".into(),
                items: vec!["Rust Crate".into(), "MCP Server".into(), "Queue".into()],
            },
            StencilCategory {
                name: "Database ERD".into(),
                items: vec!["Table (PK/FK)".into(), "1:N Edge".into(), "View".into()],
            },
            StencilCategory {
                name: "Cloud & Crucible".into(),
                items: vec!["Crucible VM".into(), "CF Tunnel".into(), "Zone A Rail".into()],
            },
        ],
        sidecar_status:
            "drawio-ai MCP Ready (Isolated GPL-3.0) · Code Links: 4 tracked (1 stale) · .drawio / .vsdx"
                .into(),
        show_left_rail: false,
        show_right_rail: true,
        zoom_scale: 1.0,
    }
}

fn build_initial_ember_state() -> EmberDrawerState {
    EmberDrawerState {
        host_pair_label: "TheDarkBox ↔ Crucible (10.42.4.4)".into(),
        crucible_status: "Zone A Rail Synced · folio-mcp Ready".into(),
        rich_cards: vec![RichSurfaceCard {
            id: "rc1".into(),
            title: "Tariff Margin Hedge Ready".into(),
            badge: "fuego.rich-surface.v1".into(),
            accent_hex: 0x107C41,
            metrics: vec![
                ("Net Rev".into(), "$42.0M".into()),
                ("Margin".into(), "39.7%".into()),
            ],
            summary: "Ember forked AI Nearshore Hedge in OmniSheet and prepared OmniWrite §2 Variant B."
                .into(),
            primary_action_label: "✓ Apply Layer & Update OmniWrite".into(),
            primary_action_id: "apply_hedge".into(),
        }],
        messages: vec![
            EmberMessage {
                sender: EmberSender::User,
                body: "Have OmniDraw verify our SQL schema against Sheet1 and prepare the CFO memo."
                    .into(),
                tool_badge: None,
                timestamp: "11:05 AM".into(),
            },
            EmberMessage {
                sender: EmberSender::Ember,
                body: "Flagged 1 stale column (`peel_z`) in `sheet_layers` and staged Variant B in OmniWrite §2."
                    .into(),
                tool_badge: Some("folio_draw_from_code · folio_write_fork".into()),
                timestamp: "11:05 AM".into(),
            },
        ],
        memories: vec![
            "Zone A /Ember/ Rail".into(),
            "Omni Suite UX".into(),
            "proj_d4eda078".into(),
        ],
        active_swarm_label: "Dispatch OmniPlan Swarm".into(),
        cards_open: true,
        chat_open: true,
        memory_open: true,
    }
}

fn parse_email_csv(raw: &str) -> Vec<String> {
    raw.split([',', ';'])
        .map(str::trim)
        .filter(|s| !s.is_empty() && s.contains('@'))
        .map(ToOwned::to_owned)
        .collect()
}

fn exchange_message_to_thread(msg: ExchangeMessage, folder_name: &str) -> MailThread {
    let sender = if msg.from.name.trim().is_empty() {
        msg.from.address.clone()
    } else {
        msg.from.name.clone()
    };
    let sender_email = msg.from.address.clone();
    let role = if sender_email.is_empty() {
        folder_name.to_owned()
    } else {
        sender_email.clone()
    };
    let (priority_tag, tag_hex) = if msg.is_draft {
        ("DRAFT".into(), 0x0F6CBD)
    } else if msg.importance.eq_ignore_ascii_case("high") {
        ("IMPORTANT".into(), 0xC42B1C)
    } else if msg.has_attachments {
        ("ATTACH".into(), 0x0F766E)
    } else {
        ("EXCHANGE".into(), 0x107C41)
    };
    let time = if msg.received_at.len() >= 16 {
        msg.received_at[..16].replace('T', " ")
    } else if msg.received_at.is_empty() {
        "Synced".into()
    } else {
        msg.received_at
    };
    let body_src = if !msg.body_text.trim().is_empty() {
        msg.body_text
    } else {
        msg.body_preview
    };
    let body_lines: Vec<String> = body_src
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .map(ToOwned::to_owned)
        .collect();

    MailThread {
        id: msg.id,
        folder: if folder_name.is_empty() {
            "Inbox".into()
        } else {
            folder_name.to_owned()
        },
        folder_id: msg.folder_id,
        sender: if sender.is_empty() {
            "(Unknown Sender)".into()
        } else {
            sender
        },
        sender_email,
        to_emails: msg.to.into_iter().map(|r| r.address).collect(),
        cc_emails: msg.cc.into_iter().map(|r| r.address).collect(),
        role,
        subject: msg.subject,
        time,
        unread: !msg.is_read,
        focused: !msg.inference_classification.eq_ignore_ascii_case("other"),
        priority_tag,
        tag_hex,
        has_attachments: msg.has_attachments,
        attachment_names: msg.attachments.into_iter().map(|a| a.name).collect(),
        is_flagged: msg.flagged,
        remote_synced: true,
        change_key: msg.change_key,
        body_lines: if body_lines.is_empty() {
            vec!["(Empty message body)".into()]
        } else {
            body_lines
        },
        draft_reply: String::new(),
    }
}

fn build_mail_threads() -> Vec<MailThread> {
    vec![
        MailThread {
            id: "m1".into(),
            folder: "Inbox".into(),
            folder_id: "inbox".into(),
            sender: "Elena Rostova".into(),
            sender_email: "elena@corp-enterprise.com".into(),
            to_emails: vec!["michael@corp-enterprise.com".into()],
            cc_emails: Vec::new(),
            role: "Chief Financial Officer".into(),
            subject: "RE: Board Pack Numbers — Tariff Sensitivity & Covenant Check".into(),
            time: "10:18 AM".into(),
            unread: true,
            focused: true,
            priority_tag: "BOARD CRITICAL".into(),
            tag_hex: 0xC42B1C,
            has_attachments: false,
            attachment_names: Vec::new(),
            is_flagged: true,
            remote_synced: false,
            change_key: None,
            body_lines: vec![
                "Before tomorrow's 9 AM pre-read lock, please confirm our FY27 Net Revenue and Gross Margin under the +15% tariff scenario.".into(),
                "Specifically: does the P05 downside still clear our 34.0% credit facility floor, and what happens if Monterrey reshoring takes 2 quarters?".into(),
            ],
            draft_reply: "Hi Elena — Confirming our FY27 base model holds at 41.2% gross margin ($42.8M revenue). We are well above the 34% covenant and ready to lock the board pack.".into(),
        },
        MailThread {
            id: "m2".into(),
            folder: "Inbox".into(),
            folder_id: "inbox".into(),
            sender: "Marcus Chen".into(),
            sender_email: "marcus.chen@corp-enterprise.com".into(),
            to_emails: vec!["michael@corp-enterprise.com".into()],
            cc_emails: Vec::new(),
            role: "VP Supply Chain".into(),
            subject: "Monterrey Dual-Sourcing Quote & Q3 Working Capital".into(),
            time: "Yesterday".into(),
            unread: true,
            focused: true,
            priority_tag: "ACTION OWED".into(),
            tag_hex: 0x107C41,
            has_attachments: true,
            attachment_names: vec!["Monterrey_BOM_Quote_v3.xlsx".into()],
            is_flagged: false,
            remote_synced: false,
            change_key: None,
            body_lines: vec![
                "Attached preliminary unit pricing for shifting 35% of Tier-1 enclosures to Monterrey.".into(),
                "Expect +14 days inventory buffer in Q3, recovering +290 bps gross margin by Q4.".into(),
            ],
            draft_reply: "Thanks Marcus — pulling your quote directly into our AI Nearshore Hedge layer in Sheet1.".into(),
        },
        MailThread {
            id: "m3".into(),
            folder: "Inbox".into(),
            folder_id: "inbox".into(),
            sender: "Priya Nair".into(),
            sender_email: "priya.nair@corp-enterprise.com".into(),
            to_emails: vec!["michael@corp-enterprise.com".into()],
            cc_emails: Vec::new(),
            role: "Deputy General Counsel".into(),
            subject: "AI Provenance & Audit Trail Language (§3 Redline)".into(),
            time: "Yesterday".into(),
            unread: false,
            focused: false,
            priority_tag: "LEGAL REVIEW".into(),
            tag_hex: 0x6D28D9,
            has_attachments: false,
            attachment_names: Vec::new(),
            is_flagged: false,
            remote_synced: false,
            change_key: None,
            body_lines: vec![
                "Please ensure every AI-generated paragraph in the board memo carries deterministic source cell attribution.".into(),
            ],
            draft_reply: "Confirmed — Folio Word embeds immutable Sheet1!F5:F8 umbilicals on every claim.".into(),
        },
        MailThread {
            id: "m4".into(),
            folder: "Drafts".into(),
            folder_id: "drafts".into(),
            sender: "Draft · Audit Committee".into(),
            sender_email: "michael@corp-enterprise.com".into(),
            to_emails: vec!["audit@corp-enterprise.com".into()],
            cc_emails: Vec::new(),
            role: "Pre-Read Packet".into(),
            subject: "FY27 Credit Facility Covenant Certificate (Draft)".into(),
            time: "Draft 9:40 AM".into(),
            unread: false,
            focused: true,
            priority_tag: "DRAFT".into(),
            tag_hex: 0x0F6CBD,
            has_attachments: false,
            attachment_names: Vec::new(),
            is_flagged: false,
            remote_synced: false,
            change_key: None,
            body_lines: vec![
                "Prepared covenant certification referencing Sheet1 P05 = 34.2% (20 bps headroom).".into(),
            ],
            draft_reply: "Attaching signed FY27_Strategic_Outlook.folio covenant appendix.".into(),
        },
        MailThread {
            id: "m5".into(),
            folder: "Sent Items".into(),
            folder_id: "sentitems".into(),
            sender: "To: Crucible Ops".into(),
            sender_email: "ops@corp-enterprise.com".into(),
            to_emails: vec!["ops@corp-enterprise.com".into()],
            cc_emails: Vec::new(),
            role: "Zone A Telemetry".into(),
            subject: "Crucible VM 10.42.4.4 Sync Verified".into(),
            time: "Tue 4:15 PM".into(),
            unread: false,
            focused: true,
            priority_tag: "SENT".into(),
            tag_hex: 0x107C41,
            has_attachments: false,
            attachment_names: Vec::new(),
            is_flagged: false,
            remote_synced: false,
            change_key: None,
            body_lines: vec![
                "Confirmed folio-mcp (:8790) and Zone A /Ember/ blob relay are nominal.".into(),
            ],
            draft_reply: "".into(),
        },
        MailThread {
            id: "m6".into(),
            folder: "Archive".into(),
            folder_id: "archive".into(),
            sender: "Board Secretary".into(),
            sender_email: "secretary@corp-enterprise.com".into(),
            to_emails: vec!["michael@corp-enterprise.com".into()],
            cc_emails: Vec::new(),
            role: "Q4 Signed Minutes".into(),
            subject: "FY26 Approved Operating Baseline".into(),
            time: "Last Month".into(),
            unread: false,
            focused: false,
            priority_tag: "ARCHIVED".into(),
            tag_hex: 0x616161,
            has_attachments: false,
            attachment_names: Vec::new(),
            is_flagged: false,
            remote_synced: false,
            change_key: None,
            body_lines: vec![
                "Locked FY26 Actuals ($37.4M net revenue / 39.9% margin) now serve as reference layer #1 in Sheet1.".into(),
            ],
            draft_reply: "".into(),
        },
    ]
}
