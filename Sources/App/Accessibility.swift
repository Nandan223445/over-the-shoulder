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

    /// Labeled interactive controls of an app's windows, breadth-first, within a time budget.
    static func controls(pid: pid_t, limit: Int = 150, budget: TimeInterval = 0.8) -> [AXItem] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        var queue = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        if let menu = attr(app, kAXMenuBarAttribute), CFGetTypeID(menu) == AXUIElementGetTypeID() { queue.append(menu as! AXUIElement) }
        var out: [AXItem] = []
        var head = 0
        let deadline = Date().addingTimeInterval(budget)
        while head < queue.count, out.count < limit, head < 5000, Date() < deadline {
            let el = queue[head]
            head += 1
            let r = role(el)
            if interactive.contains(r), let l = label(el), let f = frame(of: el) {
                out.append(AXItem(role: r, label: l, rect: f))
            }
            if let kids = attr(el, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: kids) }
        }
        return out
    }
}
