import Foundation
import CoreGraphics
import CoreImage
import Vision

/// Only downloaded artwork enters Vision. Use the visible subjects to center
/// the crop, keeping every edge inside the source. No frames or face data
/// leave the device. The small cache stores just an offset per backdrop.
actor ArtworkFraming {
    static let shared = ArtworkFraming()
    private var centers: [URL: CGSize] = [:]

    /// Fractions of the diameter of the circular crop.
    func offset(for url: URL, thumbnail: CGImage) -> CGSize {
        if let value = centers[url] { return value }
        let detect = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: thumbnail, options: [:])
        let boxes: [CGRect]
        do {
            try handler.perform([detect])
            boxes = (detect.results ?? []).map(\.boundingBox)
        } catch {
            let image = CIImage(cgImage: thumbnail)
            let normalized = CGAffineTransform(scaleX: 1 / image.extent.width, y: 1 / image.extent.height)
            let fallback = CIDetector(ofType: CIDetectorTypeFace, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
            boxes = (fallback?.features(in: image) ?? []).map { $0.bounds.applying(normalized) }
        }
        guard !Task.isCancelled else { return .zero }
        var value = CGSize.zero
        if let primary = boxes.max(by: { $0.width < $1.width }) {
            let size = CGFloat(min(thumbnail.width, thumbnail.height))
            let x = CGFloat(thumbnail.width) / size, y = CGFloat(thumbnail.height) / size
            // Keep an ensemble together only when it fits inside the lens.
            // A wide two-shot otherwise crops both subjects out at the edges.
            let group = boxes.sorted { $0.width > $1.width }.reduce(primary) { current, candidate in
                let expanded = current.union(candidate)
                guard candidate.width >= primary.width * 0.7,
                      expanded.width * x < 0.84, expanded.height * y < 0.84 else { return current }
                return expanded
            }
            let dx = min((x - 1) / 2, max((1 - x) / 2, x * (0.5 - group.midX)))
            let dy = min((y - 1) / 2, max((1 - y) / 2, y * (group.midY - 0.5)))
            value = CGSize(width: dx, height: dy)
        }
        if centers.count >= 96 { centers.removeAll(keepingCapacity: true) }
        centers[url] = value
        return value
    }
}
