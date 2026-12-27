#!/usr/bin/env python3
"""Exercise the real AppKit cell transfer on a private, disposable pasteboard."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "macos/Runner/MainFlutterWindow.swift").read_text()
swift = source[source.index("enum FolioCellPasteboard {"):source.index("enum FolioKeyboardEvent {")]
checks = r'''
let test = ["FOLIO_PRIVATE_CLIPBOARD":"1", "FOLIO_TEST_DATA":"/tmp/folio-test"]
let session = FolioCellClipboardSession(environment: test)
let other = FolioCellClipboardSession(environment: test)
let board = session.board
precondition(board.name != NSPasteboard.general.name)
precondition(other.board.name != board.name)
for env in [[:], ["FOLIO_PRIVATE_CLIPBOARD":"1"], ["FOLIO_TEST_DATA":"/tmp/folio-test"]] {
  precondition(FolioCellClipboardSession(environment:env).board.name == NSPasteboard.general.name)
}
typealias Cells = FolioCellPasteboard
let html = "<table><tr><td>🐦&amp;B</td></tr></table>"
let text = "🐦&B\t\"One\nTwo\""
let input = ["token": "folio-test-snapshot", "text": text, "html": html]
try Cells.write(input, to: board)
let unrelated = try Cells.read(from: other.board)
precondition(unrelated == nil)
precondition(board.pasteboardItems?.count == 1)
precondition(board.string(forType: .string) == text)
precondition(board.string(forType: .tabularText) == text)
precondition(board.data(forType: .html) == Data(html.utf8))
let snapshot = try Cells.read(from: board)
precondition(snapshot == ["token": input["token"]!, "text": text])
do {
  try Cells.write(["text": "incomplete"], to: board)
  fatalError("Missing token should leave private board intact")
} catch is Cells.Failure {}
let previous = try Cells.read(from: board)
precondition(snapshot == previous)
func external(_ values: [(NSPasteboard.PasteboardType, String)]) throws -> [String:String]? {
  let item = NSPasteboardItem()
  for (format, value) in values { item.setString(value, forType: format) }
  board.clearContents()
  precondition(board.writeObjects([item]))
  return try Cells.read(from: board)
}
let table = try external([(.html,html),(.string,"flattened")])
precondition(table == ["html":html,"text":"flattened"])
let tsv = try external([(.tabularText,text),(.html,html),(.string,"flattened")])
precondition(tsv == ["text":text])
let htmlOnly = try external([(.html,html)])
precondition(htmlOnly == ["html":html])
let large = String(repeating:"🐦", count:500001)
let fallback = try external([(.html,large),(.string,"plain")])
precondition(fallback == ["text":"plain"])
do {
  _ = try external([(.html,large)])
  fatalError("Oversize HTML should not be returned")
} catch is Cells.Failure {}
let first = NSPasteboardItem()
first.setString("unrelated",forType:.string)
let second = NSPasteboardItem()
second.setString("unrelated-token",forType:Cells.cellType)
board.clearContents()
precondition(board.writeObjects([first,second]))
let separate = try Cells.read(from:board)
precondition(separate == ["text":"unrelated"])
print("Cell transfer verified on a private macOS pasteboard.")
'''
with tempfile.TemporaryDirectory(prefix="folio-private-board-") as directory:
    script = Path(directory) / "main.swift"
    script.write_text("import Cocoa\n" + swift + checks)
    subprocess.run(["swift", str(script)], check=True)
