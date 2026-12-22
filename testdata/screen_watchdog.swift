// Usage: screen_watchdog <pid-pattern> <test screen name>
// Polls every 50 ms. Any on-screen window owned by a process whose path
// contains <pid-pattern> that intersects a display other than the test
// screen: log it and SIGKILL that process. Exits when no such process runs.
import AppKit
import CoreGraphics
setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
guard args.count == 3, !args[1].isEmpty else { exit(2) }
let pattern = args[1], screenName = args[2]
func testDisplayID() -> CGDirectDisplayID? {
  for s in NSScreen.screens where s.localizedName == screenName {
    return (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
  }
  return nil
}
func pids() -> [pid_t] {
  let p = Process(); p.launchPath = "/usr/bin/pgrep"; p.arguments = ["-f", pattern]
  let o = Pipe(); p.standardOutput = o
  do { try p.run() } catch { print("WATCHDOG: pgrep failed: \(error)"); exit(2) }
  p.waitUntilExit()
  guard p.terminationStatus <= 1 else { print("WATCHDOG: invalid process pattern"); exit(2) }
  let s = String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
  return s.split(separator: "\n").compactMap { pid_t($0) }.filter { $0 != getpid() }
}
guard let test = testDisplayID() else { print("watchdog: no \(screenName)"); exit(2) }
// A monitor can disconnect mid-run and shift every remaining display.
// Keep the selected display ID, but use current bounds for each sample.
func otherDisplays() -> [CGRect]? {
  var count: UInt32 = 0
  guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
  var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
  guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return nil }
  let active = ids.prefix(Int(count))
  guard active.contains(test) else { return nil }
  return active.filter { $0 != test }.map(CGDisplayBounds)
}
var seen = false, idle = 0
while true {
  let ps = Set(pids())
  if ps.isEmpty { idle += 1; if seen && idle > 40 { break }; if idle > 1200 { break } } else { seen = true; idle = 0 }
  if !ps.isEmpty {
    guard let others = otherDisplays(),
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
      print("WATCHDOG: lost test display or window list; stopping test")
      for pid in ps { kill(pid, SIGKILL) }
      exit(3)
    }
    for w in list {
      guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, ps.contains(pid),
            let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
      let r = CGRect(x: b["X"]!, y: b["Y"]!, width: b["Width"]!, height: b["Height"]!)
      if r.width < 2 || r.height < 2 { continue }
      if others.contains(where: { $0.intersects(r) }) {
        print("WATCHDOG: pid \(pid) window \(w[kCGWindowName as String] ?? "") \(r) on another display; killed")
        kill(pid, SIGKILL)
        exit(3)
      }
    }
  }
  usleep(50_000)
}
print("watchdog: done")
