import SwiftUI
import UIKit

/// Unified Kling-Grade Obsidian-Emerald Darkroom & Yong Brand Design System (iOS 16.2+ compatible).
/// Matches the `IMG_4636.png` signature aesthetic strictly across Yong (NEVER alters the Duty app theme):
/// - Deep obsidian-charcoal base (`#060708`) with subtle emerald darkroom radial mist
/// - Floating rounded glass composer cards (`#131518`) with crisp `0.8pt` luminous hairline rim
/// - Square `+ 首帧` / `+ 尾帧` drop-tiles (`#1D2024`, rounded `12pt`) with `⇄` swap control
/// - Restrained signature Electric-Lime primary CTAs (`#9EF524` → `#5CE62E`) with bold `#000000` labels
enum WuMindStudioTheme {
    static let brandName = "Yong"
    static let brandTagline = "20+ 全球引擎单钱包混拍 · 按秒现结永不过期"

    // Kling-Grade Obsidian-Emerald Palette
    static let klingCanvas = Color(red: 0.024, green: 0.027, blue: 0.031)           // #060708
    static let klingMistEmerald = Color(red: 0.075, green: 0.235, blue: 0.145)      // subtle darkroom glow
    static let klingComposerFill = Color(red: 0.075, green: 0.082, blue: 0.094)     // #131518
    static let klingTileFill = Color(red: 0.114, green: 0.125, blue: 0.141)         // #1D2024
    static let klingRimBorder = Color.white.opacity(0.13)
    static let klingLimeStart = Color(red: 0.62, green: 0.96, blue: 0.14)           // #9EF524
    static let klingLimeEnd = Color(red: 0.36, green: 0.90, blue: 0.18)             // #5CE62E
    static let klingLimeGradient = LinearGradient(
        colors: [klingLimeStart, klingLimeEnd],
        startPoint: .leading,
        endPoint: .trailing
    )

    // Unified Surface Tokens (referenced throughout Yong tabs)
    static let cinemaBG = klingCanvas
    static let cinemaSurface = klingComposerFill                                    // #131518
    static let cinemaElevated = klingTileFill                                       // #1D2024
    static let cinemaElevatedHigh = Color(red: 0.15, green: 0.165, blue: 0.185)     // #262A2F
    static let cinemaTrack = Color(red: 0.059, green: 0.067, blue: 0.075)           // #0F1113
    static let cinemaBorder = klingRimBorder
    static let cinemaHairline = Color.white.opacity(0.065)

    // Editorial SF Pro Typography Colors
    static let cinemaTextPrimary = Color.white
    static let cinemaTextSecondary = Color(red: 0.56, green: 0.57, blue: 0.61)      // #8F919B
    static let cinemaTextTertiary = Color(red: 0.37, green: 0.39, blue: 0.43)       // #5E636E

    // Restrained Semantic Accents
    static let accent = klingLimeStart
    static let economyGreen = Color(red: 0.45, green: 0.92, blue: 0.24)
    static let flagshipAmber = Color(red: 0.96, green: 0.67, blue: 0.25)
    static let dangerRed = Color(red: 1.0, green: 0.27, blue: 0.23)                 // #FF453A
    static let dangerSurface = Color(red: 0.105, green: 0.043, blue: 0.051)
    static let dangerBorder = Color(red: 1.0, green: 0.27, blue: 0.23).opacity(0.35)
    static let officialCyan = Color(red: 0.35, green: 0.80, blue: 0.98)

    /// Crisp non-rounded SF Pro editorial typography scale for Yong.
    enum Typo {
        static let display = Font.system(size: 22, weight: .semibold, design: .default)
        static let section = Font.system(size: 16, weight: .semibold, design: .default)
        static let cardTitle = Font.system(size: 14.5, weight: .semibold, design: .default)
        static let body = Font.system(size: 13.5, weight: .regular, design: .default)
        static let subbody = Font.system(size: 12.5, weight: .regular, design: .default)
        static let meta = Font.system(size: 11.5, weight: .medium, design: .default).monospacedDigit()
        static let micro = Font.system(size: 10.5, weight: .semibold, design: .default).monospacedDigit()
    }

    static func tierColor(for tier: String) -> Color {
        switch tier {
        case "economy": return economyGreen
        case "flagship": return flagshipAmber
        default: return officialCyan
        }
    }
}

/// Deep obsidian-charcoal ambient canvas with soft emerald darkroom mist (`IMG_4636.png` backdrop).
struct YongAmbientCanvas: View {
    var intensity: Double = 0.28

    var body: some View {
        ZStack {
            WuMindStudioTheme.klingCanvas
            RadialGradient(
                colors: [
                    WuMindStudioTheme.klingMistEmerald.opacity(intensity),
                    WuMindStudioTheme.klingMistEmerald.opacity(intensity * 0.35),
                    Color.clear
                ],
                center: UnitPoint(x: 0.52, y: 0.36),
                startRadius: 20,
                endRadius: 420
            )
            LinearGradient(
                colors: [Color.black.opacity(0.35), Color.clear, Color.black.opacity(0.45)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

/// Floating glass composer surface (`22pt` rounded `#131518` with `0.8pt` luminous hairline rim).
struct YongFloatingComposerSurface<Content: View>: View {
    var cornerRadius: CGFloat = 22
    var padding: CGFloat = 12
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(padding)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(WuMindStudioTheme.klingComposerFill.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.18), Color.white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: Color.black.opacity(0.68), radius: 24, x: 0, y: 10)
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

/// Signature Electric-Lime primary button (`#9EF524` → `#5CE62E` fill + crisp `#000000` bold text).
struct YongPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13.5, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(Color.black)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6.5 : 10)
            .background(
                WuMindStudioTheme.klingLimeGradient.opacity(configuration.isPressed ? 0.80 : 1.0),
                in: RoundedRectangle(cornerRadius: compact ? 999 : 12, style: .continuous)
            )
            .shadow(color: WuMindStudioTheme.klingLimeStart.opacity(configuration.isPressed ? 0.12 : 0.24), radius: 10, x: 0, y: 3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Sleek graphite hairline secondary button (`#1D2024` fill + `0.75pt` luminous rim + `#F2F2F7` text).
struct YongSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let fill = destructive
            ? Color(red: 0.125, green: 0.063, blue: 0.071)
            : WuMindStudioTheme.klingTileFill
        let stroke = destructive
            ? WuMindStudioTheme.dangerRed.opacity(0.38)
            : WuMindStudioTheme.klingRimBorder
        let fg = destructive
            ? Color(red: 1.0, green: 0.41, blue: 0.38)
            : Color(red: 0.95, green: 0.95, blue: 0.97)

        return configuration.label
            .font(.system(size: compact ? 11.5 : 13, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(fg)
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 6 : 9)
            .background(
                fill.opacity(configuration.isPressed ? 0.72 : 1.0),
                in: RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous)
                    .stroke(stroke, lineWidth: 0.75)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Disciplined monochrome status pill with a single 5.5pt colored indicator dot.
struct YongDotBadge: View {
    let text: String
    var dotColor: Color = WuMindStudioTheme.economyGreen

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color(red: 0.90, green: 0.90, blue: 0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .background(WuMindStudioTheme.klingTileFill.opacity(0.9), in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .stroke(WuMindStudioTheme.klingRimBorder, lineWidth: 0.6)
        )
    }
}

/// Neutral `#131518` obsidian-glass card container with `0.75pt` luminous hairline rim.
struct YongObsidianCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    var padding: CGFloat = 14
    var borderColor: Color = WuMindStudioTheme.klingRimBorder

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                WuMindStudioTheme.klingComposerFill.opacity(0.94),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.75)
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
