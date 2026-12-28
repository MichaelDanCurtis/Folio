"""Check the saved Pier estimates exercise with readers independent of Folio."""

import argparse
import hashlib
import json
from pathlib import Path

from docx import Document
from openpyxl import load_workbook


WORDS = ["Budget", "Materials", "Deck", "survey"]
LINK = "https://example.org/survey"
CACHES = {"D2": -37, "D3": -3, "D4": -30, "D5": -70, "D6": -140,
          "B6": 1280, "C6": 1140, "F2": 863, "F4": 490}


def check(condition, label):
    if not condition:
        raise ValueError(label)


def verify_document(path, workspace):
    body = ["Pier estimates", "Budget and schedule", "Materials and labor",
            "Deck estimates are ready.", "Read the survey before approving the work."]
    doc = Document(path)
    check([p.text for p in doc.paragraphs] == body, "DOCX body")
    nodes = workspace["document"]["content"]
    check(["".join(r["text"] for r in p["content"]) for p in nodes] == body, "workspace text")
    links = [link for p in doc.paragraphs for link in p.hyperlinks]
    check([(link.text, link.url) for link in links] == [("survey", LINK)], "DOCX hyperlink")
    styled = []
    for p in doc.paragraphs[1:]:
        runs = list(p.runs) + [r for link in p.hyperlinks for r in link.runs]
        for run in runs:
            if run.bold:
                styled.append(run.text)
                check(str(run.font.color.rgb) == "165A40", f"colour of {run.text}")
                check(not run.italic, f"prior emphasis on {run.text}")
            else:
                check(run.font.color.rgb is None and not run.italic, "neighbouring text")
    check(styled == WORDS, "DOCX painted words")
    painted = []
    for node in nodes[1:]:
        for run in node["content"]:
            if not run.get("marks"):
                continue
            marks = {m["type"]: m.get("attrs") for m in run["marks"]}
            expected = {"bold": None, "textStyle": {"color": "#165A40"}}
            if run["text"] == "survey":
                expected["link"] = {"href": LINK}
            check(marks == expected, f"workspace marks on {run['text']}")
            painted.append(run["text"])
    check(painted == WORDS, "workspace painted words")
    return {"boldGreen": styled, "hyperlink": LINK}


def verify_book(path, workspace):
    book = load_workbook(path)
    cached = load_workbook(path, data_only=True)
    check(book.sheetnames == ["Budget"], "worksheet names")
    sheet = book.active
    saved, = workspace["sheets"]
    check(saved["name"] == "Budget", "workspace sheet")
    expected = {"A1": "Line", "B1": "Plan", "C1": "Actual", "D1": "Variance",
                "F1": "Cost", "F2": "=B2+C2", "F3": 500, "F4": "=B4+C4",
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

    def check_style(addr, color, fill, bold, fmt):
        cell = sheet[addr]
        check(cell.font.color.rgb == "FF" + color and cell.font.bold == bold
              and cell.font.italic == (not bold) and cell.number_format == fmt,
              f"{addr} font and number format")
        if fill:
            check(cell.fill.patternType == "solid" and cell.fill.fgColor.rgb == "FF" + fill,
                  f"{addr} fill")
        else:
            check(cell.fill.patternType is None, f"{addr} unexpected fill")
        style = saved["cellStyles"][addr]
        check(style["color"] == "#" + color and style.get("fill") == ("#" + fill if fill else None)
              and style["bold"] == bold and style.get("italic", False) == (not bold)
              and style["numFmt"] == fmt, f"{addr} saved format")

    for row in (2, 3, 4, 5, 6, 8, 10):
        for col in "BCD" if row <= 3 else "CD" if row <= 6 else "BC":
            if row % 2:
                check_style(f"{col}{row}", "16468F", "DAE8FB", False, "0.0")
            else:
                check_style(f"{col}{row}", "165A40", "CBE9D8", True, "0.00")
    for addr in ("F2", "F4"):
        check_style(addr, "9B4C0C", None, True, "0.000")
    for addr in ("B4", "B5", "B6", "C7", "D7", "D8", "F3"):
        cell = sheet[addr]
        check(not cell.font.bold and not cell.font.italic and cell.fill.patternType is None
              and cell.number_format == "General", f"unpainted {addr}")
    return {"cells": len(expected), "caches": CACHES, "painted": ["C2:D6", "B8:C8", "B10:C10"],
            "pastedFormula": sheet["F4"].value}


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
    parser.add_argument("--name", default="Pier estimates")
    args = parser.parse_args()
    print(json.dumps(verify(args.folder, args.name), indent=2))
