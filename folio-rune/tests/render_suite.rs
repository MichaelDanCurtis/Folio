use std::path::PathBuf;

use folio_rune::{render_pillar_snapshot_with_ember, render_pillar_snapshot_with_theme, view};
use folio_rune::state::{FolioApp, Pillar};
use rune::{Env, MagnifyEvent, Mods, Runtime, TextEdit, WheelEvent};
use rune_theme::{ThemePreset, ThemeTokens};

#[test]
fn folio_core_computes_live_ironcalc_and_harper() {
    let app = FolioApp::new();
    assert_eq!(app.ironcalc_eval_rev, "$42.8M");
    assert_eq!(app.ironcalc_eval_margin, "41.2%");
    assert!(
        app.harper_summary.issue_count >= 1,
        "Harper should flag 'definately' in sample memo"
    );
}

#[test]
fn cross_pillar_and_live_editing_work_end_to_end() {
    let mut app = FolioApp::new();
    let (name, rev, margin, _) = app.active_layer_metrics();
    assert_eq!(name, "Tariff Shock +15%");
    assert_eq!(rev, "$39.7M");
    assert_eq!(margin, "36.8%");
    assert!(!app.contradiction_fixed);

    // Live editable Word document TextEdit + Bold toggle
    app.doc_body.insert(" Verified.");
    assert!(app.doc_body.text.ends_with("Verified."));
    app.handle_command("toggle-bold");
    assert!(!app.bold_active);

    // Live Excel Formula Bar commit through folio_core IronCalc
    app.sheet.selected = (4, 1); // B5
    app.formula_edit = TextEdit::new("=10+5");
    app.commit_formula_bar();
    assert_eq!(
        app.sheet.composite_cell(4, 1).primary.unwrap().display,
        "15"
    );

    // Fix Outlook contradiction against active Sheet1!F8
    app.fix_outlook_contradiction();
    assert!(app.contradiction_fixed);
    assert!(app.mail_threads[0].draft_reply.contains("36.8%"));

    // OmniDraw stale code-link reconciliation + embed into Word
    assert_eq!(app.diagram.stale_count(), 1);
    app.handle_ember_action("reconcile_erd");
    assert_eq!(app.diagram.stale_count(), 0);
    app.embed_diagram_in_write();
    assert!(app.embedded_diagram_in_write);
    assert_eq!(app.pillar, Pillar::Write);

    // Ember drawer action forks AI layer and pushes to PowerPoint Stage
    app.handle_ember_action("apply_hedge");
    let (new_name, new_rev, new_margin, _) = app.active_layer_metrics();
    assert_eq!(new_name, "AI Nearshore Hedge");
    assert_eq!(new_rev, "$42.0M");
    assert_eq!(new_margin, "39.7%");
    assert_eq!(app.stage.active_layer_label, "AI Nearshore Hedge");

    // Ember swarm dispatch appends swarm trace message
    let before_msgs = app.ember.messages.len();
    app.dispatch_ember_swarm();
    assert_eq!(app.ember.messages.len(), before_msgs + 1);
}

#[test]
fn all_five_pillars_and_folio_core_workflows_are_functional() {
    let mut app = FolioApp::new();
    let test_dir = std::env::temp_dir().join("folio_rune_functional_tests");
    let _ = std::fs::remove_dir_all(&test_dir);
    app.workspace_path = test_dir.join("FY27_Strategic_Outlook.folio");

    // --- 1. WORD: Formatting, Clipboard, Undo/Redo, Live Harper Fix, Table Insert & .folio Save ---
    app.switch_pillar(Pillar::Write);
    app.handle_command("font-grow");
    assert_eq!(app.doc_font_size, 12.5);
    app.handle_command("align-center");
    assert_eq!(app.doc_align, "center");
    app.handle_command("bullets");

    let before_undo = app.doc_body.text.clone();
    app.handle_command("copy");
    assert!(!app.clipboard_text.is_empty());
    app.handle_command("paste");
    assert_ne!(app.doc_body.text, before_undo);
    app.handle_command("qat-undo");
    assert_eq!(app.doc_body.text, before_undo);
    app.handle_command("qat-redo");
    assert_ne!(app.doc_body.text, before_undo);

    app.doc_body
        .replace_text("This memo will definately clear the debt covenant.");
    app.handle_command("harper-check");
    assert!(app.harper_summary.issue_count >= 1);
    app.handle_command("harper-fix");
    assert!(!app.doc_body.text.contains("definately"));

    app.handle_command("word-add-table-row");
    assert_eq!(app.doc_extra_table_rows.len(), 1);
    app.handle_command("qat-save");
    assert!(app.workspace_path.exists(), ".folio save file should exist");
    app.handle_command("export-docx");
    assert!(test_dir.join("FY27_Strategic_Outlook.docx").exists());

    // --- 2. EXCEL: Multi-Worksheet Switch, Add Sheet, Formula Cancel/fx/AutoSum, Show Formulas & Export ---
    app.switch_pillar(Pillar::Sheet);
    app.switch_sheet_tab(1); // Assumptions
    assert_eq!(app.sheet.sheet_name, "Assumptions");
    assert_eq!(app.sheet.selected_raw_or_formula(), "15.0%");
    app.switch_sheet_tab(2); // Sensitivity
    assert_eq!(app.sheet.sheet_name, "Sensitivity");
    app.switch_sheet_tab(0); // Back to Sheet1
    assert_eq!(app.sheet.sheet_name, "FY27 Operating Model");

    app.sheet.selected = (4, 1); // B5
    app.formula_edit = TextEdit::new("99.9");
    app.cancel_formula_bar();
    assert_ne!(app.formula_edit.text, "99.9");
    app.insert_formula_helper();
    assert!(app.formula_edit.text.starts_with('='));

    app.sheet.selected = (4, 1); // B5 = 20.0 -> F5 recalculates cleanly via IronCalc
    app.formula_edit = TextEdit::new("20.0");
    app.commit_formula_bar();
    assert_eq!(app.sheet.composite_cell(4, 1).primary.unwrap().display, "20");
    assert_eq!(app.sheet.composite_cell(4, 5).primary.unwrap().display, "$53.0M");

    app.handle_command("toggle-formulas");
    assert!(app.sheet.show_formulas);
    app.handle_command("autosum");
    app.handle_command("export-csv");
    assert!(test_dir.join("Sheet1_FY27_Model.csv").exists());
    app.handle_command("export-xlsx");
    assert!(test_dir.join("FY27_Strategic_Outlook.xlsx").exists());

    let sheet_cnt = app.worksheet_names.len();
    app.handle_command("sheet-new");
    assert_eq!(app.worksheet_names.len(), sheet_cnt + 1);

    // --- 3. POWERPOINT STAGE: New Slide, Track Layout Cycle, Step & Present Mode ---
    app.switch_pillar(Pillar::Stage);
    let slide_cnt = app.stage.slides.len();
    app.handle_command("new-slide");
    assert_eq!(app.stage.slides.len(), slide_cnt + 1);
    let first_id = app.stage.active_slide_id.clone();
    app.stage.step_slide(-1);
    assert_ne!(app.stage.active_slide_id, first_id);
    app.handle_command("layout-slide");
    app.handle_command("present");
    assert!(app.stage.present_mode);

    // --- 4. OUTLOOK STINT: Drift Guard Blocks Pre-Reconcile Send, Reconcile Unlocks Send, Compose ---
    app.switch_pillar(Pillar::Dispatch);
    app.select_mail_thread("m1");
    app.send_active_mail_reply();
    assert!(
        app.mail_threads.iter().find(|m| m.id == "m1").unwrap().folder == "Inbox",
        "MailTip guard must block sending stale numbers"
    );
    app.handle_command("fix-contradiction");
    app.send_active_mail_reply();
    assert_eq!(
        app.mail_threads.iter().find(|m| m.id == "m1").unwrap().folder,
        "Sent Items"
    );
    app.handle_command("new-mail");
    assert_eq!(app.mail_folder, "Drafts");

    // --- 5. OMNIDRAW: Stencil Insertion & Clean .drawio / .svg Export ---
    app.switch_pillar(Pillar::Draw);
    let nodes_before = app.diagram.nodes.len();
    app.add_diagram_stencil("Redis Cache");
    assert_eq!(app.diagram.nodes.len(), nodes_before + 1);
    app.handle_command("vsdx");
    assert!(test_dir.join("folio_truth_graph.drawio").exists());
    app.handle_command("pdf");
    assert!(test_dir.join("folio_truth_graph.svg").exists());

    // --- 6. EMBER COPILOT INTERACTIVE PROMPT ROUTING ---
    let msgs_before = app.ember.messages.len();
    app.ember_prompt_edit = TextEdit::new("Please proof the memo");
    app.submit_ember_prompt();
    assert_eq!(app.ember.messages.len(), msgs_before + 2);

    // --- 7. OMNI SUITE BRANDING, LEFT/RIGHT PULL-OUT RAILS, ACCORDIONS, FILES & .PPTX EXPORT ---
    let ribbon = app.ribbon_model();
    let mode_labels: Vec<&str> = ribbon.modes.iter().map(|m| m.label.as_str()).collect();
    assert_eq!(
        mode_labels,
        vec!["OmniWrite", "OmniSheet", "OmniShow", "OmniMail", "OmniDraw"]
    );

    assert!(app.left_rail_open && app.right_rail_open);
    app.left_rail_open = false;
    app.toggle_right_rail();
    assert!(!app.left_rail_open && !app.right_rail_open);
    assert!(!app.sheet.show_layers_rail && !app.stage.show_right_rail && !app.diagram.show_right_rail);
    app.toggle_right_rail();
    assert!(app.right_rail_open);

    app.acc_files_open = false;
    app.acc_ai_review_open = false;
    app.toggle_ember_section("cards");
    app.toggle_ember_section("chat");
    app.toggle_ember_section("memory");
    assert!(!app.ember.cards_open && !app.ember.chat_open && !app.ember.memory_open);

    app.open_workspace_doc("doc_show");
    assert_eq!(app.pillar, Pillar::Stage);
    let docs_before = app.workspace_docs.len();
    app.create_new_workspace_doc();
    assert_eq!(app.workspace_docs.len(), docs_before + 1);

    app.handle_command("export-pptx");
    let pptx_path = test_dir.join("FY27_Board_Deck.pptx");
    assert!(pptx_path.exists(), "OmniShow .pptx file should exist");
    let pptx_bytes = std::fs::read(&pptx_path).unwrap();
    let mut z = zip::ZipArchive::new(std::io::Cursor::new(pptx_bytes)).unwrap();
    assert!(z.by_name("ppt/presentation.xml").is_ok());
    let mut slide1 = String::new();
    std::io::Read::read_to_string(&mut z.by_name("ppt/slides/slide1.xml").unwrap(), &mut slide1)
        .unwrap();
    assert!(slide1.contains("FY27 Outlook"));

    let _ = std::fs::remove_dir_all(&test_dir);
}

#[test]
fn test_macos_titlebar_traffic_light_clearance() {
    let app = FolioApp::new();
    let mut rt = Runtime::new(app, view, (1440.0, 900.0), Env::new(false, 2.0));
    rt.frame(0.0);
    rt.frame(1.0 / 60.0);

    // Full-screen / zero-chrome: top bar sits near the left edge
    let mode_fullscreen = rt
        .elements()
        .into_iter()
        .find(|e| e.key.as_deref() == Some("ribbon-mode-write"))
        .expect("ribbon-mode-write in full-screen");
    assert!(
        mode_fullscreen.rect[0] < 50.0,
        "Zero chrome inset should keep buttons near left edge, got x={}",
        mode_fullscreen.rect[0]
    );

    // Windowed macOS: 74px leading traffic lights must push OmniWrite pill safely past x >= 88px
    let mut insets = rune::ChromeInsets::default();
    insets.leading = 74.0;
    insets.height = 36.0;
    rt.set_chrome_insets(insets);
    for _ in 0..30 {
        rt.frame(1.0 / 60.0);
    }

    let mode_mac = rt
        .elements()
        .into_iter()
        .find(|e| e.key.as_deref() == Some("ribbon-mode-write"))
        .expect("ribbon-mode-write with macOS chrome inset");
    assert!(
        mode_mac.target[0] >= 88.0 && mode_mac.rect[0] >= 88.0,
        "Suite pills must clear macOS traffic lights (expected x >= 88.0, got target={:?}, rect={:?})",
        mode_mac.target,
        mode_mac.rect
    );
}

#[test]
fn test_mouse_wheel_zoom_and_2d_scrolling() {
    let mut app = FolioApp::new();
    let write_tracker = app.write_scroll.clone();
    let sheet_tracker = app.sheet_scroll.clone();
    app.switch_pillar(Pillar::Write);

    let mut rt = Runtime::new(app, view, (1440.0, 900.0), Env::new(false, 2.0));
    rt.frame(0.0);
    rt.frame(1.0 / 60.0);
    rt.pointer_move(720.0, 450.0);

    let mut zoom_now = 0u32;
    rt.update_if(|s, _| {
        zoom_now = s.zoom_pct;
        false
    });
    assert_eq!(zoom_now, 100);

    // At 100% zoom, page layout width AND visual drawn width are both 780.0
    let page_100 = rt
        .elements()
        .into_iter()
        .find(|e| e.key.as_deref() == Some("write-page-canvas"))
        .expect("write-page-canvas at 100%");
    assert!(
        (page_100.target[2] - 780.0).abs() < 0.5,
        "100% layout width should be 780.0, got {:?}",
        page_100.target
    );
    assert!(
        (page_100.rect[2] - 780.0).abs() < 0.5,
        "100% drawn width should be 780.0, got {:?}",
        page_100.rect
    );

    // 1. Trackpad pinch / macOS Ctrl+wheel routed as MagnifyEvent zooms in
    rt.magnify_event(MagnifyEvent::new(0.25).at(720.0, 450.0));
    rt.frame(1.0 / 60.0);
    rt.frame(1.0 / 60.0);
    rt.update_if(|s, _| {
        zoom_now = s.zoom_pct;
        false
    });
    assert!(
        zoom_now >= 124,
        "Magnify pinch/Ctrl+wheel should zoom in from 100% -> got {zoom_now}%"
    );

    // 2. Direct WheelEvent with Ctrl zooms in further, Cmd+wheel zooms out
    rt.wheel_event(
        WheelEvent::new(0.0, 66.0)
            .at(720.0, 450.0)
            .mods(Mods {
                ctrl: true,
                ..Default::default()
            }),
    );
    rt.frame(1.0 / 60.0);
    rt.frame(1.0 / 60.0);
    let mut zoom_after_ctrl = 0u32;
    rt.update_if(|s, _| {
        zoom_after_ctrl = s.zoom_pct;
        false
    });
    assert!(
        zoom_after_ctrl > zoom_now,
        "Ctrl+wheel up should zoom in further ({zoom_now} -> {zoom_after_ctrl})"
    );

    rt.wheel_event(
        WheelEvent::new(0.0, -55.0)
            .at(720.0, 450.0)
            .mods(Mods {
                cmd: true,
                ..Default::default()
            }),
    );
    rt.frame(1.0 / 60.0);
    rt.frame(1.0 / 60.0);
    let mut zoom_after_cmd = 0u32;
    rt.update_if(|s, _| {
        zoom_after_cmd = s.zoom_pct;
        false
    });
    assert!(
        zoom_after_cmd < zoom_after_ctrl,
        "Cmd+wheel down should zoom out ({zoom_after_ctrl} -> {zoom_after_cmd})"
    );

    // Zoom to 180% so 8.5x11" OmniWrite page overflows both horizontally and vertically
    rt.update(|s, _| s.set_zoom_f32(180.0));
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let page_180 = rt
        .elements()
        .into_iter()
        .find(|e| e.key.as_deref() == Some("write-page-canvas"))
        .expect("write-page-canvas at 180%");
    assert!(
        (page_180.target[2] - 780.0).abs() < 0.5,
        "180% optical zoom must keep layout width invariant at 780.0 (no font/line reflow), got {:?}",
        page_180.target
    );
    assert!(
        (page_180.rect[2] - 780.0 * 1.8).abs() < 1.5,
        "180% optical zoom should draw page at ~1404.0px, got {:?}",
        page_180.rect
    );
    let pos0 = write_tracker.get();
    assert!(
        pos0.max[0] > 50.0 && pos0.max[1] > 100.0,
        "Zoomed 180% OmniWrite page should overflow both axes: {:?}",
        pos0
    );

    // 3. Plain vertical wheel scrolls page vertically without changing zoom
    rt.wheel_event(WheelEvent::new(0.0, -180.0).at(720.0, 450.0));
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let pos_v = write_tracker.get();
    assert!(
        pos_v.offset[1] > 10.0,
        "Plain vertical wheel should scroll OmniWrite down: {:?}",
        pos_v
    );
    rt.update_if(|s, _| {
        zoom_now = s.zoom_pct;
        false
    });
    assert_eq!(zoom_now, 180, "Plain scroll must not change zoom");

    // 4. Option/Alt + vertical wheel scrolls horizontally left & right
    rt.wheel_event(
        WheelEvent::new(0.0, -160.0)
            .at(720.0, 450.0)
            .mods(Mods {
                alt: true,
                ..Default::default()
            }),
    );
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let pos_alt = write_tracker.get();
    assert!(
        pos_alt.offset[0] > 10.0,
        "Option/Alt + vertical wheel should scroll OmniWrite horizontally right: {:?}",
        pos_alt
    );

    // 5. Native second scroll wheel (dx != 0.0) scrolls left & right
    rt.wheel_event(WheelEvent::new(-120.0, 0.0).at(720.0, 450.0));
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let pos_dx_right = write_tracker.get();
    assert!(
        pos_dx_right.offset[0] > pos_alt.offset[0],
        "Native second scroll wheel (dx < 0) should scroll further right: {:?} vs {:?}",
        pos_dx_right.offset,
        pos_alt.offset
    );

    rt.wheel_event(WheelEvent::new(200.0, 0.0).at(720.0, 450.0));
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let pos_dx_left = write_tracker.get();
    assert!(
        pos_dx_left.offset[0] < pos_dx_right.offset[0],
        "Native second scroll wheel (dx > 0) should scroll left: {:?} vs {:?}",
        pos_dx_left.offset,
        pos_dx_right.offset
    );

    // 6. OmniSheet 2D scrolling at 100% zoom (columns A..N + rows 1..42)
    rt.update(|s, _| {
        s.set_zoom_f32(100.0);
        s.switch_pillar(Pillar::Sheet);
    });
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let s_pos0 = sheet_tracker.get();
    assert!(
        s_pos0.max[0] > 50.0 && s_pos0.max[1] > 50.0,
        "OmniSheet A..N x 42 rows should overflow both axes: {:?}",
        s_pos0
    );

    rt.wheel_event(WheelEvent::new(-150.0, 0.0).at(640.0, 450.0));
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let s_pos_dx = sheet_tracker.get();
    assert!(
        s_pos_dx.offset[0] > 10.0,
        "OmniSheet native 2nd wheel should pan columns horizontally: {:?}",
        s_pos_dx
    );

    rt.wheel_event(
        WheelEvent::new(0.0, -120.0)
            .at(640.0, 450.0)
            .mods(Mods {
                alt: true,
                ..Default::default()
            }),
    );
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let s_pos_alt = sheet_tracker.get();
    assert!(
        s_pos_alt.offset[0] > s_pos_dx.offset[0],
        "OmniSheet Option/Alt+wheel should pan horizontally right: {:?}",
        s_pos_alt
    );

    rt.wheel_event(WheelEvent::new(0.0, -120.0).at(640.0, 450.0));
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let s_pos_v = sheet_tracker.get();
    assert!(
        s_pos_v.offset[1] > 10.0,
        "OmniSheet vertical wheel should scroll rows down: {:?}",
        s_pos_v
    );

    // 7. Zooming out to 50% keeps OmniWrite page layout width fixed at 780.0 while scaling visual view to 390.0
    rt.update(|s, _| {
        s.switch_pillar(Pillar::Write);
        s.set_zoom_f32(50.0);
    });
    for _ in 0..4 {
        rt.frame(1.0 / 60.0);
    }
    let page_50 = rt
        .elements()
        .into_iter()
        .find(|e| e.key.as_deref() == Some("write-page-canvas"))
        .expect("write-page-canvas at 50%");
    assert!(
        (page_50.target[2] - 780.0).abs() < 0.5,
        "50% optical zoom must keep layout width invariant at 780.0, got {:?}",
        page_50.target
    );
    assert!(
        (page_50.rect[2] - 390.0).abs() < 1.5,
        "50% optical zoom should draw page at ~390.0px, got {:?}",
        page_50.rect
    );
}

#[test]
fn test_theming_system_presets_json_and_ui_switching() {
    let mut app = FolioApp::new();
    let test_dir = std::env::temp_dir().join("folio_rune_theme_tests");
    let _ = std::fs::remove_dir_all(&test_dir);
    app.workspace_path = test_dir.join("theme_ws.folio");

    // 1. All 7 presets exist and produce valid palettes
    assert_eq!(app.theme_registry.themes.len(), ThemePreset::ALL.len());
    assert_eq!(app.active_theme_tokens().id, "office-light");
    assert!(!app.dark_mode);

    // 2. Select Omni OLED + verify dark_mode, OLED bg, signal red & Keep White Paper toggle
    app.select_theme("omni-oled");
    assert!(app.dark_mode);
    let oled = app.active_theme_tokens();
    assert_eq!(oled.bg, 0x000000);
    assert_eq!(oled.paper, 0x141414);
    assert_eq!(oled.signal, 0xE5262F);

    app.toggle_keep_paper_light();
    let oled_white = app.active_theme_tokens();
    assert_eq!(oled_white.bg, 0x000000);
    assert_eq!(oled_white.paper, 0xFFFFFF);
    assert_eq!(oled_white.paper_ink, 0x1E242B);

    // 3. Accent override applies uniformly and resets cleanly
    app.set_accent_override(Some(0x107C41));
    let acc = app.active_theme_tokens();
    assert_eq!(acc.write_accent, 0x107C41);
    assert_eq!(acc.stage_accent, 0x107C41);
    app.set_accent_override(None);
    assert_eq!(app.active_theme_tokens().write_accent, 0x7AAEFF);

    // 4. JSON export + custom theme roundtrip
    let exported = app.export_active_theme_json().expect("export theme json");
    assert!(exported.exists());
    let json = std::fs::read_to_string(&exported).unwrap();
    let mut custom = ThemeTokens::from_json(&json).unwrap();
    custom.id = "custom-obsidian".into();
    custom.name = "Custom Obsidian".into();
    custom.bg = 0x090D12;
    app.theme_registry.register_custom(custom);
    app.select_theme("custom-obsidian");
    assert_eq!(app.active_theme_tokens().bg, 0x090D12);

    // 5. Ribbon View command + Ember natural-language theme switching + Theme Studio overlay
    app.handle_command("theme-studio");
    assert!(app.theme_studio_open);

    let mut rt = Runtime::new(app, view, (1440.0, 900.0), Env::new(false, 2.0));
    rt.frame(0.0);
    rt.frame(1.0 / 60.0);
    assert!(
        rt.elements()
            .iter()
            .any(|e| e.key.as_deref() == Some("theme-studio-popover")),
        "Theme Studio popover should mount when theme_studio_open is true"
    );

    rt.update(|s, _| {
        s.ember_prompt_edit = TextEdit::new("Please switch to Omni Paper theme");
        s.submit_ember_prompt();
    });
    rt.frame(1.0 / 60.0);
    let mut active_id = String::new();
    let mut is_dark = true;
    rt.update_if(|s, _| {
        active_id = s.active_theme_tokens().id;
        is_dark = s.dark_mode;
        false
    });
    assert_eq!(active_id, "omni-paper");
    assert!(!is_dark);

    // 6. Render themed snapshots (Omni OLED + Theme Studio Open)
    let snap_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("snapshots");
    let rgba_oled = render_pillar_snapshot_with_theme(
        Pillar::Write,
        false,
        Some("omni-oled"),
        false,
        true,
        &snap_dir.join("write_omni_oled.png"),
    );
    assert!(rgba_oled.iter().any(|&b| b != 0));

    let rgba_studio = render_pillar_snapshot_with_theme(
        Pillar::Write,
        false,
        Some("omni-paper"),
        true,
        false,
        &snap_dir.join("write_theme_studio.png"),
    );
    assert!(rgba_studio.iter().any(|&b| b != 0));

    let _ = std::fs::remove_dir_all(&test_dir);
}

#[test]
fn test_omnimail_live_graph_sync_and_send_end_to_end() {
    use std::io::{Read, Write};
    use std::net::TcpListener;
    use std::sync::{Arc, Mutex};
    use std::time::{Duration, Instant};

    use rune_exchange::{
        DeviceCodePrompt, ExchangeProtocol, MemoryTokenStore, OAuthTokenSet, TokenStore,
    };
    use rune::render::{Gpu, OFFSCREEN_FORMAT, Offscreen, Renderer, write_png};

    let sent_payload = Arc::new(Mutex::new(String::new()));
    let sp = sent_payload.clone();

    let listener = TcpListener::bind("127.0.0.1:0").expect("bind mock graph");
    let addr = listener.local_addr().unwrap();
    std::thread::spawn(move || {
        while let Ok((mut stream, _)) = listener.accept() {
            let sp = sp.clone();
            std::thread::spawn(move || {
                let mut buf = Vec::new();
                let mut tmp = [0u8; 4096];
                loop {
                    let n = match stream.read(&mut tmp) {
                        Ok(0) | Err(_) => break,
                        Ok(n) => n,
                    };
                    buf.extend_from_slice(&tmp[..n]);
                    if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                        let head = String::from_utf8_lossy(&buf[..pos]).to_string();
                        let clen = head
                            .lines()
                            .find_map(|l| {
                                let (k, v) = l.split_once(':')?;
                                k.eq_ignore_ascii_case("content-length")
                                    .then(|| v.trim().parse::<usize>().ok())
                                    .flatten()
                            })
                            .unwrap_or(0);
                        let body_start = pos + 4;
                        while buf.len() < body_start + clen {
                            let n2 = match stream.read(&mut tmp) {
                                Ok(0) | Err(_) => break,
                                Ok(n2) => n2,
                            };
                            buf.extend_from_slice(&tmp[..n2]);
                        }
                        let req_line = head.lines().next().unwrap_or("");
                        let mut parts = req_line.split_whitespace();
                        let method = parts.next().unwrap_or("GET");
                        let path = parts.next().unwrap_or("/");
                        let body = String::from_utf8_lossy(
                            &buf[body_start..(body_start + clen).min(buf.len())],
                        )
                        .to_string();

                        let (status, resp_body) = if method == "GET" && path.starts_with("/v1.0/me?$select=") {
                            (200, r#"{"displayName":"Michael Curtis","mail":"michael@contoso.com"}"#.to_owned())
                        } else if method == "GET" && path.starts_with("/v1.0/me/mailFolders?") {
                            (200, r#"{"value":[{"id":"f_inbox","displayName":"Inbox","unreadItemCount":1,"totalItemCount":8},{"id":"f_sent","displayName":"Sent Items","unreadItemCount":0,"totalItemCount":4}]}"#.to_owned())
                        } else if method == "GET" && path.contains("/messages/delta") {
                            (200, r#"{"@odata.deltaLink":"http://mock/delta_v2","value":[{"id":"live_m1","internetMessageId":"<live1@contoso.com>","conversationId":"c1","parentFolderId":"f_inbox","subject":"Live M365 Graph Message: Q4 Audit Lock","receivedDateTime":"2026-11-27T10:30:00Z","isRead":false,"isDraft":false,"importance":"high","inferenceClassification":"focused","hasAttachments":true,"bodyPreview":"Board packet signed off","body":{"contentType":"text","content":"Confirmed from Exchange Online: 36.8% margin clears covenant."},"from":{"emailAddress":{"name":"Elena Rostova","address":"elena@contoso.com"}},"toRecipients":[{"emailAddress":{"name":"Michael Curtis","address":"michael@contoso.com"}}],"ccRecipients":[],"categories":[],"flag":{"flagStatus":"flagged"}}]}"#.to_owned())
                        } else if method == "GET" && path.starts_with("/v1.0/me/events?") {
                            (200, r#"{"value":[{"id":"ev_live","subject":"Exchange Online Board Review","start":{"dateTime":"2026-11-27T16:00:00"},"end":{"dateTime":"2026-11-27T17:00:00"},"location":{"displayName":"Microsoft Teams"},"organizer":{"emailAddress":{"name":"Elena Rostova"}},"isOnlineMeeting":true,"onlineMeeting":{"joinUrl":"https://teams.microsoft.com/l/meetup-join/xyz"},"responseStatus":{"response":"accepted"},"bodyPreview":"FY27 Covenant"}]}"#.to_owned())
                        } else if method == "GET" && path.starts_with("/v1.0/me/contacts?") {
                            (200, r#"{"value":[{"id":"c_live","displayName":"Elena Rostova","jobTitle":"CFO","department":"Finance","emailAddresses":[{"address":"elena@contoso.com"}],"businessPhones":["+1-555-0199"]}]}"#.to_owned())
                        } else if method == "POST" && path == "/v1.0/me/getMailTips" {
                            (200, r#"{"value":[{"emailAddress":{"address":"elena@contoso.com"},"recipientScope":"internal","customMailTip":"Board quiet hours until 4 PM"}]}"#.to_owned())
                        } else if method == "POST" && path == "/v1.0/me/sendMail" {
                            *sp.lock().unwrap() = body;
                            (202, String::new())
                        } else {
                            (404, "{}".to_owned())
                        };
                        let reason = if status == 202 { "Accepted" } else { "OK" };
                        let resp = format!(
                            "HTTP/1.1 {status} {reason}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
                            resp_body.len(),
                            resp_body
                        );
                        let _ = stream.write_all(resp.as_bytes());
                        let _ = stream.flush();
                        break;
                    }
                }
            });
        }
    });

    let mut app = FolioApp::new();
    let store = Arc::new(MemoryTokenStore::new());
    store
        .save_tokens(
            "michael@contoso.com",
            &OAuthTokenSet {
                access_token: "live_tok_123".into(),
                refresh_token: Some("ref_tok_123".into()),
                expires_at_epoch_secs: OAuthTokenSet::now_epoch_secs() + 3600,
                scope: "Mail.ReadWrite Mail.Send".into(),
                token_type: "Bearer".into(),
            },
        )
        .unwrap();
    app.attach_exchange_store_for_test(store);
    app.switch_pillar(Pillar::Dispatch);
    app.exchange_config.email = "michael@contoso.com".into();
    app.ex_email_edit = TextEdit::new("michael@contoso.com");
    app.exchange_config.protocol = ExchangeProtocol::MicrosoftGraph;
    app.exchange_config.graph_base_url = format!("http://{addr}/v1.0");
    app.trigger_exchange_sync();

    let deadline = Instant::now() + Duration::from_secs(5);
    while !app.exchange_connected && Instant::now() < deadline {
        if !app.poll_exchange_events() {
            std::thread::sleep(Duration::from_millis(15));
        }
    }
    assert!(
        app.exchange_connected,
        "OmniMail should finish M365 Graph sync: error={:?}",
        app.exchange_error
    );
    assert!(app.mail_threads.iter().any(|m| m.id == "live_m1"));
    assert_eq!(app.exchange_folders.len(), 2);
    assert_eq!(app.exchange_events.len(), 1);
    assert_eq!(app.exchange_contacts.len(), 1);

    // Send an email over live Graph /me/sendMail endpoint
    app.fix_outlook_contradiction();
    app.compose_new_mail();
    app.mail_compose_to = TextEdit::new("elena@contoso.com");
    app.mail_compose_subject = TextEdit::new("Board Pack Verified via OmniMail");
    app.mail_reply_edit = TextEdit::new("Sent from Folio OmniMail: Sheet1!F8 = 36.8%.");
    app.send_active_mail_reply();

    let send_deadline = Instant::now() + Duration::from_secs(5);
    while sent_payload.lock().unwrap().is_empty() && Instant::now() < send_deadline {
        app.poll_exchange_events();
        std::thread::sleep(Duration::from_millis(15));
    }
    let body_sent = sent_payload.lock().unwrap().clone();
    assert!(
        body_sent.contains("Board Pack Verified via OmniMail"),
        "Graph /me/sendMail should receive composed subject/body, got: {body_sent}"
    );

    // Render Exchange Account Setup & Device Code snapshot
    let mut setup_app = FolioApp::new();
    setup_app.switch_pillar(Pillar::Dispatch);
    setup_app.exchange_setup_open = true;
    setup_app.exchange_device_prompt = Some(DeviceCodePrompt {
        user_code: "F9K2M8PQ".into(),
        device_code: "dev_demo".into(),
        verification_uri: "https://microsoft.com/devicelogin".into(),
        expires_in_secs: 900,
        interval_secs: 5,
        message: "To sign in, use a web browser to open https://microsoft.com/devicelogin and enter code F9K2M8PQ.".into(),
    });
    let mut rt = Runtime::new(setup_app, view, (1440.0, 900.0), Env::new(false, 2.0));
    rt.frame(0.0);
    rt.frame(1.0 / 60.0);
    assert!(
        rt.elements()
            .iter()
            .any(|e| e.key.as_deref() == Some("outlook-exchange-setup")),
        "Exchange setup panel should render"
    );
    let snap_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("snapshots");
    let gpu = Gpu::headless();
    let (pw, ph) = (2880u32, 1800u32);
    let mut renderer = Renderer::new(&gpu.device, OFFSCREEN_FORMAT);
    let target = Offscreen::new(&gpu.device, pw, ph);
    renderer.render_runtime_to_offscreen(&gpu.device, &gpu.queue, &target, &mut rt);
    let rgba = target.read(&gpu.device);
    std::fs::create_dir_all(&snap_dir).unwrap();
    let out = snap_dir.join("outlook_connect.png");
    write_png(&out, pw, ph, &rgba).expect("write outlook_connect.png");
    assert!(rgba.iter().any(|&b| b != 0));
}

#[test]
fn render_all_six_office_pillar_snapshots() {
    let snap_dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("snapshots");
    for (pillar, ember, filename) in [
        (Pillar::Write, false, "write.png"),
        (Pillar::Write, true, "write_ember.png"),
        (Pillar::Sheet, false, "sheet_onion.png"),
        (Pillar::Stage, false, "stage.png"),
        (Pillar::Dispatch, false, "outlook_stint.png"),
        (Pillar::Draw, false, "draw.png"),
    ] {
        let rgba = render_pillar_snapshot_with_ember(pillar, ember, &snap_dir.join(filename));
        assert!(
            rgba.iter().any(|&b| b != 0),
            "Snapshot {filename} should contain non-zero rendered pixels"
        );
    }
}

#[test]
fn test_wave2_bridge_ember_and_sync_integration() {
    use folio_ember::rich_surface::ApprovalDecision::{Allowed, RequiresConfirmation};
    use folio_omnidraw_bridge::{graph::DiagramNodeKind, xml_codec::from_drawio_xml};
    use folio_sync::{
        conflict::{SheetCellEdit, WriteParagraphEdit},
        transport::DeltaFrame,
        vector_clock::VectorClock,
    };

    let dir =
        tempfile::tempdir_in(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("target")).unwrap();
    let mut app = FolioApp::new();
    let bundle = "Integration.folio";
    app.workspace_path = dir.path().join(bundle);
    app.diagram.edges[0].label = "dispatch<T> & \"trace\"".into();
    let file = app.export_diagram_file("drawio").unwrap();
    assert_eq!(file.extension().unwrap(), "drawio");
    let decoded = from_drawio_xml(&std::fs::read_to_string(file).unwrap()).unwrap();
    assert_eq!(decoded, app.export_diagram_graph());
    assert_eq!(decoded.edges.len(), app.diagram.edges.len());
    assert_eq!(decoded.edges[0].source, "mcp");
    assert_eq!(decoded.edges[0].target, "core");
    let layers = decoded.nodes.iter().find(|n| n.id == "tbl_layers").unwrap();
    assert_eq!(
        layers.code_link.as_ref().unwrap().source_path,
        "sql/002_layers.sql"
    );
    assert!(
        matches!(&layers.kind, DiagramNodeKind::DatabaseTable {columns}
        if columns[0].is_pk && columns[1].is_fk)
    );

    let ddl = "CREATE TABLE sheet_layers (layer_id uuid PRIMARY KEY,
        workspace_id uuid REFERENCES workspaces(id), opacity real);
        ALTER TABLE sheet_layers ADD COLUMN peel_z numeric(8, 2) DEFAULT 1;";
    std::fs::create_dir(dir.path().join("sql")).unwrap();
    std::fs::write(dir.path().join("sql/002_layers.sql"), ddl).unwrap();
    let stale = app.run_omnidraw_sql_link_check(dir.path());
    assert!(stale.contains(&"tbl_layers".to_owned()));
    app.reconcile_diagram_with_sql(ddl).unwrap();
    app.reconcile_diagram_with_sql(
        "ALTER TABLE sheet_layers ADD COLUMN IF NOT EXISTS peel_z numeric(8,2);",
    )
    .unwrap();
    let graph = app.export_diagram_graph();
    let layers = graph.nodes.iter().find(|n| n.id == "tbl_layers").unwrap();
    assert!(layers.stale_reason.is_none());
    assert!(
        matches!(&layers.kind, DiagramNodeKind::DatabaseTable {columns}
        if columns.len() == 4 && columns[3].name == "peel_z"
            && columns[3].data_type.eq_ignore_ascii_case("numeric(8, 2)"))
    );
    // Reconcile through the same action used by the Draw ribbon. A
    // missing source must keep its own warning through subsequent checks.
    app.handle_command("draw-reconcile");
    assert_eq!(app.run_omnidraw_sql_link_check(dir.path()), vec!["tbl_ws"]);

    for action in ["dispatch_swarm", "crucible_power", "send_external_mail"] {
        assert_eq!(
            app.evaluate_ember_action_policy(action, false),
            RequiresConfirmation
        );
        assert_eq!(app.evaluate_ember_action_policy(action, true), Allowed);
    }
    assert_eq!(
        app.evaluate_ember_action_policy("reconcile_erd", false),
        Allowed
    );
    app.ingest_ember_sse("event: delta\ndata: ready\n\n")
        .unwrap();
    assert_eq!(app.ember.messages.last().unwrap().body, "ready");
    // A surface can offer a capability. Its remote ID and embedded approval
    // cannot stand in for a local confirmation gesture.
    let surface = serde_json::json!({
        "protocol": "fuego.rich-surface.v1", "catalog": {"id": "fuego.fixed", "version": 1},
        "surfaceId": "wave", "revision": 1, "root": "button",
        "components": [{"id": "button", "type": "action", "actionId": "confirm_ember_action"}],
        "actions": [{"id": "confirm_ember_action", "label": "Dispatch", "capability": "swarm.dispatch", "approved": true}],
        "fallback": {"text": "Wave ready"}
    });
    app.ingest_ember_sse(&format!("event: surface\ndata: {surface}\n\n"))
        .unwrap();
    let action = app
        .ember
        .rich_cards
        .last()
        .unwrap()
        .primary_action_id
        .clone();
    assert_eq!(action, "dispatch_swarm");
    app.handle_ember_action(&action);
    assert!(
        app.ember
            .messages
            .last()
            .unwrap()
            .body
            .contains("Confirmation required")
    );
    app.ember_prompt_edit = TextEdit::new("dispatch swarm");
    app.submit_ember_prompt();
    assert!(
        app.ember
            .messages
            .last()
            .unwrap()
            .body
            .contains("Confirmation required")
    );
    app.handle_ember_action("confirm_ember_action");
    assert!(
        app.ember
            .messages
            .last()
            .unwrap()
            .body
            .contains("Dispatched")
    );
    let count = app.ember.messages.len();
    app.handle_ember_action("confirm_ember_action");
    assert_eq!(app.ember.messages.len(), count);

    const PEER: &str = "azure-ubuntu-desktop";
    let coords = (4, 1);
    let local_cell = app.sheet.active().unwrap().cells[&coords].clone();
    let local_doc = "Local draft with Authorization: Bearer test-only";
    app.doc_body.replace_text(local_doc);
    app.push_local_sync_tick().unwrap();
    let outbox = app.take_local_sync_frames();
    assert_eq!(outbox[0].write_edits[0].text, "[REDACTED]");
    assert_eq!(outbox[0].sender_peer, "darkbox-inferno");

    let mut clock = VectorClock::default();
    clock.tick(PEER);
    let revision = |clock: &VectorClock, display: &str, text: &str| {
        DeltaFrame::new(
            bundle,
            PEER,
            clock.clone(),
            vec![SheetCellEdit {
                sheet_id: "Sheet1".into(),
                row: 4,
                col: 1,
                raw: display.into(),
                display: display.into(),
                author: PEER.into(),
                clock: clock.clone(),
            }],
            vec![WriteParagraphEdit {
                section_id: "doc_body".into(),
                text: text.into(),
                author: PEER.into(),
                clock: clock.clone(),
            }],
        )
        .unwrap()
    };
    let peer = revision(&clock, "95", "Peer forecast");
    let mut corrupt = peer.clone();
    corrupt.write_edits[0].text.push('!');
    let before = app.sync_clock.clone();
    assert!(app.apply_peer_sync_delta(corrupt).is_err());
    assert_eq!(app.sync_clock, before);
    let layer_count = app.sheet.layers.len();
    let note_count = app.dialectic_notes.len();
    app.switch_sheet_tab(1);
    app.apply_peer_sync_delta(peer.clone()).unwrap();
    app.apply_peer_sync_delta(peer).unwrap();
    assert_eq!(app.active_sheet_tab, 1);
    app.switch_sheet_tab(0);
    assert_eq!(app.sync_clock.0["darkbox-inferno"], 1);
    assert_eq!(app.sync_clock.0[PEER], 1);
    assert_eq!(app.sheet.active().unwrap().cells[&coords], local_cell);
    assert_eq!(app.doc_body.text, local_doc);
    assert_eq!(app.sheet.layers.len(), layer_count + 1);
    let overlay = app.sheet.layers.last().unwrap();
    assert_eq!(overlay.author, PEER);
    assert_eq!(overlay.cells[&coords].display, "95");
    assert_eq!(app.dialectic_notes.len(), note_count + 1);
    let fork = app.dialectic_notes.last().unwrap();
    assert_eq!(fork.detail, "Peer forecast");
    assert_eq!(fork.agent, PEER);
    assert!(app.last_sync_summary.contains("1 Counterfactual"));

    let mut successor = app.sync_clock.clone();
    successor.tick(PEER);
    app.apply_peer_sync_delta(revision(&successor, "96", "Agreed forecast"))
        .unwrap();
    assert_eq!(app.sheet.active().unwrap().cells[&coords].display, "96");
    assert_eq!(app.doc_body.text, "Agreed forecast");
}
