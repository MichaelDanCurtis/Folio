use std::rc::Rc;

use rune::{El, ScrollPos};

use crate::state::FolioApp;
use crate::theme::FolioTheme;

pub fn view(app: &FolioApp, theme: &FolioTheme) -> El {
    let stage_theme = theme.stage_theme();
    let tracker = app.stage_scroll.clone();
    let obs: Rc<dyn Fn(ScrollPos)> = Rc::new(move |pos| tracker.set(pos));
    let el = rune_stage::view_with_scroll_observer(
        &app.stage,
        &stage_theme,
        Some(obs),
        |s: &mut FolioApp, slide_id| {
            s.stage.jump_to(&slide_id);
        },
        |s: &mut FolioApp| {
            s.stage.present_mode = !s.stage.present_mode;
        },
    );
    crate::attach_wheel_zoom_and_alt_x(el, "stage-scroll-viewport", app.stage_scroll.clone())
}
