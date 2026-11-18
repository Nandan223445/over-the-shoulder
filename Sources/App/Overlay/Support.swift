// Motion timing (honours Reduce Motion) and screen geometry. AX/CG use a top-left origin on the
// primary screen; AppKit uses bottom-left. Ported from guide-overlay.
import AppKit

enum Motion {
    static func reduce() -> Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func dur(_ d: Double) -> Double { reduce() ? 0 : d }
    static let easeOut = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
    static let easeInOut = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
}

enum Palette {
    static let accent = NSColor(calibratedRed: 0.32, green: 0.40, blue: 1.0, alpha: 1)
    static let ok = NSColor.systemGreen
    static let warn = NSColor.systemOrange
}

enum Screens {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Global top-left rect (AX/CG) → AppKit rect.
    static func toCocoa(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    /// AppKit point → global top-left point.
    static func toGlobal(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }

    static func isOnScreen(_ r: CGRect) -> Bool {
        NSScreen.screens.contains { toCocoa(r).intersects($0.frame) }
    }
}
