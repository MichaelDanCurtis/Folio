"""Read saved cross-workbook transfers independently of Folio.

Use the same Office corpus and FOLIO_TRANSFER_OUTPUT as sheet_transfer_tests.
Neither the original samples nor the exported workbooks are modified.
"""

import argparse
import hashlib
import json
from pathlib import Path
import warnings

from openpyxl import load_workbook

COPIES = (
    "ExcelTables", "WithTable", "WithConditionalFormatting",
    "SimpleWithComments", "Formatting", "simple-table-named-range",
    "SimpleNormal", "SampleSS", "SimpleMultiCell",
    "test_conditional_formatting", "shared_formulas",
)
MOVES = (
    "SimpleNormal", "SimpleWithComments", "Formatting",
    "SampleSS", "WithConditionalFormatting",
)


def check(condition, message):
    if not condition:
        raise ValueError(message)


def fingerprint(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path):
    with warnings.catch_warnings():
        warnings.filterwarnings("ignore", message="Unknown extension is not supported.*")
        return load_workbook(path)


def data(sheet):
    # Do not materialize empty cells up to a possibly inflated used range.
    return {
        cell.coordinate: (
            cell.value, cell.data_type, cell.number_format, cell.font.name,
            cell.font.bold, cell.font.italic, cell.font.sz, cell.fill.patternType,
            (cell.comment.author, cell.comment.text) if cell.comment else None,
        )
        for cell in sheet._cells.values()
        if cell.value is not None or cell.comment is not None
    }


def compare(original, transferred, name):
    a, b = data(original), data(transferred)
    for key in sorted(a.keys() | b.keys()):
        check(a.get(key) == b.get(key), f"{name} changed cell {key}")
    check(original.merged_cells == transferred.merged_cells, f"{name} changed merges")
    for sheet in (original, transferred):
        for table in sheet.tables.values():
            check(bool(table.ref), f"{name} missing table boundaries")
    check(sorted(original.tables.items()) == sorted(transferred.tables.items()),
          f"{name} changed tables")
    check(len(original.conditional_formatting) == len(transferred.conditional_formatting),
          f"{name} changed conditional formatting range count")
    return {
        "cells": sum(values[0] is not None for values in a.values()),
        "formulas": sum(values[1] == "f" for values in a.values()),
        "comments": sum(values[-1] is not None for values in a.values()),
        "tables": len(original.tables),
        "conditionalRanges": len(original.conditional_formatting),
    }


def verify(folder, samples):
    copies, moves = {}, {}
    for name in COPIES:
        filename = name + ".xlsx"
        source, target = samples / filename, folder / ("office-" + filename)
        digest = fingerprint(source)
        original = read(source)
        received = read(target)
        check(len(received.worksheets) == 2, f"{name} unexpected destination tabs")
        first, second = received.worksheets
        check(first["C9"].value == "Keep me" and first["C9"].font.italic,
              f"{name} overwrote existing data or formatting")
        check(original.worksheets[0].title == second.title, f"{name} renamed sheet")
        copies[name] = compare(original.worksheets[0], second, name)
        copies[name]["sha256"] = fingerprint(target)
        if name in MOVES:
            remaining = folder / ("remaining-" + filename)
            kept = read(remaining)
            check(kept.sheetnames == original.sheetnames[1:], f"{name} retained wrong tabs")
            for before, after in zip(original.worksheets[1:], kept.worksheets, strict=True):
                compare(before, after, f"{name} {before.title}")
            check(fingerprint(folder / ("restored-" + filename)) == digest,
                  f"{name} undo did not restore original bytes")
            check(fingerprint(folder / ("redone-" + filename)) == fingerprint(remaining),
                  f"{name} redo did not restore moved bytes")
            moves[name] = {"remainingSheets": len(kept.worksheets),
                           "undoSha256": digest, "redoSha256": fingerprint(remaining)}
            kept.close()
        received.close()
        original.close()
        check(fingerprint(source) == digest, f"{name} input changed during verification")
    totals = {field: sum(row[field] for row in copies.values())
              for field in ("cells", "formulas", "comments", "tables", "conditionalRanges")}
    return {"totals": {"copies": len(copies), "moves": len(moves), **totals},
            "copies": copies, "moves": moves}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--samples", type=Path, default=Path("build/office-corpus"))
    args = parser.parse_args()
    print(json.dumps(verify(args.folder, args.samples), indent=2))
