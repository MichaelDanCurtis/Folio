#!/usr/bin/env python3
"""Exercise the real AppKit cell transfer on a private, disposable pasteboard."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / "macos/Runner/MainFlutterWindow.swift").read_text()
swift = source[source.index("enum FolioCellPasteboard {"):source.index("enum FolioKeyboardEvent {")]
swift += (root / "macos/Runner/FolioRichClipboard.swift").read_text() + "\n"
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
typealias Rich = FolioRichClipboard
let transferred = try Rich.decodeRTF(board.data(forType:.rtf)!)
precondition(transferred.text == text)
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
let richText = "Résumé 🧭\t123\nApril"
let markup = "<strong>Résumé 🧭</strong>\t123<br>April"
let rich: [String:Any] = ["token":"opaque-id","text":richText,"html":markup,
    "runs":[["text":"Résumé 🧭","bold":true,"font":"Helvetica","size":14,
             "underline":true,"color":"#112233","background":"#FEEDAA"],
            ["text":"\t123\n","italic":true],["text":"April","strike":true,
             "link":"https://example.com/report"]]]
let count = try Rich.write(rich,to:board)
let item = try Rich.read(from:board,plain:false)!
precondition(item["html"] as? String == markup && item["token"] as? String == "opaque-id")
precondition(item["text"] as? String == richText && item["generation"] as? Int == count)
precondition(board.string(forType:Cells.cellType) == nil && board.pasteboardItems?.count == 1)
let flat = try Rich.read(from:board,plain:true)!
precondition(flat.count == 2 && flat["text"] as? String == richText)
let richBytes = board.data(forType:.rtf)!
func rtfOnly(_ data:Data) {
  let item=NSPasteboardItem()
  item.setData(data,forType:.rtf)
  board.clearContents()
  precondition(board.writeObjects([item]))
}
rtfOnly(richBytes)
let decoded=try Rich.read(from:board,plain:false)!
let decodedRuns=decoded["runs"] as! [[String:Any]]
precondition(decoded["text"] as? String == richText)
precondition(decodedRuns.first!["bold"] as? Bool == true)
precondition(decodedRuns.first!["underline"] as? Bool == true)
precondition(decodedRuns.first!["size"] as? Double == 14)
precondition(decodedRuns.first!["color"] as? String == "#112233")
precondition(decodedRuns.first!["background"] as? String == "#FEEDAA")
precondition(decodedRuns.contains { $0["italic"] as? Bool == true })
precondition(decodedRuns.last!["strike"] as? Bool == true)
precondition(decodedRuns.last!["link"] as? String == "https://example.com/report")
let tsvFromRich=try Cells.read(from:board)
precondition(tsvFromRich?["rtfText"]==richText)
let plainRTF=try Rich.read(from:board,plain:true)
precondition(plainRTF?["text"] as? String==richText && plainRTF?["runs"]==nil)
let rawRTF=Data("{\\rtf1\\ansi\\b First\\b0\\tab Second\\par Last\\tab =2+3}".utf8)
rtfOnly(rawRTF)
let fromOutside=try Cells.read(from:board)
precondition(fromOutside?["rtfText"] == "First\tSecond\nLast\t=2+3")
let oldCount=board.changeCount
do {
  _=try Rich.write(["token":"invalid","text":"not a complete item"],to:board)
  fatalError("Incomplete copy must not clear the pasteboard")
} catch is Cells.Failure {}
precondition(oldCount==board.changeCount)
for bad in [Data("plain".utf8), Data("{\\rtf1\\ansi\\object bad}".utf8),
            Data("{\\rtf1\\ansi\\pict bad}".utf8),Data(repeating:0,count:2_000_001)] {
  rtfOnly(bad)
  do {
    _=try Rich.read(from:board,plain:false)
    fatalError("Rejected RTF should not replace a selection")
  } catch is Cells.Failure {}
}
let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:16,pixelsHigh:8,bitsPerSample:8,
  samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.calibratedRGB,bytesPerRow:0,bitsPerPixel:0)!
bitmap.setColor(NSColor(calibratedRed:1,green:0,blue:0,alpha:1),atX:5,y:4)
let png=bitmap.representation(using:.png,properties:[:])!
let pictureCount=try Rich.write(["text":"[Image]","html":"<span>[Image]</span>","token":"pic",
    "runs":[["text":"[Image]"]],"picture":png],to:board)
let received = try Rich.read(from:board,plain:false)!
precondition(received["generation"] as? Int == pictureCount && received["picture"] as? Data == png)
precondition(board.data(forType:.png)==png)
let plainPicture=try Rich.read(from:board,plain:true)!
precondition(plainPicture["picture"]==nil && plainPicture["text"] as? String=="[Image]")
for type in [NSPasteboard.PasteboardType.png,.tiff] {
  board.clearContents()
  let image=NSPasteboardItem()
  let bytes = type == .png ? png : bitmap.representation(using:.tiff,properties:[:])!
  precondition(image.setData(bytes,forType:type))
  precondition(board.writeObjects([image]))
  let input = try Rich.read(from:board,plain:false)!
  let converted=NSBitmapImageRep(data:input["picture"] as! Data)!
  precondition(converted.pixelsWide==16 && converted.pixelsHigh==8)
  let red = converted.colorAt(x:5,y:4)!.usingColorSpace(.sRGB)!
  precondition(red.alphaComponent == 1 && red.redComponent > 0.9 && red.greenComponent < 0.2)
  let plain=try Rich.read(from:board,plain:true)
  precondition(plain==nil)
}
for bad in [Data("No PNG".utf8),Data(repeating:1,count:10*1024*1024+1)] {
  board.clearContents()
  precondition(board.setData(bad,forType:.png))
  do {
    _ = try Rich.read(from:board,plain:false)
    fatalError("Refuse invalid and oversize pictures")
  } catch is Cells.Failure {}
}
print("Cell, document and picture transfer verified on private macOS pasteboards.")
'''
with tempfile.TemporaryDirectory(prefix="folio-private-board-") as directory:
    script = Path(directory) / "main.swift"
    script.write_text("import Cocoa\n" + swift + checks)
    subprocess.run(["swift", str(script)], check=True)
