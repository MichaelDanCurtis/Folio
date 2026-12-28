"""Read back the packaged Mac table-resize exercise with independent readers."""

import argparse
import hashlib
import json
from pathlib import Path

from docx import Document
from docx.oxml.ns import qn

from verify_native_home import LINK, check, verify_book


def child(node, tag):
    matches = node.findall(qn("w:" + tag))
    check(len(matches) == 1, f"expected one {tag} in {node.tag}")
    return matches[0]


def dxa(node, tag):
    prop = child(node, tag)
    check(prop.get(qn("w:type")) == "dxa", f"{tag} unit")
    return int(prop.get(qn("w:w")))


def verify_document(docx, workspace, before):
    doc = Document(docx)
    blocks = workspace["document"]["content"]
    check(blocks[:-1] == before["document"]["content"][:-1], "workspace prose and marks")
    check([p.text for p in doc.paragraphs] == [
        "Deck schedule", "Deck costs are ready.", "Read the survey before approval.",
        "Contract value"
    ], "DOCX prose")
    check(doc.paragraphs[2].hyperlinks[0].url == LINK, "survey hyperlink")
    check(doc.paragraphs[-1].runs[0].bold and
          str(doc.paragraphs[-1].runs[0].font.color.rgb) == "B01D3E", "mixed text format")
    table, = doc.tables
    source = before["document"]["content"][-1]
    saved = blocks[-1]
    props = child(table._tbl, "tblPr")
    attrs = saved["attrs"]
    widths = attrs["columnWidths"]
    grid = [int(n.get(qn("w:w"))) for n in
            child(table._tbl, "tblGrid").findall(qn("w:gridCol"))]
    check(grid == widths == [1795, 4336, 1769], "column widths after all three drags")
    check(attrs["layout"] == child(props, "tblLayout").get(qn("w:type")) == "fixed",
          "table layout")
    check(attrs["alignment"] == child(props, "jc").get(qn("w:val")) == "left",
          "left alignment")
    indent = dxa(props, "tblInd")
    check(indent == attrs["indentTwips"] == 490, "24.5 pt table inset")
    check(dxa(props, "tblW") == sum(grid), "table width")
    rows = table._tbl.findall(qn("w:tr"))
    check(len(rows) == len(source["content"]) == len(saved["content"]), "rows")
    heights = {}
    for i, (row, row_before, row_now) in enumerate(zip(rows, source["content"], saved["content"])):
        check(row_now["content"] == row_before["content"], f"row {i} cells and marks")
        cells = row.findall(qn("w:tc"))
        expected = [sum(grid)] if i == 0 else grid
        check([dxa(child(c, "tcPr"), "tcW") for c in cells] == expected, f"row {i} widths")
        texts = ["".join(c.itertext(qn("w:t"))) for c in cells]
        stored = [c["content"][0]["content"][0]["text"] for c in row_before["content"]]
        check(texts == stored, f"row {i} text")
        native = row_now.get("attrs", {}).get("height")
        if native:
            size = child(child(row, "trPr"), "trHeight")
            heights[i] = {"rule": size.get(qn("w:hRule")), "value": int(size.get(qn("w:val")))}
            check(heights[i] == native and native["rule"] == "atLeast", f"row {i} height")
        else:
            check(not row.xpath("./w:trPr/w:trHeight"), f"automatic height on row {i}")
    check(heights == {3: {"rule": "atLeast", "value": 1345}}, "67.25 pt in row four only")
    header = child(child(rows[0], "tc"), "tcPr")
    check(child(header, "gridSpan").get(qn("w:val")) == "3", "merged header")
    check(child(header, "shd").get(qn("w:fill")) == "DDEBFA", "header fill")
    return {"widths": grid, "indent": indent, "rowHeights": heights, "merge": 3,
            "unit": "twips", "paragraphs": len(doc.paragraphs), "link": LINK}


def verify(folder, name):
    files = [folder / f"{name}.{suffix}" for suffix in ("docx", "xlsx", "folio")]
    files.append(folder / f"before-{name.replace(' ', '-')}.folio")

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}

    start = hashes()
    workspace = json.loads(files[2].read_text())
    before = json.loads(files[3].read_text())
    result = {"document": verify_document(files[0], workspace, before),
              "workbook": verify_book(files[1], workspace)}
    check(hashes() == start, "files changed during readback")
    return {**result, "sha256": start}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--name", default="Deck schedule")
    args = parser.parse_args()
    print(json.dumps(verify(args.folder, args.name), indent=2))
