"""Read the synthetic connected-report exports without rewriting either file."""
import argparse
import hashlib
import json
from pathlib import Path

from docx import Document
from openpyxl import load_workbook


def verify(root):
    paths = {ext: root / f"Connected.{ext}" for ext in ("docx", "xlsx", "folio")}
    doc = Document(paths["docx"])
    formulas = load_workbook(paths["xlsx"], data_only=False)
    values = load_workbook(paths["xlsx"], data_only=True)
    try:
        sheet = formulas.active.title
        rows = list(values[sheet].values)
        assert rows == [("Plan", "Actual", "Variance"), (15000, 14500, 500)], rows
        assert formulas[sheet]["C2"].value == "=A2-B2"
        assert rows[1][0] - rows[1][1] == rows[1][2]
        assert [p.text for p in doc.paragraphs] == [
            f"The revised variance is 500 ({sheet}!C2).",
            "Keep this line.",
            f"Plan and actuals — {sheet}!A1:C2",
        ]
        assert len(doc.tables) == 1
        actual = [[c.text for c in row.cells] for row in doc.tables[0].rows]
        assert actual == [[str(int(v)) if isinstance(v, (float, int)) else v
                           for v in row] for row in rows], actual
    finally:
        formulas.close()
        values.close()
    return {
        "sheet": sheet, "source": "A1:C2", "formula": "=A2-B2",
        "variance": rows[1][2], "wordTable": actual,
        "sha256": {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                   for p in paths.values()},
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    print(json.dumps(verify(parser.parse_args().directory), indent=2))
