"""Check the saved Garden report exercise with readers independent of Folio."""

import argparse
import hashlib
import json
from pathlib import Path

from docx import Document
from docx.oxml.ns import qn
from openpyxl import load_workbook


LINK = "https://example.org/survey"
CACHES = {"D2": -37, "D3": -3, "D4": -30, "D5": -70, "D6": -140,
          "B6": 1280, "C6": 1140, "F2": 863}


def check(condition, label):
    if not condition:
        raise ValueError(label)


def verify_document(path, workspace):
    body = ["Garden report", "Budget and forecast", "Materials and labor",
            "Deck costs are ready.", "Read the survey before approval.",
            "Contract value", "Autumn planting list"]
    doc = Document(path)
    nodes = workspace["document"]["content"]
    check([p.text for p in doc.paragraphs] == body, "DOCX body")
    check(["".join(r["text"] for r in p["content"]) for p in nodes[:-1]] == body,
          "workspace body")
    check([link.url for p in doc.paragraphs for link in p.hyperlinks] == [LINK],
          "DOCX hyperlink")
    table = [["Project", "Planned", "Actual"], ["Deck", "450", "413"], ["Rail", "150", "147"]]
    grid, = doc.tables
    check([[c.text for c in row.cells] for row in grid.rows] == table, "DOCX table")
    check([[c["content"][0]["content"][0]["text"] for c in r["content"]]
           for r in nodes[-1]["content"]] == table, "workspace table")

    cyan = {"highlight": {"color": "#00FFFF"}}
    wanted = {
        "Budget": {"textStyle": {"fontFamily": "Georgia", "fontSize": 13.5,
                                 "shading": "#F0AB12"}, "highlight": {"color": "#FFFF00"}},
        "Materials": cyan, "Deck costs": cyan,
        "survey": {**cyan, "italic": None, "link": {"href": LINK}},
        "Autumn": {"textStyle": {"fontSize": 14}},
    }
    actual = {}
    for node in nodes[1:-1]:
        for run in node["content"]:
            if run.get("marks"):
                actual[run["text"]] = {m["type"]: m.get("attrs") for m in run["marks"]}
    check(actual == wanted, "workspace text formats")
    paper = {}
    for paragraph in doc.paragraphs[1:]:
        for item in paragraph.iter_inner_content():
            link = getattr(item, "url", None)
            for run in item.runs if link else [item]:
                style = {}
                marks = {}
                check(not run.bold and run.font.color.rgb is None, "clear formatting")
                if run.italic:
                    marks["italic"] = None
                if link:
                    marks["link"] = {"href": link}
                if run.font.highlight_color is not None:
                    color = {"TURQUOISE": "#00FFFF", "YELLOW": "#FFFF00"}[run.font.highlight_color.name]
                    marks["highlight"] = {"color": color}
                for shading in run._r.xpath("./w:rPr/w:shd"):
                    style["shading"] = "#" + shading.get(qn("w:fill"))
                if run.font.name:
                    style["fontFamily"] = run.font.name
                if run.font.size is not None:
                    style["fontSize"] = run.font.size.pt
                if style:
                    marks["textStyle"] = style
                if marks:
                    paper[run.text] = marks
    check(paper == wanted, "DOCX text formats")
    return {"paragraphs": body, "table": table, "marks": paper}


def verify_book(path, workspace):
    book = load_workbook(path)
    cached = load_workbook(path, data_only=True)
    check(book.sheetnames == ["Budget"], "worksheet names")
    sheet = book.active
    saved, = workspace["sheets"]
    check(saved["name"] == "Budget", "workspace sheet")
    expected = {"A1": "Line", "B1": "Plan", "C1": "Actual", "D1": "Variance",
                "F1": "Cost", "F2": "=B2+C2", "F3": 500,
                "A6": "Total", "B6": "=SUM(B2:B5)", "C6": "=SUM(C2:C5)", "D6": "=C6-B6",
                "A8": "Contingency", "B8": 250, "C8": 60, "A10": "Reserve", "B10": 100, "C10": 50}
    for row, val in enumerate([("Deck", 450, 413), ("Rail", 150, 147),
                               ("Steps", 260, 230), ("Ramp", 420, 350)], 2):
        expected.update({f"{col}{row}": v for col, v in zip("ABC", val)})
        expected[f"D{row}"] = f"=C{row}-B{row}"
    check({c.coordinate: c.value for row in sheet for c in row if c.value is not None}
          == expected, "XLSX inputs and formulas")
    check(saved["cells"] == {k: str(v) for k, v in expected.items()}, "workspace inputs and formulas")
    formulas = {a for a, v in expected.items() if str(v).startswith("=")}
    check(formulas == CACHES.keys(), "formula coverage")
    check({a: cached.active[a].value for a in formulas} == CACHES, "all saved formula results")

    return {"cells": len(expected), "caches": CACHES}


def verify(folder, name):
    files = [folder / f"{name}.{suffix}" for suffix in ("docx", "xlsx", "folio")]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}

    before = hashes()
    workspace = json.loads(files[2].read_text())
    result = {"document": verify_document(files[0], workspace),
              "workbook": verify_book(files[1], workspace)}
    check(hashes() == before, "files changed during readback")
    return {**result, "sha256": before}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--name", default="Garden report")
    args = parser.parse_args()
    print(json.dumps(verify(args.folder, args.name), indent=2))
