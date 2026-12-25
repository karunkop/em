// A stand-in for an app with a non-activating capture panel. Opens the panel over Spotlight, gives the keyboard back in
// several ways, and prints which process the keys go to, both in Spotlight and after the app under it is clicked.
// Usage: standin <self|textedit>
import AppKit
import ApplicationServices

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
    CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); wait(0.08)
  }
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
  let ax = AXUIElementCreateApplication(running.processIdentifier); let w = (attr(ax, "AXWindows") as! [AXUIElement])[0]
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

// Makes the app that is already in front the front app again.
func reactivate(_ how: String) {
  let front = NSWorkspace.shared.frontmostApplication!
  switch how {
  case "ax" where front.processIdentifier != getpid(): say("   AXFrontmost -> \(set(AXUIElementCreateApplication(front.processIdentifier), "AXFrontmost"))")
  case "ax": app.activate(ignoringOtherApps: true)
  default: say("   activate -> \(front.activate(options: [.activateIgnoringOtherApps]))")
  }
}
func give(_ way: String, _ owner: AXUIElement) {
  if app.isActive && app.keyWindow == nil { window.makeKey() }
  let w = attr(owner, "AXWindow").map { $0 as! AXUIElement }
  if way.hasPrefix("reactivate") { reactivate(way.hasSuffix("ax") ? "ax" : "run"); wait(0.05) }
  switch way {
  case "nothing": return
  case "focus-only": set(owner, "AXFocused")
  case "raise-only": if let w { AXUIElementPerformAction(w, "AXRaise" as CFString) }
  default:
    if let w { set(w, "AXMain"); AXUIElementPerformAction(w, "AXRaise" as CFString) }
    set(owner, "AXFocused")
  }
}
for way in ["no-panel", "v5", "nothing", "focus-only", "raise-only", "reactivate-ax", "reactivate-run", "v5-late", "v5"] {
  reset(); let before = content()
  key(49, .maskCommand); wait(1.5); _ = type("test"); wait(0.5)
  guard let owner = focused(), name(pid(owner)) == "Spotlight" else { say("\(way): Spotlight has no keyboard"); key(53); key(53); continue }
  var boxKeys = "-"
  if way != "no-panel" {
    panel.makeKeyAndOrderFront(nil); wait(0.5); boxKeys = type("box"); wait(0.2)
    panel.orderOut(nil); wait(0.1)
    let f = focused(); say("   \(way): after the panel, focus \(f.map { name(pid($0)) + " " + (attr($0, "AXRole") as? String ?? "") } ?? "none")")
    give(way, owner); wait(0.5)
  }
  let back = type("more"); let search = attr(owner, "AXValue") as? String ?? "?"
  click(CGPoint(x: 300, y: 600)); wait(0.8); click(CGPoint(x: 300, y: 600)); wait(0.4)
  if way == "v5-late" { reactivate("ax"); wait(0.4) }
  let after = type("landed")
  let ok = content().count - before.count >= 6
  say("RESULT \(under) \(way): panel keys -> \(boxKeys); then keys -> \(back) (\(search)); after the click -> \(after); front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"); \(ok ? "OK" : "BROKEN")")
  key(53); wait(0.2)
}
