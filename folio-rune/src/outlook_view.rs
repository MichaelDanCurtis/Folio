use rune::{Cursor, El, TextStyle, col, el, hairline, row, spacer, text, text_input};
use rune_exchange::ui::{
    ExchangeSetupCallbacks, ExchangeSetupProps, account_status_pill,
    exchange_setup_panel as sdk_exchange_setup_panel, mail_tip_banner,
};

use crate::state::{FolioApp, Pillar};
use crate::theme::FolioTheme;

pub fn view(app: &FolioApp, theme: &FolioTheme) -> El {
    let (_, rev, margin, _) = app.active_layer_metrics();

    // Middle Pane: Search + Focused | All Inbox Thread List (Scrollable)
    let search_bar = row()
        .w_full()
        .gap(5.0)
        .items_center()
        .px(7.0)
        .py(4.0)
        .radius(5.0)
        .fill(theme.c(theme.panel, 1.0))
        .border(1.0, theme.c(theme.border, 1.0))
        .child(
            text_input(&app.mail_search_edit, TextStyle::new(10.5, 500.0))
                .key("outlook-search-input")
                .label("Search Exchange Mail")
                .placeholder("Search Outlook / Exchange…", theme.c(theme.muted, 0.72))
                .grow(1.0)
                .min_w(0.0)
                .color(theme.c(theme.ink, 1.0))
                .caret(
                    theme.c(theme.outlook_accent, 1.0),
                    theme.c(theme.outlook_accent, 0.2),
                )
                .on_edit(|s: &mut FolioApp| &mut s.mail_search_edit)
                .on_submit(|s: &mut FolioApp, _| s.apply_mail_search()),
        )
        .child(
            el().key("outlook-search-btn")
                .role("button")
                .label("Search Mail")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(6.0)
                .py(2.5)
                .radius(4.0)
                .fill(theme.c(theme.outlook_accent, 0.14))
                .on_press(|s: &mut FolioApp| s.apply_mail_search())
                .child(
                    text("Find")
                        .font(TextStyle::new(9.5, 660.0))
                        .color(theme.c(theme.outlook_accent, 1.0)),
                ),
        );

    let focused_bar = row()
        .w_full()
        .items_center()
        .justify_between()
        .child(
            row()
                .gap(10.0)
                .child(
                    el().cursor(Cursor::Pointer)
                        .pb(4.0)
                        .border_sides(
                            if app.outlook_focused_only {
                                [0.0, 0.0, 2.0, 0.0]
                            } else {
                                [0.0, 0.0, 0.0, 0.0]
                            },
                            theme.c(theme.outlook_accent, 1.0),
                        )
                        .on_press(|s: &mut FolioApp| s.outlook_focused_only = true)
                        .child(
                            text("Focused")
                                .font(TextStyle::new(
                                    12.0,
                                    if app.outlook_focused_only { 700.0 } else { 520.0 },
                                ))
                                .color(if app.outlook_focused_only {
                                    theme.c(theme.outlook_accent, 1.0)
                                } else {
                                    theme.c(theme.muted, 1.0)
                                }),
                        ),
                )
                .child(
                    el().cursor(Cursor::Pointer)
                        .pb(4.0)
                        .border_sides(
                            if !app.outlook_focused_only {
                                [0.0, 0.0, 2.0, 0.0]
                            } else {
                                [0.0, 0.0, 0.0, 0.0]
                            },
                            theme.c(theme.outlook_accent, 1.0),
                        )
                        .on_press(|s: &mut FolioApp| s.outlook_focused_only = false)
                        .child(
                            text("All")
                                .font(TextStyle::new(
                                    12.0,
                                    if !app.outlook_focused_only { 700.0 } else { 520.0 },
                                ))
                                .color(if !app.outlook_focused_only {
                                    theme.c(theme.outlook_accent, 1.0)
                                } else {
                                    theme.c(theme.muted, 1.0)
                                }),
                        ),
                ),
        )
        .child(
            text(if app.exchange_connected {
                "Exchange Live ▾"
            } else {
                "By Date ▾"
            })
            .font(TextStyle::new(10.0, 560.0))
            .color(theme.c(theme.muted, 1.0)),
        );

    let q_lower = app.mail_search_query.to_ascii_lowercase();
    let mut thread_list = col().w_full().gap(6.0).pb(8.0);
    let mut visible_count = 0usize;
    for mail in app.mail_threads.iter().filter(|m| {
        let folder_ok = m.folder == app.mail_folder;
        let focus_ok = app.mail_folder != "Inbox" || !app.outlook_focused_only || m.focused;
        let search_ok = q_lower.is_empty()
            || m.subject.to_ascii_lowercase().contains(&q_lower)
            || m.sender.to_ascii_lowercase().contains(&q_lower)
            || m.body_lines
                .iter()
                .any(|l| l.to_ascii_lowercase().contains(&q_lower));
        folder_ok && focus_ok && search_ok
    }) {
        visible_count += 1;
        let selected = mail.id == app.selected_mail_id;
        let mid = mail.id.clone();
        let mut sender_row = row().gap(5.0).items_center();
        if mail.unread {
            sender_row = sender_row.child(
                el().w(6.0)
                    .h(6.0)
                    .radius(3.0)
                    .fill(theme.c(theme.outlook_accent, 1.0)),
            );
        }
        sender_row = sender_row.child(
            text(mail.sender.clone())
                .font(TextStyle::new(12.0, if mail.unread { 700.0 } else { 580.0 }))
                .color(theme.c(theme.ink, 1.0)),
        );

        let mut meta_row = row()
            .gap(5.0)
            .items_center()
            .child(
                el().px(5.0)
                    .py(1.0)
                    .radius(3.0)
                    .fill(theme.c(mail.tag_hex, 0.14))
                    .child(
                        text(mail.priority_tag.clone())
                            .font(TextStyle::new(8.5, 720.0))
                            .color(theme.c(mail.tag_hex, 1.0)),
                    ),
            )
            .child(
                text(mail.role.clone())
                    .font(TextStyle::new(9.5, 500.0))
                    .color(theme.c(theme.muted, 1.0)),
            );
        if mail.has_attachments {
            meta_row = meta_row.child(
                text("📎")
                    .font(TextStyle::new(9.5, 600.0))
                    .color(theme.c(theme.muted, 1.0)),
            );
        }

        thread_list = thread_list.child(
            col()
                .key(format!("outlook-thread-{}", mail.id))
                .role("button")
                .label(mail.subject.clone())
                .focusable(true)
                .cursor(Cursor::Pointer)
                .w_full()
                .padding(9.0)
                .gap(4.0)
                .radius(6.0)
                .fill(if selected {
                    theme.c(theme.outlook_accent, 0.11)
                } else {
                    theme.c(theme.panel, 1.0)
                })
                .border(
                    if selected { 1.5 } else { 1.0 },
                    if selected {
                        theme.c(theme.outlook_accent, 0.75)
                    } else {
                        theme.c(theme.border, 1.0)
                    },
                )
                .on_press(move |s: &mut FolioApp| s.select_mail_thread(&mid))
                .child(
                    row()
                        .w_full()
                        .items_center()
                        .justify_between()
                        .child(sender_row)
                        .child(
                            text(mail.time.clone())
                                .font(TextStyle::new(10.0, 520.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                )
                .child(
                    text(mail.subject.clone())
                        .w_full()
                        .wrap()
                        .font(TextStyle::new(11.0, 620.0))
                        .color(theme.c(theme.ink, 1.0)),
                )
                .child(meta_row),
        );
    }
    if visible_count == 0 {
        thread_list = thread_list.child(
            col()
                .w_full()
                .padding(12.0)
                .gap(4.0)
                .radius(6.0)
                .fill(theme.c(theme.panel, 1.0))
                .border(1.0, theme.c(theme.border, 1.0))
                .child(
                    text(format!("No messages in {}", app.mail_folder))
                        .font(TextStyle::new(11.5, 620.0))
                        .color(theme.c(theme.ink, 1.0)),
                )
                .child(
                    text("Switch folder or click Sync Now after connecting Microsoft 365 / Exchange.")
                        .w_full()
                        .wrap()
                        .font(TextStyle::new(10.0, 500.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        );
    }

    let middle_pane = col()
        .key("outlook-thread-list")
        .w(298.0)
        .h_full()
        .min_h(0.0)
        .padding(11.0)
        .gap(8.0)
        .fill(theme.c(theme.bg, 1.0))
        .border_sides([0.0, 1.0, 0.0, 0.0], theme.c(theme.border, 1.0))
        .child(search_bar)
        .child(focused_bar)
        .child(
            col()
                .w_full()
                .grow(1.0)
                .min_h(0.0)
                .scroll(rune::ScrollSpec::default())
                .child(thread_list),
        );

    // Right Pane (Scrollable container)
    let mut right_scroll_body = col().w_full().gap(10.0).pb(12.0);

    if app.exchange_setup_open {
        right_scroll_body = right_scroll_body.child(exchange_setup_panel(app, theme));
    } else if app.outlook_nav_tab == "Calendar" {
        right_scroll_body = right_scroll_body.child(calendar_view(app, theme, &rev, &margin));
    } else if app.outlook_nav_tab == "People" {
        right_scroll_body = right_scroll_body.child(people_view(app, theme));
    } else if app.outlook_nav_tab == "Tasks" || app.mail_folder == "Commitments Ledger" {
        right_scroll_body = right_scroll_body.child(tasks_view(app, theme));
    } else {
        right_scroll_body = right_scroll_body.child(mail_reader_view(app, theme, &rev, &margin));
    }

    let right_pane = col()
        .key("outlook-reading-pane")
        .grow(1.0)
        .min_w(0.0)
        .h_full()
        .min_h(0.0)
        .padding(14.0)
        .fill(theme.c(theme.panel, 1.0))
        .child(
            col()
                .w_full()
                .grow(1.0)
                .min_h(0.0)
                .scroll(rune::ScrollSpec::default())
                .child(right_scroll_body),
        );

    row()
        .key("folio-outlook-view")
        .w_full()
        .grow(1.0)
        .min_h(0.0)
        .child(middle_pane)
        .child(right_pane)
}

fn exchange_setup_panel(app: &FolioApp, theme: &FolioTheme) -> El {
    let ex_theme = theme.exchange_ui_theme();
    sdk_exchange_setup_panel(
        ExchangeSetupProps {
            config: &app.exchange_config,
            connected: app.exchange_connected,
            syncing: app.exchange_syncing,
            device_prompt: app.exchange_device_prompt.as_ref(),
            pkce_url: app.exchange_pkce_url.as_deref(),
            error: app.exchange_error.as_deref(),
            last_sync: app.exchange_last_sync.as_deref(),
            email_edit: &app.ex_email_edit,
            tenant_edit: &app.ex_tenant_edit,
            client_id_edit: &app.ex_client_id_edit,
            ews_url_edit: &app.ex_ews_url_edit,
            ews_password_edit: &app.ex_ews_password_edit,
        },
        &ex_theme,
        ExchangeSetupCallbacks {
            on_select_protocol: |s: &mut FolioApp, p| s.set_exchange_protocol(p),
            on_autodiscover: |s: &mut FolioApp| s.start_exchange_autodiscover(),
            on_toggle_ews_auth: |s: &mut FolioApp| s.toggle_ews_auth_mode(),
            on_pkce_login: |s: &mut FolioApp| s.start_exchange_pkce_login(true),
            on_device_login: |s: &mut FolioApp| s.start_exchange_device_login(false),
            on_sync: |s: &mut FolioApp| s.trigger_exchange_sync(),
            on_disconnect: |s: &mut FolioApp| s.disconnect_exchange(),
            on_close: |s: &mut FolioApp| s.exchange_setup_open = false,
            email_edit_mut: |s: &mut FolioApp| &mut s.ex_email_edit,
            tenant_edit_mut: |s: &mut FolioApp| &mut s.ex_tenant_edit,
            client_id_edit_mut: |s: &mut FolioApp| &mut s.ex_client_id_edit,
            ews_url_edit_mut: |s: &mut FolioApp| &mut s.ex_ews_url_edit,
            ews_password_edit_mut: |s: &mut FolioApp| &mut s.ex_ews_password_edit,
        },
    )
}

fn labeled_input<F>(
    label: &str,
    key: &'static str,
    state: &rune::TextEdit,
    placeholder: &'static str,
    accessor: F,
    theme: &FolioTheme,
) -> El
where
    F: Fn(&mut FolioApp) -> &mut rune::TextEdit + 'static,
{
    col()
        .grow(1.0)
        .min_w(0.0)
        .gap(3.0)
        .child(
            text(label)
                .font(TextStyle::new(8.5, 700.0))
                .color(theme.c(theme.muted, 1.0)),
        )
        .child(
            el().w_full()
                .px(8.0)
                .py(6.0)
                .radius(5.0)
                .fill(theme.c(theme.panel, 1.0))
                .border(1.0, theme.c(theme.border, 1.0))
                .child(
                    text_input(state, TextStyle::new(11.0, 520.0))
                        .key(key)
                        .label(label)
                        .placeholder(placeholder, theme.c(theme.muted, 0.72))
                        .w_full()
                        .color(theme.c(theme.ink, 1.0))
                        .caret(
                            theme.c(theme.outlook_accent, 1.0),
                            theme.c(theme.outlook_accent, 0.2),
                        )
                        .on_edit(accessor),
                ),
        )
}

fn mail_reader_view(app: &FolioApp, theme: &FolioTheme, rev: &str, margin: &str) -> El {
    let active_mail = app
        .mail_threads
        .iter()
        .find(|m| m.id == app.selected_mail_id)
        .or_else(|| app.mail_threads.first())
        .expect("at least one mail thread");

    let mut toolbar = row()
        .w_full()
        .gap(6.0)
        .flex_wrap()
        .items_center()
        .child(toolbar_btn("Reply", theme.outlook_accent, theme, |s| {
            s.open_reply_mode(false)
        }))
        .child(toolbar_btn("Reply All", theme.outlook_accent, theme, |s| {
            s.open_reply_mode(true)
        }))
        .child(toolbar_btn("Forward", theme.outlook_accent, theme, |s| {
            s.open_forward_mode()
        }))
        .child(toolbar_btn("Archive", theme.muted, theme, |s| {
            s.archive_selected_mail()
        }))
        .child(toolbar_btn("Delete", theme.danger, theme, |s| {
            s.delete_selected_mail()
        }))
        .child(toolbar_btn(
            if active_mail.unread {
                "Mark Read"
            } else {
                "Mark Unread"
            },
            theme.muted,
            theme,
            |s| s.toggle_selected_mail_read(),
        ))
        .child(spacer())
        .child(account_status_pill(
            app.exchange_connected,
            app.exchange_config.protocol,
            &theme.exchange_ui_theme(),
            |s: &mut FolioApp| s.exchange_setup_open = true,
        ));

    if app.mail_compose_mode {
        toolbar = toolbar.child(toolbar_btn("Save Draft", theme.outlook_accent, theme, |s| {
            s.save_active_mail_draft()
        }));
    }

    let mut body_col = col().w_full().gap(7.0);
    for line in &active_mail.body_lines {
        body_col = body_col.child(
            text(line.clone())
                .w_full()
                .wrap()
                .font(TextStyle::new(12.0, 460.0))
                .color(theme.c(theme.ink, 1.0)),
        );
    }

    let crystallizer_row = row()
        .w_full()
        .gap(6.0)
        .flex_wrap()
        .items_center()
        .child(
            text("CRYSTALLIZE TO:")
                .font(TextStyle::new(9.0, 720.0))
                .color(theme.c(theme.ai_accent, 1.0)),
        )
        .child(
            el().key("outlook-crystallize-write")
                .role("button")
                .label("Crystallize Thread into OmniWrite Brief")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(8.0)
                .py(3.5)
                .radius(4.0)
                .fill(theme.c(theme.write_accent, 0.12))
                .on_press(|s: &mut FolioApp| s.handle_command("cryst-write"))
                .child(
                    text("→ OmniWrite")
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(theme.write_accent, 1.0)),
                ),
        )
        .child(
            el().cursor(Cursor::Pointer)
                .px(8.0)
                .py(3.5)
                .radius(4.0)
                .fill(theme.c(theme.sheet_accent, 0.12))
                .on_press(|s: &mut FolioApp| s.switch_pillar(Pillar::Sheet))
                .child(
                    text("→ OmniSheet")
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(theme.sheet_accent, 1.0)),
                ),
        )
        .child(
            el().cursor(Cursor::Pointer)
                .px(8.0)
                .py(3.5)
                .radius(4.0)
                .fill(theme.c(theme.stage_accent, 0.12))
                .on_press(|s: &mut FolioApp| s.handle_command("cryst-stage"))
                .child(
                    text("→ OmniShow")
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(theme.stage_accent, 1.0)),
                ),
        )
        .child(
            el().cursor(Cursor::Pointer)
                .px(8.0)
                .py(3.5)
                .radius(4.0)
                .fill(theme.c(theme.draw_accent, 0.12))
                .on_press(|s: &mut FolioApp| s.switch_pillar(Pillar::Draw))
                .child(
                    text("→ OmniDraw")
                        .font(TextStyle::new(10.5, 640.0))
                        .color(theme.c(theme.draw_accent, 1.0)),
                ),
        );

    let sim_hex = if app.contradiction_fixed {
        theme.positive
    } else {
        theme.danger
    };
    let sim_title = if app.contradiction_fixed {
        "✓ OUTLOOK MAILTIP · DRAFT VERIFIED AGAINST EXCEL SHEET1"
    } else {
        "⚠ OUTLOOK MAILTIP (SHADOW SIMULATOR) · MARGIN DRIFT DETECTED"
    };
    let sim_body = if app.contradiction_fixed {
        format!(
            "Verified against active Sheet1!F5:F8 ({rev}, {margin} margin). Ready to send over {}.",
            app.exchange_config.protocol.short_badge()
        )
    } else {
        format!(
            "Your draft cites 41.2% gross margin ($42.8M rev), but active Sheet1!F8 computes {margin} ({rev} rev). Reconcile before hitting Send."
        )
    };

    let mut shadow_card = col()
        .key("outlook-shadow-simulator")
        .w_full()
        .padding(10.0)
        .gap(5.5)
        .radius(6.0)
        .fill(theme.c(sim_hex, 0.08))
        .border(1.0, theme.c(sim_hex, 0.45))
        .child(
            row()
                .w_full()
                .items_center()
                .justify_between()
                .child(
                    text(sim_title)
                        .font(TextStyle::new(9.5, 740.0))
                        .color(theme.c(sim_hex, 1.0)),
                )
                .child(
                    text("Pre-Send Guard")
                        .font(TextStyle::new(9.5, 600.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        )
        .child(
            text(sim_body)
                .w_full()
                .wrap()
                .font(TextStyle::new(10.5, 520.0))
                .color(theme.c(theme.ink, 1.0)),
        );

    if !app.contradiction_fixed {
        shadow_card = shadow_card.child(
            el().key("outlook-fix-drift-btn")
                .role("button")
                .label("Auto-Reconcile Draft with Live Sheet1")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .w_fit()
                .px(9.0)
                .py(4.5)
                .radius(5.0)
                .fill(theme.c(theme.danger, 1.0))
                .on_press(|s: &mut FolioApp| s.fix_outlook_contradiction())
                .child(
                    text(format!(
                        "✦ Reconcile Draft with Sheet1 ({margin}, {rev})"
                    ))
                    .font(TextStyle::new(10.5, 660.0))
                    .color(theme.c(0xFFFFFF, 1.0)),
                ),
        );
    }

    let mut reply_box = col()
        .w_full()
        .padding(10.0)
        .gap(6.0)
        .radius(6.0)
        .fill(theme.c(theme.card, 1.0))
        .border(1.0, theme.c(theme.border, 1.0))
        .child(
            row()
                .w_full()
                .items_center()
                .justify_between()
                .child(
                    text(if app.mail_compose_mode {
                        "NEW MESSAGE / COMPOSE"
                    } else if app.mail_reply_all {
                        "REPLY ALL DRAFT"
                    } else {
                        "REPLY DRAFT"
                    })
                    .font(TextStyle::new(9.5, 700.0))
                    .color(theme.c(theme.muted, 1.0)),
                )
                .child(
                    el().key("outlook-send-btn")
                        .role("button")
                        .label("Send Reply")
                        .focusable(true)
                        .cursor(Cursor::Pointer)
                        .px(9.0)
                        .py(3.5)
                        .radius(4.0)
                        .fill(theme.c(theme.outlook_accent, 1.0))
                        .on_press(|s: &mut FolioApp| s.send_active_mail_reply())
                        .child(
                            text("Send ▾")
                                .font(TextStyle::new(10.5, 680.0))
                                .color(theme.c(0xFFFFFF, 1.0)),
                        ),
                ),
        );

    if app.mail_compose_mode {
        reply_box = reply_box
            .child(row().w_full().gap(8.0).child(labeled_input(
                "TO",
                "outlook-compose-to",
                &app.mail_compose_to,
                "recipient@company.com",
                |s: &mut FolioApp| &mut s.mail_compose_to,
                theme,
            )))
            .child(
                row()
                    .w_full()
                    .gap(8.0)
                    .child(labeled_input(
                        "CC",
                        "outlook-compose-cc",
                        &app.mail_compose_cc,
                        "Optional Cc",
                        |s: &mut FolioApp| &mut s.mail_compose_cc,
                        theme,
                    ))
                    .child(labeled_input(
                        "SUBJECT",
                        "outlook-compose-subject",
                        &app.mail_compose_subject,
                        "Subject line",
                        |s: &mut FolioApp| &mut s.mail_compose_subject,
                        theme,
                    )),
            );
    }

    reply_box = reply_box.child(
        text_input(&app.mail_reply_edit, TextStyle::new(11.0, 500.0).lh(15.5))
            .key("outlook-reply-input")
            .label("Outlook Reply Draft")
            .w_full()
            .wrap()
            .color(theme.c(theme.ink, 1.0))
            .caret(
                theme.c(theme.outlook_accent, 1.0),
                theme.c(theme.outlook_accent, 0.2),
            )
            .on_edit(|s: &mut FolioApp| &mut s.mail_reply_edit),
    );

    let mut ledger_items = row().w_full().gap(8.0);
    for (idx, c) in app.commitments.iter().take(2).enumerate() {
        let accent = if c.done {
            theme.positive
        } else if c.inbound {
            theme.sheet_accent
        } else {
            theme.outlook_accent
        };
        ledger_items = ledger_items.child(
            col()
                .key(format!("outlook-commitment-mini-{idx}"))
                .role("button")
                .label(c.task.clone())
                .focusable(true)
                .cursor(Cursor::Pointer)
                .grow(1.0)
                .min_w(0.0)
                .padding(8.0)
                .gap(3.0)
                .radius(6.0)
                .fill(theme.c(theme.card, 1.0))
                .border(1.0, theme.c(theme.border, 1.0))
                .on_press(move |s: &mut FolioApp| s.toggle_commitment_done(idx))
                .child(
                    text(c.owner.clone())
                        .w_full()
                        .wrap()
                        .font(TextStyle::new(10.0, 700.0))
                        .color(theme.c(accent, 1.0)),
                )
                .child(
                    text(format!(
                        "{} {}",
                        if c.done { "✓" } else { "○" },
                        c.task
                    ))
                    .w_full()
                    .wrap()
                    .font(TextStyle::new(10.5, 540.0))
                    .color(theme.c(theme.ink, 1.0)),
                )
                .child(
                    text(format!("Due: {}", c.due))
                        .font(TextStyle::new(9.5, 580.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        );
    }

    let mut container = col()
        .w_full()
        .gap(10.0)
        .child(toolbar)
        .child(
            row()
                .w_full()
                .gap(8.0)
                .items_center()
                .justify_between()
                .child(
                    col()
                        .grow(1.0)
                        .min_w(0.0)
                        .gap(2.0)
                        .child(
                            text(active_mail.subject.clone())
                                .w_full()
                                .wrap()
                                .font(TextStyle::new(15.5, 720.0))
                                .color(theme.c(theme.ink, 1.0)),
                        )
                        .child(
                            text(format!(
                                "From: {} ({}) · {}",
                                active_mail.sender, active_mail.role, active_mail.time
                            ))
                            .font(TextStyle::new(10.5, 520.0))
                            .color(theme.c(theme.muted, 1.0)),
                        ),
                )
                .child(
                    el().px(7.0)
                        .py(3.0)
                        .radius(4.0)
                        .fill(theme.c(active_mail.tag_hex, 0.14))
                        .child(
                            text(active_mail.priority_tag.clone())
                                .font(TextStyle::new(9.0, 720.0))
                                .color(theme.c(active_mail.tag_hex, 1.0)),
                        ),
                ),
        );

    if let Some(tip) = app.exchange_mail_tips.first()
        && let Some(banner) = mail_tip_banner(tip, &theme.exchange_ui_theme())
    {
        container = container.child(banner);
    }

    container = container
        .child(crystallizer_row)
        .child(hairline(theme.c(theme.border, 1.0)))
        .child(body_col)
        .child(shadow_card)
        .child(reply_box);

    if let Some(notice) = &app.mail_sent_notice {
        container = container.child(
            el().w_full()
                .px(9.0)
                .py(5.0)
                .radius(4.0)
                .fill(theme.c(theme.positive, 0.12))
                .border(1.0, theme.c(theme.positive, 0.4))
                .child(
                    text(format!("✓ {notice}"))
                        .font(TextStyle::new(10.5, 620.0))
                        .color(theme.c(theme.positive, 1.0)),
                ),
        );
    }

    container.child(
        col()
            .w_full()
            .gap(5.0)
            .child(
                text("COMMITMENTS LEDGER")
                    .font(TextStyle::new(9.5, 700.0))
                    .color(theme.c(theme.muted, 1.0)),
            )
            .child(ledger_items),
    )
}

fn toolbar_btn(
    label: &'static str,
    accent: u32,
    theme: &FolioTheme,
    on_press: fn(&mut FolioApp),
) -> El {
    el().role("button")
        .label(label)
        .focusable(true)
        .cursor(Cursor::Pointer)
        .px(8.0)
        .py(3.5)
        .radius(4.0)
        .fill(theme.c(accent, 0.11))
        .border(1.0, theme.c(accent, 0.25))
        .on_press(on_press)
        .child(
            text(label)
                .font(TextStyle::new(10.0, 620.0))
                .color(theme.c(accent, 1.0)),
        )
}

fn calendar_view(app: &FolioApp, theme: &FolioTheme, rev: &str, margin: &str) -> El {
    let mut pane = col().w_full().gap(10.0).child(
        text(if app.exchange_connected && !app.exchange_events.is_empty() {
            "EXCHANGE CALENDAR (LIVE M365 GRAPH / EWS)"
        } else {
            "BOARD & FY27 OPERATING CALENDAR"
        })
        .font(TextStyle::new(15.0, 720.0))
        .color(theme.c(theme.ink, 1.0)),
    );
    if app.exchange_connected && !app.exchange_events.is_empty() {
        for ev in &app.exchange_events {
            let sub = if ev.location.is_empty() {
                ev.organizer.clone()
            } else {
                format!("{} · {}", ev.location, ev.organizer)
            };
            pane = pane.child(
                col()
                    .w_full()
                    .padding(10.0)
                    .gap(4.0)
                    .radius(6.0)
                    .fill(theme.c(theme.card, 1.0))
                    .border(1.0, theme.c(theme.border, 1.0))
                    .child(
                        row()
                            .w_full()
                            .justify_between()
                            .child(
                                text(ev.subject.clone())
                                    .font(TextStyle::new(12.0, 680.0))
                                    .color(theme.c(theme.outlook_accent, 1.0)),
                            )
                            .child(
                                text(if ev.is_online_meeting {
                                    "Teams Meeting"
                                } else {
                                    "In Person"
                                })
                                .font(TextStyle::new(9.5, 620.0))
                                .color(theme.c(theme.muted, 1.0)),
                            ),
                    )
                    .child(
                        text(format!("{} → {} · {sub}", ev.start, ev.end))
                            .font(TextStyle::new(10.5, 520.0))
                            .color(theme.c(theme.muted, 1.0)),
                    ),
            );
        }
    } else {
        pane = pane
            .child(
                col()
                    .w_full()
                    .padding(10.0)
                    .gap(4.0)
                    .radius(6.0)
                    .fill(theme.c(theme.card, 1.0))
                    .border(1.0, theme.c(theme.border, 1.0))
                    .child(
                        text("Today 4:00 PM · CFO Margin Bridge Review")
                            .font(TextStyle::new(12.0, 680.0))
                            .color(theme.c(theme.outlook_accent, 1.0)),
                    )
                    .child(
                        text(format!(
                            "Auto-linked packet: Sheet1 ({rev} / {margin}) + Word §2 Mitigation Fork"
                        ))
                        .font(TextStyle::new(10.5, 520.0))
                        .color(theme.c(theme.muted, 1.0)),
                    ),
            )
            .child(
                col()
                    .w_full()
                    .padding(10.0)
                    .gap(4.0)
                    .radius(6.0)
                    .fill(theme.c(theme.card, 1.0))
                    .border(1.0, theme.c(theme.border, 1.0))
                    .child(
                        text("Tomorrow 9:00 AM · Board Audit Committee Pre-Read Lock")
                            .font(TextStyle::new(12.0, 680.0))
                            .color(theme.c(theme.ink, 1.0)),
                    )
                    .child(
                        text("Requirement: Confirm P05 = 34.2% clears 34.0% debt covenant.")
                            .font(TextStyle::new(10.5, 520.0))
                            .color(theme.c(theme.muted, 1.0)),
                    ),
            );
    }
    pane
}

fn people_view(app: &FolioApp, theme: &FolioTheme) -> El {
    let mut pane = col().w_full().gap(10.0).child(
        text(if app.exchange_connected && !app.exchange_contacts.is_empty() {
            "EXCHANGE DIRECTORY (LIVE GRAPH CONTACTS)"
        } else {
            "CORPORATE DIRECTORY (EXCHANGE GRAPH)"
        })
        .font(TextStyle::new(15.0, 720.0))
        .color(theme.c(theme.ink, 1.0)),
    );

    let list: Vec<(String, String, String)> =
        if app.exchange_connected && !app.exchange_contacts.is_empty() {
            app.exchange_contacts
                .iter()
                .map(|c| {
                    (
                        c.display_name.clone(),
                        if c.job_title.is_empty() {
                            c.department.clone()
                        } else {
                            c.job_title.clone()
                        },
                        c.email.clone(),
                    )
                })
                .collect()
        } else {
            vec![
                (
                    "Elena Rostova".into(),
                    "Chief Financial Officer".into(),
                    "elena@corp-enterprise.com".into(),
                ),
                (
                    "Marcus Chen".into(),
                    "VP Supply Chain".into(),
                    "marcus.chen@corp-enterprise.com".into(),
                ),
                (
                    "Priya Nair".into(),
                    "Deputy General Counsel".into(),
                    "priya.nair@corp-enterprise.com".into(),
                ),
            ]
        };

    for (name, role, email) in list {
        let e_clone = email.clone();
        let n_clone = name.clone();
        pane = pane.child(
            row()
                .w_full()
                .padding(10.0)
                .items_center()
                .justify_between()
                .radius(6.0)
                .fill(theme.c(theme.card, 1.0))
                .border(1.0, theme.c(theme.border, 1.0))
                .child(
                    col()
                        .gap(2.0)
                        .child(
                            text(if role.is_empty() {
                                name.clone()
                            } else {
                                format!("{name} · {role}")
                            })
                            .font(TextStyle::new(12.0, 660.0))
                            .color(theme.c(theme.ink, 1.0)),
                        )
                        .child(
                            text(email)
                                .font(TextStyle::new(10.5, 500.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                )
                .child(
                    el().cursor(Cursor::Pointer)
                        .px(8.0)
                        .py(4.0)
                        .radius(4.0)
                        .fill(theme.c(theme.outlook_accent, 0.14))
                        .on_press(move |s: &mut FolioApp| s.start_compose_to(&e_clone, &n_clone))
                        .child(
                            text("New Email")
                                .font(TextStyle::new(10.5, 640.0))
                                .color(theme.c(theme.outlook_accent, 1.0)),
                        ),
                ),
        );
    }
    pane
}

fn tasks_view(app: &FolioApp, theme: &FolioTheme) -> El {
    let mut pane = col().w_full().gap(10.0).child(
        text("COMMITMENTS LEDGER (CLICK TO COMPLETE)")
            .font(TextStyle::new(15.0, 720.0))
            .color(theme.c(theme.ink, 1.0)),
    );
    for (idx, c) in app.commitments.iter().enumerate() {
        let accent = if c.done {
            theme.positive
        } else {
            theme.outlook_accent
        };
        pane = pane.child(
            row()
                .key(format!("outlook-ledger-row-{idx}"))
                .role("button")
                .label(c.task.clone())
                .focusable(true)
                .cursor(Cursor::Pointer)
                .w_full()
                .padding(10.0)
                .items_center()
                .justify_between()
                .radius(6.0)
                .fill(theme.c(theme.card, 1.0))
                .border(1.0, theme.c(accent, 0.35))
                .on_press(move |s: &mut FolioApp| s.toggle_commitment_done(idx))
                .child(
                    col()
                        .gap(2.0)
                        .child(
                            text(format!(
                                "{}  {}",
                                if c.done { "[✓]" } else { "[ ]" },
                                c.task
                            ))
                            .font(TextStyle::new(12.0, 640.0))
                            .color(theme.c(theme.ink, 1.0)),
                        )
                        .child(
                            text(format!("{} · Due {}", c.owner, c.due))
                                .font(TextStyle::new(10.0, 520.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                ),
        );
    }
    pane
}
