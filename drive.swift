// Repeats the steps reported in issue 6528 with synthetic input, and prints which process each key is sent to.
import AppKit
import ApplicationServices

let out = "shots"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
setbuf(stdout, nil)
let start = Date()
func say(_ s: String) { print(String(format: "[drive %7.3fs] ", Date().timeIntervalSince(start)) + s) }
func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func name(_ pid: pid_t) -> String { "\(pid) \(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?")" }

// Listens only. The target process is the app that the window server sends the key to.
let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
  eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, _, e, _ in
    let pid = pid_t(e.getIntegerValueField(.eventTargetUnixProcessID))
    say("key \(e.getIntegerValueField(.keyboardEventKeycode)) goes to \(name(pid))")
    return Unmanaged.passUnretained(e)
  }, userInfo: nil)
if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) } else { say("no event tap") }

let source = CGEventSource(stateID: .hidSystemState)
func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
  for down in [true, false] {
    let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
    e.flags = flags; e.post(tap: .cghidEventTap); wait(0.03)
  }
}
let codes: [Character: CGKeyCode] = ["a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"o":31,"u":32,"i":34,"p":35,"l":37,"n":45,"m":46,"k":40,"j":38,"x":7,"z":6," ":49]
func type(_ s: String) { for c in s { key(codes[c]!) ; wait(0.05) } }
func click(_ p: CGPoint) {
  for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
    CGEvent(mouseEventSource: source, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap); wait(0.08)
  }
}
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v }
func text(_ e: AXUIElement, _ depth: Int = 0) -> [String] {
  if depth > 40 { return [] }
  var r: [String] = []
  if (attr(e, "AXRole") as? String) == "AXStaticText", let v = attr(e, "AXValue") as? String { r.append(v) }
  for c in (attr(e, "AXChildren") as? [AXUIElement]) ?? [] { r += text(c, depth + 1) }
  return r
}
let em = NSRunningApplication.runningApplications(withBundleIdentifier: "com.thinkwithem.em").first!
let emAX = AXUIElementCreateApplication(em.processIdentifier)
AXUIElementSetAttributeValue(emAX, "AXManualAccessibility" as CFString, kCFBooleanTrue)
var shot = 0
func state(_ label: String) {
  shot += 1
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "\(out)/\(String(format: "%02d", shot))-\(label).png"]; try? p.run(); p.waitUntilExit()
  var who = "none"
  if let f = attr(AXUIElementCreateSystemWide(), "AXFocusedUIElement") {
    var pid: pid_t = 0; AXUIElementGetPid(f as! AXUIElement, &pid)
    who = "\(name(pid)) \(attr(f as! AXUIElement, "AXRole") as? String ?? "") value=\(attr(f as! AXUIElement, "AXValue") as? String ?? "")"
  }
  say("== \(label): front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"); focus \(who); em text \(text(emAX))")
}
func mainFrame() -> CGRect {
  for w in (attr(emAX, "AXWindows") as? [AXUIElement]) ?? [] where (attr(w, "AXTitle") as? String) == "em" {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = attr(w, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = attr(w, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
  }
  return .zero
}
let box: CGEventFlags = [.maskControl, .maskAlternate]

em.activate(); wait(2)
let f = mainFrame(); say("em window \(f), trusted \(AXIsProcessTrusted())")
state("start")
// "New, empty thoughtspace" on the welcome screen, at the place measured on the 1024x768 window.
click(CGPoint(x: f.minX + 511, y: f.minY + 331)); wait(3)
key(36); wait(1); type("before"); wait(1); state("typed-in-em")
let mode = CommandLine.arguments.dropFirst().first ?? "box"
key(49, .maskCommand); wait(2); type("caret"); wait(1.5); state("spotlight")
if mode == "box" {
  key(49, box); wait(1.5); type("capture"); wait(0.5); state("box-over-spotlight")
  key(36); wait(1.5); state("box-closed")
  type("more"); wait(1); state("typed-in-spotlight")
}
click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(1.5); state("clicked-em")
click(CGPoint(x: f.minX + 130, y: f.minY + 136)); wait(1); state("clicked-thought")
type("landed"); wait(1.5); state("typed-after")
print(text(emAX).contains { $0.contains("landed") } ? "RESULT \(mode): typing reaches em" : "RESULT \(mode): typing does NOT reach em")
