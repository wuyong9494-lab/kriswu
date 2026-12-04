import SceneKit
import UIKit

/// Next-Gen Cinema Post-Processing pipeline for《裂隙对决》/《裂隙武录》:
///   1. Hardware 16x16x16 ACES Filmic Split-Tone 3D Color Grading LUT (`camera.colorGrading.contents`)
///      delivering rich deep blacks, warm golden sunlit armor highlights, cool ink-stone shadows,
///      and natural skin highlight rolloff at 0 extra render-pass cost.
///   2. Dynamic Metal `SCNTechnique` combat-impact pulse (radial RGB chromatic aberration +
///      impact flash + cinema vignette) that engages only during Peak Impact frames
///      (Perfect Parry, Guard Break, Blade Clash, Critical, Shadow Ultimates) and cleanly
///      detaches when idle to preserve 100% native MSAA & thermal efficiency.
@MainActor
final class DuelCinematicPostProcess {
    enum ImpactTint: Float {
        case gold = 0.0
        case shadowCyan = 1.0
        case crimsonBreak = 2.0
    }

    private static var cachedLUTs: [DuelStageTheme: UIImage] = [:]

    private let technique: SCNTechnique?
    private var chromaLevel: Float = 0
    private var flashLevel: Float = 0
    private var vignetteLevel: Float = 0
    private var tintMode: Float = 0
    private var attached = false

    init() {
        let definition: [String: Any] = [
            "passes": [
                "cinema_impact": [
                    "draw": "DRAW_QUAD",
                    "metalVertexShader": "duelCinemaQuadVertex",
                    "metalFragmentShader": "duelCinemaImpactFragment",
                    "inputs": [
                        "colorSampler": "COLOR",
                        "cinemaParams": "cinemaParamsSymbol",
                    ],
                    "outputs": [
                        "color": "COLOR",
                    ],
                ],
            ],
            "sequence": ["cinema_impact"],
            "symbols": [
                "cinemaParamsSymbol": ["type": "vec4"],
            ],
        ]
        self.technique = SCNTechnique(dictionary: definition)
    }

    /// Triggers a short, punchy GPU post-process pulse on major combat events.
    func triggerImpact(chroma: Float, flash: Float, vignette: Float = 0.55, tint: ImpactTint = .gold) {
        chromaLevel = max(chromaLevel, min(1.0, chroma))
        flashLevel = max(flashLevel, min(1.0, flash))
        vignetteLevel = max(vignetteLevel, min(1.0, vignette))
        tintMode = tint.rawValue
    }

    /// Advances smooth exponential decay and binds/unbinds the Metal technique on `view`.
    func step(on view: SCNView, allowPostFX: Bool) {
        guard allowPostFX, let technique else {
            if attached {
                view.technique = nil
                attached = false
            }
            chromaLevel = 0
            flashLevel = 0
            vignetteLevel = 0
            return
        }
        if chromaLevel > 0.008 || flashLevel > 0.008 || vignetteLevel > 0.008 {
            if !attached {
                view.technique = technique
                attached = true
            }
            let params = SCNVector4(chromaLevel, flashLevel, vignetteLevel, tintMode)
            technique.setObject(NSValue(scnVector4: params), forKeyedSubscript: "cinemaParamsSymbol" as NSCopying)
            chromaLevel *= 0.80
            flashLevel *= 0.72
            vignetteLevel *= 0.84
        } else {
            chromaLevel = 0
            flashLevel = 0
            vignetteLevel = 0
            if attached {
                view.technique = nil
                attached = false
            }
        }
    }

    func detach(from view: SCNView) {
        if attached {
            view.technique = nil
            attached = false
        }
        chromaLevel = 0
        flashLevel = 0
        vignetteLevel = 0
    }

    /// Generates a cached 256×16 (16³ slice strip) ACES Filmic + Shadow-Cool / Highlight-Warm
    /// hardware 3D Color Grading LUT tailored for each stage atmosphere.
    static func colorGradingLUT(for theme: DuelStageTheme) -> UIImage {
        if let cached = cachedLUTs[theme] { return cached }
        let dim = 16
        let width = dim * dim // 256
        let height = dim      // 16
        var pixels = [UInt8](repeating: 255, count: width * height * 4)

        // Subtle per-stage cinema split-tone calibration (preserves natural skin & matte cloth!)
        let shadowTint: (Double, Double, Double)
        let highlightTint: (Double, Double, Double)
        let contrastLift: Double
        switch theme {
        case .sanctuary:
            shadowTint = (0.95, 0.98, 1.04)     // cool stone ink shadows
            highlightTint = (1.04, 1.00, 0.94)  // warm sunset gold highlights
            contrastLift = 1.07
        case .bambooShrine:
            shadowTint = (0.93, 0.99, 1.06)     // silver moonlight blue-teal shadows
            highlightTint = (1.03, 1.00, 0.95)  // lantern amber highlights
            contrastLift = 1.06
        case .crimsonCliff:
            shadowTint = (0.96, 0.95, 1.02)     // volcanic slate shadows
            highlightTint = (1.06, 0.98, 0.91)  // forged ember highlights
            contrastLift = 1.08
        case .frostBridge:
            shadowTint = (0.92, 0.98, 1.08)     // glacial steel-blue shadows
            highlightTint = (1.02, 1.01, 0.98)  // crisp mountain sun highlights
            contrastLift = 1.06
        }

        func acesFilmicBlend(_ x: Double) -> Double {
            // Subtle Narkowicz ACES curve blended 38% with sRGB linear response to deepen
            // darks and roll off bright highlights cleanly without crushing face skin tones.
            let lin = pow(max(0.0, min(1.0, x)), 2.2)
            let num = lin * (2.51 * lin + 0.03)
            let den = lin * (2.43 * lin + 0.59) + 0.14
            let mapped = max(0.0, min(1.0, num / max(den, 0.0001)))
            let srgbACES = pow(mapped, 1.0 / 2.2)
            return x * 0.62 + srgbACES * 0.38
        }

        for b in 0..<dim {
            let bf = Double(b) / Double(dim - 1)
            for g in 0..<dim {
                let gf = Double(g) / Double(dim - 1)
                for r in 0..<dim {
                    let rf = Double(r) / Double(dim - 1)
                    var cr = acesFilmicBlend(rf)
                    var cg = acesFilmicBlend(gf)
                    var cb = acesFilmicBlend(bf)

                    // Gentle S-curve cinema contrast around mid-gray (0.48)
                    cr = max(0.0, min(1.0, (cr - 0.48) * contrastLift + 0.48))
                    cg = max(0.0, min(1.0, (cg - 0.48) * contrastLift + 0.48))
                    cb = max(0.0, min(1.0, (cb - 0.48) * contrastLift + 0.48))

                    // Split-tone grade: cool dark shadows, warm sunlit highlights
                    let luma = 0.2126 * cr + 0.7152 * cg + 0.0722 * cb
                    let hiWeight = max(0.0, min(1.0, (luma - 0.25) / 0.65))
                    let tr = shadowTint.0 * (1.0 - hiWeight) + highlightTint.0 * hiWeight
                    let tg = shadowTint.1 * (1.0 - hiWeight) + highlightTint.1 * hiWeight
                    let tb = shadowTint.2 * (1.0 - hiWeight) + highlightTint.2 * hiWeight

                    cr = max(0.0, min(1.0, cr * tr))
                    cg = max(0.0, min(1.0, cg * tg))
                    cb = max(0.0, min(1.0, cb * tb))

                    let x = b * dim + r
                    let y = g
                    let idx = (y * width + x) * 4
                    pixels[idx + 0] = UInt8(max(0, min(255, Int((cr * 255.0).rounded()))))
                    pixels[idx + 1] = UInt8(max(0, min(255, Int((cg * 255.0).rounded()))))
                    pixels[idx + 2] = UInt8(max(0, min(255, Int((cb * 255.0).rounded()))))
                    pixels[idx + 3] = 255
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            return UIImage()
        }
        let image = UIImage(cgImage: cgImage)
        cachedLUTs[theme] = image
        return image
    }

    /// Creates a roaring stylized fire/ember particle system to crown iron braziers
    /// (replacing static glowing spheres with genuine animated courtyard flames).
    static func makeBrazierFlameEmitter(isVolcanic: Bool) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.birthRate = isVolcanic ? 34 : 24
        ps.particleLifeSpan = isVolcanic ? 0.85 : 0.72
        ps.particleLifeSpanVariation = 0.25
        ps.particleSize = isVolcanic ? 0.17 : 0.13
        ps.particleSizeVariation = 0.06
        ps.particleVelocity = isVolcanic ? 0.95 : 0.72
        ps.particleVelocityVariation = 0.30
        ps.spreadingAngle = 22
        ps.emittingDirection = SCNVector3(0, 1, 0)
        ps.acceleration = SCNVector3(0.18, 0.65, 0)
        ps.emitterShape = SCNSphere(radius: 0.13)
        ps.birthLocation = .volume
        ps.particleImage = DuelProceduralVFXAssets.smokeWisp
        ps.blendMode = .additive
        ps.isLightingEnabled = false
        ps.particleColor = isVolcanic
            ? UIColor(red: 1.0, green: 0.44, blue: 0.10, alpha: 0.92)
            : UIColor(red: 1.0, green: 0.60, blue: 0.18, alpha: 0.88)
        ps.particleColorVariation = SCNVector4(0.06, 0.16, 0.08, 0.12)
        let sizeAnim = CAKeyframeAnimation()
        sizeAnim.values = [0.65, 1.15, 0.25]
        sizeAnim.keyTimes = [0.0, 0.32, 1.0]
        ps.propertyControllers = [
            .size: SCNParticlePropertyController(animation: sizeAnim),
        ]
        return ps
    }

    /// Creates rising glowing sparks above braziers & torches.
    static func makeBrazierSparkEmitter(isVolcanic: Bool) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.birthRate = isVolcanic ? 16 : 10
        ps.particleLifeSpan = 1.65
        ps.particleLifeSpanVariation = 0.55
        ps.particleSize = 0.032
        ps.particleSizeVariation = 0.015
        ps.particleVelocity = 1.15
        ps.particleVelocityVariation = 0.45
        ps.spreadingAngle = 38
        ps.emittingDirection = SCNVector3(0.12, 1, 0)
        ps.acceleration = SCNVector3(0.28, 0.22, 0.06)
        ps.emitterShape = SCNSphere(radius: 0.16)
        ps.particleImage = DuelProceduralVFXAssets.sparkNeedle
        ps.blendMode = .additive
        ps.isLightingEnabled = false
        ps.particleColor = UIColor(red: 1.0, green: 0.82, blue: 0.38, alpha: 1.0)
        return ps
    }

    /// Creates subtle drifting ambient atmospheric particles tailored to each stage
    /// (floating sanctuary sun-motes, bamboo fireflies, volcanic ash embers, frost snow).
    static func makeStageAtmosphereEmitter(theme: DuelStageTheme) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.emitterShape = SCNBox(width: 11.0, height: 3.6, length: 5.0, chamferRadius: 0)
        ps.birthLocation = .volume
        ps.isLightingEnabled = false
        switch theme {
        case .sanctuary:
            ps.birthRate = 9
            ps.particleLifeSpan = 5.5
            ps.particleLifeSpanVariation = 2.0
            ps.particleSize = 0.042
            ps.particleSizeVariation = 0.02
            ps.particleVelocity = 0.22
            ps.particleVelocityVariation = 0.12
            ps.emittingDirection = SCNVector3(0.65, -0.22, 0.10)
            ps.spreadingAngle = 35
            ps.particleImage = DuelProceduralVFXAssets.sparkNeedle
            ps.blendMode = .additive
            ps.particleColor = UIColor(red: 1.0, green: 0.86, blue: 0.58, alpha: 0.55)
        case .bambooShrine:
            ps.birthRate = 11
            ps.particleLifeSpan = 4.8
            ps.particleLifeSpanVariation = 1.6
            ps.particleSize = 0.048
            ps.particleSizeVariation = 0.022
            ps.particleVelocity = 0.18
            ps.particleVelocityVariation = 0.10
            ps.emittingDirection = SCNVector3(0.35, 0.25, 0.0)
            ps.spreadingAngle = 60
            ps.particleImage = DuelProceduralVFXAssets.sparkNeedle
            ps.blendMode = .additive
            ps.particleColor = UIColor(red: 0.88, green: 1.0, blue: 0.62, alpha: 0.72)
        case .crimsonCliff:
            ps.birthRate = 18
            ps.particleLifeSpan = 3.6
            ps.particleLifeSpanVariation = 1.2
            ps.particleSize = 0.040
            ps.particleSizeVariation = 0.018
            ps.particleVelocity = 0.68
            ps.particleVelocityVariation = 0.28
            ps.emittingDirection = SCNVector3(0.55, 0.78, 0.12)
            ps.spreadingAngle = 35
            ps.particleImage = DuelProceduralVFXAssets.sparkNeedle
            ps.blendMode = .additive
            ps.particleColor = UIColor(red: 1.0, green: 0.52, blue: 0.16, alpha: 0.85)
        case .frostBridge:
            ps.birthRate = 22
            ps.particleLifeSpan = 4.6
            ps.particleLifeSpanVariation = 1.4
            ps.particleSize = 0.042
            ps.particleSizeVariation = 0.018
            ps.particleVelocity = 0.55
            ps.particleVelocityVariation = 0.22
            ps.emittingDirection = SCNVector3(-0.45, -0.85, 0.08)
            ps.spreadingAngle = 25
            ps.particleImage = DuelProceduralVFXAssets.smokeWisp
            ps.blendMode = .alpha
            ps.particleColor = UIColor(red: 0.90, green: 0.96, blue: 1.0, alpha: 0.68)
        }
        return ps
    }
}
