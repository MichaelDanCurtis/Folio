"""Check the two XLSX files produced by sheet_format_roundtrip_test.dart."""

from pathlib import Path

from openpyxl import load_workbook

FORMATS = Path(__file__).resolve().parents[2] / "build/verification/cell-formats"
PATTERNS = (
    "darkGray", "mediumGray", "lightGray", "gray125", "gray0625",
    "darkHorizontal", "darkVertical", "darkDown", "darkUp", "darkGrid",
    "darkTrellis", "lightHorizontal", "lightVertical", "lightDown", "lightUp",
    "lightGrid", "lightTrellis",
)
LINES = (
    "thin", "medium", "thick", "dashed", "dotted", "double", "hair",
    "mediumDashed", "dashDot", "mediumDashDot", "dashDotDot",
    "mediumDashDotDot", "slantDashDot",
)


def verify(path, edited):
    book = load_workbook(path)
    try:
        sheet = book.active
        for column in ("A", "B"):
            for row in range(1, 20):
                cell = sheet[f"{column}{row}"]

                def check(value, expected):
                    if value != expected:
                        raise ValueError(
                            f"{path.name} {cell.coordinate} expected {expected!r}, got {value!r}"
                        )

                check(cell.font.italic, True)
                check(cell.font.bold, edited and cell.coordinate == "A19")
                check(cell.number_format, "0.0000")
                if row <= len(LINES):
                    edge = cell.border.bottom
                    check(edge.style, LINES[row - 1])
                    check(edge.color.rgb, "FFAB196A")
                fill = cell.fill
                if row <= len(PATTERNS):
                    check(fill.patternType, PATTERNS[row - 1])
                    check(fill.fgColor.rgb, "FF00506A")
                    check(fill.bgColor.rgb, "FFD1F1F4")
                else:
                    check(
                        [(s.position, s.color.rgb) for s in fill.stop],
                        [(0, "FF051224"), (.375, "FFFFEEDD"), (1, "FF008855")],
                    )
                    if row == 18:
                        check((fill.type, fill.degree), ("linear", 37.5))
                    else:
                        check(fill.type, "path")
                        check(
                            (fill.left, fill.right, fill.top, fill.bottom),
                            (.25, .75, .125, .875),
                        )
        print(f"{path.name} passed on 38 cells, 17 patterns, 13 lines and two gradients")
    finally:
        book.close()


if __name__ == "__main__":
    verify(FORMATS / "catalog.xlsx", False)
    verify(FORMATS / "edited.xlsx", True)
