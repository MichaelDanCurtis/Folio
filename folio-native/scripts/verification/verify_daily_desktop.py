"""Check only the synthetic native save, recovery, worksheet and PDF samples."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re

from docx import Document
from openpyxl import load_workbook
from pypdf import PdfReader

from verify_daily_workflow import require


def verify(root):
    def hashes():
        return {
            p.name: hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sorted(root.iterdir()) if p.is_file()
        }

    before = hashes()
    expected = {
        "First draft": "We received the budget.",
        "Relocated sample": "We received the budget.",
        "Budget report": "We received the budget. External edit.",
        "Local report": "We received the budget. Local edit. Saved. Verified.",
        "Proofing check": "We use foliotestword. We use testbudgetword.",
    }
    for title, text in expected.items():
        doc = Document(root / f"{title}.docx")
        require([p.text for p in doc.paragraphs] == [text], f"{title} text")
    require(before["First draft.docx"] == before["Relocated sample.docx"], "Moved file changed")

    for title, revised in (("Operating budget", False), ("Revised budget", True)):
        for cached in (False, True):
            book = load_workbook(root / f"{title}.xlsx", data_only=cached)
            try:
                require(book.sheetnames == (["Sheet 1", "Sheet 2"] if revised else ["Sheet 1"]),
                        f"{title} sheets")
                require(list(book.worksheets[0].values) == [(15000, 12000, 3000 if cached else "=A1-B1")],
                        f"{title} original values")
                if revised:
                    require(list(book.worksheets[1].values) == [("Plan, Q1", 25, 30 if cached else "=B1+5")],
                            "Save after restart did not reach the new workbook")
            finally:
                book.close()

    sheet = root / "Sheet 2.csv"
    require(sheet.read_bytes().startswith(b'\xef\xbb\xbf"Plan, Q1",'), "CSV BOM or quoting")
    with sheet.open(encoding="utf-8-sig", newline="") as f:
        require(list(csv.reader(f)) == [["Plan, Q1", "15", "20"]], "CSV before second save")

    require(not list(root.glob("*.folio.folio")), "Save dialog doubled the extension")
    workspace = json.loads((root / "Untitled workspace.folio").read_text(encoding="utf-8"))
    require(workspace["document"]["content"] == [
        {"type": "paragraph", "content": [{"type": "text", "text": "Recovery draft."}]}
    ], "Recovery text")
    require([s["name"] for s in workspace["sheets"]] == ["Sheet 1"], "Recovery sheets")

    pdf = PdfReader(root / "Contents.pdf")
    require(len(pdf.pages) == 1, "Contents page count")
    text = pdf.pages[0].extract_text()
    for heading in ("Method", "A longer sampling section", "Notes"):
        require(f"{heading} 1" in text and text.count(heading) == 2, f"Missing heading {heading}")
    require(len(re.findall(r"\.{10,}", text)) == 3, "Expected three runs of leader dots")
    require(hashes() == before, "Reader changed the evidence")
    return {"documents": len(expected), "workbooks": 2, "csvRows": 1, "recovered": True,
            "contentsLeaders": 3, "sha256": before}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="The synthetic Desktop evidence directory")
    args = parser.parse_args()
    print(json.dumps(verify(args.directory), indent=2))
