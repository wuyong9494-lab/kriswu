import CoreImage
import UIKit

/// Render locally. The only copy of the address in the image is the QR code.
/// This is one image activity item, never a second item attached to a text share.
@MainActor
enum DutyHoursInvitationCard {
    static func render(_ task: DutyHoursCollection, address: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(address.utf8), forKey: "inputMessage")
        filter.setValue("Q", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage,
              let qr = CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: output.extent)
        else { return nil }

        // Keep every module on whole pixels and leave a white quiet zone on all sides.
        let scale = 520 / qr.width
        guard scale >= 4 else { return nil }
        let side = CGFloat(qr.width * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let size = CGSize(width: 1080, height: 1350)
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let ctx = renderer.cgContext
            let accent = color(0x4052d9), ink = color(0x141932)
            let starlight = color(0xc6d6ff)
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: [color(0x101b40).cgColor, color(0x464ed4).cgColor] as CFArray,
                                      locations: nil)!
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 995, y: 660),
                                   options: [.drawsAfterEndLocation])
            drawOrbit(ctx, starlight: starlight)
            label("部门工作台", at: 68, y: 62, width: 470, size: 42, color: starlight, weight: .medium)
            label("工时填报", at: 64, y: 150, width: 660, size: 136, color: .white, weight: .bold)
            label(task.invitationPeriod, at: 72, y: 339, width: 765, size: 58, color: .white, weight: .medium)

            UIColor.white.setFill()
            UIBezierPath(roundedRect: CGRect(x: 44, y: 470, width: 992, height: 836), cornerRadius: 46).fill()
            label(task.invitationDeadline + " 截止", at: 76, y: 510, width: 928, size: 55,
                  color: ink, weight: .semibold, centered: true)
            ctx.interpolationQuality = .none
            UIImage(cgImage: qr).draw(in: CGRect(x: floor(540 - side / 2), y: floor(866 - side / 2),
                                                width: side, height: side))
            label("长按识别二维码填报", at: 70, y: 1150, width: 940, size: 50,
                  color: accent, weight: .semibold, centered: true)
            label("北京时间   ·   仅限部门内部使用", at: 70, y: 1228, width: 940, size: 32,
                  color: color(0x59637d), weight: .regular, centered: true)
        }
    }

    private static func label(_ value: String, at x: CGFloat, y: CGFloat, width: CGFloat,
                              size: CGFloat, color: UIColor, weight: UIFont.Weight, centered: Bool = false) {
        let text = value as NSString
        let measure: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: weight)]
        let fitted = size * min(1, width / max(1, text.size(withAttributes: measure).width))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fitted, weight: weight), .foregroundColor: color
        ]
        let offset = centered ? (width - text.size(withAttributes: attributes).width) / 2 : 0
        text.draw(at: CGPoint(x: x + offset, y: y), withAttributes: attributes)
    }

    private static func color(_ rgb: Int) -> UIColor {
        UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private static func drawOrbit(_ ctx: CGContext, starlight: UIColor) {
        ctx.saveGState()
        ctx.translateBy(x: 960, y: 400)
        ctx.rotate(by: -.pi / 3)
        for (i, radius) in [CGFloat(515), 444, 376].enumerated() {
            let h = radius * 0.46
            ctx.setStrokeColor(starlight.withAlphaComponent(i == 1 ? 0.6 : 0.23).cgColor)
            ctx.setLineWidth(i == 1 ? 3 : 2)
            ctx.strokeEllipse(in: CGRect(x: -radius, y: -h, width: 2 * radius, height: 2 * h))
        }
        ctx.restoreGState()
        let gold = color(0xffce69)
        ctx.setFillColor(gold.cgColor)
        ctx.fillEllipse(in: CGRect(x: 850, y: 103, width: 115, height: 115))
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: 737, y: 296, width: 20, height: 20))
        ctx.setFillColor(starlight.cgColor)
        ctx.fillEllipse(in: CGRect(x: 660, y: 83, width: 11, height: 11))
    }
}
