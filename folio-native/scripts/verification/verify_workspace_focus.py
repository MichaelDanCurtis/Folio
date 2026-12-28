"""Check the accessibility snapshots from the Navigation check Mac run."""

import argparse
import json
from pathlib import Path


def require(value, message):
    if not value:
        raise ValueError(message)


def check(folder):
    shots = [
        "bold", "count", "modal", "assistant", "selected", "range", "menu",
        "maximum", "formulas", "entry", "after-edit", "rows", "restored",
        "quit", "guide", "retry",
    ]
    for name in shots:
        with (folder / f"{name}.png").open("rb") as src:
            require(src.read(8) == b"\x89PNG\r\n\x1a\n", f"Missing {name} screenshot")
    commands = {}

    def snapshot(name, *parts):
        contents = (folder / f"{name}.ax").read_text()
        for part in parts:
            require(part in contents, f"{name} is missing {part!r}")
        return contents

    for name in ("bold", "selected", "formulas", "after-edit", "restored"):
        lines = snapshot(name, "AXSlider | Zoom 100%", "Keyboard shortcuts (F1)").splitlines()
        # The final three window controls are owned by AppKit. Ignore them
        # only when the center entry actually carries AXZoomWindow.
        require("AXZoomWindow" in lines[-2], f"{name} missing window buttons")
        buttons = [line for line in lines[:-3] if line.startswith("AXButton | ")]
        require(buttons, f"{name} has no commands")
        for line in buttons:
            fields = line.split(" | ")
            require(len(fields) >= 3 and fields[1].strip() and fields[1] != "AXPress",
                    f"{name} contains an unnamed control")
        commands[name] = len(buttons)
    snapshot("bold", "AXButton | Bold |", "AXButton | Format Painter |",
             "AXButton | Font size |", "1 of 35 words", "Revision 0")
    snapshot("selected", "AXButton | Format Painter |",
             "Budget worksheet, selection A2:A3, 2 rows by 1 column, active A2, 450",
             "Average: 300    Count: 2    Sum: 600", "Revision 2")
    snapshot("range", "selection A2:A4, 3 rows by 1 column, active A2, 450")
    snapshot("menu", "Paste special", "New comment", "Formula inspector")
    snapshot("maximum", "Numerical Count", "Minimum", "Maximum", "Sum")
    snapshot("formulas", "Formula inspector", "Max: 600", "Sum: 1,200")
    snapshot("entry", "current | AXTextArea | =SUM(A2:A3) | focus", "Revision 2")
    snapshot("after-edit", "selection A4, 625", "A4 cell 625", "Revision 3")
    snapshot("rows", "Insert row above", "Delete row", "Hide row")
    snapshot("restored", "selection A4:XFD4", "A4 cell 600", "Revision 4")
    for name in ("quit", "retry"):
        snapshot(name, "Save changes to your files?", "Cancel", "Don’t Save")
    snapshot("guide", "Keyboard shortcuts", "Shift+F10", "Ctrl+Shift+F6")
    events = (folder / "announcements.log").read_text().splitlines()
    expected = [
        "A3, 150", "A4, 600", "A3:A4, 2 rows by 1 column, active A3, 150",
        "A2:A4, 3 rows by 1 column, active A2, 450",
        "A2:A4, 3 rows by 1 column, active A2, 450",
    ]
    require(events[1:-1] == [
        f"AXAnnouncementRequested Budget worksheet, selection {selection}"
        for selection in expected
    ] and events[-1] == "Verified five Mac selection announcements", "Unexpected AX events")
    return {
        "screenshots": len(shots),
        "named_buttons_by_snapshot": commands,
        "selection_announcements": len(expected),
        "formula_edited": 625,
        "formula_undone": 600,
        "voiceover_listening_test": False,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(check(parser.parse_args().folder), indent=2))
