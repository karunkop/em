// Checks whether bringing the Dock to the front and then the front app again moves the user to another Space, when the
// front app's only window is on another one: a full screen Finder window, seen from the desktop.
import AppKit
func say(_ s: String) { print(s); fflush(stdout) }
func attr(_ e: AXUIElement, _ n: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, n as CFString, &v); return v }
let services = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY)
typealias PSN = ProcessSerialNumber
func f<T>(_ n: String, _ t: T.Type) -> T { unsafeBitCast(dlsym(services, n)!, to: t) }
let forPid = f("GetProcessForPID", (@convention(c) (pid_t, UnsafeMutablePointer<PSN>) -> Int32).self)
let setFront = f("SetFrontProcessWithOptions", (@convention(c) (UnsafeMutablePointer<PSN>, UInt32) -> Int32).self)
func psn(_ p: pid_t) -> PSN { var r = PSN(); _ = forPid(p, &r); return r }
func pid(_ id: String) -> pid_t { NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier ?? 0 }
func windows() -> String {
  let l = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
  return l.filter { ($0["kCGWindowLayer"] as? Int) == 0 }.compactMap { w in (w["kCGWindowOwnerName"] as? String).map { "\($0) \((w["kCGWindowBounds"] as? [String: Any])?["Height"] ?? "")" } }.joined(separator: ", ")
}
func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func state(_ s: String) { wait(0.1); say("\(s): front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"), windows on screen [\(windows())]") }
func space(_ key: CGKeyCode) {
  for down in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)!; e.flags = [.maskControl, .maskSecondaryFn, .maskNumericPad]; e.post(tap: .cghidEventTap); wait(0.05) }
  wait(2)
}
let finder = pid("com.apple.finder"), dock = pid("com.apple.dock")
let ax = AXUIElementCreateApplication(finder)
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["/tmp/"]; try! p.run(); wait(4)
guard let w = (attr(ax, "AXWindows") as? [AXUIElement])?.first(where: { attr($0, "AXSubrole") as? String == "AXStandardWindow" }) else { say("no Finder window"); exit(3) }
state("start")
say("full screen -> \(AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue).rawValue)"); wait(3); state("full screen")
for i in 1...3 {
  space(123); NSRunningApplication(processIdentifier: finder)!.activate(options: []); wait(1); state("\(i) before")
  if i > 1 || true { let c = CGPoint(x: 900, y: 500); for t in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: c, mouseButton: .left)!.post(tap: .cghidEventTap) }; wait(1); state("\(i) after clicking the desktop") }
  let was = windows()
  var d = psn(dock), g = psn(NSWorkspace.shared.frontmostApplication!.processIdentifier)
  let a = setFront(&d, 1); usleep(20000); let b = setFront(&g, 1); wait(2); state("\(i) after the switch \(a) \(b)")
  say("RESULT \(i): \(windows() == was ? "stayed" : "MOVED")")
}
