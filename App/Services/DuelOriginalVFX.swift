import SceneKit
import UIKit
import simd

/// High-resolution procedural CoreGraphics VFX textures & Metal-translated SceneKit shaders.
/// 100% original procedural art: zero third-party SF3 assets, zero blocky clipart sprites,
/// and zero solid plastic torus geometry.
@MainActor
enum DuelProceduralVFXAssets {
    private static var cache: [String: UIImage] = [:]

    static var razorRibbon: UIImage { cached("razorRibbon") { bundledVFXImage("vfx_slash_blade") ?? makeRazorRibbon() } }
    static var slashCrescent: UIImage { cached("slashCrescent") { makeSlashCrescent() } }
    static var slashStreak: UIImage { cached("slashStreak") { makeSlashStreak() } }
    static var impactCross: UIImage { cached("impactCross") { bundledVFXImage("vfx_hit_flare") ?? makeImpactCross() } }
    static var shockRipple: UIImage { cached("shockRipple") { bundledVFXImage("vfx_shockwave_ring") ?? makeShockRipple() } }
    static var crusaderSigil: UIImage { cached("crusaderSigil") { makeCrusaderSigil() } }
    static var shogunSeal: UIImage { cached("shogunSeal") { makeShogunSeal() } }
    static var sparkNeedle: UIImage { cached("sparkNeedle") { bundledVFXImage("vfx_spark_streak") ?? makeSparkNeedle() } }
    static var smokeWisp: UIImage { cached("smokeWisp") { bundledVFXImage("vfx_shadow_smoke") ?? makeSmokeWisp() } }
    static var lightningArc: UIImage { cached("lightningArc") { makeLightningArc() } }
    static var energyBeam: UIImage { cached("energyBeam") { makeEnergyBeam() } }
    static var dojoStone: UIImage { cached("dojoStone") { makeDojoStone() } }
    static var weatheredStone: UIImage { cached("weatheredStone") { makeWeatheredStone() } }
    static var foliageCard: UIImage { cached("foliageCard") { makeFoliageCard() } }
    static var sanctuaryBackdrop: UIImage { cached("sanctuaryBackdrop") { makeSanctuaryBackdrop() } }

    private static var prewarmTask: Task<Void, Never>?

    static var isPrepared: Bool { cache.count >= 16 }

    static func prepare() {
        _ = razorRibbon; _ = slashCrescent; _ = slashStreak; _ = impactCross; _ = shockRipple
        _ = crusaderSigil; _ = shogunSeal; _ = sparkNeedle; _ = smokeWisp; _ = dustCloud
        _ = lightningArc; _ = energyBeam; _ = dojoStone
        _ = weatheredStone; _ = foliageCard; _ = sanctuaryBackdrop
    }

    static func startPrewarm() {
        guard cache.count < 16, prewarmTask == nil else { return }
        Task {
            await prepareAsync()
        }
    }

    /// Generates all 16 procedural CoreGraphics VFX & environment textures on a background thread once,
    /// then installs them into the MainActor cache so combat & lobby frames never stall.
    static func prepareAsync() async {
        guard cache.count < 16 else { return }
        if let existing = prewarmTask {
            await existing.value
            return
        }
        let missingKeys = [
            "razorRibbon", "slashCrescent", "slashStreak", "impactCross", "shockRipple",
            "crusaderSigil", "shogunSeal", "sparkNeedle", "smokeWisp", "dustCloud",
            "lightningArc", "energyBeam", "dojoStone",
            "weatheredStone", "foliageCard", "sanctuaryBackdrop"
        ].filter { cache[$0] == nil }
        guard !missingKeys.isEmpty else { return }
        let task = Task {
            let built: [(String, UIImage)] = await Task.detached(priority: .utility) {
                missingKeys.compactMap { key in
                    guard let image = Self.buildOffMain(key) else { return nil }
                    return (key, image)
                }
            }.value
            for (key, image) in built where cache[key] == nil {
                cache[key] = image
            }
            prewarmTask = nil
        }
        prewarmTask = task
        await task.value
    }

    private nonisolated static func bundledVFXImage(_ name: String) -> UIImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png")
            ?? Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "DuelVFX"),
           let data = try? Data(contentsOf: url),
           let img = UIImage(data: data) {
            return img
        }
        return nil
    }

    static var dustCloud: UIImage { cached("dustCloud") { bundledVFXImage("vfx_dust_puff") ?? makeSmokeWisp() } }

    private nonisolated static func buildOffMain(_ key: String) -> UIImage? {
        switch key {
        case "razorRibbon": return bundledVFXImage("vfx_slash_blade") ?? makeRazorRibbon()
        case "slashCrescent": return makeSlashCrescent()
        case "slashStreak": return makeSlashStreak()
        case "impactCross": return bundledVFXImage("vfx_hit_flare") ?? makeImpactCross()
        case "shockRipple": return bundledVFXImage("vfx_shockwave_ring") ?? makeShockRipple()
        case "crusaderSigil": return makeCrusaderSigil()
        case "shogunSeal": return makeShogunSeal()
        case "sparkNeedle": return bundledVFXImage("vfx_spark_streak") ?? makeSparkNeedle()
        case "smokeWisp": return bundledVFXImage("vfx_shadow_smoke") ?? makeSmokeWisp()
        case "dustCloud": return bundledVFXImage("vfx_dust_puff") ?? makeSmokeWisp()
        case "lightningArc": return makeLightningArc()
        case "energyBeam": return makeEnergyBeam()
        case "dojoStone": return makeDojoStone()
        case "weatheredStone": return makeWeatheredStone()
        case "foliageCard": return makeFoliageCard()
        case "sanctuaryBackdrop": return makeSanctuaryBackdrop()
        default: return nil
        }
    }

    private static func cached(_ key: String, build: () -> UIImage) -> UIImage {
        if let existing = cache[key] { return existing }
        let img = build()
        cache[key] = img
        return img
    }

    private nonisolated static func render(width: Int, height: Int, draw: (CGContext, CGSize) -> Void) -> UIImage {
        let size = CGSize(width: width, height: height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo.rawValue) else {
            return UIImage()
        }
        // Match UIGraphicsImageRenderer top-left origin so all procedural art coordinates stay identical.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx, size)
        guard let cgImage = ctx.makeImage() else { return UIImage() }
        return UIImage(cgImage: cgImage)
    }

    /// Crisp SF4 steel & shadow blade motion smear: tapered wake into a bright honed edge.
    private nonisolated static func makeRazorRibbon() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            let cs = CGColorSpaceCreateDeviceRGB()
            let locations: [CGFloat] = [0.0, 0.35, 0.70, 0.88, 0.95, 1.0]
            let colors: [CGColor] = [
                UIColor(white: 1, alpha: 0.0).cgColor,
                UIColor(white: 1, alpha: 0.08).cgColor,
                UIColor(white: 1, alpha: 0.32).cgColor,
                UIColor(white: 1, alpha: 0.82).cgColor,
                UIColor(white: 1, alpha: 0.98).cgColor,
                UIColor(white: 1, alpha: 0.0).cgColor,
            ]
            if let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations) {
                ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            }
            for i in 0..<7 {
                let y = size.height * (0.72 + CGFloat(i) * 0.036)
                let alpha = 0.14 + 0.14 * (CGFloat(i) / 7.0)
                ctx.setStrokeColor(UIColor(white: 1, alpha: alpha).cgColor)
                ctx.setLineWidth(1.3)
                ctx.move(to: CGPoint(x: size.width * 0.18, y: y))
                ctx.addLine(to: CGPoint(x: size.width, y: y))
                ctx.strokePath()
            }
        }
    }

    /// Ultra-narrow SF4 steel swing arc: crisp dry motion edge with zero outer neon glow.
    private nonisolated static func makeSlashCrescent() -> UIImage {
        render(width: 512, height: 512) { ctx, size in
            let cx = size.width * 0.5, cy = size.height * 0.5
            let outerR = size.width * 0.46
            let innerR = size.width * 0.425
            let steps = 96

            let passes: [(inset: CGFloat, alpha: CGFloat)] = [
                (0.0, 0.28),
                (1.5, 0.65),
                (3.0, 0.90),
            ]
            for pass in passes {
                let path = CGMutablePath()
                let startA: CGFloat = -.pi * 0.56
                let endA: CGFloat = .pi * 0.28
                for i in 0...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    let a = startA + (endA - startA) * t
                    let r = outerR - pass.inset * 0.3
                    let pt = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                for i in stride(from: steps, through: 0, by: -1) {
                    let t = CGFloat(i) / CGFloat(steps)
                    let a = startA + (endA - startA) * t
                    let belly = sin(t * .pi)
                    let thickness = (outerR - innerR) * pow(belly, 1.35) * (1.0 - pass.inset * 0.14)
                    let r = max(24, outerR - max(1.0, thickness))
                    let pt = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
                    path.addLine(to: pt)
                }
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(UIColor(white: 1, alpha: pass.alpha).cgColor)
                ctx.fillPath()
            }
        }
    }

    /// Crisp narrow steel blade gleam (no bloated bloom bar).
    private nonisolated static func makeSlashStreak() -> UIImage {
        render(width: 512, height: 128) { ctx, size in
            let cy = size.height * 0.5
            let passes: [(halfH: CGFloat, alpha: CGFloat)] = [
                (9.5, 0.18),
                (4.5, 0.52),
                (1.8, 0.90),
            ]
            for pass in passes {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 16, y: cy))
                p.addQuadCurve(to: CGPoint(x: size.width - 16, y: cy), control: CGPoint(x: size.width * 0.5, y: cy - pass.halfH))
                p.addQuadCurve(to: CGPoint(x: 16, y: cy), control: CGPoint(x: size.width * 0.5, y: cy + pass.halfH))
                p.closeSubpath()
                ctx.addPath(p)
                ctx.setFillColor(UIColor(white: 1, alpha: pass.alpha).cgColor)
                ctx.fillPath()
            }
        }
    }

    /// Gritty, compact metallic weapon-clash spark burst (short asymmetric sparks, zero giant lens flare).
    private nonisolated static func makeImpactCross() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            let cx = size.width * 0.5, cy = size.height * 0.5
            let cs = CGColorSpaceCreateDeviceRGB()

            if let coreGrad = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(white: 1, alpha: 0.90).cgColor,
                    UIColor(white: 1, alpha: 0.30).cgColor,
                    UIColor(white: 1, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.25, 1.0]
            ) {
                ctx.drawRadialGradient(coreGrad, startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                                       endCenter: CGPoint(x: cx, y: cy), endRadius: size.width * 0.10, options: [])
            }

            func drawShard(angle: CGFloat, length: CGFloat, halfWidth: CGFloat, alpha: CGFloat) {
                ctx.saveGState()
                ctx.translateBy(x: cx, y: cy)
                ctx.rotate(by: angle)
                let p = CGMutablePath()
                p.move(to: CGPoint(x: -length * 0.15, y: 0))
                p.addLine(to: CGPoint(x: length * 0.22, y: -halfWidth))
                p.addLine(to: CGPoint(x: length, y: 0))
                p.addLine(to: CGPoint(x: length * 0.22, y: halfWidth))
                p.closeSubpath()
                ctx.addPath(p)
                ctx.setFillColor(UIColor(white: 1, alpha: alpha).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }

            // Asymmetric forged-steel sparks radiating from contact point
            let shards: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.08, 0.44, 2.4, 0.92),
                (.pi + 0.14, 0.36, 2.0, 0.80),
                (.pi * 0.42, 0.32, 1.8, 0.78),
                (-.pi * 0.38, 0.35, 1.8, 0.74),
                (.pi * 0.78, 0.26, 1.5, 0.62),
                (-.pi * 0.72, 0.28, 1.5, 0.66),
                (.pi * 0.22, 0.24, 1.2, 0.56),
                (-.pi * 0.16, 0.22, 1.2, 0.52),
            ]
            for (angle, len, w, a) in shards {
                drawShard(angle: angle, length: size.width * len, halfWidth: w, alpha: a)
            }
        }
    }

    /// Subtle thin air-pressure & kicked-up dust ring (no bright glowing neon ring).
    private nonisolated static func makeShockRipple() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            let cx = size.width * 0.5, cy = size.height * 0.5
            let cs = CGColorSpaceCreateDeviceRGB()
            let rMax = size.width * 0.48
            if let ringGrad = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(white: 1, alpha: 0.0).cgColor,
                    UIColor(white: 1, alpha: 0.0).cgColor,
                    UIColor(white: 1, alpha: 0.24).cgColor,
                    UIColor(white: 1, alpha: 0.46).cgColor,
                    UIColor(white: 1, alpha: 0.12).cgColor,
                    UIColor(white: 1, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.76, 0.84, 0.89, 0.94, 1.0]
            ) {
                ctx.drawRadialGradient(ringGrad, startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                                       endCenter: CGPoint(x: cx, y: cy), endRadius: rMax, options: [])
            }
        }
    }

    /// Minimalist grounded contact ring for Salvation telegraph (replaces fantasy mandala/star sigil).
    private nonisolated static func makeCrusaderSigil() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            let cx = size.width * 0.5, cy = size.height * 0.5
            let cs = CGColorSpaceCreateDeviceRGB()
            if let soft = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(white: 1, alpha: 0.14).cgColor,
                    UIColor(white: 1, alpha: 0.04).cgColor,
                    UIColor(white: 1, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.55, 1.0]
            ) {
                ctx.drawRadialGradient(soft, startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                                       endCenter: CGPoint(x: cx, y: cy), endRadius: size.width * 0.40, options: [])
            }
            // Single clean thin ground boundary ring — zero fantasy stars, squares, or magic runes
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.58).cgColor)
            ctx.setLineWidth(2.0)
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: size.width * 0.42, startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
        }
    }

    /// Grounded ink-mist dispersion ring for Shadow Form activation (replaces spinning neon floor seal).
    private nonisolated static func makeShogunSeal() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            let cx = size.width * 0.5, cy = size.height * 0.5
            // Asymmetric brushed ink wave segments — minimal, gritty, zero glowing vortex geometry
            let arcs: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.10, 1.35, 3.0, 0.42),
                (1.85, 3.05, 2.4, 0.36),
                (3.60, 5.10, 2.8, 0.40),
            ]
            for (s, e, lw, a) in arcs {
                ctx.setStrokeColor(UIColor(white: 1, alpha: a).cgColor)
                ctx.setLineWidth(lw)
                ctx.setLineCap(.round)
                ctx.addArc(center: CGPoint(x: cx, y: cy), radius: size.width * 0.40, startAngle: s, endAngle: e, clockwise: false)
                ctx.strokePath()
            }
        }
    }

    /// Fine forged-steel spark needle (crisp, zero heavy bloom shadow).
    private nonisolated static func makeSparkNeedle() -> UIImage {
        render(width: 32, height: 128) { ctx, size in
            let cx = size.width * 0.5
            let p = CGMutablePath()
            p.move(to: CGPoint(x: cx, y: 6))
            p.addQuadCurve(to: CGPoint(x: cx + 3.5, y: size.height * 0.42), control: CGPoint(x: cx + 3.2, y: size.height * 0.18))
            p.addQuadCurve(to: CGPoint(x: cx, y: size.height - 6), control: CGPoint(x: cx + 1.5, y: size.height * 0.78))
            p.addQuadCurve(to: CGPoint(x: cx - 3.5, y: size.height * 0.42), control: CGPoint(x: cx - 1.5, y: size.height * 0.78))
            p.addQuadCurve(to: CGPoint(x: cx, y: 6), control: CGPoint(x: cx - 3.2, y: size.height * 0.18))
            p.closeSubpath()
            ctx.addPath(p)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.92).cgColor)
            ctx.fillPath()
        }
    }

    /// Soft organic multi-lobe turbulent smoke & ink-flame wisp (replaces clipart twirl PNGs).
    private nonisolated static func makeSmokeWisp() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            let cs = CGColorSpaceCreateDeviceRGB()
            let lobes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.50, 0.50, 0.34, 0.42),
                (0.38, 0.44, 0.25, 0.30),
                (0.62, 0.46, 0.24, 0.28),
                (0.47, 0.60, 0.24, 0.26),
                (0.54, 0.36, 0.22, 0.24),
            ]
            for (nx, ny, nr, a) in lobes {
                let center = CGPoint(x: size.width * nx, y: size.height * ny)
                if let g = CGGradient(
                    colorsSpace: cs,
                    colors: [
                        UIColor(white: 1, alpha: a).cgColor,
                        UIColor(white: 1, alpha: a * 0.42).cgColor,
                        UIColor(white: 1, alpha: 0.0).cgColor,
                    ] as CFArray,
                    locations: [0.0, 0.48, 1.0]
                ) {
                    ctx.drawRadialGradient(g, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: size.width * nr, options: [])
                }
            }
        }
    }

    /// Jagged electric shadow-lightning bolt with soft outer halo & razor white-hot core.
    private nonisolated static func makeLightningArc() -> UIImage {
        render(width: 128, height: 512) { ctx, size in
            var rng: UInt64 = 0x5F4A91B3
            func nextF() -> CGFloat {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((rng >> 33) & 0xFFFF) / 65535.0
            }
            var mainPts: [CGPoint] = []
            let segs = 18
            for i in 0...segs {
                let t = CGFloat(i) / CGFloat(segs)
                let jitter = (i == 0 || i == segs) ? 0 : (nextF() - 0.5) * 44.0 * sin(t * .pi)
                mainPts.append(CGPoint(x: size.width * 0.5 + jitter, y: 12 + (size.height - 24) * t))
            }
            var branches: [[CGPoint]] = []
            for idx in [5, 9, 13] {
                let origin = mainPts[idx]
                let side: CGFloat = idx % 2 == 0 ? 1 : -1
                branches.append([
                    origin,
                    CGPoint(x: origin.x + side * (16 + nextF() * 14), y: origin.y + 28),
                    CGPoint(x: origin.x + side * (28 + nextF() * 18), y: origin.y + 62),
                ])
            }
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for (lw, alpha, blur) in [(11.0, 0.28, 12.0), (5.0, 0.65, 4.0), (2.0, 1.0, 0.0)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.saveGState()
                if blur > 0 { ctx.setShadow(offset: .zero, blur: blur, color: UIColor(white: 1, alpha: alpha).cgColor) }
                ctx.setStrokeColor(UIColor(white: 1, alpha: alpha).cgColor)
                ctx.setLineWidth(lw)
                ctx.addLines(between: mainPts)
                ctx.strokePath()
                ctx.setLineWidth(max(1.0, lw * 0.52))
                for br in branches {
                    ctx.addLines(between: br)
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
        }
    }

    /// Volumetric vertical god-ray light shaft texture (soft horizontal & vertical feathering).
    private nonisolated static func makeEnergyBeam() -> UIImage {
        render(width: 256, height: 512) { ctx, size in
            let cs = CGColorSpaceCreateDeviceRGB()
            // Horizontal bell profile (transparent left/right edges, hot core center)
            if let horiz = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(white: 1, alpha: 0.0).cgColor,
                    UIColor(white: 1, alpha: 0.22).cgColor,
                    UIColor(white: 1, alpha: 0.85).cgColor,
                    UIColor(white: 1, alpha: 1.0).cgColor,
                    UIColor(white: 1, alpha: 0.85).cgColor,
                    UIColor(white: 1, alpha: 0.22).cgColor,
                    UIColor(white: 1, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.22, 0.42, 0.50, 0.58, 0.78, 1.0]
            ) {
                ctx.drawLinearGradient(horiz, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0), options: [])
            }
            // Internal crisp vertical cathedral light rays
            ctx.setBlendMode(.plusLighter)
            for xNorm in [0.34, 0.43, 0.50, 0.57, 0.66] as [CGFloat] {
                let x = size.width * xNorm
                ctx.setStrokeColor(UIColor(white: 1, alpha: xNorm == 0.50 ? 0.65 : 0.30).cgColor)
                ctx.setLineWidth(xNorm == 0.50 ? 8.0 : 3.5)
                ctx.move(to: CGPoint(x: x, y: 0))
                ctx.addLine(to: CGPoint(x: x, y: size.height))
                ctx.strokePath()
            }
            // Soft feather top & bottom edges via destinationIn mask
            ctx.setBlendMode(.destinationIn)
            if let vertMask = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(white: 1, alpha: 0.0).cgColor,
                    UIColor(white: 1, alpha: 1.0).cgColor,
                    UIColor(white: 1, alpha: 1.0).cgColor,
                    UIColor(white: 1, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.14, 0.88, 1.0]
            ) {
                ctx.drawLinearGradient(vertMask, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }

    /// Organic ancient sunlit courtyard ground: warm packed earth, irregular broken mossy flagstones, and weathered grit.
    private nonisolated static func makeDojoStone() -> UIImage {
        render(width: 512, height: 512) { ctx, size in
            // Rich earthy warm-umber courtyard soil base
            ctx.setFillColor(UIColor(red: 0.31, green: 0.28, blue: 0.22, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            var rng: UInt64 = 0x20261123
            func nextF() -> CGFloat {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((rng >> 33) & 0xFFFF) / 65535.0
            }
            // Broad dappled sunlit earth & olive moss patches (breaks up tiling completely!)
            for _ in 0..<75 {
                let cx = nextF() * size.width, cy = nextF() * size.height
                let rx = 28 + nextF() * 88, ry = 18 + nextF() * 58
                let pick = nextF()
                let col: UIColor
                if pick < 0.36 {
                    col = UIColor(red: 0.43, green: 0.37, blue: 0.26, alpha: 0.24) // sunlit ochre dirt
                } else if pick < 0.68 {
                    col = UIColor(red: 0.24, green: 0.31, blue: 0.19, alpha: 0.26) // deep moss
                } else {
                    col = UIColor(red: 0.20, green: 0.18, blue: 0.15, alpha: 0.24) // damp shadow soil
                }
                ctx.setFillColor(col.cgColor)
                ctx.fillEllipse(in: CGRect(x: cx - rx * 0.5, y: cy - ry * 0.5, width: rx, height: ry))
            }
            // Irregular weathered broken flagstones embedded organically in packed earth
            let rows = 6, cols = 4
            let rh = size.height / CGFloat(rows), cw = size.width / CGFloat(cols)
            for r in 0..<rows {
                let offset = (r % 2 == 0) ? 0 : cw * 0.45
                for c in -1...cols {
                    if nextF() < 0.20 { continue } // natural exposed dirt/moss breaks!
                    let jx = (nextF() - 0.5) * 14, jy = (nextF() - 0.5) * 10
                    let w = cw * (0.64 + nextF() * 0.24)
                    let h = rh * (0.58 + nextF() * 0.24)
                    let rect = CGRect(x: CGFloat(c) * cw + offset + jx + 8, y: CGFloat(r) * rh + jy + 8, width: w, height: h)
                    let stonePath = CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil)
                    let v = 0.36 + nextF() * 0.10
                    ctx.setFillColor(UIColor(red: v + 0.03, green: v + 0.015, blue: v - 0.03, alpha: 0.88).cgColor)
                    ctx.addPath(stonePath); ctx.fillPath()
                    ctx.setStrokeColor(UIColor(red: 0.17, green: 0.15, blue: 0.12, alpha: 0.65).cgColor)
                    ctx.setLineWidth(2.2)
                    ctx.addPath(stonePath); ctx.strokePath()
                    // Subtle weathered crack across some flagstones
                    if nextF() > 0.55 {
                        ctx.setStrokeColor(UIColor(red: 0.16, green: 0.15, blue: 0.12, alpha: 0.50).cgColor)
                        ctx.setLineWidth(1.2)
                        ctx.move(to: CGPoint(x: rect.minX + nextF() * rect.width * 0.4, y: rect.minY + 4))
                        ctx.addLine(to: CGPoint(x: rect.midX + (nextF() - 0.5) * 16, y: rect.midY))
                        ctx.addLine(to: CGPoint(x: rect.maxX - nextF() * rect.width * 0.3, y: rect.maxY - 4))
                        ctx.strokePath()
                    }
                }
            }
            // Fine pebbles, mossy flecks & dried fallen crimson leaves scattered across the courtyard
            for _ in 0..<1800 {
                let x = nextF() * size.width, y = nextF() * size.height
                let s = 1.2 + nextF() * 3.0
                let p = nextF()
                if p > 0.965 {
                    ctx.setFillColor(UIColor(red: 0.56, green: 0.20, blue: 0.14, alpha: 0.55).cgColor)
                } else if p > 0.72 {
                    ctx.setFillColor(UIColor(red: 0.26, green: 0.34, blue: 0.20, alpha: 0.32).cgColor)
                } else if p > 0.38 {
                    ctx.setFillColor(UIColor(red: 0.58, green: 0.53, blue: 0.44, alpha: 0.20).cgColor)
                } else {
                    ctx.setFillColor(UIColor(red: 0.14, green: 0.12, blue: 0.10, alpha: 0.24).cgColor)
                }
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: s, height: s * (0.6 + nextF() * 0.6)))
            }
        }
    }

    /// Aged cracked limestone masonry with vertical weather streaks and moss stains for sanctuary ruins.
    private nonisolated static func makeWeatheredStone() -> UIImage {
        render(width: 512, height: 512) { ctx, size in
            ctx.setFillColor(UIColor(red: 0.34, green: 0.35, blue: 0.32, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            var rng: UInt64 = 0x5104E777
            func nextF() -> CGFloat {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((rng >> 33) & 0xFFFF) / 65535.0
            }
            let rows = 8
            let rh = size.height / CGFloat(rows)
            for r in 0..<rows {
                let cols = (r % 2 == 0) ? 3 : 4
                let cw = size.width / CGFloat(cols)
                let off = (r % 2 == 0) ? 0 : cw * 0.35
                for c in -1...cols {
                    let v = 0.34 + nextF() * 0.14
                    let rect = CGRect(x: CGFloat(c) * cw + off + 2, y: CGFloat(r) * rh + 2, width: cw - 4, height: rh - 4)
                    ctx.setFillColor(UIColor(red: v + 0.02, green: v + 0.02, blue: v - 0.01, alpha: 1).cgColor)
                    ctx.fill(rect)
                    // Subtle chisel highlight on top & mortar shadow on bottom
                    ctx.setFillColor(UIColor(white: 0.85, alpha: 0.10).cgColor)
                    ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 3))
                    ctx.setStrokeColor(UIColor(red: 0.14, green: 0.15, blue: 0.13, alpha: 0.78).cgColor)
                    ctx.setLineWidth(2.4)
                    ctx.stroke(rect)
                }
            }
            // Vertical rain grime & mossy green streaks trickling down the aged limestone
            for _ in 0..<48 {
                let x = nextF() * size.width
                let w = 6 + nextF() * 22
                let h = 80 + nextF() * 340
                let y = nextF() * (size.height - h * 0.5)
                let isMoss = nextF() > 0.48
                ctx.setFillColor(
                    isMoss
                        ? UIColor(red: 0.22, green: 0.31, blue: 0.18, alpha: 0.26).cgColor
                        : UIColor(red: 0.13, green: 0.14, blue: 0.12, alpha: 0.22).cgColor
                )
                ctx.fill(CGRect(x: x, y: y, width: w, height: h))
            }
            for _ in 0..<900 {
                let x = nextF() * size.width, y = nextF() * size.height
                let s = 1.0 + nextF() * 3.0
                ctx.setFillColor(UIColor(white: nextF() > 0.5 ? 0.65 : 0.12, alpha: 0.14).cgColor)
                ctx.fill(CGRect(x: x, y: y, width: s, height: s))
            }
        }
    }

    /// Alpha-cutout hanging crimson maple & olive ivy vine cluster for draping naturally over ruined arches (ZERO spheres!).
    private nonisolated static func makeFoliageCard() -> UIImage {
        render(width: 256, height: 256) { ctx, size in
            var rng: UInt64 = 0xF011A6E1
            func nextF() -> CGFloat {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((rng >> 33) & 0xFFFF) / 65535.0
            }
            // Organic dark woody climbing vine stems draping downward
            ctx.setStrokeColor(UIColor(red: 0.18, green: 0.13, blue: 0.10, alpha: 0.85).cgColor)
            ctx.setLineCap(.round)
            for s in 0..<6 {
                let sx = size.width * (0.18 + CGFloat(s) * 0.13 + (nextF() - 0.5) * 0.06)
                ctx.setLineWidth(2.0 + nextF() * 1.8)
                ctx.move(to: CGPoint(x: sx, y: 12))
                ctx.addCurve(
                    to: CGPoint(x: sx + (nextF() - 0.5) * 44, y: size.height * (0.68 + nextF() * 0.26)),
                    control1: CGPoint(x: sx + (nextF() - 0.5) * 38, y: size.height * 0.32),
                    control2: CGPoint(x: sx + (nextF() - 0.5) * 42, y: size.height * 0.58)
                )
                ctx.strokePath()
            }
            // Layered individual organic autumn-crimson, deep-garnet, and olive leaves
            for _ in 0..<180 {
                let t = nextF() // vertical progress (denser near top crown, tapering into hanging trails below)
                let spread = (1.0 - t * 0.55) * size.width * 0.42
                let cx = size.width * 0.5 + (nextF() - 0.5) * 2.0 * spread
                let cy = 18 + t * (size.height - 36)
                let lw = 9 + nextF() * 16
                let lh = 5 + nextF() * 9
                let angle = (nextF() - 0.5) * .pi
                let pick = nextF()
                let col: UIColor
                if pick < 0.34 {
                    col = UIColor(red: 0.50 + nextF() * 0.14, green: 0.14 + nextF() * 0.07, blue: 0.12 + nextF() * 0.05, alpha: 0.94)
                } else if pick < 0.62 {
                    col = UIColor(red: 0.62 + nextF() * 0.12, green: 0.23 + nextF() * 0.09, blue: 0.13 + nextF() * 0.05, alpha: 0.92)
                } else if pick < 0.84 {
                    col = UIColor(red: 0.24 + nextF() * 0.09, green: 0.32 + nextF() * 0.10, blue: 0.18 + nextF() * 0.06, alpha: 0.94)
                } else {
                    col = UIColor(red: 0.34 + nextF() * 0.08, green: 0.10 + nextF() * 0.05, blue: 0.09, alpha: 0.92)
                }
                ctx.saveGState()
                ctx.translateBy(x: cx, y: cy)
                ctx.rotate(by: angle)
                ctx.setFillColor(col.cgColor)
                let leaf = CGMutablePath()
                leaf.move(to: CGPoint(x: -lw * 0.55, y: 0))
                leaf.addQuadCurve(to: CGPoint(x: lw * 0.55, y: 0), control: CGPoint(x: 0, y: -lh))
                leaf.addQuadCurve(to: CGPoint(x: -lw * 0.55, y: 0), control: CGPoint(x: 0, y: lh))
                leaf.closeSubpath()
                ctx.addPath(leaf)
                ctx.fillPath()
                ctx.restoreGState()
            }
        }
    }

    /// Atmospheric painterly misty ancient valley sky, layered mountain silhouettes, sunbeams & distant sanctuary ruins.
    private nonisolated static func makeSanctuaryBackdrop() -> UIImage {
        render(width: 1024, height: 512) { ctx, size in
            let cs = CGColorSpaceCreateDeviceRGB()
            // 1. Luminous misty overcast dawn-daylight sky gradient
            if let skyGrad = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(red: 0.48, green: 0.56, blue: 0.62, alpha: 1).cgColor,
                    UIColor(red: 0.62, green: 0.69, blue: 0.72, alpha: 1).cgColor,
                    UIColor(red: 0.78, green: 0.81, blue: 0.77, alpha: 1).cgColor,
                    UIColor(red: 0.64, green: 0.67, blue: 0.64, alpha: 1).cgColor,
                ] as CFArray,
                locations: [0.0, 0.34, 0.68, 1.0]
            ) {
                ctx.drawLinearGradient(skyGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            }

            // 2. Soft sunlit sky glow & gentle diagonal atmospheric light shafts from upper-left
            if let sunGlow = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(red: 0.98, green: 0.95, blue: 0.85, alpha: 0.45).cgColor,
                    UIColor(red: 0.94, green: 0.92, blue: 0.82, alpha: 0.14).cgColor,
                    UIColor(red: 0.94, green: 0.92, blue: 0.82, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.45, 1.0]
            ) {
                let c = CGPoint(x: size.width * 0.32, y: size.height * 0.24)
                ctx.drawRadialGradient(sunGlow, startCenter: c, startRadius: 10, endCenter: c, endRadius: 340, options: [])
            }

            var rng: UInt64 = 0x5A4C70A1
            func nextF() -> CGFloat {
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((rng >> 33) & 0xFFFF) / 65535.0
            }

            // 3. Soft sunlit mist rays slanting through the valley
            for ray in 0..<5 {
                let rx = size.width * (0.14 + CGFloat(ray) * 0.16)
                let rw = 46 + nextF() * 58
                ctx.saveGState()
                let p = CGMutablePath()
                p.move(to: CGPoint(x: rx, y: 0))
                p.addLine(to: CGPoint(x: rx + rw, y: 0))
                p.addLine(to: CGPoint(x: rx + rw + 135, y: size.height * 0.82))
                p.addLine(to: CGPoint(x: rx + 135, y: size.height * 0.82))
                p.closeSubpath()
                ctx.setFillColor(UIColor(red: 0.96, green: 0.94, blue: 0.86, alpha: 0.085).cgColor)
                ctx.addPath(p); ctx.fillPath()
                ctx.restoreGState()
            }

            // 4. Three atmospheric depth-layered mountain ridges (organic jagged profiles, zero flat triangles!)
            func drawRidge(baseY: CGFloat, amp: CGFloat, freq: CGFloat, phase: CGFloat, color: UIColor) {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: 0, y: size.height))
                let steps = 64
                for s in 0...steps {
                    let u = CGFloat(s) / CGFloat(steps)
                    let x = u * size.width
                    let h = sin(u * .pi * freq + phase) * amp
                        + sin(u * .pi * freq * 2.3 + phase * 1.7) * amp * 0.42
                        + cos(u * .pi * freq * 5.1 + phase * 0.9) * amp * 0.18
                    p.addLine(to: CGPoint(x: x, y: baseY - h))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                ctx.setFillColor(color.cgColor)
                ctx.addPath(p); ctx.fillPath()
            }
            drawRidge(baseY: size.height * 0.56, amp: 58, freq: 2.2, phase: 0.4,
                      color: UIColor(red: 0.55, green: 0.61, blue: 0.64, alpha: 0.85))
            drawRidge(baseY: size.height * 0.64, amp: 46, freq: 3.1, phase: 1.9,
                      color: UIColor(red: 0.44, green: 0.50, blue: 0.52, alpha: 0.92))

            // 5. Distant misty ancient cloister arches & slender cypress/pine silhouettes on the mid ridge
            let silhouette = UIColor(red: 0.36, green: 0.42, blue: 0.43, alpha: 0.82)
            ctx.setFillColor(silhouette.cgColor)
            // Left & right distant arched ruin aqueduct silhouettes framing the central misty valley
            for groupX in [size.width * 0.14, size.width * 0.72] {
                for a in 0..<3 {
                    let ax = groupX + CGFloat(a) * 52
                    let ay = size.height * 0.44
                    ctx.fill(CGRect(x: ax, y: ay, width: 12, height: 150))
                    ctx.fill(CGRect(x: ax, y: ay, width: 52, height: 14))
                    // Curved arch haunches
                    ctx.fillEllipse(in: CGRect(x: ax + 4, y: ay + 6, width: 16, height: 18))
                    ctx.fillEllipse(in: CGRect(x: ax + 32, y: ay + 6, width: 16, height: 18))
                }
            }
            // Organic misty valley pines & autumn foliage silhouettes along lower horizon
            for _ in 0..<42 {
                let tx = nextF() * size.width
                let ty = size.height * (0.58 + nextF() * 0.18)
                let th = 36 + nextF() * 68
                let tw = 16 + nextF() * 24
                let isAutumn = nextF() > 0.78
                ctx.setFillColor(
                    isAutumn
                        ? UIColor(red: 0.48, green: 0.28, blue: 0.24, alpha: 0.58).cgColor
                        : UIColor(red: 0.29, green: 0.36, blue: 0.33, alpha: 0.72).cgColor
                )
                let tree = CGMutablePath()
                tree.move(to: CGPoint(x: tx, y: ty - th))
                tree.addCurve(to: CGPoint(x: tx + tw * 0.5, y: ty),
                              control1: CGPoint(x: tx + tw * 0.22, y: ty - th * 0.6),
                              control2: CGPoint(x: tx + tw * 0.48, y: ty - th * 0.25))
                tree.addLine(to: CGPoint(x: tx - tw * 0.5, y: ty))
                tree.addCurve(to: CGPoint(x: tx, y: ty - th),
                              control1: CGPoint(x: tx - tw * 0.48, y: ty - th * 0.25),
                              control2: CGPoint(x: tx - tw * 0.22, y: ty - th * 0.6))
                tree.closeSubpath()
                ctx.addPath(tree); ctx.fillPath()
            }

            // 6. Low drifting atmospheric valley mist veil blending the distant ridge smoothly into the courtyard
            if let mistGrad = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(red: 0.72, green: 0.76, blue: 0.75, alpha: 0.0).cgColor,
                    UIColor(red: 0.72, green: 0.76, blue: 0.75, alpha: 0.52).cgColor,
                    UIColor(red: 0.58, green: 0.62, blue: 0.60, alpha: 0.78).cgColor,
                ] as CFArray,
                locations: [0.46, 0.76, 1.0]
            ) {
                ctx.drawLinearGradient(mistGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height), options: [])
            }
        }
    }
}

/// Native Metal SceneKit fragment shader modifiers (`#pragma arguments`) for HDR bloom ribbons,
/// animated polar-sweep crescent slashes, scrolling cathedral god-ray beams, shockwave ripples,
/// and blooming impact cross-flares / lightning / sacred sigils.
enum DuelVFXShaders {
    static let bladeRibbonFragment = """
    #pragma arguments
    float4 vfxTint;
    float vfxHdrBoost;
    #pragma transparent
    #pragma body
    float2 uv = _surface.diffuseTexcoord;
    float edgeMask = _surface.diffuse.a;
    // Smooth radial feather along local X removes per-segment card seams while preserving razor cutting edge along uv.y -> 1.
    float horizSmooth = smoothstep(0.0, 0.22, uv.x) * (1.0 - smoothstep(0.78, 1.0, uv.x));
    float wave = 0.94 + 0.06 * sin(uv.x * 6.28318 - scn_frame.time * 10.0 + uv.y * 3.0);
    float hotCore = pow(saturate(uv.y), 3.4);
    float tipRim = smoothstep(0.55, 0.96, uv.y);
    float alpha = saturate((edgeMask * 0.72 + tipRim * 0.42) * horizSmooth * wave * vfxTint.a);
    float3 col = mix(vfxTint.rgb, float3(1.0, 0.99, 0.96), hotCore * 0.56) * vfxHdrBoost * (0.88 + 0.46 * hotCore);
    _output.color = float4(col * alpha, 1.0);
    """

    static let crescentSlashFragment = """
    #pragma arguments
    float4 vfxTint;
    float vfxProgress;
    float vfxHdrBoost;
    #pragma transparent
    #pragma body
    float2 uv = _surface.diffuseTexcoord;
    float mask = _surface.diffuse.a;
    float2 p = uv - float2(0.5);
    float ang = (atan2(p.y, p.x) + 3.14159265) / 6.2831853;
    float head = mix(0.14, 0.78, saturate(vfxProgress * 1.45));
    float tail = mix(0.08, 0.72, saturate((vfxProgress - 0.28) * 1.45));
    float sweep = smoothstep(tail - 0.14, tail + 0.08, ang) * (1.0 - smoothstep(head - 0.06, head + 0.06, ang));
    float fade = 1.0 - smoothstep(0.45, 1.0, vfxProgress);
    float intensity = saturate(mask * max(sweep, 0.26 * fade) * fade * vfxTint.a);
    float hot = pow(saturate(mask), 4.5);
    float3 col = mix(vfxTint.rgb, float3(0.96, 0.97, 0.98), hot * 0.22) * vfxHdrBoost;
    _output.color = float4(col * intensity, 1.0);
    """

    static let godRayBeamFragment = """
    #pragma arguments
    float4 vfxTint;
    float vfxHdrBoost;
    float vfxOpacity;
    #pragma transparent
    #pragma body
    float2 uv = _surface.diffuseTexcoord;
    float baseMask = _surface.diffuse.a;
    float scroll1 = 0.84 + 0.16 * sin(uv.y * 10.0 - scn_frame.time * 6.0 + uv.x * 10.0);
    float core = exp(-pow((uv.x - 0.5) * 3.8, 2.0));
    float alpha = saturate(baseMask * scroll1 * vfxTint.a * vfxOpacity);
    float3 col = mix(vfxTint.rgb, float3(0.96, 0.94, 0.86), core * 0.24) * vfxHdrBoost;
    _output.color = float4(col * alpha, 1.0);
    """

    static let shockRippleFragment = """
    #pragma arguments
    float4 vfxTint;
    float vfxProgress;
    float vfxHdrBoost;
    #pragma transparent
    #pragma body
    float mask = _surface.diffuse.a;
    float fade = pow(max(0.0, 1.0 - vfxProgress), 1.45);
    float alpha = saturate(mask * fade * vfxTint.a);
    float3 col = mix(vfxTint.rgb, float3(0.95, 0.96, 0.96), pow(saturate(mask), 4.0) * 0.18) * vfxHdrBoost;
    _output.color = float4(col * alpha, 1.0);
    """

    static let hdrGlowFragment = """
    #pragma arguments
    float4 vfxTint;
    float vfxHdrBoost;
    #pragma transparent
    #pragma body
    float mask = _surface.diffuse.a;
    float hot = pow(saturate(mask), 4.2);
    float alpha = saturate(mask * vfxTint.a);
    float3 col = mix(vfxTint.rgb, float3(0.96, 0.97, 0.98), hot * 0.22) * vfxHdrBoost;
    _output.color = float4(col * alpha, 1.0);
    """
}

/// 100% original AAA-grade 3D combat VFX engine for `.shadowArena`:
/// - Catmull-Rom curved HDR blade ribbons hugging real rigged weapon sockets
/// - Native Metal shader-driven sweeping crescent slashes, anamorphic crit/head-hit cross flares,
///   feathered shockwave ripples, ornate Crusader/Samurai ground sigils, crackling lightning arcs,
///   volumetric cathedral god-ray pillars, and velocity-aligned molten spark showers.
/// - ZERO `SCNTorus` plastic donuts, ZERO clipart PNGs, ZERO SF3 copyrighted assets.
@MainActor
final class DuelOriginalVFX {
    private let root = SCNNode()
    private var sparkPool: [SparkBurstSlot] = []
    private var sparkCursor = 0
    private var wispPool: [PuffBurstSlot] = []
    private var wispCursor = 0
    private var dustPool: [PuffBurstSlot] = []
    private var dustCursor = 0
    private var crescentPool: [CrescentSlot] = []
    private var crescentCursor = 0
    private var ripplePool: [RippleSlot] = []
    private var rippleCursor = 0
    private var impactFlashPool: [ImpactFlashSlot] = []
    private var impactFlashCursor = 0
    private var lightningPool: [LightningSlot] = []
    private var lightningCursor = 0
    private var skyBeamPool: [SkyBeamSlot] = []
    private var skyBeamCursor = 0
    private var debrisPool: [DebrisSlot] = []
    private var debrisCursor = 0
    private var rngState: UInt64 = 0x5F4A_7351_9C2D_E103
    private let flashLightNode = SCNNode()
    private var flashTicks = 0
    private var flashPeakIntensity: CGFloat = 650
    private var fighterAuras: [Int: AuraEmitter] = [:]
    private var salvationEchoMarkers: [Int: (node: SCNNode, material: SCNMaterial)] = [:]
    private var telegraphGlints: [Int: (node: SCNNode, material: SCNMaterial)] = [:]
    private var bladeRibbons: [[BladeRibbon]] = []
    private var hasLiveBladeSegments: [Bool] = [false, false]
    private var latestBladeFocusPoints: [SIMD3<Float>?] = [nil, nil]
    private var lastAttackKeys: [String?] = [nil, nil]
    private var lastTrailAttackKeys: [String?] = [nil, nil]
    private var lastBladeTrailTick = -1
    private var lastHitStopForTrails = 0
    private var previousKnockdown: [Int] = [0, 0]
    private var previousAirborne: [Bool] = [false, false]
    private var previousCompanionPhase: [DuelShogunState.CompanionPhase] = [.follow, .follow]
    // Pre-compiled template materials warmed at scene load so impact frames NEVER trigger Metal PSO hitches!
    private let debrisLightMat = SCNMaterial()
    private let debrisShadowMat = SCNMaterial()
    private let rippleTemplateMat = SCNMaterial()
    private let crescentTemplateMat = SCNMaterial()
    private let hdrGlowTemplateMat = SCNMaterial()
    private let skyBeamTemplateMat = SCNMaterial()
    private let bladeRibbonTemplateMat = SCNMaterial()
    private let shaderPrewarmNode = SCNNode()
    private var prewarmFrames = 0

    private func nextUnitFloat() -> Float {
        rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
        return Float((rngState >> 33) & 0xFFFF) / 65535.0
    }

    private struct SparkBurstSlot {
        let node: SCNNode
        let material: SCNMaterial
        var active = false
        var velocity = SIMD3<Float>.zero
        var baseScaleX: Float = 1
        var baseScaleY: Float = 1
        var age = 0
        var duration = 10
    }

    private struct PuffBurstSlot {
        let node: SCNNode
        let material: SCNMaterial
        var active = false
        var velocity = SIMD3<Float>.zero
        var gravity: Float = 0
        var startScale: Float = 0.25
        var endScale: Float = 0.60
        var maxAlpha: Float = 0.28
        var age = 0
        var duration = 18
    }

    private struct CrescentSlot {
        let node: SCNNode
        let material: SCNMaterial
        var active = false
        var age = 0
        var duration = 10
        var basePitch: Float = 0
        var sweepPitch: Float = 0
        var facing: Float = 1
        var startScale: Float = 1
        var endScale: Float = 1
    }

    private struct RippleSlot {
        let node: SCNNode
        let material: SCNMaterial
        var active = false
        var age = 0
        var duration = 9
        var startScale: Float = 0.24
        var maxScale: Float = 1.15
        var vertical = true
        var spinSpeed: Float = 0
    }

    private struct ImpactFlashSlot {
        let node: SCNNode
        let material: SCNMaterial
        var active = false
        var tintRGB = SIMD3<Float>(1, 1, 1)
        var baseWidth: Float = 1
        var baseHeight: Float = 1
        var age = 0
        var duration = 7
        var peakScale: Float = 0.64
    }

    private struct LightningSlot {
        let node: SCNNode
        let material: SCNMaterial
        var active = false
        var tintRGB = SIMD3<Float>(1, 1, 1)
        var age = 0
        var duration = 8
    }

    private struct SkyBeamSlot {
        let node: SCNNode
        let materials: [SCNMaterial]
        var active = false
        var baseWidthScale: Float = 1
        var age = 0
        var duration = 14
    }

    private struct DebrisSlot {
        let node: SCNNode
        let box: SCNBox
        var active = false
        var velocity = SIMD3<Float>.zero
        var spin = SIMD3<Float>.zero
        var age = 0
        var duration = 26
    }

    private static func rgbaVector(_ color: UIColor, alphaOverride: Float? = nil) -> SCNVector4 {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SCNVector4(Float(r), Float(g), Float(b), alphaOverride ?? Float(a))
    }

    private static func rgbSIMD(_ color: UIColor) -> SIMD3<Float> {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return SIMD3<Float>(Float(r), Float(g), Float(b))
    }

    static func makeHDRGlowMaterial(texture: UIImage, color: UIColor, hdrBoost: Float = 0.96) -> SCNMaterial {
        let clamped = min(hdrBoost, 1.85)
        let mat = SCNMaterial()
        mat.diffuse.contents = texture
        mat.lightingModel = .constant
        mat.isDoubleSided = true
        mat.transparencyMode = .aOne
        mat.blendMode = .add
        mat.writesToDepthBuffer = false
        mat.shaderModifiers = [.fragment: DuelVFXShaders.hdrGlowFragment]
        mat.setValue(NSValue(scnVector4: rgbaVector(color)), forKey: "vfxTint")
        mat.setValue(NSNumber(value: clamped), forKey: "vfxHdrBoost")
        return mat
    }

    /// Zero-allocation Catmull-Rom 3D blade motion-smear ribbon hugging live weapon sockets.
    /// Uses 16 pre-allocated pooled unit-plane segment nodes (ZERO SCNGeometry / MTLBuffer allocations per frame!),
    /// tip-velocity gating, and silk opacity decay after swing release.
    @MainActor
    final class BladeRibbon {
        let node = SCNNode()
        private let segments: [(node: SCNNode, material: SCNMaterial)]
        private var samples: [(base: SIMD3<Float>, tip: SIMD3<Float>)] = []
        private var curveBuffer: [(base: SIMD3<Float>, tip: SIMD3<Float>)] = []
        private let maxSamples = 6
        private let maxSegments = 16
        private var activeSegmentCount = 0
        private var fadeAlpha: Float = 0
        private var lastTintRGBA = SCNVector4(1, 1, 1, 1)
        private var lastHdrBoost: Float = 1.05

        init() {
            node.name = "duel.blade.ribbon"
            node.castsShadow = false
            node.isHidden = true
            var built: [(SCNNode, SCNMaterial)] = []
            built.reserveCapacity(16)
            for _ in 0..<16 {
                let mat = SCNMaterial()
                mat.diffuse.contents = DuelProceduralVFXAssets.razorRibbon
                mat.lightingModel = .constant
                mat.isDoubleSided = true
                mat.transparencyMode = .aOne
                mat.blendMode = .add
                mat.writesToDepthBuffer = false
                mat.readsFromDepthBuffer = true
                mat.shaderModifiers = [.fragment: DuelVFXShaders.bladeRibbonFragment]
                mat.setValue(NSValue(scnVector4: SCNVector4(1, 1, 1, 0)), forKey: "vfxTint")
                mat.setValue(NSNumber(value: Float(1.05)), forKey: "vfxHdrBoost")
                let plane = SCNPlane(width: 1.0, height: 1.0)
                plane.materials = [mat]
                let segNode = SCNNode(geometry: plane)
                segNode.castsShadow = false
                segNode.renderingOrder = 16
                segNode.isHidden = true
                node.addChildNode(segNode)
                built.append((segNode, mat))
            }
            self.segments = built
            self.samples.reserveCapacity(6)
            self.curveBuffer.reserveCapacity(17)
        }

        func clear() {
            samples.removeAll(keepingCapacity: true)
            activeSegmentCount = 0
            fadeAlpha = 0
            for seg in segments {
                seg.node.isHidden = true
            }
            node.isHidden = true
        }

        func push(base: SIMD3<Float>, tip: SIMD3<Float>, color: UIColor, hdrBoost: Float, bypassVelocityGate: Bool = false) {
            // Double-ended weapons (e.g., Sun Deng 1.87m Jingu Staff) span both sides of the hands:
            // anchor the ribbon onto the leading tip half so fast spins never twist into a collapsed bowtie!
            let bladeSpan = simd_distance(base, tip)
            let baseFrac: Float = bladeSpan > 1.55 ? 0.54 : 0.24
            let shiftedBase = simd_mix(base, tip, SIMD3<Float>(repeating: baseFrac))
            let lift = SIMD3<Float>(0, 0, 0.045)
            let liftedTip = tip + lift
            if let last = samples.last {
                let dist = simd_distance(last.tip, liftedTip)
                if !bypassVelocityGate && dist < 0.028 {
                    // Velocity gate: suppress stagnant jitter trails during slow windup holds
                    return
                }
                if dist > 1.85 {
                    // Guard against teleport / blink discontinuity stretching a ribbon across the stage
                    samples.removeAll(keepingCapacity: true)
                }
            }
            lastTintRGBA = DuelOriginalVFX.rgbaVector(color)
            lastHdrBoost = min(hdrBoost, 2.25)
            fadeAlpha = 1.0
            samples.append((shiftedBase + lift, liftedTip))
            if samples.count > maxSamples {
                samples.removeFirst(samples.count - maxSamples)
            }
            rebuild()
        }

        func fadeTail() {
            guard activeSegmentCount > 0, fadeAlpha > 0.04 else {
                if !node.isHidden { clear() }
                return
            }
            fadeAlpha *= 0.80
            if fadeAlpha <= 0.04 {
                clear()
                return
            }
            let count = activeSegmentCount
            for i in 0..<count {
                let uMid = (Float(i) + 0.5) / Float(count)
                let env = Self.smoothstep(0.0, 0.34, uMid) * (1.0 - Self.smoothstep(0.95, 1.0, uMid))
                let alpha = lastTintRGBA.w * env * fadeAlpha
                let tint = SCNVector4(lastTintRGBA.x, lastTintRGBA.y, lastTintRGBA.z, alpha)
                segments[i].material.setValue(NSValue(scnVector4: tint), forKey: "vfxTint")
            }
        }

        private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
            let t = max(0, min(1, (x - edge0) / max(1e-5, edge1 - edge0)))
            return t * t * (3.0 - 2.0 * t)
        }

        private static func catmullRom(_ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>, t: Float) -> SIMD3<Float> {
            let t2 = t * t
            let t3 = t2 * t
            let c0: Float = -0.5 * t + t2 - 0.5 * t3
            let c1: Float = 1.0 - 2.5 * t2 + 1.5 * t3
            let c2: Float = 0.5 * t + 2.0 * t2 - 1.5 * t3
            let c3: Float = -0.5 * t2 + 0.5 * t3
            let ab: SIMD3<Float> = p0 * c0 + p1 * c1
            let cd: SIMD3<Float> = p2 * c2 + p3 * c3
            return ab + cd
        }

        private func rebuild() {
            let rawCount = samples.count
            guard rawCount >= 2 else {
                activeSegmentCount = 0
                node.isHidden = true
                return
            }
            curveBuffer.removeAll(keepingCapacity: true)
            let subdivisions = min(3, max(1, maxSegments / max(1, rawCount - 1)))
            for i in 0..<(rawCount - 1) {
                let p0 = samples[max(0, i - 1)]
                let p1 = samples[i]
                let p2 = samples[i + 1]
                let p3 = samples[min(rawCount - 1, i + 2)]
                for s in 0..<subdivisions {
                    let t = Float(s) / Float(subdivisions)
                    let b = Self.catmullRom(p0.base, p1.base, p2.base, p3.base, t: t)
                    let tip = Self.catmullRom(p0.tip, p1.tip, p2.tip, p3.tip, t: t)
                    curveBuffer.append((b, tip))
                }
            }
            curveBuffer.append(samples[rawCount - 1])

            let segCount = min(maxSegments, curveBuffer.count - 1)
            activeSegmentCount = segCount
            guard segCount > 0 else {
                node.isHidden = true
                return
            }
            node.isHidden = false
            for i in 0..<maxSegments {
                let seg = segments[i]
                guard i < segCount else {
                    seg.node.isHidden = true
                    continue
                }
                let u0 = Float(i) / Float(segCount)
                let u1 = Float(i + 1) / Float(segCount)
                let uMid = 0.5 * (u0 + u1)
                let taper0 = max(0.18, pow(u0, 0.55))
                let taper1 = max(0.18, pow(u1, 0.55))
                let s0 = curveBuffer[i]
                let s1 = curveBuffer[i + 1]
                let b0 = simd_mix(s0.tip, s0.base, SIMD3<Float>(repeating: taper0))
                let b1 = simd_mix(s1.tip, s1.base, SIMD3<Float>(repeating: taper1))
                // Overlap adjacent quads (1.28x) alongside radial X feathering for a seamless continuous silk ribbon!
                let vU = (((b1 + s1.tip) - (b0 + s0.tip)) * 0.5) * 1.28
                // Point local +Y (SceneKit uv.y = 0) toward hilt and local -Y (uv.y = 1, razor hot-core!) onto BLADE TIP!
                let vV = ((b0 + b1) - (s0.tip + s1.tip)) * 0.5
                let center = (b0 + s0.tip + b1 + s1.tip) * 0.25
                let crossN = simd_cross(vU, vV)
                let vN = simd_length_squared(crossN) > 1e-8 ? simd_normalize(crossN) : SIMD3<Float>(0, 0, 1)
                seg.node.simdTransform = simd_float4x4(
                    columns: (
                        SIMD4<Float>(vU, 0),
                        SIMD4<Float>(vV, 0),
                        SIMD4<Float>(vN, 0),
                        SIMD4<Float>(center, 1)
                    )
                )
                let env = Self.smoothstep(0.0, 0.34, uMid) * (1.0 - Self.smoothstep(0.95, 1.0, uMid))
                let alpha = lastTintRGBA.w * env * fadeAlpha
                seg.material.setValue(NSValue(scnVector4: SCNVector4(lastTintRGBA.x, lastTintRGBA.y, lastTintRGBA.z, alpha)), forKey: "vfxTint")
                seg.material.setValue(NSNumber(value: lastHdrBoost), forKey: "vfxHdrBoost")
                seg.node.isHidden = false
            }
        }
    }

    /// Restrained atmospheric hero aura: permanently attached particle emitters updated in-place
    /// (ZERO removeAllParticleSystems/addParticleSystem pipeline rebuilds during combat!).
    @MainActor
    private final class AuraEmitter {
        let node = SCNNode()
        private let wispSystem = SCNParticleSystem()
        private let emberSystem = SCNParticleSystem()
        var currentKind: AuraKind = .none

        enum AuraKind: Equatable {
            case none, shogunShadow, shogunCataclysm, shogunCharge
            case emperorBeast
            case inquisitorLight, nonnaFlame, nonnaEmber
            case midnightShift, midnightBlink, midnightShadow
        }

        init() {
            node.isHidden = true
            wispSystem.birthRate = 0
            wispSystem.particleImage = DuelProceduralVFXAssets.smokeWisp
            wispSystem.particleLifeSpan = 0.38
            wispSystem.particleLifeSpanVariation = 0.12
            wispSystem.particleSize = 0.14
            wispSystem.particleSizeVariation = 0.05
            wispSystem.particleVelocity = 0.55
            wispSystem.particleVelocityVariation = 0.18
            wispSystem.spreadingAngle = 22
            wispSystem.emittingDirection = SCNVector3(0, 1, 0)
            wispSystem.emitterShape = SCNCylinder(radius: 0.24, height: 1.05)
            wispSystem.blendMode = .alpha
            wispSystem.isLightingEnabled = false
            wispSystem.isAffectedByGravity = false
            wispSystem.loops = true

            emberSystem.birthRate = 0
            emberSystem.particleImage = DuelProceduralVFXAssets.sparkNeedle
            emberSystem.particleLifeSpan = 0.36
            emberSystem.particleLifeSpanVariation = 0.10
            emberSystem.particleSize = 0.024
            emberSystem.particleSizeVariation = 0.008
            emberSystem.particleVelocity = 0.90
            emberSystem.particleVelocityVariation = 0.28
            emberSystem.spreadingAngle = 24
            emberSystem.emittingDirection = SCNVector3(0, 1, 0)
            emberSystem.emitterShape = SCNCylinder(radius: 0.26, height: 1.15)
            emberSystem.stretchFactor = 0.014
            emberSystem.blendMode = .additive
            emberSystem.isLightingEnabled = false
            emberSystem.isAffectedByGravity = false
            emberSystem.loops = true

            // Attach once at load time so form swaps never stall SceneKit's particle renderer.
            node.addParticleSystem(wispSystem)
            node.addParticleSystem(emberSystem)
        }

        func update(kind: AuraKind, position: SCNVector3) {
            node.position = position
            guard kind != currentKind else { return }
            currentKind = kind
            guard kind != .none else {
                wispSystem.birthRate = 0
                emberSystem.birthRate = 0
                node.isHidden = true
                return
            }
            node.isHidden = false
            switch kind {
            case .none:
                break
            case .shogunShadow:
                wispSystem.particleColor = UIColor(red: 0.06, green: 0.12, blue: 0.20, alpha: 0.26)
                wispSystem.birthRate = 7; wispSystem.particleSize = 0.16
                emberSystem.particleColor = UIColor(red: 0.42, green: 0.82, blue: 1.0, alpha: 0.68)
                emberSystem.birthRate = 6; emberSystem.particleSize = 0.024
            case .emperorBeast:
                wispSystem.particleColor = UIColor(red: 0.10, green: 0.05, blue: 0.22, alpha: 0.28)
                wispSystem.birthRate = 9; wispSystem.particleSize = 0.18
                emberSystem.particleColor = UIColor(red: 0.58, green: 0.38, blue: 1.0, alpha: 0.72)
                emberSystem.birthRate = 7; emberSystem.particleSize = 0.026
            case .shogunCataclysm:
                wispSystem.particleColor = UIColor(red: 0.18, green: 0.04, blue: 0.06, alpha: 0.28)
                wispSystem.birthRate = 8; wispSystem.particleSize = 0.17
                emberSystem.particleColor = UIColor(red: 0.96, green: 0.32, blue: 0.22, alpha: 0.72)
                emberSystem.birthRate = 7; emberSystem.particleSize = 0.026
            case .shogunCharge:
                wispSystem.particleColor = UIColor(red: 0.22, green: 0.18, blue: 0.14, alpha: 0.16)
                wispSystem.birthRate = 5; wispSystem.particleSize = 0.14
                emberSystem.particleColor = UIColor(red: 0.96, green: 0.80, blue: 0.46, alpha: 0.62)
                emberSystem.birthRate = 6; emberSystem.particleSize = 0.022
            case .inquisitorLight:
                wispSystem.particleColor = UIColor(red: 0.96, green: 0.88, blue: 0.62, alpha: 0.14)
                wispSystem.birthRate = 6; wispSystem.particleSize = 0.15
                emberSystem.particleColor = UIColor(red: 1.0, green: 0.88, blue: 0.44, alpha: 0.64)
                emberSystem.birthRate = 6; emberSystem.particleSize = 0.024
            case .nonnaFlame:
                wispSystem.particleColor = UIColor(red: 0.16, green: 0.09, blue: 0.05, alpha: 0.24)
                wispSystem.birthRate = 7; wispSystem.particleSize = 0.16
                emberSystem.particleColor = UIColor(red: 0.96, green: 0.48, blue: 0.16, alpha: 0.70)
                emberSystem.birthRate = 7; emberSystem.particleSize = 0.024
            case .nonnaEmber:
                wispSystem.particleColor = UIColor(red: 0.16, green: 0.11, blue: 0.08, alpha: 0.16)
                wispSystem.birthRate = 5; wispSystem.particleSize = 0.13
                emberSystem.particleColor = UIColor(red: 0.92, green: 0.56, blue: 0.24, alpha: 0.58)
                emberSystem.birthRate = 5; emberSystem.particleSize = 0.022
            case .midnightShift:
                wispSystem.particleColor = UIColor(red: 0.04, green: 0.07, blue: 0.14, alpha: 0.26)
                wispSystem.birthRate = 7; wispSystem.particleSize = 0.16
                emberSystem.particleColor = UIColor(red: 0.48, green: 0.78, blue: 0.94, alpha: 0.58)
                emberSystem.birthRate = 5; emberSystem.particleSize = 0.022
            case .midnightBlink:
                wispSystem.particleColor = UIColor(red: 0.08, green: 0.12, blue: 0.18, alpha: 0.20)
                wispSystem.birthRate = 5; wispSystem.particleSize = 0.14
                emberSystem.particleColor = UIColor(red: 0.64, green: 0.84, blue: 0.96, alpha: 0.62)
                emberSystem.birthRate = 5; emberSystem.particleSize = 0.022
            case .midnightShadow:
                wispSystem.particleColor = UIColor(red: 0.04, green: 0.06, blue: 0.14, alpha: 0.26)
                wispSystem.birthRate = 7; wispSystem.particleSize = 0.16
                emberSystem.particleColor = UIColor(red: 0.44, green: 0.76, blue: 0.94, alpha: 0.64)
                emberSystem.birthRate = 6; emberSystem.particleSize = 0.024
            }
        }
    }

    init(parent: SCNNode) {
        DuelProceduralVFXAssets.prepare()
        root.name = "duel.original.vfx"
        parent.addChildNode(root)

        // Configure shared debris & pre-compiled Metal shader template materials FIRST so all pools clone once at load.
        debrisLightMat.lightingModel = .physicallyBased
        debrisLightMat.diffuse.contents = UIColor(red: 0.25, green: 0.23, blue: 0.21, alpha: 1)
        debrisLightMat.roughness.contents = NSNumber(value: Float(0.94))
        debrisLightMat.metalness.contents = NSNumber(value: Float(0.0))

        debrisShadowMat.lightingModel = .physicallyBased
        debrisShadowMat.diffuse.contents = UIColor(red: 0.12, green: 0.11, blue: 0.20, alpha: 1)
        debrisShadowMat.roughness.contents = NSNumber(value: Float(0.94))
        debrisShadowMat.metalness.contents = NSNumber(value: Float(0.0))

        func configureShaderTemplate(_ mat: SCNMaterial, texture: UIImage, fragment: String) {
            mat.diffuse.contents = texture
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.transparencyMode = .aOne
            mat.blendMode = .add
            mat.writesToDepthBuffer = false
            mat.shaderModifiers = [.fragment: fragment]
            mat.setValue(NSValue(scnVector4: SCNVector4(1, 1, 1, 0.01)), forKey: "vfxTint")
            mat.setValue(NSNumber(value: Float(0)), forKey: "vfxProgress")
            mat.setValue(NSNumber(value: Float(1.0)), forKey: "vfxHdrBoost")
            mat.setValue(NSNumber(value: Float(0.01)), forKey: "vfxOpacity")
        }
        configureShaderTemplate(rippleTemplateMat, texture: DuelProceduralVFXAssets.shockRipple, fragment: DuelVFXShaders.shockRippleFragment)
        configureShaderTemplate(crescentTemplateMat, texture: DuelProceduralVFXAssets.slashCrescent, fragment: DuelVFXShaders.crescentSlashFragment)
        configureShaderTemplate(hdrGlowTemplateMat, texture: DuelProceduralVFXAssets.impactCross, fragment: DuelVFXShaders.hdrGlowFragment)
        configureShaderTemplate(skyBeamTemplateMat, texture: DuelProceduralVFXAssets.energyBeam, fragment: DuelVFXShaders.godRayBeamFragment)
        configureShaderTemplate(bladeRibbonTemplateMat, texture: DuelProceduralVFXAssets.razorRibbon, fragment: DuelVFXShaders.bladeRibbonFragment)

        // Pool 1: 64 pre-allocated billboard spark needles (ZERO SCNParticleSystem attach/detach stalls!)
        sparkPool.reserveCapacity(64)
        for _ in 0..<64 {
            let mat = SCNMaterial()
            mat.diffuse.contents = DuelProceduralVFXAssets.sparkNeedle
            mat.multiply.contents = UIColor.white
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.transparencyMode = .aOne
            mat.blendMode = .add
            mat.writesToDepthBuffer = false
            let plane = SCNPlane(width: 0.044, height: 0.28)
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 21
            node.isHidden = true
            root.addChildNode(node)
            sparkPool.append(SparkBurstSlot(node: node, material: mat))
        }

        // Pool 2: 16 pre-allocated soft smoke/energy wisps
        wispPool.reserveCapacity(16)
        for _ in 0..<16 {
            let mat = SCNMaterial()
            mat.diffuse.contents = DuelProceduralVFXAssets.smokeWisp
            mat.multiply.contents = UIColor.white
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.transparencyMode = .aOne
            mat.blendMode = .alpha
            mat.writesToDepthBuffer = false
            let plane = SCNPlane(width: 1.0, height: 1.0)
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 15
            node.isHidden = true
            root.addChildNode(node)
            wispPool.append(PuffBurstSlot(node: node, material: mat))
        }

        // Pool 3: 16 pre-allocated courtyard stone dust puffs
        dustPool.reserveCapacity(16)
        for _ in 0..<16 {
            let mat = SCNMaterial()
            mat.diffuse.contents = DuelProceduralVFXAssets.dustCloud
            mat.multiply.contents = UIColor.white
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.transparencyMode = .aOne
            mat.blendMode = .alpha
            mat.writesToDepthBuffer = false
            let plane = SCNPlane(width: 1.0, height: 1.0)
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 14
            node.isHidden = true
            root.addChildNode(node)
            dustPool.append(PuffBurstSlot(node: node, material: mat))
        }

        // Pool 4: 6 pre-allocated crescent slash arcs
        crescentPool.reserveCapacity(6)
        for _ in 0..<6 {
            let plane = SCNPlane(width: 1.24, height: 1.24)
            let mat = (crescentTemplateMat.copy() as? SCNMaterial) ?? SCNMaterial()
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 18
            node.isHidden = true
            root.addChildNode(node)
            crescentPool.append(CrescentSlot(node: node, material: mat))
        }

        // Pool 5: 10 pre-allocated shockwave ripples
        ripplePool.reserveCapacity(10)
        for _ in 0..<10 {
            let plane = SCNPlane(width: 1.0, height: 1.0)
            let mat = (rippleTemplateMat.copy() as? SCNMaterial) ?? SCNMaterial()
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 17
            node.isHidden = true
            root.addChildNode(node)
            ripplePool.append(RippleSlot(node: node, material: mat))
        }

        // Pool 6: 14 pre-allocated impact crosses & slash streaks (unit plane scaled per spawn)
        impactFlashPool.reserveCapacity(14)
        for _ in 0..<14 {
            let plane = SCNPlane(width: 1.0, height: 1.0)
            let mat = (hdrGlowTemplateMat.copy() as? SCNMaterial) ?? SCNMaterial()
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 20
            node.isHidden = true
            root.addChildNode(node)
            impactFlashPool.append(ImpactFlashSlot(node: node, material: mat))
        }

        // Pool 7: 4 pre-allocated shadow-fissure lightning arcs
        lightningPool.reserveCapacity(4)
        for _ in 0..<4 {
            let plane = SCNPlane(width: 0.36, height: 1.25)
            let mat = (hdrGlowTemplateMat.copy() as? SCNMaterial) ?? SCNMaterial()
            mat.diffuse.contents = DuelProceduralVFXAssets.lightningArc
            plane.materials = [mat]
            let node = SCNNode(geometry: plane)
            node.castsShadow = false
            node.renderingOrder = 19
            node.isHidden = true
            root.addChildNode(node)
            lightningPool.append(LightningSlot(node: node, material: mat))
        }

        // Pool 8: 3 pre-allocated volumetric sky pillars
        skyBeamPool.reserveCapacity(3)
        for _ in 0..<3 {
            let container = SCNNode()
            container.isHidden = true
            var mats: [SCNMaterial] = []
            for angle in [Float(0), Float.pi * 0.35] {
                let plane = SCNPlane(width: 0.68, height: 4.0)
                let mat = (skyBeamTemplateMat.copy() as? SCNMaterial) ?? SCNMaterial()
                plane.materials = [mat]
                mats.append(mat)
                let n = SCNNode(geometry: plane)
                n.eulerAngles = SCNVector3(0, angle, 0)
                n.castsShadow = false
                n.renderingOrder = 17
                container.addChildNode(n)
            }
            root.addChildNode(container)
            skyBeamPool.append(SkyBeamSlot(node: container, materials: mats))
        }

        // Pool 9: 18 pre-allocated zero-chamfer stone debris chips (12 tris each, ZERO combat allocation)
        debrisPool.reserveCapacity(18)
        for _ in 0..<18 {
            let box = SCNBox(width: 0.024, height: 0.016, length: 0.022, chamferRadius: 0)
            box.materials = [debrisLightMat]
            let node = SCNNode(geometry: box)
            node.castsShadow = false
            node.isHidden = true
            root.addChildNode(node)
            debrisPool.append(DebrisSlot(node: node, box: box))
        }

        // Tasteful localized rim accent light (NEVER bleaches the stage floor; hidden when idle!)
        let light = SCNLight()
        light.type = .omni
        light.intensity = 0
        light.attenuationStartDistance = 0.6
        light.attenuationEndDistance = 2.8
        flashLightNode.light = light
        flashLightNode.isHidden = true
        root.addChildNode(flashLightNode)

        for i in 0..<2 {
            let aura = AuraEmitter()
            root.addChildNode(aura.node)
            fighterAuras[i] = aura

            // Light's Will 2nd sky-smite ornate rotating floor sigil (NO torus!)
            let sigilPlane = SCNPlane(width: 1.35, height: 1.35)
            let sigilMat = Self.makeHDRGlowMaterial(
                texture: DuelProceduralVFXAssets.crusaderSigil,
                color: UIColor(red: 1.0, green: 0.86, blue: 0.30, alpha: 1),
                hdrBoost: 1.75
            )
            sigilPlane.materials = [sigilMat]
            let echoNode = SCNNode(geometry: sigilPlane)
            echoNode.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            echoNode.castsShadow = false
            echoNode.renderingOrder = 12
            echoNode.isHidden = true
            root.addChildNode(echoNode)
            salvationEchoMarkers[i] = (echoNode, sigilMat)

            var pair: [BladeRibbon] = []
            for _ in 0..<2 {
                let ribbon = BladeRibbon()
                root.addChildNode(ribbon.node)
                pair.append(ribbon)
            }
            bladeRibbons.append(pair)

            // Shadow Fight style unblockable telegraph: a crisp crimson lens glint during startup
            let glintPlane = SCNPlane(width: 0.72, height: 0.72)
            let glintMat = Self.makeHDRGlowMaterial(
                texture: DuelProceduralVFXAssets.impactCross,
                color: UIColor(red: 1.0, green: 0.18, blue: 0.12, alpha: 1),
                hdrBoost: 1.95
            )
            glintPlane.materials = [glintMat]
            let glintNode = SCNNode(geometry: glintPlane)
            glintNode.castsShadow = false
            glintNode.renderingOrder = 30
            glintNode.isHidden = true
            let billboard = SCNBillboardConstraint()
            billboard.freeAxes = .all
            glintNode.constraints = [billboard]
            root.addChildNode(glintNode)
            telegraphGlints[i] = (glintNode, glintMat)
        }

        // Sub-pixel invisible prewarm proxy forces Metal PSO compilation on frame 0 before any strike lands,
        // then hides permanently after 2 rendered frames so it incurs zero ongoing draw cost!
        shaderPrewarmNode.name = "duel.vfx.shaderPrewarm"
        shaderPrewarmNode.position = SCNVector3(5.0, 0.02, 0.0)
        shaderPrewarmNode.opacity = 0.002
        for mat in [rippleTemplateMat, crescentTemplateMat, hdrGlowTemplateMat, skyBeamTemplateMat, bladeRibbonTemplateMat, debrisLightMat, debrisShadowMat] {
            let p = SCNPlane(width: 0.004, height: 0.004)
            p.materials = [mat]
            let n = SCNNode(geometry: p)
            n.castsShadow = false
            shaderPrewarmNode.addChildNode(n)
        }
        root.addChildNode(shaderPrewarmNode)
    }

    func reset() {
        for idx in sparkPool.indices { sparkPool[idx].active = false; sparkPool[idx].node.isHidden = true }
        for idx in wispPool.indices { wispPool[idx].active = false; wispPool[idx].node.isHidden = true }
        for idx in dustPool.indices { dustPool[idx].active = false; dustPool[idx].node.isHidden = true }
        for idx in crescentPool.indices { crescentPool[idx].active = false; crescentPool[idx].node.isHidden = true }
        for idx in ripplePool.indices { ripplePool[idx].active = false; ripplePool[idx].node.isHidden = true }
        for idx in impactFlashPool.indices { impactFlashPool[idx].active = false; impactFlashPool[idx].node.isHidden = true }
        for idx in lightningPool.indices { lightningPool[idx].active = false; lightningPool[idx].node.isHidden = true }
        for idx in skyBeamPool.indices { skyBeamPool[idx].active = false; skyBeamPool[idx].node.isHidden = true }
        for idx in debrisPool.indices { debrisPool[idx].active = false; debrisPool[idx].node.isHidden = true }
        flashTicks = 0
        flashLightNode.light?.intensity = 0
        flashLightNode.isHidden = true
        lastAttackKeys = [nil, nil]
        lastTrailAttackKeys = [nil, nil]
        lastBladeTrailTick = -1
        lastHitStopForTrails = 0
        hasLiveBladeSegments = [false, false]
        latestBladeFocusPoints = [nil, nil]
        previousKnockdown = [0, 0]
        previousAirborne = [false, false]
        previousCompanionPhase = [.follow, .follow]
        for pair in bladeRibbons { for r in pair { r.clear() } }
        for aura in fighterAuras.values { aura.update(kind: .none, position: SCNVector3Zero) }
        for marker in salvationEchoMarkers.values { marker.node.isHidden = true }
        for glint in telegraphGlints.values { glint.node.isHidden = true }
    }

    func shutdown() {
        reset()
        root.removeFromParentNode()
        sparkPool.removeAll()
        wispPool.removeAll()
        dustPool.removeAll()
        crescentPool.removeAll()
        ripplePool.removeAll()
        impactFlashPool.removeAll()
        lightningPool.removeAll()
        skyBeamPool.removeAll()
        debrisPool.removeAll()
        bladeRibbons.removeAll()
        fighterAuras.removeAll()
        salvationEchoMarkers.removeAll()
        telegraphGlints.removeAll()
    }

    /// SF4-authentic blade ribbon palette per hero (bold forged steel normally; hero signature energy when enhanced).
    private func heroEnergyColor(_ hero: DuelGame.Hero, enhanced: Bool = false) -> UIColor {
        if enhanced {
            switch hero {
            case .wuYong: return UIColor(red: 0.28, green: 0.86, blue: 1.0, alpha: 0.86)  // Shogun ice-cyan / crimson-shadow
            case .liu:    return UIColor(red: 0.64, green: 0.32, blue: 1.0, alpha: 0.88)  // Emperor / Shadow Beast void-violet
            case .gale:   return UIColor(red: 0.20, green: 0.88, blue: 1.0, alpha: 0.86)  // Legion King spectral cyan
            case .ember:  return UIColor(red: 1.0, green: 0.82, blue: 0.26, alpha: 0.88)  // Monkey King imperial gold
            }
        }
        switch hero {
        case .wuYong: return UIColor(red: 0.86, green: 0.90, blue: 0.96, alpha: 0.68)
        case .liu:    return UIColor(red: 0.82, green: 0.72, blue: 0.96, alpha: 0.72)
        case .gale:   return UIColor(red: 0.84, green: 0.90, blue: 0.96, alpha: 0.68)
        case .ember:  return UIColor(red: 0.96, green: 0.86, blue: 0.54, alpha: 0.72)
        }
    }

    /// Zero-allocation ballistic spark needle burst from pre-warmed billboard pool.
    private func emitSparks(at position: SCNVector3, color: UIColor, count: CGFloat,
                            speed: CGFloat = 5.4, size: CGFloat = 0.08,
                            spread: CGFloat = 110, direction: SCNVector3 = SCNVector3(0, 1, 0)) {
        guard !sparkPool.isEmpty else { return }
        let spawnCount = min(22, max(6, Int((count * 0.68).rounded())))
        let baseDir = SIMD3<Float>(direction.x, direction.y, direction.z)
        let baseAngle = atan2(baseDir.y, abs(baseDir.x) > 0.01 ? baseDir.x : 0.001)
        let spreadRad = Float(min(spread, 155)) * .pi / 180.0
        let sizeScale = max(0.65, min(1.65, Float(size) / 0.064))
        let baseSpeed = min(7.8, Float(speed) * 0.94)
        for _ in 0..<spawnCount {
            let idx = sparkCursor
            sparkCursor = (sparkCursor + 1) % sparkPool.count
            let angle = baseAngle + (nextUnitFloat() - 0.5) * spreadRad
            let spd = baseSpeed * (0.62 + nextUnitFloat() * 0.68)
            let vx = cos(angle) * spd
            let vy = sin(angle) * spd
            let vz = (nextUnitFloat() - 0.5) * 1.4
            let sx = sizeScale * (0.78 + nextUnitFloat() * 0.45)
            let sy = sizeScale * (0.90 + nextUnitFloat() * 0.70)
            sparkPool[idx].active = true
            sparkPool[idx].velocity = SIMD3<Float>(vx, vy, vz)
            sparkPool[idx].baseScaleX = sx
            sparkPool[idx].baseScaleY = sy
            sparkPool[idx].age = 0
            sparkPool[idx].duration = 10 + Int(nextUnitFloat() * 6.0)
            sparkPool[idx].material.multiply.contents = color
            let node = sparkPool[idx].node
            node.position = position
            node.eulerAngles = SCNVector3(0, 0, atan2(vy, vx) - .pi * 0.5)
            node.scale = SCNVector3(sx, sy, 1)
            node.opacity = 1.0
            node.isHidden = false
        }
    }

    /// Zero-allocation soft smoke/energy wisp burst from pre-warmed billboard pool.
    private func emitWisps(at position: SCNVector3, color: UIColor, count: CGFloat,
                           size: CGFloat = 0.30, speed: CGFloat = 1.9, life: CGFloat = 0.40,
                           spread: CGFloat = 135, direction: SCNVector3 = SCNVector3(0, 1, 0)) {
        guard !wispPool.isEmpty else { return }
        let spawnCount = min(4, max(2, Int((count * 0.22).rounded())))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let tint = UIColor(red: r, green: g, blue: b, alpha: 1.0)
        let maxAlpha = Float(min(0.30, max(0.14, a * 0.48)))
        let startSc = max(0.14, min(0.28, Float(size) * 0.56))
        let baseSpd = min(1.45, Float(speed) * 0.60)
        let dur = max(12, min(22, Int((Double(life) * 44.0).rounded())))
        let baseAngle = atan2(direction.y, direction.x)
        let spreadRad = Float(min(spread, 130)) * .pi / 180.0
        for _ in 0..<spawnCount {
            let idx = wispCursor
            wispCursor = (wispCursor + 1) % wispPool.count
            let angle = baseAngle + (nextUnitFloat() - 0.5) * spreadRad
            let spd = baseSpd * (0.65 + nextUnitFloat() * 0.60)
            wispPool[idx].active = true
            wispPool[idx].velocity = SIMD3<Float>(cos(angle) * spd, max(0.25, sin(angle) * spd), (nextUnitFloat() - 0.5) * 0.45)
            wispPool[idx].gravity = 0
            wispPool[idx].startScale = startSc
            wispPool[idx].endScale = startSc * (1.75 + nextUnitFloat() * 0.45)
            wispPool[idx].maxAlpha = maxAlpha
            wispPool[idx].age = 0
            wispPool[idx].duration = dur
            wispPool[idx].material.multiply.contents = tint
            let node = wispPool[idx].node
            node.position = SCNVector3(position.x + (nextUnitFloat() - 0.5) * 0.16,
                                       position.y + (nextUnitFloat() - 0.5) * 0.14,
                                       position.z)
            node.eulerAngles = SCNVector3(0, 0, nextUnitFloat() * .pi * 2)
            node.scale = SCNVector3(startSc, startSc, 1)
            node.opacity = CGFloat(maxAlpha)
            node.isHidden = false
        }
    }

    /// Subtle, floor-hugging stone courtyard dust puff from pre-warmed billboard pool (ZERO particle stalls).
    private func emitGroundDust(atX fx: Float, isShadow: Bool, count: CGFloat = 14,
                                size: CGFloat = 0.38, speed: CGFloat = 1.65,
                                direction: SCNVector3 = SCNVector3(0, 1, 0)) {
        guard !dustPool.isEmpty else { return }
        let spawnCount = min(4, max(2, Int((count * 0.24).rounded())))
        let tint = isShadow
            ? UIColor(red: 0.10, green: 0.09, blue: 0.20, alpha: 1.0)
            : UIColor(red: 0.78, green: 0.72, blue: 0.62, alpha: 1.0)
        let maxAlpha: Float = isShadow ? 0.26 : 0.22
        let startSc = max(0.14, min(0.28, Float(size) * 0.50))
        let baseSpd = min(1.25, Float(speed) * 0.56)
        let dirX = direction.x
        for _ in 0..<spawnCount {
            let idx = dustCursor
            dustCursor = (dustCursor + 1) % dustPool.count
            let vx = (abs(dirX) > 0.1 ? dirX * baseSpd : (nextUnitFloat() - 0.5) * 2.0 * baseSpd) * (0.7 + nextUnitFloat() * 0.5)
            let vy = (0.35 + nextUnitFloat() * 0.42) * baseSpd
            let vz = (nextUnitFloat() - 0.5) * 0.38
            dustPool[idx].active = true
            dustPool[idx].velocity = SIMD3<Float>(vx, vy, vz)
            dustPool[idx].gravity = -2.0
            dustPool[idx].startScale = startSc
            dustPool[idx].endScale = startSc * (1.85 + nextUnitFloat() * 0.45)
            dustPool[idx].maxAlpha = maxAlpha
            dustPool[idx].age = 0
            dustPool[idx].duration = 16 + Int(nextUnitFloat() * 6.0)
            let dustTex = isShadow ? DuelProceduralVFXAssets.smokeWisp : DuelProceduralVFXAssets.dustCloud
            if (dustPool[idx].material.diffuse.contents as AnyObject?) !== dustTex {
                dustPool[idx].material.diffuse.contents = dustTex
            }
            dustPool[idx].material.multiply.contents = tint
            let node = dustPool[idx].node
            node.position = SCNVector3(fx + (nextUnitFloat() - 0.5) * 0.18, 0.08, 0.14 + (nextUnitFloat() - 0.5) * 0.10)
            node.eulerAngles = SCNVector3(0, 0, nextUnitFloat() * .pi * 2)
            node.scale = SCNVector3(startSc, startSc, 1)
            node.opacity = CGFloat(maxAlpha)
            node.isHidden = false
        }
    }

    /// Spawns tumbling 3D weathered basalt stone chips from pre-warmed zero-chamfer debris pool.
    private func spawnDebrisBurst(atX fx: Float, count: Int = 8, isShadow: Bool = false) {
        guard !debrisPool.isEmpty else { return }
        let clamped = min(count, 10)
        let mat = isShadow ? debrisShadowMat : debrisLightMat
        for k in 0..<clamped {
            let idx = debrisCursor
            debrisCursor = (debrisCursor + 1) % debrisPool.count
            let phase = Float(k) * 1.37 + fx * 3.1
            let sx = 0.72 + 0.65 * abs(sin(phase * 1.9))
            let sy = 0.68 + 0.65 * abs(cos(phase * 2.3))
            let sz = 0.72 + 0.65 * abs(sin(phase * 3.1))
            let spreadAngle = (Float(k) / Float(max(1, clamped - 1)) - 0.5) * 2.2
            let offsetX = spreadAngle * 0.18
            let offsetZ = sin(phase * 2.7) * 0.20
            let vx = spreadAngle * (1.4 + 1.0 * abs(cos(phase)))
            let vy: Float = 1.8 + 1.4 * abs(sin(phase * 1.7))
            let vz = sin(phase * 2.1) * 0.9
            let spin = SIMD3<Float>(sin(phase) * 0.28, cos(phase * 1.4) * 0.30, sin(phase * 2.1) * 0.26)
            if debrisPool[idx].box.firstMaterial !== mat {
                debrisPool[idx].box.materials = [mat]
            }
            debrisPool[idx].active = true
            debrisPool[idx].velocity = SIMD3<Float>(vx, vy, vz)
            debrisPool[idx].spin = spin
            debrisPool[idx].age = 0
            debrisPool[idx].duration = 26
            let node = debrisPool[idx].node
            node.position = SCNVector3(fx + offsetX, 0.06, offsetZ)
            node.scale = SCNVector3(sx, sy, sz)
            node.eulerAngles = SCNVector3(phase, phase * 0.7, phase * 1.3)
            node.opacity = 1.0
            node.isHidden = false
        }
    }

    /// Spawn a crisp expanding shockwave ring from pre-warmed ripple pool (ZERO allocations).
    private func spawnRipple(at position: SCNVector3, color: UIColor, texture: UIImage? = nil,
                             startScale: Float = 0.24, maxScale: Float = 1.15,
                             duration: Int = 9, vertical: Bool = true,
                             hdrBoost: Float = 0.95, spinSpeed: Float = 0) {
        guard !ripplePool.isEmpty else { return }
        let idx = rippleCursor
        rippleCursor = (rippleCursor + 1) % ripplePool.count
        let mat = ripplePool[idx].material
        let rippleTex = texture ?? DuelProceduralVFXAssets.shockRipple
        if (mat.diffuse.contents as AnyObject?) !== rippleTex {
            mat.diffuse.contents = rippleTex
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let subtleColor = UIColor(red: r, green: g, blue: b, alpha: min(0.76, a * 0.80))
        mat.setValue(NSValue(scnVector4: Self.rgbaVector(subtleColor)), forKey: "vfxTint")
        mat.setValue(NSNumber(value: Float(0)), forKey: "vfxProgress")
        mat.setValue(NSNumber(value: min(hdrBoost, 1.32)), forKey: "vfxHdrBoost")

        let node = ripplePool[idx].node
        node.position = position
        let cappedMax = min(maxScale * 0.92, 2.35)
        node.scale = SCNVector3(startScale, startScale, 1)
        node.eulerAngles = vertical ? SCNVector3Zero : SCNVector3(-Float.pi / 2, 0, 0)
        node.isHidden = false

        ripplePool[idx].active = true
        ripplePool[idx].age = 0
        ripplePool[idx].duration = min(duration, 14)
        ripplePool[idx].startScale = startScale
        ripplePool[idx].maxScale = cappedMax
        ripplePool[idx].vertical = vertical
        ripplePool[idx].spinSpeed = spinSpeed
    }

    /// Spawn a punchy, tightly focused SF4 metallic / shadow impact spark flash from pre-warmed pool.
    private func spawnImpactCross(at position: SCNVector3, color: UIColor, peakScale: Float = 0.64,
                                  duration: Int = 7, roll: Float = 0, hdrBoost: Float = 1.35) {
        guard !impactFlashPool.isEmpty else { return }
        let idx = impactFlashCursor
        impactFlashCursor = (impactFlashCursor + 1) % impactFlashPool.count
        let mat = impactFlashPool[idx].material
        let crossTex = DuelProceduralVFXAssets.impactCross
        if (mat.diffuse.contents as AnyObject?) !== crossTex {
            mat.diffuse.contents = crossTex
        }
        mat.setValue(NSValue(scnVector4: Self.rgbaVector(color)), forKey: "vfxTint")
        mat.setValue(NSNumber(value: min(hdrBoost, 1.34)), forKey: "vfxHdrBoost")

        let node = impactFlashPool[idx].node
        node.position = position
        node.eulerAngles = SCNVector3(0, 0, roll)
        node.scale = SCNVector3(0.22, 0.22, 1)
        node.isHidden = false

        impactFlashPool[idx].active = true
        impactFlashPool[idx].tintRGB = Self.rgbSIMD(color)
        impactFlashPool[idx].baseWidth = 1.0
        impactFlashPool[idx].baseHeight = 1.0
        impactFlashPool[idx].age = 0
        impactFlashPool[idx].duration = min(duration, 9)
        impactFlashPool[idx].peakScale = min(peakScale * 0.72, 0.92)
    }

    /// Spawn a sharp, high-contrast SF4 cleave slash streak from pre-warmed pool.
    private func spawnSlashStreak(at position: SCNVector3, color: UIColor, length: Float = 1.55,
                                  thickness: Float = 0.18, roll: Float = 0.72,
                                  duration: Int = 10, hdrBoost: Float = 1.50) {
        guard !impactFlashPool.isEmpty else { return }
        let idx = impactFlashCursor
        impactFlashCursor = (impactFlashCursor + 1) % impactFlashPool.count
        let mat = impactFlashPool[idx].material
        let streakTex = DuelProceduralVFXAssets.slashStreak
        if (mat.diffuse.contents as AnyObject?) !== streakTex {
            mat.diffuse.contents = streakTex
        }
        mat.setValue(NSValue(scnVector4: Self.rgbaVector(color)), forKey: "vfxTint")
        mat.setValue(NSNumber(value: min(hdrBoost, 1.38)), forKey: "vfxHdrBoost")

        let w = length
        let h = thickness * 0.58
        let node = impactFlashPool[idx].node
        node.position = position
        node.eulerAngles = SCNVector3(0, 0, roll)
        node.scale = SCNVector3(w * 0.36, h * 0.36, 1)
        node.isHidden = false

        impactFlashPool[idx].active = true
        impactFlashPool[idx].tintRGB = Self.rgbSIMD(color)
        impactFlashPool[idx].baseWidth = w
        impactFlashPool[idx].baseHeight = h
        impactFlashPool[idx].age = 0
        impactFlashPool[idx].duration = min(duration, 10)
        impactFlashPool[idx].peakScale = 1.04
    }

    /// Spawn a crisp steel or electric-shadow swing crescent arc from pre-warmed pool.
    private func spawnCrescent(at position: SCNVector3, color: UIColor, facing: Float,
                               basePitch: Float, sweepPitch: Float,
                               startScale: Float = 0.92, endScale: Float = 1.26,
                               duration: Int = 10, hdrBoost: Float = 1.45) {
        guard !crescentPool.isEmpty else { return }
        let idx = crescentCursor
        crescentCursor = (crescentCursor + 1) % crescentPool.count
        let mat = crescentPool[idx].material
        mat.setValue(NSValue(scnVector4: Self.rgbaVector(color)), forKey: "vfxTint")
        mat.setValue(NSNumber(value: Float(0)), forKey: "vfxProgress")
        mat.setValue(NSNumber(value: min(hdrBoost, 1.65)), forKey: "vfxHdrBoost")

        let node = crescentPool[idx].node
        node.position = position
        node.eulerAngles = SCNVector3(0, facing > 0 ? 0 : .pi, basePitch * facing)
        node.scale = SCNVector3(startScale, startScale, 1)
        node.isHidden = false

        crescentPool[idx].active = true
        crescentPool[idx].age = 0
        crescentPool[idx].duration = min(duration, 13)
        crescentPool[idx].basePitch = basePitch
        crescentPool[idx].sweepPitch = sweepPitch
        crescentPool[idx].facing = facing
        crescentPool[idx].startScale = startScale
        crescentPool[idx].endScale = endScale
    }

    /// Spawn a sharp shadow-fissure lightning bolt from pre-warmed pool.
    private func spawnLightning(at position: SCNVector3, color: UIColor, height: Float = 1.25,
                                roll: Float = 0, duration: Int = 8, hdrBoost: Float = 1.50) {
        guard !lightningPool.isEmpty else { return }
        let idx = lightningCursor
        lightningCursor = (lightningCursor + 1) % lightningPool.count
        let mat = lightningPool[idx].material
        mat.setValue(NSValue(scnVector4: Self.rgbaVector(color)), forKey: "vfxTint")
        mat.setValue(NSNumber(value: min(hdrBoost, 1.70)), forKey: "vfxHdrBoost")

        let sc = max(0.4, height / 1.25)
        let node = lightningPool[idx].node
        node.position = position
        node.eulerAngles = SCNVector3(0, 0, roll)
        node.scale = SCNVector3(sc, sc, 1)
        node.isHidden = false

        lightningPool[idx].active = true
        lightningPool[idx].tintRGB = Self.rgbSIMD(color)
        lightningPool[idx].age = 0
        lightningPool[idx].duration = min(duration, 9)
    }

    /// Spawn a dramatic vertical energy pillar from pre-warmed pool.
    private func spawnSkyBeam(atX fx: Float, color: UIColor, width: CGFloat = 0.68, duration: Int = 14) {
        guard !skyBeamPool.isEmpty else { return }
        let idx = skyBeamCursor
        skyBeamCursor = (skyBeamCursor + 1) % skyBeamPool.count
        let tint = Self.rgbaVector(color, alphaOverride: 0.72)
        for mat in skyBeamPool[idx].materials {
            mat.setValue(NSValue(scnVector4: tint), forKey: "vfxTint")
            mat.setValue(NSNumber(value: Float(1.45)), forKey: "vfxHdrBoost")
            mat.setValue(NSNumber(value: Float(0.88)), forKey: "vfxOpacity")
        }
        let widthScale = max(0.35, Float(width * 0.85) / 0.68)
        let container = skyBeamPool[idx].node
        container.position = SCNVector3(fx, 1.90, 0.18)
        container.scale = SCNVector3(widthScale * 0.45, 1, widthScale * 0.45)
        container.isHidden = false

        skyBeamPool[idx].active = true
        skyBeamPool[idx].baseWidthScale = widthScale
        skyBeamPool[idx].age = 0
        skyBeamPool[idx].duration = min(duration, 16)
    }

    private func triggerAccentLight(at position: SCNVector3, color: UIColor, intensity: CGFloat = 340, ticks: Int = 6) {
        let scaled = min(intensity, 520) * 0.68
        flashLightNode.isHidden = false
        flashLightNode.position = SCNVector3(position.x, position.y + 0.35, 1.05)
        flashLightNode.light?.color = color
        flashLightNode.light?.intensity = scaled
        flashPeakIntensity = scaled
        flashTicks = max(flashTicks, min(ticks, 8))
    }

    private func spawnMoveCrescent(fighter: DuelGame.Fighter, move: DuelGame.Move, enhanced: Bool) {
        let isKick = move == .kick || move == .kickForward || move == .kickUp || move == .kickDown || move == .kickBack || move == .wakeupKick
        let isThrowOrRoll = move == .throwForward || move == .throwBack || move.isRoll
        if isThrowOrRoll { return }
        let color = isKick
            ? UIColor(red: 0.90, green: 0.94, blue: 1.0, alpha: 0.42)
            : heroEnergyColor(fighter.hero, enhanced: enhanced)
        let facing = Float(fighter.facing)
        let yOff: Float
        let baseP: Float
        let sweepP: Float
        let scale: Float = isKick ? 0.68 : (move == .heavy || move == .skill2 ? 1.18 : 0.96)
        switch move {
        case .weaponUp, .kickUp:
            yOff = 1.40; baseP = 0.65; sweepP = -1.20
        case .weaponDown, .kickDown, .wakeupKick:
            yOff = 0.46; baseP = -0.35; sweepP = 0.55
        case .heavy, .skill2:
            yOff = 1.16; baseP = -0.80; sweepP = 1.45
        case .inquisitorLightSpin:
            yOff = 1.12; baseP = 0.0; sweepP = 2.6
        default:
            yOff = 1.12; baseP = -0.25; sweepP = 0.80
        }
        let pos = SCNVector3(Float(fighter.x) / 1000 + facing * 0.56, Float(fighter.y) / 1000 + yOff, 0.22)
        spawnCrescent(at: pos, color: color, facing: facing, basePitch: baseP, sweepPitch: sweepP,
                      startScale: scale * 0.80, endScale: scale * 1.10, duration: 10, hdrBoost: isKick ? 1.15 : 1.55)
    }

    private static func isKickOrThrow(_ move: DuelGame.Move) -> Bool {
        switch move {
        case .kick, .kickForward, .kickUp, .kickDown, .kickBack, .wakeupKick, .throwForward, .throwBack,
             .rollForward, .rollBack, .dashForward, .dashBack:
            return true
        default:
            return false
        }
    }

    private func isHeroEnhanced(_ game: DuelGame, index: Int) -> Bool {
        (game.shogunState(index)?.isInShadow == true) ||
        (game.inquisitorState(index)?.isInFormOfLight == true) ||
        (game.nonnaState(index)?.isInFlameForm == true) ||
        (game.midnightState(index)?.isInShadowForm == true) ||
        (game.emperorState(index)?.isBeastForm == true) ||
        (game.legionKingState(index)?.isShadowEmpowered == true) ||
        (game.monkeyKingState(index)?.hasHeavenlyAura == true)
    }

    private func isShadowWorldActive(_ game: DuelGame) -> Bool {
        (0..<game.fighters.count).contains {
            game.shogunState($0)?.isInShadow == true ||
            game.shogunState($0)?.isCataclysm == true ||
            game.midnightState($0)?.isInShadowForm == true ||
            (game.emperorState($0)?.transformBurstTicks ?? 0) > 0 ||
            (game.legionKingState($0)?.reviveAnimTicks ?? 0) > 0
        }
    }

    /// Sample live world-space weapon `(base, tip)` segments from rigged actors every animation tick
    /// to paint sleek SF4-style tapered steel/shadow blade ribbons hugging the moving weapon.
    /// Freezes the glowing arc in mid-air during hit-stop so the slash frames the impact sparks!
    func sampleBladeTrails(game: DuelGame, tick: Int, bladeSegments: [[(base: SIMD3<Float>, tip: SIMD3<Float>)]]) {
        guard game.fighters.count == 2 else { return }
        for i in 0..<2 {
            let segs = bladeSegments.indices.contains(i) ? bladeSegments[i] : []
            if let first = segs.first {
                latestBladeFocusPoints[i] = simd_mix(first.base, first.tip, SIMD3<Float>(repeating: 0.72))
            } else {
                latestBladeFocusPoints[i] = nil
            }
        }
        // Capture the exact impact-frame blade position on the tick hit-stop starts so the glowing
        // ribbon bites ALL THE WAY into the enemy before freezing through the remaining hit-stop frames!
        let hitStopJustStarted = game.hitStop > 0 && lastHitStopForTrails == 0
        lastHitStopForTrails = game.hitStop
        if game.hitStop > 0 && !hitStopJustStarted { return }
        // Deduplicate 120Hz ProMotion redraws that share the same animation tick so arc length stays constant.
        if tick == lastBladeTrailTick && !hitStopJustStarted { return }
        lastBladeTrailTick = tick
        for i in 0..<2 {
            let segs = bladeSegments.indices.contains(i) ? bladeSegments[i] : []
            hasLiveBladeSegments[i] = !segs.isEmpty
            guard bladeRibbons.indices.contains(i) else { continue }
            let f = game.fighters[i]
            var activeBladeSwing = false
            var isImpaleRibbon = false
            let enhanced = isHeroEnhanced(game, index: i)
            var color = heroEnergyColor(f.hero, enhanced: enhanced)
            var hdrBoost: Float = enhanced ? 1.48 : 1.18
            let suppressWuYongUnarmedUppercut = f.hero == .wuYong && f.attack?.move == .weaponUp
            if let attack = f.attack, !Self.isKickOrThrow(attack.move), !suppressWuYongUnarmedUppercut {
                let trailKey = "\(attack.move.rawValue):\(tick - attack.age)"
                if lastTrailAttackKeys[i] != trailKey {
                    lastTrailAttackKeys[i] = trailKey
                    for ribbon in bladeRibbons[i] { ribbon.clear() }
                }
                let isBeast = game.emperorState(i)?.isBeastForm == true
                let data = DuelGame.data(attack.move, hero: f.hero, chargeTicks: attack.chargeTicks, ruleset: game.ruleset, isBeastForm: isBeast)
                let isImpaleFling = f.hero == .wuYong && attack.spawned &&
                    (attack.move == .weaponForward || attack.move == .shogunFierceReprisal)
                let startWin = max(0, data.startup - 4)
                let endWin = data.startup + data.active + 6
                if (attack.age >= startWin && attack.age <= endWin) || isImpaleFling {
                    activeBladeSwing = true
                    isImpaleRibbon = isImpaleFling
                    let signature = attack.move == .shogunFierceReprisal ||
                        attack.move == .shogunDespotism || attack.move == .inquisitorLightSpin ||
                        attack.move == .inquisitorLightUp || attack.move == .inquisitorLightForward ||
                        attack.move == .inquisitorLightDown || attack.move == .midnightRemoval ||
                        attack.move == .emperorTransform || attack.move == .emperorBeastShadowJump ||
                        attack.move == .legionShadowForward || attack.move == .legionShadowDown ||
                        attack.move == .monkeyAscensionPlunge || attack.move == .monkeyHeavenlyPillar ||
                        attack.move == .skill2
                    if isImpaleFling {
                        color = UIColor(red: 1.0, green: 0.28, blue: 0.22, alpha: 0.98)
                        hdrBoost = 1.68
                    } else if game.shogunState(i)?.isCataclysm == true {
                        color = UIColor(red: 1.0, green: 0.24, blue: 0.22, alpha: 0.98)
                        hdrBoost = 1.62
                    } else if data.breaksBlock || (f.parryEmpowerTicks > 0 && !attack.move.isKick) {
                        color = UIColor(red: 1.0, green: 0.34, blue: 0.16, alpha: 0.96)
                        hdrBoost = 1.60
                    } else if game.midnightState(i)?.isNocturneReady == true {
                        color = UIColor(red: 0.62, green: 0.44, blue: 1.0, alpha: 0.96)
                        hdrBoost = 1.56
                    } else if signature || enhanced {
                        color = heroEnergyColor(f.hero, enhanced: true)
                        hdrBoost = 1.56
                    } else if attack.move == .heavy {
                        color = UIColor(red: 1.0, green: 0.88, blue: 0.48, alpha: 0.92)
                        hdrBoost = 1.36
                    }
                }
            } else {
                lastTrailAttackKeys[i] = nil
            }
            for hand in 0..<bladeRibbons[i].count {
                let ribbon = bladeRibbons[i][hand]
                if activeBladeSwing && hand < segs.count {
                    ribbon.push(base: segs[hand].base, tip: segs[hand].tip, color: color,
                                hdrBoost: hdrBoost, bypassVelocityGate: isImpaleRibbon)
                } else {
                    ribbon.fadeTail()
                }
            }
        }
    }

    private func impactPosition(defender: DuelGame.Fighter, z: Float = 0.34) -> SCNVector3 {
        let cx = defender.lastContactX != 0 ? Float(defender.lastContactX) / 1000 : Float(defender.x) / 1000
        let cy = defender.lastContactY > 0 ? Float(defender.lastContactY) / 1000 : Float(defender.y) / 1000 + 1.15
        return SCNVector3(cx, cy, z)
    }

    /// Consume simulation step events & fighter states to drive punchy SF4-authentic combat & skill VFX.
    func consumeStep(_ game: DuelGame, tick: Int) {
        guard game.fighters.count == 2 else { return }
        if !shaderPrewarmNode.isHidden {
            prewarmFrames += 1
            if prewarmFrames >= 2 {
                shaderPrewarmNode.isHidden = true
            }
        }
        let shadowWorld = isShadowWorldActive(game)

        // 0. Chain-snare latch & close-throw clinch onset glints so grabs feel immediately crisp!
        if let slam = game.activeLegionChainSlam(), slam.elapsed == 0 {
            let def = game.fighters[slam.victim]
            let chestPos = SCNVector3(Float(def.x) / 1000, Float(def.y) / 1000 + 1.12, 0.34)
            let spectralCyan = UIColor(red: 0.22, green: 0.90, blue: 1.0, alpha: 1)
            spawnImpactCross(at: chestPos, color: spectralCyan, peakScale: 0.96, duration: 7, roll: 0.35, hdrBoost: 1.75)
            spawnRipple(at: chestPos, color: spectralCyan, startScale: 0.20, maxScale: 1.18, duration: 9, vertical: true, hdrBoost: 1.65)
            emitSparks(at: chestPos, color: spectralCyan, count: 18, speed: 5.6, size: 0.068, spread: 145)
            triggerAccentLight(at: chestPos, color: spectralCyan, intensity: 360, ticks: 5)
        }
        if let activeThrow = game.activeShadowArenaThrow(), activeThrow.elapsed == 0 {
            let atk = game.fighters[activeThrow.attacker]
            let def = game.fighters[activeThrow.victim]
            let clinchPos = SCNVector3(0.5 * (Float(atk.x) + Float(def.x)) / 1000, Float(def.y) / 1000 + 1.18, 0.34)
            let clinchGold = UIColor(red: 1.0, green: 0.86, blue: 0.44, alpha: 1)
            spawnImpactCross(at: clinchPos, color: clinchGold, peakScale: 0.84, duration: 7, roll: 0.25, hdrBoost: 1.55)
            spawnRipple(at: clinchPos, color: clinchGold, startScale: 0.18, maxScale: 1.05, duration: 8, vertical: true, hdrBoost: 1.45)
            emitSparks(at: clinchPos, color: clinchGold, count: 14, speed: 4.8, size: 0.056, spread: 120)
            triggerAccentLight(at: clinchPos, color: clinchGold, intensity: 300, ticks: 5)
        }

        // 1. Trigger footwork ground dust, knockback boot-skid dust, kick wind arcs, and signature skill VFX!
        for i in 0..<2 {
            let f = game.fighters[i]
            let fx = Float(f.x) / 1000
            let fy = Float(f.y) / 1000
            let airborne = f.y > 0

            // Knockdown landing dust cloud + secondary stone ground-bounce puff
            if f.knockdown > 0 && previousKnockdown[i] == 0 {
                emitGroundDust(atX: fx, isShadow: shadowWorld, count: 16, size: 0.42, speed: 1.85)
            } else if f.knockdown == 42 && previousKnockdown[i] > 42 && !airborne {
                emitGroundDust(atX: fx, isShadow: shadowWorld, count: 12, size: 0.36, speed: 1.55)
            }
            // Jump landing dust puff
            if !airborne && previousAirborne[i] {
                emitGroundDust(atX: fx, isShadow: shadowWorld, count: 10, size: 0.30, speed: 1.35)
            }
            // Velocity knockback boot-skid dust trail across the courtyard flagstones!
            if !airborne && abs(f.velocityX) >= 35 && tick % 2 == 0 {
                let slideDir: Float = f.velocityX > 0 ? 1 : -1
                emitGroundDust(atX: fx - slideDir * 0.14, isShadow: shadowWorld, count: 7, size: 0.28, speed: 1.45,
                               direction: SCNVector3(-slideDir * 0.85, 0.55, 0))
            }
            // Low-guard posture fracture sparks warn defender visually before Guard Break!
            if f.guarding && f.guardMeter > 0 && f.guardMeter < 260 && tick % 4 == 0 {
                let warnPos = SCNVector3(fx + Float(f.facing) * 0.24, fy + 1.18, 0.26)
                let fractureAmber = UIColor(red: 1.0, green: 0.42, blue: 0.16, alpha: 0.92)
                emitSparks(at: warnPos, color: fractureAmber, count: 3, speed: 2.2, size: 0.026, spread: 85)
            }
            // Continuous Wu Yong Impale crimson skewer sparks along the Odachi pierce point!
            if f.isImpaled && tick % 2 == 0 {
                let skewerPos: SCNVector3
                if let bladePt = latestBladeFocusPoints[1 - i] {
                    skewerPos = SCNVector3(bladePt.x, bladePt.y, 0.24)
                } else {
                    skewerPos = SCNVector3(fx, fy + 1.10, 0.24)
                }
                let crimsonSpark = UIColor(red: 1.0, green: 0.26, blue: 0.16, alpha: 0.96)
                emitSparks(at: skewerPos, color: crimsonSpark, count: 5, speed: 3.4, size: 0.030, spread: 110)
            }
            previousKnockdown[i] = f.knockdown
            previousAirborne[i] = airborne

            if let shogun = game.shogunState(i) {
                if shogun.companionPhase == .windup && previousCompanionPhase[i] != .windup {
                    let cx = Float(shogun.companionX) / 1000
                    let summonPos = SCNVector3(cx, 1.12, -0.18)
                    let iceCyan = UIColor(red: 0.42, green: 0.88, blue: 1.0, alpha: 0.92)
                    spawnImpactCross(at: summonPos, color: iceCyan, peakScale: 0.72, duration: 7, roll: 0.39, hdrBoost: 1.45)
                    spawnRipple(at: SCNVector3(cx, 0.06, -0.18), color: iceCyan, texture: DuelProceduralVFXAssets.shogunSeal,
                                startScale: 0.28, maxScale: 1.28, duration: 14, vertical: false, hdrBoost: 1.42)
                    emitWisps(at: summonPos, color: UIColor(red: 0.05, green: 0.09, blue: 0.14, alpha: 0.32),
                              count: 6, size: 0.20, speed: 1.2, life: 0.28, spread: 85)
                    emitSparks(at: SCNVector3(fx + Float(f.facing) * 0.20, fy + 1.20, 0.28),
                               color: iceCyan, count: 6, speed: 3.2, size: 0.032, spread: 90)
                    let pan = max(-0.85, min(0.85, (cx - 5.0) * 0.18))
                    DuelOriginalSound.shared.play(.midnightPhase, volume: 0.58, pan: pan, pitchJitter: 0.04)
                }
                previousCompanionPhase[i] = shogun.companionPhase
            } else {
                previousCompanionPhase[i] = .follow
            }

            if let attack = f.attack {
                let isBeast = game.emperorState(i)?.isBeastForm == true
                let data = DuelGame.data(attack.move, hero: f.hero, chargeTicks: attack.chargeTicks, ruleset: game.ruleset, isBeastForm: isBeast)
                let key = "\(attack.move.rawValue):\(tick - attack.age)"
                if (attack.move.isRoll || attack.move == .dashForward || attack.move == .dashBack) && attack.age == 1 {
                    let dashSign: Float = (attack.move == .dashBack || attack.move == .rollBack) ? Float(f.facing) : -Float(f.facing)
                    emitGroundDust(atX: fx, isShadow: shadowWorld, count: 13, size: 0.34, speed: 1.65,
                                   direction: SCNVector3(dashSign * 0.75, 0.72, 0))
                } else if attack.age == 1 && !data.isThrow {
                    // High-readability martial telegraph: Crimson/Cyan glint = Unblockable/Shadow.
                    let facing = Float(f.facing)
                    let fy = Float(f.y) / 1000
                    let glintPos: SCNVector3
                    if let focus = latestBladeFocusPoints[i] {
                        glintPos = SCNVector3(focus.x, focus.y, max(0.32, focus.z + 0.14))
                    } else {
                        glintPos = SCNVector3(fx + facing * 0.24, fy + 1.24, 0.34)
                    }
                    if attack.move.isPhase2Ultimate {
                        let ultCol: UIColor
                        switch attack.move {
                        case .shogunShunGokuSatsu: ultCol = UIColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 0.98)
                        case .legionAbyssJudgement: ultCol = UIColor(red: 0.22, green: 0.92, blue: 1.0, alpha: 0.98)
                        case .monkeySkyShatter: ultCol = UIColor(red: 1.0, green: 0.84, blue: 0.22, alpha: 0.98)
                        case .emperorVoidCataclysm: ultCol = UIColor(red: 0.80, green: 0.28, blue: 1.0, alpha: 0.98)
                        default: ultCol = UIColor(red: 0.42, green: 0.90, blue: 1.0, alpha: 0.98)
                        }
                        let flashCenter = SCNVector3(fx, fy + 1.18, 0.34)
                        spawnSkyBeam(atX: fx, color: ultCol, width: 1.15, duration: 22)
                        spawnImpactCross(at: flashCenter, color: ultCol, peakScale: 1.55, duration: 16, roll: 0.24, hdrBoost: 2.0)
                        spawnImpactCross(at: flashCenter, color: UIColor.white, peakScale: 1.20, duration: 13, roll: -0.54, hdrBoost: 2.0)
                        spawnRipple(at: flashCenter, color: ultCol, startScale: 0.20, maxScale: 2.80, duration: 18, vertical: true, hdrBoost: 1.95)
                        spawnRipple(at: SCNVector3(fx, 0.08, 0.16), color: ultCol, startScale: 0.28, maxScale: 3.10, duration: 20, vertical: false, hdrBoost: 1.95)
                        emitSparks(at: flashCenter, color: ultCol, count: 44, speed: 7.8, size: 0.092, spread: 175)
                        triggerAccentLight(at: flashCenter, color: ultCol, intensity: 720, ticks: 14)
                    } else if data.breaksBlock || data.isShadow {
                        let crimson = data.isShadow
                            ? UIColor(red: 0.42, green: 0.88, blue: 1.0, alpha: 0.96)
                            : UIColor(red: 1.0, green: 0.24, blue: 0.16, alpha: 0.96)
                        spawnImpactCross(at: glintPos, color: crimson, peakScale: 0.82, duration: 9, roll: 0.39, hdrBoost: 1.95)
                        spawnRipple(at: glintPos, color: crimson, startScale: 0.14, maxScale: 1.05, duration: 10, vertical: true, hdrBoost: 1.65)
                    }
                }
                if !data.isThrow && data.armorEnd > data.armorStart && attack.age == max(1, data.armorStart) {
                    // Authentic SF4 Legion Unbreakable steel-white hyper-armor onset ring!
                    let fy = Float(f.y) / 1000
                    let silverSteel = UIColor(red: 0.86, green: 0.93, blue: 1.0, alpha: 0.96)
                    spawnRipple(at: SCNVector3(fx, fy + 1.12, 0.30), color: silverSteel, startScale: 0.24, maxScale: 1.28, duration: 9, vertical: true, hdrBoost: 1.68)
                }
                // Staggered multi-hit SF4 execution VFX bursts throughout Phase-2 Ultimate active frames!
                if attack.move.isPhase2Ultimate {
                    let activeOffset = attack.age - data.startup
                    if activeOffset > 0 && activeOffset < data.active && activeOffset % 4 == 0 {
                        let target = game.fighters[1 - i]
                        let tx = Float(target.x) / 1000
                        let ty = Float(target.y) / 1000 + 1.08
                        let tPos = SCNVector3(tx, ty, 0.34)
                        let fSign = Float(f.facing)
                        let stepIdx = activeOffset / 4
                        switch attack.move {
                        case .shogunShunGokuSatsu:
                            let col = (stepIdx % 2 == 0)
                                ? UIColor(red: 0.24, green: 0.92, blue: 1.0, alpha: 0.98)
                                : UIColor(red: 1.0, green: 0.22, blue: 0.34, alpha: 0.98)
                            let roll: Float = (stepIdx % 2 == 0 ? 0.58 : -0.68) + Float(stepIdx % 3) * 0.18
                            spawnSlashStreak(at: tPos, color: col, length: 3.15, thickness: 0.28, roll: roll, duration: 12, hdrBoost: 2.0)
                            spawnImpactCross(at: tPos, color: col, peakScale: 1.18, duration: 9, roll: roll, hdrBoost: 1.95)
                            emitSparks(at: tPos, color: col, count: 20, speed: 7.0, size: 0.082, spread: 160)
                        case .legionAbyssJudgement:
                            let col = UIColor(red: 0.22, green: 0.92, blue: 1.0, alpha: 0.98)
                            spawnLightning(at: SCNVector3(tx + (stepIdx % 2 == 0 ? -0.24 : 0.24), 1.12, 0.30),
                                           color: col, height: 2.05, roll: (stepIdx % 2 == 0 ? 0.18 : -0.18) * fSign, duration: 10, hdrBoost: 2.0)
                            spawnRipple(at: SCNVector3(tx, 0.08, 0.16), color: col, startScale: 0.28, maxScale: 2.45, duration: 13, vertical: false, hdrBoost: 1.90)
                            emitSparks(at: tPos, color: col, count: 22, speed: 6.8, size: 0.082, spread: 155)
                        case .monkeySkyShatter:
                            let gold = UIColor(red: 1.0, green: 0.82, blue: 0.22, alpha: 0.98)
                            let flame = UIColor(red: 1.0, green: 0.46, blue: 0.14, alpha: 0.96)
                            spawnSlashStreak(at: tPos, color: gold, length: 2.85, thickness: 0.32, roll: (-0.72 + Float(stepIdx % 2) * 1.25) * fSign, duration: 11, hdrBoost: 2.0)
                            spawnRipple(at: SCNVector3(tx, 0.08, 0.16), color: stepIdx % 2 == 0 ? gold : flame, startScale: 0.30, maxScale: 2.75, duration: 14, vertical: false, hdrBoost: 1.95)
                            emitSparks(at: tPos, color: gold, count: 24, speed: 7.2, size: 0.085, spread: 165)
                        case .emperorVoidCataclysm:
                            let violet = UIColor(red: 0.80, green: 0.28, blue: 1.0, alpha: 0.98)
                            let crimson = UIColor(red: 0.98, green: 0.22, blue: 0.54, alpha: 0.96)
                            let col = stepIdx % 2 == 0 ? violet : crimson
                            spawnLightning(at: tPos, color: col, height: 1.95, roll: (stepIdx % 2 == 0 ? 0.22 : -0.22), duration: 10, hdrBoost: 1.95)
                            spawnSlashStreak(at: tPos, color: col, length: 2.75, thickness: 0.28, roll: (stepIdx % 2 == 0 ? 0.42 : -0.46) * fSign, duration: 11, hdrBoost: 2.0)
                            emitSparks(at: tPos, color: col, count: 22, speed: 7.0, size: 0.084, spread: 165)
                        default:
                            break
                        }
                        triggerAccentLight(at: tPos, color: UIColor.white, intensity: 480, ticks: 5)
                    }
                }
                if attack.age >= data.startup && lastAttackKeys[i] != key {
                    lastAttackKeys[i] = key
                    let enhanced = isHeroEnhanced(game, index: i)
                    let hasCustomSkillVFX = attack.move.isPhase2Ultimate ||
                        attack.move == .shogunDespotism || attack.move == .shogunFierceReprisal ||
                        attack.move == .inquisitorLightSpin || attack.move == .inquisitorLightUp ||
                        attack.move == .inquisitorLightForward || attack.move == .inquisitorLightDown ||
                        attack.move == .midnightRemoval || attack.move == .emperorTransform ||
                        attack.move == .emperorBeastShadowJump || attack.move == .legionShadowChain ||
                        attack.move == .legionShadowForward || attack.move == .legionShadowDown ||
                        attack.move == .monkeyAscensionPlunge || attack.move == .monkeyHeavenlyPillar
                    let needsCrescent = !hasLiveBladeSegments[i] || Self.isKickOrThrow(attack.move) || attack.move == .heavy
                    if needsCrescent && !hasCustomSkillVFX {
                        spawnMoveCrescent(fighter: f, move: attack.move, enhanced: enhanced)
                    }
                    if attack.move == .heavy || attack.move == .weaponForward || attack.move == .kickForward ||
                        attack.move == .shogunFierceReprisal || attack.move == .legionShadowForward ||
                        attack.move == .monkeyAscensionPlunge || attack.move == .monkeyHeavenlyPillar {
                        emitGroundDust(atX: fx, isShadow: shadowWorld, count: 10, size: 0.30, speed: 1.45,
                                       direction: SCNVector3(-Float(f.facing) * 0.7, 0.6, 0))
                    }
                    let facing = Float(f.facing)
                    let origin = SCNVector3(fx + facing * 0.56, fy + 1.14, 0.28)
                    switch attack.move {
                    case .shogunDespotism:
                        let electricCyan = UIColor(red: 0.16, green: 0.84, blue: 1.0, alpha: 0.96)
                        emitGroundDust(atX: fx + facing * 0.35, isShadow: true, count: 20, size: 0.42, speed: 2.0)
                        emitWisps(at: SCNVector3(fx + facing * 0.48, fy + 0.95, 0.22),
                                  color: UIColor(red: 0.04, green: 0.12, blue: 0.24, alpha: 0.72),
                                  count: 20, size: 0.40, speed: 2.3, life: 0.44, spread: 110)
                        spawnRipple(at: SCNVector3(fx + facing * 0.42, 0.08, 0.14), color: electricCyan, startScale: 0.30, maxScale: 2.05, duration: 14, vertical: false, hdrBoost: 1.65)
                        spawnCrescent(at: origin, color: electricCyan, facing: facing, basePitch: 0.60, sweepPitch: -1.65,
                                      startScale: 1.05, endScale: 1.48, duration: 11, hdrBoost: 1.62)
                        spawnSlashStreak(at: origin, color: electricCyan, length: 1.95, thickness: 0.24, roll: 0.28 * facing, duration: 10, hdrBoost: 1.72)
                        triggerAccentLight(at: origin, color: electricCyan, intensity: 420, ticks: 7)

                    case .shogunFierceReprisal:
                        let isCat = game.shogunState(i)?.isCataclysm == true
                        let col = isCat
                            ? UIColor(red: 1.0, green: 0.22, blue: 0.18, alpha: 0.98)
                            : UIColor(red: 0.18, green: 0.86, blue: 1.0, alpha: 0.96)
                        spawnSlashStreak(at: origin, color: col, length: 2.15, thickness: 0.26, roll: -0.35 * facing, duration: 11, hdrBoost: 1.78)
                        spawnCrescent(at: origin, color: col, facing: facing, basePitch: -0.45, sweepPitch: 1.60,
                                      startScale: 1.05, endScale: 1.50, duration: 11, hdrBoost: 1.60)
                        spawnRipple(at: SCNVector3(fx + facing * 0.30, 0.08, 0.14), color: col, startScale: 0.28, maxScale: 1.85, duration: 12, vertical: false, hdrBoost: 1.55)
                        emitGroundDust(atX: fx, isShadow: true, count: 18, size: 0.40, speed: 2.2,
                                       direction: SCNVector3(-facing, 0.5, 0))
                        emitSparks(at: origin, color: col, count: 24, speed: 6.4, size: 0.072, spread: 80, direction: SCNVector3(-facing, 0.2, 0))
                        triggerAccentLight(at: origin, color: col, intensity: 440, ticks: 7)

                    case .emperorTransform:
                        let voidViolet = UIColor(red: 0.64, green: 0.26, blue: 1.0, alpha: 0.98)
                        spawnSkyBeam(atX: fx, color: voidViolet, width: 0.78, duration: 14)
                        spawnRipple(at: SCNVector3(fx, 1.05, 0.24), color: voidViolet, startScale: 0.32, maxScale: 2.30, duration: 14, vertical: true, hdrBoost: 1.75)
                        emitWisps(at: SCNVector3(fx, 1.0, 0.22), color: UIColor(red: 0.08, green: 0.04, blue: 0.18, alpha: 0.72),
                                  count: 22, size: 0.42, speed: 2.6, life: 0.46, spread: 145)
                        triggerAccentLight(at: origin, color: voidViolet, intensity: 480, ticks: 8)

                    case .emperorBeastShadowJump:
                        let voidViolet = UIColor(red: 0.62, green: 0.30, blue: 1.0, alpha: 0.96)
                        spawnRipple(at: origin, color: voidViolet, startScale: 0.32, maxScale: 2.15, duration: 13, vertical: true, hdrBoost: 1.75)
                        spawnSlashStreak(at: origin, color: voidViolet, length: 2.05, thickness: 0.26, roll: -0.45 * facing, duration: 10, hdrBoost: 1.72)
                        emitWisps(at: origin, color: UIColor(red: 0.08, green: 0.04, blue: 0.16, alpha: 0.68), count: 20, size: 0.38, speed: 2.5, life: 0.42, spread: 130)
                        emitSparks(at: origin, color: voidViolet, count: 28, speed: 6.4, size: 0.075, spread: 155)
                        triggerAccentLight(at: origin, color: voidViolet, intensity: 440, ticks: 7)

                    case .legionShadowChain:
                        let spectralCyan = UIColor(red: 0.20, green: 0.88, blue: 1.0, alpha: 0.96)
                        spawnRipple(at: SCNVector3(fx + facing * 0.42, fy + 1.24, 0.24), color: spectralCyan, startScale: 0.22, maxScale: 1.25, duration: 10, vertical: true, hdrBoost: 1.65)
                        emitSparks(at: SCNVector3(fx + facing * 0.45, fy + 1.24, 0.22), color: spectralCyan, count: 22, speed: 6.4, size: 0.068, spread: 45, direction: SCNVector3(facing, 0.05, 0))
                        triggerAccentLight(at: origin, color: spectralCyan, intensity: 380, ticks: 6)

                    case .legionShadowForward:
                        let spectralCyan = UIColor(red: 0.18, green: 0.88, blue: 1.0, alpha: 0.98)
                        spawnCrescent(at: origin, color: spectralCyan, facing: facing, basePitch: -0.60, sweepPitch: 1.70,
                                      startScale: 1.12, endScale: 1.62, duration: 12, hdrBoost: 1.65)
                        spawnSlashStreak(at: origin, color: spectralCyan, length: 2.25, thickness: 0.28, roll: -0.22 * facing, duration: 11, hdrBoost: 1.75)
                        emitSparks(at: origin, color: spectralCyan, count: 24, speed: 6.4, size: 0.072, spread: 100)
                        triggerAccentLight(at: origin, color: spectralCyan, intensity: 440, ticks: 7)

                    case .legionShadowDown:
                        let spectralCyan = UIColor(red: 0.18, green: 0.88, blue: 1.0, alpha: 0.98)
                        let slamX = fx + facing * 0.78
                        emitGroundDust(atX: slamX, isShadow: true, count: 24, size: 0.48, speed: 2.3)
                        spawnSkyBeam(atX: slamX, color: spectralCyan, width: 0.62, duration: 12)
                        spawnRipple(at: SCNVector3(slamX, 0.08, 0.14), color: spectralCyan, startScale: 0.30, maxScale: 2.25, duration: 14, vertical: false, hdrBoost: 1.75)
                        spawnLightning(at: SCNVector3(slamX, 0.85, 0.26), color: spectralCyan, height: 1.45, roll: 0.10 * facing, duration: 8, hdrBoost: 1.65)
                        triggerAccentLight(at: SCNVector3(slamX, 0.65, 0.28), color: spectralCyan, intensity: 460, ticks: 7)

                    case .monkeyAscensionPlunge:
                        let imperialGold = UIColor(red: 1.0, green: 0.82, blue: 0.24, alpha: 0.98)
                        spawnSlashStreak(at: origin, color: imperialGold, length: 2.20, thickness: 0.28, roll: -0.52 * facing, duration: 11, hdrBoost: 1.75)
                        spawnCrescent(at: origin, color: imperialGold, facing: facing, basePitch: -0.75, sweepPitch: 1.65,
                                      startScale: 1.05, endScale: 1.52, duration: 11, hdrBoost: 1.60)
                        emitSparks(at: origin, color: imperialGold, count: 26, speed: 6.4, size: 0.075, spread: 120)
                        triggerAccentLight(at: origin, color: imperialGold, intensity: 420, ticks: 7)

                    case .monkeyHeavenlyPillar:
                        let imperialGold = UIColor(red: 1.0, green: 0.80, blue: 0.20, alpha: 0.98)
                        let slamX = fx + facing * 0.82
                        spawnSkyBeam(atX: slamX, color: imperialGold, width: 0.74, duration: 14)
                        spawnRipple(at: SCNVector3(slamX, 0.08, 0.14), color: imperialGold, startScale: 0.32, maxScale: 2.45, duration: 15, vertical: false, hdrBoost: 1.80)
                        spawnSlashStreak(at: SCNVector3(slamX, 1.05, 0.30), color: imperialGold, length: 2.35, thickness: 0.30, roll: -0.75 * facing, duration: 11, hdrBoost: 1.78)
                        emitGroundDust(atX: slamX, isShadow: false, count: 26, size: 0.50, speed: 2.4)
                        emitSparks(at: SCNVector3(slamX, 0.85, 0.28), color: imperialGold, count: 32, speed: 7.0, size: 0.08, spread: 160)
                        triggerAccentLight(at: SCNVector3(slamX, 0.95, 0.28), color: imperialGold, intensity: 500, ticks: 8)

                    case .inquisitorLightSpin, .inquisitorLightUp, .inquisitorLightForward, .inquisitorLightDown:
                        let paleBrass = UIColor(red: 0.98, green: 0.86, blue: 0.44, alpha: 0.88)
                        let soarOrigin = SCNVector3(fx + facing * 0.52, fy + 1.50, 0.24)
                        if attack.move == .inquisitorLightForward {
                            spawnSlashStreak(at: soarOrigin, color: paleBrass, length: 1.85, thickness: 0.22, roll: 0.06 * facing, duration: 9, hdrBoost: 1.50)
                        } else if attack.move == .inquisitorLightUp {
                            spawnCrescent(at: soarOrigin, color: paleBrass, facing: facing, basePitch: 0.62, sweepPitch: -1.45,
                                          startScale: 0.94, endScale: 1.32, duration: 9, hdrBoost: 1.48)
                        } else if attack.move == .inquisitorLightDown {
                            spawnSlashStreak(at: SCNVector3(fx + facing * 0.56, fy + 0.96, 0.24),
                                             color: paleBrass, length: 1.75, thickness: 0.22, roll: -0.76 * facing, duration: 9, hdrBoost: 1.50)
                        } else {
                            spawnCrescent(at: soarOrigin, color: paleBrass, facing: facing, basePitch: -0.20, sweepPitch: 2.5,
                                          startScale: 0.98, endScale: 1.38, duration: 10, hdrBoost: 1.48)
                        }
                        emitGroundDust(atX: fx, isShadow: false, count: 10, size: 0.30, speed: 1.45)

                    case .shogunShunGokuSatsu:
                        // Wu Yong "瞬狱杀 · 极影穿身": criss-cross cyan-crimson shadow X-slashes + ink detonation!
                        let shunCyan = UIColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 0.98)
                        let shunCrimson = UIColor(red: 0.98, green: 0.24, blue: 0.34, alpha: 0.96)
                        let slashCenter = SCNVector3(fx + facing * 0.95, fy + 1.15, 0.30)
                        spawnSlashStreak(at: slashCenter, color: shunCyan, length: 3.10, thickness: 0.30, roll: 0.62, duration: 15, hdrBoost: 2.0)
                        spawnSlashStreak(at: slashCenter, color: shunCrimson, length: 3.10, thickness: 0.30, roll: -0.62, duration: 15, hdrBoost: 2.0)
                        spawnSlashStreak(at: SCNVector3(slashCenter.x, slashCenter.y + 0.16, 0.34), color: shunCyan, length: 2.75, thickness: 0.22, roll: 0.14, duration: 13, hdrBoost: 1.85)
                        spawnSlashStreak(at: SCNVector3(slashCenter.x, slashCenter.y - 0.14, 0.34), color: shunCrimson, length: 2.75, thickness: 0.22, roll: -1.18, duration: 13, hdrBoost: 1.85)
                        spawnRipple(at: slashCenter, color: shunCyan, startScale: 0.30, maxScale: 2.85, duration: 16, vertical: true, hdrBoost: 1.95)
                        emitWisps(at: slashCenter, color: UIColor(red: 0.04, green: 0.08, blue: 0.18, alpha: 0.78), count: 28, size: 0.44, speed: 3.0, life: 0.48, spread: 160)
                        emitSparks(at: slashCenter, color: shunCyan, count: 40, speed: 7.6, size: 0.085, spread: 170)
                        triggerAccentLight(at: slashCenter, color: shunCyan, intensity: 620, ticks: 12)

                    case .legionAbyssJudgement:
                        // Xu Xiao "军团裁决 · 暗狱锁斩": abyssal sky beam + twin dark-lightning bolts + earth-splitting rings!
                        let abyssIce = UIColor(red: 0.20, green: 0.92, blue: 1.0, alpha: 0.98)
                        let slamX = fx + facing * 0.88
                        spawnSkyBeam(atX: slamX, color: abyssIce, width: 0.95, duration: 18)
                        spawnLightning(at: SCNVector3(slamX - 0.32, 1.15, 0.28), color: abyssIce, height: 2.15, roll: 0.18 * facing, duration: 13, hdrBoost: 2.0)
                        spawnLightning(at: SCNVector3(slamX + 0.36, 1.10, 0.26), color: abyssIce, height: 2.00, roll: -0.16 * facing, duration: 13, hdrBoost: 1.95)
                        spawnRipple(at: SCNVector3(slamX, 0.08, 0.16), color: abyssIce, startScale: 0.35, maxScale: 3.05, duration: 18, vertical: false, hdrBoost: 2.0)
                        spawnCrescent(at: SCNVector3(slamX, 1.15, 0.30), color: abyssIce, facing: facing, basePitch: -0.78, sweepPitch: 1.95,
                                      startScale: 1.25, endScale: 1.92, duration: 14, hdrBoost: 1.95)
                        emitGroundDust(atX: slamX, isShadow: true, count: 32, size: 0.56, speed: 2.9)
                        emitSparks(at: SCNVector3(slamX, 0.85, 0.28), color: abyssIce, count: 38, speed: 7.4, size: 0.085, spread: 165)
                        triggerAccentLight(at: SCNVector3(slamX, 0.95, 0.30), color: abyssIce, intensity: 640, ticks: 12)

                    case .monkeySkyShatter:
                        // Sun Deng "齐天镇狱 · 擎天金箍": towering imperial-gold heaven beam + triple golden shockwaves!
                        let imperialGold = UIColor(red: 1.0, green: 0.82, blue: 0.20, alpha: 0.98)
                        let flameOrange = UIColor(red: 1.0, green: 0.48, blue: 0.14, alpha: 0.96)
                        let slamX = fx + facing * 0.86
                        spawnSkyBeam(atX: slamX, color: imperialGold, width: 1.08, duration: 18)
                        spawnRipple(at: SCNVector3(slamX, 0.08, 0.16), color: imperialGold, startScale: 0.35, maxScale: 3.20, duration: 18, vertical: false, hdrBoost: 2.0)
                        spawnRipple(at: SCNVector3(slamX, 0.42, 0.20), color: flameOrange, startScale: 0.28, maxScale: 2.45, duration: 15, vertical: false, hdrBoost: 1.85)
                        spawnSlashStreak(at: SCNVector3(slamX, 1.25, 0.32), color: imperialGold, length: 2.95, thickness: 0.36, roll: -0.78 * facing, duration: 14, hdrBoost: 2.0)
                        emitGroundDust(atX: slamX, isShadow: false, count: 32, size: 0.56, speed: 3.0)
                        emitSparks(at: SCNVector3(slamX, 0.95, 0.28), color: imperialGold, count: 42, speed: 7.8, size: 0.09, spread: 175)
                        triggerAccentLight(at: SCNVector3(slamX, 1.05, 0.30), color: imperialGold, intensity: 650, ticks: 12)

                    case .emperorVoidCataclysm:
                        // Liu Quanwei "暗影君威 · 虚空噬灭" (compliant dark-fantasy Shadow Beast): abyssal violet-crimson rift torrent!
                        let voidViolet = UIColor(red: 0.78, green: 0.26, blue: 1.0, alpha: 0.98)
                        let abyssCrimson = UIColor(red: 0.96, green: 0.20, blue: 0.54, alpha: 0.95)
                        let burstOrigin = SCNVector3(fx + facing * 0.92, fy + 1.12, 0.30)
                        spawnSkyBeam(atX: burstOrigin.x, color: voidViolet, width: 0.96, duration: 18)
                        spawnLightning(at: SCNVector3(burstOrigin.x - 0.28, 1.20, 0.28), color: voidViolet, height: 2.10, roll: 0.24, duration: 13, hdrBoost: 2.0)
                        spawnLightning(at: SCNVector3(burstOrigin.x + 0.34, 1.18, 0.28), color: abyssCrimson, height: 1.95, roll: -0.22, duration: 13, hdrBoost: 1.95)
                        spawnSlashStreak(at: burstOrigin, color: voidViolet, length: 2.95, thickness: 0.32, roll: 0.34 * facing, duration: 14, hdrBoost: 2.0)
                        spawnSlashStreak(at: burstOrigin, color: abyssCrimson, length: 2.85, thickness: 0.28, roll: -0.44 * facing, duration: 14, hdrBoost: 1.95)
                        spawnRipple(at: SCNVector3(burstOrigin.x, 0.10, 0.16), color: voidViolet, startScale: 0.35, maxScale: 3.10, duration: 18, vertical: false, hdrBoost: 2.0)
                        emitWisps(at: burstOrigin, color: UIColor(red: 0.14, green: 0.04, blue: 0.26, alpha: 0.78), count: 30, size: 0.46, speed: 3.1, life: 0.48, spread: 165)
                        emitSparks(at: burstOrigin, color: voidViolet, count: 40, speed: 7.5, size: 0.088, spread: 170)
                        triggerAccentLight(at: burstOrigin, color: voidViolet, intensity: 640, ticks: 12)

                    case .midnightRemoval:
                        let coldSteel = UIColor(red: 0.32, green: 0.88, blue: 1.0, alpha: 0.92)
                        emitGroundDust(atX: fx, isShadow: true, count: 16, size: 0.36, speed: 1.9)
                        emitWisps(at: SCNVector3(fx, fy + 0.95, 0.20),
                                  color: UIColor(red: 0.03, green: 0.06, blue: 0.14, alpha: 0.65),
                                  count: 16, size: 0.34, speed: 1.9, life: 0.38, spread: 95)
                        spawnSlashStreak(at: SCNVector3(fx, fy + 1.05, 0.24), color: coldSteel, length: 1.85, thickness: 0.22, roll: -0.30 * facing, duration: 9, hdrBoost: 1.60)
                    default:
                        break
                    }
                }
            } else {
                lastAttackKeys[i] = nil
            }
        }

        // 2. Crisp SF4-authentic hit / parry / crit / clash / counter / wall-splat / skill impacts
        for event in game.events {
            switch event {
            case .hit(let attacker, let damage):
                let def = game.fighters[1 - attacker]
                let dir = Float(game.fighters[attacker].facing)
                let pos = impactPosition(defender: def, z: 0.34)
                let isImpalePierce = def.isImpaled
                let heavy = isImpalePierce || (game.ruleset == .shadowArena && (game.hitStop >= 7 || damage >= 290)) || (game.ruleset == .laboratory && damage >= 145)
                let sparkCol: UIColor = isImpalePierce
                    ? UIColor(red: 1.0, green: 0.26, blue: 0.18, alpha: 1)
                    : (shadowWorld
                        ? UIColor(red: 0.56, green: 0.94, blue: 1.0, alpha: 1)
                        : (heavy ? UIColor(red: 1.0, green: 0.80, blue: 0.34, alpha: 1) : UIColor(red: 1.0, green: 0.92, blue: 0.66, alpha: 1)))
                emitSparks(at: pos, color: sparkCol, count: isImpalePierce ? 36 : (heavy ? 32 : 22), speed: heavy ? 6.8 : 5.4,
                           size: heavy ? 0.092 : 0.076, spread: isImpalePierce ? 145 : 115, direction: SCNVector3(dir, 0.35, 0))
                spawnImpactCross(at: pos, color: sparkCol,
                                 peakScale: isImpalePierce ? 1.32 : (heavy ? 1.14 : 0.84), duration: heavy ? 9 : 7,
                                 roll: Float(tick % 7) * 0.14 - 0.35, hdrBoost: heavy ? 1.88 : 1.62)
                // Crisp directional slash gash aligned to blade direction so every steel strike reads visibly!
                let gashRoll: Float = isImpalePierce ? (-0.12 * dir) : ((heavy ? -0.42 : 0.34) * dir)
                spawnSlashStreak(at: pos, color: sparkCol,
                                 length: isImpalePierce ? 1.95 : (heavy ? 1.66 : 1.24),
                                 thickness: isImpalePierce ? 0.24 : (heavy ? 0.20 : 0.16),
                                 roll: gashRoll, duration: heavy ? 8 : 6, hdrBoost: heavy ? 1.82 : 1.58)
                spawnRipple(at: pos, color: sparkCol, startScale: 0.16,
                            maxScale: isImpalePierce ? 1.62 : (heavy ? 1.32 : 0.94),
                            duration: isImpalePierce ? 10 : (heavy ? 9 : 7), vertical: true,
                            hdrBoost: heavy ? 1.68 : 1.45)
                triggerAccentLight(at: pos, color: sparkCol,
                                   intensity: isImpalePierce ? 520 : (heavy ? 440 : 280),
                                   ticks: heavy ? 6 : 4)

            case .counterHit(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = impactPosition(defender: def, z: 0.38)
                let crimsonGold = UIColor(red: 1.0, green: 0.36, blue: 0.18, alpha: 1)
                spawnImpactCross(at: pos, color: crimsonGold, peakScale: 1.24, duration: 9, roll: 0.22, hdrBoost: 1.85)
                spawnSlashStreak(at: pos, color: UIColor(red: 1.0, green: 0.84, blue: 0.34, alpha: 0.96),
                                 length: 1.85, thickness: 0.24, roll: -0.34 * Float(game.fighters[attacker].facing),
                                 duration: 9, hdrBoost: 1.75)
                emitSparks(at: pos, color: crimsonGold, count: 28, speed: 6.8, size: 0.085, spread: 150)
                triggerAccentLight(at: pos, color: crimsonGold, intensity: 460, ticks: 6)

            case .bladeClash(let x, let y):
                let pos = SCNVector3(Float(x) / 1000, max(0.75, Float(y) / 1000), 0.40)
                let whiteGold = UIColor(red: 1.0, green: 0.96, blue: 0.76, alpha: 1)
                let steelCyan = UIColor(red: 0.74, green: 0.94, blue: 1.0, alpha: 1)
                spawnImpactCross(at: pos, color: whiteGold, peakScale: 1.38, duration: 10, roll: 0.0, hdrBoost: 1.95)
                spawnImpactCross(at: pos, color: steelCyan, peakScale: 1.15, duration: 9, roll: 0.785, hdrBoost: 1.75)
                spawnRipple(at: pos, color: whiteGold, startScale: 0.25, maxScale: 1.55, duration: 11, vertical: true, hdrBoost: 1.65)
                emitSparks(at: pos, color: whiteGold, count: 36, speed: 7.4, size: 0.082, spread: 180)
                triggerAccentLight(at: pos, color: whiteGold, intensity: 500, ticks: 7)

            case .wallSplat(let defender):
                let def = game.fighters[defender]
                let fx = Float(def.x) / 1000
                let pos = SCNVector3(fx, max(0.95, Float(def.y) / 1000 + 1.05), 0.30)
                let stoneGold = UIColor(red: 0.96, green: 0.82, blue: 0.56, alpha: 0.92)
                spawnRipple(at: pos, color: stoneGold, startScale: 0.35, maxScale: 1.95, duration: 13, vertical: true, hdrBoost: 1.55)
                emitGroundDust(atX: fx, isShadow: shadowWorld, count: 28, size: 0.52, speed: 2.5,
                               direction: SCNVector3(Float(def.facing) * 0.9, 0.75, 0))
                emitSparks(at: pos, color: stoneGold, count: 24, speed: 5.8, size: 0.08, spread: 115,
                           direction: SCNVector3(Float(def.facing), 0.4, 0))
                spawnDebrisBurst(atX: fx, count: 8, isShadow: shadowWorld)
                triggerAccentLight(at: pos, color: stoneGold, intensity: 400, ticks: 6)

            case .headHit(let attacker, _):
                let def = game.fighters[1 - attacker]
                let raw = impactPosition(defender: def, z: 0.36)
                // Anchor head hit sparks at real combat-stance face height (~1.38m) instead of 25cm above hair!
                let pos = SCNVector3(raw.x, max(raw.y, Float(def.y) / 1000 + 1.38), 0.36)
                let gold = UIColor(red: 1.0, green: 0.88, blue: 0.38, alpha: 1)
                spawnImpactCross(at: pos, color: gold, peakScale: 1.06, duration: 8, roll: 0.12, hdrBoost: 1.72)
                spawnRipple(at: pos, color: gold, startScale: 0.20, maxScale: 1.25, duration: 9, vertical: true, hdrBoost: 1.45)
                emitSparks(at: pos, color: gold, count: 26, speed: 6.2, size: 0.082, spread: 145)
                triggerAccentLight(at: pos, color: gold, intensity: 400, ticks: 5)

            case .criticalHit(let attacker, _), .shogunCritical(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = impactPosition(defender: def, z: 0.38)
                let gold = UIColor(red: 1.0, green: 0.76, blue: 0.28, alpha: 1)
                spawnImpactCross(at: pos, color: gold, peakScale: 1.28, duration: 9, roll: 0.0, hdrBoost: 1.82)
                spawnRipple(at: pos, color: gold, startScale: 0.24, maxScale: 1.65, duration: 11, vertical: true, hdrBoost: 1.58)
                spawnSlashStreak(at: pos, color: UIColor(red: 1.0, green: 0.88, blue: 0.52, alpha: 0.96),
                                 length: 1.85, thickness: 0.24, roll: 0.42 * Float(game.fighters[attacker].facing),
                                 duration: 8, hdrBoost: 1.72)
                emitSparks(at: pos, color: gold, count: 34, speed: 7.0, size: 0.09, spread: 155)
                triggerAccentLight(at: pos, color: gold, intensity: 460, ticks: 6)

            case .blocked(let defender):
                let def = game.fighters[defender]
                let pos = impactPosition(defender: def, z: 0.34)
                let steelBlue = UIColor(red: 0.56, green: 0.88, blue: 1.0, alpha: 1)
                let facing = Float(def.facing)
                // Unmistakable SF4 Guard Ward shockwave + deflection streak + bright metallic glint
                spawnRipple(at: SCNVector3(pos.x + facing * 0.10, pos.y, pos.z),
                            color: steelBlue, startScale: 0.22, maxScale: 1.28, duration: 9, vertical: true, hdrBoost: 1.58)
                spawnImpactCross(at: pos, color: steelBlue, peakScale: 0.86, duration: 7, roll: 0.42, hdrBoost: 1.62)
                spawnSlashStreak(at: SCNVector3(pos.x + facing * 0.12, pos.y + 0.08, pos.z + 0.02),
                                 color: UIColor(red: 0.88, green: 0.96, blue: 1.0, alpha: 0.98),
                                 length: 1.12, thickness: 0.14, roll: 0.62 * facing, duration: 7, hdrBoost: 1.62)
                emitSparks(at: pos, color: UIColor(red: 0.86, green: 0.96, blue: 1.0, alpha: 1),
                           count: 26, speed: 6.4, size: 0.078, spread: 80,
                           direction: SCNVector3(facing * 0.65, 0.72, 0))
                triggerAccentLight(at: pos, color: steelBlue, intensity: 340, ticks: 5)

            case .guardBreak(let defender):
                let def = game.fighters[defender]
                let pos = impactPosition(defender: def, z: 0.36)
                let shatter = UIColor(red: 1.0, green: 0.42, blue: 0.22, alpha: 1)
                spawnImpactCross(at: pos, color: shatter, peakScale: 1.18, duration: 8, roll: 0.78, hdrBoost: 1.75)
                spawnRipple(at: pos, color: shatter, startScale: 0.24, maxScale: 1.65, duration: 11, vertical: true, hdrBoost: 1.60)
                emitSparks(at: pos, color: shatter, count: 32, speed: 6.6, size: 0.085, spread: 160)
                triggerAccentLight(at: pos, color: shatter, intensity: 420, ticks: 6)

            case .perfectParry(let defender, let attacker):
                let def = game.fighters[defender]
                let atk = game.fighters[attacker]
                let midX = 0.5 * (Float(def.x) + Float(atk.x)) / 1000
                let midY = max(0.85, 0.5 * (Float(def.y) + Float(atk.y)) / 1000 + 1.18)
                let pos = SCNVector3(midX, midY, 0.42)
                let goldCore = UIColor(red: 1.0, green: 0.94, blue: 0.64, alpha: 1)
                let silverRim = UIColor(red: 0.86, green: 0.97, blue: 1.0, alpha: 1)
                spawnImpactCross(at: pos, color: goldCore, peakScale: 1.48, duration: 10, roll: 0.0, hdrBoost: 2.10)
                spawnImpactCross(at: pos, color: silverRim, peakScale: 1.22, duration: 9, roll: 0.785, hdrBoost: 1.90)
                spawnRipple(at: pos, color: goldCore, startScale: 0.22, maxScale: 1.82, duration: 12, vertical: true, hdrBoost: 1.85)
                emitSparks(at: pos, color: goldCore, count: 38, speed: 8.0, size: 0.085, spread: 180)
                triggerAccentLight(at: pos, color: goldCore, intensity: 560, ticks: 7)

            case .perfectEvade(let defender, _):
                let def = game.fighters[defender]
                let pos = SCNVector3(Float(def.x) / 1000, Float(def.y) / 1000 + 0.96, 0.36)
                let slipCyan = UIColor(red: 0.46, green: 0.94, blue: 1.0, alpha: 0.95)
                let silver = UIColor(red: 0.92, green: 0.98, blue: 1.0, alpha: 0.92)
                spawnRipple(at: pos, color: slipCyan, startScale: 0.24, maxScale: 1.68, duration: 14, vertical: true, hdrBoost: 1.75)
                spawnSlashStreak(at: pos, color: silver, length: 1.45, thickness: 0.14, roll: 0.18 * Float(def.facing), duration: 9, hdrBoost: 1.65)
                emitSparks(at: pos, color: slipCyan, count: 22, speed: 6.2, size: 0.062, spread: 130)
                emitGroundDust(atX: Float(def.x) / 1000, isShadow: true, count: 14, size: 0.36, speed: 2.0)
                triggerAccentLight(at: pos, color: slipCyan, intensity: 380, ticks: 6)

            case .throwHit(let attacker, _, let backThrow):
                let def = game.fighters[1 - attacker]
                let fx = Float(def.x) / 1000
                let fy = max(0.08, Float(def.y) / 1000)
                let isWuYongFling = backThrow && game.fighters[attacker].hero == .wuYong &&
                    (game.fighters[attacker].attack?.move == .weaponForward || game.fighters[attacker].attack?.move == .shogunFierceReprisal)
                if isWuYongFling {
                    let crimsonGold = UIColor(red: 1.0, green: 0.34, blue: 0.20, alpha: 0.96)
                    let pos = SCNVector3(fx, max(0.85, fy), 0.38)
                    spawnSlashStreak(at: pos, color: crimsonGold, length: 2.10, thickness: 0.24,
                                     roll: -0.58 * Float(game.fighters[attacker].facing), duration: 10, hdrBoost: 1.88)
                    spawnImpactCross(at: pos, color: crimsonGold, peakScale: 1.28, duration: 9, roll: 0.25, hdrBoost: 1.85)
                    spawnRipple(at: pos, color: crimsonGold, startScale: 0.26, maxScale: 1.85, duration: 12, vertical: true, hdrBoost: 1.65)
                    emitSparks(at: pos, color: crimsonGold, count: 32, speed: 7.4, size: 0.088, spread: 150)
                    emitGroundDust(atX: fx, isShadow: shadowWorld, count: 18, size: 0.42, speed: 2.3)
                    spawnDebrisBurst(atX: fx, count: 9, isShadow: shadowWorld)
                    triggerAccentLight(at: pos, color: crimsonGold, intensity: 500, ticks: 7)
                } else {
                    // Visceral SF4 shoulder/suplex ground-slam crater burst!
                    let slamGold = UIColor(red: 0.98, green: 0.84, blue: 0.56, alpha: 0.94)
                    let groundPos = SCNVector3(fx, 0.24, 0.26)
                    spawnRipple(at: SCNVector3(fx, 0.08, 0.14), color: slamGold, startScale: 0.26, maxScale: 2.05, duration: 13, vertical: false, hdrBoost: 1.48)
                    spawnImpactCross(at: groundPos, color: slamGold, peakScale: 1.08, duration: 8, roll: 0.18, hdrBoost: 1.56)
                    emitSparks(at: groundPos, color: slamGold, count: 22, speed: 6.2, size: 0.072, spread: 150, direction: SCNVector3(0, 1, 0))
                    emitGroundDust(atX: fx, isShadow: shadowWorld, count: 22, size: 0.46, speed: 2.3)
                    spawnDebrisBurst(atX: fx, count: 9, isShadow: shadowWorld)
                    triggerAccentLight(at: SCNVector3(fx, 0.38, 0.28), color: slamGold, intensity: 420, ticks: 7)
                }

            case .shogunShadowForm(let fighter), .shogunCataclysm(let fighter):
                let f = game.fighters[fighter]
                let cataclysm = game.shogunState(fighter)?.isCataclysm == true
                let color = cataclysm
                    ? UIColor(red: 0.88, green: 0.28, blue: 0.24, alpha: 0.78)
                    : UIColor(red: 0.44, green: 0.76, blue: 0.92, alpha: 0.72)
                let fx = Float(f.x) / 1000
                emitGroundDust(atX: fx, isShadow: true, count: 10, size: 0.28, speed: 1.4)
                emitWisps(at: SCNVector3(fx, 0.92, 0.20),
                          color: UIColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 0.34),
                          count: 8, size: 0.22, speed: 1.3, life: 0.32, spread: 90)
                emitSparks(at: SCNVector3(fx, 0.95, 0.22), color: color, count: 10, speed: 3.8, size: 0.036, spread: 110)
                triggerAccentLight(at: SCNVector3(fx, 1.15, 0.24), color: color, intensity: 210, ticks: 5)

            case .shogunArmorAbsorbed(let defender):
                let def = game.fighters[defender]
                let pos = impactPosition(defender: def, z: 0.34)
                let bronzeGold = UIColor(red: 1.0, green: 0.74, blue: 0.32, alpha: 0.96)
                spawnRipple(at: pos, color: bronzeGold, startScale: 0.24, maxScale: 1.15, duration: 8, vertical: true, hdrBoost: 1.35)
                emitSparks(at: pos, color: bronzeGold, count: 10, speed: 4.8, size: 0.042, spread: 120)
                triggerAccentLight(at: pos, color: bronzeGold, intensity: 260, ticks: 4)

            case .shogunRevived(let fighter):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                let pos = SCNVector3(fx, 1.08, 0.26)
                let crimsonCyan = UIColor(red: 0.96, green: 0.28, blue: 0.26, alpha: 1)
                spawnSkyBeam(atX: fx, color: crimsonCyan, width: 0.56, duration: 12)
                spawnRipple(at: SCNVector3(fx, 0.08, 0.12), color: crimsonCyan, startScale: 0.28, maxScale: 1.85, duration: 13, vertical: false, hdrBoost: 1.45)
                emitGroundDust(atX: fx, isShadow: true, count: 12, size: 0.30, speed: 1.6)
                emitWisps(at: pos, color: UIColor(red: 0.12, green: 0.04, blue: 0.08, alpha: 0.38), count: 10, size: 0.24, speed: 1.6, life: 0.36, spread: 115)
                emitSparks(at: pos, color: crimsonCyan, count: 14, speed: 5.4, size: 0.045, spread: 145)
                triggerAccentLight(at: pos, color: crimsonCyan, intensity: 360, ticks: 7)

            case .shogunCataclysmStrike(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = SCNVector3(Float(def.x) / 1000, 1.18, 0.36)
                let red = UIColor(red: 0.88, green: 0.24, blue: 0.22, alpha: 0.78)
                let steel = UIColor(red: 0.76, green: 0.84, blue: 0.90, alpha: 0.72)
                spawnSlashStreak(at: pos, color: red, length: 1.55, thickness: 0.14, roll: 0.72, duration: 8, hdrBoost: 1.08)
                spawnSlashStreak(at: pos, color: steel, length: 1.45, thickness: 0.12, roll: -0.72, duration: 8, hdrBoost: 1.02)
                spawnImpactCross(at: pos, color: UIColor(red: 0.96, green: 0.82, blue: 0.56, alpha: 0.82), peakScale: 0.78, duration: 6, hdrBoost: 1.08)
                emitGroundDust(atX: Float(def.x) / 1000, isShadow: true, count: 10, size: 0.28, speed: 1.5)
                emitSparks(at: pos, color: red, count: 14, speed: 5.6, size: 0.042, spread: 140)
                triggerAccentLight(at: pos, color: red, intensity: 240, ticks: 5)

            case .shogunCompanionHit(let owner, _):
                let def = game.fighters[1 - owner]
                let pos = SCNVector3(Float(def.x) / 1000, 1.12, 0.36)
                let isCrimson = game.shogunState(owner)?.isCataclysm == true || (game.shogunState(owner)?.agonyRemainingTicks ?? 0) > 0
                let steel = isCrimson
                    ? UIColor(red: 1.0, green: 0.32, blue: 0.24, alpha: 0.96)
                    : UIColor(red: 0.44, green: 0.92, blue: 1.0, alpha: 0.96)
                spawnSlashStreak(at: pos, color: steel, length: 1.85, thickness: 0.22, roll: -0.42 * Float(game.fighters[owner].facing), duration: 9, hdrBoost: 1.78)
                spawnImpactCross(at: pos, color: steel, peakScale: 1.12, duration: 8, hdrBoost: 1.80)
                spawnRipple(at: pos, color: steel, startScale: 0.22, maxScale: 1.48, duration: 10, vertical: true, hdrBoost: 1.55)
                emitSparks(at: pos, color: steel, count: 26, speed: 6.4, size: 0.082, spread: 135)
                triggerAccentLight(at: pos, color: steel, intensity: 420, ticks: 6)

            case .inquisitorFormOfLight(let fighter):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                let paleGold = UIColor(red: 0.94, green: 0.84, blue: 0.54, alpha: 0.72)
                spawnSkyBeam(atX: fx, color: paleGold, width: 0.52, duration: 10)
                emitGroundDust(atX: fx, isShadow: false, count: 10, size: 0.26, speed: 1.5)
                emitSparks(at: SCNVector3(fx, 1.05, 0.20), color: paleGold, count: 10, speed: 4.0, size: 0.038, spread: 105)
                triggerAccentLight(at: SCNVector3(fx, 1.20, 0.22), color: paleGold, intensity: 210, ticks: 5)

            case .inquisitorLightFormBroken(let defender):
                let def = game.fighters[defender]
                let pos = SCNVector3(Float(def.x) / 1000, Float(def.y) / 1000 + 1.35, 0.34)
                let paleGold = UIColor(red: 0.92, green: 0.80, blue: 0.48, alpha: 0.72)
                spawnImpactCross(at: pos, color: paleGold, peakScale: 0.74, duration: 6, hdrBoost: 1.05)
                emitSparks(at: pos, color: paleGold, count: 12, speed: 5.0, size: 0.040, spread: 135)
                triggerAccentLight(at: pos, color: paleGold, intensity: 200, ticks: 4)

            case .inquisitorStigmataFlash(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = SCNVector3(Float(def.x) / 1000, 1.32, 0.34)
                let paleGold = UIColor(red: 0.94, green: 0.84, blue: 0.54, alpha: 0.78)
                spawnImpactCross(at: pos, color: paleGold, peakScale: 0.74, duration: 6, hdrBoost: 1.05)
                emitSparks(at: pos, color: paleGold, count: 12, speed: 4.8, size: 0.040, spread: 135)
                triggerAccentLight(at: pos, color: paleGold, intensity: 200, ticks: 4)

            case .inquisitorSalvationStrike(_, let x, let damage),
                 .inquisitorSalvationEcho(_, let x, let damage):
                let fx = Float(x) / 1000
                let paleGold = UIColor(red: 0.94, green: 0.84, blue: 0.54, alpha: 0.74)
                spawnSkyBeam(atX: fx, color: paleGold, width: damage > 0 ? 0.56 : 0.42, duration: 10)
                emitGroundDust(atX: fx, isShadow: false, count: 10, size: 0.28, speed: 1.5)
                if damage > 0 {
                    spawnImpactCross(at: SCNVector3(fx, 1.30, 0.34), color: paleGold, peakScale: 0.76, duration: 6, hdrBoost: 1.06)
                    emitSparks(at: SCNVector3(fx, 1.12, 0.28), color: paleGold, count: 12, speed: 4.8, size: 0.040, spread: 120)
                    triggerAccentLight(at: SCNVector3(fx, 1.28, 0.28), color: paleGold, intensity: 220, ticks: 5)
                }

            case .nonnaFlameForm(let fighter):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                let flame = UIColor(red: 1.0, green: 0.46, blue: 0.10, alpha: 1)
                emitGroundDust(atX: fx, isShadow: false, count: 10, size: 0.28, speed: 1.5)
                emitWisps(at: SCNVector3(fx, 0.65, 0.18), color: UIColor(red: 1.0, green: 0.38, blue: 0.08, alpha: 0.28),
                          count: 10, size: 0.22, speed: 1.8, life: 0.34, spread: 95)
                emitSparks(at: SCNVector3(fx, 0.95, 0.22), color: UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 1),
                           count: 12, speed: 5.0, size: 0.042, spread: 125)
                triggerAccentLight(at: SCNVector3(fx, 1.15, 0.24), color: flame, intensity: 340, ticks: 6)

            case .nonnaWolfHit(let owner, _), .nonnaOwlHit(let owner, _, _):
                let def = game.fighters[1 - owner]
                let pos = SCNVector3(Float(def.x) / 1000, 1.12, 0.32)
                let flame = UIColor(red: 1.0, green: 0.52, blue: 0.14, alpha: 1)
                spawnImpactCross(at: pos, color: flame, peakScale: 0.76, duration: 6, hdrBoost: 1.35)
                emitSparks(at: pos, color: UIColor(red: 1.0, green: 0.80, blue: 0.28, alpha: 1), count: 10, speed: 4.8, size: 0.042)

            case .nonnaTrueShapeStrike(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = impactPosition(defender: def, z: 0.36)
                let flame = UIColor(red: 1.0, green: 0.44, blue: 0.10, alpha: 1)
                spawnSlashStreak(at: pos, color: UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.92),
                                 length: 1.70, thickness: 0.18, roll: -0.48 * Float(game.fighters[attacker].facing),
                                 duration: 8, hdrBoost: 1.45)
                spawnRipple(at: pos, color: flame, startScale: 0.24, maxScale: 1.25, duration: 9, vertical: true, hdrBoost: 1.35)
                emitSparks(at: pos, color: UIColor(red: 1.0, green: 0.78, blue: 0.26, alpha: 1), count: 12, speed: 5.2, size: 0.044, spread: 135)
                triggerAccentLight(at: pos, color: flame, intensity: 320, ticks: 5)

            case .nonnaTrueShapeExecute(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = SCNVector3(Float(def.x) / 1000, 1.18, 0.38)
                let flame = UIColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 1)
                spawnSlashStreak(at: pos, color: UIColor(red: 1.0, green: 0.64, blue: 0.16, alpha: 0.96),
                                 length: 1.85, thickness: 0.20, roll: -0.58 * Float(game.fighters[attacker].facing), duration: 9, hdrBoost: 1.45)
                spawnImpactCross(at: pos, color: UIColor(red: 1.0, green: 0.82, blue: 0.32, alpha: 1), peakScale: 0.95, duration: 7, hdrBoost: 1.45)
                emitGroundDust(atX: Float(def.x) / 1000, isShadow: false, count: 10, size: 0.30, speed: 1.6)
                emitSparks(at: pos, color: UIColor(red: 1.0, green: 0.78, blue: 0.26, alpha: 1), count: 14, speed: 5.8, size: 0.045, spread: 145)
                triggerAccentLight(at: pos, color: flame, intensity: 360, ticks: 6)

            case .midnightShadowShift(let fighter):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                emitGroundDust(atX: fx, isShadow: true, count: 8, size: 0.26, speed: 1.3)
                emitSparks(at: SCNVector3(fx, 1.05, 0.22), color: UIColor(red: 0.46, green: 0.90, blue: 1.0, alpha: 0.92),
                           count: 8, speed: 3.0, size: 0.036, spread: 120)

            case .midnightNocturneBurst(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = impactPosition(defender: def, z: 0.38)
                let violet = UIColor(red: 0.64, green: 0.34, blue: 1.0, alpha: 1)
                let ice = UIColor(red: 0.42, green: 0.92, blue: 1.0, alpha: 1)
                spawnSlashStreak(at: pos, color: violet, length: 1.75, thickness: 0.18, roll: 0.66, duration: 9, hdrBoost: 1.45)
                spawnSlashStreak(at: pos, color: ice, length: 1.65, thickness: 0.16, roll: -0.66, duration: 9, hdrBoost: 1.35)
                spawnImpactCross(at: pos, color: violet, peakScale: 0.90, duration: 7, hdrBoost: 1.45)
                emitGroundDust(atX: Float(def.x) / 1000, isShadow: true, count: 10, size: 0.28, speed: 1.6)
                emitSparks(at: pos, color: ice, count: 14, speed: 5.6, size: 0.042, spread: 145)
                triggerAccentLight(at: pos, color: violet, intensity: 340, ticks: 6)

            case .midnightBlinkCounter(let attacker, _):
                let atk = game.fighters[attacker]
                let def = game.fighters[1 - attacker]
                let hitPos = SCNVector3(Float(def.x) / 1000, 1.18, 0.36)
                let healPos = SCNVector3(Float(atk.x) / 1000, 1.00, 0.26)
                let cyan = UIColor(red: 0.38, green: 0.90, blue: 1.0, alpha: 1)
                spawnSlashStreak(at: hitPos, color: cyan, length: 1.70, thickness: 0.18, roll: 0.14 * Float(atk.facing), duration: 8, hdrBoost: 1.45)
                spawnImpactCross(at: hitPos, color: cyan, peakScale: 0.85, duration: 7, roll: 0.0, hdrBoost: 1.40)
                emitSparks(at: hitPos, color: cyan, count: 12, speed: 5.2, size: 0.040, spread: 130)
                emitSparks(at: healPos, color: UIColor(red: 0.38, green: 0.98, blue: 0.76, alpha: 1),
                           count: 8, speed: 2.2, size: 0.036, spread: 50, direction: SCNVector3(0, 1, 0))
                triggerAccentLight(at: hitPos, color: cyan, intensity: 320, ticks: 5)

            case .midnightRemovalStrike(let attacker, _):
                let def = game.fighters[1 - attacker]
                let pos = SCNVector3(Float(def.x) / 1000, 1.20, 0.38)
                let iceCyan = UIColor(red: 0.40, green: 0.92, blue: 1.0, alpha: 1)
                let steelWhite = UIColor(red: 0.88, green: 0.96, blue: 1.0, alpha: 1)
                spawnSlashStreak(at: pos, color: iceCyan, length: 1.85, thickness: 0.19, roll: 0.74, duration: 9, hdrBoost: 1.45)
                spawnSlashStreak(at: pos, color: steelWhite, length: 1.75, thickness: 0.16, roll: -0.74, duration: 9, hdrBoost: 1.38)
                spawnImpactCross(at: pos, color: iceCyan, peakScale: 0.92, duration: 7, roll: 0.0, hdrBoost: 1.42)
                emitGroundDust(atX: Float(def.x) / 1000, isShadow: true, count: 10, size: 0.30, speed: 1.6)
                emitSparks(at: pos, color: iceCyan, count: 14, speed: 5.8, size: 0.044, spread: 145)
                triggerAccentLight(at: pos, color: iceCyan, intensity: 340, ticks: 6)

            case .emperorTransformed(let fighter, _):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                let pos = SCNVector3(fx, 1.15, 0.28)
                let voidViolet = UIColor(red: 0.64, green: 0.28, blue: 1.0, alpha: 1)
                let shadowInk = UIColor(red: 0.06, green: 0.03, blue: 0.14, alpha: 0.36)
                spawnRipple(at: pos, color: voidViolet, startScale: 0.28, maxScale: 1.85, duration: 12, vertical: true, hdrBoost: 1.45)
                spawnRipple(at: SCNVector3(fx, 0.08, 0.10), color: voidViolet, startScale: 0.28, maxScale: 1.95, duration: 13, vertical: false, hdrBoost: 1.40)
                emitGroundDust(atX: fx, isShadow: true, count: 12, size: 0.32, speed: 1.7)
                emitWisps(at: pos, color: shadowInk, count: 10, size: 0.24, speed: 1.8, life: 0.36, spread: 115)
                emitSparks(at: pos, color: voidViolet, count: 16, speed: 5.8, size: 0.046, spread: 150)
                spawnDebrisBurst(atX: fx, count: 6, isShadow: true)
                triggerAccentLight(at: pos, color: voidViolet, intensity: 360, ticks: 7)

            case .emperorLifesteal(let fighter, _):
                let f = game.fighters[fighter]
                let healPos = SCNVector3(Float(f.x) / 1000, Float(f.y) / 1000 + 1.02, 0.26)
                emitSparks(at: healPos, color: UIColor(red: 0.42, green: 0.96, blue: 0.78, alpha: 1),
                           count: 6, speed: 2.0, size: 0.034, spread: 50, direction: SCNVector3(0, 1, 0))

            case .legionChainSnag(let attacker, _):
                // Xu Xiao Spectral Chain Ground-Slam crater burst (shockwave + lightning + debris + dust + flash)!
                let def = game.fighters[1 - attacker]
                let fx = Float(def.x) / 1000
                let facing = Float(game.fighters[attacker].facing)
                let groundPos = SCNVector3(fx, 0.22, 0.30)
                let spectralCyan = UIColor(red: 0.22, green: 0.90, blue: 1.0, alpha: 1)
                let frostWhite = UIColor(red: 0.84, green: 0.97, blue: 1.0, alpha: 1)
                spawnRipple(at: SCNVector3(fx, 0.08, 0.14), color: spectralCyan, startScale: 0.30, maxScale: 2.35, duration: 14, vertical: false, hdrBoost: 1.85)
                spawnRipple(at: SCNVector3(fx, 0.44, 0.32), color: frostWhite, startScale: 0.24, maxScale: 1.65, duration: 10, vertical: true, hdrBoost: 1.72)
                spawnImpactCross(at: groundPos, color: frostWhite, peakScale: 1.24, duration: 9, roll: 0.14, hdrBoost: 1.88)
                spawnSlashStreak(at: SCNVector3(fx, 0.24, 0.32), color: spectralCyan, length: 2.25, thickness: 0.24, roll: 0.08 * facing, duration: 9, hdrBoost: 1.78)
                spawnLightning(at: SCNVector3(fx, 0.78, 0.28), color: spectralCyan, height: 1.48, roll: 0.12 * facing, duration: 9, hdrBoost: 1.80)
                emitGroundDust(atX: fx, isShadow: true, count: 24, size: 0.50, speed: 2.4)
                emitSparks(at: groundPos, color: spectralCyan, count: 28, speed: 7.2, size: 0.082, spread: 165, direction: SCNVector3(0, 1, 0))
                spawnDebrisBurst(atX: fx, count: 10, isShadow: true)
                triggerAccentLight(at: SCNVector3(fx, 0.45, 0.28), color: spectralCyan, intensity: 480, ticks: 8)

            case .legionDarkIncarnation(let fighter):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                let pos = SCNVector3(fx, 1.10, 0.28)
                let necroticCyan = UIColor(red: 0.28, green: 0.88, blue: 0.96, alpha: 1)
                spawnSkyBeam(atX: fx, color: necroticCyan, width: 0.56, duration: 12)
                spawnRipple(at: SCNVector3(fx, 0.08, 0.12), color: necroticCyan, startScale: 0.26, maxScale: 1.80, duration: 13, vertical: false, hdrBoost: 1.45)
                emitGroundDust(atX: fx, isShadow: true, count: 12, size: 0.30, speed: 1.6)
                emitSparks(at: pos, color: necroticCyan, count: 14, speed: 5.4, size: 0.044, spread: 145)
                spawnDebrisBurst(atX: fx, count: 6, isShadow: true)
                triggerAccentLight(at: pos, color: necroticCyan, intensity: 340, ticks: 7)

            case .monkeyAscensionPerch(let fighter):
                let f = game.fighters[fighter]
                let fx = Float(f.x) / 1000
                let imperialGold = UIColor(red: 1.0, green: 0.84, blue: 0.34, alpha: 0.90)
                spawnRipple(at: SCNVector3(fx, 0.08, 0.10), color: imperialGold, startScale: 0.22, maxScale: 1.45, duration: 10, vertical: false, hdrBoost: 1.30)
                emitGroundDust(atX: fx, isShadow: false, count: 10, size: 0.28, speed: 1.5)
                spawnDebrisBurst(atX: fx, count: 5, isShadow: false)

            case .monkeyPerchEvade(let fighter):
                let f = game.fighters[fighter]
                let pos = SCNVector3(Float(f.x) / 1000, 2.18, 0.24)
                emitSparks(at: pos, color: UIColor(red: 1.0, green: 0.90, blue: 0.45, alpha: 1), count: 8, speed: 3.6, size: 0.036, spread: 110)

            case .monkeyPillarSlam(let attacker, _):
                let def = game.fighters[1 - attacker]
                let fx = Float(def.x) / 1000
                let pos = impactPosition(defender: def, z: 0.38)
                let imperialGold = UIColor(red: 1.0, green: 0.82, blue: 0.26, alpha: 1)
                spawnSlashStreak(at: pos, color: imperialGold, length: 1.85, thickness: 0.20, roll: -0.78 * Float(game.fighters[attacker].facing), duration: 9, hdrBoost: 1.50)
                spawnRipple(at: SCNVector3(fx, 0.08, 0.12), color: imperialGold, startScale: 0.28, maxScale: 1.85, duration: 12, vertical: false, hdrBoost: 1.45)
                emitGroundDust(atX: fx, isShadow: false, count: 12, size: 0.34, speed: 1.8)
                emitSparks(at: pos, color: imperialGold, count: 14, speed: 5.8, size: 0.046, spread: 145)
                spawnDebrisBurst(atX: fx, count: 6, isShadow: false)
                triggerAccentLight(at: pos, color: imperialGold, intensity: 360, ticks: 6)

            default:
                break
            }
        }

        // 3. Advance all pooled billboard bursts & shader-driven effects smoothly at 60 Hz (ZERO allocations)!
        stepVisualPools(hitStopFrozen: game.hitStop > 0)
    }

    /// Advances active VFX billboard pools, sparks, shockwaves, beams & dynamic flash light by one 60Hz frame.
    /// Called automatically from `consumeStep` during normal combat, AND directly from `DuelWorld.tick`
    /// during Round-1 entrances and Phase-2 Ultimate time-freeze super-flashes so visual impacts expand smoothly!
    func stepVisualPools(hitStopFrozen: Bool) {
        // During hit-stop, let brand-new bursts bloom for 2 ticks into peak silhouette and then HOLD frozen
        // until hit-stop releases so impact flashes & steel sparks explode WITH the knockback instead of dying early!
        let dtStep: Float = 1.0 / 60.0
        for idx in sparkPool.indices where sparkPool[idx].active {
            if hitStopFrozen && sparkPool[idx].age >= 2 { continue }
            sparkPool[idx].age += 1
            let age = sparkPool[idx].age
            let dur = sparkPool[idx].duration
            if age >= dur {
                sparkPool[idx].active = false
                sparkPool[idx].node.isHidden = true
            } else {
                sparkPool[idx].velocity.y -= 9.8 * dtStep
                let v = sparkPool[idx].velocity
                var p = sparkPool[idx].node.position
                p.x += v.x * dtStep
                p.y += v.y * dtStep
                p.z += v.z * dtStep
                let node = sparkPool[idx].node
                node.position = p
                node.eulerAngles = SCNVector3(0, 0, atan2(v.y, v.x) - .pi * 0.5)
                let t = Float(age) / Float(dur)
                let fade = max(0, 1.0 - t * t)
                node.opacity = CGFloat(fade)
                node.scale = SCNVector3(sparkPool[idx].baseScaleX * (1.0 - t * 0.35),
                                        sparkPool[idx].baseScaleY * (1.0 - t * 0.25), 1)
            }
        }
        for idx in wispPool.indices where wispPool[idx].active {
            wispPool[idx].age += 1
            let age = wispPool[idx].age
            let dur = wispPool[idx].duration
            if age >= dur {
                wispPool[idx].active = false
                wispPool[idx].node.isHidden = true
            } else {
                let v = wispPool[idx].velocity
                var p = wispPool[idx].node.position
                p.x += v.x * dtStep
                p.y += v.y * dtStep
                p.z += v.z * dtStep
                wispPool[idx].velocity *= 0.94
                let t = Float(age) / Float(dur)
                let sc = wispPool[idx].startScale + (wispPool[idx].endScale - wispPool[idx].startScale) * t
                let node = wispPool[idx].node
                node.position = p
                node.scale = SCNVector3(sc, sc, 1)
                node.opacity = CGFloat(wispPool[idx].maxAlpha * (1.0 - t))
            }
        }
        for idx in dustPool.indices where dustPool[idx].active {
            dustPool[idx].age += 1
            let age = dustPool[idx].age
            let dur = dustPool[idx].duration
            if age >= dur {
                dustPool[idx].active = false
                dustPool[idx].node.isHidden = true
            } else {
                dustPool[idx].velocity.y += dustPool[idx].gravity * dtStep
                let v = dustPool[idx].velocity
                var p = dustPool[idx].node.position
                p.x += v.x * dtStep
                p.y = max(0.05, p.y + v.y * dtStep)
                p.z += v.z * dtStep
                dustPool[idx].velocity.x *= 0.93
                let t = Float(age) / Float(dur)
                let sc = dustPool[idx].startScale + (dustPool[idx].endScale - dustPool[idx].startScale) * t
                let node = dustPool[idx].node
                node.position = p
                node.scale = SCNVector3(sc, sc, 1)
                node.opacity = CGFloat(dustPool[idx].maxAlpha * (1.0 - t))
            }
        }
        for idx in crescentPool.indices where crescentPool[idx].active {
            if hitStopFrozen && crescentPool[idx].age >= 2 { continue }
            crescentPool[idx].age += 1
            let c = crescentPool[idx]
            if c.age >= c.duration {
                crescentPool[idx].active = false
                c.node.isHidden = true
            } else {
                let t = Float(c.age) / Float(c.duration)
                c.material.setValue(NSNumber(value: t), forKey: "vfxProgress")
                c.node.eulerAngles.z = (c.basePitch + c.sweepPitch * t) * c.facing
                let sc = c.startScale + (c.endScale - c.startScale) * (1 - pow(1 - t, 2))
                c.node.scale = SCNVector3(sc, sc, 1)
            }
        }
        for idx in ripplePool.indices where ripplePool[idx].active {
            ripplePool[idx].age += 1
            let r = ripplePool[idx]
            if r.age >= r.duration {
                ripplePool[idx].active = false
                r.node.isHidden = true
            } else {
                let t = Float(r.age) / Float(r.duration)
                let eased = 1 - pow(1 - t, 2.4)
                let sc = r.startScale + (r.maxScale - r.startScale) * eased
                r.node.scale = SCNVector3(sc, sc, 1)
                if r.spinSpeed != 0 {
                    if r.vertical {
                        r.node.eulerAngles.z += r.spinSpeed
                    } else {
                        r.node.eulerAngles.y += r.spinSpeed
                    }
                }
                r.material.setValue(NSNumber(value: t), forKey: "vfxProgress")
            }
        }
        for idx in impactFlashPool.indices where impactFlashPool[idx].active {
            impactFlashPool[idx].age += 1
            let f = impactFlashPool[idx]
            if f.age >= f.duration {
                impactFlashPool[idx].active = false
                f.node.isHidden = true
            } else {
                let t = Float(f.age) / Float(f.duration)
                let punch = t < 0.25 ? (0.35 + (t / 0.25) * 0.65) : (1.0 + (t - 0.25) * 0.35)
                let sc = f.peakScale * punch
                f.node.scale = SCNVector3(f.baseWidth * sc, f.baseHeight * sc, 1)
                let alpha = pow(max(0, 1 - t), 1.5)
                f.material.setValue(NSValue(scnVector4: SCNVector4(f.tintRGB.x, f.tintRGB.y, f.tintRGB.z, alpha)), forKey: "vfxTint")
            }
        }
        for idx in lightningPool.indices where lightningPool[idx].active {
            lightningPool[idx].age += 1
            let l = lightningPool[idx]
            if l.age >= l.duration {
                lightningPool[idx].active = false
                l.node.isHidden = true
            } else {
                let t = Float(l.age) / Float(l.duration)
                let flicker: Float = (l.age % 2 == 0) ? 1.0 : 0.55
                let alpha = max(0, 1 - t) * flicker
                l.material.setValue(NSValue(scnVector4: SCNVector4(l.tintRGB.x, l.tintRGB.y, l.tintRGB.z, alpha)), forKey: "vfxTint")
            }
        }
        for idx in skyBeamPool.indices where skyBeamPool[idx].active {
            skyBeamPool[idx].age += 1
            let b = skyBeamPool[idx]
            if b.age >= b.duration {
                skyBeamPool[idx].active = false
                b.node.isHidden = true
            } else {
                let t = Float(b.age) / Float(b.duration)
                let sx = (t < 0.20 ? (0.45 + 0.75 * (t / 0.20)) : (1.20 * (1.0 - (t - 0.20) * 0.65))) * b.baseWidthScale
                b.node.scale = SCNVector3(max(0.15, sx), 1, max(0.15, sx))
                let alpha = max(0, 1 - t * t)
                for mat in b.materials {
                    mat.setValue(NSNumber(value: alpha), forKey: "vfxOpacity")
                }
            }
        }
        for idx in debrisPool.indices where debrisPool[idx].active {
            debrisPool[idx].age += 1
            if debrisPool[idx].age >= debrisPool[idx].duration {
                debrisPool[idx].active = false
                debrisPool[idx].node.isHidden = true
                continue
            }
            debrisPool[idx].velocity.y -= 13.5 * dtStep
            var p = debrisPool[idx].node.position
            p.x += debrisPool[idx].velocity.x * dtStep
            p.y += debrisPool[idx].velocity.y * dtStep
            p.z += debrisPool[idx].velocity.z * dtStep
            if p.y < 0.03 {
                p.y = 0.03
                debrisPool[idx].velocity.y = abs(debrisPool[idx].velocity.y) * 0.36
                debrisPool[idx].velocity.x *= 0.72
                debrisPool[idx].velocity.z *= 0.72
            }
            debrisPool[idx].node.position = p
            let spin = debrisPool[idx].spin
            debrisPool[idx].node.eulerAngles.x += spin.x
            debrisPool[idx].node.eulerAngles.y += spin.y
            debrisPool[idx].node.eulerAngles.z += spin.z
            let fadeStart = debrisPool[idx].duration - 10
            if debrisPool[idx].age > fadeStart {
                let rem = Float(debrisPool[idx].duration - debrisPool[idx].age) / 10.0
                debrisPool[idx].node.opacity = CGFloat(max(0, rem))
            }
        }
        if flashTicks > 0 {
            flashTicks -= 1
            if flashTicks == 0 {
                flashLightNode.light?.intensity = 0
                flashLightNode.isHidden = true
            } else {
                flashLightNode.light?.intensity = flashPeakIntensity * CGFloat(flashTicks) / 9.0
            }
        }
    }

    /// Update persistent hero form auras & rotating Salvation / Light's Will ground Crusader sigil during `drawState()`.
    func updateAuras(_ game: DuelGame) {
        for i in 0..<min(2, game.fighters.count) {
            if let marker = salvationEchoMarkers[i] {
                if let inq = game.inquisitorState(i), inq.salvationCastTicks > 0 {
                    // Targeted Salvation ground warning rune right under opponent's boots before sky pillar drops!
                    let progress = 1.0 - Float(inq.salvationCastTicks) / Float(max(1, DuelInquisitorState.salvationTelegraphTicks))
                    let pulse: Float = 0.72 + 0.44 * progress
                    marker.node.isHidden = false
                    marker.node.position = SCNVector3(Float(inq.salvationCastX) / 1000, 0.05, 0.06)
                    marker.node.scale = SCNVector3(pulse, pulse, 1)
                    marker.node.eulerAngles = SCNVector3(-Float.pi / 2, -Float(game.frame) * 0.14, 0)
                    let alpha: Float = 0.55 + 0.45 * progress
                    marker.material.setValue(NSValue(scnVector4: SCNVector4(1.0, 0.90, 0.34, alpha)), forKey: "vfxTint")
                } else if let inq = game.inquisitorState(i), inq.salvationEchoTicks > 0 {
                    let progress = 1.0 - Float(inq.salvationEchoTicks) / Float(max(1, DuelInquisitorState.salvationEchoDelayTicks))
                    let pulse: Float = 0.78 + 0.34 * progress
                    marker.node.isHidden = false
                    marker.node.position = SCNVector3(Float(inq.salvationEchoX) / 1000, 0.05, 0.06)
                    marker.node.scale = SCNVector3(pulse, pulse, 1)
                    marker.node.eulerAngles = SCNVector3(-Float.pi / 2, Float(game.frame) * 0.08, 0)
                    let alpha: Float = 0.45 + 0.55 * progress
                    marker.material.setValue(NSValue(scnVector4: SCNVector4(1.0, 0.86, 0.28, alpha)), forKey: "vfxTint")
                } else {
                    marker.node.isHidden = true
                }
            }
            guard let aura = fighterAuras[i] else { continue }
            let f = game.fighters[i]
            let pos = SCNVector3(Float(f.x) / 1000, Float(f.y) / 1000 + 0.92, 0)
            let kind: AuraEmitter.AuraKind
            if let shogun = game.shogunState(i) {
                if shogun.isCataclysm { kind = .shogunCataclysm }
                else if shogun.heavyChargeTicks > 0 { kind = .shogunCharge }
                else if shogun.isInShadow { kind = .shogunShadow }
                else { kind = .none }
            } else if let emp = game.emperorState(i) {
                if emp.isBeastForm { kind = .emperorBeast }
                else { kind = .none }
            } else if let lk = game.legionKingState(i) {
                if lk.isShadowEmpowered || lk.reviveAnimTicks > 0 { kind = .shogunShadow }
                else { kind = .none }
            } else if let mk = game.monkeyKingState(i) {
                if mk.hasHeavenlyAura || mk.isPerchedOnPillar { kind = .inquisitorLight }
                else { kind = .none }
            } else if let inq = game.inquisitorState(i), inq.isInFormOfLight {
                kind = .inquisitorLight
            } else if let nonna = game.nonnaState(i) {
                if nonna.isInFlameForm { kind = .nonnaFlame }
                else if nonna.empoweredStrikeReady { kind = .nonnaEmber }
                else { kind = .none }
            } else if let mid = game.midnightState(i) {
                if mid.isPhasedOut { kind = .midnightShift }
                else if mid.isInBlinkStance { kind = .midnightBlink }
                else if mid.isInShadowForm { kind = .midnightShadow }
                else { kind = .none }
            } else {
                kind = .none
            }
            aura.update(kind: kind, position: pos)
            updateTelegraphGlint(i, game: game)
        }
    }

    /// True while fighter `i` is in the startup of a move that will shatter auto-block
    /// (shadow moves, block-breakers, Cataclysm, Form of Light, Flame Form, Midnight 4-stack Nocturne, Legion King Empowered Heavy, or Wu Yong Iaido charge >= 70%). Throws excluded.
    static func unblockableStartupProgress(_ game: DuelGame, fighter i: Int) -> Float? {
        let f = game.fighters[i]
        if f.attack == nil, let shogun = game.shogunState(i), shogun.heavyChargeTicks > 0 {
            let warnStart = (DuelShogunState.heavyFullChargeTicks * 70) / 100
            if shogun.heavyChargeTicks >= warnStart {
                let span = max(1, DuelShogunState.heavyFullChargeTicks - warnStart)
                return min(1.0, Float(shogun.heavyChargeTicks - warnStart) / Float(span))
            }
            return nil
        }
        guard let attack = f.attack else { return nil }
        let isBeast = game.emperorState(i)?.isBeastForm == true
        let data = DuelGame.data(attack.move, hero: f.hero, chargeTicks: attack.chargeTicks, ruleset: game.ruleset, isBeastForm: isBeast)
        var unblockable = data.breaksBlock || data.isShadow || game.shogunState(i)?.isCataclysm == true ||
            (f.parryEmpowerTicks > 0 && !attack.move.isKick)
        if let lk = game.legionKingState(i), lk.isShadowEmpowered && attack.move == .heavy { unblockable = true }
        if let inq = game.inquisitorState(i), inq.isInFormOfLight { unblockable = true }
        if let nonna = game.nonnaState(i), nonna.isInFlameForm { unblockable = true }
        if let mid = game.midnightState(i), mid.isNocturneReady && !attack.move.isKick { unblockable = true }
        guard unblockable, !data.isThrow, data.startup > 0, attack.age < data.startup else { return nil }
        return Float(attack.age) / Float(max(1, data.startup))
    }

    /// Flash a red glint on the attacker during the startup of moves that will
    /// shatter auto-block (shadow moves, block-breakers, Form of Light, Flame Form),
    /// mirroring Shadow Fight's unblockable warning so the defender can react.
    private func updateTelegraphGlint(_ i: Int, game: DuelGame) {
        guard let glint = telegraphGlints[i] else { return }
        guard let t = Self.unblockableStartupProgress(game, fighter: i) else {
            glint.node.isHidden = true
            return
        }
        let f = game.fighters[i]
        // Quick bloom-in, hold, then a sharp final twinkle right before the strike.
        let envelope = t < 0.25 ? t / 0.25 : (t > 0.82 ? 1.0 + (t - 0.82) * 2.2 : 1.0)
        let scale = 0.55 + 0.55 * envelope
        let facing = Float(f.facing)
        glint.node.isHidden = false
        if let focus = latestBladeFocusPoints[i] {
            glint.node.position = SCNVector3(focus.x, focus.y, max(0.32, focus.z + 0.14))
        } else {
            glint.node.position = SCNVector3(Float(f.x) / 1000 + facing * 0.32, Float(f.y) / 1000 + 1.32, 0.35)
        }
        glint.node.scale = SCNVector3(scale, scale, 1)
        let alpha = min(1, 0.35 + 0.65 * envelope)
        glint.material.setValue(NSValue(scnVector4: SCNVector4(1.0, 0.16, 0.10, alpha)), forKey: "vfxTint")
    }

    /// Build a compact subtle brass Stigmata mark hovering above branded foes (no glowing mandala).
    static func makeStigmataSigilNode() -> SCNNode {
        DuelProceduralVFXAssets.prepare()
        let plane = SCNPlane(width: 0.28, height: 0.28)
        plane.materials = [makeHDRGlowMaterial(
            texture: DuelProceduralVFXAssets.crusaderSigil,
            color: UIColor(red: 0.92, green: 0.80, blue: 0.44, alpha: 0.52),
            hdrBoost: 0.92
        )]
        let node = SCNNode(geometry: plane)
        node.castsShadow = false
        node.renderingOrder = 18
        return node
    }

    /// Build a restrained steel parry deflection glint (NO neon bubble/ring over blocking fighters).
    static func makeGuardWardNode() -> SCNNode {
        DuelProceduralVFXAssets.prepare()
        let container = SCNNode()
        let arcPlane = SCNPlane(width: 0.34, height: 0.48)
        arcPlane.materials = [makeHDRGlowMaterial(
            texture: DuelProceduralVFXAssets.slashCrescent,
            color: UIColor(red: 0.80, green: 0.86, blue: 0.92, alpha: 0.36),
            hdrBoost: 0.92
        )]
        let arcNode = SCNNode(geometry: arcPlane)
        arcNode.eulerAngles = SCNVector3(0, Float.pi / 2, -0.18)
        arcNode.castsShadow = false
        arcNode.renderingOrder = 16
        container.addChildNode(arcNode)
        return container
    }

    /// Build a restrained narrow pale-daylight Salvation shaft (zero glowing floor mandala).
    static func makeSalvationPillarNode() -> SCNNode {
        DuelProceduralVFXAssets.prepare()
        let container = SCNNode()
        let paleSun = SCNVector4(0.95, 0.86, 0.56, 0.44)
        for angle in [Float(0), Float.pi * 0.38] {
            let plane = SCNPlane(width: 0.42, height: 3.15)
            let mat = SCNMaterial()
            mat.diffuse.contents = DuelProceduralVFXAssets.energyBeam
            mat.lightingModel = .constant
            mat.isDoubleSided = true
            mat.transparencyMode = .aOne
            mat.blendMode = .add
            mat.writesToDepthBuffer = false
            mat.shaderModifiers = [.fragment: DuelVFXShaders.godRayBeamFragment]
            mat.setValue(NSValue(scnVector4: paleSun), forKey: "vfxTint")
            mat.setValue(NSNumber(value: Float(0.95)), forKey: "vfxHdrBoost")
            mat.setValue(NSNumber(value: Float(0.62)), forKey: "vfxOpacity")
            plane.materials = [mat]
            let n = SCNNode(geometry: plane)
            n.eulerAngles = SCNVector3(0, angle, 0)
            n.castsShadow = false
            n.renderingOrder = 16
            container.addChildNode(n)
        }
        let motes = SCNParticleSystem()
        motes.particleImage = DuelProceduralVFXAssets.sparkNeedle
        motes.particleColor = UIColor(red: 0.96, green: 0.88, blue: 0.58, alpha: 0.65)
        motes.birthRate = 10
        motes.particleLifeSpan = 0.36
        motes.particleSize = 0.042
        motes.particleVelocity = 1.9
        motes.spreadingAngle = 14
        motes.stretchFactor = 0.03
        motes.emittingDirection = SCNVector3(0, 1, 0)
        motes.blendMode = .additive
        motes.isLightingEnabled = false
        container.addParticleSystem(motes)
        return container
    }

    /// Build a forged dark-steel Kunai with subtle cold air slipstream for Sun Deng.
    static func makeShadowKunaiNode() -> SCNNode {
        DuelProceduralVFXAssets.prepare()
        func kunaiPart(_ geom: SCNGeometry, diffuse: UIColor, emission: UIColor, additive: Bool = false) -> SCNNode {
            let m = SCNMaterial()
            m.diffuse.contents = diffuse
            m.emission.contents = emission
            m.lightingModel = additive ? .constant : .physicallyBased
            m.metalness.contents = 0.92
            m.roughness.contents = 0.22
            if additive { m.blendMode = .add; m.writesToDepthBuffer = false }
            geom.materials = [m]
            let n = SCNNode(geometry: geom)
            n.castsShadow = false
            return n
        }
        let container = SCNNode()
        let blade = kunaiPart(SCNCone(topRadius: 0.004, bottomRadius: 0.038, height: 0.32),
                              diffuse: UIColor(red: 0.68, green: 0.72, blue: 0.76, alpha: 1),
                              emission: UIColor(red: 0.06, green: 0.10, blue: 0.14, alpha: 0.25))
        blade.eulerAngles = SCNVector3(0, 0, -Float.pi / 2)
        blade.position = SCNVector3(0.14, 0, 0)
        container.addChildNode(blade)

        let hilt = kunaiPart(SCNCylinder(radius: 0.015, height: 0.13),
                             diffuse: UIColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1),
                             emission: UIColor.clear)
        hilt.eulerAngles = SCNVector3(0, 0, -Float.pi / 2)
        hilt.position = SCNVector3(-0.08, 0, 0)
        container.addChildNode(hilt)

        let wakePlane = SCNPlane(width: 0.44, height: 0.09)
        wakePlane.materials = [makeHDRGlowMaterial(
            texture: DuelProceduralVFXAssets.slashStreak,
            color: UIColor(red: 0.72, green: 0.80, blue: 0.86, alpha: 0.52),
            hdrBoost: 0.95
        )]
        let wake = SCNNode(geometry: wakePlane)
        wake.position = SCNVector3(-0.16, 0, 0)
        wake.castsShadow = false
        container.addChildNode(wake)

        let trail = SCNParticleSystem()
        trail.particleImage = DuelProceduralVFXAssets.sparkNeedle
        trail.particleColor = UIColor(red: 0.76, green: 0.84, blue: 0.90, alpha: 0.56)
        trail.birthRate = 14
        trail.particleLifeSpan = 0.14
        trail.particleSize = 0.042
        trail.particleVelocity = 1.8
        trail.stretchFactor = 0.04
        trail.spreadingAngle = 10
        trail.emittingDirection = SCNVector3(-1, 0, 0)
        trail.blendMode = .additive
        trail.isLightingEnabled = false
        container.addParticleSystem(trail)
        return container
    }

    /// Build a crystalline void-violet Shadow Spike Bolt for Liu Quanwei (Emperor & Shadow Beast).
    static func makeEmperorShadowDartNode() -> SCNNode {
        DuelProceduralVFXAssets.prepare()
        let container = SCNNode()

        let coreGeom = SCNCone(topRadius: 0.005, bottomRadius: 0.052, height: 0.40)
        let coreMat = SCNMaterial()
        coreMat.diffuse.contents = UIColor(red: 0.14, green: 0.06, blue: 0.26, alpha: 1)
        coreMat.emission.contents = UIColor(red: 0.72, green: 0.32, blue: 1.0, alpha: 1)
        coreMat.emission.intensity = 1.65
        coreMat.metalness.contents = 0.70
        coreMat.roughness.contents = 0.18
        coreMat.lightingModel = .physicallyBased
        coreGeom.materials = [coreMat]
        let core = SCNNode(geometry: coreGeom)
        core.eulerAngles = SCNVector3(0, 0, -Float.pi / 2)
        core.position = SCNVector3(0.16, 0, 0)
        core.castsShadow = false
        container.addChildNode(core)

        let wakePlane = SCNPlane(width: 0.62, height: 0.15)
        wakePlane.materials = [makeHDRGlowMaterial(
            texture: DuelProceduralVFXAssets.slashStreak,
            color: UIColor(red: 0.66, green: 0.28, blue: 1.0, alpha: 0.85),
            hdrBoost: 1.65
        )]
        let wake = SCNNode(geometry: wakePlane)
        wake.position = SCNVector3(-0.18, 0, 0)
        wake.castsShadow = false
        container.addChildNode(wake)

        let trail = SCNParticleSystem()
        trail.particleImage = DuelProceduralVFXAssets.sparkNeedle
        trail.particleColor = UIColor(red: 0.68, green: 0.34, blue: 1.0, alpha: 0.90)
        trail.birthRate = 24
        trail.particleLifeSpan = 0.18
        trail.particleSize = 0.056
        trail.particleVelocity = 2.2
        trail.stretchFactor = 0.05
        trail.spreadingAngle = 18
        trail.emittingDirection = SCNVector3(-1, 0, 0)
        trail.blendMode = .additive
        trail.isLightingEnabled = false
        container.addParticleSystem(trail)
        return container
    }

    /// Fires a bespoke zero-stutter Round-1 entrance VFX burst when a hero finishes their entrance pose.
    func triggerHeroEntranceBurst(hero: DuelGame.Hero, x: Float, facing: Float) {
        let origin = SCNVector3(x, 0.95, 0.24)
        switch hero {
        case .wuYong:
            let cyan = UIColor(red: 0.28, green: 0.88, blue: 1.0, alpha: 0.96)
            spawnSlashStreak(at: SCNVector3(x + facing * 0.36, 1.15, 0.28), color: cyan, length: 2.05, thickness: 0.22, roll: -0.32 * facing, duration: 12, hdrBoost: 1.75)
            spawnRipple(at: SCNVector3(x, 0.08, 0.14), color: cyan, startScale: 0.25, maxScale: 1.95, duration: 14, vertical: false, hdrBoost: 1.65)
            emitWisps(at: origin, color: UIColor(red: 0.04, green: 0.10, blue: 0.22, alpha: 0.72), count: 20, size: 0.42, speed: 2.4, life: 0.44, spread: 135)
            triggerAccentLight(at: origin, color: cyan, intensity: 440, ticks: 8)
        case .gale:
            // Xu Xiao warhorse dismount & heavy greatsword plant shockwave
            let spectralIce = UIColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 0.98)
            spawnSkyBeam(atX: x, color: spectralIce, width: 0.68, duration: 13)
            spawnRipple(at: SCNVector3(x, 0.08, 0.14), color: spectralIce, startScale: 0.30, maxScale: 2.35, duration: 16, vertical: false, hdrBoost: 1.85)
            emitGroundDust(atX: x, isShadow: true, count: 24, size: 0.50, speed: 2.5)
            emitSparks(at: SCNVector3(x, 0.45, 0.24), color: spectralIce, count: 28, speed: 6.4, size: 0.075, spread: 155)
            triggerAccentLight(at: origin, color: spectralIce, intensity: 480, ticks: 9)
        case .ember:
            // Sun Deng golden-cloud sky landing & Jingu Bang shockwave
            let gold = UIColor(red: 1.0, green: 0.82, blue: 0.22, alpha: 0.98)
            spawnRipple(at: SCNVector3(x, 0.08, 0.14), color: gold, startScale: 0.28, maxScale: 2.35, duration: 15, vertical: false, hdrBoost: 1.85)
            emitGroundDust(atX: x, isShadow: false, count: 22, size: 0.46, speed: 2.4)
            emitSparks(at: SCNVector3(x, 0.55, 0.24), color: gold, count: 28, speed: 6.6, size: 0.08, spread: 160)
            triggerAccentLight(at: origin, color: gold, intensity: 480, ticks: 9)
        case .liu:
            // Liu Quanwei imperial violet-gold shadow mist & lightning arrival
            let imperialViolet = UIColor(red: 0.74, green: 0.32, blue: 1.0, alpha: 0.96)
            spawnLightning(at: SCNVector3(x, 1.15, 0.26), color: imperialViolet, height: 1.85, roll: 0.12 * facing, duration: 11, hdrBoost: 1.85)
            spawnRipple(at: SCNVector3(x, 0.08, 0.14), color: imperialViolet, startScale: 0.26, maxScale: 2.10, duration: 15, vertical: false, hdrBoost: 1.75)
            emitWisps(at: origin, color: UIColor(red: 0.16, green: 0.05, blue: 0.28, alpha: 0.72), count: 22, size: 0.44, speed: 2.5, life: 0.44, spread: 145)
            triggerAccentLight(at: origin, color: imperialViolet, intensity: 460, ticks: 8)
        }
    }

    /// Emits lightweight pooled continuous motion trails during the 3.4s dual-spotlight Round-1 entrances
    /// (Sun Deng billowing golden somersault cloud `筋斗云`, Xu Xiao spectral hoof frost embers,
    /// Wu Yong drifting ink mist, Liu Quanwei imperial violet shadow sparks).
    func triggerEntranceTrail(hero: DuelGame.Hero, x: Float, y: Float, facing: Float) {
        switch hero {
        case .gale:
            let frost = UIColor(red: 0.24, green: 0.92, blue: 1.0, alpha: 0.95)
            emitSparks(at: SCNVector3(x - facing * 0.28, max(0.14, y * 0.15), 0.14),
                       color: frost, count: 4, speed: 3.4, size: 0.054, spread: 55,
                       direction: SCNVector3(-facing * 0.9, 0.45, 0))
            emitGroundDust(atX: x - facing * 0.25, isShadow: true, count: 3, size: 0.34, speed: 1.5,
                           direction: SCNVector3(-facing * 0.85, 0.45, 0))
        case .ember:
            // Billowing golden-white somersault cloud (筋斗云) cushions Sun Deng's descent!
            let cloudGold = UIColor(red: 1.0, green: 0.90, blue: 0.56, alpha: 0.88)
            let cloudWhite = UIColor(red: 1.0, green: 0.97, blue: 0.84, alpha: 0.82)
            let footPos = SCNVector3(x, max(0.18, y + 0.08), 0.16)
            emitWisps(at: footPos, color: cloudWhite, count: 5, size: 0.52, speed: 1.35, life: 0.38, spread: 95)
            emitWisps(at: SCNVector3(x - facing * 0.16, max(0.14, y + 0.02), 0.12),
                      color: cloudGold, count: 3, size: 0.40, speed: 1.65, life: 0.34, spread: 110)
            emitSparks(at: footPos, color: UIColor(red: 1.0, green: 0.84, blue: 0.26, alpha: 1),
                       count: 4, speed: 2.8, size: 0.048, spread: 130)
        case .wuYong:
            let ink = UIColor(red: 0.04, green: 0.10, blue: 0.22, alpha: 0.64)
            let cyan = UIColor(red: 0.26, green: 0.90, blue: 1.0, alpha: 0.92)
            emitWisps(at: SCNVector3(x - facing * 0.18, y + 0.85, 0.16),
                      color: ink, count: 4, size: 0.38, speed: 1.5, life: 0.36, spread: 90)
            emitSparks(at: SCNVector3(x + facing * 0.12, y + 1.05, 0.22),
                       color: cyan, count: 3, speed: 2.6, size: 0.044, spread: 100)
        case .liu:
            let voidMist = UIColor(red: 0.18, green: 0.06, blue: 0.34, alpha: 0.68)
            let violet = UIColor(red: 0.78, green: 0.34, blue: 1.0, alpha: 0.95)
            emitWisps(at: SCNVector3(x, y + 0.92, 0.16),
                      color: voidMist, count: 4, size: 0.40, speed: 1.6, life: 0.38, spread: 115)
            emitSparks(at: SCNVector3(x, y + 1.08, 0.22),
                       color: violet, count: 4, speed: 3.1, size: 0.050, spread: 145)
        }
    }
}

/// Bounded ring-pool of persistent combat floor scars (cracked stone impacts & scorch rings)
/// laid flat on the courtyard flagstones (`y = 0.018`) during slams, guard breaks, and heavy throws.
/// Hard-capped at 8 decals with smooth 6.5s fadeout for zero memory or draw-call growth.
@MainActor
final class DuelGroundDecalPool {
    enum Kind {
        case stoneCrack
        case scorchRing
    }

    private struct DecalSlot {
        let node: SCNNode
        let material: SCNMaterial
        var currentKind: Kind = .stoneCrack
        var active = false
        var age = 0
        var peakOpacity: Float = 0.42
    }

    private weak var parentRoot: SCNNode?
    private var slots: [DecalSlot] = []
    private var cursor = 0
    private static let maxDecals = 8
    private static let appearTicks = 4
    private static let holdEndTicks = 220
    private static let totalTicks = 316
    private static var cachedCrackTex: UIImage?
    private static var cachedScorchTex: UIImage?

    func attach(to root: SCNNode) {
        if parentRoot === root && !slots.isEmpty {
            clear()
            return
        }
        for slot in slots {
            slot.node.removeAllActions()
            slot.node.removeFromParentNode()
        }
        slots.removeAll(keepingCapacity: true)
        parentRoot = root
        cursor = 0
        let crackTex = Self.crackTexture()
        _ = Self.scorchTexture()
        for _ in 0..<Self.maxDecals {
            let plane = SCNPlane(width: 1.0, height: 1.0)
            let mat = SCNMaterial()
            mat.diffuse.contents = crackTex
            mat.lightingModel = .constant
            mat.writesToDepthBuffer = false
            mat.isDoubleSided = false
            mat.transparencyMode = .aOne
            plane.materials = [mat]

            let node = SCNNode(geometry: plane)
            node.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            node.opacity = 0.0
            node.castsShadow = false
            node.renderingOrder = 1
            node.isHidden = true
            root.addChildNode(node)
            slots.append(DecalSlot(node: node, material: mat))
        }
    }

    func clear() {
        for idx in slots.indices {
            slots[idx].active = false
            slots[idx].age = 0
            slots[idx].node.opacity = 0.0
            slots[idx].node.isHidden = true
        }
        cursor = 0
    }

    static func prewarmTextures() {
        _ = crackTexture()
        _ = scorchTexture()
    }

    func spawn(atX xMeters: Float, kind: Kind, scale: Float = 1.0) {
        guard !slots.isEmpty else { return }
        let idx = cursor
        cursor = (cursor + 1) % slots.count
        if slots[idx].currentKind != kind {
            slots[idx].currentKind = kind
            slots[idx].material.diffuse.contents = (kind == .stoneCrack) ? Self.crackTexture() : Self.scorchTexture()
        }
        let peak: Float = (kind == .stoneCrack) ? 0.44 : 0.38
        slots[idx].active = true
        slots[idx].age = 0
        slots[idx].peakOpacity = peak

        let size = max(0.58, min(1.95, 0.96 * scale))
        let node = slots[idx].node
        node.eulerAngles = SCNVector3(-Float.pi / 2, Float(idx) * 1.17, 0)
        node.position = SCNVector3(xMeters, 0.003, 0.04)
        node.scale = SCNVector3(size, size, 1)
        node.opacity = CGFloat(peak * 0.25)
        node.isHidden = false
    }

    /// Deterministic 60Hz decal lifecycle update (ZERO SCNAction allocations!).
    func step() {
        for idx in slots.indices where slots[idx].active {
            slots[idx].age += 1
            let age = slots[idx].age
            let peak = slots[idx].peakOpacity
            if age >= Self.totalTicks {
                slots[idx].active = false
                slots[idx].node.opacity = 0.0
                slots[idx].node.isHidden = true
            } else if age <= Self.appearTicks {
                let t = Float(age) / Float(Self.appearTicks)
                slots[idx].node.opacity = CGFloat(peak * t)
            } else if age > Self.holdEndTicks {
                let fadeT = Float(age - Self.holdEndTicks) / Float(Self.totalTicks - Self.holdEndTicks)
                slots[idx].node.opacity = CGFloat(peak * max(0, 1.0 - fadeT))
            }
        }
    }

    private static func crackTexture() -> UIImage {
        if let cached = cachedCrackTex { return cached }
        let dim = 256
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: dim, height: dim))
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let cx = CGFloat(dim) * 0.5
            let cy = CGFloat(dim) * 0.5
            // Subtle weathered limestone dust halo (zero pitch-black ink puddle!)
            let cs = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(red: 0.24, green: 0.22, blue: 0.19, alpha: 0.24).cgColor,
                    UIColor(red: 0.30, green: 0.27, blue: 0.23, alpha: 0.10).cgColor,
                    UIColor(red: 0.30, green: 0.27, blue: 0.23, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.46, 1.0]
            ) {
                cg.drawRadialGradient(grad, startCenter: CGPoint(x: cx, y: cy), startRadius: 6,
                                      endCenter: CGPoint(x: cx, y: cy), endRadius: cx * 0.86, options: [])
            }
            // Crisp hairline stone-chiseled fissures with pale stone bevel edge
            cg.setLineCap(.round)
            for ray in 0..<9 {
                let baseAngle = (CGFloat(ray) / 9.0) * .pi * 2.0 + 0.21
                let len = cx * (0.42 + 0.34 * CGFloat((ray * 37) % 10) / 10.0)
                let startR: CGFloat = 5.0
                let startPt = CGPoint(x: cx + cos(baseAngle) * startR, y: cy + sin(baseAngle) * startR)
                let midR = len * 0.50
                let bend = baseAngle + (ray.isMultiple(of: 2) ? 0.18 : -0.15)
                let midPt = CGPoint(x: cx + cos(bend) * midR, y: cy + sin(bend) * midR)
                let endPt = CGPoint(x: cx + cos(baseAngle) * len, y: cy + sin(baseAngle) * len)

                // Sunlit pale limestone micro-bevel beside each hairline crack
                cg.setStrokeColor(UIColor(red: 0.82, green: 0.78, blue: 0.70, alpha: 0.32).cgColor)
                cg.setLineWidth(ray.isMultiple(of: 2) ? 2.2 : 1.4)
                cg.move(to: CGPoint(x: startPt.x + 1.0, y: startPt.y + 1.0))
                cg.addLine(to: CGPoint(x: midPt.x + 1.0, y: midPt.y + 1.0))
                cg.addLine(to: CGPoint(x: endPt.x + 1.0, y: endPt.y + 1.0))
                cg.strokePath()

                // Weathered slate fissure core
                cg.setStrokeColor(UIColor(red: 0.18, green: 0.17, blue: 0.15, alpha: 0.62).cgColor)
                cg.setLineWidth(ray.isMultiple(of: 2) ? 1.5 : 1.0)
                cg.move(to: startPt)
                cg.addLine(to: midPt)
                cg.addLine(to: endPt)
                cg.strokePath()
            }
        }
        cachedCrackTex = img
        return img
    }

    private static func scorchTexture() -> UIImage {
        if let cached = cachedScorchTex { return cached }
        let dim = 256
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: dim, height: dim))
        let img = renderer.image { ctx in
            let cg = ctx.cgContext
            let cx = CGFloat(dim) * 0.5
            let cy = CGFloat(dim) * 0.5
            let cs = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(
                colorsSpace: cs,
                colors: [
                    UIColor(red: 0.16, green: 0.14, blue: 0.15, alpha: 0.36).cgColor,
                    UIColor(red: 0.34, green: 0.15, blue: 0.08, alpha: 0.24).cgColor,
                    UIColor(red: 0.16, green: 0.12, blue: 0.10, alpha: 0.0).cgColor,
                ] as CFArray,
                locations: [0.0, 0.52, 1.0]
            ) {
                cg.drawRadialGradient(grad, startCenter: CGPoint(x: cx, y: cy), startRadius: 6,
                                      endCenter: CGPoint(x: cx, y: cy), endRadius: cx * 0.90, options: [])
            }
        }
        cachedScorchTex = img
        return img
    }
}
