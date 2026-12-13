use rune::{
    Cursor, Curve, El, LineCap, Shape, TextStyle, canvas, col, el, hairline, row, spacer, text,
    text_input,
};
use rune_accordion::accordion_section;

use crate::state::FolioApp;
use crate::theme::FolioTheme;

/// Precision Word Horizontal Ruler with left/right margin shading, inch tick marks, and indent markers.
fn word_ruler_el(theme: &FolioTheme, active_style: &str, zoom: f32, margin_base: f32) -> El {
    let w = (780.0 * zoom).min(1120.0);
    let h = 22.0_f32;
    let margin_px = (margin_base * zoom).clamp(24.0, w * 0.25);
    let tick_c = theme.c(theme.muted, 0.72);
    let shade = theme.c(theme.border, 0.70);
    let printable = theme.c(theme.panel, 1.0);
    let accent = theme.c(theme.write_accent, 1.0);

    let mut sh = Shape::new()
        .view_box(w, h)
        .fill(vec![[0.0, 2.0], [w, 2.0], [w, h - 2.0], [0.0, h - 2.0]], shade)
        .fill(
            vec![
                [margin_px, 2.0],
                [w - margin_px, 2.0],
                [w - margin_px, h - 2.0],
                [margin_px, h - 2.0],
            ],
            printable,
        );

    let printable_w = w - margin_px * 2.0;
    let inches = 6.5_f32;
    let step = printable_w / (inches * 8.0);
    for i in 0..=(inches as usize * 8) {
        let x = margin_px + i as f32 * step;
        let len = if i % 8 == 0 {
            9.0
        } else if i % 4 == 0 {
            6.5
        } else if i % 2 == 0 {
            4.0
        } else {
            2.5
        };
        sh = sh.line([x, h - 2.0 - len], [x, h - 2.0], 1.0, LineCap::Butt, tick_c);
    }

    // Classic Word hourglass left-indent and right-indent markers
    sh = sh
        .fill(
            vec![[margin_px - 4.0, 2.0], [margin_px + 4.0, 2.0], [margin_px, 8.0]],
            accent,
        )
        .fill(
            vec![
                [margin_px, 14.0],
                [margin_px + 4.0, 20.0],
                [margin_px - 4.0, 20.0],
            ],
            accent,
        )
        .fill(
            vec![
                [w - margin_px, 14.0],
                [w - margin_px + 4.0, 20.0],
                [w - margin_px - 4.0, 20.0],
            ],
            accent,
        );

    row()
        .key("write-horizontal-ruler")
        .w_full()
        .h(24.0)
        .px(16.0)
        .items_center()
        .justify_center()
        .fill(theme.c(theme.bg, 1.0))
        .border_sides([0.0, 0.0, 1.0, 0.0], theme.c(theme.border, 1.0))
        .child(
            row()
                .w_full()
                .max_w(w)
                .items_center()
                .justify_between()
                .child(canvas(sh).size(w, h)),
        )
        .child(
            text(format!("Style: {active_style}"))
                .font(TextStyle::new(9.5, 620.0))
                .color(theme.c(theme.write_accent, 1.0)),
        )
}

pub fn view(app: &FolioApp, theme: &FolioTheme) -> El {
    let (layer_name, rev, margin, delta) = app.active_layer_metrics();
    let z = (app.zoom_f32 / 100.0).clamp(0.5, 2.5);

    // Subtle Word Field-Shading Chips (look like native OmniWrite smart fields, not loud buttons)
    let field_strip = row()
        .w_full()
        .gap(6.0)
        .flex_wrap()
        .items_center()
        .child(
            el().key("write-chip-scenario")
                .role("button")
                .label("Cycle Live Assumption Layer")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(7.0)
                .py(2.5)
                .radius(3.0)
                .fill(theme.c(theme.write_accent, 0.10))
                .border(1.0, theme.c(theme.write_accent, 0.30))
                .on_press(|s: &mut FolioApp| s.cycle_scenario_layer())
                .child(
                    text(format!("{{Scenario: {layer_name}}}"))
                        .font(TextStyle::new(10.0, 620.0))
                        .color(theme.c(theme.write_accent, 1.0)),
                ),
        )
        .child(
            el().px(7.0)
                .py(2.5)
                .radius(3.0)
                .fill(theme.c(theme.sheet_accent, 0.10))
                .border(1.0, theme.c(theme.sheet_accent, 0.28))
                .child(
                    text(format!("{{Sheet1!F5: {rev}}}"))
                        .font(TextStyle::new(10.0, 600.0))
                        .color(theme.c(theme.sheet_accent, 1.0)),
                ),
        )
        .child(
            el().px(7.0)
                .py(2.5)
                .radius(3.0)
                .fill(theme.c(theme.sheet_accent, 0.10))
                .border(1.0, theme.c(theme.sheet_accent, 0.28))
                .child(
                    text(format!("{{Sheet1!F8: {margin} ({delta})}}"))
                        .font(TextStyle::new(10.0, 600.0))
                        .color(theme.c(theme.sheet_accent, 1.0)),
                ),
        );

    // Authentic Formatted Word Document Table linked to Excel Sheet1
    let mut linked_table = col()
        .w_full()
        .border(1.0, theme.c(theme.border, 1.0))
        .child(
            row()
                .w_full()
                .px(9.0)
                .py(5.0)
                .fill(theme.c(theme.write_accent, 1.0))
                .child(
                    text("FY27 Financial Summary (Linked to Sheet1)")
                        .grow(1.8)
                        .min_w(0.0)
                        .font(TextStyle::new(10.5, 680.0))
                        .color(theme.c(0xFFFFFF, 1.0)),
                )
                .child(
                    text("Q1–Q4 Model")
                        .grow(1.0)
                        .min_w(0.0)
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(0xFFFFFF, 1.0)),
                )
                .child(
                    text("FY27 Total")
                        .grow(1.0)
                        .min_w(0.0)
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(0xFFFFFF, 1.0)),
                )
                .child(
                    text("Variance")
                        .grow(0.9)
                        .min_w(0.0)
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(0xFFFFFF, 1.0)),
                ),
        );

    let table_rows = [
        ("Total Net Revenue", "Sheet1!B5:E5", rev.as_str(), "+8.8% YoY"),
        ("Gross Margin (%)", "Sheet1!B8:E8", margin.as_str(), delta.as_str()),
        ("Covenant P05 Floor", "Notebook #1", "34.2%", "+20 bps buffer"),
    ];
    let mut all_table_rows: Vec<(String, String, String, String)> = table_rows
        .iter()
        .map(|(m, s, v, d)| ((*m).into(), (*s).into(), (*v).into(), (*d).into()))
        .collect();
    all_table_rows.extend(app.doc_extra_table_rows.iter().cloned());
    for (idx, (metric, src, val, var)) in all_table_rows.iter().enumerate() {
        linked_table = linked_table.child(
            row()
                .w_full()
                .px(9.0)
                .py(4.5)
                .fill(if idx % 2 == 1 {
                    theme.c(theme.paper_ink, 0.04)
                } else {
                    theme.c(theme.paper, 1.0)
                })
                .border_sides([1.0, 0.0, 0.0, 0.0], theme.c(theme.border, 0.8))
                .child(
                    text(metric.clone())
                        .grow(1.8)
                        .min_w(0.0)
                        .font(TextStyle::new(10.5, 600.0))
                        .color(theme.c(theme.paper_ink, 1.0)),
                )
                .child(
                    text(src.clone())
                        .grow(1.0)
                        .min_w(0.0)
                        .font(TextStyle::new(10.0, 500.0))
                        .color(theme.c(theme.muted, 1.0)),
                )
                .child(
                    text(val.clone())
                        .grow(1.0)
                        .min_w(0.0)
                        .font(TextStyle::new(10.5, 680.0))
                        .color(theme.c(theme.paper_ink, 1.0)),
                )
                .child(
                    text(var.clone())
                        .grow(0.9)
                        .min_w(0.0)
                        .font(TextStyle::new(10.0, 620.0))
                        .color(theme.c(theme.sheet_accent, 1.0)),
                ),
        );
    }

    // Subtle Word Track-Changes Counterfactual Proposal (left revision bar style)
    let fork_status = match app.fork_accepted {
        Some(true) => "Accepted into §2",
        Some(false) => "Rejected",
        None => "Tracked AI Revision",
    };

    let fork_block = col()
        .key("write-counterfactual-fork")
        .w_full()
        .pl(11.0)
        .pr(10.0)
        .py(8.0)
        .gap(5.0)
        .fill(theme.c(theme.ai_accent, 0.04))
        .border_sides([0.0, 0.0, 0.0, 3.0], theme.c(theme.ai_accent, 0.85))
        .child(
            row()
                .w_full()
                .items_center()
                .justify_between()
                .child(
                    text(format!("2. Mitigation Fork · {fork_status}"))
                        .font(TextStyle::new(11.5, 680.0))
                        .color(theme.c(theme.ai_accent, 1.0)),
                )
                .child(
                    row()
                        .gap(6.0)
                        .child(
                            el().key("write-accept-fork")
                                .role("button")
                                .label("Accept Variant B and Fork Sheet Layer")
                                .focusable(true)
                                .cursor(Cursor::Pointer)
                                .px(7.5)
                                .py(2.5)
                                .radius(3.0)
                                .fill(theme.c(theme.sheet_accent, 1.0))
                                .on_press(|s: &mut FolioApp| {
                                    s.fork_accepted = Some(true);
                                    s.fork_ai_scenario_layer();
                                })
                                .child(
                                    text("Accept & Fork Sheet")
                                        .font(TextStyle::new(10.0, 650.0))
                                        .color(theme.c(0xFFFFFF, 1.0)),
                                ),
                        )
                        .child(
                            el().cursor(Cursor::Pointer)
                                .px(7.5)
                                .py(2.5)
                                .radius(3.0)
                                .fill(theme.c(theme.panel, 1.0))
                                .border(1.0, theme.c(theme.border, 1.0))
                                .on_press(|s: &mut FolioApp| s.fork_accepted = Some(false))
                                .child(
                                    text("Reject")
                                        .font(TextStyle::new(10.0, 560.0))
                                        .color(theme.c(theme.ink, 1.0)),
                                ),
                        ),
                ),
        )
        .child(
            text("Proposed Nearshore Revision (+290 bps): Shifting 35% of Tier-1 enclosures to Monterrey restores FY27 gross margin to 39.7% ($42.0M net revenue) with +14 days Q3 working capital.")
                .w_full()
                .wrap()
                .font(TextStyle::new(11.5, 480.0))
                .color(theme.c(theme.paper_ink, 1.0)),
        );

    // Authentic 8.5 x 11" White Microsoft Word Paper Page (live editable TextEdit!)
    let base_w = 780.0_f32;
    let base_h = 1056.0_f32;
    let mut page_sheet = col()
        .key("write-page-canvas")
        .w(base_w)
        .min_h(base_h)
        .px(app.doc_margin_px)
        .pt(26.0)
        .pb(36.0)
        .gap(11.0)
        .radius(1.0)
        .fill(theme.c(theme.paper, 1.0))
        .border(1.0, theme.c(theme.border, 0.9))
        .shadow(4.0, 14.0, theme.c(0x000000, 0.09));

    // Faint running Word page header
    page_sheet = page_sheet
        .child(
            row()
                .w_full()
                .pb(5.0)
                .items_center()
                .justify_between()
                .border_sides([0.0, 0.0, 1.0, 0.0], theme.c(theme.border, 0.45))
                .child(
                    text("FY27 STRATEGIC OPERATING PLAN — CONFIDENTIAL")
                        .font(TextStyle::new(8.5, 520.0))
                        .color(theme.c(theme.muted, 0.72)),
                )
                .child(
                    text("Page 1")
                        .font(TextStyle::new(8.5, 520.0))
                        .color(theme.c(theme.muted, 0.72)),
                ),
        );

    if let Some(banner) = &app.crystallized_banner {
        page_sheet = page_sheet.child(
            el().w_full()
                .px(8.0)
                .py(4.0)
                .radius(3.0)
                .fill(theme.c(theme.outlook_accent, 0.10))
                .border(1.0, theme.c(theme.outlook_accent, 0.30))
                .child(
                    text(format!("✦ {banner}"))
                        .w_full()
                        .wrap()
                        .font(TextStyle::new(10.0, 600.0))
                        .color(theme.c(theme.outlook_accent, 1.0)),
                ),
        );
    }

    if app.embedded_diagram_in_write {
        page_sheet = page_sheet.child(
            row()
                .w_full()
                .padding(7.0)
                .items_center()
                .justify_between()
                .radius(3.0)
                .fill(theme.c(theme.draw_accent, 0.08))
                .border(1.0, theme.c(theme.draw_accent, 0.30))
                .child(
                    text("Figure 1: Live OmniDraw Truth Graph & Postgres ERD (Code-Linked)")
                        .font(TextStyle::new(10.0, 640.0))
                        .color(theme.c(theme.draw_accent, 1.0)),
                )
                .child(
                    text("✓ Synced")
                        .font(TextStyle::new(9.5, 680.0))
                        .color(theme.c(theme.sheet_accent, 1.0)),
                ),
        );
    }

    let mut body_box = col()
        .w_full()
        .child(
            text_input(
                &app.doc_body,
                TextStyle::new(app.doc_font_size, 440.0).lh(app.doc_line_height),
            )
            .key("write-doc-body-input")
            .label("Document Body")
            .w_full()
            .wrap()
            .color(theme.c(theme.paper_ink, 1.0))
            .caret(
                theme.c(theme.write_accent, 1.0),
                theme.c(theme.write_accent, 0.20),
            )
            .on_edit(|s: &mut FolioApp| &mut s.doc_body)
            .on_submit(|s: &mut FolioApp, _| s.doc_body.insert("\n")),
        );
    if app.doc_highlight {
        body_box = body_box
            .padding(6.0)
            .radius(4.0)
            .fill(theme.c(0xFEF08A, 0.30));
    }
    if app.doc_block_border {
        body_box = body_box
            .padding(8.0)
            .border_sides([0.0, 0.0, 0.0, 2.5], theme.c(theme.write_accent, 0.8));
    }

    page_sheet = page_sheet
        .child(
            text_input(&app.doc_title, TextStyle::new(20.0, 700.0).lh(26.0))
                .key("write-doc-title-input")
                .label("Document Title")
                .w_full()
                .wrap()
                .color(theme.c(theme.write_accent, 1.0))
                .caret(
                    theme.c(theme.write_accent, 1.0),
                    theme.c(theme.write_accent, 0.20),
                )
                .on_edit(|s: &mut FolioApp| &mut s.doc_title),
        )
        .child(field_strip)
        .child(
            text("1. Executive Thesis & Grounded Trajectory")
                .font(TextStyle::new(13.5, 680.0))
                .color(theme.c(theme.write_accent, 1.0)),
        )
        .child(body_box)
        .child(linked_table)
        .child(fork_block)
        .child(spacer())
        .child(hairline(theme.c(theme.border, 0.45)))
        .child(
            row()
                .w_full()
                .pt(4.0)
                .items_center()
                .justify_between()
                .child(
                    text("Page 1 of 4  ·  FY27 Strategic Operating Plan")
                        .font(TextStyle::new(8.5, 520.0))
                        .color(theme.c(theme.muted, 0.72)),
                )
                .child(
                    text("Ctrl+Wheel: Zoom  ·  Option+Wheel / 2nd Wheel: Horizontal Pan")
                        .font(TextStyle::new(8.5, 520.0))
                        .color(theme.c(theme.muted, 0.65)),
                ),
        )
        .pin(Some(0.0), Some(0.0), None, None)
        .scale(z)
        .origin(0.0, 0.0)
        .scale_motion(Curve::Instant);

    let scaled_page_slot = el().w(base_w * z).h(base_h * z).child(page_sheet);

    let mut center_col = col().grow(1.0).min_w(0.0).h_full();
    if app.show_word_ruler && !app.word_read_mode {
        center_col = center_col.child(word_ruler_el(theme, &app.active_style, z, app.doc_margin_px));
    }
    let vp_w = app.write_scroll.get().viewport[0];
    let content_outer_w = base_w * z + 32.0;
    let mut page_wrap = col()
        .padding(16.0)
        .items_center()
        .justify_start()
        .child(scaled_page_slot);
    if z <= 1.0 && vp_w <= 1.0 {
        page_wrap = page_wrap.w_full();
    } else {
        page_wrap = page_wrap.w(content_outer_w.max(vp_w));
    }

    let scroll_viewport = crate::attach_viewport_scroll_zoom(
        col()
            .key("write-scroll-viewport")
            .w_full()
            .grow(1.0)
            .min_h(0.0)
            .clip_soft(0.0)
            .scroll_xy()
            .child(page_wrap),
        "write-scroll-viewport",
        app.write_scroll.clone(),
    );
    center_col = center_col.child(scroll_viewport);

    row()
        .key("folio-write-view")
        .w_full()
        .grow(1.0)
        .h_full()
        .min_h(0.0)
        .fill(theme.c(theme.bg, 1.0))
        .child(center_col)
}

/// Docked collapsible right rail for OmniWrite Modern Comments & AI Review.
pub fn right_rail_view(app: &FolioApp, theme: &FolioTheme) -> El {
    let acc_theme = theme.accordion_theme();
    let mut notes_col = col().w_full().gap(8.0);
    for (idx, note) in app.dialectic_notes.iter().enumerate() {
        let initial = note.agent.chars().next().unwrap_or('A').to_string();
        let mut card = col()
            .key(format!("write-dialectic-{idx}"))
            .w_full()
            .padding(9.0)
            .gap(4.0)
            .radius(5.0)
            .fill(theme.c(theme.card, 1.0))
            .border(1.0, theme.c(theme.border, 1.0))
            .border_sides([0.0, 0.0, 0.0, 2.5], theme.c(note.accent_hex, 0.85))
            .child(
                row()
                    .w_full()
                    .gap(6.0)
                    .items_center()
                    .child(
                        el().size(18.0, 18.0)
                            .radius(99.0)
                            .fill(theme.c(note.accent_hex, 1.0))
                            .center()
                            .child(
                                text(initial)
                                    .font(TextStyle::new(9.5, 720.0))
                                    .color(theme.c(0xFFFFFF, 1.0)),
                            ),
                    )
                    .child(
                        text(note.agent.clone())
                            .font(TextStyle::new(10.5, 680.0))
                            .color(theme.c(theme.ink, 1.0)),
                    )
                    .child(spacer())
                    .child(
                        text(note.role_badge.clone())
                            .font(TextStyle::new(8.5, 700.0))
                            .color(theme.c(note.accent_hex, 1.0)),
                    )
                    .child(
                        el().role("button")
                            .label("Resolve Comment")
                            .focusable(true)
                            .cursor(Cursor::Pointer)
                            .px(4.0)
                            .py(1.0)
                            .radius(3.0)
                            .fill(theme.c(theme.border, 0.4))
                            .on_press(move |s: &mut FolioApp| s.resolve_dialectic_note(idx))
                            .child(
                                text("✓")
                                    .font(TextStyle::new(8.5, 700.0))
                                    .color(theme.c(theme.muted, 1.0)),
                            ),
                    ),
            )
            .child(
                text(note.headline.clone())
                    .w_full()
                    .wrap()
                    .font(TextStyle::new(10.5, 640.0))
                    .color(theme.c(note.accent_hex, 1.0)),
            )
            .child(
                text(note.detail.clone())
                    .w_full()
                    .wrap()
                    .font(TextStyle::new(10.0, 480.0))
                    .color(theme.c(theme.muted, 1.0)),
            )
            .child(
                text(format!("Ref: {}", note.provenance))
                    .font(TextStyle::new(9.0, 560.0))
                    .color(theme.c(theme.muted, 1.0)),
            );
        if note.agent == "OmniMail Guard" || note.agent == "Outlook Stint" {
            card = card.cursor(Cursor::Pointer).on_press(|s: &mut FolioApp| {
                s.switch_pillar(crate::state::Pillar::Dispatch);
            });
        }
        notes_col = notes_col.child(card);
    }

    col()
        .key("write-dialectic-rail")
        .w(240.0)
        .h_full()
        .padding(8.0)
        .gap(8.0)
        .fill(theme.c(theme.bg, 1.0))
        .child(accordion_section(
            "ai-review",
            "COMMENTS & AI REVIEW",
            Some(format!("{}", app.dialectic_notes.len())),
            app.acc_ai_review_open,
            theme.ai_accent,
            &acc_theme,
            |s: &mut FolioApp| s.acc_ai_review_open = !s.acc_ai_review_open,
            notes_col,
        ))
}
