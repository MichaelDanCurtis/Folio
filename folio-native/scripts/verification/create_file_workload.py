#!/usr/bin/env python3
"""Build reproducible D09.05–07 Office inputs in a fresh directory."""
import argparse
import hashlib
import json
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

W = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
S = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
R = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
P = "http://schemas.openxmlformats.org/package/2006"
XML = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
HEADER = "Quarterly operations review"
SUMMARY = (
    "The team compared purchase orders with invoices and checked the delivery "
    "dates for the quarter. Freight costs changed with shipment volume. "
    "The table lists expected and actual costs in dollars for each item."
)
NOTE = (
    "The planner will check outstanding orders before the next review. "
    "Any change to the forecast needs a receipt and a revised delivery date."
)


def package(path, parts, types):
    defaults = ('<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                '<Default Extension="xml" ContentType="application/xml"/>')
    overrides = "".join(
        f'<Override PartName="/{part}" ContentType="application/vnd.openxmlformats-officedocument.{kind}+xml"/>'
        for part, kind in types.items()
    )
    parts["[Content_Types].xml"] = f'<Types xmlns="{P}/content-types">{defaults}{overrides}</Types>'
    with ZipFile(path, "x") as archive:
        for name in sorted(parts):
            info = ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o600 << 16
            archive.writestr(info, XML + parts[name], compress_type=ZIP_DEFLATED, compresslevel=6)
    data = path.read_bytes()
    return {"file": path.name, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def relationships(links):
    entries = "".join(
        f'<Relationship Id="rId{i}" Type="{R}/{role}" Target="{target}"/>'
        for i, (role, target) in enumerate(links, start=1)
    )
    return f'<Relationships xmlns="{P}/relationships">{entries}</Relationships>'


def paragraph(text, heading=False, page_break=False):
    br = "<w:pageBreakBefore/>" if page_break else ""
    formatting = "<w:b/>" if heading else ""
    size = 28 if heading else 22
    return (f'<w:p><w:pPr>{br}<w:spacing w:after="100"/></w:pPr><w:r>'
            f'<w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/>{formatting}'
            f'<w:sz w:val="{size}"/></w:rPr><w:t>{text}</w:t></w:r></w:p>')


def page(n):
    rows = [("Item", "Expected", "Actual")]
    for i, name in enumerate(("Materials", "Shipping", "Storage", "Packaging"), start=1):
        cost = 2500 + n * 11 + i * 71
        rows.append((name, cost, cost - 30 + i * 10))
    cells = "".join(
        "<w:tr>" + "".join(
            '<w:tc><w:tcPr><w:tcW w:w="3000" w:type="dxa"/></w:tcPr>'
            + paragraph(v, heading=r == 0) + "</w:tc>" for v in row
        ) + "</w:tr>" for r, row in enumerate(rows)
    )
    grid = '<w:gridCol w:w="3000"/>' * 3
    return (paragraph(f"{HEADER} {n:02}", heading=True, page_break=n > 1)
            + paragraph(SUMMARY)
            + '<w:tbl><w:tblPr><w:tblW w:w="9000" w:type="dxa"/>'
            + f'<w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>{grid}</w:tblGrid>{cells}</w:tbl>'
            + paragraph(NOTE))


def report(folder):
    body = "".join(page(i) for i in range(1, 51))
    section = ('<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
               '<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" '
               'w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>')
    return package(folder / "Report.docx", {
        "_rels/.rels": relationships([("officeDocument", "word/document.xml")]),
        "word/document.xml": f'<w:document xmlns:w="{W}"><w:body>{body}{section}</w:body></w:document>',
    }, {"word/document.xml": "wordprocessingml.document.main"})


def budget(folder):
    sheet_count, rows = 20, 2500
    parts = {"_rels/.rels": relationships([("officeDocument", "xl/workbook.xml")])}
    types = {"xl/workbook.xml": "spreadsheetml.sheet.main"}
    sheet_names, links = [], []
    data = "".join(
        f'<row r="{r}"><c r="A{r}"><v>{r}</v></c><c r="B{r}"><f>A{r}*2</f><v>{2*r}</v></c></row>'
        for r in range(1, rows + 1)
    )
    for i in range(1, sheet_count + 1):
        target = f"worksheets/sheet{i}.xml"
        links.append(("worksheet", target))
        sheet_names.append(f'<sheet name="Sheet {i}" sheetId="{i}" r:id="rId{i}"/>')
        types[f"xl/{target}"] = "spreadsheetml.worksheet"
        parts[f"xl/{target}"] = (f'<worksheet xmlns="{S}"><dimension ref="A1:B{rows}"/>'
                                 f'<sheetData>{data}</sheetData></worksheet>')
    parts["xl/_rels/workbook.xml.rels"] = relationships(links)
    parts["xl/workbook.xml"] = (f'<workbook xmlns="{S}" xmlns:r="{R}"><sheets>'
                                + "".join(sheet_names) + "</sheets></workbook>")
    return package(folder / "Budget.xlsx", parts, types)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    destination = parser.parse_args().folder
    destination.mkdir(parents=True, exist_ok=False)
    manifest = {"docx": {**report(destination), "pages": 50, "tables": 50, "tableCells": 750},
                "xlsx": {**budget(destination), "sheets": 20, "cells": 100000, "formulas": 50000}}
    text = json.dumps(manifest, indent=2)
    (destination / "inputs.json").write_text(text + "\n", encoding="utf-8")
    print(text)
