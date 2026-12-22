import SwiftUI
import UIKit

/// iOS 16.2+ 兼容单侧圆角形状：用于扁平分组卡片顶栏/底栏，零动态阴影重绘。
struct SectionCardCornerShape: Shape {
    let corners: UIRectCorner
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let bezier = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(bezier.cgPath)
    }
}

/// 超长表格/原图预览切片视图：将 4000~8000px 超长图在后台切成 ≤1024px 的 GPU 友好分片再懒渲染，
/// 预览翻动 120Hz 顺滑不卡顿，同时实际微信分享仍发送完整高清原图。
struct LongPlanImagePreview: View {
    private struct SendableImageBox: @unchecked Sendable {
        let image: UIImage
    }

    let image: UIImage
    let cacheKey: String
    @State private var tiles: [UIImage] = []

    private var aspectRatio: CGFloat {
        let h = max(1, image.size.height)
        return max(0.05, image.size.width / h)
    }

    var body: some View {
        Group {
            if !tiles.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                        Image(uiImage: tile)
                            .resizable()
                            .scaledToFit()
                    }
                }
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DS.Palette.surfaceSunken)
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay {
                        ProgressView()
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: cacheKey) {
            let box = SendableImageBox(image: image)
            let sliced: [SendableImageBox] = await Task.detached(priority: .userInitiated) {
                Self.buildDisplayTiles(from: box.image).map(SendableImageBox.init(image:))
            }.value
            if !Task.isCancelled {
                tiles = sliced.map(\.image)
            }
        }
    }

    private nonisolated static func buildDisplayTiles(from source: UIImage) -> [UIImage] {
        guard let cg = source.cgImage else { return [source] }
        let srcW = cg.width
        let srcH = cg.height
        guard srcW > 0, srcH > 0 else { return [source] }
        let maxTileWidth = 1024
        let maxTileHeight = 1024
        if srcW <= maxTileWidth && srcH <= maxTileHeight {
            return [source]
        }

        let scale = min(1.0, CGFloat(maxTileWidth) / CGFloat(srcW))
        let outW = max(1, Int((CGFloat(srcW) * scale).rounded()))
        let srcSliceHeight = max(256, Int((CGFloat(maxTileHeight) / max(scale, 0.1)).rounded()))
        var result: [UIImage] = []
        var y = 0
        while y < srcH {
            if Task.isCancelled { return [] }
            let h = min(srcSliceHeight, srcH - y)
            let outH = max(1, Int((CGFloat(h) * scale).rounded()))
            let tile: UIImage? = autoreleasepool {
                guard let cropped = cg.cropping(to: CGRect(x: 0, y: y, width: srcW, height: h)) else {
                    return nil
                }
                if scale >= 0.99 {
                    return UIImage(cgImage: cropped, scale: 1, orientation: .up)
                }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                format.preferredRange = .standard
                return UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: format).image { _ in
                    UIImage(cgImage: cropped, scale: 1, orientation: .up)
                        .draw(in: CGRect(x: 0, y: 0, width: outW, height: outH))
                }
            }
            if let tile {
                result.append(tile)
            }
            y += h
        }
        return result.isEmpty ? [source] : result
    }
}

/// 轻量 Equatable 单行卡片视图：避免 200 行滚动或更新某家发送状态时重复 diff 未变动的行。
struct PassPlanRowCardBody: View, Equatable {
    struct Model: Equatable {
        let isOriginalImage: Bool
        let station: String
        let timeText: String
        let satText: String
        let metaText: String
        let isUrgent: Bool
        let isExcluded: Bool
        let flagged: Bool
        let problemsText: String
        let reviewedText: String
        let stripCacheKey: String
        let stripByteCount: Int
        let stripAspectRatio: CGFloat?
    }

    let model: Model
    let stripData: Data?

    nonisolated static func == (lhs: PassPlanRowCardBody, rhs: PassPlanRowCardBody) -> Bool {
        lhs.model == rhs.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                if model.isOriginalImage {
                    Text(model.station.isEmpty ? "未识别站名" : model.station)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(model.timeText.isEmpty ? "时间待补充" : model.timeText)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(model.timeText.isEmpty ? DS.Palette.warning : .primary)
                }

                if model.isUrgent {
                    Text("应急")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(DS.Palette.danger, in: Capsule())
                }
                if model.isExcluded {
                    Text("test")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(DS.Palette.hairline, in: Capsule())
                }

                Spacer(minLength: 4)

                if !model.isOriginalImage, !model.satText.isEmpty {
                    Text(model.satText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                HStack(spacing: 3) {
                    Image(systemName: "pencil")
                        .font(.caption2.weight(.bold))
                    Text("修改")
                        .font(.caption2.weight(.semibold))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(model.flagged ? DS.Palette.warning.opacity(0.22) : DS.Palette.accentSoft, in: Capsule())
                .foregroundStyle(model.flagged ? DS.Palette.warning : DS.Palette.accent)
            }

            if model.isOriginalImage {
                if let data = stripData {
                    WuMindAsyncThumbnailView(
                        source: .data(cacheKey: model.stripCacheKey, data: data),
                        maxPixelSize: 900,
                        contentMode: .fit
                    ) {
                        if let aspect = model.stripAspectRatio, aspect > 0.2 {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.secondary.opacity(0.08))
                                .aspectRatio(aspect, contentMode: .fit)
                        } else {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.secondary.opacity(0.08))
                                .frame(height: 52)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityLabel("这条计划的原图，点开可放大核对与修改")
                } else {
                    Label("缺少这一行的原图切片，点开核对或切换重绘表格", systemImage: "photo.badge.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(DS.Palette.warning)
                }
            } else if !model.metaText.isEmpty {
                Text(model.metaText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            if model.flagged {
                Label(model.problemsText, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(DS.Palette.warning)
                    .multilineTextAlignment(.leading)
            }

            if !model.reviewedText.isEmpty {
                Text("已人工核对：\(model.reviewedText)")
                    .font(.caption2)
                    .foregroundStyle(DS.Palette.success)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            model.flagged ? DS.Palette.warning.opacity(0.11) : DS.Palette.surfaceSunken,
            in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
                .strokeBorder(model.flagged ? DS.Palette.warning.opacity(0.35) : DS.Palette.hairline, lineWidth: 1)
        )
    }
}
