use rune::{Cursor, El, ScrollSpec, TextStyle, col, el, row, spacer, text};
use rune_accordion::accordion_section;

use crate::state::{AudienceLens, FolioApp, Pillar};
use crate::theme::FolioTheme;

/// Unified collapsible left sidebar surfacing readable Workspace Documents & Files
/// at the top, followed by accordion subsections tailored to the active Omni pillar.
pub fn view(app: &FolioApp, theme: &FolioTheme) -> El {
    let acc_theme = theme.accordion_theme();
    let accent = match app.pillar {
        Pillar::Write => theme.write_accent,
        Pillar::Sheet => theme.sheet_accent,
        Pillar::Stage => theme.stage_accent,
        Pillar::Dispatch => theme.outlook_accent,
        Pillar::Draw => theme.draw_accent,
    };

    // 1. Always-present top section: Readable Workspace Documents & Files
    let mut files_body = col().w_full().gap(4.0);
    for doc in &app.workspace_docs {
        let active = doc.id == app.active_doc_id;
        let did = doc.id.clone();
        let pill_hex = match doc.pillar {
            Pillar::Write => theme.write_accent,
            Pillar::Sheet => theme.sheet_accent,
            Pillar::Stage => theme.stage_accent,
            Pillar::Dispatch => theme.outlook_accent,
            Pillar::Draw => theme.draw_accent,
        };
        files_body = files_body.child(
            col()
                .key(format!("left-file-{}", doc.id))
                .role("button")
                .label(doc.filename.clone())
                .focusable(true)
                .cursor(Cursor::Pointer)
                .w_full()
                .px(7.5)
                .py(5.5)
                .gap(2.0)
                .radius(4.0)
                .fill(if active {
                    theme.c(pill_hex, 0.12)
                } else {
                    theme.c(theme.card, 1.0)
                })
                .border(
                    1.0,
                    if active {
                        theme.c(pill_hex, 0.65)
                    } else {
                        theme.c(theme.border, 0.85)
                    },
                )
                .on_press(move |s: &mut FolioApp| s.open_workspace_doc(&did))
                .child(
                    text(doc.filename.clone())
                        .w_full()
                        .wrap()
                        .font(TextStyle::new(10.0, if active { 680.0 } else { 540.0 }))
                        .color(if active {
                            theme.c(pill_hex, 1.0)
                        } else {
                            theme.c(theme.ink, 1.0)
                        }),
                )
                .child(
                    row()
                        .w_full()
                        .items_center()
                        .justify_between()
                        .child(
                            text(doc.subtitle.clone())
                                .font(TextStyle::new(8.5, 500.0))
                                .color(theme.c(theme.muted, 1.0)),
                        )
                        .child(
                            text(doc.format_badge.clone())
                                .font(TextStyle::new(8.0, 680.0))
                                .color(theme.c(pill_hex, 1.0)),
                        ),
                ),
        );
    }

    let (export_cmd, export_lbl) = match app.pillar {
        Pillar::Write => ("export-docx", "Export .docx"),
        Pillar::Sheet => ("export-xlsx", "Export .xlsx"),
        Pillar::Stage => ("export-pptx", "Export .pptx"),
        Pillar::Dispatch => ("qat-save", "Save .folio"),
        Pillar::Draw => ("vsdx", "Export .drawio"),
    };

    files_body = files_body.child(
        row()
            .w_full()
            .pt(2.0)
            .gap(4.0)
            .child(
                el().key("left-file-new")
                    .role("button")
                    .label("New File")
                    .focusable(true)
                    .cursor(Cursor::Pointer)
                    .grow(1.0)
                    .py(3.5)
                    .center()
                    .radius(4.0)
                    .fill(theme.c(accent, 0.12))
                    .on_press(|s: &mut FolioApp| s.create_new_workspace_doc())
                    .child(
                        text("+ New")
                            .font(TextStyle::new(9.5, 660.0))
                            .color(theme.c(accent, 1.0)),
                    ),
            )
            .child(
                el().key("left-file-save")
                    .role("button")
                    .label("Save Workspace")
                    .focusable(true)
                    .cursor(Cursor::Pointer)
                    .grow(1.0)
                    .py(3.5)
                    .center()
                    .radius(4.0)
                    .fill(theme.c(theme.card, 1.0))
                    .border(1.0, theme.c(theme.border, 1.0))
                    .on_press(|s: &mut FolioApp| s.handle_command("qat-save"))
                    .child(
                        text("Save")
                            .font(TextStyle::new(9.5, 620.0))
                            .color(theme.c(theme.ink, 1.0)),
                    ),
            )
            .child(
                el().key("left-file-export")
                    .role("button")
                    .label(export_lbl)
                    .focusable(true)
                    .cursor(Cursor::Pointer)
                    .grow(1.3)
                    .py(3.5)
                    .center()
                    .radius(4.0)
                    .fill(theme.c(theme.card, 1.0))
                    .border(1.0, theme.c(theme.border, 1.0))
                    .on_press(move |s: &mut FolioApp| s.handle_command(export_cmd))
                    .child(
                        text(export_lbl)
                            .font(TextStyle::new(9.0, 620.0))
                            .color(theme.c(accent, 1.0)),
                    ),
            ),
    );

    let mut sections = col()
        .w_full()
        .gap(8.0)
        .child(accordion_section(
            "files",
            "DOCUMENTS & FILES",
            Some(format!("{}", app.workspace_docs.len())),
            app.acc_files_open,
            accent,
            &acc_theme,
            |s: &mut FolioApp| s.acc_files_open = !s.acc_files_open,
            files_body,
        ));

    // 2. Pillar-specific collapsible accordion subsections
    match app.pillar {
        Pillar::Write => {
            let outline_items = [
                ("1. Executive Thesis", true),
                ("Table 1: FY27 Summary", false),
                ("2. Mitigation Fork", true),
            ];
            let mut outline_col = col().w_full().gap(3.5);
            for (idx, (lbl, major)) in outline_items.iter().enumerate() {
                let selected = app.active_outline_idx == idx;
                outline_col = outline_col.child(
                    el().key(format!("write-outline-{idx}"))
                        .role("button")
                        .label(*lbl)
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .px(6.0)
                        .py(3.0)
                        .radius(4.0)
                        .fill(if selected {
                            theme.c(theme.write_accent, 0.12)
                        } else {
                            theme.c(theme.panel, 0.0)
                        })
                        .on_press(move |s: &mut FolioApp| {
                            s.active_outline_idx = idx;
                            s.status_toast = format!("Jumped to {}", outline_items[idx].0);
                        })
                        .child(
                            text(*lbl)
                                .font(TextStyle::new(
                                    if *major { 10.5 } else { 9.5 },
                                    if selected { 660.0 } else { 500.0 },
                                ))
                                .color(if selected {
                                    theme.c(theme.write_accent, 1.0)
                                } else if *major {
                                    theme.c(theme.ink, 1.0)
                                } else {
                                    theme.c(theme.muted, 1.0)
                                }),
                        ),
                );
            }
            sections = sections.child(accordion_section(
                "outline",
                "OUTLINE",
                None,
                app.acc_outline_open,
                theme.write_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_outline_open = !s.acc_outline_open,
                outline_col,
            ));

            let mut lens_list = col().w_full().gap(4.0);
            for lens in AudienceLens::ALL {
                let active = app.audience_lens == lens;
                lens_list = lens_list.child(
                    el().key(format!("write-lens-{:?}", lens))
                        .role("button")
                        .label(lens.label())
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .w_full()
                        .px(7.0)
                        .py(4.5)
                        .radius(4.0)
                        .fill(if active {
                            theme.c(theme.write_accent, 0.12)
                        } else {
                            theme.c(theme.card, 1.0)
                        })
                        .border(
                            1.0,
                            if active {
                                theme.c(theme.write_accent, 0.65)
                            } else {
                                theme.c(theme.border, 1.0)
                            },
                        )
                        .on_press(move |s: &mut FolioApp| s.switch_audience_lens(lens))
                        .child(
                            row()
                                .w_full()
                                .items_center()
                                .justify_between()
                                .child(
                                    text(lens.label())
                                        .font(TextStyle::new(
                                            10.0,
                                            if active { 660.0 } else { 500.0 },
                                        ))
                                        .color(if active {
                                            theme.c(theme.write_accent, 1.0)
                                        } else {
                                            theme.c(theme.ink, 1.0)
                                        }),
                                )
                                .child(
                                    text(if active { "●" } else { "" })
                                        .font(TextStyle::new(9.0, 600.0))
                                        .color(theme.c(theme.write_accent, 1.0)),
                                ),
                        ),
                );
            }
            sections = sections.child(accordion_section(
                "lens",
                "AUDIENCE LENS",
                None,
                app.acc_lens_open,
                theme.write_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_lens_open = !s.acc_lens_open,
                lens_list,
            ));

            let harper_body = col()
                .key("write-harper-card")
                .role("button")
                .label("Run or Apply Harper Proofread Fix")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .w_full()
                .padding(7.5)
                .gap(3.0)
                .radius(4.0)
                .fill(theme.c(theme.sheet_accent, 0.08))
                .border(1.0, theme.c(theme.sheet_accent, 0.35))
                .on_press(|s: &mut FolioApp| s.apply_harper_fix())
                .child(
                    text(format!(
                        "{} {} · {}",
                        app.harper_summary.issue_count,
                        if app.harper_summary.issue_count == 1 {
                            "issue"
                        } else {
                            "issues"
                        },
                        app.harper_summary.sample_suggestion
                    ))
                    .w_full()
                    .wrap()
                    .font(TextStyle::new(9.5, 540.0))
                    .color(theme.c(theme.ink, 1.0)),
                )
                .child(
                    text("Click to apply local Harper fix")
                        .font(TextStyle::new(8.5, 620.0))
                        .color(theme.c(theme.sheet_accent, 1.0)),
                );
            sections = sections.child(accordion_section(
                "harper",
                "HARPER PROOFING",
                Some(format!("{}", app.harper_summary.issue_count)),
                app.acc_harper_open,
                theme.sheet_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_harper_open = !s.acc_harper_open,
                harper_body,
            ));
        }
        Pillar::Sheet => {
            let mut sheets_col = col().w_full().gap(3.5);
            for (idx, name) in app.worksheet_names.iter().enumerate() {
                let active = app.active_sheet_tab == idx;
                sheets_col = sheets_col.child(
                    el().key(format!("left-sheet-item-{idx}"))
                        .role("button")
                        .label(name.clone())
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .w_full()
                        .px(7.0)
                        .py(4.0)
                        .radius(4.0)
                        .fill(if active {
                            theme.c(theme.sheet_accent, 0.12)
                        } else {
                            theme.c(theme.card, 1.0)
                        })
                        .on_press(move |s: &mut FolioApp| s.switch_sheet_tab(idx))
                        .child(
                            text(name.clone())
                                .font(TextStyle::new(10.0, if active { 680.0 } else { 520.0 }))
                                .color(if active {
                                    theme.c(theme.sheet_accent, 1.0)
                                } else {
                                    theme.c(theme.ink, 1.0)
                                }),
                        ),
                );
            }
            sections = sections.child(accordion_section(
                "sheets",
                "WORKSHEETS",
                Some(format!("{}", app.worksheet_names.len())),
                app.acc_sheets_open,
                theme.sheet_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_sheets_open = !s.acc_sheets_open,
                sheets_col,
            ));

            let ranges_col = col()
                .w_full()
                .gap(3.5)
                .child(
                    text("Sheet1!F5 → OmniWrite §1")
                        .font(TextStyle::new(9.5, 560.0))
                        .color(theme.c(theme.ink, 1.0)),
                )
                .child(
                    text("Sheet1!F8 → OmniShow S1")
                        .font(TextStyle::new(9.5, 560.0))
                        .color(theme.c(theme.ink, 1.0)),
                )
                .child(
                    text("Sheet1!F8 → OmniMail Guard")
                        .font(TextStyle::new(9.5, 560.0))
                        .color(theme.c(theme.danger, 1.0)),
                );
            sections = sections.child(accordion_section(
                "ranges",
                "LINKED RANGES",
                None,
                app.acc_ranges_open,
                theme.sheet_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_ranges_open = !s.acc_ranges_open,
                ranges_col,
            ));
        }
        Pillar::Stage => {
            let mut slides_col = col().w_full().gap(4.0);
            for slide in &app.stage.slides {
                let active = slide.id == app.stage.active_slide_id;
                let (track_lbl, track_hex) = slide.track.meta();
                let sid = slide.id.clone();
                slides_col = slides_col.child(
                    col()
                        .key(format!("left-slide-{}", slide.id))
                        .role("button")
                        .label(slide.title.clone())
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .w_full()
                        .padding(6.5)
                        .gap(2.0)
                        .radius(4.0)
                        .fill(if active {
                            theme.c(track_hex, 0.12)
                        } else {
                            theme.c(theme.card, 1.0)
                        })
                        .border(
                            1.0,
                            if active {
                                theme.c(track_hex, 0.70)
                            } else {
                                theme.c(theme.border, 1.0)
                            },
                        )
                        .on_press(move |s: &mut FolioApp| s.stage.jump_to(&sid))
                        .child(
                            text(format!("{} · {track_lbl}", slide.index_label))
                                .font(TextStyle::new(8.5, 700.0))
                                .color(theme.c(track_hex, 1.0)),
                        )
                        .child(
                            text(slide.title.clone())
                                .w_full()
                                .wrap()
                                .font(TextStyle::new(10.0, 600.0))
                                .color(theme.c(theme.ink, 1.0)),
                        ),
                );
            }
            sections = sections.child(accordion_section(
                "slides",
                "BRANCHING SLIDES",
                Some(format!("{}", app.stage.slides.len())),
                app.acc_show_slides_open,
                theme.stage_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_show_slides_open = !s.acc_show_slides_open,
                slides_col,
            ));
        }
        Pillar::Dispatch => {
            let mut mode_row = row().w_full().gap(3.0).flex_wrap();
            for tab in ["Mail", "Calendar", "People", "Tasks"] {
                let active = app.outlook_nav_tab == tab;
                let t = tab.to_owned();
                mode_row = mode_row.child(
                    el().role("button")
                        .label(tab)
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .px(6.5)
                        .py(3.5)
                        .radius(4.0)
                        .fill(if active {
                            theme.c(theme.outlook_accent, 0.16)
                        } else {
                            theme.c(theme.card, 1.0)
                        })
                        .border(1.0, theme.c(theme.border, 1.0))
                        .on_press(move |s: &mut FolioApp| s.outlook_nav_tab = t.clone())
                        .child(
                            text(tab)
                                .font(TextStyle::new(9.5, if active { 680.0 } else { 520.0 }))
                                .color(if active {
                                    theme.c(theme.outlook_accent, 1.0)
                                } else {
                                    theme.c(theme.ink, 1.0)
                                }),
                        ),
                );
            }
            let status_color = if app.exchange_error.is_some() {
                theme.danger
            } else if app.exchange_connected {
                theme.positive
            } else if app.exchange_syncing {
                theme.outlook_accent
            } else {
                theme.muted
            };
            let acct_actions = row()
                .w_full()
                .gap(4.0)
                .child(
                    el().key("left-mail-connect")
                        .role("button")
                        .label("Configure M365 / Exchange Account")
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .grow(1.0)
                        .px(6.0)
                        .py(4.0)
                        .radius(4.0)
                        .fill(theme.c(theme.outlook_accent, if app.exchange_setup_open { 0.22 } else { 0.13 }))
                        .border(1.0, theme.c(theme.outlook_accent, 0.45))
                        .on_press(|s: &mut FolioApp| {
                            s.outlook_nav_tab = "Mail".into();
                            s.exchange_setup_open = !s.exchange_setup_open;
                        })
                        .child(
                            text(if app.exchange_connected {
                                "Account Setup"
                            } else {
                                "Connect M365"
                            })
                            .font(TextStyle::new(9.0, 680.0))
                            .color(theme.c(theme.outlook_accent, 1.0)),
                        ),
                )
                .child(
                    el().key("left-mail-sync")
                        .role("button")
                        .label("Sync Exchange Mailbox")
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .px(7.0)
                        .py(4.0)
                        .radius(4.0)
                        .fill(theme.c(theme.positive, 0.14))
                        .border(1.0, theme.c(theme.positive, 0.45))
                        .on_press(|s: &mut FolioApp| s.trigger_exchange_sync())
                        .child(
                            text(if app.exchange_syncing { "Syncing" } else { "Sync" })
                                .font(TextStyle::new(9.0, 680.0))
                                .color(theme.c(theme.positive, 1.0)),
                        ),
                );

            let acct_body = col()
                .w_full()
                .gap(5.0)
                .child(
                    text(app.exchange_config.email.clone())
                        .w_full()
                        .wrap()
                        .font(TextStyle::new(9.5, 640.0))
                        .color(theme.c(theme.ink, 1.0)),
                )
                .child(
                    text(format!(
                        "{} {}",
                        if app.exchange_connected { "●" } else { "○" },
                        app.exchange_status_label
                    ))
                    .w_full()
                    .wrap()
                    .font(TextStyle::new(8.5, 620.0))
                    .color(theme.c(status_color, 1.0)),
                )
                .child(acct_actions)
                .child(mode_row);

            sections = sections.child(accordion_section(
                "mail-acct",
                "EXCHANGE ACCOUNT",
                None,
                app.acc_mail_acct_open,
                theme.outlook_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_mail_acct_open = !s.acc_mail_acct_open,
                acct_body,
            ));

            let inbox_cnt = app
                .mail_threads
                .iter()
                .filter(|m| m.folder == "Inbox")
                .count();
            let drafts_cnt = app
                .mail_threads
                .iter()
                .filter(|m| m.folder == "Drafts")
                .count();
            let sent_cnt = app
                .mail_threads
                .iter()
                .filter(|m| m.folder == "Sent Items")
                .count();
            let open_commits = app.commitments.iter().filter(|c| !c.done).count();

            let folder_defs: Vec<(String, String, Option<String>)> =
                if app.exchange_connected && !app.exchange_folders.is_empty() {
                    let mut list: Vec<(String, String, Option<String>)> = app
                        .exchange_folders
                        .iter()
                        .map(|f| {
                            let badge = if f.unread_count > 0 {
                                Some(format!("{}", f.unread_count))
                            } else if f.total_count > 0 {
                                Some(format!("{}", f.total_count))
                            } else {
                                None
                            };
                            (f.id.clone(), f.display_name.clone(), badge)
                        })
                        .collect();
                    list.push((
                        "commitments".into(),
                        "Commitments Ledger".into(),
                        Some(format!("{open_commits}")),
                    ));
                    list
                } else {
                    vec![
                        ("inbox".into(), "Inbox".into(), Some(format!("{inbox_cnt}"))),
                        (
                            "sentitems".into(),
                            "Sent Items".into(),
                            (sent_cnt > 0).then(|| format!("{sent_cnt}")),
                        ),
                        (
                            "drafts".into(),
                            "Drafts".into(),
                            (drafts_cnt > 0).then(|| format!("{drafts_cnt}")),
                        ),
                        ("archive".into(), "Archive".into(), None),
                        (
                            "commitments".into(),
                            "Commitments Ledger".into(),
                            Some(format!("{open_commits}")),
                        ),
                    ]
                };

            let mut folder_col = col().w_full().gap(3.0);
            for (fid, name, count) in folder_defs {
                let active = app.mail_folder == name && app.outlook_nav_tab == "Mail";
                let fid_c = fid.clone();
                let fname = name.clone();
                let mut item = row()
                    .key(format!("outlook-folder-{name}"))
                    .role("button")
                    .label(name.clone())
                    .focusable(true)
                    .cursor(Cursor::Pointer)
                    .w_full()
                    .px(7.0)
                    .py(4.5)
                    .radius(4.0)
                    .items_center()
                    .fill(if active {
                        theme.c(theme.outlook_accent, 0.14)
                    } else {
                        theme.c(theme.panel, 0.0)
                    })
                    .on_press(move |s: &mut FolioApp| s.switch_mail_folder(&fid_c, &fname))
                    .child(
                        text(name)
                            .font(TextStyle::new(10.0, if active { 660.0 } else { 520.0 }))
                            .color(if active {
                                theme.c(theme.outlook_accent, 1.0)
                            } else {
                                theme.c(theme.ink, 1.0)
                            }),
                    )
                    .child(spacer());
                if let Some(cnt) = count {
                    item = item.child(
                        text(cnt)
                            .font(TextStyle::new(9.5, 680.0))
                            .color(theme.c(theme.outlook_accent, 1.0)),
                    );
                }
                folder_col = folder_col.child(item);
            }
            sections = sections.child(accordion_section(
                "mail-folders",
                "FOLDERS",
                Some(format!("{inbox_cnt}")),
                app.acc_mail_folders_open,
                theme.outlook_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_mail_folders_open = !s.acc_mail_folders_open,
                folder_col,
            ));
        }
        Pillar::Draw => {
            let mut stencil_col = col().w_full().gap(6.0);
            for cat in &app.diagram.stencils {
                let mut pills = row().w_full().gap(3.5).flex_wrap();
                for item in &cat.items {
                    let item_name = item.clone();
                    pills = pills.child(
                        el().key(format!("left-stencil-{item}"))
                            .role("button")
                            .label(item.clone())
                            .focusable(true)
                            .cursor(Cursor::Pointer)
                            .px(6.0)
                            .py(3.0)
                            .radius(4.0)
                            .fill(theme.c(theme.card, 1.0))
                            .border(1.0, theme.c(theme.border, 1.0))
                            .on_press(move |s: &mut FolioApp| s.add_diagram_stencil(&item_name))
                            .child(
                                text(item.clone())
                                    .font(TextStyle::new(9.5, 540.0))
                                    .color(theme.c(theme.ink, 1.0)),
                            ),
                    );
                }
                stencil_col = stencil_col.child(
                    col()
                        .w_full()
                        .gap(3.0)
                        .child(
                            text(cat.name.to_uppercase())
                                .font(TextStyle::new(8.5, 700.0))
                                .color(theme.c(theme.muted, 1.0)),
                        )
                        .child(pills),
                );
            }
            sections = sections.child(accordion_section(
                "stencils",
                "SHAPES & STENCILS",
                None,
                app.acc_draw_stencils_open,
                theme.draw_accent,
                &acc_theme,
                |s: &mut FolioApp| s.acc_draw_stencils_open = !s.acc_draw_stencils_open,
                stencil_col,
            ));
        }
    }

    col()
        .key("folio-left-rail")
        .w(204.0)
        .h_full()
        .scroll(ScrollSpec { stick_bottom: false })
        .padding(8.0)
        .fill(theme.c(theme.panel, 1.0))
        .child(sections)
}
