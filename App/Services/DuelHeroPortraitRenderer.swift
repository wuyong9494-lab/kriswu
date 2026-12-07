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
    private var protectedHeroes: Set<DuelGame.Hero> = []

    /// Returns a prewarmed portrait without ever blocking live SwiftUI combat HUD evaluation
    /// on a synchronous offscreen `SCNRenderer` snapshot.
    func portrait(for hero: DuelGame.Hero, alternateForm: Bool = false) -> UIImage? {
        cache[CacheKey(hero: hero, alternateForm: alternateForm)]
    }

    private func renderAndCache(hero: DuelGame.Hero, alternateForm: Bool) {
        let key = CacheKey(hero: hero, alternateForm: alternateForm)
        if cache[key] != nil { return }
        guard let asset = DuelCascadeurCharacterAsset.cached(for: hero) else { return }
        if let rendered = renderOffscreen(asset: asset, alternateForm: alternateForm) {
            cache[key] = rendered
        }
    }

    /// Pre-renders match portraits (including Liu Quanwei's Shadow Beast form) before combat begins
    /// so Frame 0 and mid-match transformations never stall `@MainActor`.
    func prewarm(heroes: [DuelGame.Hero]) {
        protectedHeroes = Set(heroes)
        for hero in heroes {
            renderAndCache(hero: hero, alternateForm: false)
            if hero == .liu {
                renderAndCache(hero: hero, alternateForm: true)
            }
        }
    }

    func evictMemoryCaches() {
        guard !protectedHeroes.isEmpty else {
            cache.removeAll()
            return
        }
        cache = cache.filter { protectedHeroes.contains($0.key.hero) }
    }

    private func renderOffscreen(asset: DuelCascadeurCharacterAsset, alternateForm: Bool) -> UIImage? {
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        if let envURL = DuelEnvironmentAssetCache.bundledHDRURL(named: "DuelEnv_Sunlit") {
            scene.lightingEnvironment.contents = envURL
            scene.lightingEnvironment.intensity = alternateForm ? 0.80 : 0.96
        }

        let actor = DuelCascadeurCharacterInstance(asset)
        actor.applyShowroomIdle(progress: 0.05, alternateForm: alternateForm)
        actor.root.position = SCNVector3(0, 0, 0)
        // 3/4 heroic bust angle facing slightly toward center HUD (gentler angle for Xu Xiao so full likeness reads cleanly)
        actor.root.eulerAngles = SCNVector3(0, asset.hero == .gale ? 0.22 : 0.28, 0)
        scene.rootNode.addChildNode(actor.root)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 220
        ambient.light?.color = UIColor(red: 0.74, green: 0.78, blue: 0.88, alpha: 1)
        ambient.light?.categoryBitMask = DuelLightingCategory.world
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 2050
        key.light?.color = alternateForm
            ? UIColor(red: 0.84, green: 0.68, blue: 1.0, alpha: 1)
            : UIColor(red: 1.0, green: 0.92, blue: 0.78, alpha: 1)
        key.light?.categoryBitMask = DuelLightingCategory.world
        key.eulerAngles = SCNVector3(-0.38, -0.40, 0)
        scene.rootNode.addChildNode(key)

        // Symmetric balanced portrait head trio: sculpts cheekbones cleanly with zero dark shadows on either side!
        let headAmbient = SCNNode()
        headAmbient.light = SCNLight()
        headAmbient.light?.type = .ambient
        headAmbient.light?.intensity = 225
        headAmbient.light?.color = UIColor(red: 0.94, green: 0.91, blue: 0.90, alpha: 1)
        headAmbient.light?.categoryBitMask = DuelLightingCategory.characterHead
        scene.rootNode.addChildNode(headAmbient)

        let headKey = SCNNode()
        headKey.light = SCNLight()
        headKey.light?.type = .directional
        headKey.light?.castsShadow = false
        headKey.light?.intensity = 480
        headKey.light?.color = alternateForm
            ? UIColor(red: 0.86, green: 0.72, blue: 1.0, alpha: 1)
            : UIColor(red: 1.0, green: 0.93, blue: 0.86, alpha: 1)
        headKey.light?.categoryBitMask = DuelLightingCategory.characterHead
        headKey.eulerAngles = SCNVector3(-0.28, -0.32, 0)
        scene.rootNode.addChildNode(headKey)

        let headFill = SCNNode()
        headFill.light = SCNLight()
        headFill.light?.type = .directional
        headFill.light?.castsShadow = false
        headFill.light?.intensity = 360
        headFill.light?.color = UIColor(red: 0.93, green: 0.92, blue: 0.94, alpha: 1)
        headFill.light?.categoryBitMask = DuelLightingCategory.characterHead
        headFill.eulerAngles = SCNVector3(-0.16, 0.34, 0)
        scene.rootNode.addChildNode(headFill)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.intensity = 1350
        rim.light?.color = alternateForm
            ? UIColor(red: 0.56, green: 0.28, blue: 1.0, alpha: 1)
            : UIColor(red: 0.66, green: 0.88, blue: 1.0, alpha: 1)
        rim.light?.categoryBitMask = DuelLightingCategory.world
        rim.eulerAngles = SCNVector3(-0.25, 2.55, 0)
        scene.rootNode.addChildNode(rim)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 160
        fill.light?.color = UIColor(red: 0.66, green: 0.78, blue: 0.94, alpha: 1)
        fill.light?.categoryBitMask = DuelLightingCategory.world
        fill.eulerAngles = SCNVector3(0.30, 0.45, 0)
        scene.rootNode.addChildNode(fill)

        // Frame bold, dead-center SF4 close-up head & upper-shoulder bust tracked directly from the live head bone!
        let camNode = SCNNode()
        let cam = SCNCamera()
        cam.fieldOfView = 24
        cam.zNear = 0.05
        cam.zFar = 20
        cam.wantsHDR = true
        cam.wantsExposureAdaptation = false
        cam.exposureOffset = -0.02
        cam.contrast = 0.14
        cam.saturation = 0.98
        camNode.camera = cam
        var focus = SIMD3<Float>(0, alternateForm ? 1.62 : 1.56, 0)
        actor.root.enumerateHierarchy { node, stop in
            if (node.name ?? "").lowercased() == "head" {
                let p = node.simdWorldPosition
                if p.y > 0.8 {
                    focus = SIMD3<Float>(p.x, p.y + (alternateForm ? 0.04 : 0.03), p.z)
                    stop.pointee = true
                }
            }
        }
        let camDist: Float = alternateForm ? 0.92 : 0.80
        camNode.position = SCNVector3(focus.x + 0.04, focus.y + 0.03, focus.z + camDist)
        camNode.look(at: SCNVector3(focus.x, focus.y - 0.02, focus.z),
                     up: SCNVector3(0, 1, 0),
                     localFront: SCNVector3(0, 0, -1))
        scene.rootNode.addChildNode(camNode)

        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camNode
        renderer.autoenablesDefaultLighting = false
        return renderer.snapshot(atTime: 0, with: CGSize(width: 144, height: 144), antialiasingMode: .multisampling2X)
    }
}
