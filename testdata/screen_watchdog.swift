// Usage: screen_watchdog <pid-pattern> <test screen name>
// Polls every 50 ms. Any on-screen window owned by a process whose path
// contains <pid-pattern> that intersects a display other than the test
// screen: log it and SIGKILL that process. Exits when no such process runs.
import AppKit
import CoreGraphics
setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
let pattern = args[1], screenName = args[2]
func testDisplayID() -> CGDirectDisplayID? {
  for s in NSScreen.screens where s.localizedName == screenName {
    return (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
  }
  return nil
}
func pids() -> [pid_t] {
  let p = Process(); p.launchPath = "/usr/bin/pgrep"; p.arguments = ["-f", pattern]
  let o = Pipe(); p.standardOutput = o; try? p.run(); p.waitUntilExit()
  let s = String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  return s.split(separator: "\n").compactMap { pid_t($0) }.filter { $0 != getpid() }
}
guard let test = testDisplayID() else { print("watchdog: no \(screenName)"); exit(2) }
var ids = [CGDirectDisplayID](repeating: 0, count: 16); var n: UInt32 = 0
CGGetActiveDisplayList(16, &ids, &n)
let others = ids[0..<Int(n)].filter { $0 != test }.map { CGDisplayBounds($0) }
var seen = false, idle = 0
while true {
  let ps = Set(pids())
  if ps.isEmpty { idle += 1; if seen && idle > 40 { break }; if idle > 1200 { break } } else { seen = true; idle = 0 }
  if !ps.isEmpty, let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
    for w in list {
      guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, ps.contains(pid),
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
      let r = CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!)
      if r.width < 2 || r.height < 2 { continue }
      for o in others where o.intersects(r) {
        print("WATCHDOG: pid \(pid) window \(w[kCGWindowName as String] ?? "") \(r) on another display; killed")
        kill(pid, SIGKILL)
      }
    }
  }
  usleep(50_000)
}
print("watchdog: done")
