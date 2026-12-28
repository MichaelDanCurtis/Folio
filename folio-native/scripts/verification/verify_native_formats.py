"""Read back the June formatting and comment exercise without running Folio."""

import argparse
import hashlib
import json
import math
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from docx import Document
from openpyxl import load_workbook


BODY = ["The June budget needs approval.", "Please verify the carryover before Friday."]
THREAD = [("Alex", "Confirm the June total."), ("Sam", "Verified $408.95 in B5.")]
CURRENCY = "$#,##0.00;[Red]($#,##0.00)"
SIDES = ("left", "right", "top", "bottom")


def check(condition, label):
    if not condition:
        raise ValueError(label)


def verify_comments(path):
    doc = Document(path)
    check([p.text for p in doc.paragraphs] == BODY, "document text")
    check([(m.author, m.text) for m in doc.comments] == THREAD, "comment text and authors")
    with ZipFile(path) as package:
        body = ET.fromstring(package.read("word/document.xml"))
        comments = ET.fromstring(package.read("word/comments.xml"))
        extensions = ET.fromstring(package.read("word/commentsExtended.xml"))

    def attribute(element, name):
        return next((v for k, v in element.attrib.items() if k.endswith("}" + name)), None)

    thread_id = attribute(comments[0], "id")
    ids = [attribute(c.find("{*}p"), "paraId") for c in comments]
    check(len(set(ids)) == 2 and None not in ids, "distinct comment paragraphs")
    info = {attribute(c, "paraId"): c for c in extensions}
    check(set(info) == set(ids) and all(attribute(c, "done") == "1" for c in extensions),
          "resolved comment and reply")
    check(attribute(info[ids[1]], "paraIdParent") == ids[0], "reply linked to comment")
    text, markers = "", []
    for node in body.iter():
        tag = node.tag.split("}")[-1]
        if tag == "t":
            text += node.text or ""
        elif tag in ("commentRangeStart", "commentRangeEnd", "commentReference"):
            markers.append((tag, attribute(node, "id"), len(text)))
    check(markers == [("commentRangeStart", thread_id, 4), ("commentRangeEnd", thread_id, 15),
                      ("commentReference", thread_id, 15)], "anchor and reference")
    return {"anchor": text[4:15], "messages": len(ids), "resolved": True}


def verify_workbook(path, workspace, detailed):
    book = load_workbook(path, rich_text=True)
    check(book.sheetnames == ["Summary"], "workbook sheets")
    sheet = book.active
    cached = load_workbook(path, data_only=True).active
    data = json.loads(workspace.read_text())
    [native] = data["sheets"]
    styles = native["cellStyles"]
    check(native["name"] == sheet.title, "workspace sheet")
    [thread] = data["document"]["attrs"]["comments"]
    check(thread["resolved"] and (thread["start"], thread["end"]) == (4, 15), "workspace anchor")
    check([(m["author"], m["text"]) for m in thread["messages"]] == THREAD, "workspace thread")
    check(["".join(run["text"] for run in p["content"])
           for p in data["document"]["content"]] == BODY, "workspace body")

    def border(key, side, style, color="21634A"):
        edge = getattr(sheet[key].border, side)
        saved = styles[key]["border"].get(side)
        check(getattr(edge, "style", None) == style, f"edge {key} {side}")
        if style:
            check(edge.color.rgb == "FF" + color, f"edge colour {key} {side}")
            check(saved == {"style": style, "color": "#" + color}, f"saved edge {key} {side}")
        else:
            check(saved is None, f"erased edge {key} {side}")

    for col in "ABCD":
        key = col + "1"
        cell = sheet[key]
        font, align = cell.font, cell.alignment
        check(font.name == "Georgia" and font.sz == 13 and font.bold and
              font.color.rgb == "FF165A40", f"heading {key}")
        check(align.horizontal == align.vertical == "center" and align.wrap_text, f"alignment {key}")
        check(cell.fill.patternType == "solid" and cell.fill.fgColor.rgb == "FFD6EFE3",
              f"heading fill {key}")
        border(key, "bottom", "mediumDashed")
        border(col + "5", "top", "mediumDashed")
        border(col + "5", "bottom", "double")

    for col in "BCD":
        for row in range(2, 6):
            key = f"{col}{row}"
            check(sheet[key].number_format == styles[key]["numFmt"] == CURRENCY, f"currency {key}")
    for key, formula, value in [("B5", "=SUM(B2:B4)", 408.95), ("C5", "=SUM(C2:C4)", 399),
                                ("D5", "=C5-B5", -9.95)]:
        check(sheet[key].value == native["cells"][key] == formula, f"formula {key}")
        check(math.isclose(cached[key].value, value, rel_tol=0, abs_tol=1e-10), f"cache {key}")

    hatch = sheet["B7"].fill
    check((hatch.patternType, hatch.fgColor.rgb, hatch.bgColor.rgb) ==
          ("lightUp", "FFFFC000", "FFFFF2CC"), "two-colour pattern")
    check(styles["B7"]["fill"] == {"type": "pattern", "pattern": "lightUp",
          "foreground": "#FFC000", "background": "#FFF2CC"}, "workspace pattern")
    for key, kind in [("B8", "linear"), ("B9", "path")]:
        fill = sheet[key].fill
        saved = styles[key]["fill"]
        check(fill.type == saved["type"] == kind, f"gradient {key}")
        stops = [(0, "FFFFFF"), (1, "0070C0")]
        if kind == "linear":
            check(fill.degree == saved["degree"] == 47, "gradient angle")
            stops.insert(1, (0.5, "00B050"))
        else:
            check(all(getattr(fill, k) == saved[k] == 0.5 for k in SIDES), "gradient centre")
        check([(s.position, s.color.rgb) for s in fill.stop] ==
              [(pos, "FF" + rgb) for pos, rgb in stops], f"gradient colours {key}")
        check(saved["stops"] == [{"position": p, "color": "#" + c} for p, c in stops],
              f"workspace stops {key}")
    for col in ("CDFG" if detailed else "CD"):
        for row in range(7, 10):
            for side in SIDES:
                key = f"{col}{row}"
                erased = (key, side) in (("C8", "right"), ("D8", "left"))
                border(key, side, None if erased else "double", "21634A" if col in "CD" else "000000")

    value = sheet["A8"].value
    check(str(value) == native["cells"]["A8"] == "Approved", "label")
    if detailed:
        first, second = value
        check(first.text == "App" and first.font.b and first.font.color.rgb == "FF165A40",
              "formatted characters")
        check(isinstance(second, str) and second == "roved" and not sheet["A8"].font.bold,
              "unchanged characters")
        check(styles["A8"]["_richText"] == [
            {"text": "App", "style": {"bold": True, "color": "#165A40"}},
            {"text": "roved", "style": {}}], "workspace character styles")
    else:
        check(isinstance(value, str), "original label")
    return {"B5": cached["B5"].value, "C5": cached["C5"].value, "D5": cached["D5"].value,
            "A8": str(value), "formattedPrefix": "App" if detailed else ""}


def verify(folder):
    files = [folder / "June formats.docx"] + [
        folder / f"June {name}.{ext}" for name in ("formats", "details") for ext in ("xlsx", "folio")]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}

    before = hashes()
    result = {"comments": verify_comments(files[0]),
              "original": verify_workbook(files[1], files[2], False),
              "reopened": verify_workbook(files[3], files[4], True)}
    check(hashes() == before, "files changed during readback")
    return {**result, "sha256": before}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    print(json.dumps(verify(parser.parse_args().folder), indent=2))
