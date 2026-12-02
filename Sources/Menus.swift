import AppKit
import ApplicationServices

/// An app's menu bar, read and pressed through Accessibility (the same permission as sending keys).
enum AppMenus {
    /// The running app a preset is for: by bundle ID, else by name (Tangent apps).
    static func running(_ p: Profile) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications
        if let id = p.bundleID { return apps.first { $0.bundleIdentifier == id } }
        return apps.first { $0.localizedName == p.app }
            ?? apps.first { $0.localizedName?.lowercased().hasPrefix(p.app.lowercased()) == true }
    }

    /// Every menu item that does something, as title paths. Skips the Apple menu.
    static func read(_ app: NSRunningApplication) -> [[String]] {
        guard let bar = element(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute) else { return [] }
        var out: [[String]] = []
        func walk(_ e: AXUIElement, _ path: [String]) {
            guard path.count < 6 else { return }
            for c in children(e) {
                if string(c, kAXRoleAttribute) == kAXMenuRole { walk(c, path); continue }  // a submenu's container
                guard let t = string(c, kAXTitleAttribute), !t.isEmpty else { continue }       // separators
                if children(c).isEmpty { out.append(path + [t]) } else { walk(c, path + [t]) }
            }
        }
        for top in children(bar).dropFirst() { if let t = string(top, kAXTitleAttribute) { walk(top, [t]) } }
        return out
    }

    /// Presses the item at this path, even with its menus closed. False if it's gone or disabled.
    @discardableResult
    static func press(_ path: [String], in app: NSRunningApplication) -> Bool {
        guard var e = element(AXUIElementCreateApplication(app.processIdentifier), kAXMenuBarAttribute) else { return false }
        for title in path {
            func find(_ in: AXUIElement) -> AXUIElement? {
                for c in children(`in`) {
                    if string(c, kAXRoleAttribute) == kAXMenuRole, let f = find(c) { return f }
                    if string(c, kAXTitleAttribute) == title { return c }
                }
                return nil
            }
            guard let next = find(e) else { return false }
            e = next
        }
        return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success
    }

    private static func value(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
    }
    private static func element(_ e: AXUIElement, _ attr: String) -> AXUIElement? {
        value(e, attr).map { $0 as! AXUIElement }
    }
    private static func string(_ e: AXUIElement, _ attr: String) -> String? { value(e, attr) as? String }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
}
