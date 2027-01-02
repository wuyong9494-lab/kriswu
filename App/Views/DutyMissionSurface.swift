import SwiftUI

private enum DutySurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

private enum DutyDateSelectionKey: EnvironmentKey {
    static let defaultValue: Binding<DayKey>? = nil
}

extension EnvironmentValues {
    var dutyDateSelection: Binding<DayKey>? {
        get { self[DutyDateSelectionKey.self] }
        set { self[DutyDateSelectionKey.self] = newValue }
    }

    var usesDutySurface: Bool {
        get { self[DutySurfaceKey.self] }
        set { self[DutySurfaceKey.self] = newValue }
    }
}

/// Duty-only surfaces. Do not change the palette of other workspaces.
enum DutyInk {
    static let panel = Color(light: 0xFFFFFF, dark: 0x161F30)
    static let outline = Color(light: 0xD6E0ED, dark: 0x303E55)
    static let link = Color(light: 0x2054A3, dark: 0xA6C8FF)
    static let verified = Color(light: 0x09654F, dark: 0x7CE6D2)
    static let review = Color(light: 0x89500E, dark: 0xF4C38B)
    static let critical = Color(light: 0xAB252B, dark: 0xFFA098)
}

/// Static artwork sized to the card, with no animation or location dependencies.
struct DutyLimb: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = min(308, size.height)
            guard w > 0, h > 0 else { return }
            let r = max(134, min(420, w * 0.83))
            let c = CGPoint(x: w * 0.99 + 0.27 * r, y: h * 0.44 + 0.96 * r)
            let cyan = Color(red: 0.57, green: 0.86, blue: 1)
            for i in 0..<42 {
                let p = CGPoint(x: w * CGFloat((i * 89 + 23) % 107) / 107, y: h * CGFloat((i * i * 19 + 7) % 109) / 109)
                context.fill(Path(ellipseIn: CGRect(origin: p, size: CGSize(width: 1.2, height: 1.2))),
                             with: .color(.white.opacity(i % 4 == 1 ? 0.6 : 0.28)))
            }
            func rim(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            }
            let disc = rim(r)
            context.fill(rim(r + 22), with: .radialGradient(
                Gradient(colors: [cyan.opacity(0.54), .clear]), center: c, startRadius: r, endRadius: r + 22))
            let atmosphere = Gradient(stops: [
                .init(color: Color(red: 0.065, green: 0.13, blue: 0.27), location: 0),
                .init(color: Color(red: 0.13, green: 0.28, blue: 0.54), location: 0.84),
                .init(color: Color(red: 0.22, green: 0.48, blue: 0.85), location: 0.97),
                .init(color: cyan, location: 1)
            ])
            context.fill(disc, with: .radialGradient(atmosphere, center: c, startRadius: 0, endRadius: r))
            context.stroke(disc, with: .color(.white.opacity(0.78)), lineWidth: 1)
            let orbit = r * 1.16
            context.stroke(rim(orbit), with: .color(cyan.opacity(0.55)), lineWidth: 0.85)
            let dot = CGPoint(x: c.x - orbit * 0.58, y: c.y - orbit * 0.814616)
            let halo = CGRect(x: dot.x - 24, y: dot.y - 24, width: 48, height: 48)
            context.fill(Path(ellipseIn: halo), with: .radialGradient(Gradient(colors: [cyan, .clear]), center: dot, startRadius: 1, endRadius: 24))
            context.stroke(Path(ellipseIn: halo.insetBy(dx: 16, dy: 16)), with: .color(.white.opacity(0.6)), lineWidth: 0.9)
            context.fill(Path(ellipseIn: halo.insetBy(dx: 20, dy: 20)), with: .color(.white))
        }
        .mask(LinearGradient(colors: [.clear, .black.opacity(0.25), .black], startPoint: .leading, endPoint: .trailing))
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.11, blue: 0.24).opacity(0.9)],
                           startPoint: .top, endPoint: .bottom).frame(height: 104)
        }
        .accessibilityHidden(true)
    }
}

struct DutySky: View {
    var body: some View {
        LinearGradient(colors: [Color(light: 0xE2ECFC, dark: 0x0E192D),
                                Color(light: 0xF2F6FB, dark: 0x0B1323),
                                Color(light: 0xEDF1F7, dark: 0x080F1E)],
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [Color(light: 0xEDFAFF, dark: 0x1B2D46).opacity(0.68), .clear],
                               center: .topTrailing, startRadius: 0, endRadius: 380)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A decorative wireframe. Only the interactive globe renders mission coordinates.
/// Draw at layout time, without a display link or a live SceneKit scene on Home.
struct DutyHorizon: View {
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width * 0.37, size.height * 0.82)
            guard radius > 0 else { return }
            let center = CGPoint(x: size.width * 0.86, y: size.height * 0.84)
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius*2, height: radius*2)
            let disc = Path(ellipseIn: rect)
            let ice = Color(red: 0.51, green: 0.87, blue: 1)
            let deep = Color(red: 0.05, green: 0.14, blue: 0.32)
            for i in 0..<36 {
                let x = size.width * CGFloat((i*47+23)%97) / 97
                let y = size.height * CGFloat((i*i*17+4)%89) / 89
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)),
                             with: .color(.white.opacity(i.isMultiple(of: 5) ? 0.7 : 0.25)))
            }
            context.fill(disc, with: .radialGradient(
                Gradient(colors: [deep, .blue.opacity(0.26), ice.opacity(0.75)]),
                center: CGPoint(x: center.x - radius*0.08, y: center.y + radius*0.12),
                startRadius: radius*0.34, endRadius: radius*1.14))
            var globe = context
            globe.translateBy(x: center.x, y: center.y)
            globe.rotate(by: .degrees(-24))
            for n in 1...6 {
                let w = radius * CGFloat(n) / 6
                let ring = CGRect(x: -w, y: -radius, width: 2*w, height: 2*radius)
                globe.stroke(Path(ellipseIn: ring), with: .color(ice.opacity(0.22)), lineWidth: 0.6)
            }
            for n in -5...5 {
                let y = radius * CGFloat(n) / 6
                let half = sqrt(max(0, radius*radius - y*y))
                var line = Path()
                line.move(to: CGPoint(x: -half, y: y))
                line.addQuadCurve(to: CGPoint(x: half, y: y), control: CGPoint(x: 0, y: y+half*0.32))
                globe.stroke(line, with: .color(ice.opacity(0.35)), lineWidth: 0.5)
            }
            context.stroke(disc, with: .color(ice.opacity(0.8)), lineWidth: 1)
            let dot = CGPoint(x: center.x - radius*0.81, y: center.y - radius*0.46)
            var arc = Path()
            arc.move(to: CGPoint(x: 0, y: size.height*1.4))
            arc.addQuadCurve(to: dot, control: CGPoint(x: dot.x*0.5, y: dot.y+radius*0.17))
            arc.addQuadCurve(to: CGPoint(x: size.width*1.1, y: dot.y*1.38),
                             control: CGPoint(x: center.x, y: dot.y-radius*0.26))
            context.stroke(arc, with: .color(.white.opacity(0.66)), lineWidth: 1.15)
            let halo = CGRect(x: dot.x-18, y: dot.y-18, width: 36, height: 36)
            context.fill(Path(ellipseIn: halo), with: .radialGradient(
                Gradient(colors: [.orange.opacity(0.95), .clear]), center: dot, startRadius: 1, endRadius: 18))
            context.fill(Path(ellipseIn: halo.insetBy(dx: 14, dy: 14)), with: .color(.white))
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}

enum DutyMissionRoute: Hashable {
    case questions

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .questions: DutyPlannerView(start: .questions)
        }
    }
}

@MainActor
struct DutyMissionLinks: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 1))
        layout {
            DutyGlobeLauncher {
                entry("三维地球", "globe.asia.australia.fill")
            }.accessibilityIdentifier("today.mission.globe")
            if typeSize < .xxLarge { Divider().frame(height: 22) }
            DutyGlobeLauncher(startImaging:true) {
                entry("成像分析", "viewfinder")
            }.accessibilityIdentifier("today.mission.imaging")
            if store.role == .manager {
                if typeSize < .xxLarge { Divider().frame(height: 22) }
                NavigationLink(value: DutyMissionRoute.questions) {
                    entry("问班表", "magnifyingglass")
                }.accessibilityIdentifier("today.mission.questions")
            }
        }
        .padding(4)
        .background(DutyInk.panel, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
            .strokeBorder(DS.Palette.hairline, lineWidth: 0.5).allowsHitTesting(false))
        .buttonStyle(PressableStyle())
    }

    private func entry(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 6) {
            if icon == "globe.asia.australia.fill" {
                Text("🛰️").font(.title3).accessibilityHidden(true)
            } else {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(Color(light: 0x2454A7, dark: 0x96C8FF))
                    .accessibilityHidden(true)
            }
            Text(title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if typeSize >= .xxLarge {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
}
