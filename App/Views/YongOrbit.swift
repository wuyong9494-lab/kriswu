import SwiftUI

/// Static geometry. Use a single, non-interactive canvas even on the live clock.
struct YongOrbit: View {
    var tint: Color
    var phase: Double = 0.68
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0, !reduceTransparency else { return }
            let width = size.width
            let height = size.height
            let a = CGPoint(x: -0.1 * width, y: 0.96 * height)
            let b = CGPoint(x: 1.12 * width, y: 0.15 * height)
            let c = CGPoint(x: 0.72 * width, y: 0.91 * height)
            for inset in [0.0, 0.065, 0.13] {
                var arc = Path()
                arc.move(to: a)
                arc.addQuadCurve(to: CGPoint(x: b.x, y: b.y + height * inset),
                                 control: CGPoint(x: c.x, y: c.y + height * inset))
                context.stroke(arc, with: .color(tint.opacity(inset == 0 ? 0.42 : 0.16)), lineWidth: 1)
            }
            let t = CGFloat(0.14 + 0.74 * min(1, max(0, phase)))
            let u = 1 - t
            let x = u * u * a.x + 2 * u * t * c.x + t * t * b.x
            let y = u * u * a.y + 2 * u * t * c.y + t * t * b.y
            let dot = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: dot.insetBy(dx: -6, dy: -6)), with: .color(tint.opacity(0.13)))
            context.fill(Path(ellipseIn: dot), with: .color(tint))
        }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}
