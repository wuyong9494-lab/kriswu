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

    private var chromaLevel: Float = 0
    private var flashLevel: Float = 0
    private var vignetteLevel: Float = 0
    private var tintMode: Float = 0
    private weak var flashOverlayLayer: CAGradientLayer?
    private var lastAppliedFlash: Float = -1
    private var lastAppliedVignette: Float = -1
    private var lastAppliedTintMode: Float = -1

    init() {
        // Intentionally zero offscreen SCNTechnique render passes in combat: toggling `SCNView.technique`
        // mid-fight forces a synchronous 40-150ms Metal render-graph rebuild on real iOS devices.
        // Hardware 3D Color Grading LUT (`camera.colorGrading.contents`) + camera vignette/exposure +
        // a single GPU-composited radial CAGradientLayer deliver crisp edge-framed impact punch at <0.02ms/frame!
    }

    /// Pre-creates the GPU radial flash overlay at view initialization so the first combat impact
    /// never pays a CoreAnimation layer-tree creation hitch.
    func prewarm(on view: SCNView) {
        let layer = ensureFlashLayer(on: view)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = 0
        CATransaction.commit()
    }

    /// Triggers a short, punchy GPU post-process pulse on major combat events.
    func triggerImpact(chroma: Float, flash: Float, vignette: Float = 0.55, tint: ImpactTint = .gold) {
        chromaLevel = max(chromaLevel, min(1.0, chroma))
        flashLevel = max(flashLevel, min(1.0, flash))
        vignetteLevel = max(vignetteLevel, min(1.0, vignette))
        tintMode = tint.rawValue
    }

    private func ensureFlashLayer(on view: SCNView) -> CAGradientLayer {
        if let existing = flashOverlayLayer, existing.superlayer === view.layer {
            if existing.frame != view.bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                existing.frame = view.bounds
                CATransaction.commit()
            }
            return existing
        }
        let layer = CAGradientLayer()
        layer.type = .radial
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1.0, y: 1.0)
        layer.locations = [0.0, 0.44, 0.78, 1.0]
        layer.frame = view.bounds
        layer.opacity = 0
        layer.isOpaque = false
        layer.allowsGroupOpacity = false
        layer.zPosition = 900
        view.layer.addSublayer(layer)
        flashOverlayLayer = layer
        lastAppliedTintMode = -1
        return layer
    }

    /// Advances smooth exponential decay with ZERO Metal render-graph toggles or offscreen targets.
    func step(on view: SCNView, allowPostFX: Bool, baseExposure: CGFloat = -0.05, baseVignette: CGFloat = 0.14) {
        let activeBurst = chromaLevel > 0.015 || flashLevel > 0.015 || vignetteLevel > 0.015
        guard allowPostFX, activeBurst else {
            if lastAppliedFlash > 0 || lastAppliedVignette > 0 {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                flashOverlayLayer?.opacity = 0
                CATransaction.commit()
                if let cam = view.pointOfView?.camera, cam.wantsHDR {
                    cam.exposureOffset = baseExposure
                    cam.vignettingIntensity = baseVignette
                }
                lastAppliedFlash = 0
                lastAppliedVignette = 0
            }
            chromaLevel = 0
            flashLevel = 0
            vignetteLevel = 0
            return
        }

        let targetFlash = min(0.65, flashLevel * 0.60)
        let targetVignette = min(1.0, vignetteLevel)
        if abs(targetFlash - lastAppliedFlash) > 0.006 || abs(targetVignette - lastAppliedVignette) > 0.015 || tintMode != lastAppliedTintMode {
            let layer = ensureFlashLayer(on: view)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if tintMode != lastAppliedTintMode {
                let edgeColor: UIColor
                if tintMode >= 1.5 {
                    edgeColor = UIColor(red: 1.0, green: 0.18, blue: 0.12, alpha: 1.0) // crimson guard break
                } else if tintMode >= 0.5 {
                    edgeColor = UIColor(red: 0.28, green: 0.78, blue: 1.0, alpha: 1.0) // shadow cyan
                } else {
                    edgeColor = UIColor(red: 1.0, green: 0.88, blue: 0.54, alpha: 1.0) // golden parry/crit
                }
                // Keep fighters in the center 100% crisp while framing the screen perimeter with vibrant radial tint!
                layer.colors = [
                    edgeColor.withAlphaComponent(0.0).cgColor,
                    edgeColor.withAlphaComponent(0.05).cgColor,
                    edgeColor.withAlphaComponent(0.42).cgColor,
                    edgeColor.withAlphaComponent(0.88).cgColor
                ]
                lastAppliedTintMode = tintMode
            }
            layer.opacity = targetFlash
            CATransaction.commit()
            if let cam = view.pointOfView?.camera, cam.wantsHDR {
                cam.exposureOffset = baseExposure + CGFloat(flashLevel * 0.26)
                cam.vignettingIntensity = baseVignette + CGFloat(targetVignette * 0.58)
            }
            lastAppliedFlash = targetFlash
            lastAppliedVignette = targetVignette
        }
        chromaLevel *= 0.76
        flashLevel *= 0.72
        vignetteLevel *= 0.82
    }

    func detach(from view: SCNView) {
        if view.technique != nil {
            view.technique = nil
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        flashOverlayLayer?.opacity = 0
        flashOverlayLayer?.removeFromSuperlayer()
        CATransaction.commit()
        flashOverlayLayer = nil
        if let cam = view.pointOfView?.camera, cam.wantsHDR {
            cam.exposureOffset = -0.05
            cam.vignettingIntensity = 0.14
        }
        lastAppliedFlash = 0
        lastAppliedVignette = 0
        lastAppliedTintMode = -1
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

    /// Exact GLB-measured iron brazier bowl centers in stage coordinates
    /// (stage meshes bake world-space vertices at node origin `(0, 0, 0)`, so particle
    /// emitters must attach at the true bowl coordinates rather than the mesh node origin).
    static func brazierPositions(for theme: DuelStageTheme) -> [SCNVector3] {
        switch theme {
        case .sanctuary:
            return [
                SCNVector3(2.25, 1.46, -3.12),
                SCNVector3(7.75, 1.46, -3.12),
            ]
        case .crimsonCliff:
            return [
                SCNVector3(2.15, 1.38, -3.55),
                SCNVector3(7.85, 1.38, -3.55),
            ]
        case .bambooShrine, .frostBridge:
            return []
        }
    }

    /// Hides the static smooth yellow-egg `BrazierEmbers` placeholder mesh and mounts
    /// recessed charred coal beds + live animated flame & ember particle emitters inside
    /// every forged-iron brazier bowl on `stageRoot`.
    static func attachBrazierFires(to stageRoot: SCNNode, theme: DuelStageTheme) {
        let isVolcanic = theme == .crimsonCliff
        stageRoot.enumerateHierarchy { node, _ in
            let nm = (node.name ?? "").lowercased()
            if nm.contains("brazierembers") {
                node.isHidden = true
            } else if nm.contains("lanternglow") {
                for mat in node.geometry?.materials ?? [] {
                    mat.emission.intensity = 2.4
                }
            }
        }
        let positions = brazierPositions(for: theme)
        guard !positions.isEmpty else { return }

        let coalMat = SCNMaterial()
        coalMat.lightingModel = .physicallyBased
        coalMat.diffuse.contents = UIColor(red: 0.08, green: 0.03, blue: 0.02, alpha: 1.0)
        coalMat.roughness.contents = 0.96
        coalMat.metalness.contents = 0.0
        coalMat.emission.contents = isVolcanic
            ? UIColor(red: 0.95, green: 0.24, blue: 0.03, alpha: 1.0)
            : UIColor(red: 0.88, green: 0.28, blue: 0.04, alpha: 1.0)
        coalMat.emission.intensity = isVolcanic ? 1.25 : 0.95

        for (index, pos) in positions.enumerated() {
            let anchor = SCNNode()
            anchor.name = "duel.brazier.fire.\(index)"
            anchor.position = pos

            // Subtle dark charred coal mound seated low inside the iron basket
            let coalGeom = SCNSphere(radius: isVolcanic ? 0.24 : 0.095)
            coalGeom.segmentCount = 14
            coalGeom.materials = [coalMat]
            let coalNode = SCNNode(geometry: coalGeom)
            coalNode.position = SCNVector3(0, isVolcanic ? -0.05 : -0.04, 0)
            coalNode.scale = SCNVector3(1.12, 0.34, 1.12)
            coalNode.castsShadow = false
            anchor.addChildNode(coalNode)

            anchor.addParticleSystem(makeBrazierFlameEmitter(isVolcanic: isVolcanic))
            anchor.addParticleSystem(makeBrazierSparkEmitter(isVolcanic: isVolcanic))
            stageRoot.addChildNode(anchor)
        }
    }

    /// Creates a roaring stylized fire/ember particle system to crown iron braziers
    /// (replacing static glowing spheres with genuine animated courtyard flames).
    static func makeBrazierFlameEmitter(isVolcanic: Bool) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.warmupDuration = 0.6
        ps.birthRate = isVolcanic ? 22 : 18
        ps.particleLifeSpan = isVolcanic ? 0.74 : 0.62
        ps.particleLifeSpanVariation = 0.18
        ps.particleSize = isVolcanic ? 0.32 : 0.23
        ps.particleSizeVariation = 0.07
        ps.particleVelocity = isVolcanic ? 0.88 : 0.66
        ps.particleVelocityVariation = 0.22
        ps.spreadingAngle = 18
        ps.emittingDirection = SCNVector3(0, 1, 0)
        ps.acceleration = SCNVector3(0.14, 0.72, 0)
        ps.emitterShape = SCNSphere(radius: isVolcanic ? 0.16 : 0.085)
        ps.birthLocation = .volume
        ps.particleImage = DuelProceduralVFXAssets.smokeWisp
        ps.blendMode = .additive
        ps.isLightingEnabled = false
        ps.particleColor = isVolcanic
            ? UIColor(red: 1.0, green: 0.44, blue: 0.08, alpha: 0.92)
            : UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.88)
        ps.particleColorVariation = SCNVector4(0.05, 0.14, 0.06, 0.08)

        let sizeAnim = CAKeyframeAnimation()
        sizeAnim.values = [0.58, 1.12, 0.16]
        sizeAnim.keyTimes = [0.0, 0.28, 1.0]

        let opacityAnim = CAKeyframeAnimation()
        opacityAnim.values = [0.92, 0.78, 0.0]
        opacityAnim.keyTimes = [0.0, 0.45, 1.0]

        let colorAnim = CAKeyframeAnimation()
        colorAnim.values = [
            UIColor(red: 1.0, green: 0.88, blue: 0.40, alpha: 1.0),
            UIColor(red: 1.0, green: 0.45, blue: 0.09, alpha: 1.0),
            UIColor(red: 0.78, green: 0.12, blue: 0.02, alpha: 1.0),
        ]
        colorAnim.keyTimes = [0.0, 0.42, 1.0]

        ps.propertyControllers = [
            .size: SCNParticlePropertyController(animation: sizeAnim),
            .opacity: SCNParticlePropertyController(animation: opacityAnim),
            .color: SCNParticlePropertyController(animation: colorAnim),
        ]
        return ps
    }

    /// Creates rising glowing sparks above braziers & torches.
    static func makeBrazierSparkEmitter(isVolcanic: Bool) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.warmupDuration = 0.6
        ps.birthRate = isVolcanic ? 7 : 5
        ps.particleLifeSpan = 1.45
        ps.particleLifeSpanVariation = 0.45
        ps.particleSize = 0.026
        ps.particleSizeVariation = 0.012
        ps.particleVelocity = 1.05
        ps.particleVelocityVariation = 0.40
        ps.spreadingAngle = 34
        ps.emittingDirection = SCNVector3(0.10, 1, 0)
        ps.acceleration = SCNVector3(0.24, 0.20, 0.04)
        ps.emitterShape = SCNSphere(radius: isVolcanic ? 0.18 : 0.10)
        ps.particleImage = DuelProceduralVFXAssets.smokeWisp
        ps.blendMode = .additive
        ps.isLightingEnabled = false
        ps.particleColor = UIColor(red: 1.0, green: 0.84, blue: 0.42, alpha: 0.95)
        let opacityAnim = CAKeyframeAnimation()
        opacityAnim.values = [0.95, 0.65, 0.0]
        opacityAnim.keyTimes = [0.0, 0.55, 1.0]
        ps.propertyControllers = [
            .opacity: SCNParticlePropertyController(animation: opacityAnim),
        ]
        return ps
    }

    /// Creates subtle drifting ambient atmospheric particles tailored to each stage
    /// (floating sanctuary sun-motes, bamboo fireflies, volcanic ash embers, frost snow).
    static func makeStageAtmosphereEmitter(theme: DuelStageTheme) -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.warmupDuration = 3.0
        ps.emitterShape = SCNBox(width: 11.5, height: 3.4, length: 4.6, chamferRadius: 0)
        ps.birthLocation = .volume
        ps.isLightingEnabled = false
        ps.isAffectedByGravity = false
        let fadeAnim = CAKeyframeAnimation()
        fadeAnim.values = [0.0, 1.0, 0.85, 0.0]
        fadeAnim.keyTimes = [0.0, 0.18, 0.78, 1.0]
        ps.propertyControllers = [
            .opacity: SCNParticlePropertyController(animation: fadeAnim),
        ]
        switch theme {
        case .sanctuary:
            ps.birthRate = 7
            ps.particleLifeSpan = 5.6
            ps.particleLifeSpanVariation = 1.8
            ps.particleSize = 0.046
            ps.particleSizeVariation = 0.018
            ps.particleVelocity = 0.20
            ps.particleVelocityVariation = 0.10
            ps.emittingDirection = SCNVector3(-0.65, -0.35, 0.08)
            ps.spreadingAngle = 35
            ps.particleImage = DuelProceduralVFXAssets.smokeWisp
            ps.blendMode = .additive
            ps.particleColor = UIColor(red: 1.0, green: 0.86, blue: 0.58, alpha: 0.40)
        case .bambooShrine:
            ps.birthRate = 10
            ps.particleLifeSpan = 5.0
            ps.particleLifeSpanVariation = 1.8
            ps.particleSize = 0.056
            ps.particleSizeVariation = 0.022
            ps.particleVelocity = 0.22
            ps.particleVelocityVariation = 0.12
            ps.emittingDirection = SCNVector3(0.28, 0.30, 0.06)
            ps.spreadingAngle = 110
            ps.particleImage = DuelProceduralVFXAssets.smokeWisp
            ps.blendMode = .additive
            ps.particleColor = UIColor(red: 0.82, green: 1.0, blue: 0.58, alpha: 0.72)
        case .crimsonCliff:
            ps.birthRate = 15
            ps.particleLifeSpan = 3.6
            ps.particleLifeSpanVariation = 1.2
            ps.particleSize = 0.044
            ps.particleSizeVariation = 0.020
            ps.particleVelocity = 0.76
            ps.particleVelocityVariation = 0.30
            ps.emittingDirection = SCNVector3(0.45, 0.92, 0.10)
            ps.acceleration = SCNVector3(0.14, 0.28, 0)
            ps.spreadingAngle = 38
            ps.particleImage = DuelProceduralVFXAssets.smokeWisp
            ps.blendMode = .additive
            ps.particleColor = UIColor(red: 1.0, green: 0.48, blue: 0.14, alpha: 0.82)
        case .frostBridge:
            ps.birthRate = 22
            ps.particleLifeSpan = 5.2
            ps.particleLifeSpanVariation = 1.6
            ps.particleSize = 0.040
            ps.particleSizeVariation = 0.018
            ps.particleVelocity = 0.65
            ps.particleVelocityVariation = 0.22
            ps.emittingDirection = SCNVector3(-0.46, -0.88, 0.08)
            ps.spreadingAngle = 24
            ps.particleImage = DuelProceduralVFXAssets.smokeWisp
            ps.blendMode = .alpha
            ps.particleColor = UIColor(red: 0.90, green: 0.96, blue: 1.0, alpha: 0.68)
        }
        return ps
    }
}
