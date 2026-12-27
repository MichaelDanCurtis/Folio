using DocumentFormat.OpenXml.Packaging;
using S = DocumentFormat.OpenXml.Spreadsheet;
using W = DocumentFormat.OpenXml.Wordprocessing;

// Exercise the SDK's own writers. This is an interchange test, not a desktop
// Office comparison. Keep the originals immutable and refuse reused output.
internal static class DailyCopies
{
    public static string[] Make(string source, string output)
    {
        if (Directory.Exists(output) || File.Exists(output))
            throw new IOException("Choose a fresh output directory.");
        Directory.CreateDirectory(output);
        var report = Path.Combine(output, "Edited.docx");
        var budget = Path.Combine(output, "Edited.xlsx");
        File.Copy(Path.Combine(source, "Report.docx"), report);
        File.Copy(Path.Combine(source, "Budget.xlsx"), budget);
        using (var doc = WordprocessingDocument.Open(report, true))
        {
            var main = doc.MainDocumentPart!;
            var body = main.Document?.Body ?? throw new InvalidDataException("Missing report body.");
            var paragraph = body.Elements<W.Paragraph>()
                .Single(p => p.InnerText == "Confirm December invoices.");
            var run = paragraph.Elements<W.Run>().Single();
            run.GetFirstChild<W.Text>()!.Text = "Confirm December invoices and receipts.";
            var comments = main.WordprocessingCommentsPart!.Comments!;
            if (comments.Elements<W.Comment>().Single().Id?.Value != "0")
                throw new InvalidDataException("Expected the original review comment.");
            comments.Append(new W.Comment(new W.Paragraph(new W.Run(new W.Text("Include receipts."))))
            {
                Id = "1", Author = "Finance", Initials = "F",
                Date = new DateTime(2026, 12, 27, 0, 0, 0, DateTimeKind.Utc)
            });
            run.InsertBeforeSelf(new W.CommentRangeStart { Id = "1" });
            paragraph.Append(new W.CommentRangeEnd { Id = "1" });
            paragraph.Append(new W.Run(new W.CommentReference { Id = "1" }));
            comments.Save();
            main.Document.Save();
        }

        using (var doc = SpreadsheetDocument.Open(budget, true))
        {
            var part = doc.WorkbookPart!;
            S.Worksheet Sheet(string name)
            {
                var workbook = part.Workbook ?? throw new InvalidDataException("Missing workbook.");
                var sheet = workbook.Descendants<S.Sheet>().Single(s => s.Name?.Value == name);
                return ((WorksheetPart)part.GetPartById(sheet.Id!.Value!)).Worksheet
                    ?? throw new InvalidDataException($"Missing worksheet {name}.");
            }
            var sales = Sheet("Sales");
            var filter = sales.Elements<S.AutoFilter>().Single();
            filter.RemoveAllChildren<S.FilterColumn>();
            foreach (var row in sales.Descendants<S.Row>())
                row.Hidden = null;
            var actual = sales.Descendants<S.Cell>().Single(c => c.CellReference?.Value == "C13");
            if (actual.CellValue?.Text != "21200")
                throw new InvalidDataException("Unexpected December amount.");
            actual.CellValue = new S.CellValue("21300");
            // Preserve unrelated extension data. The new filter must override
            // Folio's previous saved record of which rows were filtered.
            sales.Save();
            var summary = Sheet("Summary");
            var formulas = summary.Descendants<S.Cell>().Where(c => c.CellFormula != null).ToList();
            if (formulas.Count != 39)
                throw new InvalidDataException("Expected 39 summary formulas.");
            foreach (var cell in formulas)
                cell.CellValue = null;
            summary.Save();
        }
        return [report, budget];
    }
}
