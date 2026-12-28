// Opt-in timing of a disposable release build. Capture only the child window.
// The harness never saves screenshots, changes the system clipboard, or posts
// events to the global event tap. See docs/PERFORMANCE_BASELINE.md.
import AppKit
import ApplicationServices
import CoreMedia
import CryptoKit
import ScreenCaptureKit

struct Problem: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

let timebase: mach_timebase_info_data_t = {
  var result = mach_timebase_info_data_t()
  mach_timebase_info(&result)
  return result
}()

func ms(_ start: UInt64, _ end: UInt64 = mach_absolute_time()) -> Double {
  (Double(end) - Double(start)) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000
}

func pause(_ milliseconds: Int) async throws {
  try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
}

func require(_ ok: Bool, _ message: String) throws {
  if !ok { throw Problem(message) }
}

func unlocked() -> Bool {
  guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
  return session["CGSSessionScreenIsLocked"] as? Bool != true
}

func otherPreviews() throws -> [String] {
  let ps = Process()
  let pipe = Pipe()
  ps.executableURL = URL(fileURLWithPath: "/bin/ps")
  ps.arguments = ["-axo", "comm="]
  ps.standardOutput = pipe
  try ps.run()
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  ps.waitUntilExit()
  try require(ps.terminationStatus == 0, "Could not count Folio processes")
  return String(decoding: data, as: UTF8.self).components(separatedBy: .newlines)
    .filter {
      $0.hasSuffix("/Contents/MacOS/Folio Native") || $0.hasSuffix("/Contents/MacOS/Folio")
    }
}

func fileVersion(_ item: URL) throws -> [String] {
  let attributes = try FileManager.default.attributesOfItem(
    atPath: item.resolvingSymlinksInPath().path)
  guard let modified = attributes[.modificationDate] as? Date,
    let id = attributes[.systemFileNumber] as? NSNumber,
    let size = attributes[.size] as? NSNumber
  else { throw Problem("Cannot stat the candidate.") }
  return [id.stringValue, size.stringValue, String(modified.timeIntervalSince1970)]
}

func fileSHA256(_ item: URL) throws -> String {
  let stream = try FileHandle(forReadingFrom: item)
  defer { try? stream.close() }
  var hash = SHA256()
  while let bytes = try stream.read(upToCount: 1024 * 1024), !bytes.isEmpty {
    hash.update(data: bytes)
  }
  return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

func report(_ values: [String: Any]) throws {
  let data = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
  FileHandle.standardOutput.write(data + Data([10]))
}

struct Pixel {
  let r, g, b: Int
  var white: Bool { min(r, g, b) > 248 }
  var paperSurround: Bool { r > 214 && r < 243 && g >= r && b >= g && b < 250 }
  var dark: Bool { r < 137 && g < 137 && b < 137 }
  var selected: Bool { b - r > 10 && r > 135 && r < 220 }
}

// Coordinates are window points. Use the first white page's origin rather
// than assuming a display scale, a particular window width or ribbon height.
struct Page {
  let left, top: Int
  var x: Int { left + 96 }
  var y: Int { top + 108 }
}

struct Pixels {
  let width, height, stride: Int
  let pointer: UnsafePointer<UInt8>

  subscript(x: Int, y: Int) -> Pixel {
    let p = pointer + y * stride + x * 4
    return Pixel(r: Int(p[2]), g: Int(p[1]), b: Int(p[0]))
  }

  func findPage() -> Page? {
    guard
      width >= 1140 && height >= 690 && self[width / 2, 20].b > 145 && self[width / 2, 20].r < 65
    else { return nil }
    let mid = width / 3
    for row in 165..<min(height - 300, 470)
    where self[mid, row - 14].paperSurround && self[mid, row].white && self[mid, row + 1].white {
      for col in 80..<(mid - 125)
      where self[col - 12, row + 50].paperSurround && self[col, row + 50].white {
        return Page(left: col, top: row)
      }
    }
    return nil
  }
}

struct Observation: CustomStringConvertible {
  let time: UInt64
  var ink = 0, hint = 0, selection = 0, menu = 0, lastAction = 0
  var blank: Bool { ink < 4 && hint > 30 && selection < 10 && menu < 20 }
  var typed: Bool { ink >= 12 && hint < 12 && selection < 60 && menu < 20 }
  var selected: Bool { ink >= 12 && selection > 85 && menu < 20 }
  var opened: Bool { menu > 65 }
  var complete: Bool { opened && lastAction > 80 }
  var description: String {
    "ink=\(ink), hint=\(hint), selection=\(selection), menu=\(menu), actions=\(lastAction)"
  }

  init(_ time: UInt64, _ p: Pixels, _ start: Page) {
    self.time = time
    let x = start.x
    let y = start.y
    for v in (y - 12)..<(y + 13) {
      for u in x..<(x + 14) {
        let c = p[u, v]
        if c.dark { ink += 1 }
        if c.selected { selection += 1 }
      }
      for u in (x + 23)..<(x + 106) {
        let c = p[u, v]
        if c.r < 220 && c.r > 139 && c.g > 139 { hint += 1 }
      }
    }
    for v in (y + 18)..<(y + 158) {
      for u in (x + 20)..<(x + 162) where p[u, v].dark { menu += 1 }
    }
    // Last command below three spelling suggestions and the divider.
    if menu > 65 {
      for v in (y + 329)..<(y + 359) {
        for u in (x + 14)..<(x + 152) where p[u, v].dark { lastAction += 1 }
      }
    }
  }
}

// ScreenCaptureKit places the WindowServer display timestamp in mach
// absolute time on the frame. Busy CPU and callback lag therefore cannot
// subtract from a measured event-to-visible interval.
final class WindowReader: NSObject, SCStreamOutput, SCStreamDelegate {
  private(set) var page: Page?
  // Keep the earliest matching frame even when more than one frame arrives
  // between polls. Only numeric observations survive the stream callback.
  private var recent: [Observation] = []
  var last: Observation? { recent.last }
  private(set) var fault: String?
  private(set) var total = 0
  let verbose: Bool
  init(verbose: Bool) { self.verbose = verbose }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async { self.fault = error.localizedDescription }
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    dispatchPrecondition(condition: .onQueue(.main))
    guard type == .screen,
      let info = CMSampleBufferGetSampleAttachmentsArray(
        sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let meta = info.first, let status = meta[.status] as? Int,
      SCFrameStatus(rawValue: status) == .complete,
      let stamp = (meta[.displayTime] as? NSNumber)?.uint64Value,
      let buffer = sample.imageBuffer,
      CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
    else { return }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
    let pixels = Pixels(
      width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
      stride: CVPixelBufferGetBytesPerRow(buffer), pointer: base.assumingMemoryBound(to: UInt8.self)
    )
    total += 1
    if page == nil { page = pixels.findPage() }
    guard let origin = page, origin.x + 170 < pixels.width, origin.y + 360 < pixels.height else {
      if verbose && total < 6 {
        FileHandle.standardError.write(
          Data("No page yet \(pixels.width) × \(pixels.height)\n".utf8))
      }
      return
    }
    let frame = Observation(stamp, pixels, origin)
    recent.append(frame)
    if recent.count > 256 { recent.removeFirst(128) }
    if verbose && total < 320 {
      FileHandle.standardError.write(Data("\(total) lag=\(ms(stamp)) \(frame)\n".utf8))
    }
  }

  @MainActor func wait(
    _ label: String, since start: UInt64, for condition: (Observation) -> Bool,
    timeout: Double = 2000
  ) async throws -> UInt64 {
    while ms(start) < timeout {
      if let error = fault { throw Problem(error) }
      if let frame = recent.first(where: { $0.time >= start && condition($0) }) {
        return frame.time
      }
      try await pause(1)
    }
    throw Problem(
      "Timed out on \(label), \(total) frames, \(String(describing: page)), \(String(describing: last))"
    )
  }
}

// Stop the entire batch on a Space change. Never follow someone to another
// desktop, reactivate a child after losing focus or target the next window.
@MainActor
final class RunGuard {
  private var changed = false
  private var observer: NSObjectProtocol?
  init() {
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.changed = true }
    }
  }
  func check() throws {
    try require(!changed && unlocked(), "The desktop changed or locked. End the run here.")
  }
  func stop() {
    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    observer = nil
  }
}

@MainActor
final class Preview {
  static let id = "com.folio.native"
  static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  static let bundle = root.appendingPathComponent("release/workbook-update/Folio Native.app")
  static let executable = bundle.appendingPathComponent("Contents/MacOS/Folio Native")
  static let flutterApp = bundle.appendingPathComponent("Contents/Frameworks/App.framework/App")
  static let engine = bundle.appendingPathComponent("Contents/Frameworks/libfolio_core.dylib")
  static let data = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Containers/com.folio.native/Data/tmp")
  static var apps: [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: id)
  }
  let child = Process()
  let folder: URL
  let reader: WindowReader
  let runGuard: RunGuard
  var app: NSRunningApplication?
  var stream: SCStream?
  var win: SCWindow?
  var start: UInt64 = 0

  init(verbose: Bool, runGuard: RunGuard) throws {
    self.runGuard = runGuard
    try runGuard.check()
    try require(
      try otherPreviews().isEmpty && Self.apps.isEmpty, "Quit the existing Folio preview first.")
    try require(
      CGPreflightScreenCaptureAccess() && AXIsProcessTrusted(),
      "Screen capture and accessibility must already be authorized.")
    try require(
      FileManager.default.isExecutableFile(atPath: Self.executable.path)
        && Bundle(url: Self.bundle)?.bundleIdentifier == Self.id, "Missing packaged Folio release")
    reader = WindowReader(verbose: verbose)
    folder = Self.data.appendingPathComponent(
      "folio-measure-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    child.executableURL = Self.executable
    var env = ProcessInfo.processInfo.environment
    env["FOLIO_TEST_DATA"] = folder.path
    env["FOLIO_PRIVATE_CLIPBOARD"] = "1"
    env.removeValue(forKey: "FOLIO_CORE_PATH")
    child.environment = env
    child.standardOutput = FileHandle.standardError
  }

  func checkChild(active: Bool = true) throws {
    try runGuard.check()
    guard child.isRunning, let instance = app, !instance.isTerminated,
      instance.processIdentifier == child.processIdentifier,
      !active || instance.isActive, unlocked(),
      instance.bundleIdentifier == Self.id,
      instance.executableURL?.path == Self.executable.path,
      Self.apps.count == 1
    else { throw Problem("The single disposable preview is no longer available or focused") }
  }

  func launch() async throws -> UInt64 {
    try runGuard.check()
    let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
    start = mach_absolute_time()
    try child.run()
    while ms(start) < 12_000 && child.isRunning {
      if let instance = NSRunningApplication(processIdentifier: child.processIdentifier),
        instance.bundleIdentifier == Self.id, instance.isFinishedLaunching
      {
        app = instance
        break
      }
      try await pause(4)
    }
    try checkChild(active: false)
    if app?.isActive != true {
      try require(
        previous != nil && previous == NSWorkspace.shared.frontmostApplication?.processIdentifier,
        "The foreground app changed during launch.")
      try require(app?.activate(options: []) == true, "Folio could not take focus.")
    }
    let pid = child.processIdentifier
    while ms(start) < 12_000 && child.isRunning {
      let content = try await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: true)
      if let w = content.windows.first(where: {
        $0.owningApplication?.processID == pid && $0.frame.width >= 1140 && $0.frame.height >= 690
      }) {
        win = w
        break
      }
      try await pause(6)
    }
    guard let win else { throw Problem("No full-size window for the new preview.") }
    let settings = SCStreamConfiguration()
    settings.width = Int(win.frame.width)
    settings.height = Int(win.frame.height)
    settings.showsCursor = false
    settings.ignoreShadowsSingleWindow = true
    settings.pixelFormat = kCVPixelFormatType_32BGRA
    settings.minimumFrameInterval = CMTime(value: 1, timescale: 120)
    settings.queueDepth = 5
    let stream = SCStream(
      filter: SCContentFilter(desktopIndependentWindow: win),
      configuration: settings, delegate: reader)
    self.stream = stream
    try stream.addStreamOutput(reader, type: .screen, sampleHandlerQueue: .main)
    try await stream.startCapture()
    let blank = try await reader.wait(
      "blank document", since: start, for: { $0.blank }, timeout: 12000)
    while app?.isActive != true && ms(start) < 12_000 { try await pause(2) }
    try checkChild()
    return blank
  }

  @discardableResult
  func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], text: String? = nil) throws -> UInt64 {
    try checkChild()
    let pid = child.processIdentifier
    let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
    let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)!
    for e in [down, up] {
      e.flags = flags
      if let text {
        let units = Array(text.utf16)
        e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
      }
      if code == 109 { e.flags.insert(.maskSecondaryFn) }
    }
    let modifier: CGKeyCode? =
      flags.contains(.maskShift) ? 56 : flags.contains(.maskCommand) ? 55 : nil
    func change(_ pressed: Bool) {
      guard let modifier else { return }
      let event = CGEvent(keyboardEventSource: nil, virtualKey: modifier, keyDown: pressed)!
      event.type = .flagsChanged
      event.flags = pressed ? flags : []
      event.postToPid(pid)
    }
    change(true)
    let begin = mach_absolute_time()
    down.postToPid(pid)
    up.postToPid(pid)
    change(false)
    return begin
  }

  func one(_ index: Int) async throws -> [String: Any] {
    var row: [String: Any] = ["index": index]
    let typed = try key(46, text: "m")
    let letter = try await reader.wait("m", since: typed, for: { $0.typed })
    row["typeMs"] = ms(typed, letter)
    if index == 0 { row["launchToEditMs"] = ms(start, letter) }
    try await pause(15)
    let selected = try key(123, CGEventFlags(rawValue: 0x20002))
    let highlight = try await reader.wait("selection", since: selected, for: { $0.selected })
    row["selectMs"] = ms(selected, highlight)
    try await pause(15)
    let right = try key(124)
    _ = try await reader.wait("collapse", since: right, for: { $0.typed })
    let back = try key(51)
    let empty = try await reader.wait("erase", since: back, for: { $0.blank })
    row["eraseMs"] = ms(back, empty)
    return row
  }

  func menus(_ count: Int, launch: Int) async throws {
    let inserted = try key(15, text: "recieved")
    _ = try await reader.wait(
      "proofing example", since: inserted,
      for: {
        $0.ink >= 8 && $0.hint > 30 && $0.menu < 20
      })
    try await pause(500)
    for index in 0..<count {
      let shortcut = try key(109, CGEventFlags(rawValue: 0x20002))
      let visible = try await reader.wait("corrections menu", since: shortcut, for: { $0.opened })
      let all = try await reader.wait("last command", since: shortcut, for: { $0.complete })
      try report([
        "launch": launch, "menuIndex": index, "menuMs": ms(shortcut, visible),
        "allCommandsMs": ms(shortcut, all),
      ])
      try await pause(32)
      let esc = try key(53)
      _ = try await reader.wait("dismiss menu", since: esc, for: { $0.menu < 20 })
      try await pause(165)
    }
    try key(0, CGEventFlags(rawValue: 0x100008))
    try await pause(65)
    let cleared = try key(51)
    _ = try await reader.wait("remove example", since: cleared, for: { $0.blank })
  }

  func rss() throws -> UInt64 {
    try checkChild()
    var info = proc_taskinfo()
    let bytes = Int32(MemoryLayout.size(ofValue: info))
    try require(
      proc_pidinfo(child.processIdentifier, PROC_PIDTASKINFO, 0, &info, bytes) == bytes,
      "Could not sample RSS of the test preview")
    return info.pti_resident_size
  }

  func quit() async throws {
    if let stream { try await stream.stopCapture() }
    try checkChild()
    try require(
      reader.last?.blank == true, "Unexpected document contents. Leaving the preview open.")
    try await pause(350)
    try key(12, CGEventFlags(rawValue: 0x100008))
    let until = mach_absolute_time()
    while ms(until) < 4500 && child.isRunning { try await pause(15) }
    try require(!child.isRunning, "Quit needs attention. The disposable preview is still open.")
    try require(child.terminationStatus == 0, "Folio exited abnormally.")
    try require(try otherPreviews().isEmpty, "Unexpected Folio process after Quit.")
    // Preserve the isolated workspace, including any user input, on failure.
    // Do not recursively delete a directory the foreground app could change.
    let recovery = folder.appendingPathComponent("workspace.folio")
    let object =
      try JSONSerialization.jsonObject(with: Data(contentsOf: recovery)) as? [String: Any]
    let document = object?["document"] as? [String: Any]
    let body = document?["content"] as? [[String: Any]]
    let sheets = object?["sheets"] as? [[String: Any]]
    try require(
      body?.count == 1 && body?.first?["type"] as? String == "paragraph"
        && body?.first?["content"] == nil && sheets?.count == 1
        && (sheets?.first?["cells"] as? [String: Any])?.isEmpty == true,
      "Recovery was not blank. Keep the scratch files for inspection.")
    let state =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: folder.appendingPathComponent("working-files.json")))
      as? [String: Any]
    try require(
      state?["pending"] as? Bool == false && state?["workspaceDraft"] as? Bool == false
        && (state?["files"] as? [Any])?.isEmpty == true, "There are pending or attached files.")
  }
}

@main
struct MeasureMacInteraction {
  @MainActor static func main() async {
    do {
      let args = Array(CommandLine.arguments.dropFirst())
      try require(
        (4...5).contains(args.count) && args.first == "--foreground",
        "Usage: measure-mac-interaction --foreground LAUNCHES EDITS MENUS [--trace]")
      guard let launches = Int(args[1]), (1...30).contains(launches),
        let cycles = Int(args[2]), (1...2000).contains(cycles),
        let menus = Int(args[3]), (0...2000).contains(menus),
        args.count == 4 || args[4] == "--trace"
      else { throw Problem("Invalid run count or option") }
      let runGuard = RunGuard()
      defer { runGuard.stop() }
      let components = [Preview.executable, Preview.flutterApp, Preview.engine]
      // Stat first. Reading the executable contents before launch would warm the file cache.
      let versions = try components.map(fileVersion)
      try report([
        "format": 1, "launches": launches, "edits": cycles, "menus": menus,
        "physicalMemoryBytes": ProcessInfo.processInfo.physicalMemory,
        "os": ProcessInfo.processInfo.operatingSystemVersionString,
      ])
      for run in 1...launches {
        let preview = try Preview(verbose: args.contains("--trace"), runGuard: runGuard)
        FileHandle.standardError.write(
          Data("Scratch folder \(preview.folder.lastPathComponent)\n".utf8))
        let blank = try await preview.launch()
        for i in 0..<cycles {
          var row = try await preview.one(i)
          row["launch"] = run
          if i == 0 { row["blankMs"] = ms(preview.start, blank) }
          try report(row)
          try await pause(22)
        }
        if menus > 0 { try await preview.menus(menus, launch: run) }
        try await pause(1000)
        try report([
          "launch": run, "idleAfterEditBytes": try preview.rss(),
          "width": Int(preview.win!.frame.width), "height": Int(preview.win!.frame.height),
        ])
        try await preview.quit()
        try runGuard.check()
        try report(["cleanQuit": run])
      }
      let hashes = try components.map(fileSHA256)
      try require(
        try components.map(fileVersion) == versions,
        "The preview changed during the measurement.")
      try report(["completed": launches, "componentHashes": hashes])
    } catch {
      FileHandle.standardError.write(Data("Stopped: \(error)\n".utf8))
      exit(1)
    }
  }
}
