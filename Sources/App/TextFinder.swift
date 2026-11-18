// The eyes, part 2: on-device text recognition (Vision). Runs off the main thread.
import Core
import CoreGraphics
import Foundation
import Vision

enum TextFinder {
    static let queue = DispatchQueue(label: "dev.overtheshoulder.eyes", qos: .userInitiated)

    /// Text boxes in the image's own pixels (top-left origin).
    static func recognize(_ image: CGImage) async -> [TextBox] {
        await withCheckedContinuation { cont in
            queue.async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = false  // UI labels are not prose; correction mangles them
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try? handler.perform([req])
                let boxes = (req.results ?? []).compactMap { obs -> TextBox? in
                    guard let top = obs.topCandidates(1).first else { return nil }
                    return TextBox(text: top.string, normalized: obs.boundingBox, imageWidth: image.width,
                                   imageHeight: image.height, confidence: top.confidence)
                }
                cont.resume(returning: boxes)
            }
        }
    }
}
