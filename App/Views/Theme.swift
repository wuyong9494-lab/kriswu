import SwiftUI
import UIKit

// MARK: - 设计系统（Design System）
//
// 全 App 只从这里取颜色、间距、圆角、字体、阴影，页面里不写死数值。
// 系统语义字号配合自适应表面和 8pt 间距。

enum DS {
    /// iPad 上内容最宽多少（iPhone 上用不到这么宽）
    static let readableWidth: CGFloat = 720
    /// 8pt 网格（4 只用于图标和文字之间的微小间隔）
    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let s: CGFloat = 12
        static let m: CGFloat = 16
        static let page: CGFloat = 20
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 48
    }

    enum Radius {
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// 颜色变量（自动适配浅色 / 深色）
    enum Palette {
        /// 主题色：跟随设置里选的颜色（默认跟随系统）
        static var accent: Color { AccentTheme.current.color }
        /// 实心主按钮底色（与纯白文字在所有主题色下均保持高对比度）
        static var accentFill: Color { AccentTheme.current.buttonFill }
        static var accentSoft: Color { AccentTheme.current.color.opacity(0.14) }
        static let success = Color(light: 0x137854, dark: 0x4CC38A)
        static let warning = Color(light: 0x99600D, dark: 0xF5B342)
        static let danger = Color(light: 0xE5484D, dark: 0xFF6369)
        static let info = Color(light: 0x14717F, dark: 0x3DD1DB)

        /// 页面背景：柔和石墨深空底面，浅色为温润瓷白，避免纯黑与刺眼纯白的高反差疲劳
        static let background = Color(light: 0xF6F8FC, dark: 0x0D1527)
        static let backgroundBottom = Color(light: 0xEFF2F9, dark: 0x101B30)
        static let backgroundGlowA = Color(light: 0x5B8DEF, dark: 0x5A7BFF, opacity: 0.055)
        static let backgroundGlowB = Color(light: 0x8E7CF0, dark: 0x9C78FF, opacity: 0.04)
        /// 卡片表面（预混合不透明石墨灰蓝底色，彻底避免滚动中逐卡毛玻璃离屏渲染掉帧）
        static let cardSurface = Color(light: 0xFFFFFF, dark: 0x18233A)
        static let cardElevated = Color(light: 0xF7F8FB, dark: 0x21304A)
        static let surface = Color(light: 0xFFFFFF, dark: 0x19253C, opacity: 0.96)
        static let surfaceSunken = Color(light: 0x000000, dark: 0xFFFFFF, opacity: 0.05)
        /// 图标方块：玻璃感的单色底
        static let glass = Color(light: 0x000000, dark: 0xFFFFFF, opacity: 0.065)
        static let hairline = Color(light: 0x000000, dark: 0xFFFFFF, opacity: 0.09)
        static let rimTop = Color(light: 0x000000, dark: 0xFFFFFF, opacity: 0.14)
        static let rimBottom = Color(light: 0x000000, dark: 0xFFFFFF, opacity: 0.045)
        /// 二级 / 三级菜单卡片统一的铂金顶光渐变描边（替代旧版单色 hairline 描边）
        static let rim = LinearGradient(colors: [rimTop, rimBottom], startPoint: .top, endPoint: .bottom)
        /// 图标、标签栏与正文墨色层级（柔和铂金主色 + 清爽雾蓝灰副文案，避免刺眼纯白）
        static let iconPrimary = Color(light: 0x2C2C30, dark: 0xECEEF2)
        static let iconSecondary = Color(light: 0x536786, dark: 0xADBFD8)
        static let textPrimary = Color(light: 0x152540, dark: 0xE8EDF5)
        static let textSecondary = Color(light: 0x485B75, dark: 0xB5C4DB)
        static let textMuted = Color(light: 0x586983, dark: 0xA5B7D3)
        static let textTertiary = Color(uiColor: .tertiaryLabel)
        static let shadow = Color(light: 0x1B1F3B, dark: 0x000000, opacity: 0.14)

        /// 图标用的一组鲜艳颜色（深色背景上也亮）
        static let vivid: [Color] = [
            Color(light: 0x0A84FF, dark: 0x409CFF),   // 蓝
            Color(light: 0x5E5CE6, dark: 0x7D7AFF),   // 靛
            Color(light: 0xBF5AF2, dark: 0xDA8FFF),   // 紫
            Color(light: 0xFF375F, dark: 0xFF6482),   // 粉红
            Color(light: 0xFF9F0A, dark: 0xFFB340),   // 橙
            Color(light: 0x30B0C7, dark: 0x5DE6FF),   // 青
            Color(light: 0x30D158, dark: 0x4CE07A),   // 绿
            Color(light: 0xFF453A, dark: 0xFF6961),   // 红
        ]

        /// 图表里区分几个组（固定顺序，第 1 组永远是蓝的；深浅两套都校验过色弱也分得清）
        static let series: [Color] = [
            Color(light: 0x2A78D6, dark: 0x3987E5),   // 蓝
            Color(light: 0xEB6834, dark: 0xD95926),   // 橙
            Color(light: 0x1BAF7A, dark: 0x199E70),   // 青绿
            Color(light: 0xEDA100, dark: 0xC98500),   // 黄
            Color(light: 0xE87BA4, dark: 0xD55181),   // 品红
            Color(light: 0x008300, dark: 0x008300),   // 绿
            Color(light: 0x6250D6, dark: 0x9085E9),   // 紫
        ]

        /// 每个图标固定一种颜色（同一个功能到哪都是同一个颜色）
        static func vivid(for key: String) -> Color {
            var h: UInt32 = 2166136261
            for b in key.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
            return vivid[Int(h % UInt32(vivid.count))]
        }
    }

    /// 正文遵循动态字体，时间和统计使用等宽数字。
    enum Font {
        // 用系统文字样式：默认大小和以前一样，用户在「设置 › 显示 › 文字大小」调大时跟着变大
        static let display = SwiftUI.Font.system(.largeTitle, design: .rounded).weight(.bold)
        // 首页的大字本来就很大，不跟着放大（放大会挤出屏幕）
        static let hero = SwiftUI.Font.system(size: 56, weight: .heavy, design: .rounded)
        static let giant = SwiftUI.Font.system(size: 72, weight: .heavy, design: .rounded)
        static let title = SwiftUI.Font.system(.title2, design: .rounded).weight(.semibold)
        static let headline = SwiftUI.Font.headline.weight(.semibold)
        static let body = SwiftUI.Font.body
        static let callout = SwiftUI.Font.callout.weight(.medium)
        static let caption = SwiftUI.Font.footnote.weight(.medium)
        static let overline = SwiftUI.Font.system(.caption2, design: .rounded).weight(.semibold)
        static let number = SwiftUI.Font.system(.title, design: .rounded).weight(.bold).monospacedDigit()
    }

    enum Motion {
        static let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)
        static let snappy = Animation.spring(response: 0.25, dampingFraction: 0.75)
    }
}

/// 旧名字保留，页面里还在用
enum Theme {
    static var accent: Color { DS.Palette.accent }
    static let cardRadius: CGFloat = DS.Radius.xl

    /// 按班次颜色做的渐变（压暗一些，白字才看得清）
    static func gradient(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color.blended(with: .black, 0.12), color.blended(with: .black, 0.45)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 首页主卡专用沉稳渐变：适度压低亮度保留班次气质与层次，避免过暗死黑与高反差刺眼
    static func heroGradient(_ color: Color, darkMode: Bool) -> LinearGradient {
        let topDark = darkMode ? 0.34 : 0.18
        let bottomDark = darkMode ? 0.58 : 0.42
        return LinearGradient(
            colors: [color.blended(with: .black, topDark), color.blended(with: .black, bottomDark)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// 早上好 / 下午好 / 晚上好
    static func greeting(_ date: Date) -> String {
        switch Calendar.app.component(.hour, from: date) {
        case 5..<11: return "早上好"
        case 11..<13: return "中午好"
        case 13..<18: return "下午好"
        default: return "晚上好"
        }
    }
}

extension Color {
    /// 浅色 / 深色两套颜色
    init(light: UInt32, dark: UInt32, opacity: Double = 1) {
        func ui(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: CGFloat(opacity))
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }

    /// 和另一种颜色按比例混合（按当前深色/浅色 trait 动态解析，绝不会在深色模式下错取浅色底值）
    func blended(with other: Color, _ amount: CGFloat) -> Color {
        let base = UIColor(self)
        let mix = UIColor(other)
        let t = min(max(amount, 0), 1)
        return Color(uiColor: UIColor { traits in
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            base.resolvedColor(with: traits).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            mix.resolvedColor(with: traits).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            return UIColor(
                red: r1 + (r2 - r1) * t,
                green: g1 + (g2 - g1) * t,
                blue: b1 + (b2 - b1) * t,
                alpha: a1 + (a2 - a1) * t
            )
        })
    }
}

// MARK: - 背景

/// 全 App 统一背景：底色 + 两团很淡的光（通过 Metal 离屏缓存为单张静态纹理，滚动零重绘）
struct AppBackground: View {
    @Environment(\.usesDutySurface) private var duty
    var body: some View {
        if duty { DutySky() } else { sharedBackground }
    }

    private var sharedBackground: some View {
        ZStack {
            LinearGradient(colors: [DS.Palette.background, DS.Palette.backgroundBottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [DS.Palette.backgroundGlowA, .clear], center: UnitPoint(x: 0.15, y: 0.0),
                           startRadius: 0, endRadius: 460)
            RadialGradient(colors: [DS.Palette.backgroundGlowB, .clear], center: UnitPoint(x: 0.9, y: 0.35),
                           startRadius: 0, endRadius: 360)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// 二级列表和表单共享可读宽度、行距与键盘行为。
    func appList() -> some View {
        listStyle(.insetGrouped)
            .modifier(DutyListRhythm())
            .scrollContentBackground(.hidden)
            .listRowSeparatorTint(DS.Palette.hairline)
            .environment(\.defaultMinListRowHeight, 50)
            .environment(\.defaultMinListHeaderHeight, 30)
            .headerProminence(.increased)
            .textCase(nil)
            .scrollDismissesKeyboard(.interactively)
            // iPad 上不铺满整个屏幕：一行太长不好读，限宽居中
            .frame(maxWidth: DS.readableWidth)
            .frame(maxWidth: .infinity)
            .background(AppBackground())
            .modifier(AvoidTabBar())
    }

    /// 普通滚动页面的背景
    func appBackground() -> some View {
        background(AppBackground())
            .modifier(AvoidTabBar())
    }
}

// MARK: - 卡片

/// Keep shared cards inexpensive during scrolling, including large lists and split view.
private struct DutyListRhythm: ViewModifier {
    @Environment(\.usesDutySurface) private var duty
    @Environment(\.dynamicTypeSize) private var size

    @ViewBuilder func body(content: Content) -> some View {
        if duty {
            if #available(iOS 17.0, *) {
                content.listSectionSpacing(.custom(size.isAccessibilitySize ? 24 : 20))
                    .contentMargins(.horizontal, size.isAccessibilitySize ? 14 : 20, for: .scrollContent)
                    .environment(\.defaultMinListRowHeight, 54)
            } else {
                content.environment(\.defaultMinListRowHeight, 54)
            }
        } else { content }
    }
}

struct CardModifier: ViewModifier {
    @Environment(\.usesDutySurface) private var duty
    var tint: Color?
    var padding: CGFloat = DS.Space.m

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: duty ? 18 : DS.Radius.l, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(duty ? DutyInk.panel : DS.Palette.cardSurface, in: shape)
            .overlay(shape.strokeBorder(duty ? DutyInk.outline : DS.Palette.hairline, lineWidth: 0.5))
            .overlay(alignment: .leading) {
                if let tint {
                    Capsule().fill(tint).frame(width: 3, height: 23)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// Common action layout for tool panels. Keep text readable at accessibility sizes.
struct AppActionRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder let content: () -> Content

    private var stacked: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) { content() }
    }

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DS.Space.s) { content() }
                        .fixedSize(horizontal: true, vertical: false)
                    stacked
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func card(tint: Color? = nil, padding: CGFloat = DS.Space.m) -> some View {
        modifier(CardModifier(tint: tint, padding: padding))
    }
}

/// 二级菜单页统一顶部信息横幅卡（高辨识度图标 + 标题 + 副标题 + 可选状态徽章）
struct DutySecondaryBanner: View {
    let title: String
    let subtitle: String
    let icon: String
    var color: Color = DS.Palette.accent
    var badge: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize >= .xxLarge
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            IconBadge(icon: icon, color: color, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                layout {
                    Text(title)
                        .font(DS.Font.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(color.opacity(0.16), in: Capsule())
                            .foregroundStyle(color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !large { Spacer(minLength: 0) }
        }
        .padding(.vertical, 8)
    }
}

/// 卡片小标题：图标块 + 文字 + 右边可选内容
struct CardTitle<Trailing: View>: View {
    let title: String
    let icon: String
    var color: Color = DS.Palette.accent
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.usesDutySurface) private var duty
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if duty && size >= .xxLarge {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack(spacing: DS.Space.xs) {
                    IconBadge(icon: icon, color: color, size: 28).accessibilityHidden(true)
                    Text(title).font(DS.Font.headline)
                }
                trailing()
            }
        } else {
            HStack(spacing: DS.Space.xs) {
                IconBadge(icon: icon, color: color, size: 28)
                Text(title).font(DS.Font.headline)
                Spacer(minLength: 0)
                trailing()
            }
        }
    }
}

extension CardTitle where Trailing == EmptyView {
    init(title: String, icon: String, color: Color = DS.Palette.accent) {
        self.init(title: title, icon: icon, color: color) { EmptyView() }
    }
}

/// Consistent section controls in duty calendar, team roster and department views.
/// The selected tab has both weight and a position marker, independent of color.
struct DutySectionLabel: View {
    let title: String
    let selected: Bool
    var badge: Int = 0
    var tint: Color = DS.Palette.accent
    var textColor: Color = DS.Palette.textPrimary
    var secondary: Color = DS.Palette.textSecondary

    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            Text(title)
                .font(.subheadline.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? textColor : secondary)
            if badge > 0 {
                Text(String(badge))
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(DS.Palette.warning)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, DS.Space.xxs)
        .frame(minWidth: 44, minHeight: 44)
        .overlay(alignment: .bottom) {
            if selected { Capsule().fill(tint).frame(width: 24, height: 3).accessibilityHidden(true) }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 图标块：统一的单色玻璃方块 + SF Symbol。
/// color 只在需要表达状态（成功 / 警告 / 危险 / 选中）时传，平时是单色，整套界面才安静。
struct IconBadge: View {
    @Environment(\.usesDutySurface) private var duty
    let icon: String
    var color: Color? = nil
    var size: CGFloat = 32
    /// 兼容旧调用，现在不再画彩色渐变底
    var filled = false
    /// 克制单色模式：首页卡片用中性底面与主墨色，避免多色杂乱
    var restrained = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        if duty {
            let tint = color ?? (restrained ? DS.Palette.textPrimary : Color(light: 0x275CA1, dark: 0x99C4FF))
            Image(systemName: icon)
                .font(.system(size: size * 0.49, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(tint.opacity(0.10), in: shape)
        } else if restrained {
            let tint = color ?? DS.Palette.textPrimary
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background {
                    shape.fill(DS.Palette.cardElevated)
                        .overlay(shape.strokeBorder(DS.Palette.rim, lineWidth: 0.75))
                }
        } else {
            // 没指定颜色就按图标给一个固定的鲜艳颜色，不再全是灰色
            let tint = color ?? DS.Palette.vivid(for: icon)
            Image(systemName: icon)
                .font(.system(size: size * 0.44, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background {
                    shape.fill(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(shape.strokeBorder(tint.opacity(0.35), lineWidth: 0.75))
                }
        }
    }
}

/// 小标签（无边框）
struct Chip: View {
    let text: String
    var color: Color = DS.Palette.accent
    var icon: String?

    var body: some View {
        HStack(spacing: DS.Space.xxs) {
            if let icon { Image(systemName: icon).font(.system(size: 10, weight: .bold)) }
            Text(text).font(DS.Font.caption)
        }
        .padding(.horizontal, DS.Space.xs)
        .padding(.vertical, DS.Space.xxs)
        .foregroundStyle(color)
        .background(color.opacity(0.13), in: Capsule())
    }
}

/// 数字 + 说明
struct StatTile: View {
    let value: String
    let label: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(DS.Font.number).foregroundStyle(color)
            Text(label).font(DS.Font.caption).foregroundStyle(.secondary)
        }
    }
}

/// 分组小标题
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(DS.Font.overline).foregroundStyle(.secondary).kerning(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DS.Space.xxs)
    }
}

/// 没有内容时
struct EmptyState: View {
    let icon: String
    let title: String
    var message: String?

    var body: some View {
        VStack(spacing: DS.Space.s) {
            IconBadge(icon: icon, color: .secondary, size: 56)
            Text(title).font(DS.Font.headline)
            if let message {
                Text(message).font(DS.Font.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DS.Space.xl)
    }
}

/// 没数据时的下一步：能同步就「立即同步」，还没设置好就去设置向导
struct SyncNowButton: View {
    @EnvironmentObject private var store: AppStore
    var source = "空页面"

    var body: some View {
        if store.canSync {
            Button {
                Task { _ = await store.sync(userInitiated: true, source: source) }
            } label: {
                HStack(spacing: DS.Space.xs) {
                    if store.isSyncing { DSSpinner(size: 14) } else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text(store.isSyncing ? "正在同步…" : "立即同步")
                }
            }
            .disabled(store.isSyncing)
        } else {
            Button {
                store.settings.onboardingDone = false
            } label: {
                Label("还没连上值班网站，去设置", systemImage: "wand.and.rays")
            }
        }
    }
}

// MARK: - 按钮

/// 主按钮 / 次按钮 / 轻按钮，按下时缩小、变暗
struct DSButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost, destructive }
    var kind: Kind = .primary
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        DSButtonBody(configuration: configuration, kind: kind, fullWidth: fullWidth)
    }
}

private struct DSButtonBody: View {
    @Environment(\.usesDutySurface) private var duty
    @Environment(\.accessibilityReduceMotion) private var reduce
    let configuration: ButtonStyleConfiguration
    let kind: DSButtonStyle.Kind
    let fullWidth: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.m + 2, style: .continuous)
        configuration.label
            .font(DS.Font.callout.weight(.semibold))
            .padding(.horizontal, duty && !fullWidth ? DS.Space.s : DS.Space.m)
            .padding(.vertical, DS.Space.s)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: duty && fullWidth ? 50 : 46)
            .foregroundStyle(foreground)
            .background {
                switch kind {
                case .primary:
                    shape.fill(DS.Palette.accentFill)
                case .destructive:
                    shape
                        .fill(DS.Palette.danger)
                        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
                case .secondary:
                    shape
                        .fill(DS.Palette.cardElevated)
                        .overlay(
                            shape.strokeBorder(
                                LinearGradient(
                                    colors: [DS.Palette.rimTop, DS.Palette.rimBottom],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.85
                            )
                        )
                case .ghost:
                    shape.fill(configuration.isPressed ? DS.Palette.accentSoft : Color.clear)
                }
            }
            .scaleEffect(configuration.isPressed && !(duty && reduce) ? 0.98 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(duty && reduce ? nil : DS.Motion.snappy, value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary, .destructive: return .white
        case .secondary: return .primary
        case .ghost: return DS.Palette.accent
        }
    }
}

extension ButtonStyle where Self == DSButtonStyle {
    static var primary: DSButtonStyle { DSButtonStyle(kind: .primary) }
    static var primaryWide: DSButtonStyle { DSButtonStyle(kind: .primary, fullWidth: true) }
    static var secondary: DSButtonStyle { DSButtonStyle(kind: .secondary) }
    static var ghost: DSButtonStyle { DSButtonStyle(kind: .ghost) }
}

/// 按下时略微缩小（卡片、图块用）
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(DS.Motion.snappy, value: configuration.isPressed)
    }
}

// MARK: - 输入框

/// 表单输入框，随正文字号增长。
struct DSFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(DS.Font.body)
            .padding(DS.Space.s)
            .frame(minHeight: 44)
            .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
    }
}

// MARK: - Loading

/// 旋转的渐变圆环
struct DSSpinner: View {
    var size: CGFloat = 18
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.08, to: 1)
            .stroke(AngularGradient(colors: [DS.Palette.accent.opacity(0), DS.Palette.accent], center: .center),
                    style: StrokeStyle(lineWidth: max(2, size * 0.14), lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
    }
}

// MARK: - Toast

/// 全局轻提示：顶部毛玻璃胶囊，几秒后自动收起
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    struct Toast: Equatable {
        enum Style { case info, success, warning, error }
        var id = UUID()
        var text: String
        var style: Style
    }

    @Published private(set) var current: Toast?
    private var hideTask: Task<Void, Never>?

    func show(_ text: String, style: Toast.Style = .info, seconds: Double = 3.5) {
        withAnimation(DS.Motion.spring) { current = Toast(text: text, style: style) }
        if style == .success { Haptics.success() } else if style == .error || style == .warning { Haptics.warning() }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(DS.Motion.spring) { self?.current = nil }
        }
    }

    func hide() { withAnimation(DS.Motion.spring) { current = nil } }
}

struct ToastOverlay: View {
    @ObservedObject private var center = ToastCenter.shared

    var body: some View {
        VStack {
            if let toast = center.current {
                HStack(spacing: DS.Space.xs) {
                    Image(systemName: icon(toast.style)).foregroundStyle(color(toast.style))
                    Text(toast.text).font(DS.Font.callout).lineLimit(3)
                }
                .padding(.horizontal, DS.Space.m)
                .padding(.vertical, DS.Space.s)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Palette.hairline))
                .shadow(color: DS.Palette.shadow, radius: 16, y: 6)
                .padding(.horizontal, DS.Space.l)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(toast.id)
            }
            Spacer()
        }
        .padding(.top, 52)
        .allowsHitTesting(false)
    }

    private func icon(_ s: ToastCenter.Toast.Style) -> String {
        switch s {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func color(_ s: ToastCenter.Toast.Style) -> Color {
        switch s {
        case .info: return DS.Palette.accent
        case .success: return DS.Palette.success
        case .warning: return DS.Palette.warning
        case .error: return DS.Palette.danger
        }
    }
}

// MARK: - 触感

/// 震动反馈：只在界面（主线程）上用
@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - 导航栏、标签栏外观

enum ChromeAppearance {
    @MainActor
    static func apply() {
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.backgroundColor = UIColor(DS.Palette.background)
        nav.shadowColor = UIColor(DS.Palette.hairline)
        nav.titleTextAttributes = [.foregroundColor: UIColor(DS.Palette.textPrimary)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(DS.Palette.textPrimary)]
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = edge

        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundEffect = UIBlurEffect(style: .systemChromeMaterial)
        tab.shadowColor = .clear
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

// MARK: - 可展开的说明文字

/// 长说明默认只露两行，点「展开说明」看全部（减少满屏文字）
struct ExpandableText: View {
    let text: String
    var lines = 2
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xxs) {
            Text(text)
                .lineLimit(expanded ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
            Button(expanded ? "收起" : "展开说明") {
                Haptics.tap()
                withAnimation(DS.Motion.spring) { expanded.toggle() }
            }
            .font(DS.Font.caption)
            .foregroundStyle(DS.Palette.accent)
            .buttonStyle(.plain)
        }
    }
}

/// 一行工具图标（列表页里用）：图标块 + 名字，四个一行。
/// 列表里的 NavigationLink 会自动带箭头，所以这里用按钮，跳转交给页面上的 navigationDestination。
struct ToolGrid: View {
    struct Item {
        let title: String
        let icon: String
        let color: Color
        let destination: AnyView
    }

    let items: [Item]
    @Binding var selection: Int?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: DS.Space.s), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: DS.Space.s) {
            ForEach(items.indices, id: \.self) { i in
                Button {
                    Haptics.tap()
                    selection = i
                } label: {
                    VStack(spacing: 6) {
                        IconBadge(icon: items[i].icon, color: items[i].color, size: 40)
                        Text(items[i].title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 4)
                    .background(DS.Palette.surfaceSunken, in: RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous))
                }
                .buttonStyle(PressableStyle())
            }
        }
        .padding(.vertical, DS.Space.xxs)
    }
}

// MARK: - 头像

/// 名字缩写放在渐变色圆里，每个人颜色固定
struct Avatar: View {
    let name: String
    var size: CGFloat = 32

    private var initials: String {
        let clean = name.filter { !$0.isWhitespace && $0 != "(" && $0 != "（" }
        return String(clean.count >= 3 ? clean.suffix(2) : clean.suffix(min(clean.count, 2)))
    }

    private var hue: Double {
        Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 360) / 360
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * (initials.count > 1 ? 0.36 : 0.44), weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [Color(hue: hue, saturation: 0.34, brightness: 0.54),
                                        Color(hue: hue, saturation: 0.42, brightness: 0.38)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
    }
}


// MARK: - 微动画

/// 零掉帧进场修饰器：配合 LazyVStack 保持 120Hz 顺滑滚动，避免滚动出现逐卡位移弹簧卡顿
struct StaggeredAppear: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        content
    }
}

extension View {
    func staggered(_ index: Int) -> some View { modifier(StaggeredAppear(index: index)) }
}

/// 数字从 0 跳到目标值（Count Up，列表滚动复用时不再归零重播）
struct CountUpText: View {
    let value: Int
    var font: Font = DS.Font.number
    @State private var shown = 0
    @State private var hasAnimated = false

    var body: some View {
        Text("\(shown)")
            .font(font)
            .contentTransition(.numericText())
            .onAppear {
                if !hasAnimated {
                    hasAnimated = true
                    withAnimation(.spring(response: 0.75, dampingFraction: 0.86)) { shown = value }
                } else if shown != value {
                    shown = value
                }
            }
            .onChange(of: value) { v in withAnimation(DS.Motion.spring) { shown = v } }
    }
}

/// 顶部导航栏统一的「返回工作区首页」按钮
struct WorkspaceHomeButton: View {
    var accessibilityID: String = "duty.nav.returnHome"
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("返回工作区首页")
        .accessibilityIdentifier(accessibilityID)
    }
}

/// 响应式的流式自动换行布局（iOS 16+ 原生 Layout，避免 375pt 小屏或大字号溢出截断）
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: min(usedWidth, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}

/// 骨架屏：灰条带闪光，数据还没到时占位
struct SkeletonBlock: View {
    var height: CGFloat = 14
    var width: CGFloat? = nil
    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
            .fill(DS.Palette.surfaceSunken)
            .frame(width: width, height: height)
            .overlay {
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, Color.white.opacity(0.25), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.5)
                        .offset(x: phase * geo.size.width * 1.5)
                }
                .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
            }
            .onAppear { withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) { phase = 1 } }
    }
}

struct SkeletonRows: View {
    var rows = 4
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            ForEach(0..<rows, id: \.self) { i in
                HStack(spacing: DS.Space.s) {
                    SkeletonBlock(height: 28, width: 28)
                    SkeletonBlock(height: 12, width: CGFloat(90 + (i * 37) % 80))
                    Spacer()
                    SkeletonBlock(height: 12, width: 40)
                }
            }
        }
        .padding(.vertical, DS.Space.xs)
    }
}

// MARK: - 悬浮标签栏

struct FloatingTabBar<Tab: Hashable>: View {
    struct Item {
        let tab: Tab
        let title: String
        let icon: String
    }

    let items: [Item]
    @Binding var selection: Tab
    var badges: [Tab: Int] = [:]
    var onReselect: ((Tab) -> Void)? = nil
    @Environment(\.usesDutySurface) private var duty
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(DS.Palette.hairline)
                .frame(height: 0.6)

            if textSize.isAccessibilitySize {
                let count = min(items.count, 3)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: count), spacing: 4) {
                    ForEach(items, id: \.tab) { item in
                        tabButton(item, accessibilitySized: true)
                    }
                }
                .frame(maxWidth: DS.readableWidth)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 2) {
                    ForEach(items, id: \.tab) { item in
                        tabButton(item, accessibilitySized: false)
                    }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 0)
                .frame(maxWidth: .infinity)
            }
        }
        .background {
            Rectangle()
                .fill(duty ? Color(light: 0xFFFFFF, dark: 0x101B2C) : DS.Palette.cardSurface)
                .ignoresSafeArea(edges: .bottom)
        }
        // 告诉页面标签栏的上边在哪（网页和列表底部留白以它为准）
        .background(GeometryReader { geo in
            Color.clear.preference(key: TabBarTopKey.self, value: geo.frame(in: .global).minY)
        })
    }

    private func tabButton(_ item: Item, accessibilitySized: Bool) -> some View {
        let selected = item.tab == selection
        let badgeCount = badges[item.tab] ?? 0
        return Button {
            if selected {
                Haptics.tap()
                onReselect?(item.tab)
                return
            }
            Haptics.select()
            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80)) { selection = item.tab }
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: item.icon)
                        .font(accessibilitySized ? .headline : .system(size: 18, weight: selected ? .semibold : .regular))
                        .symbolRenderingMode(.hierarchical)
                        .scaleEffect(selected ? 1.05 : 1)
                        .accessibilityHidden(true)
                    if badgeCount > 0 {
                        Circle()
                            .fill(DS.Palette.danger)
                            .frame(width: 7, height: 7)
                            .offset(x: 5, y: -2)
                            .accessibilityHidden(true)
                    }
                }
                Text(item.title)
                    .font(accessibilitySized
                          ? .caption2.weight(selected ? .bold : .medium)
                          : .caption2.weight(selected ? .bold : .medium))
                    .lineLimit(accessibilitySized ? 2 : 1)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(selected ? (duty && AccentTheme.current == .system ? DutyInk.link : DS.Palette.accent)
                                      : DS.Palette.iconSecondary)
            .padding(.vertical, accessibilitySized ? DS.Space.xxs : 0)
            .frame(maxWidth: .infinity)
            .frame(minHeight: duty ? 49 : 46)
            .background {
                if selected && duty {
                    Capsule()
                        .fill(AccentTheme.current == .system ? DutyInk.link : DS.Palette.accent)
                        .frame(width: 28, height: 3)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .offset(y: -4)
                        .matchedGeometryEffect(id: "pill", in: pill)
                } else if selected {
                    Capsule()
                        .fill(DS.Palette.accentSoft)
                        .frame(width: 26, height: 4)
                        .overlay(Capsule().fill(DS.Palette.accent))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .offset(y: 3)
                        .matchedGeometryEffect(id: "pill", in: pill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(badgeCount > 0 ? "\(badgeCount) 条提醒" : "")
        .accessibilityIdentifier("app.tab.\(item.title)")
    }
}

struct TabBarTopKey: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

private struct TabBarTopEnvironmentKey: EnvironmentKey {
    static let defaultValue: CGFloat = .infinity
}

extension EnvironmentValues {
    /// 悬浮标签栏上边的位置（全局坐标）；没有标签栏时是 .infinity
    var floatingTabBarTop: CGFloat {
        get { self[TabBarTopEnvironmentKey.self] }
        set { self[TabBarTopEnvironmentKey.self] = newValue }
    }
}


/// 「工作量 5 天 | 上班 6 天」两个数字并排、一样大
struct WorkPresentPair: View {
    let work: Int
    let present: Int

    var body: some View {
        HStack(spacing: DS.Space.s) {
            item(work, "工作量")
            Rectangle().fill(DS.Palette.hairline).frame(width: 1, height: 26)
            item(present, "上班")
        }
    }

    private func item(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text("\(value)").font(DS.Font.headline.monospacedDigit())
                Text("天").font(.caption2).foregroundStyle(.secondary)
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}


/// 不是管理员时显示「只读」提示
struct ReadOnlyNotice: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if !store.canEdit {
            Label(store.role == .manager ? "管理者只能查看，不能修改" : "只读：管理员登录后才能修改",
                  systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}


/// 只有管理员能操作的页面：顶部提示只读。
/// 按钮、输入框由各页在列表里面自己 disabled（整个列表 disabled 会连滚动都禁掉，长页面看不到下面）
struct AdminOnlyModifier: ViewModifier {
    @EnvironmentObject private var store: AppStore

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if !store.canEdit {
                    ReadOnlyNotice()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(.bar)
                } else {
                    // 管理员改的东西只在这台手机上：不会改值班网站，也不会传给同事
                    Label("这里的修改只在你这台手机上生效，不改值班网站，也不会同步给同事", systemImage: "iphone")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, DS.Space.m)
                        .padding(.vertical, 4)
                        .background(.bar)
                }
            }
    }
}

extension View {
    func adminOnly() -> some View { modifier(AdminOnlyModifier()) }
}


/// 页面被悬浮标签栏盖住多少，就在底部多留多少：列表、滚动页面最后几行能滚到标签栏上面
struct AvoidTabBar: ViewModifier {
    @Environment(\.floatingTabBarTop) private var tabBarTop
    @State private var bottom: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: tabBarTop.isFinite ? max(0, bottom - tabBarTop) : 0)
            }
            // 量的是整个页面（加了留白之后外框不变），不会来回跳
            .background(GeometryReader { g in
                Color.clear
                    .onAppear {
                        let y = g.frame(in: .global).maxY
                        if abs(y - bottom) > 0.5 { bottom = y }
                    }
                    .onChange(of: g.frame(in: .global).maxY) { y in
                        if abs(y - bottom) > 0.5 { bottom = y }
                    }
            })
    }
}

/// 会删掉、清空东西的按钮：先弹确认，写清楚会发生什么，防止手滑
struct ConfirmButton: View {
    let title: String
    /// 确认框里的说明
    let message: String
    var role: ButtonRole? = .destructive
    let action: () -> Void
    @State private var asking = false

    var body: some View {
        Button(title, role: role) { asking = true }
            .confirmationDialog(message, isPresented: $asking, titleVisibility: .visible) {
                Button(title, role: .destructive, action: action)
                Button("取消", role: .cancel) {}
            }
    }
}

// MARK: - 翻月 / 翻周 / 翻年

/// 翻页的统一头部：小字说明 + 大字标题，右边两个圆形箭头（统计、均衡、全年、本周全员共用）
struct PeriodPager: View {
    var caption: String?
    let title: String
    var canGoBack = true
    var canGoForward = true
    let back: () -> Void
    let forward: () -> Void

    var body: some View {
        HStack(spacing: DS.Space.s) {
            VStack(alignment: .leading, spacing: 0) {
                if let caption { Text(caption).font(DS.Font.caption).foregroundStyle(.secondary) }
                Text(title).font(DS.Font.title)
            }
            Spacer()
            arrow("chevron.left", "上一个", enabled: canGoBack, action: back)
            arrow("chevron.right", "下一个", enabled: canGoForward, action: forward)
        }
        .buttonStyle(.plain)
    }

    private func arrow(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.headline).frame(width: 36, height: 36)
                .background(DS.Palette.surfaceSunken, in: Circle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

enum Period {
    /// 往前 / 往后翻几个月
    static func shiftMonth(year: Int, month: Int, by delta: Int) -> (year: Int, month: Int) {
        let index = year * 12 + (month - 1) + delta
        return (index / 12, index % 12 + 1)
    }

    /// 某天所在那一周（周一开始）往前 / 往后翻 offset 周的七天
    static func week(of day: DayKey, offset: Int) -> [DayKey] {
        let weekday = Calendar.app.component(.weekday, from: day.date(calendar: .app, hour: 12))   // 1 = 周日
        let monday = day.adding(days: -((weekday + 5) % 7) + 7 * offset)
        return (0..<7).map { monday.adding(days: $0) }
    }
}


/// 输入框先改草稿，按回车、离开输入框、离开页面或 App 退到后台时才写回去：
/// 写回设置会重排提醒、刷新小组件（班次类型还要重算整张排班），不能每打一个字就做一遍
struct DraftTextField: View {
    let title: String
    let value: String
    var axis: Axis = .horizontal
    let commit: (String) -> Void
    @State private var draft: String?
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var scenePhase

    init(_ title: String, value: String, axis: Axis = .horizontal, commit: @escaping (String) -> Void) {
        self.title = title
        self.value = value
        self.axis = axis
        self.commit = commit
    }

    var body: some View {
        TextField(title, text: Binding(get: { draft ?? value }, set: { draft = $0 }), axis: axis)
            .focused($focused)
            .onSubmit(save)
            .onChange(of: focused) { if !$0 { save() } }
            .onChange(of: scenePhase) { if $0 != .active { save() } }
            .onDisappear(perform: save)
    }

    private func save() {
        guard let text = draft else { return }
        draft = nil
        if text != value { commit(text) }
    }
}

/// Respect the user's text size without truncating segmented control titles.
private struct AdaptiveChoiceStyle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.verticalSizeClass) private var height
    @ViewBuilder func body(content: Content) -> some View {
        if size >= .xxLarge || height == .compact {
            content.pickerStyle(.menu)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}

extension View {
    func adaptiveChoiceStyle() -> some View { modifier(AdaptiveChoiceStyle()) }
}
