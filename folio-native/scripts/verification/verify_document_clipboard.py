"""Check the Mac clipboard exercise with independent Word and Excel readers."""

import argparse
import hashlib
import json
import warnings
from pathlib import Path
from zipfile import ZipFile

from docx import Document
from openpyxl import load_workbook


def check(condition, description):
    if not condition:
        raise ValueError(description)


def text(node):
    return node.get("text", "") + "".join(map(text, node.get("content", [])))


def verify(folder):
    files = [folder / f"Clipboard report.{ext}" for ext in ("folio", "docx", "xlsx")]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}

    before = hashes()
    native, word, excel = files
    workspace = json.loads(native.read_text())
    expected = [["Month", "Confirmed"], ["January", "125"], ["February", "173"], ["March", "110"]]
    source = {"A1": "Month", "B1": "Actual", "A2": "January", "B2": "=100+25",
              "A3": "February", "B3": "173", "A4": "March", "B4": "110",
              "B6": "=SUM(B2:B4)", "D1": "Outside the selection"}
    sheet = workspace["sheets"][0]
    check(sheet["name"] == "Quarterly" and sheet["cells"] == source, "source worksheet changed")
    title, table = workspace["document"]["content"]
    check(text(title) == "April budget   408", "native title")
    check(table["type"] == "table" and [
        list(map(text, row["content"])) for row in table["content"]
    ] == expected, "native table")
    document = Document(word)
    check([p.text for p in document.paragraphs] == [text(title)], "DOCX paragraphs")
    runs = document.paragraphs[0].runs
    first, last = runs[0], runs[-1]
    check(first.text == "April budget" and first.bold and last.text == "408"
          and last.italic and last.underline, "DOCX emphasis")
    for run, size, color in [(first, 18, "185ABD"), (last, 16, "21603A")]:
        check(run.font.name == "Georgia" and run.font.size.pt == size
              and str(run.font.color.rgb) == color, "DOCX typography")
    check(len(document.tables) == 1 and [
        [cell.text for cell in row.cells] for row in document.tables[0].rows
    ] == expected, "DOCX table")
    with ZipFile(word) as package:
        for part in package.namelist():
            data = package.read(part)
            check(b"100+25" not in data and b"Outside the selection" not in data,
                  f"private spreadsheet content in {part}")
    with warnings.catch_warnings(record=True) as notices:
        warnings.simplefilter("always")
        formulas = load_workbook(excel)
        values = load_workbook(excel, data_only=True)
    check("Normal" in formulas.named_styles, "default workbook style")
    for cell, raw in source.items():
        check(str(formulas["Quarterly"][cell].value) == raw, f"source cell {cell}")
    check(values["Quarterly"]["B2"].value == 125 and
          values["Quarterly"]["B6"].value == 408, "calculated total")
    for row, pair in enumerate(expected, 3):
        for col, item in enumerate(pair, 4):
            cell = formulas["Quarterly"].cell(row, col)
            check(str(cell.value) == item and cell.data_type != "f", f"returned {cell.coordinate}")
    check(before == hashes(), "an input changed during verification")
    return {"sha256": before, "source": "Quarterly!A1:B4", "document_table": expected,
            "returned": "Quarterly!D3:E6", "total": 408,
            "reader_notices": sorted({str(item.message) for item in notices})}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(verify(parser.parse_args().folder), indent=2))
