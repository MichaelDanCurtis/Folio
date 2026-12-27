"""Check the saved Folio and XLSX copies of the synthetic Mac cut/paste exercise."""

import argparse
import hashlib
import json
import posixpath
from pathlib import Path
import warnings
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from openpyxl import load_workbook


def check(condition, message):
    if not condition:
        raise ValueError(message)


def verify(folder):
    files = [folder / f"Moved budget.{ext}" for ext in ("xlsx", "folio")]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}

    before = hashes()
    book_file, workspace_file = files
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", message="Unknown extension is not supported.*")
        formulas = load_workbook(book_file)
        values = load_workbook(book_file, data_only=True)

    name = "O'Neill (3)"
    escaped = "'O''Neill (3)'!"
    first, target = formulas["Sheet 1"], formulas[name]
    workspace = json.loads(workspace_file.read_text())
    source, _, moved, _ = workspace["sheets"]
    check(source["name"] == first.title and moved["name"] == name, "sheet order")
    for row in range(2, 5):
        for col in "CD":
            address = f"{col}{row}"
            check(first[address].value is None and first[address].comment is None,
                  f"source cleared {address}")
            check(address not in source["cells"] and address not in source.get("cellReviews", {}),
                  f"workspace source cleared {address}")

    for row, (amount, delta) in enumerate(((125, 25), (173, 23), (110, -10)), 3):
        actual, difference = f"C{row}", f"D{row}"
        cell = target[difference]
        function = f"=C{row}-'Sheet 1'!B{row-1}"
        check(target[actual].value == amount and cell.value == function, f"move {row}")
        check(moved["cells"][actual] == str(amount) and moved["cells"][difference] == function,
              f"workspace move {row}")
        check(values[name][difference].value == delta, f"cached difference {row}")
        check(cell.font.bold and cell.alignment.horizontal == "center", f"style {row}")
        check(cell.number_format == "$#,##0.00", f"currency {row}")
        check(cell.border.left.style == cell.border.right.style == "thick", f"border {row}")

    for address, span, expected in [("C6", "C3:C5", 408), ("F6", "D3:D5", 38)]:
        function = f"=SUM({escaped}{span})"
        check(first[address].value == function and source["cells"][address] == function,
              f"reference {address}")
        check(values[first.title][address].value == expected, f"cached sum {address}")
    check(values[name]["B1"].value == 36, "unrelated local name")
    check(target["D3"].comment.text == "January closed.", "moved note")

    messages = ["Check March.", "Verified."]
    with ZipFile(book_file) as package:
        threads = [node for path in package.namelist()
                   if path.startswith("xl/threadedComments/") and path.endswith(".xml")
                   for node in ET.fromstring(package.read(path))]
        check(len(threads) == 2 and threads[1].get("parentId") == threads[0].get("id"), "reply")
        check(threads[0].get("done") == "1", "resolution")
        check([m.findtext("{*}text") for m in threads if m.get("ref") == "D5"] == messages,
              "thread content")
        # A previously annotated sheet can still have an empty comments part.
        # Trace the relationship chain instead of assuming a part name.
        def relationships(path):
            directory, filename = posixpath.split(path)
            rels = posixpath.join(directory, "_rels", filename + ".rels")
            if rels not in package.namelist():
                return {}
            return {r.get("Id"): posixpath.normpath(
                posixpath.join(directory, r.get("Target"))).lstrip("/")
                    for r in ET.fromstring(package.read(rels))
                    if r.get("TargetMode") != "External"}

        owners = []
        workbook = ET.fromstring(package.read("xl/workbook.xml"))
        targets = relationships("xl/workbook.xml")
        for tab in workbook.findall("{*}sheets/{*}sheet"):
            rel_id = next(value for key, value in tab.attrib.items() if key.endswith("}id"))
            for part in relationships(targets[rel_id]).values():
                if part.startswith("xl/threadedComments/"):
                    owners += [tab.get("name")] * len(ET.fromstring(package.read(part)))
        check(owners == [name, name], "thread ownership")

    reviews = moved["cellReviews"]
    check(reviews["D3"]["messages"][0]["text"] == "January closed.", "workspace note")
    check(reviews["D5"]["resolved"] and
          [m["text"] for m in reviews["D5"]["messages"]] == messages, "workspace thread")
    blocks = [n["attrs"] for n in workspace["document"]["content"] if n["type"] == "workbookBlock"]
    check(len(blocks) == 1 and blocks[0]["sheetId"] == moved["id"] and
          blocks[0]["range"] == "C3:D5" and blocks[0]["title"] == f"{name} · C3:D5", "report link")
    check(before == hashes(), "an input changed during verification")
    return {"sha256": before, "destination": f"{name}!C3:D5", "rows": 3, "total": 408,
            "variance": 38, "notes": 1, "resolved_threads": 1, "report_links": 1}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(verify(parser.parse_args().folder), indent=2))
