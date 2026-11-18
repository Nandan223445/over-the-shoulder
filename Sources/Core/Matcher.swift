// Matching a step's target label to on-screen candidates (ported from guide-overlay).
// Rules: the whole wanted label inside the candidate; exact beats contains; ties are not guessed.
// Tie-breakers keep "ambiguous" rare: touching matches are one target (an icon and its caption),
// then on-screen beats off-screen, controls beat containers, same capitals win.
import CoreGraphics
import Foundation

public struct Candidate: Sendable, Equatable {
    public let role: String      // AX role without "AX", lowercased; "text" for OCR boxes
    public let label: String
    public let rect: CGRect      // global screen points
    public let onScreen: Bool
    public let source: String    // "ax" | "text" | "xy"

    public init(role: String, label: String, rect: CGRect, onScreen: Bool = true, source: String = "ax") {
        self.role = role
        self.label = label
        self.rect = rect
        self.onScreen = onScreen
        self.source = source
    }

    public var json: [String: Any] {
        ["label": label, "role": role, "source": source,
         "x": Int(rect.minX), "y": Int(rect.minY), "w": Int(rect.width), "h": Int(rect.height)]
    }
}

public enum MatchResult: Sendable, Equatable {
    case found(Candidate)
    case missing
    case ambiguous([Candidate])
}

public enum Matcher {
    public static let clickable: Set<String> = [
        "button", "checkbox", "link", "menuitem", "menubaritem", "popupbutton", "radiobutton", "tab", "row", "cell",
        "textfield", "textarea", "combobox", "searchfield", "dockitem", "image", "statictext", "menubutton",
        "disclosuretriangle", "slider", "text",
    ]

    public static func decide(_ items: [Candidate], want: String, role: String? = nil) -> MatchResult {
        let w = norm(want)
        if w.isEmpty { return .missing }
        var pool = items
        if let r = role.map(norm), !r.isEmpty {
            let byRole = items.filter { $0.role == r || $0.role.contains(r) }
            if !byRole.isEmpty { pool = byRole }  // AX role names vary; an unknown role falls back to any
        }
        if let g = narrow(pool.filter { norm($0.label) == w }, want: want) { return g }
        if let g = narrow(pool.filter { norm($0.label).contains(w) }, want: want) { return g }
        return .missing
    }

    static func group(_ m: [Candidate]) -> MatchResult? {
        if m.isEmpty { return nil }
        if m.count == 1 { return .found(m[0]) }
        let near = m.allSatisfy { a in m.allSatisfy { b in a.rect.insetBy(dx: -12, dy: -12).intersects(b.rect) } }
        let u = m.dropFirst().reduce(m[0].rect) { $0.union($1.rect) }
        guard near, u.width < 700, u.height < 500 else { return .ambiguous(m) }
        let best = m.first { clickable.contains($0.role) } ?? m[0]
        return .found(Candidate(role: best.role, label: best.label, rect: u, onScreen: best.onScreen, source: best.source))
    }

    static func narrow(_ m: [Candidate], want: String) -> MatchResult? {
        guard let g = group(m) else { return nil }
        guard case .ambiguous = g else { return g }
        let filters: [([Candidate]) -> [Candidate]] = [
            { $0.filter(\.onScreen) },
            { $0.filter { clickable.contains($0.role) } },
            { $0.filter { collapse($0.label) == collapse(want) } },
        ]
        var pool = m
        for f in filters {
            let p = f(pool)
            if p.isEmpty || p.count == pool.count { continue }
            pool = p
            if let r = group(pool), case .found = r { return r }
        }
        return .ambiguous(pool)
    }

    /// Case-insensitive, whitespace-collapsed.
    public static func norm(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Case-sensitive, whitespace-collapsed ("same capitals win").
    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
