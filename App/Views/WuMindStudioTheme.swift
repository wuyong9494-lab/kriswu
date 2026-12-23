import SwiftUI

/// Unified Cinema Darkroom & Yong Brand Design System (iOS 16.2+ compatible).
/// Visual creation studios (Video / Short Drama / Image / 3D / Vault) adopt Cinema Darkroom
/// surfaces so generated frames and timelines remain the clear visual focus.
enum WuMindStudioTheme {
    static let brandName = "Yong"
    static let brandTagline = "20+ 全球引擎单钱包混拍 · 按秒现结永不过期"

    // Cinema Darkroom surfaces
    static let cinemaBG = Color(red: 0.043, green: 0.047, blue: 0.063)          // #0B0C10
    static let cinemaSurface = Color(red: 0.078, green: 0.086, blue: 0.114)     // #14161D
    static let cinemaElevated = Color(red: 0.110, green: 0.122, blue: 0.161)    // #1C1F29
    static let cinemaBorder = Color.white.opacity(0.09)
    static let cinemaHairline = Color.white.opacity(0.06)

    // Cinema Typography Colors
    static let cinemaTextPrimary = Color.white.opacity(0.95)
    static let cinemaTextSecondary = Color.white.opacity(0.64)
    static let cinemaTextTertiary = Color.white.opacity(0.42)

    // Restrained Semantic Accents (1 brand + 2 semantic + danger)
    static let accent = DS.Palette.accent
    static let economyGreen = Color(red: 0.22, green: 0.80, blue: 0.52)
    static let flagshipAmber = Color(red: 0.98, green: 0.68, blue: 0.24)
    static let dangerRed = Color(red: 0.95, green: 0.34, blue: 0.34)
    static let officialCyan = Color(red: 0.28, green: 0.78, blue: 0.98)

    static func tierColor(for tier: String) -> Color {
        switch tier {
        case "economy": return economyGreen
        case "flagship": return flagshipAmber
        default: return accent
        }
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
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(text)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? Color.black : tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(isActive ? WuMindStudioTheme.cinemaTextPrimary : background)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(isActive ? Color.clear : WuMindStudioTheme.cinemaBorder, lineWidth: 0.8)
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
                .fill(WuMindStudioTheme.cinemaSurface.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(WuMindStudioTheme.cinemaBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 18, x: 0, y: 8)
    }
}

struct WuMindChannelStatusBadge: View {
    let modelID: String
    let capabilities: WuMindOfficialChannelStatus?

    private var status: (label: String, color: Color, icon: String) {
        let lower = modelID.lowercased()
        if lower.hasPrefix("kling-"), capabilities?.officialChannels.klingDirect == true {
            return ("可灵官方直连", WuMindStudioTheme.officialCyan, "bolt.fill")
        }
        if lower.contains("seedance"), capabilities?.officialChannels.volcengineArkDirect == true {
            return ("火山方舟直连", WuMindStudioTheme.economyGreen, "bolt.fill")
        }
        return ("单钱包聚合", WuMindStudioTheme.cinemaTextSecondary, "link")
    }

    var body: some View {
        let info = status
        HStack(spacing: 4) {
            Image(systemName: info.icon)
                .font(.system(size: 9, weight: .bold))
            Text(info.label)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(info.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(info.color.opacity(0.14), in: Capsule())
    }
}

struct WuMindCinemaSectionHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(WuMindStudioTheme.cinemaTextPrimary)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(WuMindStudioTheme.cinemaTextSecondary)
            }
        }
    }
}
