#!/usr/bin/env python3
"""Check Folio's standard files and summarize complete headless runs.

Requires python-docx and openpyxl. Run separately from the measured process.
The timings include Flutter test frames, Rust, recovery and local file IO.
They cannot certify interactive release performance or durable writes.
"""
import argparse
import hashlib
import json
import math
import re
import sys
from contextlib import closing
from pathlib import Path

from create_file_workload import HEADER, NOTE, SUMMARY

MIB = 1024 ** 2
OPS = ("open", "edit", "save", "close")
FILES = {"docx": "Report.docx", "xlsx": "Budget.xlsx"}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check_report(path, edited):
    from docx import Document
    from docx.table import Table
    from docx.text.paragraph import Paragraph

    doc = Document(path)
    body = list(doc.iter_inner_content())
    require(len(body) == 200 and len(doc.sections) == 1, f"{path}: body")
    for page in range(1, 51):
        index = 4 * (page - 1)
        title, summary, table, note = body[index:index + 4]
        where = f"{path} page {page}"
        require(isinstance(table, Table) and
                all(isinstance(n, Paragraph) for n in (title, summary, note)), where)
        start = "Checked. " if edited and page == 1 else ""
        require(title.text == f"{start}{HEADER} {page:02d}" and
                bool(title.paragraph_format.page_break_before) == (page > 1) and
                summary.text == SUMMARY and note.text == NOTE, f"{where}: paragraphs")
        expected = [["Item", "Expected", "Actual"]]
        for i, label in enumerate(("Materials", "Shipping", "Storage", "Packaging"), start=1):
            cost = 2500 + 11 * page + 71 * i
            expected.append([label, str(cost), str(cost + 10 * i - 30)])
        require([[c.text for c in row.cells] for row in table.rows] == expected,
                f"{where}: table data")


def check_budget(path, edited):
    from openpyxl import load_workbook

    for results in (False, True):
        with closing(load_workbook(path, data_only=results, read_only=True)) as book:
            require(book.sheetnames == [f"Sheet {i}" for i in range(1, 21)], f"{path}: sheets")
            for i, sheet in enumerate(book):
                # Don't let a stale dimension hide missing or additional rows/cells.
                sheet.reset_dimensions()
                count = 0
                for r, cells in enumerate(sheet.values, start=1):
                    number = 4001 if edited and i == 0 and r == 1 else r
                    expected = 2 * number if results else f"=A{r}*2"
                    require(cells == (number, expected) and type(cells[0]) in (int, float),
                            f"{path} {sheet.title} row {r}, data_only={results}")
                    count += 1
                require(count == 2500, f"{path} {sheet.title}: row count")


def identity(path):
    data = path.read_bytes()
    return len(data), hashlib.sha256(data).hexdigest()


def number(row, key, integer=False):
    value = row[key]
    require(type(value) in ((int,) if integer else (int, float))
            and math.isfinite(value) and value > 0, f"Invalid {key}")
    return value


def stats(samples):
    ordered = sorted(samples)

    def rank(p):
        return round(ordered[math.ceil(len(samples) * p) - 1], 3)

    return {"p50": rank(.5), "p95": rank(.95), "max": rank(1)}


def summarize(rows, manifest, saved):
    first, *records = rows
    require(first["schema"] == 1 and first["inputs"] == manifest, "Wrong run or inputs")
    for key in ("engineSha256", "systemSha256", "sansSha256"):
        require(re.fullmatch(r"[0-9a-f]{64}", first[key]), f"Invalid {key}")
    warm, count = [number(first, key, True) for key in ("warmupPairs", "pairs")]
    require(1 <= warm <= 20 and 1 <= count <= 100 and len(records) == (warm + count) * 3 + 1,
            "Incomplete run or unexpected records")
    end = records.pop()
    require(end.get("verified") is True and end["pairs"] == count, "Reopen did not finish")
    blank = number(first, "blankRss", True)
    peak = 0
    after = {}
    timings = {k: {op: [] for op in OPS} for k in FILES}
    it = iter(records)
    for cycle in range(1 - warm, count + 1):
        for kind in FILES:
            row = next(it)
            require(row["kind"] == kind and row["cycle"] == cycle, "Cycle out of order")
            require((row["savedBytes"], row["savedSha256"]) == saved[kind],
                    f"Changed {kind} in cycle {cycle}")
            rss = [number(row, key, True) for key in ("startRss", "closedRss")]
            for op in OPS:
                ms = number(row, op + "Ms")
                rss.append(number(row, op + "Rss", True))
                if cycle > 0:
                    timings[kind][op].append(ms)
            peak = max(peak, number(row, "maxRss", True), *rss)
        checkpoint = next(it)
        require(checkpoint["afterPair"] == cycle, "Missing post-close memory reading")
        after[cycle] = number(checkpoint, "rss", True)
        peak = max(peak, number(checkpoint, "peak", True), after[cycle])
    return {
        "method": "Headless Flutter test, isolated tabs, warm pairs, nearest rank",
        "warmupPairs": warm,
        "pairs": count,
        "standardSampleCount": warm >= 3 and count >= 20,
        "elapsedMs": {k: {op: stats(v) for op, v in ops.items()} for k, ops in timings.items()},
        "processMemoryMiB": {
            "blank": round(blank / MIB, 2), "peak": round(peak / MIB, 2),
            "warm": round(after[0] / MIB, 2), "final": round(after[count] / MIB, 2),
            "afterEachPair": [round(after[i] / MIB, 2) for i in range(1, count + 1)]
        },
        "retainedChangePercent": round((after[count] / after[0] - 1) * 100, 2),
        "savedSha256": {k: value[1] for k, value in saved.items()},
        "referenceAcceptance": False
    }


def verify(inputs, results):
    manifest = json.loads((inputs / "inputs.json").read_text())
    saved = {}
    for kind, name in FILES.items():
        before, after = inputs / name, results / f"Edited.{kind}"
        spec = manifest[kind]
        require(spec["file"] == name and identity(before) == (spec["bytes"], spec["sha256"]),
                f"Changed input {name}")
        saved[kind] = identity(after)
    rows = [json.loads(line) for line in (results / "records.jsonl").read_text().splitlines()]
    result = summarize(rows, manifest, saved)
    for path, edited in ((inputs, False), (results, True)):
        check_report(path / ("Edited.docx" if edited else FILES["docx"]), edited)
        check_budget(path / ("Edited.xlsx" if edited else FILES["xlsx"]), edited)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("inputs", type=Path)
    parser.add_argument("results", type=Path)
    options = parser.parse_args()
    try:
        print(json.dumps(verify(options.inputs, options.results), indent=2))
    except (ValueError, KeyError, TypeError, OSError) as error:
        sys.exit(f"Cannot verify file workload: {error}")
