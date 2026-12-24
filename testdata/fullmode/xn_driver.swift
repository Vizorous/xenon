// xn_driver: the input and state driver for Xenon full-mode tests
// (testdata/run_fullmode.sh, docs/xenon-test-suite.md).
//
// Real input (CGEvent mouse, keyboard, scroll / swipe) is posted ONLY when
// all of these hold, otherwise the command refuses with a non-zero exit:
//   - not --dry-run,
//   - XN_FULLMODE=1 in the environment,
//   - every point lies inside the "Testing Display" bounds (global, top-left
//     origin, points), never clamped silently: a point outside is refused,
//   - the frontmost application is --pid (the test browser), checked right
//     before every event,
//   - for pointer events: the topmost window under the point belongs to --pid
//     (or is the menu bar of the frontmost app on that display).
// Every event that is sent (or would be sent, in --dry-run) is appended to
// --log as one line: time, mode, kind, coordinates / key, pid.
//
// Build: swiftc -O testdata/fullmode/xn_driver.swift -o build/fullmode/xn_driver
// Usage: xn_driver [--dry-run] [--log F] [--display NAME] [--pid PID] [--seed N] <command> ...
// Commands:
//   display | displays | selfcheck | check-point X Y
//   move X Y | click X Y [right|double] | drag X1 Y1 X2 Y2 | scroll X Y DX DY
//   swipe X Y left|right | key COMBO (e.g. cmd+t, ctrl+cmd+right, escape) | type TEXT
//   activate | frontmost | ax-trusted | windows | wait-window TIMEOUT_S
//   ax-find LABEL [ROLE] | ax-value LABEL | ax-press LABEL   (LABEL "^x" = prefix match)
//   ax-rect LABEL | ax-actions LABEL | ax-action LABEL ACTION  (custom AX actions, e.g. a sidebar row's "Mute Tab")
//     env XN_AX_RECT="x,y,w,h" limits AX searches to elements centred there; XN_AX_PICK=lowest picks the lowest match
//   watch KEY|click:X,Y X Y W H MS [PIXEL_THRESHOLD [SKIP_MS]]   (ScreenCaptureKit frame stream around one action)
//   cdp-list PORT | cdp-eval PORT TARGET_ID EXPR
//   imgdiff A.png B.png [X Y W H]   (fraction of pixels whose RGB differs by > 8)
//   rss                             (browser process resident MB)
// Exit codes: 0 ok, 2 usage, 3 display missing, 4 point outside display,
//   5 not found, 6 focus / ownership check failed, 7 full mode not authorised,
//   8 timeout, 9 other error.

import AppKit
import ApplicationServices
import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

// MARK: - Options

struct Options {
  var dryRun = false
  var log: String? = nil
  var displayName = ProcessInfo.processInfo.environment["XN_TEST_SCREEN"] ?? "Testing Display"
  var pid: pid_t = 0
  var seed: UInt64 = 0x5eed
  var args: [String] = []
}

func parseOptions() -> Options {
  var o = Options()
  var a = Array(CommandLine.arguments.dropFirst())
  while let first = a.first, first.hasPrefix("--") {
    a.removeFirst()
    switch first {
    case "--dry-run": o.dryRun = true
    case "--log": o.log = a.isEmpty ? nil : a.removeFirst()
    case "--display": if !a.isEmpty { o.displayName = a.removeFirst() }
    case "--pid": if !a.isEmpty { o.pid = pid_t(a.removeFirst()) ?? 0 }
    case "--seed": if !a.isEmpty { o.seed = UInt64(a.removeFirst()) ?? o.seed }
    default: die(2, "unknown option \(first)")
    }
  }
  o.args = a
  return o
}

func die(_ code: Int32, _ msg: String) -> Never {
  FileHandle.standardError.write(("xn_driver: " + msg + "\n").data(using: .utf8)!)
  exit(code)
}

let opt = parseOptions()

// Deterministic jitter (xorshift) so a run can be replayed.
var rng = opt.seed == 0 ? 1 : opt.seed
func rand01() -> Double {
  rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
  return Double(rng % 10_000) / 10_000.0
}
func jitter(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * rand01() }
func pause(ms: Double) { if !opt.dryRun { usleep(useconds_t(max(0, ms) * 1000)) } }

// MARK: - Display

struct DisplayInfo {
  let name: String
  let id: CGDirectDisplayID
  let bounds: CGRect  // global, top-left origin, points
  let scale: CGFloat
}

func allDisplays() -> [DisplayInfo] {
  var out: [DisplayInfo] = []
  for s in NSScreen.screens {
    guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    else { continue }
    let id = CGDirectDisplayID(n.uint32Value)
    out.append(DisplayInfo(name: s.localizedName, id: id, bounds: CGDisplayBounds(id),
                           scale: s.backingScaleFactor))
  }
  return out
}

// "Testing Display" also matches "Testing Display (N)" (macOS renames duplicates). With
// XN_TEST_SCREEN set the name must match exactly. Several matches: the largest area wins.
func displayNameMatches(_ n: String, _ want: String) -> Bool {
  if n == want { return true }
  if ProcessInfo.processInfo.environment["XN_TEST_SCREEN"] != nil { return false }
  guard n.hasPrefix(want + " ("), n.hasSuffix(")") else { return false }
  let digits = n.dropFirst(want.count + 2).dropLast()
  return !digits.isEmpty && digits.allSatisfy { $0.isASCII && $0.isNumber }
}

var loggedDisplayChoice = false
func testDisplay() -> DisplayInfo {
  // NSScreen.screens lists online displays only.
  let matches = allDisplays().filter { displayNameMatches($0.name, opt.displayName) }
  if matches.isEmpty { die(3, "display \"\(opt.displayName)\" not found") }
  let best = matches.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }!
  if !loggedDisplayChoice {
    loggedDisplayChoice = true
    FileHandle.standardError.write(
      "xn_driver: display \"\(best.name)\" (id \(best.id)) chosen from \(matches.count) match(es)\n"
        .data(using: .utf8)!)
  }
  return best
}

// A point is accepted only strictly inside the display (1 pt margin), never
// moved onto it.
func inside(_ p: CGPoint, _ r: CGRect) -> Bool {
  return p.x >= r.minX + 1 && p.x <= r.maxX - 1 && p.y >= r.minY + 1 && p.y <= r.maxY - 1
}

func requirePoint(_ p: CGPoint, _ d: DisplayInfo) {
  if !inside(p, d.bounds) {
    logLine("REFUSED", "point \(fmt(p)) outside \(d.name) \(fmt(d.bounds))")
    die(4, "point \(fmt(p)) is outside \"\(d.name)\" \(fmt(d.bounds)); refused")
  }
}

func fmt(_ p: CGPoint) -> String { String(format: "%.0f,%.0f", p.x, p.y) }
func fmt(_ r: CGRect) -> String {
  String(format: "%.0f,%.0f %.0fx%.0f", r.minX, r.minY, r.width, r.height)
}

// MARK: - Log

func logLine(_ kind: String, _ detail: String) {
  let ts = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                       formatOptions: [.withInternetDateTime,
                                                       .withFractionalSeconds])
  let line = "\(ts)\t\(opt.dryRun ? "dry" : "real")\t\(kind)\t\(detail)\tpid=\(opt.pid)\n"
  if let path = opt.log {
    if !FileManager.default.fileExists(atPath: path) {
      FileManager.default.createFile(atPath: path, contents: nil)
    }
    if let h = FileHandle(forWritingAtPath: path) {
      h.seekToEndOfFile()
      h.write(line.data(using: .utf8)!)
      h.closeFile()
    }
  }
}

// MARK: - Safety gates for real input

func requireRealInputAllowed() {
  if opt.dryRun { return }
  if ProcessInfo.processInfo.environment["XN_FULLMODE"] != "1" {
    die(7, "real input needs XN_FULLMODE=1 (owner said they are away for this run)")
  }
  if opt.pid <= 0 { die(2, "real input needs --pid of the test browser") }
}

func frontmostPid() -> pid_t {
  // NSWorkspace caches frontmostApplication and only refreshes it from the run
  // loop; without this a per-keystroke check reads a stale value and could
  // type into whatever app took focus meanwhile.
  RunLoop.current.run(mode: .default, before: Date())
  return NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
}

// Frontmost for `ms` without interruption (activation that sticks).
func stayedFrontmost(ms: Int) -> Bool {
  let end = Date(timeIntervalSinceNow: Double(ms) / 1000)
  while Date() < end {
    if frontmostPid() != opt.pid { return false }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
  }
  return frontmostPid() == opt.pid
}

func requireFrontmost() {
  if opt.dryRun { return }
  let f = frontmostPid()
  if f != opt.pid {
    logLine("REFUSED", "frontmost pid \(f) is not the test browser")
    die(6, "frontmost app (pid \(f)) is not the test browser (pid \(opt.pid)); refused")
  }
}

// The window that would receive a click at p must be ours (any layer: menus,
// popovers, bubbles), or the menu bar while we are frontmost.
func requireOwnWindow(at p: CGPoint) {
  if opt.dryRun { return }
  guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]]
  else { die(6, "cannot list windows") }
  for w in list {
    guard let b = w[kCGWindowBounds as String] as? [String: CGFloat],
          let owner = w[kCGWindowOwnerPID as String] as? pid_t else { continue }
    let alpha = (w[kCGWindowAlpha as String] as? CGFloat) ?? 1
    if alpha <= 0.01 { continue }
    // BetterDisplay draws a click-through brightness overlay over the whole
    // virtual Testing Display; clicks pass to the window beneath it.
    if (w[kCGWindowOwnerName as String] as? String) == "BetterDisplay",
       ((w[kCGWindowName as String] as? String) ?? "").hasPrefix("BetterDisplay Brightness Overlay") { continue }
    let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    if !r.contains(p) { continue }
    if owner == opt.pid { return }
    let ownerName = (w[kCGWindowOwnerName as String] as? String) ?? ""
    let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
    // Menu bar (layer 24/25) belongs to the WindowServer / Control Center.
    if (layer == 24 || layer == 25) && frontmostPid() == opt.pid { return }
    logLine("REFUSED", "window under \(fmt(p)) owned by \(ownerName) pid \(owner)")
    die(6, "window under \(fmt(p)) belongs to \(ownerName) (pid \(owner)), not the test browser")
  }
  die(6, "no window under \(fmt(p))")
}

// MARK: - Mouse

var cursor: CGPoint = {
  CGEvent(source: nil)?.location ?? .zero
}()

func postMouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton, clicks: Int64 = 1,
               flags: CGEventFlags = []) {
  if opt.dryRun { return }
  guard let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState),
                        mouseType: type, mouseCursorPosition: p, mouseButton: button)
  else { die(9, "cannot create mouse event") }
  e.setIntegerValueField(.mouseEventClickState, value: clicks)
  if !flags.isEmpty { e.flags = flags }
  e.post(tap: .cghidEventTap)
}

// Human-like path: eased, slightly curved, 8-14 ms per step.
func movePath(to p: CGPoint, d: DisplayInfo, dragging: CGMouseButton? = nil) {
  var from = cursor
  if !inside(from, d.bounds) {
    // Start the visible path at the display edge nearest to the target; the
    // first event lands inside the display (no event is posted elsewhere).
    from = CGPoint(x: min(max(p.x, d.bounds.minX + 2), d.bounds.maxX - 2),
                   y: min(max(p.y, d.bounds.minY + 2), d.bounds.maxY - 2))
  }
  let dist = hypot(p.x - from.x, p.y - from.y)
  let steps = max(6, min(60, Int(dist / 18)))
  let bend = jitter(-0.08, 0.08) * dist
  let nx = dist > 0 ? -(p.y - from.y) / dist : 0, ny = dist > 0 ? (p.x - from.x) / dist : 0
  for i in 1...steps {
    let t = Double(i) / Double(steps)
    let e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    let arc = sin(t * .pi) * bend
    let q = CGPoint(x: from.x + (p.x - from.x) * e + nx * arc,
                    y: from.y + (p.y - from.y) * e + ny * arc)
    let qq = i == steps ? p : q
    requirePoint(qq, d)
    if let b = dragging {
      postMouse(b == .left ? .leftMouseDragged : .rightMouseDragged, qq, b)
    } else {
      postMouse(.mouseMoved, qq, .left)
    }
    pause(ms: jitter(8, 14))
  }
  cursor = p
}

func click(_ p: CGPoint, d: DisplayInfo, kind: String) {
  requirePoint(p, d)
  requireRealInputAllowed()
  requireFrontmost()
  requireOwnWindow(at: p)
  logLine("click", "\(fmt(p)) \(kind)")
  movePath(to: p, d: d)
  pause(ms: jitter(60, 140))
  let right = kind == "right"
  // "shift" / "cmd" / "opt": a left click with that modifier held (shift-click opens a Peek).
  let mods: CGEventFlags = kind == "shift" ? .maskShift : kind == "cmd" ? .maskCommand
                         : kind == "opt" ? .maskAlternate : []
  let b: CGMouseButton = right ? .right : .left
  let n = kind == "double" ? 2 : 1
  for c in 1...n {
    postMouse(right ? .rightMouseDown : .leftMouseDown, p, b, clicks: Int64(c), flags: mods)
    pause(ms: jitter(55, 110))
    postMouse(right ? .rightMouseUp : .leftMouseUp, p, b, clicks: Int64(c), flags: mods)
    if c < n { pause(ms: jitter(70, 120)) }
  }
}

func drag(_ a: CGPoint, _ b: CGPoint, d: DisplayInfo) {
  requirePoint(a, d); requirePoint(b, d)
  requireRealInputAllowed()
  requireFrontmost()
  requireOwnWindow(at: a)
  logLine("drag", "\(fmt(a)) -> \(fmt(b))")
  movePath(to: a, d: d)
  pause(ms: jitter(80, 150))
  postMouse(.leftMouseDown, a, .left)
  pause(ms: jitter(150, 250))
  movePath(to: b, d: d, dragging: .left)
  pause(ms: jitter(120, 200))
  postMouse(.leftMouseUp, b, .left)
}

// MARK: - Scroll and swipe (trackpad-style: continuous, with phases)

let kPhaseField = CGEventField(rawValue: 99)!     // kCGScrollWheelEventScrollPhase
let kMomentumField = CGEventField(rawValue: 123)! // kCGScrollWheelEventMomentumPhase

func postScroll(dx: Int32, dy: Int32, phase: Int64, momentum: Int64 = 0) {
  if opt.dryRun { return }
  guard let e = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState),
                        units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
  else { die(9, "cannot create scroll event") }
  e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
  e.setIntegerValueField(kPhaseField, value: phase)
  e.setIntegerValueField(kMomentumField, value: momentum)
  e.post(tap: .cghidEventTap)
}

func scroll(_ p: CGPoint, dx: Int32, dy: Int32, d: DisplayInfo, kind: String = "scroll") {
  requirePoint(p, d)
  requireRealInputAllowed()
  requireFrontmost()
  requireOwnWindow(at: p)
  logLine(kind, "\(fmt(p)) dx=\(dx) dy=\(dy)")
  movePath(to: p, d: d)
  pause(ms: jitter(80, 140))
  let steps = 14
  postScroll(dx: 0, dy: 0, phase: 1)  // began
  for i in 0..<steps {
    let t = Double(i + 1) / Double(steps)
    let w = sin(t * .pi)  // accelerate then decelerate
    let sx = Int32(Double(dx) * w * 2 / Double(steps)), sy = Int32(Double(dy) * w * 2 / Double(steps))
    postScroll(dx: sx, dy: sy, phase: 2)  // changed
    pause(ms: jitter(12, 18))
  }
  postScroll(dx: 0, dy: 0, phase: 4)  // ended
}

// MARK: - Keyboard

let keyCodes: [String: CGKeyCode] = [
  "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
  "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
  "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31,
  "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37, "j": 38, "'": 39, "k": 40,
  ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49,
  "`": 50, "delete": 51, "escape": 53, "left": 123, "right": 124, "down": 125, "up": 126,
  "enter": 36, "esc": 53, "backspace": 51, "pageup": 116, "pagedown": 121,
  "home": 115, "end": 119,
]

func parseCombo(_ s: String) -> (CGKeyCode, CGEventFlags)? {
  var flags = CGEventFlags()
  var key: CGKeyCode? = nil
  for part in s.lowercased().split(separator: "+").map(String.init) {
    switch part {
    case "cmd", "command": flags.insert(.maskCommand)
    case "ctrl", "control": flags.insert(.maskControl)
    case "opt", "alt", "option": flags.insert(.maskAlternate)
    case "shift": flags.insert(.maskShift)
    case "fn": flags.insert(.maskSecondaryFn)
    default: key = keyCodes[part]
    }
  }
  guard let k = key else { return nil }
  return (k, flags)
}

var firstPostTime: Double = 0   // wall time of the first key-down posted (watch)
func postKey(_ code: CGKeyCode, _ flags: CGEventFlags, down: Bool) {
  if opt.dryRun { return }
  if down && firstPostTime == 0 { firstPostTime = Date().timeIntervalSince1970 }
  guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState),
                        virtualKey: code, keyDown: down)
  else { die(9, "cannot create key event") }
  e.flags = flags
  e.post(tap: .cghidEventTap)
}

func key(_ combo: String) {
  guard let (code, flags) = parseCombo(combo) else { die(2, "unknown key combo \(combo)") }
  requireRealInputAllowed()
  requireFrontmost()
  logLine("key", combo)
  postKey(code, flags, down: true)
  pause(ms: jitter(45, 95))
  postKey(code, flags, down: false)
  pause(ms: jitter(80, 160))
}

func typeText(_ text: String) {
  requireRealInputAllowed()
  requireFrontmost()
  logLine("type", text.replacingOccurrences(of: "\t", with: " "))
  for ch in text {
    if !opt.dryRun { requireFrontmost() }
    var u = Array(String(ch).utf16)
    for down in [true, false] {
      if opt.dryRun { continue }
      // Private source and explicit empty flags: on macOS 26 the HID state
      // kept Cmd from a previous combo (Cmd+L), so typed "h" became Cmd+H.
      guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState),
                            virtualKey: 0, keyDown: down) else { die(9, "key event") }
      e.flags = []
      e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: &u)
      e.post(tap: .cghidEventTap)
      pause(ms: down ? jitter(35, 80) : jitter(40, 140))
    }
  }
}

// MARK: - Windows and activation

func ownWindows() -> [[String: Any]] {
  guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                              kCGNullWindowID) as? [[String: Any]] else { return [] }
  return list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == opt.pid &&
                       (($0[kCGWindowLayer as String] as? Int) ?? 0) == 0 }
}

func rect(of w: [String: Any]) -> CGRect {
  let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
  return CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
}

// MARK: - Accessibility

func axAttr(_ e: AXUIElement, _ a: String) -> AnyObject? {
  var v: AnyObject?
  return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}

// With `within`, only elements whose centre is inside that rect match, and the
// main menu bar is not searched: its items ("Pin Tab" in Tab, "Settings..." in
// the app menu) share labels with the in-window ones and sit on the primary
// display, which made every such lookup fail with "outside the test display".
func axFind(_ label: String, role: String?, within: CGRect? = nil) -> AXUIElement? {
  // XN_AX_PICK=lowest returns the matching element lowest on screen instead of the
  // first in breadth-first order (a toolbar tab and a control share a label).
  let lowest = ProcessInfo.processInfo.environment["XN_AX_PICK"] == "lowest"
  var best: (AXUIElement, CGFloat)? = nil
  let app = AXUIElementCreateApplication(opt.pid)
  var queue: [AXUIElement] = [app]
  var seen = 0
  while !queue.isEmpty && seen < 20000 {
    let e = queue.removeFirst()
    seen += 1
    let r = axAttr(e, kAXRoleAttribute) as? String
    if within != nil && r == kAXMenuBarRole as String { continue }
    // The placeholder is what a still-empty field shows ("Search or enter address").
    let texts = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXHelpAttribute,
                 kAXPlaceholderValueAttribute]
      .compactMap { axAttr(e, $0) as? String }
    // "^Prefix" matches the start of a label (e.g. "^Pin or Unpin Tab shortcut").
    // "~part" matches anywhere in a label (menu items carry an emoji prefix: "📚  Work").
    let hit = label.hasPrefix("^") ? texts.contains { $0.hasPrefix(String(label.dropFirst())) }
            : label.hasPrefix("~") ? texts.contains { $0.contains(String(label.dropFirst())) }
                                   : texts.contains(label)
    if hit && (role == nil || r == role) {
      if let w = within {
        if let c = axCenter(e), inside(c, w) {
          if !lowest { return e }
          if best == nil || c.y > best!.1 { best = (e, c.y) }
        }
      } else { return e }
    }
    if let kids = axAttr(e, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: kids) }
  }
  return best?.0
}

// XN_AX_RECT="x,y,w,h" (points) narrows a search to elements centred in that
// rect, e.g. the sidebar: a page's web area carries the same title as its row.
func axRegion() -> CGRect {
  var region = testDisplay().bounds
  if let r = ProcessInfo.processInfo.environment["XN_AX_RECT"] {
    let v = r.split(separator: ",").compactMap { Double($0) }
    if v.count == 4 { region = region.intersection(CGRect(x: v[0], y: v[1], width: v[2], height: v[3])) }
  }
  return region
}

func axFrame(_ e: AXUIElement) -> CGRect? {
  guard let c = axCenter(e), let sv = axAttr(e, kAXSizeAttribute) else { return nil }
  var s = CGSize.zero
  AXValueGetValue(sv as! AXValue, .cgSize, &s)
  return CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
}

func axCenter(_ e: AXUIElement) -> CGPoint? {
  guard let pv = axAttr(e, kAXPositionAttribute), let sv = axAttr(e, kAXSizeAttribute) else {
    return nil
  }
  var p = CGPoint.zero, s = CGSize.zero
  AXValueGetValue(pv as! AXValue, .cgPoint, &p)
  AXValueGetValue(sv as! AXValue, .cgSize, &s)
  return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
}

// MARK: - CDP (Chromium remote debugging on 127.0.0.1 only)

func httpGet(_ url: URL, timeout: Double = 5) -> Data? {
  let sem = DispatchSemaphore(value: 0)
  var out: Data?
  URLSession.shared.dataTask(with: url) { d, _, _ in out = d; sem.signal() }.resume()
  _ = sem.wait(timeout: .now() + timeout)
  return out
}

func cdpEval(port: Int, target: String, expr: String) -> String? {
  guard let url = URL(string: "ws://127.0.0.1:\(port)/devtools/page/\(target)") else { return nil }
  let task = URLSession.shared.webSocketTask(with: url)
  task.resume()
  let msg: [String: Any] = ["id": 1, "method": "Runtime.evaluate",
                            "params": ["expression": expr, "returnByValue": true]]
  let body = String(data: try! JSONSerialization.data(withJSONObject: msg), encoding: .utf8)!
  let sem = DispatchSemaphore(value: 0)
  var result: String?
  task.send(.string(body)) { _ in
    task.receive { r in
      if case .success(.string(let s)) = r { result = s }
      sem.signal()
    }
  }
  _ = sem.wait(timeout: .now() + 5)
  task.cancel(with: .normalClosure, reason: nil)
  guard let s = result, let d = s.data(using: .utf8),
        let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
        let res = j["result"] as? [String: Any], let inner = res["result"] as? [String: Any]
  else { return result }
  if let v = inner["value"] {
    if let str = v as? String { return str }
    if let data = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]) {
      return String(data: data, encoding: .utf8)
    }
  }
  return "undefined"
}

// MARK: - Images

func loadImage(_ path: String) -> CGImage? {
  guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
    return nil
  }
  return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

func rgba(_ img: CGImage, crop: CGRect?) -> (Int, Int, [UInt8]) {
  let i = crop.flatMap { img.cropping(to: $0) } ?? img
  let w = i.width, h = i.height
  var buf = [UInt8](repeating: 0, count: w * h * 4)
  let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
  return (w, h, buf)
}

func imgDiff(_ a: String, _ b: String, crop: CGRect?) -> Double {
  guard let ia = loadImage(a), let ib = loadImage(b) else { die(9, "cannot read images") }
  let (wa, ha, pa) = rgba(ia, crop: crop), (wb, hb, pb) = rgba(ib, crop: crop)
  if wa != wb || ha != hb { return 1 }
  var diff = 0
  for i in stride(from: 0, to: pa.count, by: 4) {
    let m = max(abs(Int(pa[i]) - Int(pb[i])), abs(Int(pa[i + 1]) - Int(pb[i + 1])),
                abs(Int(pa[i + 2]) - Int(pb[i + 2])))
    if m > 8 { diff += 1 }
  }
  return Double(diff) / Double(max(1, wa * ha))
}

// MARK: - Frame watch (ScreenCaptureKit)

// Sends KEY, and meanwhile streams the Testing Display region at up to 60 fps.
// A single screencapture takes 100-300 ms to start, longer than the 250 ms
// animations being checked; the stream sees the frames in between.
final class FrameSink: NSObject, SCStreamOutput {
  var frames: [(t: Double, px: [UInt8])] = []
  let lock = NSLock()
  func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
    guard type == .screen, let pb = CMSampleBufferGetImageBuffer(sb) else { return }
    // Skip idle / blank status frames.
    if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
       let st = arr.first?[.status] as? Int, st != SCFrameStatus.complete.rawValue { return }
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), bpr = CVPixelBufferGetBytesPerRow(pb)
    var px = [UInt8](repeating: 0, count: w * h * 4)
    for y in 0..<h { memcpy(&px[y * w * 4], base + y * bpr, w * 4) }
    lock.lock(); frames.append((Date().timeIntervalSince1970, px)); lock.unlock()
  }
}

func watchKey(_ combo: String, region r: CGRect, ms: Double, pixelThreshold: Int, skipMs: Double) {
  let d = testDisplay()
  let abs = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height)
  guard d.bounds.contains(abs) else { die(4, "watch region \(fmt(abs)) is outside the test display") }
  // The action: a key combo, or "click:X,Y" for a left click.
  func act() {
    if combo.hasPrefix("click:") {
      let v = combo.dropFirst(6).split(separator: ",").compactMap { Double($0) }
      guard v.count == 2 else { die(2, "watch click:X,Y") }
      click(CGPoint(x: v[0], y: v[1]), d: d, kind: "left")
    } else { key(combo) }
  }
  if opt.dryRun { act(); print("dry watch"); exit(0) }
  let sem = DispatchSemaphore(value: 0)
  var content: SCShareableContent?
  SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { c, _ in content = c; sem.signal() }
  _ = sem.wait(timeout: .now() + 10)
  guard let sd = content?.displays.first(where: { $0.displayID == d.id }) else { die(9, "ScreenCaptureKit: display not found (screen recording permission?)") }
  let cfg = SCStreamConfiguration()
  cfg.sourceRect = CGRect(x: abs.minX - d.bounds.minX, y: abs.minY - d.bounds.minY, width: abs.width, height: abs.height)
  cfg.width = Int(abs.width); cfg.height = Int(abs.height)
  cfg.pixelFormat = kCVPixelFormatType_32BGRA
  cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
  cfg.showsCursor = false
  let stream = SCStream(filter: SCContentFilter(display: sd, excludingWindows: []), configuration: cfg, delegate: nil)
  let sink = FrameSink()
  do { try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: DispatchQueue(label: "xn.watch")) }
  catch { die(9, "stream output: \(error)") }
  stream.startCapture { e in if let e = e { FileHandle.standardError.write("startCapture: \(e)\n".data(using: .utf8)!) }; sem.signal() }
  _ = sem.wait(timeout: .now() + 10)
  Thread.sleep(forTimeInterval: 0.4)   // baseline frame
  var tKey = Date().timeIntervalSince1970
  act()
  if firstPostTime > 0 { tKey = firstPostTime }
  Thread.sleep(forTimeInterval: ms / 1000)
  stream.stopCapture { _ in sem.signal() }
  _ = sem.wait(timeout: .now() + 5)
  sink.lock.lock(); let fr = sink.frames; sink.lock.unlock()
  guard fr.count >= 2 else { die(9, "only \(fr.count) frames captured") }
  func diff(_ a: [UInt8], _ b: [UInt8]) -> Double {
    if a.count != b.count { return 1 }
    var n = 0
    for i in stride(from: 0, to: a.count, by: 4) {
      let m = max(Swift.abs(Int(a[i]) - Int(b[i])), Swift.abs(Int(a[i + 1]) - Int(b[i + 1])), Swift.abs(Int(a[i + 2]) - Int(b[i + 2])))
      if m > pixelThreshold { n += 1 }
    }
    return Double(n) / Double(a.count / 4)
  }
  // Baseline = last frame before the key; final = last frame.
  let before = fr.last(where: { $0.t <= tKey }) ?? fr[0]
  let last = fr[fr.count - 1]
  let total = diff(before.px, last.px)
  var mid = 0, firstChange = -1.0, lastChange = -1.0, firstVisible = -1.0
  for f in fr where f.t > tKey && firstVisible < 0 {
    if diff(before.px, f.px) > 0.002 { firstVisible = (f.t - tKey) * 1000 }
  }
  for f in fr where f.t > tKey + skipMs / 1000 {
    let a = diff(before.px, f.px), b = diff(f.px, last.px)
    if total > 0, a > 0.1 * total, b > 0.1 * total {
      mid += 1
      if firstChange < 0 { firstChange = (f.t - tKey) * 1000 }
      lastChange = (f.t - tKey) * 1000
    }
  }
  print(String(format: "frames=%d total=%.4f intermediate=%d first_ms=%.0f last_ms=%.0f visible_ms=%.0f", fr.count, total, mid, firstChange, lastChange, firstVisible))
  exit(0)
}

// MARK: - Self check (dry run): gate and clamp logic, no events

func selfcheck() {
  var fails = 0
  func expect(_ ok: Bool, _ what: String) {
    print("\(ok ? "ok  " : "FAIL") \(what)")
    if !ok { fails += 1 }
  }
  let d = testDisplay()
  let b = d.bounds
  expect(b.width >= 800 && b.height >= 600, "display \(d.name) \(fmt(b)) is usable")
  expect(inside(CGPoint(x: b.midX, y: b.midY), b), "centre accepted")
  expect(inside(CGPoint(x: b.minX + 2, y: b.minY + 2), b), "top-left corner +2 accepted")
  expect(!inside(CGPoint(x: b.minX - 1, y: b.midY), b), "1 pt left of display refused")
  expect(!inside(CGPoint(x: b.maxX, y: b.midY), b), "right edge refused")
  expect(!inside(CGPoint(x: b.midX, y: b.maxY + 50), b), "below display refused")
  for other in allDisplays() where other.id != d.id {
    let c = CGPoint(x: other.bounds.midX, y: other.bounds.midY)
    expect(!inside(c, b), "centre of other display \"\(other.name)\" refused")
  }
  for combo in ["cmd+t", "cmd+l", "ctrl+cmd+right", "ctrl+cmd+n", "ctrl+1", "cmd+,", "cmd+f",
                "escape", "return", "cmd+q", "shift+cmd+t", "ctrl+cmd+f", "cmd+w", "cmd+opt+p"] {
    expect(parseCombo(combo) != nil, "key combo \(combo) parses")
  }
  expect(parseCombo("cmd+nosuchkey") == nil, "unknown key refused")
  print(fails == 0 ? "selfcheck PASS" : "selfcheck FAIL (\(fails))")
  exit(fails == 0 ? 0 : 9)
}

// MARK: - Main

func num(_ i: Int) -> Double {
  guard opt.args.count > i, let v = Double(opt.args[i]) else { die(2, "argument \(i) must be a number") }
  return v
}

let cmd = opt.args.first ?? ""
switch cmd {
case "display":
  let d = testDisplay()
  print(String(format: "{\"name\":\"%@\",\"id\":%u,\"x\":%.0f,\"y\":%.0f,\"w\":%.0f,\"h\":%.0f,\"scale\":%.1f}",
               d.name, d.id, d.bounds.minX, d.bounds.minY, d.bounds.width, d.bounds.height, d.scale))
case "displays":
  for d in allDisplays() { print("\(d.name)\t\(d.id)\t\(fmt(d.bounds))\t@\(d.scale)x") }
case "selfcheck":
  selfcheck()
case "check-point":
  let d = testDisplay()
  requirePoint(CGPoint(x: num(1), y: num(2)), d)
  print("inside")
case "move":
  let d = testDisplay(); let p = CGPoint(x: num(1), y: num(2))
  requirePoint(p, d); requireRealInputAllowed(); requireFrontmost()
  logLine("move", fmt(p)); movePath(to: p, d: d)
case "click":
  click(CGPoint(x: num(1), y: num(2)), d: testDisplay(), kind: opt.args.count > 3 ? opt.args[3] : "left")
case "drag":
  drag(CGPoint(x: num(1), y: num(2)), CGPoint(x: num(3), y: num(4)), d: testDisplay())
case "scroll":
  scroll(CGPoint(x: num(1), y: num(2)), dx: Int32(num(3)), dy: Int32(num(4)), d: testDisplay())
case "swipe":
  let dir = opt.args.count > 3 ? opt.args[3] : "left"
  // Two-finger horizontal swipe: content moves with the fingers.
  scroll(CGPoint(x: num(1), y: num(2)), dx: dir == "left" ? -600 : 600, dy: 0, d: testDisplay(),
         kind: "swipe-\(dir)")
case "key":
  guard opt.args.count > 1 else { die(2, "key COMBO") }
  key(opt.args[1])
case "watch":
  guard opt.args.count > 6 else { die(2, "watch KEY|click:X,Y X Y W H MS [PIXEL_THRESHOLD [SKIP_MS]]") }
  watchKey(opt.args[1], region: CGRect(x: num(2), y: num(3), width: num(4), height: num(5)), ms: num(6),
           pixelThreshold: opt.args.count > 7 ? Int(num(7)) : 2, skipMs: opt.args.count > 8 ? num(8) : 0)
case "type":
  guard opt.args.count > 1 else { die(2, "type TEXT") }
  typeText(opt.args[1])
case "activate":
  requireRealInputAllowed()
  logLine("activate", "pid \(opt.pid)")
  if !opt.dryRun {
    guard let app = NSRunningApplication(processIdentifier: opt.pid) else { die(5, "no such app") }
    app.activate(options: [])
    for _ in 0..<30 where frontmostPid() != opt.pid { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
    if !stayedFrontmost(ms: 800) {
      // macOS 14+ cooperative activation ignores activate() from a background
      // CLI. Fall back to a real click on the test browser's own window strip
      // (XN_ACTIVATE_DY pt below the top, default 24, horizontal middle; 6 pt hit the resize edge), only on the Testing Display.
      let d = testDisplay()
      if let w = ownWindows().first(where: {
        let r = rect(of: $0); return r.width > 200 && inside(CGPoint(x: r.midX, y: r.midY), d.bounds)
      }) {
        let r = rect(of: w)
        let dy = Double(ProcessInfo.processInfo.environment["XN_ACTIVATE_DY"] ?? "") ?? 24
        let p = CGPoint(x: r.midX, y: r.minY + dy)
        requirePoint(p, d)
        requireOwnWindow(at: p)
        logLine("activate", "fallback click \(fmt(p))")
        movePath(to: p, d: d)
        postMouse(.leftMouseDown, p, .left)
        pause(ms: jitter(55, 110))
        postMouse(.leftMouseUp, p, .left)
        for _ in 0..<60 where frontmostPid() != opt.pid { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
      }
    }
    if !stayedFrontmost(ms: 800) { die(6, "activation failed or did not stick") }
  }
case "ax-trusted":
  // Accessibility (CGEvent posting and AX reads) for the process running the driver.
  print(AXIsProcessTrusted() ? "yes" : "no")
case "frontmost":
  print(frontmostPid())
case "windows":
  let d = testDisplay()
  for w in ownWindows() {
    let r = rect(of: w)
    let c = CGPoint(x: r.midX, y: r.midY)
    print("\(w[kCGWindowNumber as String] ?? 0)\t\(fmt(r))\t\(inside(c, d.bounds) ? "on-test-display" : "OFF-TEST-DISPLAY")")
  }
case "blockers":
  // Foreign windows above normal level that cover part of the Testing Display
  // (crash dialogs, alerts, other apps' panels). They swallow clicks; reported,
  // never touched. Exit 0 and no output = clear.
  let d = testDisplay()
  let skip: Set<String> = ["Window Server", "Dock", "Control Center", "SystemUIServer",
                           "Notification Center", "WindowManager", "Spotlight"]
  let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
  var found = 0
  for w in list {
    let layer = w[kCGWindowLayer as String] as? Int ?? 0
    let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
    if owner == "BetterDisplay",
       ((w[kCGWindowName as String] as? String) ?? "").hasPrefix("BetterDisplay Brightness Overlay") { continue }  // click-through
    guard layer > 0, !skip.contains(owner), let b = w[kCGWindowBounds as String] as? NSDictionary,
          let r = CGRect(dictionaryRepresentation: b), r.width > 40, r.height > 40,
          r.intersects(d.bounds) else { continue }
    print("\(owner) layer \(layer) at \(fmt(r))"); found += 1
  }
  exit(found == 0 ? 0 : 1)
case "wait-window":
  let d = testDisplay(); let limit = num(1); let t0 = Date()
  while Date().timeIntervalSince(t0) < limit {
    if let w = ownWindows().first(where: { rect(of: $0).width > 200 }) {
      let r = rect(of: w)
      if !inside(CGPoint(x: r.midX, y: r.midY), d.bounds) { die(6, "window \(fmt(r)) is off the test display") }
      print(Int(Date().timeIntervalSince(t0) * 1000)); exit(0)
    }
    usleep(5_000)
  }
  die(8, "no window within \(limit) s")
case "ax-dump":
  // Read-only: role / label / value of every element centred on the test display (diagnostics).
  if opt.dryRun { exit(0) }
  if !AXIsProcessTrusted() { die(6, "accessibility access not granted to this terminal") }
  var q: [(AXUIElement, Int)] = [(AXUIElementCreateApplication(opt.pid), 0)]
  var n = 0
  while !q.isEmpty && n < 6000 {
    let (e, depth) = q.removeFirst(); n += 1
    let r = (axAttr(e, kAXRoleAttribute) as? String) ?? "?"
    if r == kAXMenuBarRole as String { continue }
    let t = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute].compactMap { axAttr(e, $0) as? String }
    if !t.isEmpty && (axCenter(e).map { inside($0, testDisplay().bounds) } ?? false) {
      print("\(String(repeating: " ", count: min(depth, 12)))\(r) \(t.joined(separator: " | "))")
    }
    if let kids = axAttr(e, kAXChildrenAttribute) as? [AXUIElement] { for k in kids { q.append((k, depth + 1)) } }
  }
case "ax-find", "ax-press", "ax-value", "ax-rect", "ax-actions", "ax-action":
  guard opt.args.count > 1 else { die(2, "\(cmd) LABEL") }
  if opt.dryRun { let d = testDisplay(); print(fmt(CGPoint(x: d.bounds.midX, y: d.bounds.midY)).replacingOccurrences(of: ",", with: " ")); exit(0) }
  if !AXIsProcessTrusted() { die(6, "accessibility access not granted to this terminal") }
  // ax-find / ax-value / ax-press / ax-rect LABEL [ROLE]; ax-action's 2nd arg is the action.
  let wantRole: String? = (cmd == "ax-action" || cmd == "ax-actions")
    ? ProcessInfo.processInfo.environment["XN_AX_ROLE"]   // optional: restrict actions to one role (AXRow)
    : (opt.args.count > 2 ? opt.args[2] : nil)
  guard let e = axFind(opt.args[1], role: wantRole, within: axRegion()) else {
    die(5, "no AX element \"\(opt.args[1])\"")
  }
  if cmd == "ax-press" {
    requireRealInputAllowed(); logLine("ax-press", opt.args[1])
    AXUIElementPerformAction(e, kAXPressAction as CFString)
  } else if cmd == "ax-actions" {
    // Custom actions come as "Name:Mute Tab\nTarget:0x0\nSelector:(null)"; print the names.
    var names: CFArray?
    AXUIElementCopyActionNames(e, &names)
    for n in (names as? [String]) ?? [] {
      print(n.hasPrefix("Name:") ? String(n.dropFirst(5).prefix { $0 != "\n" }) : n)
    }
  } else if cmd == "ax-action" {
    guard opt.args.count > 2 else { die(2, "ax-action LABEL ACTION") }
    requireRealInputAllowed(); logLine("ax-action", "\(opt.args[1]) \(opt.args[2])")
    var names: CFArray?
    AXUIElementCopyActionNames(e, &names)
    guard let full = ((names as? [String]) ?? []).first(where: { $0.hasPrefix("Name:\(opt.args[2])\n") || $0 == opt.args[2] }) else {
      die(5, "element has no action \"\(opt.args[2])\"")
    }
    AXUIElementPerformAction(e, full as CFString)
  } else if cmd == "ax-rect" {
    guard let r = axFrame(e) else { die(5, "element has no frame") }
    if !inside(CGPoint(x: r.midX, y: r.midY), testDisplay().bounds) { die(4, "element is outside the test display") }
    print(String(format: "%.0f %.0f %.0f %.0f", r.minX, r.minY, r.width, r.height))
  } else if cmd == "ax-value" {
    print((axAttr(e, kAXValueAttribute) as? String) ?? (axAttr(e, kAXValueAttribute).map { "\($0)" } ?? ""))
  } else {
    guard let c = axCenter(e) else { die(5, "element has no frame") }
    let d = testDisplay()
    if !inside(c, d.bounds) { die(4, "element centre \(fmt(c)) is outside the test display") }
    print(String(format: "%.0f %.0f", c.x, c.y))
  }
case "ax-menu", "ax-menu-list":
  // The test browser's own menu bar. ax-menu presses one leaf item (no pointer);
  // same gate as real input, and only while the test browser is frontmost.
  guard opt.args.count > (cmd == "ax-menu" ? 2 : 1) else { die(2, "ax-menu TITLE ITEM [SUBITEM] | ax-menu-list TITLE") }
  let path = Array(opt.args.dropFirst())
  if cmd == "ax-menu" { requireRealInputAllowed(); requireFrontmost(); logLine("ax-menu", path.joined(separator: " > ")) }
  if opt.dryRun { exit(0) }
  if !AXIsProcessTrusted() { die(6, "accessibility access not granted to this terminal") }
  func kids(_ e: AXUIElement) -> [AXUIElement] { (axAttr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
  func title(_ e: AXUIElement) -> String { (axAttr(e, kAXTitleAttribute) as? String) ?? "" }
  let app = AXUIElementCreateApplication(opt.pid)
  guard let bar = kids(app).first(where: { (axAttr($0, kAXRoleAttribute) as? String) == kAXMenuBarRole as String })
  else { die(5, "no menu bar") }
  // The Chromium build titles the menu "Tabs", the standalone shell "Tab".
  guard var item = kids(bar).first(where: { title($0) == path[0] })
          ?? kids(bar).first(where: { path[0] == "Tabs" && title($0) == "Tab" })
  else { die(5, "no menu \"\(path[0])\"") }
  for name in path.dropFirst() {
    guard let next = kids(item).flatMap({ kids($0) }).first(where: { title($0) == name })
    else { die(5, "no menu item \"\(name)\"") }
    item = next
  }
  if cmd == "ax-menu-list" {
    for i in kids(item).flatMap({ kids($0) }) where !title(i).isEmpty { print(title(i)) }
  } else {
    if (axAttr(item, kAXEnabledAttribute) as? Bool) == false { die(5, "menu item is disabled") }
    AXUIElementPerformAction(item, kAXPressAction as CFString)
  }
case "cdp-list":
  guard let data = httpGet(URL(string: "http://127.0.0.1:\(Int(num(1)))/json/list")!) else {
    die(5, "no CDP endpoint")
  }
  FileHandle.standardOutput.write(data)
case "cdp-eval":
  guard opt.args.count > 3 else { die(2, "cdp-eval PORT TARGET EXPR") }
  guard let r = cdpEval(port: Int(num(1)), target: opt.args[2], expr: opt.args[3]) else {
    die(5, "CDP eval failed")
  }
  print(r)
case "imgdiff":
  guard opt.args.count > 2 else { die(2, "imgdiff A B [X Y W H]") }
  let crop = opt.args.count > 6 ? CGRect(x: num(3), y: num(4), width: num(5), height: num(6)) : nil
  print(String(format: "%.4f", imgDiff(opt.args[1], opt.args[2], crop: crop)))
case "rss":
  var info = proc_taskinfo()
  let n = proc_pidinfo(opt.pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
  if n <= 0 { die(5, "no such process") }
  print(info.pti_resident_size / 1_048_576)
default:
  die(2, "unknown command \"\(cmd)\"; see the header of xn_driver.swift")
}
