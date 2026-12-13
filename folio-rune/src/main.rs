use std::path::PathBuf;

use folio_rune::state::{FolioApp, Pillar};
use folio_rune::{render_pillar_snapshot_with_ember, view};
use rune::{App, AppSpec};

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() >= 3 && args[1] == "--snap" {
        let dir = PathBuf::from(&args[2]);
        for (pillar, ember, name) in [
            (Pillar::Write, false, "write.png"),
            (Pillar::Write, true, "write_ember.png"),
            (Pillar::Sheet, false, "sheet_onion.png"),
            (Pillar::Stage, false, "stage.png"),
            (Pillar::Dispatch, false, "outlook_stint.png"),
            (Pillar::Draw, false, "draw.png"),
        ] {
            render_pillar_snapshot_with_ember(pillar, ember, &dir.join(name));
            println!("Wrote {}", dir.join(name).display());
        }
        return;
    }

    let mut spec = AppSpec::new(
        "Folio — OmniWrite · OmniSheet · OmniShow · OmniMail · OmniDraw",
        (1440.0, 900.0),
        FolioApp::new,
        view,
    );
    spec.setup = Some(folio_rune::setup);
    spec.poll = Some(folio_rune::poll);
    App::new(spec)
        .titlebar(rune::Titlebar::new(36.0))
        .run();
}
