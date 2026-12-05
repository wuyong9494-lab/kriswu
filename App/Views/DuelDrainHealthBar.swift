import SwiftUI

/// Symmetric inward-slanted parallelogram matching Shadow Fight 4 HUD geometry.
struct DuelSlantedBarShape: Shape {
    let slant: CGFloat
    let mirrored: Bool

    func path(in rect: CGRect) -> Path {
        let s = min(slant, rect.width * 0.25)
        var p = Path()
        if mirrored {
            // Right bar: slants downward-left toward outer right edge (`/` left edge, `/` right edge)
            p.move(to: CGPoint(x: s, y: 0))
            p.addLine(to: CGPoint(x: rect.maxX, y: 0))
            p.addLine(to: CGPoint(x: rect.maxX - s, y: rect.maxY))
            p.addLine(to: CGPoint(x: 0, y: rect.maxY))
        } else {
            // Left bar: slants downward-right toward center timer (`\` left edge, `\` right edge)
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: rect.maxX - s, y: 0))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: s, y: rect.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// Shadow Fight style health bar: the live fill drops instantly on a hit while a
/// crimson/pale "damage drain" segment lingers briefly, then slides down to meet it.
/// Purely presentational — it reads the deterministic game health and never
/// feeds anything back into the simulation.
struct DuelDrainHealthBar: View {
    let health: Int
    let maximum: Int
    let mirrored: Bool
    let tint: Color
    var slanted: Bool = false

    @State private var lagged: Double = 1
    @State private var previousFraction: Double = 1
    @State private var flash: Double = 0
    @State private var drainToken = 0
    @State private var criticalPulse = false

    private var fraction: Double {
        guard maximum > 0 else { return 0 }
        return min(1, max(0, Double(health) / Double(maximum)))
    }

    private var sf4HealthColors: [Color] {
        if fraction <= 0.22 {
            // Critical low HP: urgent crimson-scarlet
            return [
                Color(red: 1.00, green: 0.42, blue: 0.34),
                Color(red: 0.88, green: 0.16, blue: 0.14),
                Color(red: 0.66, green: 0.10, blue: 0.10),
                Color(red: 0.44, green: 0.06, blue: 0.06),
            ]
        }
        if fraction <= 0.45 {
            // Wounded HP: warm SF4 amber-olive warning
            return [
                Color(red: 0.98, green: 0.86, blue: 0.36),
                Color(red: 0.84, green: 0.66, blue: 0.14),
                Color(red: 0.68, green: 0.48, blue: 0.08),
                Color(red: 0.48, green: 0.32, blue: 0.05),
            ]
        }
        // Classic SF4 Arena Emerald-Green metallic health core
        return [
            Color(red: 0.44, green: 0.94, blue: 0.56),
            Color(red: 0.18, green: 0.78, blue: 0.36),
            Color(red: 0.10, green: 0.58, blue: 0.25),
            Color(red: 0.06, green: 0.38, blue: 0.16),
        ]
    }

    var body: some View {
        let isCritical = fraction > 0 && fraction <= 0.22
        return GeometryReader { geo in
            let w = geo.size.width
            if slanted {
                let shape = DuelSlantedBarShape(slant: 8, mirrored: mirrored)
                ZStack(alignment: mirrored ? .trailing : .leading) {
                    // Deep recessed forged-iron trough
                    LinearGradient(
                        colors: [Color(red: 0.04, green: 0.05, blue: 0.07, opacity: 0.92),
                                 Color(red: 0.10, green: 0.11, blue: 0.14, opacity: 0.86)],
                        startPoint: .top, endPoint: .bottom
                    )
                    // Bright crimson-orange trailing damage drain
                    LinearGradient(
                        colors: [Color(red: 1.00, green: 0.36, blue: 0.22),
                                 Color(red: 0.78, green: 0.12, blue: 0.10)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(width: w * max(lagged, fraction))
                    // Classic SF4 Emerald-Green -> Amber -> Crimson health fill
                    LinearGradient(
                        colors: sf4HealthColors,
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(width: w * fraction)
                    // Specular top bevel + metallic bottom depth shadow
                    VStack(spacing: 0) {
                        Color.white.opacity(0.46).frame(height: 2.0)
                        Spacer(minLength: 0)
                        Color.black.opacity(0.36).frame(height: 2.0)
                    }
                    .frame(width: w * fraction)
                    // Subtle SF4 calibration notches every 10% across the health bar
                    HStack(spacing: 0) {
                        ForEach(1..<10, id: \.self) { idx in
                            Spacer(minLength: 0)
                            Rectangle()
                                .fill(Color.black.opacity(idx == 5 ? 0.34 : 0.18))
                                .frame(width: idx == 5 ? 1.2 : 0.7)
                        }
                        Spacer(minLength: 0)
                    }
                    // Crisp white impact hit flash
                    Color.white.opacity(flash)
                        .frame(width: w * fraction)
                }
                .clipShape(shape)
                .overlay(
                    ZStack {
                        shape.stroke(Color.black.opacity(0.88), lineWidth: 2.6)
                        shape.stroke(
                            isCritical
                                ? LinearGradient(
                                    colors: [Color(red: 1.0, green: 0.44, blue: 0.36, opacity: criticalPulse ? 1.0 : 0.55),
                                             Color(red: 0.86, green: 0.14, blue: 0.12, opacity: criticalPulse ? 0.95 : 0.45)],
                                    startPoint: .top, endPoint: .bottom
                                )
                                : LinearGradient(
                                    colors: [Color(red: 0.92, green: 0.90, blue: 0.80, opacity: 0.88),
                                             Color(red: 0.44, green: 0.42, blue: 0.36, opacity: 0.78)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                            lineWidth: isCritical ? 1.55 : 1.15
                        )
                    }
                )
                .shadow(color: isCritical ? Color(red: 1.0, green: 0.22, blue: 0.16, opacity: criticalPulse ? 0.88 : 0.34) : Color.black.opacity(0.75),
                        radius: isCritical ? 7.0 : 3.5, x: 0, y: isCritical ? 0 : 1.8)
            } else {
                ZStack(alignment: mirrored ? .trailing : .leading) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.black.opacity(0.62))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [Color(white: 0.98), Color(red: 1.0, green: 0.78, blue: 0.42)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: w * max(lagged, fraction))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.62)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: w * fraction)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white.opacity(flash))
                        .frame(width: w * fraction)
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(Color.white.opacity(0.45), lineWidth: 0.8)
                }
            }
        }
        .onAppear {
            lagged = fraction
            previousFraction = fraction
            if isCritical {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    criticalPulse = true
                }
            }
        }
        .onChange(of: isCritical) { nowCritical in
            if nowCritical {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    criticalPulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.18)) {
                    criticalPulse = false
                }
            }
        }
        .onChange(of: health) { _ in
            let target = fraction
            let drop = max(0, previousFraction - target)
            previousFraction = target
            if target > lagged {
                // Healing / round reset: snap the drain segment up with the fill.
                lagged = target
                return
            }
            // Differentiate chip (<1.5% HP) vs normal vs heavy (≥8% HP) hit flashes like SF4.
            flash = drop >= 0.08 ? 0.82 : (drop >= 0.015 ? 0.54 : 0.18)
            withAnimation(.easeOut(duration: drop >= 0.08 ? 0.22 : 0.16)) { flash = 0 }
            drainToken += 1
            let token = drainToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
                guard token == drainToken else { return }
                withAnimation(.easeInOut(duration: 0.45)) { lagged = fraction }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Bold slanted SF4 Shadow / Energy gauge flush beneath the health bar with electric ready pulse.
struct DuelSlantedMeterBar: View {
    let value: Int
    let maximum: Int
    let mirrored: Bool
    let fillColor: Color
    let readyGlow: Bool
    @State private var pulse = false

    private var fraction: Double {
        guard maximum > 0 else { return 0 }
        return min(1, max(0, Double(value) / Double(maximum)))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let shape = DuelSlantedBarShape(slant: 5, mirrored: mirrored)
            ZStack(alignment: mirrored ? .trailing : .leading) {
                Color(red: 0.03, green: 0.05, blue: 0.09, opacity: 0.90)
                LinearGradient(
                    colors: [
                        Color.white.opacity(readyGlow ? (pulse ? 0.88 : 0.58) : 0.34),
                        fillColor.opacity(1.0),
                        fillColor.opacity(0.76),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(width: w * fraction)
                VStack(spacing: 0) {
                    Color.white.opacity(readyGlow ? 0.55 : 0.25).frame(height: 1.2)
                    Spacer(minLength: 0)
                }
                .frame(width: w * fraction)
            }
            .clipShape(shape)
            .overlay(
                ZStack {
                    shape.stroke(Color.black.opacity(0.82), lineWidth: 1.8)
                    shape.stroke(readyGlow ? fillColor.opacity(pulse ? 1.0 : 0.72) : Color(red: 0.70, green: 0.76, blue: 0.84, opacity: 0.48),
                                 lineWidth: readyGlow ? 1.45 : 0.85)
                }
            )
            .shadow(color: readyGlow ? fillColor.opacity(pulse ? 0.95 : 0.55) : Color.black.opacity(0.60),
                    radius: readyGlow ? (pulse ? 7.5 : 4.0) : 1.5, x: 0, y: 1)
        }
        .onAppear {
            if readyGlow {
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
        .onChange(of: readyGlow) { ready in
            if ready {
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.16)) { pulse = false }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Sleek 3.5pt slanted Posture / Guard Integrity bar rendered below the health bar.
/// Shifts from forged platinum-silver to blazing amber/crimson when nearing Guard Break (<32%) and flashes on Guard Break!
struct DuelGuardIntegrityBar: View {
    let value: Int
    let maximum: Int
    let mirrored: Bool
    @State private var shatterFlash: Double = 0

    private var fraction: Double {
        guard maximum > 0 else { return 0 }
        return min(1, max(0, Double(value) / Double(maximum)))
    }

    private var barColor: Color {
        if fraction <= 0.30 {
            return Color(red: 1.00, green: 0.34, blue: 0.18)
        }
        if fraction <= 0.58 {
            return Color(red: 0.96, green: 0.76, blue: 0.28)
        }
        return Color(red: 0.84, green: 0.90, blue: 0.96)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let shape = DuelSlantedBarShape(slant: 3.5, mirrored: mirrored)
            let danger = fraction <= 0.32
            ZStack(alignment: mirrored ? .trailing : .leading) {
                Color(red: 0.03, green: 0.04, blue: 0.06, opacity: 0.84)
                LinearGradient(
                    colors: [Color.white.opacity(danger ? 0.72 : 0.55), barColor, barColor.opacity(0.78)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(width: w * fraction)
                Color(red: 1.0, green: 0.28, blue: 0.18).opacity(shatterFlash)
            }
            .clipShape(shape)
            .overlay(shape.stroke(danger || shatterFlash > 0.05 ? Color(red: 1.0, green: 0.34, blue: 0.20, opacity: 0.95) : Color.black.opacity(0.72), lineWidth: danger ? 1.2 : 0.9))
            .shadow(color: danger || shatterFlash > 0.05 ? Color(red: 1.0, green: 0.30, blue: 0.16, opacity: 0.90) : .clear, radius: 4.5, x: 0, y: 0)
        }
        .onChange(of: value) { newValue in
            if newValue <= 0 {
                shatterFlash = 0.95
                withAnimation(.easeOut(duration: 0.42)) { shatterFlash = 0 }
            }
        }
        .accessibilityHidden(true)
    }
}


