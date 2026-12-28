import Cocoa
import ImageIO

/// Exchange text on one AppKit item. Rich document data only crosses the
/// channel as selected text and a small allow-list of formatting attributes.
/// HTML is parsed in Dart. Never hand untrusted HTML to a web renderer.
enum FolioRichClipboard {
  typealias Failure = FolioCellPasteboard.Failure
  static let documentType = NSPasteboard.PasteboardType("com.folio.native.document-token")
  static let limit = 2_000_000
  static let maxRuns = 20_000
  private static let pictureLimit = 10 * 1024 * 1024
  private static let jpeg = NSPasteboard.PasteboardType("public.jpeg")
  private static let gif = NSPasteboard.PasteboardType("com.compuserve.gif")

  private static func pictureType(_ data: Data) -> NSPasteboard.PasteboardType? {
    if data.starts(with: [137,80,78,71,13,10,26,10]) { return .png }
    if data.starts(with: [255,216,255]) { return jpeg }
    if data.starts(with: "GIF89a".utf8) || data.starts(with: "GIF87a".utf8) { return gif }
    return nil
  }

  /// A direct image representation only. Do not follow HTML, file promises
  /// or URLs. The engine verifies the complete first frame before editing.
  private static func picture(_ item: NSPasteboardItem) throws -> Data? {
    for type in [NSPasteboard.PasteboardType.png, jpeg, gif, .tiff] where item.types.contains(type) {
      guard let bytes = item.data(forType: type), bytes.count <= pictureLimit else {
        throw Failure("Paste a picture smaller than 10 MB.")
      }
      if type != .tiff {
        guard pictureType(bytes) == type else { throw Failure("The clipboard picture is damaged.") }
        return bytes
      }
      // Screenshots and Preview commonly supply TIFF only. Inspect dimensions
      // and type before asking ImageIO to convert a single frame to PNG.
      guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
            CGImageSourceGetType(source) as String? == "public.tiff",
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
            let width = info[kCGImagePropertyPixelWidth] as? Int,
            let height = info[kCGImagePropertyPixelHeight] as? Int,
            (1...32768).contains(width), (1...32768).contains(height),
            width * height <= 32 * 1024 * 1024 else {
        throw Failure("Paste a smaller PNG, JPEG or GIF picture.")
      }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        kCGImageSourceCreateThumbnailWithTransform: true,
      ]
      let data = NSMutableData()
      guard let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
        throw Failure("The clipboard picture could not be read.")
      }
      CGImageDestinationAddImage(dest, frame, nil)
      guard CGImageDestinationFinalize(dest), data.length <= pictureLimit else {
        throw Failure("Paste a smaller PNG, JPEG or GIF picture.")
      }
      return data as Data
    }
    return nil
  }

  private static func color(_ value: Any?) -> NSColor? {
    guard let s = value as? String, s.count == 7, s.first == "#",
          let n = Int(s.dropFirst(), radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
                   blue: CGFloat(n & 255) / 255, alpha: 1)
  }

  private static func hex(_ value: Any?) -> String? {
    guard let c = (value as? NSColor)?.usingColorSpace(.sRGB), c.alphaComponent > 0 else { return nil }
    return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                  Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
  }

  private static func attributes(_ run: [String: Any]) -> [NSAttributedString.Key: Any] {
    var result = [NSAttributedString.Key: Any]()
    let points = CGFloat((run["size"] as? NSNumber)?.doubleValue ?? 11)
    let size = points.isFinite && (1...1638).contains(points) ? points : 11
    let family = run["font"] as? String ?? "Aptos"
    let manager = NSFontManager.shared
    var font = manager.font(withFamily: family, traits: [], weight: 5, size: size)
      ?? NSFont(name: "Helvetica", size: size) ?? NSFont.systemFont(ofSize: size)
    if run["bold"] as? Bool == true { font = manager.convert(font, toHaveTrait: .boldFontMask) }
    if run["italic"] as? Bool == true { font = manager.convert(font, toHaveTrait: .italicFontMask) }
    result[.font] = font
    if run["underline"] as? Bool == true { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
    if run["strike"] as? Bool == true { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
    result[.foregroundColor] = color(run["color"])
    result[.backgroundColor] = color(run["background"]) ?? color(run["wordShading"])
    if let href = run["link"] as? String, let url = URL(string: href),
       let scheme = url.scheme?.lowercased(), ["https", "http", "mailto"].contains(scheme) {
      result[.link] = url
    }
    if let align = run["align"] as? String {
      let style = NSMutableParagraphStyle()
      switch align {
      case "center": style.alignment = .center
      case "right": style.alignment = .right
      case "justify": style.alignment = .justified
      default: style.alignment = .left
      }
      result[.paragraphStyle] = style
    }
    return result
  }

  static func rtf(_ text: String, runs: [[String: Any]]? = nil) -> Data? {
    guard !text.isEmpty, text.utf8.count <= limit else { return nil }
    let string = NSMutableAttributedString()
    if let runs {
      guard runs.count <= maxRuns else { return nil }
      for run in runs {
        guard let s = run["text"] as? String, string.length + s.utf16.count <= limit else { return nil }
        string.append(NSAttributedString(string: s, attributes: attributes(run)))
      }
      guard string.string == text else { return nil }
    } else {
      string.append(NSAttributedString(string: text, attributes: attributes([:])))
    }
    guard let data = string.rtf(from: NSRange(location: 0, length: string.length), documentAttributes: [:]),
          data.count <= limit else { return nil }
    return data
  }

  static func write(_ args: [String: Any]?, to board: NSPasteboard) throws -> Int {
    guard let text = args?["text"] as? String, !text.isEmpty, text.utf8.count <= limit,
          let token = args?["token"] as? String, !token.isEmpty, token.utf8.count <= 128,
          let html = args?["html"] as? String, html.utf8.count <= limit,
          let runs = args?["runs"] as? [[String: Any]], runs.count <= maxRuns else {
      throw Failure("Copy a smaller selection of text.")
    }
    let item = NSPasteboardItem()
    guard item.setString(text, forType: .string),
          item.setString(token, forType: documentType),
          item.setData(Data(html.utf8), forType: .html) else {
      throw Failure("The selection could not be prepared.")
    }
    if let data = rtf(text, runs: runs) { item.setData(data, forType: .rtf) }
    if let picture = args?["picture"] as? Data {
      guard picture.count <= pictureLimit, let type = pictureType(picture),
            item.setData(picture, forType: type) else {
        throw Failure("The picture could not be copied.")
      }
    }
    board.clearContents()
    guard board.writeObjects([item]) else { throw Failure("Could not copy the selected text.") }
    let generation = board.changeCount
    guard board.pasteboardItems?.first?.string(forType: documentType) == token,
          board.changeCount == generation else { throw Failure("The clipboard changed during copy.") }
    return generation
  }

  private static func style(_ attrs: [NSAttributedString.Key: Any]) -> [String: Any] {
    var result: [String: Any] = [:]
    if let font = attrs[.font] as? NSFont {
      let traits = NSFontManager.shared.traits(of: font)
      if traits.contains(.boldFontMask) { result["bold"] = true }
      if traits.contains(.italicFontMask) { result["italic"] = true }
      result["font"] = font.familyName
      result["size"] = Double(font.pointSize)
    }
    if (attrs[.underlineStyle] as? NSNumber)?.intValue ?? 0 != 0 { result["underline"] = true }
    if (attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0 != 0 { result["strike"] = true }
    result["color"] = hex(attrs[.foregroundColor])
    result["background"] = hex(attrs[.backgroundColor])
    result["link"] = (attrs[.link] as? URL)?.absoluteString ?? attrs[.link] as? String
    if let style = attrs[.paragraphStyle] as? NSParagraphStyle {
      switch style.alignment {
      case .center: result["align"] = "center"
      case .right: result["align"] = "right"
      case .justified: result["align"] = "justify"
      default: break
      }
    }
    return result
  }

  /// Parse RTF only, never RTFD, file promises, attachments or embedded
  /// objects. Bound both the input size and the number of resulting runs.
  static func decodeRTF(_ data: Data) throws -> (text: String, runs: [[String: Any]]) {
    let unsupported = Failure("Paste as plain text or copy a smaller selection without embedded objects.")
    guard data.count <= limit, data.starts(with: Data("{\\rtf".utf8)) else { throw unsupported }
    let source = String(decoding: data, as: UTF8.self).lowercased()
    for word in ["\\object", "\\pict", "\\filetbl", "\\attachment", "\\nextgraphic", "\\bin",
                 "\\includepicture", "\\htmltag", "\\fromhtml", "\\objdata"] {
      if source.contains(word) { throw unsupported }
    }
    guard let rich = NSAttributedString(rtf: data, documentAttributes: nil),
          rich.length > 0, rich.string.utf8.count <= limit else { throw unsupported }
    var runs = [[String: Any]]()
    var offset = 0
    while offset < rich.length {
      var range = NSRange()
      let attrs = rich.attributes(at: offset, effectiveRange: &range)
      guard range.length > 0, runs.count < maxRuns, attrs[.attachment] == nil else { throw unsupported }
      var run = style(attrs)
      run["text"] = (rich.string as NSString).substring(with: range)
      runs.append(run)
      offset = NSMaxRange(range)
    }
    return (rich.string, runs)
  }

  static func read(from board: NSPasteboard, plain: Bool) throws -> [String: Any]? {
    let generation = board.changeCount
    guard let item = board.pasteboardItems?.first else { return nil }
    var result: [String: Any] = ["generation": generation]
    if let text = item.string(forType: .string) ?? item.string(forType: .tabularText) {
      guard text.utf8.count <= limit else { throw Failure("Paste at most 2 MB of text.") }
      result["text"] = text
    }
    if !plain, let token = item.string(forType: documentType), token.utf8.count <= 128 {
      result["token"] = token
    }
    if !plain, result["token"] != nil || (result["text"] == nil && !item.types.contains(.html)),
       let bytes = try picture(item) {
      result["picture"] = bytes
    }
    if !plain, let bytes = item.data(forType: .html), bytes.count <= limit,
       let html = String(data: bytes, encoding: .utf8), !html.isEmpty {
      result["html"] = html
    } else if result["picture"] == nil, (!plain || result["text"] == nil), let bytes = item.data(forType: .rtf) {
      let decoded = try decodeRTF(bytes)
      if !plain { result["runs"] = decoded.runs }
      if result["text"] == nil { result["text"] = decoded.text }
    } else if !plain, item.types.contains(.html) {
      if result["text"] == nil { throw Failure("Copy a smaller UTF-8 selection.") }
      result["plainFallback"] = true
    }
    guard board.changeCount == generation else { throw Failure("The clipboard changed. Paste again.") }
    return result.count > 1 ? result : nil
  }
}
