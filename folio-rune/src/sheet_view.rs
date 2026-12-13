use std::rc::Rc;

use rune::{Cursor, El, ScrollPos, TextStyle, col, el, hairline, row, spacer, text};

use crate::state::FolioApp;
use crate::theme::FolioTheme;

pub fn view(app: &FolioApp, theme: &FolioTheme) -> El {
    let sheet_theme = theme.sheet_theme();
    let tracker = app.sheet_scroll.clone();
    let obs: Rc<dyn Fn(ScrollPos)> = Rc::new(move |pos| tracker.set(pos));
    let grid = rune_sheet_layers::view_with_scroll_observer(
        &app.sheet,
        Some(&app.formula_edit),
        &sheet_theme,
        Some(obs),
        |s: &mut FolioApp, r, c| {
            s.sheet.selected = (r, c);
            s.sync_formula_bar_to_selection();
        },
        |s: &mut FolioApp| &mut s.formula_edit,
        |s: &mut FolioApp| s.commit_formula_bar(),
        |s: &mut FolioApp| s.cancel_formula_bar(),
        |s: &mut FolioApp| s.insert_formula_helper(),
        |s: &mut FolioApp, mode| s.sheet.onion_mode = mode,
        |s: &mut FolioApp, idx| {
            s.sheet.set_active_layer(idx);
            s.sync_formula_bar_to_selection();
            s.sync_cross_pillar_views();
        },
        |s: &mut FolioApp, idx| s.sheet.toggle_layer_visibility(idx),
        |s: &mut FolioApp, idx, opacity| s.sheet.set_layer_opacity(idx, opacity),
        |s: &mut FolioApp, id| s.sheet.toggle_notebook_expand(&id),
        |s: &mut FolioApp, _id| {
            s.sync_cross_pillar_views();
            s.status_toast =
                "Re-ran inline Rust/IronCalc Monte Carlo cell & synced to Word + PowerPoint".into();
        },
        |s: &mut FolioApp| s.fork_ai_scenario_layer(),
    );

    let (_, rev, margin, _) = app.active_layer_metrics();
    let cell_count = app.sheet.active().map_or(0, |l| l.cells.len());

    // Classic Microsoft Excel Bottom Worksheet Tab Bar
    let mut tabs = row()
        .key("excel-bottom-tabs")
        .w_full()
        .px(10.0)
        .py(3.5)
        .gap(4.0)
        .items_center()
        .fill(theme.c(theme.bg, 1.0));

    tabs = tabs
        .child(
            el().role("button")
                .label("Previous worksheet")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(3.0)
                .on_press(|s: &mut FolioApp| {
                    let prev = s.active_sheet_tab.saturating_sub(1);
                    s.switch_sheet_tab(prev);
                })
                .child(
                    text("◀")
                        .font(TextStyle::new(9.5, 600.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        )
        .child(
            el().role("button")
                .label("Next worksheet")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(3.0)
                .on_press(|s: &mut FolioApp| {
                    let next = (s.active_sheet_tab + 1).min(s.worksheet_names.len().saturating_sub(1));
                    s.switch_sheet_tab(next);
                })
                .child(
                    text("▶")
                        .font(TextStyle::new(9.5, 600.0))
                        .color(theme.c(theme.muted, 1.0)),
                ),
        );

    for (idx, name) in app.worksheet_names.iter().enumerate() {
        let active = app.active_sheet_tab == idx;
        tabs = tabs.child(
            el().key(format!("excel-tab-{idx}"))
                .role("tab")
                .label(name.clone())
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(10.0)
                .py(3.0)
                .radius(3.0)
                .fill(if active {
                    theme.c(theme.panel, 1.0)
                } else {
                    theme.c(theme.bg, 1.0)
                })
                .border_sides(
                    if active {
                        [0.0, 0.0, 2.5, 0.0]
                    } else {
                        [0.0, 0.0, 0.0, 0.0]
                    },
                    theme.c(theme.sheet_accent, 1.0),
                )
                .on_press(move |s: &mut FolioApp| s.switch_sheet_tab(idx))
                .child(
                    text(name.clone())
                        .font(TextStyle::new(10.5, if active { 680.0 } else { 520.0 }))
                        .color(if active {
                            theme.c(theme.sheet_accent, 1.0)
                        } else {
                            theme.c(theme.muted, 1.0)
                        }),
                ),
        );
    }

    tabs = tabs
        .child(
            el().key("excel-add-sheet")
                .role("button")
                .label("Add Worksheet")
                .focusable(true)
                .cursor(Cursor::Pointer)
                .px(6.5)
                .py(2.0)
                .radius(99.0)
                .fill(theme.c(theme.panel, 1.0))
                .border(1.0, theme.c(theme.border, 1.0))
                .on_press(|s: &mut FolioApp| s.add_new_worksheet())
                .child(
                    text("+")
                        .font(TextStyle::new(10.5, 650.0))
                        .color(theme.c(theme.ink, 1.0)),
                ),
        )
        .child(spacer())
        .child(
            text(format!(
                "Sum: {rev}   |   Gross Margin: {margin}   |   Cells: {cell_count}"
            ))
            .font(TextStyle::new(10.0, 560.0))
            .color(theme.c(theme.muted, 1.0)),
        );

    let grid_wrap = crate::attach_wheel_zoom_and_alt_x(
        col().w_full().grow(1.0).h_full().min_h(0.0).child(grid),
        "sheet-grid-viewport",
        app.sheet_scroll.clone(),
    );

    col()
        .w_full()
        .grow(1.0)
        .h_full()
        .min_w(0.0)
        .min_h(0.0)
        .child(grid_wrap)
        .child(hairline(theme.c(theme.border, 1.0)))
        .child(tabs)
}
