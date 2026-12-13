use std::rc::Rc;

use rune::{El, ScrollPos};

use crate::state::{FolioApp, Pillar};
use crate::theme::FolioTheme;

pub fn view(app: &FolioApp, theme: &FolioTheme) -> El {
    let diag_theme = theme.diagram_theme();
    let tracker = app.draw_scroll.clone();
    let obs: Rc<dyn Fn(ScrollPos)> = Rc::new(move |pos| tracker.set(pos));
    let el = rune_diagram::view_with_scroll_observer(
        &app.diagram,
        &diag_theme,
        Some(obs),
        |s: &mut FolioApp, id| s.diagram.select(&id),
        |s: &mut FolioApp, layer| s.diagram.active_layer_filter = layer,
        |s: &mut FolioApp| s.handle_ember_action("reconcile_erd"),
        |s: &mut FolioApp| s.embed_diagram_in_write(),
        |s: &mut FolioApp| s.export_erd_to_sheet(),
        |s: &mut FolioApp| {
            s.switch_pillar(Pillar::Stage);
            s.stage.jump_to("S3");
            s.status_toast = "Pushed live OmniDraw architecture diagram to OmniShow S3".into();
        },
        |s: &mut FolioApp, stencil| s.add_diagram_stencil(&stencil),
    );
    crate::attach_wheel_zoom_and_alt_x(el, "draw-scroll-viewport", app.draw_scroll.clone())
}
