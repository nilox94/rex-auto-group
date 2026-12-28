import Cocoa
import ApplicationServices

struct Node {
    let role: String
    let title: String
    let desc: String
    let value: String
    let x: Double
    let y: Double
    let w: Double
    let h: Double
    let actions: [String]
}

func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    let err = AXUIElementCopyAttributeValue(el, name as CFString, &value)
    return err == .success ? value : nil
}

func str(_ el: AXUIElement, _ name: String) -> String {
    guard let v = attr(el, name) else { return "" }
    return "\(v)"
}

func point(_ el: AXUIElement) -> CGPoint? {
    guard let v = attr(el, kAXPositionAttribute as String) else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}

func size(_ el: AXUIElement) -> CGSize? {
    guard let v = attr(el, kAXSizeAttribute as String) else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}

func actionNames(_ el: AXUIElement) -> [String] {
    var names: CFArray?
    let err = AXUIElementCopyActionNames(el, &names)
    guard err == .success, let names = names as? [String] else { return [] }
    return names
}

func walk(_ el: AXUIElement, _ visit: (AXUIElement, Node) -> Bool) -> Bool {
    let p = point(el) ?? .zero
    let s = size(el) ?? .zero
    let node = Node(
        role: str(el, kAXRoleAttribute as String),
        title: str(el, kAXTitleAttribute as String),
        desc: str(el, kAXDescriptionAttribute as String),
        value: str(el, kAXValueAttribute as String),
        x: p.x, y: p.y, w: s.width, h: s.height,
        actions: actionNames(el)
    )
    if visit(el, node) { return true }
    if let kids = attr(el, kAXChildrenAttribute as String) as? [AXUIElement] {
        for kid in kids {
            if walk(kid, visit) { return true }
        }
    }
    return false
}

func rexPid() -> pid_t? {
    let opts = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
    guard let info = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
        return nil
    }
    for window in info {
        let owner = window[kCGWindowOwnerName as String] as? String ?? ""
        if owner == "Rex", let pid = window[kCGWindowOwnerPID as String] as? pid_t {
            return pid
        }
    }
    return nil
}

func windowsJSON() {
    let opts = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
    guard let info = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]] else {
        print("[]")
        return
    }
    var rows: [[String: Any]] = []
    for window in info {
        let owner = window[kCGWindowOwnerName as String] as? String ?? ""
        guard owner == "Rex" else { continue }
        let bounds = window[kCGWindowBounds as String] as? [String: Any] ?? [:]
        rows.append([
            "id": window[kCGWindowNumber as String] ?? 0,
            "pid": window[kCGWindowOwnerPID as String] ?? 0,
            "title": window[kCGWindowName as String] ?? "",
            "x": bounds["X"] ?? 0,
            "y": bounds["Y"] ?? 0,
            "width": bounds["Width"] ?? 0,
            "height": bounds["Height"] ?? 0,
        ])
    }
    let data = try! JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted])
    print(String(data: data, encoding: .utf8)!)
}

func appElement() -> (pid_t, AXUIElement)? {
    guard let pid = rexPid() else { return nil }
    return (pid, AXUIElementCreateApplication(pid))
}

func raiseRex() {
    guard let pid = rexPid() else {
        fputs("Rex window not found\n", stderr)
        exit(1)
    }
    if let app = NSRunningApplication(processIdentifier: pid) {
        app.activate(options: [.activateIgnoringOtherApps])
    }
    let ax = AXUIElementCreateApplication(pid)
    var windowsValue: AnyObject?
    let err = AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &windowsValue)
    guard err == .success, let windows = windowsValue as? [AXUIElement], let window = windows.first else {
        fputs("Rex window not found\n", stderr)
        exit(1)
    }
    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    usleep(200000)
}

func dumpSidebar() {
    guard let (_, app) = appElement() else {
        fputs("Rex window not found\n", stderr)
        exit(1)
    }
    var rows: [[String: Any]] = []
    _ = walk(app) { _, node in
        let label = !node.desc.isEmpty ? node.desc : node.title
        if node.w > 0 && node.h > 0 && !label.isEmpty {
            rows.append([
                "role": node.role,
                "label": label,
                "value": node.value,
                "x": node.x,
                "y": node.y,
                "w": node.w,
                "h": node.h,
                "actions": node.actions,
            ])
        }
        return false
    }
    let data = try! JSONSerialization.data(withJSONObject: rows, options: [])
    print(String(data: data, encoding: .utf8)!)
}

func click(at point: CGPoint) {
    let src = CGEventSource(stateID: .hidSystemState)
    let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
    let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
    down?.post(tap: .cghidEventTap)
    usleep(20000)
    up?.post(tap: .cghidEventTap)
}

func pressLabel(_ want: String) {
    guard let (_, app) = appElement() else {
        fputs("Rex window not found\n", stderr)
        exit(1)
    }
    var pressed = false
    var fallback: CGPoint?
    _ = walk(app) { el, node in
        let label = !node.desc.isEmpty ? node.desc : node.title
        if label == want {
            if node.w > 0 && node.h > 0 {
                fallback = CGPoint(x: node.x + node.w / 2, y: node.y + node.h / 2)
            }
            if node.actions.contains("AXPress") {
                let err = AXUIElementPerformAction(el, kAXPressAction as CFString)
                pressed = err == .success
                return pressed
            }
        }
        return false
    }
    if !pressed, let fallback {
        click(at: fallback)
        pressed = true
    }
    if !pressed {
        fputs("could not press \(want)\n", stderr)
        exit(3)
    }
}

func windowTitle() {
    guard let (_, app) = appElement() else { exit(1) }
    var title = ""
    _ = walk(app) { _, node in
        if node.role == "AXWindow" && !node.title.isEmpty {
            title = node.title
            return true
        }
        return false
    }
    print(title)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    fputs("usage: rex_ui windows|dump|press LABEL|title|raise\n", stderr)
    exit(2)
}

switch cmd {
case "windows": windowsJSON()
case "dump": dumpSidebar()
case "press":
    guard args.count > 1 else { exit(2) }
    pressLabel(args[1])
case "title": windowTitle()
case "raise": raiseRex()
default:
    fputs("unknown command \(cmd)\n", stderr)
    exit(2)
}
