// A stand-in for an app with a non-activating capture panel. Opens the panel over Spotlight, gives the keyboard back in
// several ways, and prints which process the keys go to, both in Spotlight and after the app under it is clicked.
// Usage: standin <self|textedit>
import AppKit
import ApplicationServices
import Carbon

setbuf(stdout, nil)
let start = Date()
func say(_ s: String) { print(String(format: "[%7.2fs] ", Date().timeIntervalSince(start)) + s) }
final class Panel: NSPanel { override var canBecomeKey: Bool { true } }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 60, y: 300, width: 500, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
let view = NSTextView(frame: window.contentView!.bounds)
window.contentView = view; window.title = "standin"
let panel = Panel(contentRect: NSRect(x: 700, y: 200, width: 500, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
let field = NSTextField(frame: panel.contentView!.bounds)
panel.contentView!.addSubview(field); panel.level = .floating; panel.hidesOnDeactivate = false
app.finishLaunching()

func wait(_ s: Double) {
  let end = Date().addingTimeInterval(s)
  while Date() < end {
    if let e = app.nextEvent(matching: .any, until: min(end, Date().addingTimeInterval(0.02)), inMode: .default, dequeue: true) { app.sendEvent(e) }
  }
}
var targets: [String] = []
let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
  eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, _, e, _ in
    targets.append(NSRunningApplication(processIdentifier: pid_t(e.getIntegerValueField(.eventTargetUnixProcessID)))?.localizedName ?? "?")
    return Unmanaged.passUnretained(e)
  }, userInfo: nil)!
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)

let source = CGEventSource(stateID: .hidSystemState)
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
  for down in [true, false] {
    let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
    e.flags = flags; e.post(tap: .cghidEventTap); wait(0.04)
  }
}
let codes: [Character: CGKeyCode] = ["a":0,"s":1,"d":2,"e":14,"r":15,"t":17,"o":31,"l":37,"n":45,"m":46,"b":11,"x":7,"c":8]
func type(_ s: String) -> String {
  targets = []; for c in s { key(codes[c]!); wait(0.05) }; wait(0.6)
  return Set(targets).sorted().joined(separator: "+")
}
func click(_ p: CGPoint) {
  for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
    CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
  }
  wait(0.25)
}
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v }
@discardableResult func set(_ e: AXUIElement, _ n: String, _ v: CFTypeRef = kCFBooleanTrue) -> Int32 { AXUIElementSetAttributeValue(e, n as CFString, v).rawValue }
func focused() -> AXUIElement? { attr(AXUIElementCreateSystemWide(), "AXFocusedUIElement").map { $0 as! AXUIElement } }
func pid(_ e: AXUIElement) -> pid_t { var p: pid_t = 0; AXUIElementGetPid(e, &p); return p }
func name(_ p: pid_t) -> String { NSRunningApplication(processIdentifier: p)?.localizedName ?? "?" }
func activate(_ id: String) { NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == id }?.activate() }

let under = CommandLine.arguments[1]
var edit: AXUIElement?
if under == "textedit" {
  try! "".write(toFile: "/tmp/standin.txt", atomically: true, encoding: .utf8)
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-a", "TextEdit", "/tmp/standin.txt"]; try! p.run(); wait(6)
  let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first!
  let ax = AXUIElementCreateApplication(running.processIdentifier); var found: [AXUIElement] = []
  for _ in 0..<20 { found = attr(ax, "AXWindows") as? [AXUIElement] ?? []; if !found.isEmpty { break }; wait(1) }
  guard let w = found.first else { say("TextEdit has no window, trusted \(AXIsProcessTrusted())"); exit(3) }
  var pos = CGPoint(x: 60, y: 380), size = CGSize(width: 500, height: 400)
  set(w, "AXPosition", AXValueCreate(.cgPoint, &pos)!); set(w, "AXSize", AXValueCreate(.cgSize, &size)!)
  edit = focused()
} else { window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view) }
// Brings the app under Spotlight to the front from another app, which also clears a wrong keyboard state.
func reset() {
  activate("com.apple.finder"); wait(0.8)
  if under == "textedit" { activate("com.apple.TextEdit") } else { app.activate(ignoringOtherApps: true) }
  wait(0.8); click(CGPoint(x: 300, y: 600)); wait(0.3)
}
func content() -> String { under == "textedit" ? (edit.flatMap { attr($0, "AXValue") as? String } ?? "?") : view.string }

typealias PSN = ProcessSerialNumber
let skylight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
let services = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
func symbol<T>(_ n: String, _ lib: UnsafeMutableRawPointer?, _ t: T.Type) -> T? { dlsym(lib, n).map { unsafeBitCast($0, to: t) } }
typealias Set1 = @convention(c) (UnsafeMutablePointer<PSN>) -> Int32
typealias SetWithOptions = @convention(c) (UnsafeMutablePointer<PSN>, UInt32, UInt32) -> Int32
func psn(_ p: pid_t) -> PSN {
  var r = PSN(); _ = symbol("GetProcessForPID", services, (@convention(c) (pid_t, UnsafeMutablePointer<PSN>) -> Int32).self)!(p, &r); return r
}
// Resets who has the keyboard to the app in front.
func repair(_ how: String, _ spotlight: pid_t) {
  let front = NSWorkspace.shared.frontmostApplication!
  var f = psn(front.processIdentifier), s = psn(spotlight)
  switch how {
  case "carbon": say("   SetFrontProcess -> \(symbol("SetFrontProcess", services, Set1.self)?(&f) ?? -999)")
  case "slps": say("   _SLPSSetFrontProcessWithOptions -> \(symbol("_SLPSSetFrontProcessWithOptions", skylight, SetWithOptions.self)?(&f, 0, 0x200) ?? -999)")
  case "release": say("   CPSReleaseKeyFocus Spotlight -> \(symbol("CPSReleaseKeyFocus", skylight, Set1.self)?(&s) ?? -999)")
  case "steal": say("   CPSStealKeyFocus front -> \(symbol("CPSStealKeyFocus", skylight, Set1.self)?(&f) ?? -999)")
  case "dance":
    if front.processIdentifier == getpid() { app.deactivate(); wait(0.05); app.activate(ignoringOtherApps: true) }
    else { app.activate(ignoringOtherApps: true); wait(0.1); front.activate(options: [.activateIgnoringOtherApps]) }
  default: break
  }
}
func give(_ owner: AXUIElement) {
  if app.isActive && app.keyWindow == nil { window.makeKey() }
  if let w = attr(owner, "AXWindow").map({ $0 as! AXUIElement }) { set(w, "AXMain"); AXUIElementPerformAction(w, "AXRaise" as CFString) }
  set(owner, "AXFocused")
}
// The process that macOS sends the keys to. The function is private, and used only to log.
func holder() -> String {
  var p = PSN(); var a: UInt64 = 0, b: UInt64 = 0
  typealias F = @convention(c) (UnsafeMutablePointer<PSN>, UnsafeMutablePointer<UInt64>, UnsafeMutablePointer<UInt64>) -> Int32
  _ = symbol("CPSGetKeyFocusProcess", skylight, F.self)?(&p, &a, &b)
  var q: pid_t = 0
  _ = symbol("GetProcessPID", services, (@convention(c) (UnsafeMutablePointer<PSN>, UnsafeMutablePointer<pid_t>) -> Int32).self)!(&p, &q)
  return name(q)
}
func front() -> pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0 }
// The normal windows on screen, front to back.
func order() -> String {
  let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
  return l.filter { ($0["kCGWindowLayer"] as? Int) == 0 }.compactMap { $0["kCGWindowOwnerName"] as? String }.joined(separator: ">")
}
let setFront = symbol("SetFrontProcessWithOptions", services, (@convention(c) (UnsafeMutablePointer<PSN>, UInt32) -> Int32).self)!
// Makes another app the app in front for a moment, which resets who has the keyboard to the app in front.
func swap(_ other: pid_t, _ ms: Double) {
  let was = front(), z = order()
  var o = psn(other), w = psn(was)
  let first = setFront(&o, 1); if ms > 0 { usleep(UInt32(ms * 1000)) }; let second = setFront(&w, 1)
  let h = holder(); wait(0.15)
  say("   swap \(ms) ms: \(first) \(second), front \(name(front())), keys go to \(h) then \(holder()); windows \(z) -> \(order())")
}
let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first!.processIdentifier
func running(_ id: String) -> pid_t { NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier ?? 0 }
let dock = running("com.apple.dock"), sysui = running("com.apple.systemuiserver")
say("dock \(dock), SystemUIServer \(sysui)")
let p2 = Process(); p2.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p2.arguments = ["/tmp/"]; try! p2.run(); wait(2)
// Samples which process the keys go to, every 5 ms, while the box closes.
func timeline(_ body: () -> Void) {
  let start = Date(); var changes: [String] = [], last = "", stop = false
  let done = DispatchSemaphore(value: 0)
  Thread.detachNewThread {
    while !stop { let h = holder(); if h != last { last = h; changes.append("\(Int(Date().timeIntervalSince(start) * 1000)) ms \(h)") }; usleep(5000) }
    done.signal()
  }
  body(); stop = true; done.wait()
  say("   keys go to: " + changes.joined(separator: ", "))
}
func owns(_ owner: AXUIElement) -> Bool { focused().map { CFEqual($0, owner) } ?? false }
// After the box has closed: frees the keyboard once nothing has it, which is when the panel under the box has closed.
var watching = false
func watch(_ owner: AXUIElement) {
  watching = true; let me = getpid(), start = Date()
  Thread.detachNewThread {
    var none = 0
    while watching {
      usleep(100000)
      let f = focused()
      none = f == nil ? none + 1 : 0
      if let f = f, pid(f) != pid(owner) { say("   watch: \(name(pid(f))) has the keyboard, \(pid(f) == me)"); break }
      if none == 2 {
        let w = front(); var d = psn(dock), g = psn(w); let a = setFront(&d, 1); usleep(20000); let b = setFront(&g, 1)
        say("   watch: freed the keyboard for \(name(w)) after \(Int(Date().timeIntervalSince(start) * 1000)) ms: \(a) \(b)"); break
      }
    }
  }
}
let ways: [String: [String]] = [
  "a": ["watch click", "watch esc", "watch click", "watch esc", "none"],
  "b": ["watch back", "watch away", "watch back", "watch away", "watch click", "watch esc"],
  "full": ["watch click", "watch esc", "watch click", "watch esc"]]
if CommandLine.arguments[2] == "full", let e = edit, let w = attr(e, "AXWindow") { say("full screen -> \(set(w as! AXUIElement, "AXFullScreen"))"); wait(3) }
for way in ways[CommandLine.arguments[2]]! {
  let parts = way.split(separator: " ").map(String.init), how = parts[0], ms = parts.count > 1 ? Double(parts[1]) ?? 0 : 0
  reset(); let before = content()
  key(49, .maskCommand); wait(1.2); _ = type("test"); wait(0.3)
  guard let owner = focused(), name(pid(owner)) == "Spotlight" else { say("\(way): Spotlight has no keyboard"); key(53); key(53); continue }
  panel.makeKeyAndOrderFront(nil); wait(0.4); _ = type("box")
  var back = "-", search = "-"
  if how == "watch" {
    // away: the app under Spotlight is clicked while the box is open. back: Spotlight is clicked while the box is open.
    let what = parts[1], z = order(); var spot = CGPoint(x: 300, y: 600)
    if what == "back", let v = attr(owner, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &spot); spot.x += 60; spot.y += 12 }
    if what == "back" || what == "away" { click(spot); wait(0.15); say("   clicked while open: box key \(panel.isKeyWindow), keys go to \(holder())"); panel.orderOut(nil) }
    else { panel.orderOut(nil); wait(0.1); if !owns(owner) { give(owner) }; wait(0.1) }
    watch(owner)
    if what != "away" { wait(0.3); back = type("more"); search = attr(owner, "AXValue") as? String ?? "?" }
    if what == "esc" { key(53); wait(0.15); key(53); wait(0.15); key(53) } else if what != "away" { click(CGPoint(x: 300, y: 600)) }
    wait(0.4); let after = type("landed"); watching = false
    let good = content().count - before.count >= 6 && (what == "away" || back == "Spotlight")
    say("RESULT \(under) \(way): then keys -> \(back) (\(search)); after closing Spotlight -> \(after); front \(name(front())); windows \(z) -> \(order()); \(good ? "OK" : "BROKEN")")
    key(53); wait(0.2); continue
  }
  if how.hasPrefix("click") {
    var spot = CGPoint(x: 300, y: 600)
    if how == "click-back", let v = attr(owner, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &spot); spot.x += 60; spot.y += 12 }
    click(spot); wait(0.3); panel.orderOut(nil); wait(0.1)
    let f = focused()
    say("   clicked: keys go to \(holder()), front \(name(front())), focus \(f.map { name(pid($0)) + " " + (attr($0, "AXRole") as? String ?? "") } ?? "none")")
    if how == "click-dock" { swap(dock, ms) }
  } else {
    if how == "em" {
      // As em does it: the switch and the hiding block the main thread. The second try is only needed if the first did not last.
      let z = order(); var tries = 0
      timeline {
        var d = psn(dock), f = psn(front()); _ = setFront(&d, 1); usleep(20000); _ = setFront(&f, 1)
        panel.orderOut(nil); wait(ms / 1000)
        if !owns(owner) { give(owner); tries += 1 }
        wait(0.1); if !owns(owner) { give(owner); tries += 1 }
        wait(0.2)
      }
      say("   given \(tries) times, Spotlight has it \(owns(owner)); front \(name(front())); windows \(z) -> \(order())")
      back = type("more"); search = attr(owner, "AXValue") as? String ?? "?"
      click(CGPoint(x: 300, y: 600)); wait(0.5); click(CGPoint(x: 300, y: 600))
      let after = type("landed")
      say("RESULT \(under) \(way): then keys -> \(back) (\(search)); after the click -> \(after); front \(name(front())); \(content().count - before.count >= 6 && back == "Spotlight" ? "OK" : "BROKEN")")
      key(53); wait(0.2); continue
    }
    if how == "dock-hide" { swap(dock, ms) }
    panel.orderOut(nil); wait(0.1)
    if how == "dock" { swap(dock, ms) }; if how == "sysui" { swap(sysui, ms) }
    if how != "nothing" { give(owner) }; wait(0.4)
    back = type("more"); search = attr(owner, "AXValue") as? String ?? "?"
    click(CGPoint(x: 300, y: 600)); wait(0.5)
  }
  click(CGPoint(x: 300, y: 600))
  let after = type("landed")
  say("RESULT \(under) \(way): then keys -> \(back) (\(search)); after the click -> \(after); front \(name(front())); \(content().count - before.count >= 6 ? "OK" : "BROKEN")")
  key(53); wait(0.2)
}
