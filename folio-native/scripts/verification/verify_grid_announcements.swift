// Run from folio-native against the disposable Navigation check preview only.
// With the grid on A2, press Down, Down, Shift-Up, Shift-Up, F6 and Escape.
// Compare the Mac event payloads without recording other application content.
import AppKit
import ApplicationServices

let args = CommandLine.arguments
let previews = NSRunningApplication.runningApplications(withBundleIdentifier: "com.folio.native")
let executable = FileManager.default.currentDirectoryPath
  + "/release/workbook-update/Folio Native.app/Contents/MacOS/Folio Native"

guard args.count == 2, let pid = pid_t(args[1]), previews.count == 1,
  let preview = previews.first, preview.processIdentifier == pid,
  preview.executableURL?.path == executable, AXIsProcessTrusted()
else {
  print("Pass the PID of the single packaged preview from an authorized terminal.")
  exit(2)
}

let app = AXUIElementCreateApplication(pid)
let event = "AXAnnouncementRequested" as CFString
let prefix = "Budget worksheet, selection "
let expected = [
  "A3, 150",
  "A4, 600",
  "A3:A4, 2 rows by 1 column, active A3, 150",
  "A2:A4, 3 rows by 1 column, active A2, 450",
  "A2:A4, 3 rows by 1 column, active A2, 450",
].map { prefix + $0 }
var matches = 0
var mismatch = false
var registered: AXObserver?
let status = AXObserverCreateWithInfoCallback(
  pid,
  { _, _, _, info, _ in
    guard let message = (info as NSDictionary)["AXAnnouncementKey"] as? String,
      message.hasPrefix(prefix)
    else { return }
    guard matches < expected.count && message == expected[matches] else {
      mismatch = true
      return
    }
    print("AXAnnouncementRequested", expected[matches])
    matches += 1
    fflush(stdout)
  }, &registered)

guard status == .success, let observer = registered,
  AXObserverAddNotification(observer, app, event, nil) == .success
else { exit(3) }
let runLoop = CFRunLoopGetCurrent()
let source = AXObserverGetRunLoopSource(observer)
CFRunLoopAddSource(runLoop, source, .defaultMode)
var window: CFTypeRef?
guard AXUIElementCopyAttributeValue(app, "AXMainWindow" as CFString, &window) == .success
else { exit(4) }
print("Listening for the Navigation check sequence")
fflush(stdout)
let deadline = Date().addingTimeInterval(45)
while matches < expected.count && !mismatch && Date() < deadline {
  CFRunLoopRunInMode(.defaultMode, 0.15, true)
}
CFRunLoopRunInMode(.defaultMode, 0.45, false)
CFRunLoopRemoveSource(runLoop, source, .defaultMode)
guard !mismatch && matches == expected.count else {
  print("Matched \(matches) of \(expected.count) expected selection events")
  exit(1)
}
print("Verified five Mac selection announcements")
