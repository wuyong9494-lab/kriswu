import SceneKit
import UIKit

/// Renders and caches crisp 3D half-body fighter portraits offscreen from the live Cascadeur
/// GLB rigs (including Liu Quanwei's Shadow Beast alternate form) for the combat HUD.
@MainActor
final class DuelHeroPortraitRenderer {
    static let shared = DuelHeroPortraitRenderer()

    private struct CacheKey: Hashable {
        let hero: DuelGame.Hero
        let alternateForm: Bool
    }

    private var cache: [CacheKey: UIImage] = [:]

    func portrait(for hero: DuelGame.Hero, alternateForm: Bool = false) -> UIImage? {
        let key = CacheKey(hero: hero, alternateForm: alternateForm)
        if let existing = cache[key] { return existing }
        guard let asset = DuelCascadeurCharacterAsset.cached(for: hero) else { return nil }
        guard let rendered = renderOffscreen(asset: asset, alternateForm: alternateForm) else { return nil }
        cache[key] = rendered
        return rendered
    }

    func evictMemoryCaches() {
        cache.removeAll()
    }

    private func renderOffscreen(asset: DuelCascadeurCharacterAsset, alternateForm: Bool) -> UIImage? {
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        if let envURL = DuelEnvironmentAssetCache.bundledHDRURL(named: alternateForm ? "DuelEnv_Shadow" : "DuelEnv_Sunlit") {
            scene.lightingEnvironment.contents = envURL
            scene.lightingEnvironment.intensity = 1.25
        }

        let actor = DuelCascadeurCharacterInstance(asset)
        actor.applyShowroomIdle(progress: 0.05, alternateForm: alternateForm)
        actor.root.position = SCNVector3(0, 0, 0)
        // 3/4 heroic bust angle facing slightly toward center HUD
        actor.root.eulerAngles = SCNVector3(0, 0.28, 0)
        scene.rootNode.addChildNode(actor.root)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 90
        ambient.light?.color = UIColor(red: 0.64, green: 0.70, blue: 0.82, alpha: 1)
        ambient.light?.categoryBitMask = DuelLightingCategory.world
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 2150
        key.light?.color = alternateForm
            ? UIColor(red: 0.78, green: 0.62, blue: 1.0, alpha: 1)
            : UIColor(red: 1.0, green: 0.90, blue: 0.74, alpha: 1)
        key.light?.categoryBitMask = DuelLightingCategory.world
        key.eulerAngles = SCNVector3(-0.42, -0.45, 0)
        scene.rootNode.addChildNode(key)

        let headAmbient = SCNNode()
        headAmbient.light = SCNLight()
        headAmbient.light?.type = .ambient
        headAmbient.light?.intensity = 120
        headAmbient.light?.color = UIColor(red: 0.84, green: 0.84, blue: 0.88, alpha: 1)
        headAmbient.light?.categoryBitMask = DuelLightingCategory.characterHead
        scene.rootNode.addChildNode(headAmbient)

        let headKey = SCNNode()
        headKey.light = SCNLight()
        headKey.light?.type = .directional
        headKey.light?.intensity = 880
        headKey.light?.color = alternateForm
            ? UIColor(red: 0.80, green: 0.66, blue: 1.0, alpha: 1)
            : UIColor(red: 1.0, green: 0.93, blue: 0.84, alpha: 1)
        headKey.light?.categoryBitMask = DuelLightingCategory.characterHead
        headKey.eulerAngles = SCNVector3(-0.30, -0.25, 0)
        scene.rootNode.addChildNode(headKey)

        let headFill = SCNNode()
        headFill.light = SCNLight()
        headFill.light?.type = .directional
        headFill.light?.intensity = 240
        headFill.light?.color = UIColor(red: 0.92, green: 0.90, blue: 0.88, alpha: 1)
        headFill.light?.categoryBitMask = DuelLightingCategory.characterHead
        headFill.eulerAngles = SCNVector3(-0.08, 0.30, 0)
        scene.rootNode.addChildNode(headFill)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 1450
        rim.light?.color = alternateForm
            ? UIColor(red: 0.56, green: 0.28, blue: 1.0, alpha: 1)
            : UIColor(red: 0.62, green: 0.86, blue: 1.0, alpha: 1)
        rim.light?.categoryBitMask = DuelLightingCategory.all
        rim.eulerAngles = SCNVector3(-0.25, 2.55, 0)
        scene.rootNode.addChildNode(rim)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 140
        fill.light?.color = UIColor(red: 0.86, green: 0.80, blue: 0.72, alpha: 1)
        fill.light?.categoryBitMask = DuelLightingCategory.world
        fill.eulerAngles = SCNVector3(0.35, 0.35, 0)
        scene.rootNode.addChildNode(fill)

        // Frame upper chest & head bust cleanly across all 4 hero heights
        let camNode = SCNNode()
        let cam = SCNCamera()
        cam.fieldOfView = 26
        cam.zNear = 0.05
        cam.zFar = 20
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = -0.04
        cam.contrast = 0.15
        cam.saturation = 0.96
        camNode.camera = cam
        let targetY: Float = alternateForm ? 1.56 : 1.48
        camNode.position = SCNVector3(0.02, targetY + 0.08, 1.55)
        camNode.look(at: SCNVector3(0, targetY, 0))
        scene.rootNode.addChildNode(camNode)

        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camNode
        renderer.autoenablesDefaultLighting = false
        return renderer.snapshot(atTime: 0, with: CGSize(width: 144, height: 144), antialiasingMode: .multisampling2X)
    }
}
