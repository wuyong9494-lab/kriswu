import SwiftUI
import UIKit

/// Unified **Yong Obsidian** Flagship Design System (iOS 16.2+ compatible).
/// Restrained obsidian darkroom aesthetic strictly scoped to Yong (NEVER alters On Duty or Games):
/// - Canvas: Obsidian Black `#08090B`
/// - Level-1 Surface: Graphite `#15171A` (20pt radius)
/// - Level-2 Overlay: Elevated Graphite `#202328` (12pt radius)
/// - Primary Ink: Platinum White `#F2F3F5`
/// - Secondary Ink: High-contrast neutral gray `#A1A6B0`
/// - Brand Accent: Yong Electric-Lime `#9EF524` (strictly for active states & key CTAs)
/// - Typography: Native iOS SF Pro (`.default`, non-rounded) with Dynamic Type support
enum WuMindStudioTheme {
    static let brandName = "Yong"
    static let brandTagline = "你的全能 AI 创作伙伴"

    // Yong Obsidian Palette
    static let klingCanvas = Color(red: 0.031, green: 0.035, blue: 0.043)           // #08090B
    static let klingMistEmerald = Color(red: 0.04, green: 0.06, blue: 0.05)         // ultra-subtle neutral darkroom tint
    static let klingComposerFill = Color(red: 0.082, green: 0.090, blue: 0.102)     // #15171A
    static let klingTileFill = Color(red: 0.125, green: 0.137, blue: 0.157)         // #202328
    static let klingRimBorder = Color.white.opacity(0.08)
    static let klingLimeStart = Color(red: 0.62, green: 0.96, blue: 0.14)           // #9EF524
    static let klingLimeEnd = Color(red: 0.48, green: 0.90, blue: 0.16)             // restrained lime end
    static let klingLimeGradient = LinearGradient(
        colors: [klingLimeStart, klingLimeEnd],
        startPoint: .leading,
        endPoint: .trailing
    )

    // Unified Surface Tokens (referenced throughout Yong tabs & studios)
    static let cinemaBG = klingCanvas                                               // #08090B
    static let cinemaSurface = klingComposerFill                                    // #15171A
    static let cinemaElevated = klingTileFill                                       // #202328
    static let cinemaElevatedHigh = Color(red: 0.157, green: 0.173, blue: 0.196)    // #282C32
    static let cinemaTrack = Color(red: 0.063, green: 0.067, blue: 0.078)           // #101114
    static let cinemaBorder = klingRimBorder
    static let cinemaHairline = Color.white.opacity(0.06)

    // Platinum & High-Contrast Neutral Typography Colors
    static let cinemaTextPrimary = Color(red: 0.949, green: 0.953, blue: 0.961)     // #F2F3F5
    static let cinemaTextSecondary = Color(red: 0.631, green: 0.651, blue: 0.690)   // #A1A6B0
    static let cinemaTextTertiary = Color(red: 0.431, green: 0.455, blue: 0.502)    // #6E7480

    // Restrained Semantic Accents
    static let accent = klingLimeStart
    static let economyGreen = Color(red: 0.45, green: 0.92, blue: 0.24)
    static let flagshipAmber = Color(red: 0.96, green: 0.67, blue: 0.25)
    static let dangerRed = Color(red: 1.0, green: 0.27, blue: 0.23)                 // #FF453A
    static let dangerSurface = Color(red: 0.115, green: 0.048, blue: 0.056)
    static let dangerBorder = Color(red: 1.0, green: 0.27, blue: 0.23).opacity(0.32)
    static let officialCyan = Color(red: 0.35, green: 0.80, blue: 0.98)

    /// Unified 8pt spacing, 20pt page horizontal margin, and crisp corner radii.
    enum Layout {
        static let pageHorizontal: CGFloat = 20
        static let space1: CGFloat = 8
        static let space2: CGFloat = 16
        static let space3: CGFloat = 24
        static let smallRadius: CGFloat = 12
        static let cardRadius: CGFloat = 20
        static let minTouchTarget: CGFloat = 44
    }

    /// Native iOS SF Pro Dynamic Type editorial typography scale (non-rounded).
    enum Typo {
        static let display = Font.title2.weight(.semibold)
        static let section = Font.headline.weight(.semibold)
        static let cardTitle = Font.body.weight(.semibold)
        static let body = Font.body
        static let subbody = Font.subheadline
        static let meta = Font.footnote.monospacedDigit()
        static let micro = Font.caption.weight(.medium).monospacedDigit()
    }

    static func tierColor(for tier: String) -> Color {
        switch tier {
        case "economy": return economyGreen
        case "flagship": return flagshipAmber
        default: return officialCyan
        }
    }
}

/// Quiet, distraction-free Obsidian Black (`#08090B`) canvas.
struct YongAmbientCanvas: View {
    var intensity: Double = 0.0

    var body: some View {
        WuMindStudioTheme.cinemaBG
            .ignoresSafeArea()
    }
}

/// Floating glass composer / toolbar surface (`20pt` rounded graphite with subtle material translucency).
struct YongFloatingComposerSurface<Content: View>: View {
    var cornerRadius: CGFloat = WuMindStudioTheme.Layout.cardRadius
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(padding)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(WuMindStudioTheme.cinemaSurface.opacity(0.88))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.6)
        )
    }
}

/// Signature `IMG_4636.png` `[ + 首帧 ] ⇄ [ + 尾帧 ]` square drop-tile pair with optional trailing slot.
struct YongKeyframePairBar<Trailing: View>: View {
    let firstImage: UIImage?
    let lastImage: UIImage?
    let firstLabel: String
    let lastLabel: String
    let onTapFirst: () -> Void
    let onTapLast: () -> Void
    let onClearFirst: () -> Void
    let onClearLast: () -> Void
    let onSwap: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    init(
        firstImage: UIImage?,
        lastImage: UIImage?,
        firstLabel: String = "首帧",
        lastLabel: String = "尾帧",
        onTapFirst: @escaping () -> Void,
        onTapLast: @escaping () -> Void,
        onClearFirst: @escaping () -> Void,
        onClearLast: @escaping () -> Void,
        onSwap: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.firstImage = firstImage
        self.lastImage = lastImage
        self.firstLabel = firstLabel
        self.lastLabel = lastLabel
        self.onTapFirst = onTapFirst
        self.onTapLast = onTapLast
        self.onClearFirst = onClearFirst
        self.onClearLast = onClearLast
        self.onSwap = onSwap
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            frameTile(image: firstImage, label: firstLabel, onTap: onTapFirst, onClear: onClearFirst)

            Button {
                Haptics.tap()
                onSwap()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                    .frame(width: 24, height: 24)
                    .background(Color.white.opacity(0.05), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("互换首尾帧")

            frameTile(image: lastImage, label: lastLabel, onTap: onTapLast, onClear: onClearLast)

            Spacer(minLength: 4)

            trailing()
        }
    }

    private func frameTile(
        image: UIImage?,
        label: String,
        onTap: @escaping () -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                onTap()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(WuMindStudioTheme.klingTileFill)
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        VStack(spacing: 3) {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.88))
                            Text(label)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
                        }
                    }
                }
                .frame(width: 60, height: 60)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(image != nil ? WuMindStudioTheme.klingLimeStart.opacity(0.65) : WuMindStudioTheme.klingRimBorder, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)

            if image != nil {
                Button {
                    Haptics.tap()
                    onClear()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 18, height: 18)
                        .background(Color.black.opacity(0.78), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
                .accessibilityLabel("移除\(label)")
            }
        }
    }
}

/// Restrained Yong Electric-Lime primary CTA (`#9EF524` fill + high-contrast `#000000` label).
struct YongPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(Color.black)
            .padding(.horizontal, compact ? 14 : 18)
            .padding(.vertical, compact ? 8 : 11)
            .frame(minHeight: compact ? 36 : 44)
            .background(
                WuMindStudioTheme.klingLimeStart.opacity(configuration.isPressed ? 0.82 : 1.0),
                in: RoundedRectangle(cornerRadius: compact ? 999 : WuMindStudioTheme.Layout.smallRadius, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Quiet graphite secondary button (`#202328` fill + platinum white text).
struct YongSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let fill = destructive
            ? WuMindStudioTheme.dangerSurface
            : WuMindStudioTheme.cinemaElevated
        let stroke = destructive
            ? WuMindStudioTheme.dangerBorder
            : WuMindStudioTheme.cinemaBorder
        let fg = destructive
            ? Color(red: 1.0, green: 0.41, blue: 0.38)
            : WuMindStudioTheme.cinemaTextPrimary

        return configuration.label
            .font(compact ? .subheadline.weight(.medium) : .body.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(fg)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 7 : 10)
            .frame(minHeight: compact ? 34 : 44)
            .background(
                fill.opacity(configuration.isPressed ? 0.72 : 1.0),
                in: RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.smallRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: WuMindStudioTheme.Layout.smallRadius, style: .continuous)
                    .stroke(stroke, lineWidth: 0.5)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Disciplined monochrome status pill with a single indicator dot.
struct YongDotBadge: View {
    let text: String
    var dotColor: Color = WuMindStudioTheme.economyGreen

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(WuMindStudioTheme.cinemaElevated, in: Capsule(style: .continuous))
    }
}

/// Quiet `#15171A` Graphite card container (`20pt` radius, crisp `0.5pt` hairline border, zero glow).
struct YongObsidianCardModifier: ViewModifier {
    var cornerRadius: CGFloat = WuMindStudioTheme.Layout.cardRadius
    var padding: CGFloat = 16
    var borderColor: Color = WuMindStudioTheme.cinemaBorder

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                WuMindStudioTheme.cinemaSurface,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.5)
            )
    }
}

extension View {
    func yongObsidianCard(
        cornerRadius: CGFloat = 18,
        padding: CGFloat = 14,
        borderColor: Color = WuMindStudioTheme.klingRimBorder
    ) -> some View {
        modifier(YongObsidianCardModifier(cornerRadius: cornerRadius, padding: padding, borderColor: borderColor))
    }
}

struct WuMindCinemaPill: View {
    let icon: String?
    let text: String
    var tint: Color = WuMindStudioTheme.cinemaTextPrimary
    var background: Color = WuMindStudioTheme.klingTileFill
    var isActive: Bool = false

    init(
        _ text: String,
        icon: String? = nil,
        tint: Color = WuMindStudioTheme.cinemaTextPrimary,
        background: Color = WuMindStudioTheme.klingTileFill,
        isActive: Bool = false
    ) {
        self.text = text
        self.icon = icon
        self.tint = tint
        self.background = background
        self.isActive = isActive
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? Color.black : tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(isActive ? AnyShapeStyle(WuMindStudioTheme.klingLimeGradient) : AnyShapeStyle(background))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(isActive ? Color.clear : WuMindStudioTheme.klingRimBorder, lineWidth: 0.65)
        )
    }
}

struct WuMindDockContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        YongFloatingComposerSurface(cornerRadius: 22, padding: 12, content: content)
    }
}

struct WuMindChannelStatusBadge: View {
    let modelID: String
    let capabilities: WuMindOfficialChannelStatus?

    private var status: (label: String, color: Color) {
        let lower = modelID.lowercased()
        if lower.hasPrefix("kling-"), capabilities?.officialChannels.klingDirect == true {
            return ("可灵官方直连", WuMindStudioTheme.officialCyan)
        }
        if lower.contains("seedance"), capabilities?.officialChannels.volcengineArkDirect == true {
            return ("火山方舟直连", WuMindStudioTheme.economyGreen)
        }
        if lower.contains("seedance"), capabilities?.officialChannels.volcengineVisualDirect == true {
            return ("火山引擎直连", WuMindStudioTheme.economyGreen)
        }
        return ("单钱包聚合", WuMindStudioTheme.cinemaTextSecondary)
    }

    var body: some View {
        let info = status
        YongDotBadge(text: info.label, dotColor: info.color)
    }
}

struct WuMindCinemaSectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(WuMindStudioTheme.Typo.section)
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(WuMindStudioTheme.Typo.meta)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }
        }
    }
}
