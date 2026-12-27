"""Verify the two saved files in the April or May Mac transfer exercise."""

import argparse
import hashlib
import json
from pathlib import Path

from docx import Document
from openpyxl import load_workbook


def check(condition, message):
    if not condition:
        raise ValueError(message)


def verify(folder, month):
    result = {}
    for side in ("source", "target"):
        name = f"{month} {side}"
        paths = {ext: folder / f"{name}.{ext}" for ext in ("xlsx", "folio", "docx")}

        def hashes():
            return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths.values()}

        before = hashes()
        book = load_workbook(paths["xlsx"])
        cached = load_workbook(paths["xlsx"], data_only=True)
        state = json.loads(paths["folio"].read_text())
        transferred = f"{month} (2)"
        tabs = ["Rates"] if side == "source" else [month, "Rates", transferred]
        check(tabs == book.sheetnames == cached.sheetnames ==
              [t["name"] for t in state["sheets"]], f"{name} tab order")
        rates = state["sheets"][tabs.index("Rates")]["cells"]
        check(book["Rates"]["B2"].value == int(rates["B2"]) ==
              (10 if side == "source" else 50), f"{name} reserve")
        text = f"Monthly report for {name}."
        check(text in str(state["document"]), f"{name} Folio document")
        check(Document(paths["docx"]).paragraphs[0].text == text, f"{name} Word document")
        row = {"tabs": tabs, "reserve": book["Rates"]["B2"].value}
        if side == "target":
            check(book[month]["A1"].value == f"Existing {month}" and
                  book[month]["B1"].value == 201, "Existing sheet data changed")
            copied = book[transferred]
            expected = {"B6": 408, "C6": 458, "D6": 408}
            for address, value in expected.items():
                check(cached[transferred][address].value == value, f"Cached {address}")
                check(copied[address].value == state["sheets"][2]["cells"][address],
                      f"{address} XLSX and Folio formulas disagree")
            check(copied["B6"].value.upper() == "=SUM(B2:B4)", "Total")
            check(copied["C6"].value.replace("'", "") == "=B6+Rates!B2", "Linked formula")
            check(copied["D6"].value == f"='{transferred}'!B6", "Self reference")
            row.update(formulas={a: copied[a].value for a in expected}, cached=expected)
        book.close()
        cached.close()
        check(before == hashes(), f"{name} changed while verifying")
        row["sha256"] = before
        result[side] = row
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--month", choices=["April", "May"], default="April")
    args = parser.parse_args()
    print(json.dumps(verify(args.folder, args.month), indent=2))
