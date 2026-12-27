"""Read the M1 synthetic exports independently. Never save the originals."""

import argparse
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile

from docx import Document
from openpyxl import load_workbook
from pypdf import PdfReader

MONTHS = (
    "January February March April May June July August September October November December"
).split()
PLAN = {"Sales": 20000, "Payroll": 10000, "Facilities": 4000, "Other": 1000}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def report(directory):
    document = Document(directory / "Report.docx")
    intro, *paragraphs = document.paragraphs
    require(intro.text == "We received the budget.", "Misspelling or unexpected first line")
    require("".join(run.text for run in intro.runs if run.bold) == "received", "Bold correction")
    comments = list(document.comments)
    require(len(comments) == 1 and comments[0].author == "Reviewer"
            and comments[0].text == "Check the sales figures.", "Review comment")
    comment_id = str(comments[0].comment_id)
    require(intro._p.xpath("w:commentRangeStart/@w:id") == [comment_id] and
            intro._p.xpath("w:commentRangeEnd/@w:id") == [comment_id], "Comment range")
    anchor = intro._p.xpath("w:commentRangeStart/following-sibling::w:r[1]/w:t/text()")
    require(anchor == ["received"], "Comment must point at the corrected word")
    require(len(document.tables) == 12 and len(paragraphs) == 60, "Report structure")
    pdf = PdfReader(directory / "Report.pdf", strict=True)
    require(len(pdf.pages) == 12, "PDF page count")
    for i, month in enumerate(MONTHS):
        title, summary, followup, first, second = paragraphs[5 * i: 5 * i + 5]
        require(title.text == f"{month} operating review" and title.style.name == "Heading 1", month)
        require(bool(title.paragraph_format.page_break_before) == (i != 0), f"{month} break")
        net = 5000 - 200 * (i + 1)
        require(summary.text.startswith(f"Net income was {net} dollars."), f"{month} net")
        require(followup.text == "Follow-up" and first.text == f"Confirm {month} invoices."
                and second.text == "Review staffing costs.", f"{month} tasks")
        for item in (first, second):
            require(item._p.xpath(".//w:numPr/w:numId/@w:val"), f"{month} list")
        expected = [["Category", "Planned", "Actual"]] + [
            [category, str(amount), str(amount + (i + 1) * 100)] for category, amount in PLAN.items()
        ]
        actual = [[cell.text for cell in row.cells] for row in document.tables[i].rows]
        require(actual == expected, f"{month} table")
        text = " ".join(pdf.pages[i].extract_text().split())
        for segment in (title.text, summary.text, first.text, second.text,
                        *(" ".join(row) for row in expected)):
            require(segment in text, f"{month} PDF missing {segment!r}")
        require(text.count("•") == 2 and f"• {first.text}" in text and f"• {second.text}" in text,
                f"{month} PDF list markers")
        require(text.count("operating review") == 1, f"{month} PDF page boundary")
    return {"pages": 12, "tables": 12, "listItems": 24, "pdfListMarkers": 24, "comments": 1}


def budget(directory):
    path = directory / "Budget.xlsx"
    book = load_workbook(path)
    values = load_workbook(path, data_only=True)
    try:
        require(book.sheetnames == ["Summary", *PLAN], "Sheet names and order")
        sales = book["Sales"]
        require(sales.auto_filter.ref == "A1:C13", "Sales filter coverage")
        criteria = sales.auto_filter.filterColumn
        require(len(criteria) == 1 and criteria[0].colId == 0 and
                set(criteria[0].filters.filter) == {"1", "2", "3"}, "First-quarter filter")
        require([r for r in range(1, 14) if sales.row_dimensions[r].hidden] == list(range(5, 14)),
                "Sales hidden rows")
        rules = sales.data_validations.dataValidation
        require(len(rules) == 1, "Sales validation count")
        rule = rules[0]
        require((str(rule.sqref), rule.type, rule.formula1, rule.formula2, rule.errorStyle,
                 rule.showErrorMessage) == ("B2:B13", "whole", "1", "100000", "stop", True),
                "Sales input rule")
        formulas, cached = book["Summary"], values["Summary"]
        for r, month in enumerate(MONTHS, 2):
            require(formulas[f"A{r}"].value == month, f"Summary month {r}")
            for sheet, plan in PLAN.items():
                source = [book[sheet].cell(r, col).value for col in range(1, 4)]
                require(source == [r - 1, plan, plan + (r - 1) * 100], f"{sheet} row {r}")
            for col in ("B", "C"):
                formula = "=" + "-".join(f"{name}!{col}{r}" for name in PLAN)
                require(formulas[f"{col}{r}"].value == formula, f"Summary {col}{r}")
            require(formulas[f"D{r}"].value == f"=C{r}-B{r}", f"Variance formula {r}")
            variance = -200 * (r - 1)
            require([cached.cell(r, col).value for col in range(2, 5)]
                    == [5000, 5000 + variance, variance], f"Cached net and variance {r}")
        for col, formula, amount in (
            ("B", "=SUM(B2:B13)", 60000),
            ("C", "=SUM(C2:C13)", 44400),
            ("D", "=C14-B14", -15600),
        ):
            require(formulas[f"{col}14"].value == formula and cached[f"{col}14"].value == amount,
                    f"Annual {col} formula and result")
        return {"sheets": 5, "formulasChecked": 39, "annualNet": 44400, "variance": -15600}
    finally:
        book.close()
        values.close()


def verify(directory):
    paths = [directory / name for name in ("Report.docx", "Budget.xlsx", "Report.pdf")]

    def hashes():
        return {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}

    before = hashes()
    for path in paths[:2]:
        with ZipFile(path) as archive:
            require(archive.testzip() is None, f"{path.name} checksum")
    results = {"report": report(directory), "budget": budget(directory), "sha256": before}
    require(hashes() == before, "Reader changed the evidence")
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="The FOLIO_DAILY_OUTPUT directory")
    args = parser.parse_args()
    print(json.dumps(verify(args.directory), indent=2))
