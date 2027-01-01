"""Read the saved draft corrections using python-docx, outside Folio."""

import argparse
import json
from pathlib import Path
from zipfile import ZipFile

from docx import Document


FIXTURES = Path(__file__).resolve().parents[2] / "test" / "fixtures"
CORRECTED = "😀 We received a letter."


def require(value, description):
    if not value:
        raise ValueError(description)


def verify_text(paragraph, location):
    require(paragraph.text == CORRECTED, f"Wrong text in {location}")
    bold = "".join(run.text for run in paragraph.runs if run.bold)
    require("received" in bold, f"Missing bold correction in {location}")


def compare_parts(original, edited, allowed):
    with ZipFile(original) as before, ZipFile(edited) as after:
        require(after.testzip() is None, "Damaged ZIP member")
        a, b = set(before.namelist()), set(after.namelist())
        require(len(b) == len(after.namelist()), "Duplicate ZIP member")
        changed = (a ^ b) | {n for n in a & b if before.read(n) != after.read(n)}
        require(changed <= allowed, f"Unrelated parts changed in {edited.name}")
        return sorted(changed)


def verify_table(folder, name, source):
    original, edited = FIXTURES / source, folder / f"{name}.docx"
    changed = compare_parts(original, edited, {"word/document.xml"})
    before, after = Document(original), Document(edited)
    a, b = before.tables[0], after.tables[0]
    size = len(a.rows), len(a.columns)
    require(size == (len(b.rows), len(b.columns)), "Table dimensions changed")
    require(len(before.tables) == len(after.tables), "Table count changed")
    require([p.text for p in before.paragraphs] == [p.text for p in after.paragraphs],
            "Body text changed")
    for r, row in enumerate(a.rows):
        for c, old in enumerate(row.cells):
            cell = b.cell(r, c)
            if (r, c) == (2, 1):
                require(cell.text == CORRECTED, "Wrong text in corrected table cell")
                verify_text(cell.paragraphs[0], "table")
            else:
                require(cell.text == old.text, f"Changed cell at {r}, {c}")
            require([[x.text for y in t.rows for x in y.cells] for t in cell.tables] ==
                    [[x.text for y in t.rows for x in y.cells] for t in old.tables],
                    "Nested table changed")
    return {"changedParts": changed, "rows": size[0], "columns": size[1]}


def verify_section(folder, kind):
    source, edited = FIXTURES / "headers-sections.docx", folder / f"{kind}.docx"
    allowed = {
        "header": {"word/nested/header.xml", "word/nested/_rels/header.xml.rels"},
        "footer": {"word/footer1.xml", "word/_rels/footer1.xml.rels"},
    }
    changed = compare_parts(source, edited, allowed[kind])
    before, after = Document(source), Document(edited)
    require(len(before.sections) == len(after.sections) == 3, "Section count changed")
    affected = []
    for index, section in enumerate(after.sections):
        prev = before.sections[index]
        for which in ("header", "footer"):
            old, new = getattr(prev, which), getattr(section, which)
            require(old.is_linked_to_previous == new.is_linked_to_previous,
                    f"Changed {which} link in section {index + 1}")
            if which == kind and (kind == "footer" or index < 2):
                verify_text(new.paragraphs[0], kind)
                affected.append(index + 1)
            else:
                require([p.text for p in old.paragraphs] == [p.text for p in new.paragraphs],
                        f"Unrelated {which} changed in section {index + 1}")
    return {"changedParts": changed, "affectedSections": affected}


def verify(folder):
    return {
        "table": verify_table(folder, "table", "word-tables.docx"),
        "clean-table": verify_table(folder, "clean-table", "table-headers.docx"),
        "header": verify_section(folder, "header"),
        "footer": verify_section(folder, "footer"),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(verify(parser.parse_args().folder), indent=2))
