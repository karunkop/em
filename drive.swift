// Repeats the steps reported in issue 6528 with synthetic input, and prints which process each key is sent to.
import AppKit
import ApplicationServices
import Vision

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
// em's log so far. New lines are printed with this script's clock.
var logged = 0
func emLog() -> String {
  let all = (try? String(contentsOfFile: "em.log", encoding: .utf8)) ?? ""
  let lines = all.split(separator: "\n")
  for l in lines.dropFirst(logged) { say("    em: \(l)") }
  logged = lines.count
  return all
}
func count(_ t: String) -> Int { emLog().components(separatedBy: t).count - 1 }
// Waits until em has logged a text more often than before.
func waitFor(_ t: String, more than: Int, _ limit: Double = 20) {
  let end = Date().addingTimeInterval(limit)
  while count(t) <= than { if Date() > end { say("!! no \(t) in \(limit)s"); return }; wait(0.1) }
}
func read(_ file: String) -> String {
  let q = VNRecognizeTextRequest(); q.usesLanguageCorrection = false
  try? VNImageRequestHandler(url: URL(fileURLWithPath: file)).perform([q])
  return (q.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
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
@discardableResult func state(_ label: String) -> String {
  shot += 1; _ = emLog()
  let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); let file = "\(out)/\(String(format: "%02d", shot))-\(label).png"; p.arguments = ["-x", file]; try? p.run(); p.waitUntilExit()
  var who = "none"
  if let f = attr(AXUIElementCreateSystemWide(), "AXFocusedUIElement") {
    var pid: pid_t = 0; AXUIElementGetPid(f as! AXUIElement, &pid)
    who = "\(name(pid)) \(attr(f as! AXUIElement, "AXRole") as? String ?? "") value=\(attr(f as! AXUIElement, "AXValue") as? String ?? "")"
  }
  say("== \(label): front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"); focus \(who); em text \(text(emAX).filter { ![" | ", "Status: ", "Offline", "TSID: "].contains($0) }.suffix(3))")
  return read(file).lowercased()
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
// Ways to press Control+Option+Space: with the modifier keys pressed as well, through System Events, or with flags only.
func modifier(_ code: CGKeyCode, _ down: Bool, _ flags: CGEventFlags) {
  let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
  e.type = .flagsChanged; e.flags = flags; e.post(tap: .cghidEventTap); wait(0.05)
}
func run(_ path: String, _ args: [String]) {
  let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
  do { try p.run(); p.waitUntilExit() } catch { say("!! \(path): \(error)") }
}
func shortcut() {
  switch mode {
  case "box-osa": run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to key code 49 using {control down, option down}"])
  case "box-flags": key(49, box)
  default:
    modifier(59, true, .maskControl); modifier(58, true, box)
    key(49, box)
    modifier(58, false, .maskControl); modifier(59, false, [])
  }
}
func lands(_ word: String, _ label: String) {
  type(word); wait(2.5)
  let seen = state(label)
  say("RESULT \(mode) \(label): \(seen.contains(word) ? "typing reaches em" : "typing does NOT reach em")")
}
if mode.contains("warm") {
  let opened = count("box Focused(true)"); shortcut(); waitFor("box Focused(true)", more: opened, 8); wait(1); state("box-over-em")
  key(53); wait(2)
}
key(49, .maskCommand); wait(4); type("caret"); wait(6); state("spotlight")
if mode != "no-box" {
  let opened = count("box Focused(true)"); shortcut(); waitFor("box Focused(true)", more: opened, 8)
  if count("box Focused(true)") <= opened { run("/usr/bin/sudo", ["-n", "/usr/bin/sample", "\(em.processIdentifier)", "2", "-file", "\(FileManager.default.currentDirectoryPath)/sample.log"]) }
  wait(1); state("box-over-spotlight")
  type("capture"); wait(1); let closed = count("keyboard settled"); key(36); waitFor("keyboard settled", more: closed, 8); wait(1.5); state("box-closed")
  type("more"); wait(2); state("typed-in-spotlight")
}
click(CGPoint(x: f.midX, y: f.maxY - 60)); wait(3); state("clicked-em")
let thought = CGPoint(x: f.minX + 105, y: f.minY + 131)
click(thought); wait(2); state("clicked-thought")
lands("landed", "after-spotlight")
// The reported workaround: another app, then em again.
NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate(); wait(2)
em.activate(); wait(2); click(thought); wait(1.5)
lands("again", "after-other-app")
_ = emLog()
