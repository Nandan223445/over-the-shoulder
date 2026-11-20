// Reading other apps' controls through the Accessibility API (ported from guide-overlay).
// Every call has a bounded timeout and a time budget, and runs on the eyes queue.
import AppKit
import ApplicationServices

struct AXItem {
    let role: String
    let label: String
    let rect: CGRect  // global screen points
}

enum AX {
    /// AX calls block on the target app; they get their own queue so OCR never delays them.
    static let queue = DispatchQueue(label: "dev.overtheshoulder.ax", qos: .userInitiated)

    static func attr(_ el: AXUIElement, _ name: String) -> AnyObject? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? (v as AnyObject?) : nil
    }

    static func frame(of el: AXUIElement) -> CGRect? {
        guard let p = attr(el, kAXPositionAttribute), let s = attr(el, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &pt), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
        return sz.width > 1 && sz.height > 1 ? CGRect(origin: pt, size: sz) : nil
    }

    static func role(_ el: AXUIElement) -> String {
        let r = (attr(el, kAXRoleAttribute) as? String) ?? ""
        return (r.hasPrefix("AX") ? String(r.dropFirst(2)) : r).lowercased()
    }

    static func label(_ el: AXUIElement) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXLabelValueAttribute as String, kAXHelpAttribute] {
            if let s = attr(el, name) as? String, !s.isEmpty, s.count <= 120 { return s }
        }
        return nil
    }

    static let interactive: Set<String> = ["button", "checkbox", "link", "menuitem", "menubaritem", "popupbutton", "radiobutton",
                                           "tab", "textfield", "textarea", "combobox", "searchfield", "menubutton", "slider",
                                           "disclosuretriangle", "cell", "row"]

    static let matchable: Set<String> = interactive.union(["statictext", "image", "dockitem", "text"])

    /// Every labeled element worth matching a target against (controls plus static text and images).
    static func candidates(pid: pid_t, budget: TimeInterval = 0.5) -> [AXItem] {
        controls(pid: pid, limit: 1500, budget: budget, roles: matchable)
    }

    /// The deepest element at a global point, with its role, label and frame.
    static func element(at p: CGPoint) -> AXItem? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.3)
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el) == .success, let e = el else { return nil }
        // Walk up a few levels to the first labeled interactive element (a button's inner text, etc.).
        var cur: AXUIElement? = e
        for _ in 0..<4 {
            guard let c = cur else { break }
            let r = role(c)
            if interactive.contains(r), let f = frame(of: c) { return AXItem(role: r, label: label(c) ?? "", rect: f) }
            if let parent = attr(c, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() {
                cur = (parent as! AXUIElement)
            } else { break }
        }
        return AXItem(role: role(e), label: label(e) ?? "", rect: frame(of: e) ?? .zero)
    }

    /// The focused window's title for an app.
    static func windowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let w = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return attr(w as! AXUIElement, kAXTitleAttribute) as? String
    }

    /// label → string value for labeled elements that carry one (text fields, checkboxes, popups).
    static func values(pid: pid_t, budget: TimeInterval = 0.3) -> [String: String] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var queue = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var out: [String: String] = [:]
        var head = 0
        let deadline = Date().addingTimeInterval(budget)
        while head < queue.count, head < 3000, Date() < deadline {
            let el = queue[head]
            head += 1
            if let l = label(el) ?? (attr(el, kAXPlaceholderValueAttribute) as? String), let v = attr(el, kAXValueAttribute) {
                if let s = v as? String { out[l] = s } else if let n = v as? NSNumber { out[l] = n.stringValue }
            }
            if let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: kids) }
        }
        return out
    }

    /// Labeled interactive controls of an app's windows, breadth-first, within a time budget.
    static func controls(pid: pid_t, limit: Int = 150, budget: TimeInterval = 0.8, roles: Set<String> = interactive,
                         menuBar: Bool = true) -> [AXItem] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        var queue = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if menuBar, let menu = attr(app, kAXMenuBarAttribute), CFGetTypeID(menu) == AXUIElementGetTypeID() { queue.append(menu as! AXUIElement) }
        var out: [AXItem] = []
        var head = 0
        let deadline = Date().addingTimeInterval(budget)
        while head < queue.count, out.count < limit, head < 5000, Date() < deadline {
            let el = queue[head]
            head += 1
            let r = role(el)
            if roles.contains(r), let l = label(el) ?? (r == "statictext" ? attr(el, kAXValueAttribute) as? String : nil), !l.isEmpty, l.count <= 120,
               let f = frame(of: el) {
                out.append(AXItem(role: r, label: l, rect: f))
            }
            if let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: kids) }
        }
        return out
    }
}
