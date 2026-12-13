#![forbid(unsafe_code)]

pub mod draw_view;
pub mod left_rail;
pub mod outlook_view;
pub mod pptx_export;
pub mod sheet_view;
pub mod stage_view;
pub mod state;
pub mod theme;
pub mod write_view;

use std::path::Path;

use rune::render::{Gpu, OFFSCREEN_FORMAT, Offscreen, Renderer, write_png};
use rune::{
    Cursor, Cx, El, Env, MagnifyEvent, Runtime, ScrollPos, TextStyle, Tx, Waker, WheelEvent, col,
    el, hairline, row, spacer, text,
};
use rune_accordion::{RailSide, pullout_handle};

use state::{FolioApp, Pillar, ScrollTracker};
use theme::FolioTheme;

/// Registers the Rune UI event-loop waker with OmniMail's background Exchange worker.
pub fn setup(app: &mut FolioApp, waker: Waker) {
    app.mail_worker.set_waker(std::sync::Arc::new(move || {
        waker();
    }));
}

/// Drains non-blocking background M365 Graph / Exchange EWS events at the start of each frame.
pub fn poll(app: &mut FolioApp, _t: f64, _tx: &mut Tx) -> bool {
    app.poll_exchange_events()
}

/// Attaches mouse-wheel / trackpad zoom (`Ctrl`/`Cmd` + wheel, pinch `on_magnify`) and
/// `Option`/`Alt` + vertical wheel horizontal panning onto any container wrapping a keyed
/// `.scroll_xy()` viewport (while letting native second scroll wheels `dx != 0.0`,
/// `Shift + wheel`, and plain vertical wheels flow through `.scroll_xy()`).
pub(crate) fn attach_wheel_zoom_and_alt_x(
    target: El,
    viewport_key: &'static str,
    tracker: ScrollTracker,
) -> El {
    target
        .on_magnify(|s: &mut FolioApp, ev: MagnifyEvent, _tx: &mut Tx| {
            if ev.delta.abs() > 1e-4 {
                s.apply_magnify_zoom(ev.delta);
            }
            true
        })
        .on_wheel(move |s: &mut FolioApp, ev: WheelEvent, tx: &mut Tx| {
            if ev.mods.ctrl || ev.mods.cmd {
                if ev.dy.abs() > 1e-4 {
                    s.apply_wheel_zoom(ev.dy);
                }
                return true;
            }
            if ev.mods.alt && ev.dx == 0.0 && ev.dy != 0.0 {
                let pos = tracker.get();
                if pos.max[0] > 0.0 {
                    let next_x = (pos.offset[0] - ev.dy).clamp(0.0, pos.max[0]);
                    let mut next_pos = pos;
                    next_pos.offset[0] = next_x;
                    tracker.set(next_pos);
                    tx.scroll_to_x(viewport_key, next_x);
                }
                tx.live_only();
                return true;
            }
            false
        })
}

/// Attaches `.on_scroll_offset` tracking plus mouse-wheel / trackpad zoom and `Option`/`Alt`
/// horizontal scrolling directly onto a `.scroll_xy()` viewport element.
pub(crate) fn attach_viewport_scroll_zoom(
    target: El,
    viewport_key: &'static str,
    tracker: ScrollTracker,
) -> El {
    let obs_tracker = tracker.clone();
    attach_wheel_zoom_and_alt_x(
        target.on_scroll_offset(move |pos: ScrollPos| obs_tracker.set(pos)),
        viewport_key,
        tracker,
    )
}

pub fn view(app: &FolioApp, cx: &mut Cx<FolioApp>) -> El {
    let tokens = app.active_theme_tokens();
    let theme = FolioTheme::from_tokens(&tokens);
    let ribbon_theme = theme.ribbon_theme();
    let mut ribbon_model = app.ribbon_model();
    let insets = cx.chrome_insets();
    ribbon_model.leading_inset = if insets.leading > 0.0 {
        insets.leading + 8.0
    } else {
        0.0
    };
    ribbon_model.trailing_inset = if insets.trailing > 0.0 {
        insets.trailing + 8.0
    } else {
        0.0
    };

    let ribbon_el = rune_ribbon::view(
        &ribbon_model,
        &ribbon_theme,
        |s: &mut FolioApp, mode_id| s.switch_pillar(Pillar::from_id(&mode_id)),
        |s: &mut FolioApp, tab_id| s.active_tab_id = tab_id,
        |s: &mut FolioApp, cmd_id| s.handle_command(&cmd_id),
        |s: &mut FolioApp| s.theme_studio_open = !s.theme_studio_open,
        |s: &mut FolioApp| {
            s.ember_open = !s.ember_open;
            s.sync_cross_pillar_views();
        },
        |s: &mut FolioApp| {
            s.ember_open = !s.ember_open;
            s.sync_cross_pillar_views();
        },
    );

    let main_pane = match app.pillar {
        Pillar::Write => write_view::view(app, &theme),
        Pillar::Sheet => sheet_view::view(app, &theme),
        Pillar::Stage => stage_view::view(app, &theme),
        Pillar::Dispatch => outlook_view::view(app, &theme),
        Pillar::Draw => draw_view::view(app, &theme),
    };

    let acc_theme = theme.accordion_theme();
    let mode_accent = match app.pillar {
        Pillar::Write => theme.write_accent,
        Pillar::Sheet => theme.sheet_accent,
        Pillar::Stage => theme.stage_accent,
        Pillar::Dispatch => theme.outlook_accent,
        Pillar::Draw => theme.draw_accent,
    };
    let show_left = app.left_rail_open && !app.word_read_mode && !app.stage.present_mode;
    let right_open = app.ember_open
        || (app.right_rail_open
            && !app.word_read_mode
            && !app.stage.present_mode
            && app.pillar != Pillar::Dispatch);

    let mut content_row = row().w_full().grow(1.0).min_h(0.0);
    if show_left {
        content_row = content_row.child(left_rail::view(app, &theme));
    }
    if !app.word_read_mode && !app.stage.present_mode {
        content_row = content_row.child(pullout_handle(
            "left-rail-pullout",
            RailSide::Left,
            show_left,
            "Toggle Files & Navigation Rail",
            mode_accent,
            &acc_theme,
            |s: &mut FolioApp| s.left_rail_open = !s.left_rail_open,
        ));
    }
    let center_pane = col()
        .grow(1.0)
        .min_w(0.0)
        .h_full()
        .min_h(0.0)
        .on_magnify(|s: &mut FolioApp, ev: MagnifyEvent, _tx: &mut Tx| {
            if ev.delta.abs() > 1e-4 {
                s.apply_magnify_zoom(ev.delta);
            }
            true
        })
        .on_wheel(|s: &mut FolioApp, ev: WheelEvent, _tx: &mut Tx| {
            if ev.mods.ctrl || ev.mods.cmd {
                if ev.dy.abs() > 1e-4 {
                    s.apply_wheel_zoom(ev.dy);
                }
                return true;
            }
            false
        })
        .child(main_pane);
    content_row = content_row.child(center_pane);

    if !app.word_read_mode && !app.stage.present_mode {
        content_row = content_row.child(pullout_handle(
            "right-rail-pullout",
            RailSide::Right,
            right_open,
            "Toggle AI & Inspector Rail",
            mode_accent,
            &acc_theme,
            |s: &mut FolioApp| s.toggle_right_rail(),
        ));
    }

    if app.ember_open {
        let ember_theme = theme.ember_theme();
        content_row = content_row.child(rune_ember_drawer::view(
            &app.ember,
            Some(&app.ember_prompt_edit),
            &ember_theme,
            |s: &mut FolioApp| {
                s.ember_open = false;
                s.sync_cross_pillar_views();
            },
            |s: &mut FolioApp, action_id| s.handle_ember_action(&action_id),
            |s: &mut FolioApp| &mut s.ember_prompt_edit,
            |s: &mut FolioApp| s.submit_ember_prompt(),
            |s: &mut FolioApp| s.dispatch_ember_swarm(),
            |s: &mut FolioApp, sec| s.toggle_ember_section(sec),
        ));
    } else if app.pillar == Pillar::Write
        && app.right_rail_open
        && app.show_dialectic_margin
        && !app.word_read_mode
    {
        content_row = content_row.child(write_view::right_rail_view(app, &theme));
    }

    let word_count = app.doc_body.text.split_whitespace().count();
    let slide_idx = app.stage.active_index() + 1;
    let slide_total = app.stage.slides.len();
    let stale_links = app.diagram.stale_count();
    let tracked_links = app.diagram.nodes.len();

    let status_left = match app.pillar {
        Pillar::Write => format!(
            "OmniWrite · Page 1 of 4   |   {word_count} words   |   Harper ✓   |   Track Changes: On"
        ),
        Pillar::Sheet => format!(
            "OmniSheet · {} · {}   |   IronCalc Active   |   Calculate",
            app.worksheet_names
                .get(app.active_sheet_tab)
                .map_or("Sheet1", String::as_str),
            app.sheet.selected_address()
        ),
        Pillar::Stage => {
            format!("OmniShow · Slide {slide_idx} of {slide_total}   |   Live OmniSheet Bindings")
        }
        Pillar::Dispatch => {
            if app.exchange_connected {
                format!(
                    "OmniMail · {} ({})   |   {}",
                    app.exchange_config.email,
                    app.exchange_config.protocol.short_badge(),
                    app.exchange_last_sync
                        .as_deref()
                        .unwrap_or("Exchange Live Sync Active")
                )
            } else {
                "OmniMail · Exchange / M365 Graph Compatible   |   Offline Demo Mailbox".into()
            }
        }
        Pillar::Draw => format!(
            "OmniDraw Sidecar: Ready (Isolated GPL-3.0)   |   Live Code Links: {tracked_links} tracked ({stale_links} stale)"
        ),
    };

    let mut status_right_row = row().gap(8.0).items_center();
    match app.pillar {
        Pillar::Write => {
            status_right_row = status_right_row
                .child(
                    el().cursor(Cursor::Pointer)
                        .on_press(|s: &mut FolioApp| s.handle_command("view-read"))
                        .child(
                            text("Read")
                                .font(TextStyle::new(9.5, 520.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                )
                .child(
                    el().cursor(Cursor::Pointer)
                        .on_press(|s: &mut FolioApp| s.handle_command("view-print"))
                        .child(
                            text("Print Layout")
                                .font(TextStyle::new(9.5, 520.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                );
        }
        Pillar::Sheet => {
            status_right_row = status_right_row
                .child(
                    el().cursor(Cursor::Pointer)
                        .on_press(|s: &mut FolioApp| s.handle_command("mode-flat"))
                        .child(
                            text("Flat")
                                .font(TextStyle::new(9.5, 520.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                )
                .child(
                    el().cursor(Cursor::Pointer)
                        .on_press(|s: &mut FolioApp| s.handle_command("mode-onion"))
                        .child(
                            text("Onion-Skin")
                                .font(TextStyle::new(9.5, 520.0))
                                .color(theme.c(theme.muted, 1.0)),
                        ),
                );
        }
        Pillar::Stage => {
            status_right_row = status_right_row.child(
                el().cursor(Cursor::Pointer)
                    .on_press(|s: &mut FolioApp| s.handle_command("present"))
                    .child(
                        text("Present")
                            .font(TextStyle::new(9.5, 520.0))
                            .color(theme.c(theme.muted, 1.0)),
                    ),
            );
        }
        Pillar::Dispatch => {
            status_right_row = status_right_row.child(
                el().cursor(Cursor::Pointer)
                    .on_press(|s: &mut FolioApp| s.handle_command("fix-contradiction"))
                    .child(
                        text("Shadow MailTip Active")
                            .font(TextStyle::new(9.5, 520.0))
                            .color(theme.c(theme.muted, 1.0)),
                    ),
            );
        }
        Pillar::Draw => {
            status_right_row = status_right_row.child(
                el().cursor(Cursor::Pointer)
                    .on_press(|s: &mut FolioApp| s.handle_command("vsdx"))
                    .child(
                        text(".drawio / .svg")
                            .font(TextStyle::new(9.5, 520.0))
                            .color(theme.c(theme.muted, 1.0)),
                    ),
            );
        }
    }
    status_right_row = status_right_row
        .child(
            el().cursor(Cursor::Pointer)
                .px(3.0)
                .on_press(|s: &mut FolioApp| s.adjust_zoom(-10))
                .child(
                    text("−")
                        .font(TextStyle::new(10.0, 620.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        )
        .child(
            el().cursor(Cursor::Pointer)
                .px(3.0)
                .on_press(|s: &mut FolioApp| s.set_zoom_f32(100.0))
                .child(
                    text(format!("{}%", app.zoom_pct))
                        .font(TextStyle::new(9.5, 560.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        )
        .child(
            el().cursor(Cursor::Pointer)
                .px(3.0)
                .on_press(|s: &mut FolioApp| s.adjust_zoom(10))
                .child(
                    text("+")
                        .font(TextStyle::new(10.0, 620.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        );

    let status_bar = row()
        .key("folio-status-bar")
        .w_full()
        .px(12.0)
        .py(3.5)
        .gap(10.0)
        .items_center()
        .fill(theme.c(theme.panel, 1.0))
        .child(
            text(status_left)
                .font(TextStyle::new(9.5, 540.0))
                .color(theme.c(theme.muted, 1.0)),
        )
        .child(
            text(format!("·   {}", app.status_toast))
                .font(TextStyle::new(9.5, 500.0))
                .color(theme.c(theme.ink, 0.85)),
        )
        .child(spacer())
        .child(status_right_row);

    let mut root = col()
        .key("folio-rune-root")
        .w_full()
        .h_full()
        .fill(theme.c(theme.bg, 1.0))
        .child(ribbon_el)
        .child(content_row)
        .child(hairline(theme.c(theme.border, 1.0)))
        .child(status_bar);

    if app.theme_studio_open {
        let panel = rune_theme::theme_studio_panel(
            &app.theme_registry,
            mode_accent,
            |s: &mut FolioApp, id| s.select_theme(&id),
            |s: &mut FolioApp| s.toggle_keep_paper_light(),
            |s: &mut FolioApp, acc| s.set_accent_override(acc),
            |s: &mut FolioApp| s.cycle_theme(),
            |s: &mut FolioApp| {
                let _ = s.export_active_theme_json();
            },
            |s: &mut FolioApp| s.theme_studio_open = false,
        )
        .pin(None, Some(40.0), Some(12.0), None);
        root = root.child(panel);
    }

    root
}

/// Renders the specified pillar (with optional Ember drawer) headlessly at `1440x900` @ 2x scale.
pub fn render_pillar_snapshot_with_ember(
    pillar: Pillar,
    ember_open: bool,
    out_path: &Path,
) -> Vec<u8> {
    render_pillar_snapshot_with_theme(pillar, ember_open, None, false, false, out_path)
}

/// Renders the specified pillar with explicit theme preset / Theme Studio / White Paper options.
pub fn render_pillar_snapshot_with_theme(
    pillar: Pillar,
    ember_open: bool,
    theme_id: Option<&str>,
    theme_studio_open: bool,
    keep_paper_light: bool,
    out_path: &Path,
) -> Vec<u8> {
    let mut app = FolioApp::new();
    app.switch_pillar(pillar);
    app.ember_open = ember_open;
    if let Some(id) = theme_id {
        app.select_theme(id);
    }
    if keep_paper_light {
        app.theme_registry.keep_paper_light = true;
    }
    app.theme_studio_open = theme_studio_open;
    app.sync_cross_pillar_views();

    let w = 1440.0;
    let h = 900.0;
    let scale = 2.0;
    let mut rt = Runtime::new(app, view, (w, h), Env::new(false, scale));
    rt.frame(0.0);
    rt.frame(1.0 / 60.0);

    let gpu = Gpu::headless();
    let (pw, ph) = ((w * scale) as u32, (h * scale) as u32);
    let mut renderer = Renderer::new(&gpu.device, OFFSCREEN_FORMAT);
    let target = Offscreen::new(&gpu.device, pw, ph);
    renderer.render_runtime_to_offscreen(&gpu.device, &gpu.queue, &target, &mut rt);
    let rgba = target.read(&gpu.device);
    if let Some(parent) = out_path.parent() {
        std::fs::create_dir_all(parent).expect("create snapshot parent");
    }
    write_png(out_path, pw, ph, &rgba).expect("write png snapshot");
    rgba
}
