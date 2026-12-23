import SwiftUI

/// Unified Pure-Black Obsidian Luxury & Yong Brand Design System (iOS 16.2+ compatible).
/// True OLED `#000000` canvas, neutral obsidian surfaces, crisp non-rounded SF Pro typography,
/// pure white primary CTAs, graphite hairline controls, and disciplined status dots.
enum WuMindStudioTheme {
    static let brandName = "Yong"
    static let brandTagline = "20+ 全球引擎单钱包混拍 · 按秒现结永不过期"

    // Pure-Black Obsidian Surfaces (zero blue/purple muddy cast)
    static let cinemaBG = Color.black                                            // #000000
    static let cinemaSurface = Color(red: 0.047, green: 0.047, blue: 0.055)      // #0C0C0E
    static let cinemaElevated = Color(red: 0.086, green: 0.086, blue: 0.098)     // #161619
    static let cinemaElevatedHigh = Color(red: 0.125, green: 0.125, blue: 0.141) // #202024
    static let cinemaTrack = Color(red: 0.055, green: 0.055, blue: 0.067)        // #0E0E11
    static let cinemaBorder = Color.white.opacity(0.088)
    static let cinemaHairline = Color.white.opacity(0.055)

    // Obsidian Typography Colors
    static let cinemaTextPrimary = Color.white
    static let cinemaTextSecondary = Color(red: 0.57, green: 0.57, blue: 0.61)   // #91919B
    static let cinemaTextTertiary = Color(red: 0.37, green: 0.37, blue: 0.41)    // #5E5E68

    // Restrained Semantic Accents (used sparingly for dots, status text, and tiny indicators)
    static let accent = DS.Palette.accent
    static let economyGreen = Color(red: 0.22, green: 0.80, blue: 0.52)
    static let flagshipAmber = Color(red: 0.96, green: 0.67, blue: 0.25)
    static let dangerRed = Color(red: 1.0, green: 0.27, blue: 0.23)            // #FF453A
    static let dangerSurface = Color(red: 0.098, green: 0.043, blue: 0.051)      // #190B0D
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

/// High-contrast pure-white primary button (`#FFFFFF` fill + `#000000` semibold text).
struct YongPrimaryButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13.5, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(Color.black)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 6.5 : 10)
            .background(
                Color.white.opacity(configuration.isPressed ? 0.82 : 1.0),
                in: RoundedRectangle(cornerRadius: compact ? 999 : 11, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Sleek graphite hairline secondary button (`#161619` fill + `0.5pt` hairline + `#F2F2F7` text).
struct YongSecondaryButtonStyle: ButtonStyle {
    var compact: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let fill = destructive
            ? Color(red: 0.118, green: 0.063, blue: 0.071) // #1E1012
            : WuMindStudioTheme.cinemaElevated
        let stroke = destructive
            ? WuMindStudioTheme.dangerRed.opacity(0.35)
            : Color.white.opacity(0.11)
        let fg = destructive
            ? Color(red: 1.0, green: 0.41, blue: 0.38) // #FF6961
            : Color(red: 0.95, green: 0.95, blue: 0.97) // #F2F2F7

        return configuration.label
            .font(.system(size: compact ? 11.5 : 13, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(fg)
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 6 : 9)
            .background(
                fill.opacity(configuration.isPressed ? 0.75 : 1.0),
                in: RoundedRectangle(cornerRadius: compact ? 9 : 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 9 : 11, style: .continuous)
                    .stroke(stroke, lineWidth: 0.5)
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
                .foregroundStyle(Color(red: 0.90, green: 0.90, blue: 0.92)) // #E5E5EA
                .lineLimit(1)
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .background(Color(red: 0.082, green: 0.082, blue: 0.094), in: Capsule(style: .continuous)) // #151518
        .overlay(
            Capsule(style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
        )
    }
}

/// Neutral `#0C0C0E` obsidian card container with `0.5pt` hairline border.
struct YongObsidianCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var padding: CGFloat = 14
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
        cornerRadius: CGFloat = 16,
        padding: CGFloat = 14,
        borderColor: Color = WuMindStudioTheme.cinemaBorder
    ) -> some View {
        modifier(YongObsidianCardModifier(cornerRadius: cornerRadius, padding: padding, borderColor: borderColor))
    }
}

struct WuMindCinemaPill: View {
    let icon: String?
    let text: String
    var tint: Color = WuMindStudioTheme.cinemaTextPrimary
    var background: Color = WuMindStudioTheme.cinemaElevated
    var isActive: Bool = false

    init(
        _ text: String,
        icon: String? = nil,
        tint: Color = WuMindStudioTheme.cinemaTextPrimary,
        background: Color = WuMindStudioTheme.cinemaElevated,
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
                .fill(isActive ? Color.white : background)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(isActive ? Color.clear : WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
        )
    }
}

struct WuMindDockContainer<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(WuMindStudioTheme.cinemaSurface.opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.65), radius: 22, x: 0, y: 10)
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
