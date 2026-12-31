import SwiftUI

private enum DutySurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var usesDutySurface: Bool {
        get { self[DutySurfaceKey.self] }
        set { self[DutySurfaceKey.self] = newValue }
    }
}

struct DutySky: View {
    var body: some View {
        LinearGradient(colors: [Color(light: 0xE2ECFC, dark: 0x11213D),
                                Color(light: 0xF2F6FB, dark: 0x0A1427),
                                Color(light: 0xEDF1F7, dark: 0x080F1E)],
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                RadialGradient(colors: [Color(light: 0xEDFAFF, dark: 0x203A59).opacity(0.68), .clear],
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
    case globe, plan, questions, handover

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .globe: DutyGlobeView()
        case .plan: DutyPlannerView()
        case .questions: DutyPlannerView(start: .questions)
        case .handover: DutyPlannerView(start: .handover)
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
            NavigationLink(value: DutyMissionRoute.globe) {
                entry("三维地球", "globe.asia.australia.fill")
            }.accessibilityIdentifier("today.mission.globe")
            NavigationLink(value: DutyMissionRoute.plan) {
                entry("值班推演", "calendar.badge.clock")
            }.accessibilityIdentifier("today.mission.plan")
            if store.role == .manager {
                NavigationLink(value: DutyMissionRoute.questions) {
                    entry("问班表", "magnifyingglass")
                }.accessibilityIdentifier("today.mission.questions")
            } else {
                NavigationLink(value: DutyMissionRoute.handover) {
                    entry("交接稿", "doc.text")
                }.accessibilityIdentifier("today.mission.handover")
            }
        }
        .padding(4)
        .background(Color(light: 0xFFFFFF, dark: 0x17253B), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
            .strokeBorder(DS.Palette.hairline, lineWidth: 0.5).allowsHitTesting(false))
        .buttonStyle(PressableStyle())
    }

    private func entry(_ title: String, _ icon: String) -> some View {
        let content = typeSize >= .xxLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 5))
        return content {
            Image(systemName: icon).font(.title3.weight(.medium)).symbolRenderingMode(.hierarchical).foregroundStyle(Color(light: 0x2454A7, dark: 0x96C8FF))
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if typeSize >= .xxLarge {
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, typeSize >= .xxLarge ? 14 : 2)
        .frame(maxWidth: .infinity, minHeight: typeSize >= .xxLarge ? 48 : 60)
        .contentShape(Rectangle())
    }
}
