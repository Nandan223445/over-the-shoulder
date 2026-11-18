// A look() snapshot's geometry (R1-10): the agent gets image pixels, the app maps them back
// to global screen points. Pure math so CoreChecks can cover it.
import CoreGraphics
import Foundation

public struct SnapshotMapping: Sendable, Equatable {
    public let displayID: UInt32
    /// The display's top-left in global screen points (CG coordinates, y down).
    public let origin: CGPoint
    /// Image pixels per screen point.
    public let scale: Double
    public let width: Int
    public let height: Int

    public init(displayID: UInt32, origin: CGPoint, scale: Double, width: Int, height: Int) {
        self.displayID = displayID
        self.origin = origin
        self.scale = scale
        self.width = width
        self.height = height
    }

    /// Image pixel → global screen point, or nil when the pixel is outside the image.
    public func toScreen(x: Double, y: Double) -> CGPoint? {
        guard scale > 0, x >= 0, y >= 0, x < Double(width), y < Double(height) else { return nil }
        return CGPoint(x: origin.x + x / scale, y: origin.y + y / scale)
    }

    /// Global screen rect → image pixel rect (for AX frames shown to the agent).
    public func toImage(_ r: CGRect) -> CGRect {
        CGRect(x: (r.minX - origin.x) * scale, y: (r.minY - origin.y) * scale, width: r.width * scale, height: r.height * scale)
    }

    public var json: [String: Any] {
        ["display_id": Int(displayID), "origin_x": origin.x, "origin_y": origin.y, "scale": scale]
    }
}

public struct TextBox: Sendable, Equatable {
    public let text: String
    /// In image pixels, top-left origin.
    public let rect: CGRect
    public let confidence: Float

    public init(text: String, rect: CGRect, confidence: Float) {
        self.text = text
        self.rect = rect
        self.confidence = confidence
    }

    /// Vision returns normalized boxes with a bottom-left origin.
    public init(text: String, normalized b: CGRect, imageWidth w: Int, imageHeight h: Int, confidence: Float) {
        self.init(text: text,
                  rect: CGRect(x: b.minX * Double(w), y: (1 - b.maxY) * Double(h), width: b.width * Double(w), height: b.height * Double(h)),
                  confidence: confidence)
    }

    public var json: [String: Any] {
        ["text": text, "x": Int(rect.minX.rounded()), "y": Int(rect.minY.rounded()),
         "w": Int(rect.width.rounded()), "h": Int(rect.height.rounded()), "conf": (Double(confidence) * 100).rounded() / 100]
    }
}

public enum TextMatch {
    /// Boxes whose text contains `want` (case- and space-insensitive); exact matches first.
    public static func find(_ want: String, in boxes: [TextBox]) -> [TextBox] {
        let w = norm(want)
        guard !w.isEmpty else { return [] }
        let exact = boxes.filter { norm($0.text) == w }
        let contains = boxes.filter { norm($0.text) != w && norm($0.text).contains(w) }
        return exact + contains
    }

    static func norm(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

public enum Staleness {
    public static let maxAge: TimeInterval = 30
    public static func isStale(created: Date, now: Date = Date()) -> Bool { now.timeIntervalSince(created) > maxAge }
}
