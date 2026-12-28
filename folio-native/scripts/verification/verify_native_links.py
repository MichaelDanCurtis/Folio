"""Read back the Garden links exercise without using Folio or opening URLs."""

import argparse
import base64
import hashlib
import json
from pathlib import Path

from docx import Document
from docx.oxml.ns import qn

from verify_native_home import check, verify_book


WEB = "https://example.org/reports?q=deck&year=2026"
MAIL = "mailto:office@example.org"
SITE = "https://example.org/garden"
LINKS = [
    ("Budget and forecast", "#_Order_summary", "Jump to the order summary"),
    ("survey", WEB, "Site survey & results"),
    ("Contact", MAIL, "Email the garden team"),
    (" the office", MAIL, "Email the garden team"),
    ("Project", "#_Order_summary", "Open order summary"),
    ("Return to introduction", "#_Garden_links", "Back to the report title"),
]
HEADINGS = {"_Order_summary": "Order summary", "_Garden_links": "Garden links"}


def runs(node):
    if node.get("type") == "text":
        yield node
    for child in node.get("content", []):
        yield from runs(child)


def links(paragraphs):
    return [(link.text, link.url or "#" + link.fragment,
             link._element.get(qn("w:tooltip")))
            for paragraph in paragraphs for link in paragraph.hyperlinks]


def targets(part):
    return sorted(rel.target_ref for rel in part.rels.values() if rel.is_external)


def verify_document(path, workspace, initial):
    check(base64.b64decode(workspace["officePackages"][workspace["officeDocument"]["packageId"]],
                           validate=True) == path.read_bytes(), "embedded Word file")
    doc = Document(path)
    saved = workspace["document"]
    source = initial["document"]["content"]

    def text(node):
        return "".join(r["text"] for r in runs(node))

    body = [text(p) for p in source if p["type"] != "table"]
    check(len(body) == 22 and [p.text for p in doc.paragraphs] == body, "document text")
    check([text(p) for p in saved["content"]] == [text(p) for p in source], "workspace text")
    table, = doc.tables
    cells = [c for row in table.rows for c in row.cells]
    check([c.text for c in cells] == ["Project", "Planned", "Actual", "Deck", "450", "413",
                                       "Rail", "150", "147"], "table text")
    check(links(doc.paragraphs) == LINKS[:4] + LINKS[-1:], "body destinations and tips")
    check(links([p for c in cells for p in c.paragraphs]) == LINKS[4:5], "table destination")
    header = doc.sections[0].header
    check(links(header.paragraphs) == [("Garden team", SITE, "Garden team website")], "header")
    check(targets(doc.part) == sorted([WEB, MAIL]) and targets(header.part) == [SITE],
          "separate body and header relationship targets, with old site removed")

    original = {r["text"]: [m for m in r.get("marks", []) if m["type"] != "link"]
                for r in runs(initial["document"])}
    found = []
    for r in runs(saved):
        marks = r.get("marks", [])
        check([m for m in marks if m["type"] != "link"] == original.get(r["text"]),
              "workspace direct formats")
        for mark in marks:
            if mark["type"] == "link":
                found.append((r["text"], mark["attrs"]["href"], mark["attrs"]["tooltip"]))
    check(found == LINKS, "workspace links and tips")
    survey = doc.paragraphs[4].hyperlinks[0].runs[0]
    contact, suffix = [h.runs[0] for h in doc.paragraphs[5].hyperlinks]
    check(survey.italic and contact.bold and str(contact.font.color.rgb) == "B01D3E"
          and not suffix.bold, "italic survey and mixed red bold email label")

    marks = doc._element.xpath(".//w:bookmarkStart")
    stops = doc._element.xpath(".//w:bookmarkEnd")
    check(len(marks) == len(stops) == 2, "two complete bookmarks")
    check({m.get(qn("w:name")) for m in marks} == set(HEADINGS), "heading names")
    for start in marks:
        stop, = [n for n in stops if n.get(qn("w:id")) == start.get(qn("w:id"))]
        parent = start.getparent()
        check(stop.getparent() is parent and parent.index(stop) > parent.index(start), "mark order")
        label = "".join(t.text for child in list(parent)[parent.index(start)+1:parent.index(stop)]
                        for t in child.iter(qn("w:t")))
        check(label == HEADINGS[start.get(qn("w:name"))], "marked heading")
    check({b["name"]: (b["start"], b["end"]) for b in saved["attrs"]["bookmarks"]}
          == {"_Garden_links": (0, 12), "_Order_summary": (618, 631)}, "workspace bookmark ranges")
    return {"bodyParagraphs": len(body), "tableCells": len(cells), "headings": HEADINGS,
            "linkedRuns": found, "header": links(header.paragraphs)}


def verify(folder):
    paths = [folder / f"Garden links.{suffix}" for suffix in ("docx", "xlsx", "folio")]
    paths.append(folder / "before-Garden-links.folio")

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}

    before = hashes()
    saved, initial = [json.loads(p.read_text()) for p in paths[2:]]
    result = {"document": verify_document(paths[0], saved, initial),
              "workbook": verify_book(paths[1], saved)}
    check(hashes() == before, "files changed during readback")
    return {**result, "sha256": before}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    args = parser.parse_args()
    print(json.dumps(verify(args.folder), indent=2))
