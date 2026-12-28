"""Read back the Harbor report after a UK spelling correction, Undo, Redo and Save."""

import argparse
import hashlib
import json
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from docx import Document
from openpyxl import load_workbook


def check(condition, description):
    if not condition:
        raise ValueError(description)


def main(directory):
    before = json.loads((directory / "Original.folio").read_text())
    after = json.loads((directory / "Corrected.folio").read_text())
    change = before["document"]["content"][4]["content"][0]
    check(change["text"] == "Prices include labor and materials.", "Original spelling")
    change["text"] = "Prices include labour and materials."
    check(after["revision"] == 3, "Only correction, Undo and Redo can change the revision")
    check(before["document"] == after["document"], "Only the spelling correction can change the text")
    check(before["sheets"] == after["sheets"], "Workbook unchanged")

    path = directory / "Harbor report.docx"
    doc = Document(path)
    paragraphs = [p.text for p in doc.paragraphs]
    check(paragraphs == [
        "Harbor report", "Please review the budget for the new pier.",
        "The team has finished the survey.", "Expenses", change["text"],
        "Next steps", "Meet the team\non Friday.",
    ], "Headings, paragraphs, correction and manual break")
    check([p.text for p in doc.paragraphs if p.paragraph_format.page_break_before]
          == ["Expenses", "Next steps"], "Page break locations")
    heading = Document(directory / "Corrected heading.docx")
    check([p.text for p in heading.paragraphs] == ["Harbour report", *paragraphs[1:]],
          "One further heading correction after restart")
    check(len(doc.tables) == 1, "One table")
    cells = [cell.text for row in doc.tables[0].rows for cell in row.cells]
    check(cells == ["Item", "Cost", "Deck", "450", "Rail", "150"], "Budget cells")
    with ZipFile(path) as archive:
        w = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
        body = ET.fromstring(archive.read("word/document.xml"))
        notes = ET.fromstring(archive.read("word/footnotes.xml"))
        refs = [n.attrib[w+"id"] for n in body.iter(w+"footnoteReference")]
        check(len(refs) == 1, "One note reference")
        note = next(n for n in notes.iter(w+"footnote") if n.attrib[w+"id"] == refs[0])
        check("".join(note.itertext()).strip() == "Meet at noon.", "Referenced note text")
    words = sum(len(text.split()) for text in paragraphs + cells)
    check(words == 35, "Word count includes table")
    workbook = directory / "Harbor report.xlsx"
    formula, cached = [load_workbook(workbook, data_only=flag)["Budget"]["A4"].value
                       for flag in (False, True)]
    check(formula == "=SUM(A2:A3)" and cached == 600, "Budget total")
    return {
        "bodyWords": words, "bodyAndFootnoteWords": words + len("".join(note.itertext()).split()),
        "paragraphs": len(paragraphs) + len(cells),
        "pageBreaksBefore": ["Expenses", "Next steps"],
        "revision": after["revision"], "formula": formula, "cached": cached,
        "sha256": {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                   for p in (path, workbook, directory / "Corrected heading.docx")},
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    print(json.dumps(main(parser.parse_args().directory), indent=2))
