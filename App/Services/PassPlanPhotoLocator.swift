import Foundation
import UIKit
import Vision

struct PassPlanRowVisualEvidence: @unchecked Sendable {
    let pageIndex: Int?
    let rowStrip: UIImage?
    let fieldCrops: [PassPlanFieldLocator.FieldKey: UIImage]
}

/// Off-main-thread per-field image extractor for `PassPlanRowEditor`.
/// - Offline OCR batches with a geometric row strip slice cells immediately in O(columns).
/// - DeepSeek / multi-photo batches run cached Vision `VNRecognizeTextRequest` once per page
///   and return both the located row strip and crisp per-field cropped images.
enum PassPlanPhotoLocator {
    private actor PageOCRBoxCache {
        private var currentSourceID: UUID?
        private var entries: [Int: [PassPlan.TextBox]] = [:]
        private var order: [Int] = []
        private let maxEntries = 16

        func boxes(for sourceID: UUID, pageIndex: Int) -> [PassPlan.TextBox]? {
            guard currentSourceID == sourceID else { return nil }
            return entries[pageIndex]
        }

        func store(_ boxes: [PassPlan.TextBox], for sourceID: UUID, pageIndex: Int) {
            if currentSourceID != sourceID {
                currentSourceID = sourceID
                entries.removeAll()
                order.removeAll()
            }
            entries[pageIndex] = boxes
            order.removeAll { $0 == pageIndex }
            order.append(pageIndex)
            while order.count > maxEntries {
                let evicted = order.removeFirst()
                entries.removeValue(forKey: evicted)
            }
        }
    }

    private static let cache = PageOCRBoxCache()

    static func extractEvidence(
        sourceID: UUID,
        row: PassPlanRow,
        layout: PassPlan.Layout?,
        sourceImage: UIImage?,
        sourcePages: [Data]
    ) async -> PassPlanRowVisualEvidence {
        // 1. Fast path: existing geometric row strip from offline OCR
        let stripRects = PassPlanFieldLocator.stripFieldRects(for: row, layout: layout)
        if let strip = sourceImage, !stripRects.isEmpty {
            let crops = await Task.detached(priority: .userInitiated) {
                cropFields(stripRects, from: strip)
            }.value
            if !crops.isEmpty {
                return PassPlanRowVisualEvidence(
                    pageIndex: row.region?.page,
                    rowStrip: strip,
                    fieldCrops: crops
                )
            }
        }

        // 2. Multi-page Vision TextBox locator path (DeepSeek photos or missing strip)
        guard !sourcePages.isEmpty else {
            return PassPlanRowVisualEvidence(
                pageIndex: row.region?.page,
                rowStrip: sourceImage,
                fieldCrops: [:]
            )
        }

        var pageBoxes = Array<[PassPlan.TextBox]>(repeating: [], count: sourcePages.count)
        let preferredPage = row.region?.page
        var indices = Array(sourcePages.indices)
        if let preferredPage, sourcePages.indices.contains(preferredPage) {
            indices.removeAll { $0 == preferredPage }
            indices.insert(preferredPage, at: 0)
        }

        for pageIndex in indices {
            if Task.isCancelled {
                return PassPlanRowVisualEvidence(pageIndex: preferredPage, rowStrip: sourceImage, fieldCrops: [:])
            }
            if let cached = await cache.boxes(for: sourceID, pageIndex: pageIndex) {
                pageBoxes[pageIndex] = cached
            } else {
                let data = sourcePages[pageIndex]
                let recognized = await Task.detached(priority: .userInitiated) {
                    recognizeTextBoxes(from: data)
                }.value
                pageBoxes[pageIndex] = recognized
                await cache.store(recognized, for: sourceID, pageIndex: pageIndex)
            }
        }

        guard let located = PassPlanFieldLocator.locate(row: row, layout: layout, inPages: pageBoxes),
              sourcePages.indices.contains(located.pageIndex) else {
            return PassPlanRowVisualEvidence(
                pageIndex: preferredPage,
                rowStrip: sourceImage,
                fieldCrops: [:]
            )
        }

        let targetData = sourcePages[located.pageIndex]
        let (rowStrip, fieldCrops) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, [PassPlanFieldLocator.FieldKey: UIImage]) in
            guard let uprightCG = decodeUprightCGImage(from: targetData) else {
                return (nil, [:])
            }
            let rowImg = cropNormalizedRect(located.rowRect, from: uprightCG).map { UIImage(cgImage: $0) }
            var crops: [PassPlanFieldLocator.FieldKey: UIImage] = [:]
            for (key, rect) in located.fieldRects {
                if let cg = cropNormalizedRect(rect, from: uprightCG) {
                    crops[key] = UIImage(cgImage: cg)
                }
            }
            return (rowImg, crops)
        }.value

        return PassPlanRowVisualEvidence(
            pageIndex: located.pageIndex,
            rowStrip: rowStrip ?? sourceImage,
            fieldCrops: fieldCrops
        )
    }

    // MARK: - Private Vision & Image Helpers

    private static func cropFields(
        _ rects: [PassPlanFieldLocator.FieldKey: PassPlanFieldLocator.NormalizedRect],
        from image: UIImage
    ) -> [PassPlanFieldLocator.FieldKey: UIImage] {
        guard let cg = uprightCGImage(image) else { return [:] }
        var output: [PassPlanFieldLocator.FieldKey: UIImage] = [:]
        for (key, rect) in rects {
            if let cropped = cropNormalizedRect(rect, from: cg) {
                output[key] = UIImage(cgImage: cropped)
            }
        }
        return output
    }

    private static func recognizeTextBoxes(from data: Data) -> [PassPlan.TextBox] {
        guard let cg = decodeUprightCGImage(from: data) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.004
        guard (try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])) != nil else {
            return []
        }
        var boxes: [PassPlan.TextBox] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let b = observation.boundingBox
            boxes.append(PassPlan.TextBox(
                text: text,
                x: b.minX,
                y: 1.0 - b.maxY,
                width: b.width,
                height: b.height
            ))
        }
        return boxes
    }

    private static func cropNormalizedRect(
        _ rect: PassPlanFieldLocator.NormalizedRect,
        from cg: CGImage
    ) -> CGImage? {
        guard let clamped = rect.clamped() else { return nil }
        let w = Double(cg.width)
        let h = Double(cg.height)
        let pixelRect = CGRect(
            x: clamped.x * w,
            y: clamped.y * h,
            width: clamped.width * w,
            height: clamped.height * h
        ).integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard pixelRect.width >= 2, pixelRect.height >= 2,
              let cropped = cg.cropping(to: pixelRect) else {
            return nil
        }
        // Upscale tiny crops (< 32px height) cleanly so they stay legible in the editor preview.
        if cropped.height < 32 {
            let scale = min(4.0, max(1.0, (48.0 / Double(cropped.height)).rounded(.up)))
            let outW = Int((Double(cropped.width) * scale).rounded())
            let outH = Int((Double(cropped.height) * scale).rounded())
            if let ctx = CGContext(
                data: nil,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                ctx.interpolationQuality = .high
                ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: outW, height: outH))
                if let scaled = ctx.makeImage() {
                    return scaled
                }
            }
        }
        return cropped
    }

    private static func decodeUprightCGImage(from data: Data) -> CGImage? {
        guard let image = UIImage(data: data) else { return nil }
        return uprightCGImage(image)
    }

    private static func uprightCGImage(_ image: UIImage) -> CGImage? {
        guard let cgImage = image.cgImage else { return nil }
        let orientation = image.imageOrientation
        guard orientation != .up else { return cgImage }
        let w = cgImage.width
        let h = cgImage.height
        let sideways = [.left, .leftMirrored, .right, .rightMirrored].contains(orientation)
        let (outW, outH) = sideways ? (h, w) : (w, h)
        guard let context = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return cgImage
        }
        var t = CGAffineTransform.identity
        switch orientation {
        case .down, .downMirrored:
            t = t.translatedBy(x: CGFloat(outW), y: CGFloat(outH)).rotated(by: .pi)
        case .left, .leftMirrored:
            t = t.translatedBy(x: CGFloat(outW), y: 0).rotated(by: .pi / 2)
        case .right, .rightMirrored:
            t = t.translatedBy(x: 0, y: CGFloat(outH)).rotated(by: -.pi / 2)
        default:
            break
        }
        context.concatenate(t)
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage() ?? cgImage
    }
}
