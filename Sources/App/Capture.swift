// The eyes, part 1: screen capture through a ScreenCaptureKit filter that always excludes this app's
// own windows (the overlay can never satisfy a check) and private apps (R1-2..4, O7).
// The filter is rebuilt from current shareable content on every capture, so it is never stale.
import AppKit
import Core
import ScreenCaptureKit

enum PrivateApps {
    /// Never captured. Notification Center is here so banners (message previews) never leak (O7).
    static var bundleIDs: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.keychainaccess", "com.apple.Passwords", "com.apple.MobileSMS", "com.apple.mail",
        "com.apple.notificationcenterui",
    ]
}

struct Snapshot {
    let id: String
    let created: Date
    let mapping: SnapshotMapping
    let jpeg: Data          // ≤1280 px wide, what the agent sees
    let texts: [TextBox]    // in snapshot (jpeg) pixels
    let hiddenApps: Int     // private apps that had windows on this display
}

enum CaptureError: Error { case noPermission, noDisplay, encode }

@MainActor
final class Capture {
    static let maxWidth = 1280

    /// Full-resolution capture for OCR, then a ≤1280 px JPEG for the agent; boxes are rescaled to it.
    func snapshot(excludeSelf: Bool = true) async throws -> Snapshot {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.noPermission }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mouse = NSEvent.mouseLocation  // AppKit coords (y up); convert to CG via the main screen height
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        let cgMouse = CGPoint(x: mouse.x, y: mainH - mouse.y)
        guard let display = content.displays.first(where: { $0.frame.contains(cgMouse) }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }
        let me = getpid()
        let excluded = content.applications.filter {
            (excludeSelf && $0.processID == me) || PrivateApps.bundleIDs.contains($0.bundleIdentifier)
        }
        let hidden = Set(content.windows.filter {
            guard let app = $0.owningApplication else { return false }
            return PrivateApps.bundleIDs.contains(app.bundleIdentifier) && $0.frame.intersects(display.frame) && $0.isOnScreen
        }.compactMap { $0.owningApplication?.bundleIdentifier }).count

        let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        let backing = Double(filter.pointPixelScale)
        cfg.width = Int(Double(display.width) * backing)
        cfg.height = Int(Double(display.height) * backing)
        cfg.showsCursor = false
        let full = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)

        let fullBoxes = await TextFinder.recognize(full)
        let k = min(1.0, Double(Capture.maxWidth) / Double(full.width))
        let w = Int((Double(full.width) * k).rounded()), h = Int((Double(full.height) * k).rounded())
        guard let small = Capture.resize(full, width: w, height: h), let jpeg = Capture.jpeg(small) else { throw CaptureError.encode }
        let boxes = fullBoxes.map {
            TextBox(text: $0.text, rect: CGRect(x: $0.rect.minX * k, y: $0.rect.minY * k, width: $0.rect.width * k, height: $0.rect.height * k),
                    confidence: $0.confidence)
        }
        let mapping = SnapshotMapping(displayID: display.displayID, origin: display.frame.origin,
                                      scale: Double(w) / Double(display.frame.width), width: w, height: h)
        return Snapshot(id: UUID().uuidString.prefix(8).lowercased(), created: Date(), mapping: mapping, jpeg: jpeg, texts: boxes, hiddenApps: hidden)
    }

    static func resize(_ img: CGImage, width: Int, height: Int) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    static func jpeg(_ img: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }
}
