"""Read back the synthetic December budget from the packaged Mac session."""

import argparse
import hashlib
import json
from pathlib import Path
import warnings
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from openpyxl import load_workbook


def check(condition, message):
    if not condition:
        raise ValueError(message)


def verify(folder):
    files = [folder / f"December budget.{ext}" for ext in ("xlsx", "folio")]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}

    before = hashes()
    book_file, workspace_file = files
    # openpyxl doesn't round-trip threaded comments. Read their XML directly
    # and never save either input.
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", message="Unknown extension is not supported.*")
        warnings.filterwarnings("ignore", message="Workbook contains no default style.*")
        book = load_workbook(book_file)
        values = load_workbook(book_file, data_only=True)

    check(book.sheetnames == ["Sheet 1", "O'Neill", "O'Neill (3)", "O'Neill (2)"], "sheet order")
    first = book.worksheets[0]
    data = values.worksheets[0]
    for row, expected in enumerate((25, 23, -10), 2):
        cell = first[f"D{row}"]
        check(cell.value == f"=C{row}-B{row}", f"fill formula D{row}")
        check(cell.font.bold and cell.alignment.horizontal == "center", f"style D{row}")
        check(cell.number_format == "$#,##0.00", f"currency D{row}")
        check(cell.border.left.style == cell.border.right.style == "thick", f"border D{row}")
        check(data[cell.coordinate].value == expected, f"fill cache D{row}")
        check(first[f"E{row}"].value == expected, f"values-only paste E{row}")
    check(first["D2"].border.top.style == first["D4"].border.bottom.style == "thick", "box")
    check(first["B8"].value == "='O''Neill'!$B$1" and data["B8"].value == 21, "F4 lock")
    for sheet, result in zip(values.worksheets[1:], (21, 36, 15)):
        check(sheet["B1"].value == result, f"local name on {sheet.title}")
    check(first["G2"].value in ("=B2-(-4.3)", "=B2--4.3") and data["G2"].value == 104.3,
          "reviewed correction")
    calc = book.calculation
    check(calc.iterate and calc.iterateCount == 100 and calc.iterateDelta == 0.001, "iteration")
    check(first["D11"].value == "=(D11+10)/2" and data["D11"].value == 9.9993896484375,
          "iteration cache")
    check(first["D2"].comment.text == "January closed.", "note")
    messages = ["Check March.", "Verified."]
    with ZipFile(book_file) as package:
        threads = ET.fromstring(package.read("xl/threadedComments/threadedComment1.xml"))
        check(len(threads) == 2 and threads[1].get("parentId") == threads[0].get("id"), "reply")
        check(threads[0].get("done") == "1", "resolution")
        check([m.findtext("{*}text") for m in threads if m.get("ref") == "D4"] == messages,
              "thread text")
    sheets = json.loads(workspace_file.read_text())["sheets"]
    check([s["name"] for s in sheets] == book.sheetnames, "workspace sheets")
    reviews = sheets[0]["cellReviews"]
    check(reviews["D2"]["messages"][0]["text"] == "January closed.", "workspace note")
    check(reviews["D4"]["resolved"] and
          [m["text"] for m in reviews["D4"]["messages"]] == messages, "workspace thread")
    check(before == hashes(), "the input files changed during readback")
    return before


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(verify(parser.parse_args().folder), indent=2))
