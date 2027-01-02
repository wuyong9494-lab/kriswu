import UIKit

/// The same orbital marker, accent and display name in all projections.
/// Render the emoji once per colour, independently of SF Symbols versions.
@MainActor
enum DutyOrbitGlyph {
    private static let palette: [UIColor] = [
        UIColor(red: 0.22, green: 0.85, blue: 1, alpha: 1),
        .init(red: 0.26, green: 0.94, blue: 1, alpha: 1),
        .init(red: 0.95, green: 0.62, blue: 1, alpha: 1),
        .init(red: 0.41, green: 1, blue: 0.70, alpha: 1),
        .init(red: 1, green: 0.53, blue: 0.49, alpha: 1),
        .init(red: 0.53, green: 0.74, blue: 1, alpha: 1),
        .init(red: 0.75, green: 0.95, blue: 0.37, alpha: 1),
        .init(red: 1, green: 0.69, blue: 0.85, alpha: 1)
    ]
    private static let ink = UIColor(red: 0.025, green: 0.07, blue: 0.16, alpha: 0.96)
    private static var icons: [Int: UIImage] = [:]

    static func color(_ index: Int) -> UIColor { palette[index] }

    static func title(_ name: String) -> String {
        guard name.count > 18 else { return name }
        let short = name.replacingOccurrences(of: "JILIN-1 ", with: "JL1 ")
        return short.count > 20 ? String(short.prefix(10)) + "…" + String(short.suffix(8)) : short
    }

    static func icon(_ palette: Int) -> UIImage {
        if let image = icons[palette] { return image }
        let focused = palette == 0
        let edge: CGFloat = focused ? 38 : 29
        let size = CGSize(width: edge, height: edge)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let accent = color(palette)
            let ring = UIBezierPath(ovalIn: CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5))
            ink.setFill()
            ring.fill()
            ring.lineWidth = focused ? 2.6 : 1.5
            accent.setStroke()
            ring.stroke()
            let glyph = "🛰️" as NSString
            let font = UIFont.systemFont(ofSize: focused ? 23 : 17)
            let styles: [NSAttributedString.Key: Any] = [.font: font]
            let bounds = glyph.size(withAttributes: styles)
            glyph.draw(at: .init(x: (edge - bounds.width) * 0.5, y: (edge - bounds.height) * 0.5), withAttributes: styles)
        }
        icons[palette] = image
        return image
    }

    /// Heading of the projected ground track, distinct from spacecraft attitude.
    static func drawHeading(from point: CGPoint, toward next: CGPoint?, palette: Int) {
        guard let next else { return }
        let dx = next.x - point.x, dy = next.y - point.y
        let d = hypot(dx, dy)
        guard d.isFinite, d > 0.001 else { return }
        let r = icon(palette).size.width * 0.5
        let ux = dx / d, uy = dy / d
        func vertex(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
            CGPoint(x: point.x + along * ux - across * uy, y: point.y + along * uy + across * ux)
        }
        let arrow = UIBezierPath()
        arrow.move(to: vertex(r + 6, 0))
        arrow.addLine(to: vertex(r, -4))
        arrow.addLine(to: vertex(r, 4))
        arrow.close()
        ink.setStroke()
        arrow.lineWidth = 1.5
        arrow.stroke()
        color(palette).setFill()
        arrow.fill()
    }

    struct Mark {
        let vehicle: DutyGlobeFrame.Vehicle
        let point: CGPoint
        let next: CGPoint?
        var neighbours = [String]()
    }

    /// Returns the hit targets actually drawn. Drop colliding names before icons.
    static func draw(_ marks: [Mark], in bounds: CGRect, labels: Bool, excluding reserved: [CGRect] = []) -> [Mark] {
        var display = [Mark]()
        var occupied = [CGRect]()
        var clusters = [Int: Int]()
        let separation: CGFloat = marks.count > 12 ? 39 : 32
        for mark in marks.sorted(by: { $0.vehicle.palette == 0 && $1.vehicle.palette != 0 }) {
            let p = mark.point
            guard bounds.contains(p) else { continue }
            if let other = display.firstIndex(where: { hypot($0.point.x - p.x, $0.point.y - p.y) < separation }) {
                display[other].neighbours.append(mark.vehicle.id)
                clusters[other, default: 0] += 1
                continue
            }
            let image = icon(mark.vehicle.palette)
            let origin = CGPoint(x: p.x - image.size.width / 2, y: p.y - image.size.height / 2)
            image.draw(at: origin,blendMode:.normal,alpha:mark.vehicle.palette == 0 ? 1 : 0.87)
            drawHeading(from: p, toward: mark.next, palette: mark.vehicle.palette)
            occupied.append(CGRect(origin: origin, size: image.size).insetBy(dx: -4, dy: -4))
            display.append(mark)
        }
        // Keep the primary satellite selectable while making it clear when
        // several vehicles project onto the same few screen pixels.
        for (index, count) in clusters {
            let mark = display[index]
            let text = "+\(count)" as NSString
            let style: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold),
                .foregroundColor: ink
            ]
            let size = text.size(withAttributes: style)
            let badge = CGRect(x: mark.point.x + 6, y: mark.point.y - 24, width: size.width + 7, height: 15)
            guard bounds.contains(badge) else { continue }
            color(mark.vehicle.palette).setFill()
            UIBezierPath(roundedRect: badge, cornerRadius: 7.5).fill()
            text.draw(at: CGPoint(x: badge.midX - size.width/2, y: badge.midY - size.height/2), withAttributes: style)
            occupied.append(badge)
        }
        guard labels else { return display }
        occupied += reserved
        let area = max(1,bounds.width * bounds.height)
        let limit = max(1, Int(area / (display.count > 10 ? 64_000 : 26_000)))
        var used = 0
        for mark in display {
            guard used < limit else { break }
            let name = title(mark.vehicle.id) as NSString
            let primary = mark.vehicle.palette == 0
            let style: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: primary ? 12 : 11, weight: .semibold),
                .foregroundColor: primary ? color(0) : UIColor.white
            ]
            let size = name.size(withAttributes: style)
            let x = mark.point.x - size.width * 0.5
            let gap = icon(mark.vehicle.palette).size.height * 0.5 + 9
            for y in [mark.point.y + gap, mark.point.y - gap - size.height] {
                let box = CGRect(origin: CGPoint(x: x, y: y), size: size).insetBy(dx: -5, dy: -2).integral
                guard bounds.contains(box), !occupied.contains(where: { $0.intersects(box) }) else { continue }
                ink.withAlphaComponent(0.87).setFill()
                UIBezierPath(roundedRect: box, cornerRadius: 5).fill()
                name.draw(at: CGPoint(x: x, y: y), withAttributes: style)
                used += 1
                occupied.append(box.insetBy(dx: -3, dy: -2))
                break
            }
        }
        return display
    }
}
