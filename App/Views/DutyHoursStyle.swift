import SwiftUI
import UIKit

/// Scoped to the department's timesheets. Resolve in the presenting window
/// so changing appearance doesn't recreate a sheet or reset its draft.
enum HoursInk {
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let paper = pair(0xfbfcff, 0x0e172a)
    static let sky = pair(0xe8f3ff, 0x131e35)
    static let middle = pair(0xe6edff, 0x23355e)
    static let accent = pair(0x304fbf, 0xb4c5ff)
    static let action = pair(0x3056c9, 0xc3d0ff)
    static let onAction = pair(0xffffff, 0x101e49)
    static let text = pair(0x13182d, 0xf3f5ff)
    static let muted = pair(0x59637d, 0xaebbd6)
    static let soft = pair(0xe9eeff, 0x243257)
    static let warning = pair(0xa5530a, 0xffc585)
    static let success = pair(0x06755f, 0x8ce5c9)
    static let wash = pair(0xf2f5fc, 0x18213a)
    static let bar = pair(0xfafcff, 0x18223f)
}

struct HoursPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(HoursInk.onAction)
            .background(HoursInk.action, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(!enabled ? 0.52 : configuration.isPressed ? 0.76 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    /// Always reserve the entire dock, including when the keyboard appears.
    func hoursDock() -> some View {
        padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
            .background(HoursInk.paper)
            .overlay(alignment: .top) { Divider().allowsHitTesting(false) }
    }

    func hoursRow(_ horizontal: CGFloat = 20, vertical: CGFloat = 0) -> some View {
        listRowInsets(EdgeInsets(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// The horizon is a static progress gauge. Draw only when the data or the
/// effective appearance changes. Never run a timer or generate random frames.
struct HoursOrbit: View {
    var progress: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let dark = scheme == .dark
        let fraction = CGFloat(min(max(progress, 0), 1))
        Canvas { context, size in
            let w = size.width
            let h = size.height
            guard w > 0, h > 0 else { return }
            let canvas = Path(CGRect(origin: .zero, size: size))
            let end = CGPoint(x: w * 0.33, y: h)
            let midpoint = CGPoint(x: w * 0.64, y: h * 0.88)
            let base = Gradient(colors: [HoursInk.sky, HoursInk.middle, HoursInk.paper])
            context.fill(canvas, with: .linearGradient(base, startPoint: .zero, endPoint: end))
            let glow = Color.indigo.opacity(opaque ? 0 : (dark ? 0.32 : 0.08))
            context.fill(canvas, with: .radialGradient(Gradient(colors: [glow, .clear]),
                         center: midpoint, startRadius: 0, endRadius: max(w * 0.56, h * 0.5)))
            for i in 1...36 {
                let x = w * CGFloat((i * 139) % 337) / 337
                let y = h * CGFloat((i * i * 7) % 131) / 170
                let size: CGFloat = i.isMultiple(of: 7) ? 2 : 1
                let dot = Path(ellipseIn: CGRect(x: x, y: y, width: size, height: size))
                context.fill(dot, with: .color((dark ? Color.white : Color.indigo).opacity(dark ? 0.31 : 0.12)))
            }

            let rise = min(h * 0.17, 48)
            func point(_ t: CGFloat) -> CGPoint {
                CGPoint(x: w * t, y: h - 6 - 4 * rise * t * (1 - t))
            }
            func orbit(_ limit: CGFloat) -> Path {
                var path = Path()
                path.move(to: point(0))
                path.addQuadCurve(to: point(limit),
                    control: CGPoint(x: w * limit / 2, y: h - 6 - 2 * rise * limit))
                return path
            }
            var horizon = orbit(1)
            horizon.addLine(to: CGPoint(x: w, y: h))
            horizon.addLine(to: CGPoint(x: 0, y: h))
            horizon.closeSubpath()
            context.fill(horizon, with: .color(HoursInk.paper))
            context.stroke(orbit(1), with: .color(HoursInk.accent.opacity(0.24)), lineWidth: 1)
            let stop = 0.045 + 0.91 * fraction
            if fraction > 0 {
                let rim = Gradient(colors: [.indigo, .blue, HoursInk.accent])
                context.stroke(orbit(stop), with: .linearGradient(rim, startPoint: point(0),
                               endPoint: point(stop)), lineWidth: 1.7)
            }
            let sun = point(stop)
            let gold = Color(red: 1, green: 0.67, blue: 0.27)
            if !opaque {
                let light = Gradient(colors: [gold.opacity(0.95), gold.opacity(0.3), .clear])
                context.fill(canvas, with: .radialGradient(light, center: sun, startRadius: 1, endRadius: 22))
            }
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 4, y: sun.y - 4, width: 8, height: 8)),
                         with: .color(dark ? .white : gold))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct HoursRing: View {
    let sent: Int
    let total: Int
    var compact = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let ratio = total > 0 ? min(Double(sent) / Double(total), 1) : 0
        let diameter: CGFloat = compact ? 58 : 114
        ZStack {
            Circle().stroke(HoursInk.accent.opacity(0.14), lineWidth: compact ? 5 : 9)
            Circle().trim(from: 0, to: CGFloat(ratio))
                .stroke(AngularGradient(colors: [.blue, .indigo, HoursInk.accent], center: .center),
                        style: StrokeStyle(lineWidth: compact ? 5 : 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if compact {
                Text(ratio, format: .percent.precision(.fractionLength(0)))
                    .font(.caption.bold()).minimumScaleFactor(0.7).padding(5)
            } else {
                VStack(spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(String(sent)).font(.title.bold())
                        Text("/ \(total)").font(.subheadline).foregroundStyle(HoursInk.muted)
                    }.monospacedDigit()
                    Text("人已交").font(.caption).foregroundStyle(HoursInk.muted)
                }
                .lineLimit(1).minimumScaleFactor(0.62).padding(10)
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("已交 \(sent) 人，共 \(total) 人")
    }
}

struct HoursAvatar: View {
    let name: String
    var body: some View {
        let seed = Int(name.unicodeScalars.first?.value ?? 0)
        let colors = [HoursInk.accent, HoursInk.success, HoursInk.warning]
        let color = colors[seed % colors.count]
        Text(String(name.prefix(1))).font(.headline).foregroundStyle(color)
            .frame(width: 42, height: 42).background(color.opacity(0.13), in: Circle())
            .accessibilityHidden(true)
    }
}

struct HoursNotice: View {
    let text: String
    var icon = "info.circle"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(HoursInk.accent).accessibilityHidden(true)
            Text(text)
        }
            .font(.footnote).foregroundStyle(HoursInk.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).background(HoursInk.wash, in: RoundedRectangle(cornerRadius: 16))
    }
}
