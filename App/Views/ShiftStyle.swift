import SwiftUI
import UIKit

extension Color {
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

extension ShiftType {
    /// 界面上统一用 SF Symbol（表情符号只留给通知、小组件）
    var symbol: String {
        switch id {
        case "group": return "person.2.fill"
        case "telemetry": return "antenna.radiowaves.left.and.right"
        case "dispatch": return "dial.medium.fill"
        case "day": return "sun.max.fill"
        case "middle": return "sunset.fill"
        case "night": return "moon.stars.fill"
        case "duty": return "shield.fill"
        case "trip": return "suitcase.fill"
        case "overtime": return "clock.badge.exclamationmark"
        case "off": return "bed.double.fill"
        default: return "pin.fill"
        }
    }
}

/// 某一天班次的显示信息。
struct ShiftDisplay {
    var name: String
    var emoji: String
    /// SF Symbol 名
    var symbol: String
    var color: Color

    init(name: String, emoji: String, symbol: String, color: Color) {
        self.name = name
        self.emoji = emoji
        self.symbol = symbol
        self.color = color
    }

    init?(raw: String?, matcher: ShiftMatcher) {
        guard let raw, !raw.isEmpty else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "未排班" || trimmed == "未排" || trimmed == "无分工" {
            self = Self.offDutyUnassigned(matcher: matcher)
            return
        }
        let type = matcher.match(raw)
        // 和通知用同一套规则：简写（"白"）显示类型名，"组D"、"调休" 等照原文显示
        let resolvedName = matcher.displayName(raw)
        if resolvedName == "未排班" || resolvedName == "未排" || resolvedName == "无分工" {
            self = Self.offDutyUnassigned(matcher: matcher)
            return
        }
        name = resolvedName
        emoji = type?.emoji ?? "📌"
        symbol = type?.symbol ?? "pin.fill"
        color = type.map { Color(hex: $0.colorHex) } ?? .gray
    }

    /// 统一「未排 / 未排班 / 无分工」的绿色休息态视觉（颜色与图标 100% 对齐网站「无分工」）
    static func offDutyUnassigned(matcher: ShiftMatcher) -> ShiftDisplay {
        let off = matcher.match("无分工")
        return ShiftDisplay(
            name: "无分工",
            emoji: off?.emoji ?? "🛌",
            symbol: off?.symbol ?? "bed.double.fill",
            color: off.map { Color(hex: $0.colorHex) } ?? Color(hex: "#7ED321")
        )
    }

    /// 优先展示当日排班；若当日已被排班表覆盖但未分配岗位（nil / 未排 / 未排班），统一展示为绿色「无分工」
    static func resolved(raw: String?, covered: Bool, matcher: ShiftMatcher) -> ShiftDisplay? {
        if let direct = ShiftDisplay(raw: raw, matcher: matcher) {
            return direct
        }
        return covered ? offDutyUnassigned(matcher: matcher) : nil
    }
}

/// 「图标 + 名字」一行，图标是 SF Symbol
struct ShiftLabel: View {
    let display: ShiftDisplay?
    var fallback = "—"
    var font: Font = DS.Font.body

    var body: some View {
        HStack(spacing: DS.Space.xxs + 2) {
            if let display {
                Image(systemName: display.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(display.color)
                Text(display.name)
            } else {
                Text(fallback).foregroundStyle(.secondary)
            }
        }
        .font(font)
    }
}
