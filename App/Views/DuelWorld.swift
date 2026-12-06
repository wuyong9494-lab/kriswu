import SwiftUI
import SceneKit
import UIKit
import Darwin
import simd

/// An offline match already has a display link. Several main-queue turns before
/// its next callback represent one opportunity to obtain the initial drawable.
struct DuelInitialSurfacePresentation {
    enum Action: Equatable { case request, waitForDisplay, exhausted }
    private(set) var attempts = 0
    private var lastOfflineFrame: Int?

    func action(offlineFrame: Int?) -> Action {
        if let offlineFrame {
            // The swap chain can be empty across rotation or foregrounding.
            // Retry on the existing clock until Metal submits or reports an error.
            return lastOfflineFrame == offlineFrame ? .waitForDisplay : .request
        }
        return attempts < 3 ? .request : .exhausted
    }

    mutating func didRequest(offlineFrame: Int?) {
        attempts += 1
        lastOfflineFrame = offlineFrame
    }
}

struct DuelWorld: UIViewRepresentable {
    let session: DuelSession
    var preparation: DuelNetworkMatchPreparation? = nil
    func makeUIView(context: Context) -> DuelTelevisionHostView {
        #if DEBUG
        let source: DuelWorldView.CharacterSource = preparation?.permitsFixture == true
            ? .presentationFixture
            : (session.setup.originalWeapons ? .bundled : .procedural)
        #else
        let source: DuelWorldView.CharacterSource = session.setup.originalWeapons ? .bundled : .procedural
        #endif
        let view = DuelWorldView(session: session, characterSource: source)
        if let preparation { view.schedulePreparationAttachment(preparation) }
        return DuelTelevisionHostView(world: view, session: session)
    }
    func updateUIView(_ view: DuelTelevisionHostView, context: Context) {}
    static func dismantleUIView(_ view: DuelTelevisionHostView, coordinator: ()) { view.shutdown() }
}

/// Authored personal characters plus procedural fallbacks. Assets live for one fight.
/// The offline clock advances simulation; external sessions only render supplied state.
@MainActor
final class DuelWorldView: SCNView {
    private(set) static var activeClocks = 0
    private let session: DuelSession
    private var clock = DuelClock()
    private var link: CADisplayLink?
    private var lastTime: Double?
    private var clockStartedAt: Double?
    private(set) var clockCallbacks = 0
    private(set) var firstStepDelay: Double?
    private var lastReport = 0.0
    private var intervals: [Double] = []
    private var intervalCursor = 0
    private var slowCallbacks = 0
    private var sampleCount = 0
    private var cpuSamples: [(simulation: Double, drawing: Double)] = []
    private var frozenStepCount = 0
    private var actors: [DuelActor] = []
    private var actorHeroes: [DuelGame.Hero] = []
    private(set) var characterAsset: DuelCharacterAsset?
    private var characterAssets: [DuelGame.Hero: DuelCharacterAsset] = [:]
    private(set) var originalAssets: [DuelGame.Hero: DuelOriginalRigAsset] = [:]
    private(set) var weaponAssets: [DuelGame.Hero: DuelWeaponCharacterAsset] = [:]
    private var cascadeurAssets: [DuelGame.Hero: DuelCascadeurCharacterAsset] = [:]
    private var shogunCompanions: [Int: DuelShogunCompanionNode] = [:]
    private var spiritWolves: [Int: DuelSpiritWolfNode] = [:]
    private var spiritOwls: [Int: DuelSpiritOwlNode] = [:]
    private var stigmataHalos: [Int: SCNNode] = [:]
    private var legionChains: [Int: DuelLegionChainNode] = [:]
    private var monkeyPillars: [Int: DuelMonkeyPillarNode] = [:]
    private var hitSpark: SCNNode?
    private var hitSparkAge = 99
    private var originalVFX: DuelOriginalVFX?
    private(set) var sourceEffects: DuelSourceEffects?
    private(set) var weaponEffects: DuelWeaponEffects?
    private var panguDiagnostics: DuelPanguDiagnostics?
    private var triadSummons: DuelTriadSummonRenderer?
    private var erlangCompanions: DuelErlangCompanionRenderer?
    private var serpentBottles: DuelSerpentBottleRenderer?
    private var erlangHoundEffects: DuelErlangHoundEffects?
    private var erlangStompEffects: DuelErlangStompEffects?
    private var erlangSwordEffects: DuelErlangSwordEffects?
    private var erlangSkillEffects: DuelErlangSkillEffects?
    private var triadSourceEffects: DuelTriadSourceEffects?
    private var triadSourceMorph: DuelTriadSourceMorph.Binding?
    private var triadMorphOwner: Int?
    private var triadMorphTrigger: DuelTriadSourceMorphAssets.Trigger?
    private var triadMorphRequested = false
    var sourceMorphProgress: Float? { triadSourceMorph?.progress }
    var sourceMorphIsComplete: Bool { triadSourceMorph?.isComplete == true }
    var sourceProjectedShadowIsInstalled: Bool { triadRenderSurface?.projectedShadow != nil }
    private(set) var triadMetalRenderer: DuelTriadMetalRenderer?
    private(set) var triadRenderSurface: DuelTriadRenderSurface?
    private var triadSurfaceFrameDriver: DuelTriadSurfaceFrameDriver?
    /// Private acceptance diagnostics retain source compiler/runtime errors.
    /// They are not rendered in the product or written to public logs.
    private(set) var triadPreparationFailure: String?
    var activeSourceEffectIDs: [String] { triadSourceEffects?.activeSourceEffectIDs ?? [] }
    #if DEBUG
    /// Native A/B capture only; production always prefers verified source skins.
    var sourceWeaponSkinsEnabled = true
    #else
    private let sourceWeaponSkinsEnabled = true
    #endif
    private(set) var stageAsset: DuelStageAsset?
    private(set) var verifiedEffectsRoot: SCNNode?
    private(set) var verifiedStageRoot: SCNNode?
    private(set) var opticalFramingFailure: DuelDisplayedSkinBounds.Failure?
    private var cameraBasePosition = SCNVector3(5, 3.6, 14)
    private(set) var combatCamera = DuelCombatCamera()
    private var opticalFOV = DuelCameraOpticalFOV()
    private var cameraPoints: [SIMD3<Float>] = []
    private var perspectiveDistance: Float = 7.7
    private var dramaticZoomTicks = 0
    private var dramaticZoomDuration = 1
    private var dramaticFocusX: Float = 5.0
    private var dramaticFocusY: Float = 1.25
    private var slowMoTicks = 0
    private var slowMoTargetScale: Double = 0.38
    private var visualTimeScale: Double = 1.0
    private var currentSubframeAlpha: Float = 1.0
    private var smoothedShadowCameraZ: Float = 5.45
    /// Smoothed highest fighter elevation (m) so jumps / launches / juggles stay framed without cropping heads.
    private var smoothedShadowCameraAirY: Float = 0
    private var shadowCameraInitialized = false
    private var atmosphereShadowBlend: Float = 0
    private var atmosphereLightBlend: Float = 0
    private var atmosphereFlameBlend: Float = 0
    private var lastAppliedShadowBlend: Float = -1
    private var lastAppliedLightBlend: Float = -1
    private var lastAppliedFlameBlend: Float = -1
    private var lastAppliedCataclysm = false
    private var lastAppliedCasting = false
    private var lastBGMShadowBlend: Float = -1
    private var lastBGMMatchPoint = false
    private var ambientLightNode: SCNNode?
    private var headAmbientLightNode: SCNNode?
    private var keyLightNode: SCNNode?
    private var headKeyLightNode: SCNNode?
    private var headFillLightNode: SCNNode?
    private var rimLightNode: SCNNode?
    private var fillLightNode: SCNNode?
    private var sunbeamNodes: [SCNNode] = []
    private var stagePracticalLights: [(node: SCNNode, baseIntensity: CGFloat)] = []
    private let postProcess = DuelCinematicPostProcess()
    private let groundDecals = DuelGroundDecalPool()
    private var sunlitEnvURL: URL?
    private var isCastingDisplay = false
    private var lastAppliedPerfTier: DuelPerformanceGovernor.Tier?
    private var isShadowArenaScene = false
    private var lastAudioAttackKeys: [String?] = [nil, nil]
    private var lastWarnAttackKeys: [String?] = [nil, nil]
    private var lastFootstepTick: [Int] = [-99, -99]
    private var introActive = false
    private var introElapsed: Double = 0
    private var lastRoundNumber = 1
    private var koCinematicActive = false
    private var koCinematicElapsed: Double = 0
    private var koWinnerIndex = 0
    private var koVisualTick = 0
    private var koVisualSubTick: Double = 0
    private var lastRoundBreakRound = -1
    private var cameraRollKick: Float = 0
    private var ultimateMicroCloseup = false
    enum CharacterSource {
        case bundled, legacy, procedural
        #if DEBUG
        /// Asset-free renderer for synthetic external presentation tests only.
        /// Unlike procedural characters, this also bypasses source stage/effects.
        case presentationFixture
        #endif
    }
    private(set) var usesSyntheticPresentationResources = false
    private var bolts: [Int: SCNNode] = [:]
    private var hurtNodes: [SCNNode] = []
    private var attackNodes: [SCNNode] = []
    private var slamRing: SCNNode?
    private var ended = false
    private var sceneAssemblyFinished = false
    private var musicPreparingScene: SCNScene?
    private var musicPreparationID: UUID?
    private var musicPreparationFinished = false
    private var musicPreparedScene: SCNScene?
    private weak var musicStageRoot: SCNNode?
    private struct SourcePreparationIdentity: Equatable {
        let scene: ObjectIdentifier
        let surface: ObjectIdentifier
        let renderer: ObjectIdentifier
    }
    private var firstCommittedSourceIdentity: SourcePreparationIdentity?
    private var pendingInitialSourcePresentation: SourcePreparationIdentity?
    private var pendingPreparationAfterCommit: SourcePreparationIdentity?
    private var initialSourcePresentationIdentity: SourcePreparationIdentity?
    private var initialSourcePresentation = DuelInitialSurfacePresentation()

    private var offlinePresentationFrame: Int? {
        session.driver == .offline ? clockCallbacks : nil
    }

    private func sourcePreparationIdentity(scene: SCNScene,
        surface: DuelTriadRenderSurface) -> SourcePreparationIdentity {
        .init(scene: ObjectIdentifier(scene), surface: ObjectIdentifier(surface),
              renderer: ObjectIdentifier(surface.sceneRenderer))
    }

    /// Let the original source pass establish its render state before its
    /// asynchronous SceneKit preparation. A request to draw is not a commit.
    /// Invalid renderer identity still reaches the existing fail-closed helper.
    private func sourcePreparationMayStart(scene: SCNScene) -> Bool {
        guard let surface = triadRenderSurface else { return true }
        guard surface.sceneRenderer.scene === scene else { return true }
        let identity = sourcePreparationIdentity(scene: scene, surface: surface)
        if firstCommittedSourceIdentity == identity { return true }
        guard !ended, sceneAssemblyFinished, hasUsableMountedBounds,
              pendingInitialSourcePresentation != identity else { return false }
        if initialSourcePresentationIdentity != identity {
            initialSourcePresentationIdentity = identity
            initialSourcePresentation = DuelInitialSurfacePresentation()
        }
        switch initialSourcePresentation.action(offlineFrame: offlinePresentationFrame) {
        case .waitForDisplay: return false
        case .exhausted:
            guard UIApplication.shared.applicationState == .active, session.loadError == nil else { return false }
            failInitialSourcePresentation("Original source Surface did not commit within three mounted presentation attempts")
            return false
        case .request: break
        }
        pendingInitialSourcePresentation = identity
        #if DEBUG
        sourcePreparationPresentationSchedules += 1
        #endif
        DispatchQueue.main.async { [weak self, weak surface] in
            guard let self, let surface, !self.ended,
                  self.pendingInitialSourcePresentation == identity else { return }
            self.pendingInitialSourcePresentation = nil
            guard self.firstCommittedSourceIdentity != identity,
                  self.triadRenderSurface === surface, let current = self.scene,
                  surface.sceneRenderer.scene === current,
                  self.sourcePreparationIdentity(scene: current, surface: surface) == identity,
                  self.sceneAssemblyFinished, self.hasUsableMountedBounds,
                  UIApplication.shared.applicationState == .active,
                  self.session.loadError == nil, let frameDriver = self.triadSurfaceFrameDriver else { return }
            self.initialSourcePresentation.didRequest(offlineFrame: self.offlinePresentationFrame)
            #if DEBUG
            self.sourcePreparationPresentationAttempts += 1
            #endif
            // A pending network match is paused until its preparation receipt.
            // Present its current pose once without advancing or resuming it;
            // otherwise waiting for that receipt and the first frame would cycle.
            surface.setPaused(false)
            defer {
                if self.triadRenderSurface === surface { surface.setPaused(self.session.paused) }
            }
            do {
                try frameDriver.drawFrame(tick: self.session.game.weaponFight?.triadPresentation.liveTick ?? self.session.animationTick,
                    pointOfView: self.pointOfView, samples: self.antialiasingMode == .none ? 1 : 2)
            } catch {
                self.failInitialSourcePresentation(String(describing: error))
                return
            }
            guard !self.ended, self.firstCommittedSourceIdentity != identity,
                  self.triadRenderSurface === surface, let current = self.scene,
                  surface.sceneRenderer.scene === current,
                  self.sourcePreparationIdentity(scene: current, surface: surface) == identity,
                  self.hasUsableMountedBounds, UIApplication.shared.applicationState == .active,
                  self.session.loadError == nil else { return }
            // A paused network preparation may request another presentation immediately.
            // Offline retries wait for its existing display link to provide a new opportunity.
            _ = self.sourcePreparationMayStart(scene: current)
        }
        return false
    }

    private func failInitialSourcePresentation(_ reason: String) {
        guard !ended else { return }
        pendingInitialSourcePresentation = nil
        triadPreparationFailure = reason
        triadMetalRenderer?.clear()
        if preparationOwner != nil { failNetworkPreparation(.rendererFailed) }
        else { session.characterFailed() }
    }

    private func sourceSurfaceDidSubmitFrame(_ surface: DuelTriadRenderSurface) {
        guard !ended, triadRenderSurface === surface, let scene,
              surface.sceneRenderer.scene === scene else { return }
        let identity = sourcePreparationIdentity(scene: scene, surface: surface)
        #if DEBUG
        sourceFrameCommitCount += 1
        #endif
        // Keep the recovered MORPH end-of-frame wait on every real commit.
        sourceMorphDidRenderFrame()
        guard firstCommittedSourceIdentity != identity else { return }
        firstCommittedSourceIdentity = identity
        pendingInitialSourcePresentation = nil
        pendingPreparationAfterCommit = identity
        // Surface invokes this after command.commit(), including offscreen
        // capture. It is not GPU completion or proof of a displayed drawable.
        // Leave its encoding/draw callback before invoking SceneKit.prepare.
        DispatchQueue.main.async { [weak self, weak surface] in
            guard let self, let surface, !self.ended,
                  self.pendingPreparationAfterCommit == identity else { return }
            self.pendingPreparationAfterCommit = nil
            guard self.firstCommittedSourceIdentity == identity,
                  self.triadRenderSurface === surface, let current = self.scene,
                  surface.sceneRenderer.scene === current,
                  self.sourcePreparationIdentity(scene: current, surface: surface) == identity,
                  self.hasUsableMountedBounds, self.session.loadError == nil else { return }
            self.prepareNetworkSceneIfMounted()
            self.prepareSourceMusicIfMounted()
        }
    }

    private var hasSourceMusicResources: Bool {
        guard !ended, sceneAssemblyFinished, session.loadError == nil,
              stageAsset?.kind == .palace, let scene, pointOfView?.camera != nil,
              musicStageRoot?.parent === scene.rootNode, actors.count == session.game.fighters.count,
              actors.allSatisfy({ $0.root.parent === scene.rootNode }) else { return false }
        if session.setup.originalWeapons {
            return sourceEffects != nil && weaponEffects != nil &&
                session.game.fighters.enumerated().allSatisfy { index, fighter in
                    guard let character = weaponAssets[fighter.hero] else { return false }
                    return actors[index].hasAttachedWeapon(character)
                }
        }
        return session.game.fighters.allSatisfy {
            characterAssets[$0.hero] != nil || originalAssets[$0.hero] != nil
        }
    }
    var hasPreparedSourceMusicScene: Bool {
        guard hasSourceMusicResources, hasUsableMountedBounds, let scene else { return false }
        if session.driver == .externalAuthoritative {
            // Reuse the coordinator's real preparation receipt. A synthetic or
            // awaiting/failed mount must never acquire source battle music.
            return session.hasLiveVerifiedResources && hasVerifiedResourceIdentity &&
                preparationFinished && preparedRuntimeEffects && preparingScene === scene
        }
        return musicPreparedScene === scene
    }
    private func prepareSourceMusicIfMounted() {
        guard session.driver == .offline, hasSourceMusicResources, hasUsableMountedBounds,
              let scene, musicPreparingScene == nil, musicPreparedScene !== scene else { return }
        #if DEBUG
        let intercepted = testingMusicPrepare != nil
        #else
        let intercepted = false
        #endif
        guard intercepted || sourcePreparationMayStart(scene: scene) else { return }
        musicPreparingScene = scene
        let request = UUID(); musicPreparationID = request
        #if DEBUG
        if let testingMusicPrepare {
            testingMusicPrepare([scene]) { [weak self] success in
                self?.finishSourceMusicPreparation(request: request, success: success)
            }
            return
        }
        #endif
        prepareOnActiveRenderer([scene], scene: scene) { [weak self] success in
            self?.finishSourceMusicPreparation(request: request, success: success)
        }
    }

    /// Prepare on the actual source renderer only after its first commit.
    /// Both callers keep their original ownership, completion and readiness
    /// contracts. Legacy scenes without a source Surface still use self.
    @discardableResult
    private func prepareOnActiveRenderer(_ objects: [Any], scene expectedScene: SCNScene,
        completion: @escaping @MainActor @Sendable (Bool) -> Void) -> Bool {
        guard !ended, scene === expectedScene else { completion(false); return false }
        let surface = triadRenderSurface
        if let surface {
            guard surface.sceneRenderer.scene === expectedScene,
                  firstCommittedSourceIdentity == sourcePreparationIdentity(scene: expectedScene, surface: surface) else {
                completion(false)
                return false
            }
        }
        let sceneID = ObjectIdentifier(expectedScene)
        let surfaceID = surface.map(ObjectIdentifier.init)
        let rendererID = surface.map { ObjectIdentifier($0.sceneRenderer) } ?? ObjectIdentifier(self)
        #if DEBUG
        scenePreparationRequestCount += 1
        scenePreparationTarget = surface == nil ? "world.scnView" : "surface.sceneRenderer"
        scenePreparationRendererID = rendererID; scenePreparationSceneID = sceneID
        scenePreparationObjectCount = objects.count
        scenePreparationRawSuccess = nil; scenePreparationIdentityMatched = nil
        scenePreparationCommitCountAtRequest = surface == nil ? nil : sourceFrameCommitCount
        scenePreparationNormalFramesAtRequest = surface?.submittedFrames
        #endif
        // Only value identities and the MainActor completion cross SceneKit's
        // callback. Each caller retains its expected scene and request token.
        let finished: @Sendable (Bool) -> Void = { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self, !self.ended else { completion(false); return }
                let currentSurface = self.triadRenderSurface
                let currentRendererID = currentSurface.map { ObjectIdentifier($0.sceneRenderer) }
                    ?? ObjectIdentifier(self)
                let identityMatches = self.scene.map(ObjectIdentifier.init) == sceneID
                    && currentSurface.map(ObjectIdentifier.init) == surfaceID
                    && currentRendererID == rendererID
                    && (currentSurface == nil || currentSurface?.sceneRenderer.scene === self.scene)
                #if DEBUG
                self.scenePreparationCompletionCount += 1
                self.scenePreparationRawSuccess = success
                self.scenePreparationIdentityMatched = identityMatches
                #endif
                completion(success && identityMatches)
            }
        }
        if let surface { surface.sceneRenderer.prepare(objects, completionHandler: finished) }
        else { prepare(objects, completionHandler: finished) }
        return true
    }
    private func finishSourceMusicPreparation(request: UUID, success: Bool) {
        guard !ended, musicPreparationID == request, !musicPreparationFinished else { return }
        musicPreparationFinished = true
        guard let prepared = musicPreparingScene, scene === prepared else { return }
        // Keep the attempted identity on failure: later layouts must not spin
        // up preparation retries. Detachment keeps readiness false even if the
        // retained scene completes successfully while offscreen.
        if success && hasSourceMusicResources { musicPreparedScene = prepared }
        session.refreshSourceMusicReadiness(from: self)
    }

    enum PreparationFailure: Error, Equatable {
        case invalidSession, alreadyRequested, rendererFailed, detached, replaced
    }
    /// Proves this mounted SCNView prepared its scene and, for equipped matches,
    /// the effect owners' complete shader/material templates. It is not a frame-
    /// rate promise. The combined owner separately checks retained identities.
    struct PreparationReceipt: Equatable {
        let owner: UUID
        let initialScenePrepared: Bool
        let runtimeEffectVariantsPrepared: Bool
    }
    typealias PreparationCompletion = @MainActor (Result<PreparationReceipt, PreparationFailure>) -> Void
    private var preparationOwner: UUID?
    private var preparationCompletion: PreparationCompletion?
    private var preparationInvalidated: (@MainActor (PreparationFailure) -> Void)?
    private var preparedMountChanged: (@MainActor () -> Void)?
    // Only the SwiftUI/UIKit boundary is deferred. Direct preparation APIs keep
    // their synchronous observer/revalidation contract for owners and tests.
    private weak var pendingUIAttachment: DuelNetworkMatchPreparation?
    private var uiAttachmentQueued = false
    private var defersMountUpdates = false
    func schedulePreparationAttachment(_ owner: DuelNetworkMatchPreparation) {
        guard !ended else { return }
        pendingUIAttachment = owner
        defersMountUpdates = true
        retryPreparationAttachment()
    }
    private func retryPreparationAttachment() {
        guard !ended, !uiAttachmentQueued, let owner = pendingUIAttachment else { return }
        uiAttachmentQueued = true
        DispatchQueue.main.async { [weak self, weak owner] in
            guard let self else { return }
            self.uiAttachmentQueued = false
            guard !self.ended, let owner, self.pendingUIAttachment === owner else { return }
            // The first update can precede mounting. Keep the pending owner;
            // didMoveToWindow/layout will retry rather than losing first attach.
            guard self.hasUsableMountedBounds else { return }
            self.pendingUIAttachment = nil
            owner.attach(self)
        }
    }
    #if DEBUG
    var preparationPhaseDescription: String {
        "requested=\(preparationOwner != nil), started=\(preparingScene != nil), finished=\(preparationFinished), " +
        "actual=\(usedActualScenePreparation), variants=\(preparedRuntimeEffects), " +
        "window=\(window != nil), bounds=\(bounds.size), queued=\(uiAttachmentQueued), pending=\(pendingUIAttachment != nil)"
    }
    #endif
    private var preparedRuntimeEffects = false
    private var preparingScene: SCNScene?
    private var preparationMounted = false
    private var preparationFinished = false
    private(set) var usedActualScenePreparation = false
    #if DEBUG
    private(set) var attemptedBundledStageLoad = false
    typealias TestPrepare = @MainActor ([Any], @escaping @MainActor (Bool) -> Void) -> Void
    var testingPrepare: TestPrepare?
    var testingMusicPrepare: TestPrepare?
    /// Read-only evidence of the real production route; these cannot replace
    /// preparation or its completion and are not product readiness inputs.
    private(set) var scenePreparationRequestCount = 0
    private(set) var scenePreparationCompletionCount = 0
    private(set) var scenePreparationTarget: String?
    private(set) var scenePreparationRendererID: ObjectIdentifier?
    private(set) var scenePreparationSceneID: ObjectIdentifier?
    private(set) var scenePreparationObjectCount = 0
    private(set) var scenePreparationRawSuccess: Bool?
    private(set) var scenePreparationIdentityMatched: Bool?
    private(set) var sourceFrameCommitCount = 0
    private(set) var sourcePreparationPresentationSchedules = 0
    private(set) var sourcePreparationPresentationAttempts = 0
    private(set) var scenePreparationCommitCountAtRequest: Int?
    private(set) var scenePreparationNormalFramesAtRequest: Int?
    var sourcePreparationHasFirstCommit: Bool {
        guard let scene, let surface = triadRenderSurface,
              surface.sceneRenderer.scene === scene else { return false }
        return firstCommittedSourceIdentity == sourcePreparationIdentity(scene: scene, surface: surface)
    }
    var sourcePreparationHasPendingWork: Bool {
        pendingInitialSourcePresentation != nil || pendingPreparationAfterCommit != nil
    }
    func installPreparationEffectFixtures() throws {
        guard !ended, usesSyntheticPresentationResources, session.isPresentationFixture,
              preparationOwner == nil, session.committedConfiguration == nil,
              session.awaitingNetworkPreparation, let scene else { throw PreparationFailure.invalidSession }
        sourceEffects = DuelSourceEffects.preparationFixture(root: scene.rootNode)
        weaponEffects = DuelWeaponEffects.preparationFixture(root: scene.rootNode)
    }
    #endif

    func represents(_ candidate: DuelSession) -> Bool { session === candidate }

    /// Recheck actual actor instances and the same stage/effect objects, not
    /// just hero labels, URLs, fingerprints or earlier readiness flags.
    var hasVerifiedResourceIdentity: Bool {
        guard !ended, session.hasLiveVerifiedResources, let prepared = session.preparedResources,
              let scene, let stageAsset, stageAsset === prepared.stage,
              let verifiedStageRoot, verifiedStageRoot.parent === scene.rootNode,
              let verifiedEffectsRoot, verifiedEffectsRoot === prepared.effectsRoot,
              verifiedEffectsRoot.parent === scene.rootNode,
              sourceEffects === prepared.sourceEffects, weaponEffects === prepared.weaponEffects,
              weaponEffects?.hasLiveContainer(attachedTo: verifiedEffectsRoot) == true,
              actors.count == 2, weaponAssets.count == Set(session.game.fighters.map(\.hero)).count else { return false }
        return session.game.fighters.enumerated().allSatisfy { index, fighter in
            guard let character = prepared.loadedCharacter(for: fighter.hero) else { return false }
            return weaponAssets[fighter.hero] === character && actors[index].hasAttachedWeapon(character) &&
                actors[index].root.parent === scene.rootNode
        }
    }

    func prepareNetworkScene(owner: UUID,
                             invalidated: (@MainActor (PreparationFailure) -> Void)? = nil,
                             changed: (@MainActor () -> Void)? = nil,
                             completion: @escaping PreparationCompletion) throws {
        guard !ended, session.awaitingNetworkPreparation else { throw PreparationFailure.invalidSession }
        guard preparationOwner == nil else { throw PreparationFailure.alreadyRequested }
        preparationOwner = owner; preparationCompletion = completion; preparationInvalidated = invalidated
        preparedMountChanged = changed
        prepareNetworkSceneIfMounted()
    }

    func hasPreparedSceneIdentity(owner: UUID) -> Bool {
        !ended && preparationOwner == owner && preparationFinished &&
            preparingScene != nil && scene === preparingScene
    }
    var hasUsableMountedBounds: Bool {
        window != nil && bounds.width.isFinite && bounds.height.isFinite && bounds.width > 0 && bounds.height > 0
    }
    private func preparationMountChanged() {
        if !ended, preparationFinished, preparingScene != nil, scene !== preparingScene {
            failNetworkPreparation(.replaced)
            return
        }
        // Layout/window callbacks run inside SwiftUI updates. Observe the settled
        // mount on the next main-queue turn, but retain synchronous invalidation above.
        guard defersMountUpdates else { preparedMountChanged?(); return }
        let owner = preparationOwner
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.ended, self.preparationOwner == owner else { return }
            self.preparedMountChanged?()
        }
    }

    private func prepareNetworkSceneIfMounted() {
        guard !ended, let owner = preparationOwner, !preparationFinished else { return }
        if window != nil { preparationMounted = true }
        guard preparingScene == nil, window != nil,
              bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return }
        guard session.awaitingNetworkPreparation, let scene, pointOfView?.camera != nil,
              !session.usesVerifiedPreparedResources || hasVerifiedResourceIdentity else {
            finishNetworkPreparation(owner: owner, success: false)
            return
        }
        #if DEBUG
        let intercepted = testingPrepare != nil
        #else
        let intercepted = false
        #endif
        guard intercepted || sourcePreparationMayStart(scene: scene) else { return }
        var objects: [Any] = [scene]
        if session.setup.originalWeapons || sourceEffects != nil || weaponEffects != nil {
            guard let sourceEffects, let weaponEffects else { failNetworkPreparation(.rendererFailed); return }
            let contacts = sourceEffects.preparationObjects(), trails = weaponEffects.preparationObjects()
            guard !contacts.isEmpty, !trails.isEmpty else { failNetworkPreparation(.rendererFailed); return }
            objects += contacts; objects += trails
            preparedRuntimeEffects = true
        }
        preparingScene = scene
        #if DEBUG
        if let testingPrepare {
            testingPrepare(objects) { [weak self] success in
                self?.finishNetworkPreparation(owner: owner, success: success)
            }
            return
        }
        #endif
        usedActualScenePreparation = prepareOnActiveRenderer(objects, scene: scene) { [weak self] success in
            self?.finishNetworkPreparation(owner: owner, success: success)
        }
    }

    private func finishNetworkPreparation(owner: UUID, success: Bool) {
        guard !ended, preparationOwner == owner, !preparationFinished else { return }
        guard window != nil, bounds.width > 0, bounds.height > 0,
              session.awaitingNetworkPreparation, let preparingScene, scene === preparingScene,
              !session.usesVerifiedPreparedResources || hasVerifiedResourceIdentity else {
            failNetworkPreparation(.replaced)
            return
        }
        guard success else { failNetworkPreparation(.rendererFailed); return }
        preparationFinished = true
        let completion = preparationCompletion; preparationCompletion = nil
        // Keep the prepared scene identity until teardown. Controls may still
        // be waiting for layout; later combined readiness must revalidate it.
        completion?(.success(.init(owner: owner, initialScenePrepared: true,
                                   runtimeEffectVariantsPrepared: preparedRuntimeEffects)))
        session.refreshSourceMusicReadiness(from: self)
    }

    private func failNetworkPreparation(_ failure: PreparationFailure) {
        guard !ended, preparationOwner != nil else { return }
        let completion = preparationCompletion
        preparationCompletion = nil; preparationFinished = true
        shutdown(preparationFailure: failure)
        completion?(.failure(failure))
    }

    init(session: DuelSession, characterSource: CharacterSource = .bundled) {
        self.session = session
        super.init(frame: .zero, options: nil)
        #if DEBUG
        if characterSource == .presentationFixture {
            // Never turn a real/verified match, even a closed one, into a
            // synthetic fallback. Reject before touching callbacks or assets.
            guard session.isPresentationFixture, session.awaitingNetworkPreparation,
                  session.committedConfiguration == nil, session.weaponAssets == nil,
                  session.preparedResources == nil, !session.usesVerifiedPreparedResources else {
                ended = true
                return
            }
            usesSyntheticPresentationResources = true
        }
        #endif
        if session.usesVerifiedPreparedResources {
            guard characterSource == .bundled, session.claimPreparedWorld(self) else {
                // A rejected duplicate never touches the first renderer's roots,
                // callbacks or assets. It cannot restart or reload a closed owner.
                ended = true
                return
            }
        }
        if session.driver == .offline, !session.claimOfflineWorld(self) {
            ended = true
            return
        }
        let isShadowArena = !session.setup.originalWeapons && !usesSyntheticPresentationResources
        isShadowArenaScene = isShadowArena
        let baseRGB = Self.stageBaseSkyRGB(for: session.setup.stageTheme)
        let stageSky = UIColor(red: baseRGB.r, green: baseRGB.g, blue: baseRGB.b, alpha: 1)
        backgroundColor = isShadowArena ? stageSky : UIColor(red: 0.045, green: 0.055, blue: 0.13, alpha: 1)
        antialiasingMode = .multisampling2X; preferredFramesPerSecond = 60
        isUserInteractionEnabled = false; isAccessibilityElement = false; accessibilityElementsHidden = true
        let world = SCNScene(); scene = world
        if isShadowArena {
            DuelHapticsEngine.shared.prepare()
            world.background.contents = stageSky
            world.fogColor = stageSky
            world.fogStartDistance = 20.0
            world.fogEndDistance = 68.0
            world.fogDensityExponent = 1.05
            sunlitEnvURL = DuelEnvironmentAssetCache.bundledHDRURL(named: session.setup.stageTheme.hdrResourceName)
                ?? DuelEnvironmentAssetCache.bundledHDRURL(named: "DuelEnv_Sunlit")
            if let envURL = sunlitEnvURL {
                world.lightingEnvironment.contents = envURL
                world.lightingEnvironment.intensity = 1.26
            }
        }
        if session.game.weaponFight?.profiles.contains(where: \.isPangu) == true {
            panguDiagnostics = DuelPanguDiagnostics(parent: world.rootNode)
        }
        let camera = SCNNode(); camera.camera = SCNCamera()
        if isShadowArena {
            let metalPostFXEnabled = DuelPerformanceGovernor.shared.profile.allowsCinematicPostFX
            camera.camera?.usesOrthographicProjection = false
            camera.camera?.projectionDirection = .vertical
            camera.camera?.fieldOfView = 34
            camera.camera?.zNear = 0.1
            camera.camera?.zFar = 120
            camera.camera?.wantsHDR = true
            camera.camera?.wantsExposureAdaptation = false
            camera.camera?.exposureOffset = -0.05
            // Prevent double-bloom haze: let Metal post-process ACES bloom handle highlights when active!
            camera.camera?.bloomIntensity = metalPostFXEnabled ? 0.0 : 0.10
            camera.camera?.bloomThreshold = 1.45
            camera.camera?.bloomBlurRadius = 4.2
            camera.camera?.vignettingPower = 1.15
            camera.camera?.vignettingIntensity = 0.14
            camera.camera?.saturation = 0.96
            camera.camera?.contrast = 0.12
            camera.camera?.colorGrading.contents = DuelCinematicPostProcess.colorGradingLUT(for: session.setup.stageTheme)
            camera.camera?.colorGrading.intensity = 0.90
            // Disable costly fullscreen SSAO & 6-blade bokeh DoF in combat for locked 60fps mobile TBDR headroom!
            camera.camera?.screenSpaceAmbientOcclusionIntensity = 0.0
            camera.camera?.wantsDepthOfField = false
            camera.position = SCNVector3(5, 1.50, 5.55); camera.look(at: SCNVector3(5, 1.04, 0))
        } else {
            camera.camera?.usesOrthographicProjection = true
            camera.camera?.orthographicScale = 3.6; camera.camera?.zNear = 0.1; camera.camera?.zFar = 80
            camera.position = SCNVector3(5, 3.6, 14); camera.look(at: SCNVector3(5, 1.0, 0))
        }
        world.rootNode.addChildNode(camera); pointOfView = camera
        let stagePalette = Self.combatLightPalette(for: session.setup.stageTheme)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient
        ambient.light?.color = isShadowArena
            ? stagePalette.ambientColor
            : UIColor(red: 0.56, green: 0.58, blue: 0.68, alpha: 1)
        // Balanced sky ambient lets forged steel, gold & woven cloth show crisp SF4 contrast without crushed blacks!
        ambient.light?.intensity = isShadowArena ? stagePalette.ambientIntensity : 560
        ambient.light?.categoryBitMask = isShadowArena ? DuelLightingCategory.world : DuelLightingCategory.all
        world.rootNode.addChildNode(ambient); ambientLightNode = ambient
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional
        key.light?.color = isShadowArena
            ? stagePalette.keyColor
            : UIColor(red: 1.0, green: 0.94, blue: 0.86, alpha: 1)
        key.light?.intensity = isShadowArena ? stagePalette.keyIntensity : 1320
        key.light?.castsShadow = isShadowArena || session.setup.originalWeapons
        if isShadowArena {
            key.light?.shadowMode = .forward
            let shadowDim = CGFloat(min(1024, DuelPerformanceGovernor.shared.profile.shadowMapDimension))
            key.light?.shadowMapSize = CGSize(width: shadowDim, height: shadowDim)
            key.light?.shadowSampleCount = 2
            key.light?.shadowRadius = 2.6
            key.light?.shadowBias = 0.45
            key.light?.shadowColor = UIColor(red: 0.02, green: 0.04, blue: 0.09, alpha: 0.58)
            key.light?.automaticallyAdjustsShadowProjection = false
            key.light?.orthographicScale = 4.6
            key.light?.zNear = 1.0
            key.light?.zFar = 22.0
            // Restrict directional shadow maps to world/body so heads/faces NEVER receive jagged shadow blocks!
            key.light?.categoryBitMask = DuelLightingCategory.world
            // Aim directional shadow frustum dead-center at combat Z=0 so both fighters cast razor-sharp ground shadows!
            key.position = SCNVector3(5.0 - 3.6, 8.4, 5.0)
            key.look(at: SCNVector3(5.0, 0.8, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        } else if session.setup.originalWeapons {
            key.light?.shadowMapSize = CGSize(width: 1024, height: 1024)
            key.light?.shadowColor = UIColor.black.withAlphaComponent(0.36)
            key.eulerAngles = SCNVector3(-0.68, -0.38, 0)
        } else {
            key.eulerAngles = SCNVector3(-0.68, -0.38, 0)
        }
        world.rootNode.addChildNode(key); keyLightNode = key
        if isShadowArena {
            // Balanced 3/4 portrait trio for hero heads/faces: natural cheek/nose modeling with zero black blotches!
            let headAmbient = SCNNode(); headAmbient.light = SCNLight(); headAmbient.light?.type = .ambient
            headAmbient.light?.color = UIColor(red: 0.88, green: 0.87, blue: 0.90, alpha: 1)
            headAmbient.light?.intensity = 105
            headAmbient.light?.categoryBitMask = DuelLightingCategory.characterHead
            world.rootNode.addChildNode(headAmbient); headAmbientLightNode = headAmbient

            let headKey = SCNNode(); headKey.light = SCNLight(); headKey.light?.type = .directional
            headKey.light?.castsShadow = false
            headKey.light?.color = stagePalette.headKeyColor
            headKey.light?.intensity = 620
            headKey.light?.categoryBitMask = DuelLightingCategory.characterHead
            headKey.eulerAngles = SCNVector3(-0.36, -0.36, 0)
            world.rootNode.addChildNode(headKey); headKeyLightNode = headKey

            let headFill = SCNNode(); headFill.light = SCNLight(); headFill.light?.type = .directional
            headFill.light?.castsShadow = false
            headFill.light?.color = UIColor(red: 0.90, green: 0.89, blue: 0.90, alpha: 1)
            headFill.light?.intensity = 190
            headFill.light?.categoryBitMask = DuelLightingCategory.characterHead
            headFill.eulerAngles = SCNVector3(-0.10, 0.38, 0)
            world.rootNode.addChildNode(headFill); headFillLightNode = headFill

            // Heroic cool sky back-rim light carves crisp metallic highlights around shoulders, blades & armor (world only so faces stay rich!)
            let rim = SCNNode(); rim.light = SCNLight(); rim.light?.type = .directional
            rim.light?.color = stagePalette.rimColor
            rim.light?.intensity = stagePalette.rimIntensity
            rim.light?.categoryBitMask = DuelLightingCategory.world
            rim.eulerAngles = SCNVector3(-0.38, 2.58, 0)
            world.rootNode.addChildNode(rim); rimLightNode = rim
        }
        let fill = SCNNode(); fill.light = SCNLight()
        if isShadowArena {
            // Cool sky-bounce fill creates authentic SF4 warm-key vs cool-shadow separation across steel & cloth.
            fill.light?.type = .directional
            fill.light?.color = stagePalette.fillColor
            fill.light?.intensity = stagePalette.fillIntensity
            fill.light?.categoryBitMask = DuelLightingCategory.world
            fill.eulerAngles = SCNVector3(-0.30, 0.62, 0)
        } else {
            fill.light?.type = .omni
            fill.light?.color = UIColor(red: 0.96, green: 0.96, blue: 1.0, alpha: 1)
            fill.light?.intensity = 320
            fill.position = SCNVector3(5, 2.8, 5.2)
        }
        world.rootNode.addChildNode(fill); fillLightNode = fill
        buildStage(world.rootNode)
        let ringPlane = SCNPlane(width: 1.35, height: 1.35)
        let ringMat = SCNMaterial()
        ringMat.diffuse.contents = DuelProceduralVFXAssets.shockRipple
        ringMat.multiply.contents = UIColor.systemOrange
        ringMat.lightingModel = .constant; ringMat.isDoubleSided = true
        ringMat.transparencyMode = .aOne; ringMat.blendMode = .add; ringMat.writesToDepthBuffer = false
        ringPlane.materials = [ringMat]
        let ring = SCNNode(geometry: ringPlane)
        ring.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        ring.castsShadow = false; ring.isHidden = true; world.rootNode.addChildNode(ring); slamRing = ring
        let sparkPlane = SCNPlane(width: 1.15, height: 1.15)
        let sparkMat = SCNMaterial()
        sparkMat.diffuse.contents = DuelProceduralVFXAssets.impactCross
        sparkMat.multiply.contents = UIColor.systemYellow
        sparkMat.lightingModel = .constant; sparkMat.isDoubleSided = true
        sparkMat.transparencyMode = .aOne; sparkMat.blendMode = .add; sparkMat.writesToDepthBuffer = false
        sparkPlane.materials = [sparkMat]
        let spark = SCNNode(geometry: sparkPlane)
        spark.castsShadow = false; spark.isHidden = true; world.rootNode.addChildNode(spark); hitSpark = spark
        if !session.setup.originalWeapons && !usesSyntheticPresentationResources {
            originalVFX = DuelOriginalVFX(parent: world.rootNode)
            let preloadHeroes = Set(session.setup.allInvolvedHeroes).union(session.game.fighters.map(\.hero))
            for hero in preloadHeroes {
                if let asset = DuelCascadeurCharacterAsset.loadBundled(for: hero) {
                    cascadeurAssets[hero] = asset
                }
            }
            if !cascadeurAssets.isEmpty {
                let loaded = session.game.fighters.compactMap { cascadeurAssets[$0.hero] == nil ? nil : $0.hero.name }
                session.characterLoaded(loaded.joined(separator: "、") + " · 原创骨骼角色")
            } else {
                session.characterLoaded("人物资源未就绪 · 当前显示动作替身")
            }
        }
        if characterSource != .procedural && !usesSyntheticPresentationResources {
            for hero in Set(session.game.fighters.map(\.hero)) {
                if session.setup.originalWeapons {
                    do {
                        guard let assets = session.weaponAssets else { throw DuelWeaponAssets.AssetError.missing }
                        if session.usesVerifiedPreparedResources {
                            guard let character = session.preparedResources?.loadedCharacter(for: hero),
                                  assets.loadedCharacter(for: hero) === character else {
                                throw DuelWeaponAssets.AssetError.missing
                            }
                            weaponAssets[hero] = character
                        } else {
                            weaponAssets[hero] = try assets.character(for: hero)
                        }
                    } catch { session.characterFailed() }
                } else if cascadeurAssets[hero] != nil {
                    // Cascadeur 3D asset is already loaded and takes priority in DuelActor;
                    // skip decoding redundant legacy rig/character GLBs on the main thread!
                    continue
                } else if characterSource == .bundled, let identity = DuelOriginalRigAsset.identity(for: hero),
                   let url = DuelOriginalRigAsset.bundledURL(for: identity) {
                    // A present-but-invalid source asset must not be silently
                    // replaced by another person's older model.
                    originalAssets[hero] = try? DuelOriginalRigAsset(url: url, identity: identity)
                } else if let url = DuelCharacterAsset.bundledURL(for: hero),
                   let asset = try? DuelCharacterAsset(url: url, hero: hero) {
                    characterAssets[hero] = asset
                }
            }
            characterAsset = characterAssets[.liu]
            let loaded = session.game.fighters.compactMap { cascadeurAssets[$0.hero] == nil && characterAssets[$0.hero] == nil && originalAssets[$0.hero] == nil && weaponAssets[$0.hero] == nil ? nil : $0.hero.name }
            let equippedTitles = session.game.weaponFight?.profiles.map(\.weaponTitle).joined(separator: " / ") ?? ""
            session.characterLoaded(session.setup.originalWeapons ? loaded.joined(separator: "、") + " · " + equippedTitles : loaded.isEmpty ? "人物资源未就绪 · 当前显示动作替身" : loaded.joined(separator: "、") + " · 全身人物")
        }
        for (index, fighter) in session.game.fighters.enumerated() {
            let actor = DuelActor(hero: fighter.hero, asset: characterAssets[fighter.hero], originalAsset: originalAssets[fighter.hero], weaponAsset: weaponAssets[fighter.hero], cascadeurAsset: cascadeurAssets[fighter.hero]); actor.root.name = "duel.actor.\(actors.count)"
            if session.setup.originalWeapons && weaponAssets[fighter.hero] == nil { actor.root.isHidden = true }
            actors.append(actor); actorHeroes.append(fighter.hero); world.rootNode.addChildNode(actor.root)
            if session.game.shogunState(index) != nil {
                let companion = DuelShogunCompanionNode()
                companion.root.name = "duel.shogun.companion.\(index)"
                shogunCompanions[index] = companion
                world.rootNode.addChildNode(companion.root)
            }
            if session.game.nonnaState(index) != nil {
                let wolf = DuelSpiritWolfNode()
                wolf.root.name = "duel.nonna.wolf.\(index)"
                wolf.root.isHidden = true
                spiritWolves[index] = wolf
                world.rootNode.addChildNode(wolf.root)
                let owl = DuelSpiritOwlNode()
                owl.root.name = "duel.nonna.owl.\(index)"
                owl.root.isHidden = true
                spiritOwls[index] = owl
                world.rootNode.addChildNode(owl.root)
            }
            if session.game.inquisitorState(index) != nil {
                let halo = DuelOriginalVFX.makeStigmataSigilNode()
                halo.isHidden = true
                halo.name = "duel.inquisitor.stigmata.\(index)"
                stigmataHalos[index] = halo
                world.rootNode.addChildNode(halo)
            }
            if session.game.legionKingState(index) != nil {
                let chain = DuelLegionChainNode()
                chain.root.name = "duel.legion.chain.\(index)"
                chain.root.isHidden = true
                legionChains[index] = chain
                world.rootNode.addChildNode(chain.root)
            }
            if session.game.monkeyKingState(index) != nil {
                let pillar = DuelMonkeyPillarNode()
                pillar.root.name = "duel.monkey.pillar.\(index)"
                pillar.root.isHidden = true
                monkeyPillars[index] = pillar
                world.rootNode.addChildNode(pillar.root)
            }
            let hurt = debugBox(.green), attack = debugBox(.orange)
            hurtNodes.append(hurt); attackNodes.append(attack); world.rootNode.addChildNode(hurt); world.rootNode.addChildNode(attack)
        }
        session.renderPause = { [weak self] paused in
            guard let self, !self.ended else { return }
            self.sourceEffects?.setPaused(paused)
            self.weaponEffects?.setPaused(paused)
            self.triadRenderSurface?.setPaused(paused)
            if paused { self.stopClock() } else { self.startClock() }
        }
        if session.setup.originalWeapons, let summons = session.weaponAssets?.triadSummons {
            triadSummons = DuelTriadSummonRenderer(assets: summons, parent: world.rootNode)
        }
        if session.setup.originalWeapons, let companions = session.weaponAssets?.erlangCompanions {
            erlangCompanions = DuelErlangCompanionRenderer(assets: companions, parent: world.rootNode)
        }
        if session.setup.originalWeapons, let bottle = session.weaponAssets?.serpentBottle {
            serpentBottles = DuelSerpentBottleRenderer(assets: bottle, parent: world.rootNode)
        }
        if session.setup.originalWeapons,
           session.weaponAssets?.triadEffects != nil || session.weaponAssets?.erlangHoundEffects != nil ||
           session.weaponAssets?.erlangStompEffects != nil || session.weaponAssets?.erlangSwordEffects != nil ||
           session.weaponAssets?.erlangSkillEffects != nil {
            do {
                usesReverseZ = false
                let formats = try DuelTriadRenderSurface.formats(device: device)
                let renderer = try DuelTriadMetalRenderer(device: device, formats: formats)
                if let effects = session.weaponAssets?.triadEffects {
                    let factory = try effects.prepare(device: device, formats: formats)
                    triadSourceEffects = DuelTriadSourceEffects(assets: effects, factory: factory, parent: world.rootNode)
                }
                if let effects = session.weaponAssets?.erlangHoundEffects {
                    let factory = try effects.particles.prepare(device: device, formats: formats)
                    erlangHoundEffects = DuelErlangHoundEffects(assets: effects, factory: factory)
                }
                if let effects = session.weaponAssets?.erlangStompEffects {
                    let factory = try effects.particles.prepare(device: device, formats: formats)
                    erlangStompEffects = DuelErlangStompEffects(assets: effects, factory: factory)
                }
                if let effects = session.weaponAssets?.erlangSwordEffects {
                    let factory = try effects.particles.prepare(device: device, formats: formats)
                    erlangSwordEffects = DuelErlangSwordEffects(assets: effects, factory: factory)
                }
                if let effects = session.weaponAssets?.erlangSkillEffects {
                    let factory = try effects.particles.prepare(device: device, formats: formats)
                    erlangSkillEffects = DuelErlangSkillEffects(assets: effects, factory: factory)
                }
                let surface = try DuelTriadRenderSurface(frame: bounds, device: device, scene: world,
                    pointOfView: pointOfView, packets: renderer)
                let frameDriver = try DuelTriadSurfaceFrameDriver(surface: surface)
                surface.lateSourceGeometry = { [weak self] in self?.triadSummons?.lateSourceGeometry ?? [] }
                surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                addSubview(surface)
                surface.applyRenderScale(contentScaleFactor)
                triadMetalRenderer = renderer; triadRenderSurface = surface
                triadSurfaceFrameDriver = frameDriver
                surface.didSubmitFrame = { [weak self, weak surface] in
                    guard let surface else { return }
                    self?.sourceSurfaceDidSubmitFrame(surface)
                }
                rendersContinuously = false; isPlaying = false
            } catch { triadPreparationFailure = String(describing: error); session.characterFailed() }
        }
        if session.setup.originalWeapons, let fight = session.game.weaponFight,
           let assets = session.weaponAssets?.sourceMorph(for: fight.profiles) {
            do {
                guard let owner = fight.profiles.firstIndex(where: { $0.id == assets.ownerProfileID }),
                      let target = fight.profiles.firstIndex(where: {
                          $0.id == assets.targetProfileID && $0.sha256 == assets.targetCharacterSHA256
                      }), owner != target, actors.indices.contains(target),
                      let surface = triadRenderSurface, let gpu = device,
                      stageAsset?.kind == .palace, let stageRoot = musicStageRoot,
                      actors.count == 2 else {
                    throw DuelTriadSourceMorphAssets.Failure.identity
                }
                let prepared = try assets.prepare(device: device)
                let binding = try actors[target].installSourceMorph(prepared, materials: assets.materials)
                triadSourceMorph = binding
                let casterInstances = try actors.map { try $0.sourceShadowInstance() }
                let shadow = try DuelSourceProjectedShadowRenderer(device: gpu,
                    formats: DuelTriadRenderSurface.formats(device: gpu),
                    definition: assets.projectedShadow, stageRoot: stageRoot, actors: casterInstances,
                    worldCenters: { [weak self] in
                        guard let self, !self.ended, let current = self.session.game.weaponFight,
                              current.fighters.count == 2 else { throw DuelSourceProjectedShadowRenderer.Failure.geometry }
                        return try (0..<2).map { index in
                            // Native actor centerOfMass is the mass-weighted
                            // FK point, including its current full XYZ pose.
                            // Neither a root nor pelvis origin may replace it.
                            guard let point = current.sourceCenterOfMass(index) else {
                                throw DuelSourceProjectedShadowRenderer.Failure.geometry
                            }
                            return SIMD3(Float(point.x), Float(point.y), Float(point.z))
                        }
                    }, fade: { [weak binding] index in index == target ? binding?.progress ?? 0 : 0 })
                surface.projectedShadow = shadow
                triadMorphOwner = owner; triadMorphTrigger = assets.trigger
                // The shared submit callback preserves the recovered MORPH
                // wait; layout or a simulation step cannot satisfy it.
            } catch { triadPreparationFailure = String(describing: error); session.characterFailed() }
        }
        if session.setup.originalWeapons && !usesSyntheticPresentationResources {
            if session.usesVerifiedPreparedResources {
                if let prepared = session.preparedResources, let root = prepared.effectsRoot,
                   let source = prepared.sourceEffects, let weapon = prepared.weaponEffects {
                    verifiedEffectsRoot = root; world.rootNode.addChildNode(root)
                    sourceEffects = source; weaponEffects = weapon
                } else { session.characterFailed() }
            } else if let directory = session.weaponAssets?.directory {
                do {
                    sourceEffects = try DuelSourceEffects(root: world.rootNode, directory: directory,
                        panguAudio: session.weaponAssets?.panguAudio, triadAudio: session.weaponAssets?.triadAudio,
                        erlangAudio: session.weaponAssets?.erlangAudio,
                        serpentAudio: session.weaponAssets?.serpentAudio)
                    weaponEffects = try DuelWeaponEffects(root: world.rootNode, directory: directory)
                }
                catch { session.characterFailed() }
            }
        }
        session.didSimulateStep = { [weak self] game, tick in self?.consumeFeedback(game, tick: tick) }
        consumeFeedback(session.game, tick: 0)
        session.didReset = { [weak self] in
            guard let self, !self.ended else { return }
            self.originalVFX?.reset()
            self.dramaticZoomTicks = 0
            self.slowMoTicks = 0
            self.slowMoTargetScale = 0.38
            self.visualTimeScale = 1.0
            self.currentSubframeAlpha = 1.0
            self.shadowCameraInitialized = false
            self.atmosphereShadowBlend = 0
            self.atmosphereLightBlend = 0
            self.atmosphereFlameBlend = 0
            self.lastAudioAttackKeys = [nil, nil]
            self.lastWarnAttackKeys = [nil, nil]
            self.lastFootstepTick = [-99, -99]
            self.introActive = false
            self.introElapsed = 0
            self.lastRoundNumber = 1
            self.koCinematicActive = false
            self.koCinematicElapsed = 0
            self.ultimateMicroCloseup = false
            self.session.cinematicBanner = ""
            self.session.ultimateFlashColor = nil
            self.session.koResultReady = true
            self.sourceEffects?.reset(); self.weaponEffects?.reset()
            self.panguDiagnostics?.reset()
            self.triadSummons?.reset()
            self.erlangCompanions?.reset()
            self.serpentBottles?.reset()
            self.erlangHoundEffects?.reset()
            self.erlangStompEffects?.reset()
            self.erlangSwordEffects?.reset()
            self.erlangSkillEffects?.reset()
            self.triadSourceEffects?.reset()
            self.triadSourceMorph?.reset(); self.triadMorphRequested = false
            self.triadRenderSurface?.projectedShadow?.reset()
            self.triadMetalRenderer?.clear()
            self.combatCamera = DuelCombatCamera()
            // A restarted bout can reuse frame 0. Clear the previous lens
            // before rendering its opening pose or the old weapon-swing FOV
            // can persist and make both fighters appear too small.
            self.opticalFOV.reset()
            self.consumeFeedback(self.session.game, tick: 0)
            self.drawState()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        for name in [UIScreen.didConnectNotification, UIScreen.didDisconnectNotification,
                     UIScreen.modeDidChangeNotification, UIScreen.capturedDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateDisplayRenderBudget), name: name, object: nil)
        }
        drawState()
        sceneAssemblyFinished = true
        if isShadowArena {
            // Asynchronously precompile Metal pipelines on a background queue so Frame 0 / first hit never stalls.
            prepare([world], completionHandler: nil)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    /// Bound GPU work while preserving the external viewport and camera aspect.
    static func televisionRenderScale(size: CGSize, screenScale: CGFloat, casting: Bool) -> CGFloat {
        DuelDisplayRenderBudget(size: size, screenScale: screenScale, casting: casting)?.scale ?? screenScale
    }
    @objc private func updateDisplayRenderBudget() {
        guard let screen = window?.screen else { return }
        let external = window?.windowScene?.session.role == .windowExternalDisplayNonInteractive
        let mirrored = UIScreen.screens.contains { $0.mirrored === screen }
        let casting = DuelDisplayRenderBudget.isCasting(
            externalDisplay: external, mirrored: mirrored, screenCaptured: screen.isCaptured
        )
        isCastingDisplay = casting
        guard let budget = DuelDisplayRenderBudget(size: bounds.size,
            screenScale: screen.scale, casting: casting) else { return }
        let perfProfile = DuelPerformanceGovernor.shared.profile
        let targetScale: CGFloat = (isShadowArenaScene && !casting)
            ? min(budget.scale, max(1.5, screen.scale * CGFloat(perfProfile.scaleMultiplier)))
            : budget.scale
        if abs(contentScaleFactor - targetScale) > 0.01 { contentScaleFactor = targetScale }
        // A wireless mirror notification can arrive without any layout pass.
        // Apply to the actual Metal drawable immediately, not just its parent.
        triadRenderSurface?.applyRenderScale(targetScale, casting: casting)
        let aa: SCNAntialiasingMode = (budget.samples == 1 || perfProfile.tier == .thermalSafe60) ? .none : .multisampling2X
        if antialiasingMode != aa { antialiasingMode = aa }
        if isShadowArenaScene {
            let metalPostFXActive = !casting && perfProfile.allowsCinematicPostFX
            if let cam = pointOfView?.camera {
                cam.wantsDepthOfField = false
                cam.screenSpaceAmbientOcclusionIntensity = (budget.allowsAmbientOcclusion && perfProfile.allowsAmbientOcclusion) ? 0.16 : 0.0
                if !budget.allowsBloom || metalPostFXActive { cam.bloomIntensity = 0.0 }
            }
            if let keyLight = keyLightNode?.light {
                let dim = CGFloat(casting ? budget.shadowMapDimension : min(budget.shadowMapDimension, perfProfile.shadowMapDimension))
                let target = CGSize(width: dim, height: dim)
                if keyLight.shadowMapSize != target { keyLight.shadowMapSize = target }
                let samples = min(budget.shadowSampleCount, 2)
                if keyLight.shadowSampleCount != samples {
                    keyLight.shadowSampleCount = samples
                }
            }
        }
    }
    private var relocatingDisplay = false

    /// Transfer the existing renderer, never clone its scene/clock/simulation.
    /// The temporary window=nil during a synchronous authorized transfer is not
    /// a network mount loss. All ordinary detachments retain their fail-closed path.
    @discardableResult
    func relocateDisplay(to destination: UIView) -> Bool {
        guard !ended, !relocatingDisplay, destination.window != nil,
              destination.bounds.width > 0, destination.bounds.height > 0 else { return false }
        if superview === destination { return true }
        session.clearInput()
        guard !ended, destination.window != nil else { return false }
        relocatingDisplay = true
        stopClock()
        removeFromSuperview()
        frame = destination.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        destination.addSubview(self)
        relocatingDisplay = false
        // Re-evaluate exact mount/readiness and camera bounds after the transfer.
        didMoveToWindow()
        setNeedsLayout(); layoutIfNeeded()
        return !ended && window != nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !ended, !relocatingDisplay else { return }
        retryPreparationAttachment()
        if window == nil {
            if preparationOwner != nil && preparationMounted {
                failNetworkPreparation(.detached)
                return
            }
            stopClock(); session.clearInput()
            session.updateCharacterOcclusion([], from: self)
        } else {
            updateDisplayRenderBudget()
            prepareNetworkSceneIfMounted()
            preparationMountChanged()
            if !session.paused { startClock() }
        }
        prepareSourceMusicIfMounted()
        session.refreshSourceMusicReadiness(from: self)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !relocatingDisplay else { return }
        retryPreparationAttachment()
        triadRenderSurface?.frame = bounds
        updateDisplayRenderBudget()
        updateCameraFraming()
        prepareNetworkSceneIfMounted()
        prepareSourceMusicIfMounted()
        session.refreshSourceMusicReadiness(from: self)
        preparationMountChanged()
    }
    /// Use the same projection during layout and rendering. A rotation-safe
    /// layout value must not be replaced by a narrow FOV on the next frame.
    private func updateCameraFraming() {
        // UIKit can deliver layout after dismantling. Do not ask a closed
        // SceneKit renderer for a camera (or mutate a default camera it exposes).
        guard !ended, scene != nil, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0, let eye = pointOfView,
              let camera = eye.camera else {
            session.updateCharacterOcclusion([], from: self)
            return
        }
        let aspect = Double(bounds.width / bounds.height)
        guard aspect.isFinite, aspect > 0 else {
            opticalFramingFailure = .invalidTransform
            session.updateCharacterOcclusion([], from: self)
            return
        }
        let framing = DuelCameraFraming(aspect: aspect, separation: combatCamera.separation)
        let isShadowArenaPerspective = stageAsset == nil && !session.setup.originalWeapons && !usesSyntheticPresentationResources
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let dramaticWeight: Float
        if isShadowArenaPerspective && dramaticZoomTicks > 0 && !reduceMotion {
            let phase = Float(dramaticZoomTicks) / Float(max(1, dramaticZoomDuration))
            // Smooth attack-hold-release zoom curve (crisp zoom-in, brief hold, calm ease-out)
            dramaticWeight = min(1.0, phase * 2.2) * sin(min(1.0, phase) * .pi * 0.5)
        } else {
            dramaticWeight = 0
        }
        let focusBlend: Float = isShadowArenaPerspective ? 0.20 : 0.45
        let trackedX = Float(combatCamera.centerX) * (1 - dramaticWeight * focusBlend) + dramaticFocusX * (dramaticWeight * focusBlend)
        var trackedY: Float
        var position = cameraBasePosition
        position.x = trackedX
        var cinematicFovOverride: Float? = nil
        var cinematicDoFFStop: CGFloat? = nil

        if isShadowArenaPerspective {
            let fovDeg: Float = 35.5
            let tanHalfFov = tan(fovDeg * .pi / 360.0)
            let sep = Float(combatCamera.separation)
            let minVertZ: Float = 5.38 + max(0, sep - 1.3) * 0.30
            let requiredHalfWidth = max(sep * 0.5 + 1.20, 2.45)
            let minHorizZ = requiredHalfWidth / (max(Float(aspect), 0.55) * tanHalfFov)
            // Keep camera rock-solid and grounded like Shadow Fight 4: gentle straight-on zoom only on major hits,
            // preserving full boot visibility and generous courtyard foreground at all ranges!
            let zoomPull: Float = ultimateMicroCloseup ? 0.34 : 0.16
            // Track the highest airborne fighter (including Sun Deng perched on 2.12m Monkey Pillar) so heads NEVER clip under HUD!
            let airY: Float = min(2.3, max(0, session.game.fighters.map { Float($0.y) / 1000 }.max() ?? 0))
            let targetZ = max(4.92, min(9.8, max(minVertZ, minHorizZ) + airY * 0.92) - dramaticWeight * zoomPull)
            if !shadowCameraInitialized {
                smoothedShadowCameraZ = targetZ
                smoothedShadowCameraAirY = airY
                shadowCameraInitialized = true
            } else {
                smoothedShadowCameraZ += (targetZ - smoothedShadowCameraZ) * 0.16
                // Rise briskly with Monkey Pillar ascents/juggles so the perched silhouette stays cleanly below the health bars.
                smoothedShadowCameraAirY += (airY - smoothedShadowCameraAirY) * (airY > smoothedShadowCameraAirY ? 0.24 : 0.10)
            }
            // Subtle Round 1 Intro dolly-in (+0.85m -> battleZ) for cinematic SF4 arena reveal!
            let introDollyZ: Float = {
                guard introActive && lastRoundNumber == 1 && !reduceMotion else { return 0 }
                let u = Float(min(1.0, max(0.0, introElapsed / 0.55)))
                let ease = 1.0 - (1.0 - u) * (1.0 - u)
                return 0.85 * (1.0 - ease)
            }()
            position.z = smoothedShadowCameraZ + introDollyZ
            let airLift: Float = smoothedShadowCameraAirY * 0.48
            let dramaticDrop: Float = dramaticWeight * (ultimateMicroCloseup ? 0.06 : 0.03)
            position.y = 1.32 + (smoothedShadowCameraZ - 5.4) * 0.08 + airLift - dramaticDrop + introDollyZ * 0.12
            let baseLookY: Float = 0.88 + smoothedShadowCameraAirY * 0.52
            trackedY = baseLookY * (1 - dramaticWeight * 0.14) + dramaticFocusY * (dramaticWeight * 0.14)

            if ultimateMicroCloseup && dramaticWeight > 0.08 {
                cinematicFovOverride = fovDeg - 1.8 * dramaticWeight
                cinematicDoFFStop = CGFloat(2.8 - 0.35 * dramaticWeight)
            }

            if koCinematicActive && !reduceMotion && session.game.fighters.count == 2 {
                // True SF4 2-stage KO Finish:
                // Phase 1 (0..0.85s): grounded dramatic slow-mo push-in on final blow;
                // Phase 2 (0.85..2.35s): heroic 26-degree 3/4 Winner Victory Orbit & low-angle portrait close-up!
                let winner = session.game.fighters[koWinnerIndex]
                let winnerX = Float(winner.x) / 1000
                let winnerFacing = Float(winner.facing)
                let t = Float(koCinematicElapsed)
                let pushU = min(1.0, t / 0.85)
                let pushEase = pushU * pushU * (3 - 2 * pushU)
                let orbitU = max(0.0, min(1.0, (t - 0.85) / 1.15))
                let orbitEase = orbitU * orbitU * (3 - 2 * orbitU)

                let focusX = trackedX * (1 - pushEase * 0.55) + winnerX * (pushEase * 0.55)
                let finalFocusX = focusX * (1 - orbitEase) + winnerX * orbitEase
                let orbitAngle = winnerFacing * 0.45 * orbitEase // 26° heroic 3/4 sweep
                let baseRadius = max(4.55, smoothedShadowCameraZ - 0.65 * pushEase)
                let radius = baseRadius * (1 - orbitEase) + 2.85 * orbitEase
                let camX = finalFocusX + sin(orbitAngle) * radius
                let camZ = cos(orbitAngle) * radius
                let camY = (1.28 - 0.06 * pushEase) * (1 - orbitEase) + 1.08 * orbitEase
                trackedY = 0.90 * (1 - orbitEase) + 1.06 * orbitEase

                position = SCNVector3(camX, camY, camZ)
                eye.position = position
                eye.look(at: SCNVector3(finalFocusX, trackedY, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
                cinematicFovOverride = fovDeg - 1.6 * pushEase - 2.6 * orbitEase
                cinematicDoFFStop = CGFloat(2.5 - 0.5 * orbitEase)
            } else {
                // Strictly level, parallel side-on SF4 combat camera (explicit world-up locks horizon to 0.0°!)
                eye.position = position
                eye.look(at: SCNVector3(trackedX, trackedY, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
            }
            // Track tight 4.6m directional shadow frustum aimed dead-center at combat Z=0 so boots cast razor-sharp ground shadows!
            keyLightNode?.position = SCNVector3(trackedX - 3.6, 8.4, 5.0)
            keyLightNode?.look(at: SCNVector3(trackedX, 0.8, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
            fillLightNode?.position = SCNVector3(trackedX, 2.8, 4.8)
        } else {
            trackedY = (stageAsset != nil ? 1.2 : 1.0) * (1 - dramaticWeight * 0.45) + dramaticFocusY * (dramaticWeight * 0.45)
            if stageAsset != nil {
                perspectiveDistance = Float(framing.perspectiveDistance)
                position.z = perspectiveDistance
            } else if dramaticWeight > 0.001 {
                position.y = cameraBasePosition.y * (1 - dramaticWeight * 0.25) + (dramaticFocusY + 0.65) * (dramaticWeight * 0.25)
            }
            eye.position = position
            eye.look(at: SCNVector3(trackedX, trackedY, 0), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        }
        if !reduceMotion && !koCinematicActive {
            // Crisp, restrained impact jolt + momentary micro roll punch (SET, never accumulate so horizon stays 100% level!)
            let shakeBoost: Float = isShadowArenaPerspective ? 1.15 : 1.0
            eye.position.x += Float(combatCamera.impactOffsetX) * shakeBoost
            eye.position.y += Float(combatCamera.impactOffsetY) * shakeBoost * (isShadowArenaPerspective ? 0.85 : 1.0)
            if abs(cameraRollKick) > 0.0005 {
                let clampedRoll = max(-0.014, min(0.014, cameraRollKick * 0.55))
                eye.eulerAngles.z = clampedRoll
                cameraRollKick *= 0.78
                if abs(cameraRollKick) < 0.0005 { cameraRollKick = 0 }
            }
            if let hold = session.game.grapple {
                let release = DuelGame.Grapple.takedownTicks + DuelGame.Grapple.holdTicks
                let elapsed = hold.age >= release ? hold.age - release : hold.age - DuelGame.Grapple.takedownTicks
                if (0..<18).contains(elapsed) {
                    eye.position.y += sin(Float(elapsed) * 1.8) * 0.035 * (1 - Float(elapsed) / 18)
                }
            }
        }
        opticalFramingFailure = nil
        let viewTransform = simd_inverse(eye.simdWorldTransform)
        if isShadowArenaPerspective {
            opticalFOV.reset()
            camera.usesOrthographicProjection = false
            camera.projectionDirection = .vertical
            let fovPunch = reduceMotion ? 0.0 : min(1.0, combatCamera.fovPunchDegrees * 0.40)
            let baseFov = Double(cinematicFovOverride ?? 35.5)
            camera.fieldOfView = CGFloat(max(30.0, baseFov - fovPunch))
            camera.focusDistance = CGFloat(max(1.8, eye.position.z))
            if let fStop = cinematicDoFFStop {
                camera.fStop = fStop
            } else if camera.wantsDepthOfField {
                camera.fStop = 3.0
            }
        } else if stageAsset != nil {
            camera.fieldOfView = CGFloat(framing.verticalFieldOfView)
            if session.setup.originalWeapons {
                do {
                    cameraPoints.removeAll(keepingCapacity: true)
                    for actor in actors {
                        try actor.appendDisplayedCameraPoints(view: viewTransform, to: &cameraPoints)
                    }
                    // Reserve eight UIKit points on the shorter viewport axis,
                    // conservatively at least that much on the longer axis.
                    let shortSide = Double(min(bounds.width, bounds.height))
                    let inset = 1 - 2 * min(8, shortSide * 0.1) / shortSide
                    let requiredFOV = try DuelDisplayedSkinBounds.verticalFOV(
                        points: cameraPoints, aspect: aspect, minimum: framing.verticalFieldOfView,
                        near: camera.zNear, inset: inset)
                    // Fit the entire measured pose immediately. Contract only
                    // once per simulation frame, so weapon swings do not cause
                    // abrupt lens pumping or shrink on repeated layout calls.
                    camera.fieldOfView = CGFloat(opticalFOV.consume(
                        required: requiredFOV, frame: session.game.frame, aspect: aspect))
                    // Reuse the same conservative points and the final installed FOV.
                    // This does not change the camera, actor scale or touch geometry.
                    let rectangles = DuelDisplayedSkinBounds.artworkRectangles(
                        points: cameraPoints, size: bounds.size, verticalFieldOfView: Double(camera.fieldOfView))
                    session.updateCharacterOcclusion(rectangles, from: self)
                } catch {
                    // A missing/invalid skin envelope is NOT a successful fit.
                    // Retain the last wider lens rather than snapping to the
                    // narrow pair-only FOV; preserve the explicit failure and
                    // clear stale control occlusion until valid bounds return.
                    camera.fieldOfView = CGFloat(opticalFOV.retainedAfterFailedFit(
                        minimum: framing.verticalFieldOfView))
                    opticalFramingFailure = (error as? DuelDisplayedSkinBounds.Failure) ?? .unsupportedGeometry
                    session.updateCharacterOcclusion([], from: self)
                }
            } else {
                opticalFOV.reset()
            }
        } else {
            opticalFOV.reset()
            let zoomFactor = Double(1.0 - 0.24 * dramaticWeight)
            camera.orthographicScale = framing.orthographicScale * zoomFactor
        }
        for actor in actors { actor.updateSourceLighting(viewTransform) }
    }

    @objc private func interrupted() { guard !ended else { return }; session.pause() }
    @objc private func becameActive() {
        // A new view may be attached during the first foreground transition.
        // Start its clock when UIKit is active; an interrupted fight stays
        // paused until the player explicitly chooses Resume.
        if !session.paused { startClock() }
        prepareNetworkSceneIfMounted()
        prepareSourceMusicIfMounted()
    }
    private func startClock() {
        guard !ended, window != nil, !session.paused, UIApplication.shared.applicationState == .active, link == nil else { return }
        lastTime = nil; clock.reset(); clockCallbacks = 0; firstStepDelay = nil
        clockStartedAt = CACurrentMediaTime()
        rendersContinuously = triadRenderSurface == nil; isPlaying = triadRenderSurface == nil
        triadRenderSurface?.setPaused(false)
        if !session.setup.originalWeapons && !usesSyntheticPresentationResources {
            DuelOriginalSound.shared.setStageTheme(session.setup.stageTheme)
            DuelOriginalSound.shared.setActive(true)
            DuelAdaptiveBGM.shared.setStageTheme(session.setup.stageTheme)
            DuelAdaptiveBGM.shared.setMode(.battle, paused: false)
        }
        let target = DuelDisplayTarget(self)
        let driver = window?.windowScene?.screen.displayLink(withTarget: target, selector: #selector(DuelDisplayTarget.tick(_:))) ?? CADisplayLink(target: target, selector: #selector(DuelDisplayTarget.tick(_:)))
        driver.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        driver.add(to: .main, forMode: .common); link = driver; Self.activeClocks += 1
    }
    private func stopClock() {
        if link != nil { Self.activeClocks -= 1 }
        link?.invalidate(); link = nil; lastTime = nil; clock.reset()
        rendersContinuously = false; isPlaying = false
        triadRenderSurface?.setPaused(true)
        if !session.setup.originalWeapons {
            DuelOriginalSound.shared.setActive(false)
            DuelAdaptiveBGM.shared.setMode(.battle, paused: true)
        }
    }
    func shutdown(preparationFailure: PreparationFailure = .replaced) {
        guard !ended else { return }
        ended = true
        pendingUIAttachment = nil; uiAttachmentQueued = false
        pendingInitialSourcePresentation = nil; pendingPreparationAfterCommit = nil
        firstCommittedSourceIdentity = nil
        initialSourcePresentationIdentity = nil; initialSourcePresentation = DuelInitialSurfacePresentation()
        musicPreparationID = nil; musicPreparationFinished = true
        musicPreparingScene = nil; musicPreparedScene = nil; musicStageRoot = nil
        let invalidated = preparationInvalidated; preparationInvalidated = nil
        preparationOwner = nil; preparationCompletion = nil; preparingScene = nil; preparedMountChanged = nil
        preparationFinished = true
        #if DEBUG
        testingPrepare = nil; testingMusicPrepare = nil
        #endif
        stopClock()
        postProcess.detach(from: self)
        if !session.setup.originalWeapons {
            DuelOriginalSound.shared.setActive(false)
            DuelAdaptiveBGM.shared.setMode(.stopped)
        }
        session.renderPause = nil; session.didSimulateStep = nil; session.didReset = nil
        if session.driver == .offline {
            session.releaseOfflineWorld(self)
            session.clearInput()
        }
        originalVFX?.shutdown(); originalVFX = nil
        sourceEffects?.shutdown(); sourceEffects = nil
        weaponEffects?.shutdown(); weaponEffects = nil
        panguDiagnostics?.shutdown(); panguDiagnostics = nil
        triadSummons?.shutdown(); triadSummons = nil
        erlangCompanions?.shutdown(); erlangCompanions = nil
        serpentBottles?.shutdown(); serpentBottles = nil
        erlangHoundEffects?.shutdown(); erlangHoundEffects = nil
        erlangStompEffects?.shutdown(); erlangStompEffects = nil
        erlangSwordEffects?.shutdown(); erlangSwordEffects = nil
        erlangSkillEffects?.shutdown(); erlangSkillEffects = nil
        triadSourceEffects?.shutdown(); triadSourceEffects = nil
        triadSourceMorph?.shutdown(); triadSourceMorph = nil
        triadMorphOwner = nil; triadMorphTrigger = nil; triadMorphRequested = false
        triadSurfaceFrameDriver?.shutdown(); triadSurfaceFrameDriver = nil
        triadRenderSurface?.shutdown(); triadRenderSurface?.removeFromSuperview(); triadRenderSurface = nil
        triadMetalRenderer?.shutdown(); triadMetalRenderer = nil; delegate = nil
        NotificationCenter.default.removeObserver(self)
        // Break application ownership before clearing the SCNView reference.
        // Renderer/UIKit work may still finish after this method returns.
        // Disconnect the scene first and clear its camera last, then flush
        // pending node detachments before dropping the asset owners.
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        scene?.rootNode.childNodes.forEach { $0.removeFromParentNode() }
        scene = nil
        pointOfView = nil
        SCNTransaction.commit()
        SCNTransaction.flush()
        verifiedEffectsRoot = nil; verifiedStageRoot = nil
        sunbeamNodes.removeAll(); stagePracticalLights.removeAll()
        actors.removeAll(); characterAsset = nil; characterAssets.removeAll(); originalAssets.removeAll(); weaponAssets.removeAll(); cascadeurAssets.removeAll(); shogunCompanions.removeAll(); spiritWolves.removeAll(); spiritOwls.removeAll(); stigmataHalos.removeAll(); legionChains.removeAll(); monkeyPillars.removeAll(); stageAsset = nil; bolts.removeAll(); hurtNodes.removeAll(); attackNodes.removeAll(); slamRing = nil; hitSpark = nil
        // Report the renderer's precise reason after releasing its resources,
        // before the terminal session signal can report generic invalidation.
        session.releaseSourceMusicWorld(self)
        invalidated?(preparationFailure)
        if session.driver == .externalAuthoritative { session.pause() }
    }
    fileprivate func tick(_ timestamp: Double) {
        guard !ended, !session.paused else { return }
        clockCallbacks += 1
        guard let previous = lastTime else { lastTime = timestamp; return }
        lastTime = timestamp
        let elapsed = min(0.1, max(0, timestamp - previous))
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let isShadowCinematic = !session.setup.originalWeapons && !usesSyntheticPresentationResources && !reduceMotion

        // Stage 1: Crisp 0.90s Round Intro (holds AI for first 0.45s so player is never hit during transition; skippable on input!)
        if isShadowCinematic && session.setup.mode == .versus {
            let roundNum = session.game.wins[0] + session.game.wins[1] + 1
            if (session.game.frame == 0 && !introActive && introElapsed == 0) || roundNum != lastRoundNumber {
                lastRoundNumber = roundNum
                introActive = true
                introElapsed = 0
                session.cinematicBanner = "第 \(roundNum) 回合"
                DuelOriginalSound.shared.play(.roundGong, volume: 0.72, pan: 0, pitchJitter: 0.02)
            }
            if introActive {
                if session.hasLocalPhysicalInput {
                    introActive = false
                    introElapsed = 0.90
                    session.cinematicBanner = ""
                } else {
                    introElapsed += elapsed
                    if introElapsed >= 0.50 && introElapsed < 0.88 {
                        if session.cinematicBanner != "交锋！" {
                            session.cinematicBanner = "交锋！"
                        }
                    } else if introElapsed >= 0.90 {
                        introActive = false
                        session.cinematicBanner = ""
                    }
                }
            }
        } else if !session.cinematicBanner.isEmpty && !koCinematicActive {
            session.cinematicBanner = ""
        }

        if dramaticZoomTicks > 0 {
            dramaticZoomTicks -= 1
            if dramaticZoomTicks == 0 {
                ultimateMicroCloseup = false
                if session.ultimateFlashColor != nil { session.ultimateFlashColor = nil }
            }
        }
        if !session.setup.originalWeapons && !reduceMotion {
            if session.setup.mode == .tutorial && session.prologueState.slowMoParryPromptActive {
                slowMoTargetScale = min(slowMoTargetScale, 0.28)
                slowMoTicks = max(slowMoTicks, 4)
            }
            if slowMoTicks > 0 {
                slowMoTicks -= 1
                visualTimeScale += (slowMoTargetScale - visualTimeScale) * 0.38
            } else {
                visualTimeScale += (1.0 - visualTimeScale) * 0.24
                if abs(1.0 - visualTimeScale) < 0.015 {
                    visualTimeScale = 1.0
                    slowMoTargetScale = 0.38
                }
            }
        } else {
            slowMoTicks = 0
            visualTimeScale = 1.0
        }

        // Stage 2: Authentic SF4 Round-Finish 0.22x Slow-Mo KO on .roundBreak (every round feels cinematic!)
        if case .roundBreak(let winner, _) = session.game.phase {
            let breakKey = session.game.wins[0] * 10 + session.game.wins[1]
            if isShadowCinematic && breakKey != lastRoundBreakRound {
                lastRoundBreakRound = breakKey
                slowMoTargetScale = 0.22
                slowMoTicks = max(slowMoTicks, 32)
                visualTimeScale = 0.22
                if let w = winner, session.game.fighters.indices.contains(w) {
                    dramaticFocusX = Float(session.game.fighters[w].x) / 1000
                    dramaticFocusY = 1.05
                    dramaticZoomTicks = max(dramaticZoomTicks, 34)
                }
                postProcess.triggerImpact(chroma: 0.78, flash: 0.52, vignette: 0.52, tint: .gold)
                DuelOriginalSound.shared.play(.koFinishBoom, volume: 0.88, pan: 0, pitchJitter: 0.02)
                DuelHapticsEngine.shared.play(.koFinishSlam, intensity: 0.92)
                DuelAdaptiveBGM.shared.triggerDucking(duration: 1.0)
            }
        }

        // Stage 3: Match KO Finish — 0.85s continuous 0.22x Slow-Mo Collapse + 1.60s 3/4 Winner Victory Orbit (2.45s total!)
        if case .matchOver(let winner) = session.game.phase {
            if isShadowCinematic {
                if !koCinematicActive {
                    koCinematicActive = true
                    koCinematicElapsed = 0
                    koWinnerIndex = winner
                    koVisualTick = session.animationTick
                    koVisualSubTick = Double(session.animationTick)
                    visualTimeScale = 0.22
                    session.cinematicBanner = "决胜 · K.O.!"
                    session.koResultReady = false
                    postProcess.triggerImpact(chroma: 0.90, flash: 0.62, vignette: 0.58, tint: .gold)
                    DuelOriginalSound.shared.play(.koFinishBoom, volume: 0.98, pan: 0, pitchJitter: 0.01)
                    DuelHapticsEngine.shared.play(.koFinishSlam, intensity: 1.0)
                    DuelAdaptiveBGM.shared.triggerDucking(duration: 1.6)
                }
                koCinematicElapsed += elapsed
                if koCinematicElapsed < 0.85 {
                    // Continuously step visual animation at true 0.22x slow-motion so the loser collapses fluidly!
                    koVisualSubTick += elapsed * 60.0 * 0.22
                    koVisualTick = Int(koVisualSubTick)
                } else {
                    koVisualSubTick += elapsed * 60.0
                    koVisualTick = Int(koVisualSubTick)
                    if !session.cinematicBanner.isEmpty { session.cinematicBanner = "" }
                }
                if koCinematicElapsed >= 1.85 && !session.koResultReady {
                    session.koResultReady = true
                }
                drawState()
                if koCinematicElapsed >= 2.45 {
                    koCinematicActive = false
                    session.cinematicBanner = ""
                    session.koResultReady = true
                    stopClock()
                }
                return
            } else {
                session.koResultReady = true
                stopClock()
                return
            }
        }

        let holdingOpeningIntro = introActive && introElapsed < 0.45 && session.game.frame < 2
        let steps: Int
        if holdingOpeningIntro {
            clock.reset()
            steps = 0
            currentSubframeAlpha = 1.0
        } else {
            // Never compound slow-motion on top of hitStop! Let hitStop tick cleanly at 1.0x 60Hz
            // so a 7f impact freeze stays a crisp 116ms punch instead of stalling 350-500ms!
            let effectiveTimeScale = session.game.hitStop > 0 ? 1.0 : visualTimeScale
            // Snap tiny 60Hz VSync jitter (14.5ms..19.0ms) to exact 1/60s to eliminate 0-step/2-step sawtooth judder,
            // and cap catch-up to <=2 steps per frame so a single OS hitch never cascades into a 6-step stutter burst!
            let snappedElapsed = (effectiveTimeScale >= 0.99 && elapsed >= 0.0145 && elapsed <= 0.0190)
                ? (1.0 / 60.0)
                : min(2.05 / 60.0, elapsed)
            let scaledElapsed = snappedElapsed * effectiveTimeScale
            steps = min(2, clock.consume(seconds: scaledElapsed))
            if !session.setup.originalWeapons && !reduceMotion && effectiveTimeScale < 0.99 {
                currentSubframeAlpha = Float(min(1.0, max(0.0, clock.accumulator * 60.0)))
            } else {
                // At steady 1:1 60Hz simulation+render, snap alpha to 1.0 so prev/curr never judders back a tick!
                currentSubframeAlpha = 1.0
            }
        }
        if steps > 0, firstStepDelay == nil, let started = clockStartedAt {
            firstStepDelay = max(0, timestamp - started)
        }
        let cpuStart = CACurrentMediaTime()
        if steps > 0 {
            // Batch any SceneKit VFX node mutations triggered inside session.advance() callbacks under disableActions!
            SCNTransaction.begin(); SCNTransaction.disableActions = true
            for _ in 0..<steps {
                if session.game.hitStop > 0 { frozenStepCount += 1 }
                session.advance()
            }
            SCNTransaction.commit()
        }
        let simulationEnd = CACurrentMediaTime()
        drawState()
        if session.driver == .offline, !ended, session.loadError == nil,
           initialSourcePresentation.attempts > 0, let scene, let surface = triadRenderSurface,
           firstCommittedSourceIdentity != sourcePreparationIdentity(scene: scene, surface: surface) {
            _ = sourcePreparationMayStart(scene: scene)
        }
        let drawingEnd = CACurrentMediaTime()
        cpuSamples.append((simulationEnd - cpuStart, drawingEnd - simulationEnd))
        if case .matchOver = session.game.phase, !isShadowCinematic {
            session.koResultReady = true
            stopClock()
        }
        sampleCount += 1
        if elapsed > 0.025 { slowCallbacks += 1 }
        if intervals.count < 1200 { intervals.append(elapsed) }
        else { intervals[intervalCursor] = elapsed; intervalCursor = (intervalCursor + 1) % 1200 }
        if timestamp - lastReport >= 1 {
            lastReport = timestamp
            let sorted = intervals.sorted(), p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))] * 1000
            func cpuP95(_ values: [Double]) -> Double {
                let sorted = values.sorted()
                return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))] * 1000
            }
            let detail = String(format: "\n逻辑CPU p95 %.1f ms · 画面CPU p95 %.1f ms · 命中停顿步 %d\n渲染 %.0f×%.0f · AA %d",
                cpuP95(cpuSamples.map(\.simulation)), cpuP95(cpuSamples.map(\.drawing)), frozenStepCount,
                bounds.width * contentScaleFactor, bounds.height * contentScaleFactor, antialiasingMode.rawValue)
            cpuSamples.removeAll(keepingCapacity: true); frozenStepCount = 0
            session.metrics(String(format: "刷新回调 p95 %.1f ms · 慢回调 %d/%d\n内存 %.0f MB · 热状态 %d · 丢弃补步 %.2f s",
                p95, slowCallbacks, sampleCount, Self.memoryMB(), ProcessInfo.processInfo.thermalState.rawValue, clock.droppedSeconds) + detail)
        }
    }
    private func syncSquadActorsIfNeeded() {
        guard !session.setup.originalWeapons, !usesSyntheticPresentationResources,
              let root = scene?.rootNode,
              actors.count == session.game.fighters.count,
              actorHeroes.count == session.game.fighters.count else { return }
        for i in 0..<actors.count {
            let desiredHero = session.game.fighters[i].hero
            guard actorHeroes[i] != desiredHero else { continue }
            actors[i].root.removeFromParentNode()
            if cascadeurAssets[desiredHero] == nil,
               let loaded = DuelCascadeurCharacterAsset.loadBundled(for: desiredHero) {
                cascadeurAssets[desiredHero] = loaded
            }
            let nextActor = DuelActor(
                hero: desiredHero,
                asset: characterAssets[desiredHero],
                originalAsset: originalAssets[desiredHero],
                weaponAsset: weaponAssets[desiredHero],
                cascadeurAsset: cascadeurAssets[desiredHero]
            )
            nextActor.root.name = "duel.actor.\(i)"
            actors[i] = nextActor
            actorHeroes[i] = desiredHero
            root.addChildNode(nextActor.root)

            // Hide outgoing hero props and attach incoming hero props cleanly.
            shogunCompanions[i]?.root.isHidden = session.game.shogunState(i) == nil
            legionChains[i]?.root.isHidden = session.game.legionKingState(i) == nil
            monkeyPillars[i]?.root.isHidden = session.game.monkeyKingState(i) == nil
            if session.game.shogunState(i) != nil, shogunCompanions[i] == nil {
                let companion = DuelShogunCompanionNode()
                companion.root.name = "duel.shogun.companion.\(i)"
                shogunCompanions[i] = companion
                root.addChildNode(companion.root)
            }
            if session.game.legionKingState(i) != nil, legionChains[i] == nil {
                let chain = DuelLegionChainNode()
                chain.root.name = "duel.legion.chain.\(i)"
                chain.root.isHidden = true
                legionChains[i] = chain
                root.addChildNode(chain.root)
            }
            if session.game.monkeyKingState(i) != nil, monkeyPillars[i] == nil {
                let pillar = DuelMonkeyPillarNode()
                pillar.root.name = "duel.monkey.pillar.\(i)"
                pillar.root.isHidden = true
                monkeyPillars[i] = pillar
                root.addChildNode(pillar.root)
            }
        }
    }

    func drawState() {
        guard !ended, scene != nil else { return }
        SCNTransaction.begin(); SCNTransaction.disableActions = true
        syncSquadActorsIfNeeded()
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let hitStop = session.game.hitStop
        let subframeAlpha: Float = (!session.setup.originalWeapons && !reduceMotion) ? currentSubframeAlpha : 1.0
        let activeFrame = koCinematicActive ? koVisualTick : session.animationTick
        for i in 0..<actors.count {
            let fighter = session.game.fighters[i]
            // Refined high-frequency damped micro-tremor during hit-stop (smooth at 120Hz ProMotion,
            // never a jarring ±4.4cm square-wave left/right teleport).
            let isVictimInImpact = fighter.flash > 0 && (fighter.stun > 0 || fighter.knockdown > 0)
            let isAttackerInHeavyImpact = !isVictimInImpact && fighter.attack != nil && hitStop >= 7
            let shiverAmp: Float = isVictimInImpact
                ? min(0.018, 0.005 + 0.0018 * Float(hitStop))
                : (isAttackerInHeavyImpact ? 0.003 : 0)
            let shiver: Float = (!reduceMotion && hitStop > 0 && shiverAmp > 0)
                ? Float(sin(CACurrentMediaTime() * 145.0)) * shiverAmp
                : 0
            let opp = session.game.fighters[1 - i]
            let oppWorldPos = SIMD3<Float>(Float(opp.x) / 1000.0, Float(opp.y) / 1000.0 + 1.38, 0)
            actors[i].pose(fighter, frame: activeFrame, grapple: session.game.grapple, index: i, phase: session.game.phase, shadow: session.game.weaponFight?.shadowVisual(i),
                           sourceTrailActive: sourceWeaponSkinsEnabled && session.game.weaponFight?.weaponTrailIsActive(i) == true,
                           sourceTrailEnabled: sourceWeaponSkinsEnabled,
                           shogun: session.game.shogunState(i),
                           arenaKit: session.game.arenaKitStates.indices.contains(i) ? session.game.arenaKitStates[i] : nil,
                           hitStopShiverX: shiver,
                           subframeAlpha: subframeAlpha,
                           hitStop: hitStop,
                           opponentWorldPos: oppWorldPos)
            if let companion = shogunCompanions[i], let shogun = session.game.shogunState(i) {
                companion.pose(shogun, frame: session.animationTick)
            }
            if let wolf = spiritWolves[i], let nonna = session.game.nonnaState(i) {
                wolf.pose(nonna, frame: session.animationTick)
            }
            if let owl = spiritOwls[i], let nonna = session.game.nonnaState(i) {
                owl.pose(nonna, frame: session.animationTick)
            }
            if let halo = stigmataHalos[i], let inq = session.game.inquisitorState(i) {
                if inq.hasStigmataOnOpponent {
                    let target = session.game.fighters[1 - i]
                    halo.isHidden = false
                    halo.position = SCNVector3(Float(target.x) / 1000, Float(target.y) / 1000 + 2.06 + sin(Float(session.animationTick) * 0.14) * 0.04, 0.14)
                    halo.simdOrientation = simd_quatf(angle: -Float.pi / 2 + 0.34, axis: SIMD3<Float>(1, 0, 0)) *
                        simd_quatf(angle: Float(session.animationTick) * 0.08, axis: SIMD3<Float>(0, 0, 1))
                } else {
                    halo.isHidden = true
                }
            }
            if let chain = legionChains[i], let lk = session.game.legionKingState(i) {
                let fallbackHand = SIMD3<Float>(Float(fighter.x) / 1000 + Float(fighter.facing) * 0.38, Float(fighter.y) / 1000 + 1.24, 0.10)
                let handPos = actors[i].leftHandWorldPosition(fallback: fallbackHand)
                let targetFighter = session.game.fighters[1 - i]
                chain.pose(lk, origin: handPos, facing: fighter.facing, target: targetFighter, frame: session.animationTick)
            }
            if let pillar = monkeyPillars[i], let mk = session.game.monkeyKingState(i) {
                pillar.pose(mk, frame: session.animationTick)
            }
            // Debug hurt boxes resample every source hurt capsule. Leave that
            // work to combat unless the player actually wants to display them.
            if session.showBoxes && session.game.fighters[i].knockdown == 0 && session.game.grapple == nil {
                place(hurtNodes[i], box: session.game.hurtBox(i))
            } else if !hurtNodes[i].isHidden {
                hurtNodes[i].isHidden = true
            }
            if session.showBoxes, let box = session.game.attackBox(i) {
                place(attackNodes[i], box: box)
            } else if !attackNodes[i].isHidden {
                attackNodes[i].isHidden = true
            }
        }
        // Subtle anti-clipping Z-plane separation when fighters overlap tightly or one is knocked down.
        if !session.setup.originalWeapons && actors.count >= 2 && session.game.fighters.count >= 2 {
            let f0 = session.game.fighters[0]
            let f1 = session.game.fighters[1]
            let distMm = abs(f0.x - f1.x)
            let overlapWeight: Float = (f0.knockdown > 0 || f1.knockdown > 0)
                ? 1.0
                : max(0.0, min(1.0, Float(720 - distMm) / 420.0))
            if overlapWeight > 0.01 {
                let zSep: Float = 0.14 * overlapWeight
                if f0.knockdown > 0 && f1.knockdown == 0 {
                    actors[0].root.position.z = -zSep
                    actors[1].root.position.z = zSep * 0.45
                } else if f1.knockdown > 0 && f0.knockdown == 0 {
                    actors[0].root.position.z = zSep * 0.45
                    actors[1].root.position.z = -zSep
                } else {
                    actors[0].root.position.z = zSep * 0.55
                    actors[1].root.position.z = -zSep * 0.55
                }
            } else {
                actors[0].root.position.z = 0
                actors[1].root.position.z = 0
            }
        }
        if let hold = session.game.grapple {
            actors[hold.attacker].connectWrist(to: actors[1 - hold.attacker], hold: hold)
        }
        updateSourceMorph(session.game.weaponFight)
        // SceneKit and source FX must observe this same final camera. Moving
        // it after making source packets would separate effects from bodies.
        updateCameraFraming()
        if let fight = session.game.weaponFight {
            panguDiagnostics?.draw(fight.panguPresentation, visible: session.showBoxes,
                                   fighting: fight.phase == .fighting)
            triadSummons?.draw(fight.triadPresentation, fighting: fight.phase == .fighting)
            erlangCompanions?.draw(fight)
            serpentBottles?.draw(fight)
            if let renderer = triadMetalRenderer, let cameraNode = pointOfView,
               let camera = cameraNode.camera, bounds.width > 0, bounds.height > 0 {
                do {
                    let projection = try DuelTriadMetalRenderer.cameraProjection(camera, viewportSize: bounds.size)
                    var additional = try erlangHoundEffects?.draw(fight,
                        cameraTransform: cameraNode.simdWorldTransform, projection: projection) ?? []
                    let stomp = try erlangStompEffects?.draw(fight,
                        cameraTransform: cameraNode.simdWorldTransform, projection: projection) ?? []
                    let offset = (additional.map { $0.order.emitter }.max() ?? -1) + 1
                    additional += stomp.map { .init(draw: $0.draw, order: $0.ordering(rebasedBy: offset)) }
                    let swords = try erlangSwordEffects?.draw(fight,
                        cameraTransform: cameraNode.simdWorldTransform, projection: projection) ?? []
                    let swordOffset = (additional.map { $0.order.emitter }.max() ?? -1) + 1
                    additional += swords.map { .init(draw: $0.draw, order: $0.ordering(rebasedBy: swordOffset)) }
                    let skills = try erlangSkillEffects?.draw(fight,
                        cameraTransform: cameraNode.simdWorldTransform, projection: projection,
                        orthographic: camera.usesOrthographicProjection) ?? []
                    let skillOffset = (additional.map { $0.order.emitter }.max() ?? -1) + 1
                    additional += skills.map { .init(draw: $0.draw, order: $0.ordering(rebasedBy: skillOffset)) }
                    let packets = try triadSourceEffects?.draw(fight, cameraTransform: cameraNode.simdWorldTransform,
                        projection: projection, additionalPackets: additional) ?? DuelSourceParticlePacket.sorted(additional)
                    let format = DuelTriadRenderSurface.format(samples: antialiasingMode == .none ? 1 : 2)
                    try renderer.submit(.init(format: format, draws: packets))
                } catch { triadPreparationFailure = String(describing: error); renderer.clear(); session.characterFailed() }
            }
        }
        slamRing?.isHidden = true
        // Smooth SF4 Monochrome Ink Shadow World & radiant form atmosphere transitions!
        let anyCataclysm = (0..<session.game.fighters.count).contains { session.game.shogunState($0)?.isCataclysm == true }
        let anyLightForm = (0..<session.game.fighters.count).contains {
            session.game.inquisitorState($0)?.isInFormOfLight == true ||
            session.game.monkeyKingState($0)?.hasHeavenlyAura == true
        }
        let anyFlameForm = (0..<session.game.fighters.count).contains { session.game.nonnaState($0)?.isInFlameForm == true }
        let anyShadow = (0..<session.game.fighters.count).contains { i in
            let move = session.game.fighters[i].attack?.move
            let activeShadowSkill = move == .emperorBeastShadowJump || move == .legionShadowForward || move == .legionShadowDown
            return session.game.shogunState(i)?.isInShadow == true ||
                session.game.midnightState(i)?.isInShadowForm == true ||
                (session.game.emperorState(i)?.transformBurstTicks ?? 0) > 0 ||
                (session.game.legionKingState(i)?.reviveAnimTicks ?? 0) > 0 ||
                activeShadowSkill
        }
        if !session.setup.originalWeapons && !usesSyntheticPresentationResources {
            let targetShadow: Float = (anyShadow || anyCataclysm) ? 1.0 : 0.0
            let targetLight: Float = (anyLightForm && !anyShadow && !anyCataclysm) ? 1.0 : 0.0
            let targetFlame: Float = (anyFlameForm && !anyShadow && !anyCataclysm) ? 1.0 : 0.0
            atmosphereShadowBlend += (targetShadow - atmosphereShadowBlend) * 0.14
            atmosphereLightBlend += (targetLight - atmosphereLightBlend) * 0.14
            atmosphereFlameBlend += (targetFlame - atmosphereFlameBlend) * 0.14
            if abs(targetShadow - atmosphereShadowBlend) < 0.002 { atmosphereShadowBlend = targetShadow }
            if abs(targetLight - atmosphereLightBlend) < 0.002 { atmosphereLightBlend = targetLight }
            if abs(targetFlame - atmosphereFlameBlend) < 0.002 { atmosphereFlameBlend = targetFlame }

            let atmosphereDirty = abs(atmosphereShadowBlend - lastAppliedShadowBlend) > 0.001 ||
                abs(atmosphereLightBlend - lastAppliedLightBlend) > 0.001 ||
                abs(atmosphereFlameBlend - lastAppliedFlameBlend) > 0.001 ||
                anyCataclysm != lastAppliedCataclysm ||
                isCastingDisplay != lastAppliedCasting
            if atmosphereDirty {
                lastAppliedShadowBlend = atmosphereShadowBlend
                lastAppliedLightBlend = atmosphereLightBlend
                lastAppliedFlameBlend = atmosphereFlameBlend
                lastAppliedCataclysm = anyCataclysm
                lastAppliedCasting = isCastingDisplay

                let s = CGFloat(atmosphereShadowBlend)
                let l = CGFloat(atmosphereLightBlend)
                let fl = CGFloat(atmosphereFlameBlend)
                let formPeak = max(atmosphereShadowBlend, max(atmosphereLightBlend, atmosphereFlameBlend))

                // Keep atmospheric twilight-indigo mountain depth during Shadow Form (never crush to a dead-black void!).
                let baseSky = Self.stageBaseSkyRGB(for: session.setup.stageTheme)
                let stagePalette = Self.combatLightPalette(for: session.setup.stageTheme)
                let r = baseSky.r * (1 - s * 0.62) + l * 0.12 - fl * 0.12 + (anyCataclysm ? s * 0.14 : 0)
                let g = baseSky.g * (1 - s * 0.58) + l * 0.04 - fl * 0.26
                let b = baseSky.b * (1 - s * 0.36) - l * 0.12 - fl * 0.30
                let skyColor = UIColor(red: max(0.11, min(0.88, r)),
                                       green: max(0.14, min(0.88, g)),
                                       blue: max(0.24, min(0.88, b)),
                                       alpha: 1)
                backgroundColor = skyColor
                scene?.background.contents = skyColor
                scene?.fogColor = skyColor
                scene?.fogStartDistance = CGFloat(20.0 - atmosphereShadowBlend * 6.0)
                scene?.fogEndDistance = CGFloat(68.0 - atmosphereShadowBlend * 22.0)

                // Never swap lightingEnvironment.contents mid-fight (triggers 580ms Metal IBL baking hitch!);
                // smoothly modulate IBL intensity + twilight rim/key lights instead for zero-stutter Shadow World.
                scene?.lightingEnvironment.intensity = CGFloat(1.26 - 0.54 * atmosphereShadowBlend + 0.16 * atmosphereLightBlend)

                ambientLightNode?.light?.intensity = stagePalette.ambientIntensity * CGFloat(1.0 - 0.48 * atmosphereShadowBlend + 0.18 * atmosphereLightBlend)
                headAmbientLightNode?.light?.intensity = CGFloat(105 - atmosphereShadowBlend * 26 + atmosphereLightBlend * 16)
                keyLightNode?.light?.intensity = stagePalette.keyIntensity * CGFloat(1.0 - 0.54 * atmosphereShadowBlend + 0.12 * atmosphereLightBlend)
                headKeyLightNode?.light?.intensity = CGFloat(620 - atmosphereShadowBlend * 160 + atmosphereLightBlend * 85)
                headFillLightNode?.light?.intensity = CGFloat(190 - atmosphereShadowBlend * 48 + atmosphereLightBlend * 28)
                fillLightNode?.light?.intensity = stagePalette.fillIntensity * CGFloat(1.0 - 0.42 * atmosphereShadowBlend + 0.12 * atmosphereLightBlend)
                if let rim = rimLightNode?.light {
                    rim.intensity = stagePalette.rimIntensity + CGFloat(atmosphereShadowBlend * 1550 + atmosphereLightBlend * 320)
                    var rr: CGFloat = 0.62, rg: CGFloat = 0.84, rb: CGFloat = 1.0, ra: CGFloat = 1.0
                    stagePalette.rimColor.getRed(&rr, green: &rg, blue: &rb, alpha: &ra)
                    rim.color = UIColor(
                        red: rr * (1 - s) + (anyCataclysm ? 0.95 : 0.16) * s,
                        green: rg * (1 - s) + (anyCataclysm ? 0.24 : 0.84) * s,
                        blue: anyCataclysm ? (rb * (1 - s) + 0.22 * s) : (rb * (1 - s) + 1.0 * s),
                        alpha: 1
                    )
                }
                let beamOpacity = CGFloat(max(0, 1 - atmosphereShadowBlend * 1.35))
                for beam in sunbeamNodes {
                    beam.opacity = beamOpacity
                }
                let practicalScale = CGFloat(1.0 - 0.65 * atmosphereShadowBlend)
                for entry in stagePracticalLights {
                    entry.node.light?.intensity = entry.baseIntensity * practicalScale
                }

                let perfProfileForBloom = DuelPerformanceGovernor.shared.profile
                let metalPostFXActive = !isCastingDisplay && perfProfileForBloom.allowsCinematicPostFX
                if let cam = pointOfView?.camera, cam.wantsHDR {
                    // Keep saturation grounded (~0.96 daylight, ~0.52 Shadow World) so forged steel & electric cyan skills pop!
                    cam.saturation = CGFloat(0.96 - 0.44 * atmosphereShadowBlend + 0.08 * atmosphereLightBlend + 0.12 * atmosphereFlameBlend)
                    cam.contrast = CGFloat(0.12 + 0.14 * atmosphereShadowBlend + 0.05 * atmosphereLightBlend)
                    cam.exposureOffset = CGFloat(-0.05 - 0.10 * atmosphereShadowBlend + 0.04 * atmosphereLightBlend)
                    cam.vignettingIntensity = CGFloat(0.14 + 0.22 * formPeak)
                    // Zero double-bloom haze when our thresholded Metal ACES bloom pass is active!
                    cam.bloomIntensity = (isCastingDisplay || metalPostFXActive) ? 0.0 : CGFloat(0.10 + 0.16 * formPeak)
                }
            }
            let perfProfile = DuelPerformanceGovernor.shared.profile
            if lastAppliedPerfTier != perfProfile.tier {
                lastAppliedPerfTier = perfProfile.tier
                updateDisplayRenderBudget()
            }
            postProcess.step(on: self, allowPostFX: !isCastingDisplay && perfProfile.allowsCinematicPostFX)
            let desiredFPS = isCastingDisplay ? 60 : perfProfile.preferredFramesPerSecond
            if preferredFramesPerSecond != desiredFPS {
                preferredFramesPerSecond = desiredFPS
            }
            let matchPoint = session.game.wins.contains(1) ||
                session.game.fighters.enumerated().contains { idx, fighter in
                    fighter.health * 10 < session.game.maximumHealth(idx) * 3
                }
            if abs(atmosphereShadowBlend - lastBGMShadowBlend) > 0.03 || matchPoint != lastBGMMatchPoint {
                lastBGMShadowBlend = atmosphereShadowBlend
                lastBGMMatchPoint = matchPoint
                DuelAdaptiveBGM.shared.updateCombatMood(shadowBlend: atmosphereShadowBlend, intense: matchPoint ? 1.0 : 0.0)
            }
        }
        for i in 0..<session.game.fighters.count {
            if originalVFX == nil, let shogun = session.game.shogunState(i), shogun.cataclysmPulseTicks > 0, let ring = slamRing {
                let t = Float(18 - shogun.cataclysmPulseTicks) / 18
                let scale = 0.65 + 2.6 * max(0, t)
                ring.isHidden = false
                ring.geometry?.firstMaterial?.multiply.contents = shogun.isCataclysm ? UIColor.systemRed : UIColor.systemPurple
                ring.opacity = CGFloat(max(0, 1 - t))
                ring.position = SCNVector3(Float(session.game.fighters[i].x) / 1000, 0.05, 0)
                ring.scale = SCNVector3(scale, scale, 1)
            }
        }
        // Read-only sampling: repeated draws, layout, and skipped display
        // frames cannot speed up tracking or drain a confirmed impact.
        if originalVFX == nil, let hold = session.game.grapple {
            let release = DuelGame.Grapple.takedownTicks + DuelGame.Grapple.holdTicks
            let elapsed = hold.age >= release ? hold.age - release : hold.age - DuelGame.Grapple.takedownTicks
            if (0..<18).contains(elapsed), let ring = slamRing {
                let t = Float(elapsed) / 18, scale = 0.55 + 1.85 * t
                ring.isHidden = false; ring.opacity = CGFloat(1 - t)
                ring.geometry?.firstMaterial?.multiply.contents = UIColor.systemOrange
                ring.position = SCNVector3(Float(session.game.fighters[1 - hold.attacker].x) / 1000, 0.04, 0)
                ring.scale = SCNVector3(scale, scale, 1)
            }
        }
        if let spark = hitSpark {
            if hitSparkAge < 10 {
                let t = Float(hitSparkAge) / 10
                spark.isHidden = false
                spark.opacity = CGFloat(1 - t)
                let s = 0.6 + 1.9 * t
                spark.scale = SCNVector3(s, s, s)
            } else {
                spark.isHidden = true
            }
        }
        originalVFX?.sampleBladeTrails(game: session.game, tick: activeFrame, bladeSegments: actors.map { $0.bladeWorldSegments() })
        originalVFX?.updateAuras(session.game)
        let alive = Set(session.game.projectiles.map(\.id))
        for id in Array(bolts.keys) where !alive.contains(id) { bolts.removeValue(forKey: id)?.removeFromParentNode() }
        for projectile in session.game.projectiles {
            let node: SCNNode
            if let existing = bolts[projectile.id] { node = existing }
            else {
                switch projectile.kind {
                case .emperorShadowDart:
                    node = DuelOriginalVFX.makeEmperorShadowDartNode()
                case .shadowKunai:
                    node = DuelOriginalVFX.makeShadowKunaiNode()
                default:
                    node = DuelOriginalVFX.makeSalvationPillarNode()
                }
                bolts[projectile.id] = node; scene?.rootNode.addChildNode(node)
            }
            if projectile.kind == .shadowKunai || projectile.kind == .emperorShadowDart {
                node.position = SCNVector3(Float(projectile.x) / 1000, 1.24, 0.16)
                node.eulerAngles = SCNVector3(Float(session.animationTick) * 0.42,
                                              projectile.direction > 0 ? 0 : .pi, 0)
            } else {
                node.position = SCNVector3(Float(projectile.x) / 1000, 1.35, 0.12)
            }
        }
        SCNTransaction.commit()
        if let frameDriver = triadSurfaceFrameDriver {
            do {
                try frameDriver.drawFrame(tick: session.game.weaponFight?.triadPresentation.liveTick ?? session.animationTick,
                    pointOfView: pointOfView, samples: antialiasingMode == .none ? 1 : 2)
            } catch { triadPreparationFailure = String(describing: error); triadMetalRenderer?.clear(); session.characterFailed() }
        }
    }
    private func triggerDramaticFocus(fighter: DuelGame.Fighter, zoomTicks: Int, slowTicks: Int,
                                      slowScale: Double = 0.38, isUltimate: Bool = false, flashColor: Color? = nil) {
        guard !session.setup.originalWeapons, !UIAccessibility.isReduceMotionEnabled else { return }
        dramaticFocusX = Float(fighter.x) / 1000
        dramaticFocusY = max(0.88, Float(fighter.y) / 1000 + 1.08)
        if zoomTicks >= dramaticZoomTicks || isUltimate {
            dramaticZoomDuration = max(1, zoomTicks)
            dramaticZoomTicks = max(dramaticZoomTicks, zoomTicks)
        }
        if isUltimate {
            ultimateMicroCloseup = true
            if let flashColor { session.ultimateFlashColor = flashColor }
        }
        // Crisp 4-6 tick SF4 tactical micro slow-mo for Counter-Hits / Perfect Parries / Guard Breaks / Crits,
        // and fuller dramatic slow-mo for ultimates.
        if slowTicks > 0 {
            let cappedTicks = isUltimate ? slowTicks : min(slowTicks, 6)
            let effectiveScale = isUltimate ? slowScale : max(0.38, slowScale)
            slowMoTargetScale = min(slowMoTargetScale, effectiveScale)
            slowMoTicks = max(slowMoTicks, cappedTicks)
        }
    }

    private func consumeFeedback(_ game: DuelGame, tick: Int) {
        guard !ended, game.fighters.count == 2 else { return }
        let impacts: [DuelCombatCamera.Impact]
        if let weaponContacts = game.weaponFight?.contacts {
            impacts = weaponContacts.map { contact in
                DuelCombatCamera.Impact(kind: contact.kind == .block ? .block : contact.heavy ? .heavy : .light,
                                        direction: contact.direction)
            }
        } else {
            originalVFX?.consumeStep(game, tick: tick)
            hitSparkAge = min(99, hitSparkAge + 1)
            let sound = DuelOriginalSound.shared
            // Swing whoosh, footsteps, roll cloth rustle & effort vocal formant cues
            for i in 0..<2 {
                let f = game.fighters[i]
                let pan = DuelOriginalSound.stereoPan(forArenaX: f.x)
                if f.walking && f.y == 0 && f.attack == nil && f.stun == 0 && tick - lastFootstepTick[i] >= 17 {
                    lastFootstepTick[i] = tick
                    sound.play(.footstepStone, volume: 0.24, pan: pan, pitchJitter: 0.06)
                }
                if let attack = f.attack {
                    let key = "\(attack.move.rawValue):\(tick - attack.age)"
                    let data = DuelGame.data(attack.move, hero: f.hero, chargeTicks: attack.chargeTicks, ruleset: game.ruleset)
                    if lastWarnAttackKeys[i] != key,
                       DuelOriginalVFX.unblockableStartupProgress(game, fighter: i) != nil {
                        lastWarnAttackKeys[i] = key
                        sound.play(.unblockableWarn, volume: 0.62, pan: pan, pitchJitter: 0.02)
                    }
                    if attack.age >= max(0, data.startup - 2) && lastAudioAttackKeys[i] != key {
                        lastAudioAttackKeys[i] = key
                        switch attack.move {
                        case .kick, .kickForward, .kickUp, .kickDown, .kickBack, .wakeupKick:
                            sound.play(.kickWhoosh, volume: 0.56, pan: pan)
                        case .rollForward, .rollBack, .dashForward, .dashBack:
                            sound.play(.rollClothArmor, volume: 0.44, pan: pan)
                        case .legionShadowChain:
                            sound.play(.legionChainRattle, volume: 0.78, pan: pan)
                        case .heavy, .skill2, .shogunFierceReprisal, .shogunDespotism,
                             .inquisitorLightSpin, .inquisitorLightUp, .inquisitorLightForward, .inquisitorLightDown,
                             .midnightRemoval, .emperorTransform, .emperorBeastShadowJump,
                             .legionShadowForward, .legionShadowDown,
                             .monkeyAscensionPlunge, .monkeyHeavenlyPillar:
                            sound.play(.bladeWhooshHeavy, volume: 0.72, pan: pan)
                            sound.play(.vocalEffortLight, volume: 0.34, pan: pan, pitchJitter: 0.06)
                        case .throwForward, .throwBack:
                            break
                        default:
                            sound.play(.bladeWhooshLight, volume: 0.58, pan: pan)
                        }
                    }
                } else {
                    lastAudioAttackKeys[i] = nil
                    lastWarnAttackKeys[i] = nil
                }
            }
            var eventImpacts: [DuelCombatCamera.Impact] = []
            var playedPrimaryImpactAudio = false
            var playedHurtVocal = false
            var recordedPrimaryCameraImpact = false

            // Inspect highest-priority impact modifiers in this tick so a single crit/counter/head hit
            // plays ONE cohesive layered sound instead of firing hitHeavy + headHit + criticalHit + 3 vocalHurts!
            let hasCritThisTick = game.events.contains {
                switch $0 {
                case .criticalHit, .shogunCritical, .shogunCataclysmStrike: return true
                default: return false
                }
            }
            let hasCounterThisTick = game.events.contains {
                if case .counterHit = $0 { return true }; return false
            }
            let hasHeadThisTick = game.events.contains {
                if case .headHit = $0 { return true }; return false
            }

            for event in game.events {
                switch event {
                case .hit(let attacker, let damage):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    let heavy = (game.ruleset == .shadowArena && (game.hitStop >= 9 || damage >= 420)) || (game.ruleset == .laboratory && damage >= 145)
                    if !recordedPrimaryCameraImpact {
                        let elevated = heavy || hasCritThisTick || hasCounterThisTick || hasHeadThisTick
                        eventImpacts.append(.init(kind: elevated ? .heavy : .light, direction: game.fighters[attacker].facing))
                        recordedPrimaryCameraImpact = true
                    }
                    triggerHitSpark(at: game.fighters[defender], color: heavy ? .systemOrange : .systemYellow)
                    if !playedPrimaryImpactAudio {
                        if hasCritThisTick {
                            sound.play(.criticalHit, volume: 0.94, pan: pan)
                        } else if hasCounterThisTick || hasHeadThisTick {
                            sound.play(.headHit, volume: 0.90, pan: pan)
                        } else {
                            sound.play(heavy ? .hitHeavy : .hitLight, volume: heavy ? 0.86 : 0.72, pan: pan)
                        }
                        if let signature = Self.weaponSignatureCue(for: game.fighters[attacker]) {
                            sound.play(signature, volume: heavy ? 0.82 : 0.66, pan: pan)
                        }
                        if (heavy || hasCritThisTick || hasCounterThisTick) && !playedHurtVocal {
                            sound.play(.vocalHurt, volume: 0.40, pan: pan, pitchJitter: 0.06)
                            playedHurtVocal = true
                        }
                        playedPrimaryImpactAudio = true
                    }
                case .counterHit(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    if !recordedPrimaryCameraImpact {
                        eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                        recordedPrimaryCameraImpact = true
                    }
                    cameraRollKick = Float(game.fighters[attacker].facing) * 0.020
                    triggerHitSpark(at: game.fighters[defender], color: .systemOrange)
                    postProcess.triggerImpact(chroma: 0.62, flash: 0.42, vignette: 0.42, tint: .gold)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 11, slowTicks: 4, slowScale: 0.48)
                    if !playedPrimaryImpactAudio {
                        sound.play(.headHit, volume: 0.90, pan: pan)
                        playedPrimaryImpactAudio = true
                    }
                    if !playedHurtVocal {
                        sound.play(.vocalHurt, volume: 0.42, pan: pan)
                        playedHurtVocal = true
                    }
                case .bladeClash(let x, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: x)
                    eventImpacts.append(.init(kind: .heavy, direction: 0))
                    cameraRollKick = (game.frame % 2 == 0 ? 1 : -1) * 0.022
                    triggerHitSpark(at: game.fighters[0], color: .cyan)
                    triggerDramaticFocus(fighter: game.fighters[0], zoomTicks: 10, slowTicks: 0)
                    postProcess.triggerImpact(chroma: 0.72, flash: 0.56, vignette: 0.45, tint: .gold)
                    sound.play(.bladeClashGrind, volume: 0.98, pan: pan, pitchJitter: 0.04)
                    sound.play(.odachiSlice, volume: 0.62, pan: pan)
                    playedPrimaryImpactAudio = true
                    recordedPrimaryCameraImpact = true
                case .wallSplat(let defender):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: -game.fighters[defender].facing))
                    cameraRollKick = Float(-game.fighters[defender].facing) * 0.018
                    triggerHitSpark(at: game.fighters[defender], color: .systemOrange)
                    groundDecals.spawn(atX: Float(game.fighters[defender].x) / 1000, kind: .stoneCrack, scale: 1.05)
                    sound.play(.throwSlam, volume: 0.92, pan: pan)
                case .headHit(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    if !recordedPrimaryCameraImpact {
                        eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                        recordedPrimaryCameraImpact = true
                    }
                    if !playedPrimaryImpactAudio {
                        sound.play(.headHit, volume: 0.90, pan: pan)
                        playedPrimaryImpactAudio = true
                    }
                case .criticalHit(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    if !recordedPrimaryCameraImpact {
                        eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                        recordedPrimaryCameraImpact = true
                    }
                    if !playedPrimaryImpactAudio {
                        sound.play(.criticalHit, volume: 0.94, pan: pan)
                        playedPrimaryImpactAudio = true
                    }
                    if !playedHurtVocal {
                        sound.play(.vocalHurt, volume: 0.44, pan: pan)
                        playedHurtVocal = true
                    }
                    cameraRollKick = Float(game.fighters[attacker].facing) * 0.022
                    postProcess.triggerImpact(chroma: 0.68, flash: 0.48, vignette: 0.48, tint: .gold)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 14, slowTicks: 6, slowScale: 0.50)
                case .throwHit(let attacker, _, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    cameraRollKick = Float(game.fighters[attacker].facing) * 0.024
                    triggerHitSpark(at: game.fighters[defender], color: .systemYellow)
                    groundDecals.spawn(atX: Float(game.fighters[defender].x) / 1000, kind: .stoneCrack, scale: 1.25)
                    sound.play(.throwSlam, volume: 0.88, pan: pan)
                    playedPrimaryImpactAudio = true
                    recordedPrimaryCameraImpact = true
                case .shogunShadowForm(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    postProcess.triggerImpact(chroma: 0.86, flash: 0.54, vignette: 0.56, tint: .shadowCyan)
                    DuelAdaptiveBGM.shared.triggerDucking(duration: 0.65)
                    sound.play(.shadowActivate, volume: 0.90, pan: pan, pitchJitter: 0.02)
                    sound.play(.shadowSubBass, volume: 0.78, pan: 0, pitchJitter: 0.01)
                    triggerDramaticFocus(fighter: game.fighters[fighter], zoomTicks: 22, slowTicks: 8, slowScale: 0.50,
                                         isUltimate: true, flashColor: Color(red: 0.16, green: 0.78, blue: 1.0))
                case .shogunCataclysmStrike(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    if !recordedPrimaryCameraImpact {
                        eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                        recordedPrimaryCameraImpact = true
                    }
                    cameraRollKick = Float(game.fighters[attacker].facing) * 0.022
                    triggerHitSpark(at: game.fighters[defender], color: .systemRed)
                    postProcess.triggerImpact(chroma: 0.74, flash: 0.48, vignette: 0.50, tint: .crimsonBreak)
                    if !playedPrimaryImpactAudio {
                        sound.play(.criticalHit, volume: 0.95, pan: pan)
                        playedPrimaryImpactAudio = true
                    }
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 16, slowTicks: 7, slowScale: 0.48)
                case .shogunCritical(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    if !recordedPrimaryCameraImpact {
                        eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                        recordedPrimaryCameraImpact = true
                    }
                    if !playedPrimaryImpactAudio {
                        sound.play(.criticalHit, volume: 0.94, pan: pan)
                        playedPrimaryImpactAudio = true
                    }
                    cameraRollKick = Float(game.fighters[attacker].facing) * 0.020
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 14, slowTicks: 6, slowScale: 0.50)
                case .shogunCataclysm(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[fighter].facing))
                    postProcess.triggerImpact(chroma: 0.94, flash: 0.64, vignette: 0.62, tint: .crimsonBreak)
                    DuelAdaptiveBGM.shared.triggerDucking(duration: 0.75)
                    sound.play(.shadowActivate, volume: 0.96, pan: pan, pitchJitter: 0.02)
                    sound.play(.shadowSubBass, volume: 0.86, pan: 0, pitchJitter: 0.01)
                    triggerDramaticFocus(fighter: game.fighters[fighter], zoomTicks: 24, slowTicks: 9, slowScale: 0.48,
                                         isUltimate: true, flashColor: Color(red: 0.96, green: 0.22, blue: 0.22))
                case .shogunCompanionHit(let owner, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[1 - owner].x)
                    sound.play(.hitLight, volume: 0.65, pan: pan)
                case .emperorTransformed(let fighter, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[fighter].facing))
                    triggerHitSpark(at: game.fighters[fighter], color: .systemPurple)
                    postProcess.triggerImpact(chroma: 0.92, flash: 0.60, vignette: 0.60, tint: .shadowCyan)
                    DuelAdaptiveBGM.shared.triggerDucking(duration: 0.75)
                    sound.play(.beastRoar, volume: 0.96, pan: pan, pitchJitter: 0.02)
                    sound.play(.shadowSubBass, volume: 0.88, pan: 0, pitchJitter: 0.01)
                    triggerDramaticFocus(fighter: game.fighters[fighter], zoomTicks: 24, slowTicks: 8, slowScale: 0.50,
                                         isUltimate: true, flashColor: Color(red: 0.66, green: 0.28, blue: 1.0))
                case .emperorLifesteal(let fighter, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    sound.play(.midnightPhase, volume: 0.42, pan: pan)
                case .legionChainSnag(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: -game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .cyan)
                    sound.play(.legionChainRattle, volume: 0.90, pan: pan)
                    sound.play(.greatswordChime, volume: 0.64, pan: pan)
                    playedPrimaryImpactAudio = true
                case .legionDarkIncarnation(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[fighter].facing))
                    triggerHitSpark(at: game.fighters[fighter], color: .cyan)
                    postProcess.triggerImpact(chroma: 0.90, flash: 0.58, vignette: 0.58, tint: .shadowCyan)
                    DuelAdaptiveBGM.shared.triggerDucking(duration: 0.75)
                    sound.play(.shadowActivate, volume: 0.96, pan: pan, pitchJitter: 0.02)
                    sound.play(.shadowSubBass, volume: 0.86, pan: 0, pitchJitter: 0.01)
                    triggerDramaticFocus(fighter: game.fighters[fighter], zoomTicks: 24, slowTicks: 8, slowScale: 0.50,
                                         isUltimate: true, flashColor: Color(red: 0.22, green: 0.88, blue: 1.0))
                case .monkeyAscensionPerch(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    groundDecals.spawn(atX: Float(game.fighters[fighter].x) / 1000, kind: .stoneCrack, scale: 1.10)
                    sound.play(.monkeyStaffCrack, volume: 0.68, pan: pan)
                case .monkeyPerchEvade(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    sound.play(.midnightPhase, volume: 0.58, pan: pan)
                case .monkeyPillarSlam(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    cameraRollKick = Float(game.fighters[attacker].facing) * 0.024
                    triggerHitSpark(at: game.fighters[defender], color: .systemYellow)
                    postProcess.triggerImpact(chroma: 0.82, flash: 0.56, vignette: 0.52, tint: .gold)
                    groundDecals.spawn(atX: Float(game.fighters[defender].x) / 1000, kind: .stoneCrack, scale: 1.42)
                    sound.play(.throwSlam, volume: 0.92, pan: pan)
                    sound.play(.monkeyStaffCrack, volume: 0.86, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 20, slowTicks: 7, slowScale: 0.50,
                                         isUltimate: true, flashColor: Color(red: 1.0, green: 0.80, blue: 0.24))
                    playedPrimaryImpactAudio = true
                case .inquisitorStigmataFlash(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemYellow)
                    sound.play(.lightForm, volume: 0.88, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 14, slowTicks: 5, slowScale: 0.52)
                    playedPrimaryImpactAudio = true
                case .inquisitorSalvationStrike(let attacker, _, let damage),
                     .inquisitorSalvationEcho(let attacker, _, let damage):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[1 - attacker].x)
                    if damage > 0 {
                        let defender = 1 - attacker
                        eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                        triggerHitSpark(at: game.fighters[defender], color: .systemYellow)
                        sound.play(.lightForm, volume: 0.88, pan: pan)
                        playedPrimaryImpactAudio = true
                    } else {
                        sound.play(.lightForm, volume: 0.44, pan: pan)
                    }
                case .inquisitorLightFormBroken(let defender):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: -game.fighters[defender].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemYellow)
                    sound.play(.guardBreak, volume: 0.90, pan: pan)
                case .inquisitorFormOfLight(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[fighter].facing))
                    triggerHitSpark(at: game.fighters[fighter], color: .systemYellow)
                    sound.play(.lightForm, volume: 0.94, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[fighter], zoomTicks: 20, slowTicks: 8, slowScale: 0.50)
                case .nonnaFlameForm(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[fighter].facing))
                    triggerHitSpark(at: game.fighters[fighter], color: .systemOrange)
                    sound.play(.flameForm, volume: 0.94, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[fighter], zoomTicks: 20, slowTicks: 8, slowScale: 0.50)
                case .nonnaWolfHit(let owner, _), .nonnaOwlHit(let owner, _, _):
                    let defender = 1 - owner
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .light, direction: game.fighters[owner].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemOrange)
                    sound.play(.hitLight, volume: 0.66, pan: pan)
                case .nonnaTrueShapeStrike(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemOrange)
                    sound.play(.axeCleave, volume: 0.90, pan: pan)
                    sound.play(.flameForm, volume: 0.52, pan: pan)
                    playedPrimaryImpactAudio = true
                case .nonnaTrueShapeExecute(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemRed)
                    sound.play(.flameForm, volume: 0.95, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 18, slowTicks: 7, slowScale: 0.48)
                    playedPrimaryImpactAudio = true
                case .midnightShadowShift(let fighter):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[fighter].x)
                    sound.play(.midnightPhase, volume: 0.78, pan: pan)
                case .midnightNocturneBurst(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemPurple)
                    sound.play(.criticalHit, volume: 0.92, pan: pan)
                    sound.play(.midnightPhase, volume: 0.76, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 14, slowTicks: 5, slowScale: 0.52)
                    playedPrimaryImpactAudio = true
                case .midnightBlinkCounter(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemPurple)
                    sound.play(.midnightPhase, volume: 0.90, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[attacker], zoomTicks: 14, slowTicks: 5, slowScale: 0.52)
                    playedPrimaryImpactAudio = true
                case .midnightRemovalStrike(let attacker, _):
                    let defender = 1 - attacker
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[attacker].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .systemPurple)
                    sound.play(.shadowActivate, volume: 0.94, pan: pan)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 20, slowTicks: 8, slowScale: 0.50)
                    playedPrimaryImpactAudio = true
                case .blocked(let defender):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .block, direction: -game.fighters[defender].facing))
                    triggerHitSpark(at: game.fighters[defender], color: .cyan)
                    // Material-aware block acoustic: iron-capped staff vs tempered steel vs armored gauntlets
                    switch game.fighters[defender].hero {
                    case .ember:
                        sound.play(.monkeyStaffCrack, volume: 0.72, pan: pan, pitchJitter: 0.05)
                        sound.play(.blockClang, volume: 0.42, pan: pan, pitchJitter: 0.06)
                    case .liu:
                        sound.play(.blockClang, volume: 0.68, pan: pan, pitchJitter: 0.08)
                    case .wuYong, .gale:
                        sound.play(.blockClang, volume: 0.84, pan: pan, pitchJitter: 0.04)
                    }
                case .guardBreak(let defender):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: -game.fighters[defender].facing))
                    cameraRollKick = Float(-game.fighters[defender].facing) * 0.024
                    triggerHitSpark(at: game.fighters[defender], color: .systemRed)
                    groundDecals.spawn(atX: Float(game.fighters[defender].x) / 1000, kind: .stoneCrack, scale: 1.18)
                    postProcess.triggerImpact(chroma: 0.78, flash: 0.58, vignette: 0.56, tint: .crimsonBreak)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 12, slowTicks: 5, slowScale: 0.44)
                    sound.play(.guardBreak, volume: 0.92, pan: pan)
                case .perfectParry(let defender, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    eventImpacts.append(.init(kind: .heavy, direction: game.fighters[defender].facing))
                    cameraRollKick = Float(game.fighters[defender].facing) * 0.020
                    triggerHitSpark(at: game.fighters[defender], color: .systemYellow)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 11, slowTicks: 4, slowScale: 0.55)
                    postProcess.triggerImpact(chroma: 0.84, flash: 0.68, vignette: 0.54, tint: .gold)
                    sound.play(.perfectParryRing, volume: 1.0, pan: pan, pitchJitter: 0.03)
                    playedPrimaryImpactAudio = true
                    recordedPrimaryCameraImpact = true
                case .perfectEvade(let defender, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[defender].x)
                    triggerHitSpark(at: game.fighters[defender], color: .cyan)
                    triggerDramaticFocus(fighter: game.fighters[defender], zoomTicks: 16, slowTicks: 14, slowScale: 0.30)
                    postProcess.triggerImpact(chroma: 0.54, flash: 0.36, vignette: 0.44, tint: .shadowCyan)
                    sound.play(.bladeWhooshLight, volume: 0.90, pan: pan, pitchJitter: 0.06)
                    sound.play(.shadowActivate, volume: 0.42, pan: pan, pitchJitter: 0.04)
                case .squadTagIn(let side, _):
                    let pan = DuelOriginalSound.stereoPan(forArenaX: game.fighters[side].x)
                    triggerHitSpark(at: game.fighters[side], color: .systemYellow)
                    sound.play(.roundGong, volume: 0.78, pan: pan, pitchJitter: 0.03)
                default:
                    break
                }
            }
            impacts = eventImpacts
        }
        combatCamera.consume(frame: game.frame, animationTick: tick,
                             firstX: Double(game.fighters[0].x) / 1000,
                             secondX: Double(game.fighters[1].x) / 1000, impacts: impacts)
        guard let fight = game.weaponFight else { return }
        consumeSourceMorph(fight)
        do { try erlangSwordEffects?.consume(fight: fight) }
        catch { triadPreparationFailure = String(describing: error); triadMetalRenderer?.clear(); session.characterFailed() }
        do { try erlangStompEffects?.sampleStep(fight) }
        catch { triadPreparationFailure = String(describing: error); triadMetalRenderer?.clear(); session.characterFailed() }
        if let effects = erlangSkillEffects {
            do {
                let transforms = effects.sourceBoneNames(fight).reduce(into: [Int: [String: simd_float4x4]]()) { result, entry in
                    guard actors.indices.contains(entry.key), fight.fighters.indices.contains(entry.key) else { return }
                    result[entry.key] = actors[entry.key].sourceBoneTransforms(entry.value, fighter: fight.fighters[entry.key])
                }
                try effects.sampleStep(fight, bones: transforms)
            } catch {
                triadPreparationFailure = String(describing: error); triadMetalRenderer?.clear(); session.characterFailed()
            }
        }
        if let effects = triadSourceEffects {
            do {
                try effects.consume(fight)
                let transforms = effects.sourceBoneNames.reduce(into: [Int: [String: simd_float4x4]]()) { result, entry in
                    guard actors.indices.contains(entry.key), fight.fighters.indices.contains(entry.key) else { return }
                    result[entry.key] = actors[entry.key].sourceBoneTransforms(entry.value, fighter: fight.fighters[entry.key])
                }
                try effects.sampleStep(fight, bones: transforms)
            } catch {
                triadPreparationFailure = String(describing: error); triadMetalRenderer?.clear(); session.characterFailed()
            }
        }
        panguDiagnostics?.consume(fight.panguPresentation, events: fight.panguPresentationEvents,
                                  frame: fight.frame, fighting: fight.phase == .fighting)
        let contacts = Self.sourceEffectContacts(fight)
        let swings = fight.swings.map {
            DuelSourceEffects.Swing(heavy: $0.heavy, sound: fight.profiles[$0.attacker].isErlang || fight.profiles[$0.attacker].isSerpent ? .silent :
                fight.profiles[$0.attacker].isTriad ? .ninjato :
                !$0.usesWeapon ? .unarmed : fight.profiles[$0.attacker].isPangu ? .pangu :
                fight.profiles[$0.attacker].isKatana ? .katana : .dualHammers)
        }
        // Called for every fixed simulation step, including all catch-up steps.
        // A display frame is not an event queue and must not drop earlier hits.
        let liuIndex = fight.fighters.firstIndex { $0.hero == .liu }
        sourceEffects?.consumeStep(contacts: contacts, swings: swings, animationTick: tick,
                                  liuShadowTick: liuIndex.flatMap { fight.shadowVisual($0)?.tick })
        sourceEffects?.consumePangu(events: fight.panguPresentationEvents, frame: fight.frame,
                                    fighting: fight.phase == .fighting)
        sourceEffects?.consumeTriad(events: fight.triadPresentationEvents, samples: fight.sourceMotionSamples,
            summons: fight.triadPresentation.summons, frame: fight.frame, fighting: fight.phase == .fighting,
            liveTick: fight.triadPresentation.liveTick,
            owners: Set(fight.profiles.indices.filter { fight.profiles[$0].isTriad }),
            motionProfiles: Dictionary(uniqueKeysWithValues: fight.profiles.indices.map { ($0, fight.profiles[$0].id) }))
        sourceEffects?.consumeErlang(samples: fight.sourceMotionSamples,
            models: fight.erlangModels.map { .init(owner: $0.owner, id: $0.id,
                role: $0.role, age: $0.motionTick(at: fight.erlangLiveTick), stateStartedAt: $0.stateStartedAt) },
            events: fight.erlangAudioEvents.map { event in
                let kind: DuelErlangMeditationAudioClock.Kind
                switch event.kind {
                case .meditationStarted: kind = .start
                case .meditationStopped: kind = .stop
                }
                return .init(frame: event.frame, sequence: event.sequence, liveTick: event.liveTick,
                    owner: event.owner, kind: kind)
            },
            stageSHA256: stageAsset?.kind == .palace ? DuelStageAsset.digest : nil,
            frame: fight.frame, fighting: fight.phase == .fighting,
            owners: Set(fight.profiles.indices.filter { fight.profiles[$0].isErlang }))
        sourceEffects?.consumeSerpent(events: fight.serpentEvents, samples: fight.sourceMotionSamples,
            stageSHA256: stageAsset?.kind == .palace ? DuelStageAsset.digest : nil, frame: fight.frame,
            fighting: fight.phase == .fighting,
            owners: Set(fight.profiles.indices.filter { fight.profiles[$0].isSerpent }))
        let skinned = Set(fight.fighters.indices.filter { index in
            sourceWeaponSkinsEnabled && actors.indices.contains(index) &&
                actors[index].supportsSourceTrail(fight.fighters[index].weaponPose?.clip)
        })
        weaponEffects?.consumeStep(poses: Self.weaponEffectPoses(fight, tick: tick, sourceSkinFighters: skinned), animationTick: tick)
    }

    private func consumeSourceMorph(_ fight: DuelWeaponFight) {
        guard let binding = triadSourceMorph, let owner = triadMorphOwner,
              let trigger = triadMorphTrigger else { return }
        do {
            // Source lock 1796, final-victory trigger 12 targets Enemy. Frame
            // 36 is one-based in configuration, hence sample index 35/tick 70.
            // Round wins, another actor's clip and repeated draws cannot fire it.
            if !triadMorphRequested, fight.sourceStance(owner)?.purpose == .finalVictory,
               fight.sourceMotionSamples.contains(where: {
                   $0.owner == owner && $0.clip == trigger.clip &&
                       $0.crosses(sourceFrame: trigger.sourceFrame - 1,
                                  totalSourceFrames: DuelTriadStanceState.Motion.win.frames)
               }) {
                try binding.requestHide(sourceTick: fight.sourcePresentationTick,
                                        transitionTicks: trigger.transitionTicks)
                triadMorphRequested = true
            }
            try binding.update(sourceTick: fight.sourcePresentationTick, paused: session.paused)
        } catch { failSourceMorph(error) }
    }

    private func updateSourceMorph(_ fight: DuelWeaponFight?) {
        guard let binding = triadSourceMorph, let fight else { return }
        do { try binding.update(sourceTick: fight.sourcePresentationTick, paused: session.paused) }
        catch { failSourceMorph(error) }
    }

    private func sourceMorphDidRenderFrame() {
        guard !ended, let binding = triadSourceMorph,
              let fight = session.game.weaponFight else { return }
        do { try binding.didRenderFrame(sourceTick: fight.sourcePresentationTick) }
        catch { failSourceMorph(error) }
    }

    private func failSourceMorph(_ error: Error) {
        triadPreparationFailure = String(describing: error)
        triadMetalRenderer?.clear(); session.characterFailed()
    }
    /// Contact events and the generic impact queue are appended in the same
    /// simulation order. A skill's cue owns its audio even when two contacts
    /// share one position/tick; no coordinate-only lookup may merge them.
    static func sourceEffectContacts(_ fight: DuelWeaponFight) -> [DuelSourceEffects.Contact] {
        let pangu = fight.panguPresentationEvents.compactMap { event -> DuelPanguPresentation.Contact? in
            if case .contact(let value) = event.kind { return value }
            return nil
        }
        var next = 0
        return fight.contacts.map { contact in
            let profile = fight.profiles[contact.attacker]
            let sound: DuelSourceEffects.SoundFamily
            if profile.isTriad {
                sound = contact.authoredAudio ? .silent : contact.usesWeapon ? .ninjato : .unarmed
            } else if profile.isPangu {
                if next < pangu.count, pangu[next].owner == contact.attacker,
                   pangu[next].kind == contact.kind, pangu[next].position == contact.position,
                   pangu[next].direction == contact.direction {
                    sound = pangu[next].attackID == nil ? (contact.usesWeapon ? .pangu : .unarmed) : .silent
                    next += 1
                } else {
                    // Feedback overflow cannot license an unrelated impact sound.
                    sound = .silent
                }
            } else if profile.isErlang || profile.isSerpent {
                // Actual source markers own these profiles' sounds. A contact
                // must not invent a generic fist or dual-hammer impact cue.
                sound = .silent
            } else {
                sound = !contact.usesWeapon ? .unarmed : profile.isKatana ? .katana : .dualHammers
            }
            return .init(kind: contact.kind == .hit ? .hit : .block,
                position: SCNVector3(Float(contact.position.x), Float(contact.position.y), Float(contact.position.z)),
                direction: contact.direction, heavy: contact.heavy, sound: sound)
        }
    }
    /// Read-only adapter shared by native presentation verification.
    static func weaponEffectPoses(_ fight: DuelWeaponFight, tick: Int, sourceSkinFighters: Set<Int> = []) -> [DuelWeaponEffects.Pose] {
        fight.fighters.enumerated().compactMap { index, fighter in
            guard let pose = fighter.weaponPose, let clip = fight.profiles[index].clip(named: pose.clip) else { return nil }
            let profile = fight.profiles[index], tracks = clip.tracks
            // These authenticated trail families belong to the old weapons.
            // Pangu needs its own verified binding before visual activation.
            guard !profile.isPangu && !profile.isTriad else { return nil }
            func world(_ value: DuelWeaponPoint) -> SCNVector3 {
                SCNVector3(Float(fighter.x) / 1000 + Float(value.x) * Float(fighter.facing),
                           Float(value.y + pose.groundLift) + Float(fighter.y) / 1000,
                           Float(value.z) * Float(fighter.facing))
            }
            let shadow = fight.shadowVisual(index)
            let endpoints: [DuelWeaponEffects.Endpoints] = profile.activeWeaponSides.map { side in
                if side == "right", let base = shadow?.weaponBase, let tip = shadow?.weaponTip {
                    return .init(slot: 1,
                                 base: SCNVector3(Float(base.x), Float(base.y), Float(base.z)),
                                 tip: SCNVector3(Float(tip.x), Float(tip.y), Float(tip.z)))
                }
                return .init(slot: side == "left" ? 0 : 1,
                      base: world(tracks.sample(side == "left" ? tracks.weaponBaseL : tracks.weaponBaseR, phase: pose.phase)),
                      tip: world(tracks.sample(side == "left" ? tracks.weaponTipL : tracks.weaponTipR, phase: pose.phase)))
            }
            return .init(fighterID: index, family: profile.isKatana ? .katana : .dualHammers,
                         // Shadow body time is rescaled source time, not action time.
                         // Keep one ribbon through outbound, apex and return.
                         motionID: fight.weaponTrailIsActive(index) && (fight.shadowIsActive(index) || !sourceSkinFighters.contains(index))
                            ? (shadow != nil ? "shadow:\(index):\(pose.clip)" : "\(pose.clip):\(tick - pose.tick)") : nil,
                         isShadow: fight.shadowIsActive(index), endpoints: endpoints)
        }
    }
    private func debugBox(_ color: UIColor) -> SCNNode {
        let node = DuelActor.shape(SCNBox(width: 1, height: 1, length: 0.02, chamferRadius: 0), color)
        node.geometry?.firstMaterial?.fillMode = .lines; node.geometry?.firstMaterial?.lightingModel = .constant
        node.geometry?.firstMaterial?.readsFromDepthBuffer = false; node.renderingOrder = 20
        node.isHidden = true; return node
    }
    private func place(_ node: SCNNode, box: DuelGame.Box) {
        node.isHidden = false
        node.position = SCNVector3(Float(box.minX + box.maxX) / 2000, Float(box.minY + box.maxY) / 2000, 0.65)
        node.scale = SCNVector3(Float(box.maxX - box.minX) / 1000, Float(box.maxY - box.minY) / 1000, 1)
    }
    private func installStage(_ asset: DuelStageAsset, in root: SCNNode) {
        stageAsset = asset
        let stageRoot = asset.makeRoot()
        musicStageRoot = stageRoot
        if session.usesVerifiedPreparedResources { verifiedStageRoot = stageRoot }
        root.addChildNode(stageRoot)
        cameraBasePosition = SCNVector3(5, 2, 7.7)
        pointOfView?.camera?.usesOrthographicProjection = false
        pointOfView?.camera?.projectionDirection = .vertical
        pointOfView?.camera?.fieldOfView = 35
        pointOfView?.camera?.zFar = 350
        pointOfView?.position = cameraBasePosition
        pointOfView?.look(at: SCNVector3(5, 1.2, 0))
    }
    private func buildStage(_ root: SCNNode) {
        #if DEBUG
        if usesSyntheticPresentationResources {
            let fixture = SCNNode()
            fixture.name = "duel.stage.presentation-fixture"
            buildProceduralStage(fixture)
            root.addChildNode(fixture)
            return
        }
        #endif
        if !session.setup.originalWeapons {
            buildProceduralStage(root)
            return
        }
        if session.usesVerifiedPreparedResources {
            guard let asset = session.preparedResources?.stage else { session.characterFailed(); return }
            installStage(asset, in: root)
            return
        }
        #if DEBUG
        attemptedBundledStageLoad = true
        #endif
        if let prepared = session.takePreparedLocalPalace(for: self),
           let asset = try? DuelStageAsset(preparedPalace: prepared) {
            installStage(asset, in: root)
            return
        }
        if let url = DuelStageAsset.bundledURL, let asset = try? DuelStageAsset(url: url) {
            installStage(asset, in: root)
            return
        }
        if session.committedConfiguration != nil {
            // An external match must not silently replace a missing/corrupt
            // verified arena with the offline laboratory floor.
            session.characterFailed()
            return
        }
        buildProceduralStage(root)
    }
    private struct CombatLightPalette {
        let keyColor: UIColor
        let keyIntensity: CGFloat
        let fillColor: UIColor
        let fillIntensity: CGFloat
        let rimColor: UIColor
        let rimIntensity: CGFloat
        let ambientColor: UIColor
        let ambientIntensity: CGFloat
        let headKeyColor: UIColor
    }

    private static func combatLightPalette(for theme: DuelStageTheme) -> CombatLightPalette {
        switch theme {
        case .sanctuary:
            return CombatLightPalette(
                keyColor: UIColor(red: 1.0, green: 0.90, blue: 0.74, alpha: 1),
                keyIntensity: 2250,
                fillColor: UIColor(red: 0.56, green: 0.74, blue: 0.96, alpha: 1),
                fillIntensity: 360,
                rimColor: UIColor(red: 0.72, green: 0.88, blue: 1.0, alpha: 1),
                rimIntensity: 1320,
                ambientColor: UIColor(red: 0.64, green: 0.72, blue: 0.84, alpha: 1),
                ambientIntensity: 140,
                headKeyColor: UIColor(red: 1.0, green: 0.92, blue: 0.82, alpha: 1)
            )
        case .bambooShrine:
            return CombatLightPalette(
                keyColor: UIColor(red: 0.78, green: 0.90, blue: 1.0, alpha: 1),
                keyIntensity: 1920,
                fillColor: UIColor(red: 0.40, green: 0.58, blue: 0.70, alpha: 1),
                fillIntensity: 330,
                rimColor: UIColor(red: 0.50, green: 0.86, blue: 1.0, alpha: 1),
                rimIntensity: 1460,
                ambientColor: UIColor(red: 0.46, green: 0.58, blue: 0.68, alpha: 1),
                ambientIntensity: 132,
                headKeyColor: UIColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 1)
            )
        case .crimsonCliff:
            return CombatLightPalette(
                keyColor: UIColor(red: 1.0, green: 0.70, blue: 0.46, alpha: 1),
                keyIntensity: 2350,
                fillColor: UIColor(red: 0.52, green: 0.48, blue: 0.68, alpha: 1),
                fillIntensity: 320,
                rimColor: UIColor(red: 1.0, green: 0.58, blue: 0.30, alpha: 1),
                rimIntensity: 1500,
                ambientColor: UIColor(red: 0.66, green: 0.50, blue: 0.48, alpha: 1),
                ambientIntensity: 128,
                headKeyColor: UIColor(red: 1.0, green: 0.86, blue: 0.74, alpha: 1)
            )
        case .frostBridge:
            return CombatLightPalette(
                keyColor: UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1),
                keyIntensity: 2220,
                fillColor: UIColor(red: 0.48, green: 0.72, blue: 0.98, alpha: 1),
                fillIntensity: 370,
                rimColor: UIColor(red: 0.72, green: 0.92, blue: 1.0, alpha: 1),
                rimIntensity: 1480,
                ambientColor: UIColor(red: 0.62, green: 0.74, blue: 0.88, alpha: 1),
                ambientIntensity: 145,
                headKeyColor: UIColor(red: 0.96, green: 0.97, blue: 1.0, alpha: 1)
            )
        }
    }

    private static func stageBaseSkyRGB(for theme: DuelStageTheme) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        switch theme {
        case .sanctuary: return (0.58, 0.64, 0.70)
        case .bambooShrine: return (0.12, 0.20, 0.28)
        case .crimsonCliff: return (0.44, 0.20, 0.14)
        case .frostBridge: return (0.54, 0.68, 0.78)
        }
    }

    private func buildProceduralStage(_ root: SCNNode) {
        sunbeamNodes.forEach { $0.removeFromParentNode() }
        sunbeamNodes.removeAll()
        stagePracticalLights.forEach { $0.node.removeFromParentNode() }
        stagePracticalLights.removeAll()
        groundDecals.attach(to: root)
        let theme = session.setup.stageTheme

        if let stageModel = DuelEnvironmentAssetCache.cachedStage(theme: theme) {
            // Genuine sculpted PBR 3D arena (Albedo + Normal + Roughness + AO + Curved Sky Cyclorama).
            let stageInst = stageModel.instantiate()
            stageInst.root.name = "duel.stage.\(theme.rawValue)"
            DuelEnvironmentAssetCache.applyStagePBRCalibration(to: stageInst.root, theme: theme)
            stageInst.root.enumerateHierarchy { node, _ in
                let nm = (node.name ?? "").lowercased()
                let casts = nm.contains("ruinsstone") || nm.contains("brazieriron") || nm.contains("woodyvines") || nm.contains("toriigate")
                node.castsShadow = casts
                node.categoryBitMask = DuelLightingCategory.world
            }
            DuelCinematicPostProcess.attachBrazierFires(to: stageInst.root, theme: theme)
            root.addChildNode(stageInst.root)

            switch theme {
            case .sanctuary:
                for bx in [Float(2.25), Float(7.75)] {
                    let brazierLight = SCNNode()
                    let lt = SCNLight()
                    lt.type = .omni
                    lt.color = UIColor(red: 1.0, green: 0.50, blue: 0.16, alpha: 1)
                    lt.intensity = 155
                    lt.attenuationStartDistance = 0.35
                    lt.attenuationEndDistance = 4.4
                    lt.categoryBitMask = DuelLightingCategory.world
                    brazierLight.light = lt
                    brazierLight.position = SCNVector3(bx, 1.48, -3.12)
                    root.addChildNode(brazierLight)
                    stagePracticalLights.append((brazierLight, 155))
                }
                let beamSpecs: [(x: Float, y: Float, z: Float, w: CGFloat, h: CGFloat, roll: Float, alpha: CGFloat)] = [
                    (4.1, 2.85, -3.70, 2.65, 6.4, -0.43, 0.014),
                    (5.4, 2.75, -3.85, 2.40, 6.0, -0.44, 0.017),
                ]
                for spec in beamSpecs {
                    let plane = SCNPlane(width: spec.w, height: spec.h)
                    let mat = SCNMaterial()
                    mat.diffuse.contents = DuelProceduralVFXAssets.smokeWisp
                    mat.multiply.contents = UIColor(red: 1.0, green: 0.92, blue: 0.72, alpha: spec.alpha)
                    mat.lightingModel = .constant
                    mat.blendMode = .add
                    mat.isDoubleSided = true
                    mat.writesToDepthBuffer = false
                    plane.materials = [mat]
                    let node = SCNNode(geometry: plane)
                    node.position = SCNVector3(spec.x, spec.y, spec.z)
                    node.eulerAngles = SCNVector3(0, 0.08, spec.roll)
                    node.castsShadow = false
                    node.renderingOrder = 6
                    root.addChildNode(node)
                    sunbeamNodes.append(node)
                }
            case .bambooShrine:
                // Warm amber Toro stone lantern glow pools contrasting cool silver moonlight
                for lx in [Float(2.10), Float(7.90)] {
                    let lanternLight = SCNNode()
                    let lt = SCNLight()
                    lt.type = .omni
                    lt.color = UIColor(red: 1.0, green: 0.68, blue: 0.28, alpha: 1)
                    lt.intensity = 190
                    lt.attenuationStartDistance = 0.35
                    lt.attenuationEndDistance = 5.2
                    lt.categoryBitMask = DuelLightingCategory.world
                    lanternLight.light = lt
                    lanternLight.position = SCNVector3(lx, 1.45, -3.05)
                    root.addChildNode(lanternLight)
                    stagePracticalLights.append((lanternLight, 190))
                }
            case .crimsonCliff:
                // Blazing volcanic iron war braziers bathing the basalt plateau in fiery orange rim light
                for bx in [Float(2.15), Float(7.85)] {
                    let emberLight = SCNNode()
                    let lt = SCNLight()
                    lt.type = .omni
                    lt.color = UIColor(red: 1.0, green: 0.38, blue: 0.10, alpha: 1)
                    lt.intensity = 250
                    lt.attenuationStartDistance = 0.40
                    lt.attenuationEndDistance = 5.8
                    lt.categoryBitMask = DuelLightingCategory.world
                    emberLight.light = lt
                    emberLight.position = SCNVector3(bx, 1.48, -3.45)
                    root.addChildNode(emberLight)
                    stagePracticalLights.append((emberLight, 250))
                }
            case .frostBridge:
                // Crisp glacial blue-white bridge pylon lanterns
                for lx in [Float(2.10), Float(7.90)] {
                    let frostLight = SCNNode()
                    let lt = SCNLight()
                    lt.type = .omni
                    lt.color = UIColor(red: 0.56, green: 0.90, blue: 1.0, alpha: 1)
                    lt.intensity = 175
                    lt.attenuationStartDistance = 0.35
                    lt.attenuationEndDistance = 5.0
                    lt.categoryBitMask = DuelLightingCategory.world
                    frostLight.light = lt
                    frostLight.position = SCNVector3(lx, 2.42, -2.25)
                    root.addChildNode(frostLight)
                    stagePracticalLights.append((frostLight, 175))
                }
            }
        } else {
            // Minimal floor fallback only if stage GLB is absent
            let floorGeom = SCNBox(width: 36.0, height: 0.36, length: 24.0, chamferRadius: 0.04)
            let floorMat = SCNMaterial()
            floorMat.diffuse.contents = DuelProceduralVFXAssets.dojoStone
            floorMat.diffuse.wrapS = .repeat; floorMat.diffuse.wrapT = .repeat
            floorMat.diffuse.contentsTransform = SCNMatrix4MakeScale(7.5, 5.2, 1)
            floorMat.roughness.contents = 0.88; floorMat.metalness.contents = 0.02
            floorMat.lightingModel = .physicallyBased
            floorGeom.materials = [floorMat]
            let floor = SCNNode(geometry: floorGeom)
            floor.position = SCNVector3(5, -0.20, -4.5); floor.castsShadow = false
            root.addChildNode(floor)
        }

        // Per-stage bespoke dynamic atmospheric particle layer!
        let atmoNode = SCNNode()
        let ps = SCNParticleSystem()
        ps.warmupDuration = 2.5
        ps.particleImage = DuelProceduralVFXAssets.smokeWisp
        ps.isLightingEnabled = false
        ps.isAffectedByGravity = false
        switch theme {
        case .sanctuary:
            atmoNode.position = SCNVector3(5, 2.7, -1.4)
            ps.particleColor = UIColor(red: 0.96, green: 0.84, blue: 0.56, alpha: 0.38)
            ps.birthRate = 5.0
            ps.particleLifeSpan = 6.2
            ps.particleLifeSpanVariation = 2.0
            ps.particleSize = 0.042
            ps.particleSizeVariation = 0.020
            ps.particleVelocity = 0.34
            ps.particleVelocityVariation = 0.14
            ps.spreadingAngle = 35
            ps.emittingDirection = SCNVector3(-0.75, -0.65, 0.1)
            ps.emitterShape = SCNBox(width: 12.0, height: 1.2, length: 3.5, chamferRadius: 0)
            ps.blendMode = .alpha
        case .bambooShrine:
            // Luminous drifting moonlit fireflies hovering across the bamboo shrine courtyard!
            atmoNode.position = SCNVector3(5, 1.45, -1.8)
            ps.particleColor = UIColor(red: 0.72, green: 1.0, blue: 0.54, alpha: 0.82)
            ps.birthRate = 10.0
            ps.particleLifeSpan = 5.4
            ps.particleLifeSpanVariation = 2.2
            ps.particleSize = 0.048
            ps.particleSizeVariation = 0.022
            ps.particleVelocity = 0.26
            ps.particleVelocityVariation = 0.16
            ps.spreadingAngle = 140
            ps.emittingDirection = SCNVector3(0.25, 0.35, 0.08)
            ps.emitterShape = SCNBox(width: 13.0, height: 2.2, length: 4.5, chamferRadius: 0)
            ps.blendMode = .additive
        case .crimsonCliff:
            // Rising blazing battlefield ember sparks swept by hot canyon updrafts!
            atmoNode.position = SCNVector3(5, 0.35, -2.1)
            ps.particleColor = UIColor(red: 1.0, green: 0.44, blue: 0.12, alpha: 0.88)
            ps.birthRate = 14.0
            ps.particleLifeSpan = 3.8
            ps.particleLifeSpanVariation = 1.4
            ps.particleSize = 0.040
            ps.particleSizeVariation = 0.022
            ps.particleVelocity = 0.85
            ps.particleVelocityVariation = 0.35
            ps.spreadingAngle = 42
            ps.emittingDirection = SCNVector3(0.42, 1.0, 0.12)
            ps.acceleration = SCNVector3(0.15, 0.35, 0)
            ps.emitterShape = SCNBox(width: 13.0, height: 0.6, length: 4.2, chamferRadius: 0)
            ps.blendMode = .additive
        case .frostBridge:
            // Crisp drifting alpine winter snowfall crossing the suspended bridge!
            atmoNode.position = SCNVector3(5, 4.2, -0.8)
            ps.particleColor = UIColor(red: 0.90, green: 0.96, blue: 1.0, alpha: 0.68)
            ps.birthRate = 22.0
            ps.particleLifeSpan = 5.6
            ps.particleLifeSpanVariation = 1.8
            ps.particleSize = 0.036
            ps.particleSizeVariation = 0.018
            ps.particleVelocity = 0.72
            ps.particleVelocityVariation = 0.25
            ps.spreadingAngle = 24
            ps.emittingDirection = SCNVector3(-0.48, -0.88, 0.08)
            ps.emitterShape = SCNBox(width: 15.0, height: 0.8, length: 5.5, chamferRadius: 0)
            ps.blendMode = .alpha
        }
        atmoNode.addParticleSystem(ps)
        root.addChildNode(atmoNode)
    }
    /// Per-hero weapon impact signature layered over the generic hit body so each
    /// Shadow Arena weapon reads authentically (Odachi shing, Emperor Beast claw, Legion Greatsword, Jingu Staff).
    static func weaponSignatureCue(for attacker: DuelGame.Fighter) -> DuelOriginalAudioPCM.Cue? {
        guard let move = attacker.attack?.move else { return nil }
        switch move {
        case .kick, .kickForward, .kickUp, .kickDown, .kickBack, .wakeupKick, .throwForward, .throwBack, .rollForward, .rollBack:
            return nil
        case .skill1 where attacker.hero == .wuYong:
            return nil  // Shogun skill1 is a kick.
        default:
            break
        }
        switch attacker.hero {
        case .wuYong: return .odachiSlice
        case .liu:    return .emperorBeastClaw
        case .gale:   return .greatswordChime
        case .ember:  return .monkeyStaffCrack
        }
    }

    private func triggerHitSpark(at fighter: DuelGame.Fighter, color: UIColor) {
        guard originalVFX == nil, let spark = hitSpark else { return }
        hitSparkAge = 0
        spark.position = SCNVector3(Float(fighter.x) / 1000, Float(fighter.y) / 1000 + 1.05, 0.35)
        spark.geometry?.firstMaterial?.multiply.contents = color
    }
    private static func memoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }
}

@MainActor
private final class DuelDisplayTarget: NSObject {
    weak var view: DuelWorldView?
    init(_ view: DuelWorldView) { self.view = view }
    @objc func tick(_ link: CADisplayLink) { view?.tick(link.timestamp) }
}

@MainActor
private final class DuelActor {
    let root = SCNNode()
    let leftArm = SCNNode(), rightArm = SCNNode(), leftLeg = SCNNode(), rightLeg = SCNNode()
    let leftElbow = SCNNode(), rightElbow = SCNNode(), leftKnee = SCNNode(), rightKnee = SCNNode()
    let shield: SCNNode
    private let body: SCNNode
    private var weaponBlades: [SCNNode] = []
    private var feet: [SCNNode] = []
    private let character: DuelCharacterInstance?
    private let original: DuelOriginalCombatInstance?
    private let weapon: DuelWeaponCharacterInstance?
    private let cascadeur: DuelCascadeurCharacterInstance?
    func installSourceMorph(_ prepared: DuelTriadSourceMorph.Prepared,
                            materials: [DuelTriadSourceMorph.MaterialBinding]) throws -> DuelTriadSourceMorph.Binding {
        guard let weapon else { throw DuelTriadSourceMorph.Failure.geometry }
        let scene = try DuelSerpentHeadlessMorphScene.select(asset: weapon.asset,
            instance: weapon.instance, materials: materials)
        return try prepared.install(on: scene.instance, materials: scene.materials)
    }
    func sourceShadowInstance() throws -> GLTFModel.Instance {
        guard let weapon else { throw DuelSourceProjectedShadowRenderer.Failure.geometry }
        return weapon.instance
    }
    func updateSourceLighting(_ viewTransform: simd_float4x4) {
        weapon?.materialBinding?.update(viewTransform: viewTransform)
    }
    func supportsSourceTrail(_ clip: String?) -> Bool {
        guard let clip else { return false }
        return weapon?.sourceTrailBinding?.supports(clip) == true
    }
    func hasAttachedWeapon(_ asset: DuelWeaponCharacterAsset) -> Bool {
        guard let weapon else { return false }
        return weapon.asset === asset && weapon.instance.root.parent === root
    }
    func bladeWorldSegments() -> [(base: SIMD3<Float>, tip: SIMD3<Float>)] {
        cascadeur?.weaponBladeWorldSegments() ?? []
    }
    init(hero: DuelGame.Hero, asset: DuelCharacterAsset?, originalAsset: DuelOriginalRigAsset? = nil,
         weaponAsset: DuelWeaponCharacterAsset? = nil, cascadeurAsset: DuelCascadeurCharacterAsset? = nil) {
        character = asset.map { DuelCharacterInstance($0) }
        original = originalAsset.map { DuelOriginalCombatInstance($0) }
        weapon = weaponAsset.map { DuelWeaponCharacterInstance($0) }
        cascadeur = cascadeurAsset.map { DuelCascadeurCharacterInstance($0) }
        let color: UIColor = hero == .wuYong ? UIColor(red: 0.56, green: 0.10, blue: 0.14, alpha: 1) :
            hero == .gale ? UIColor(red: 0.88, green: 0.89, blue: 0.92, alpha: 1) :
            hero == .liu ? UIColor(red: 0.24, green: 0.10, blue: 0.12, alpha: 1) :
            UIColor(red: 0.12, green: 0.28, blue: 0.22, alpha: 1)
        let dark = UIColor(red: 0.10, green: 0.13, blue: 0.22, alpha: 1)
        let gold = UIColor(red: 0.86, green: 0.68, blue: 0.26, alpha: 1)
        let crimson = UIColor(red: 0.72, green: 0.12, blue: 0.14, alpha: 1)
        let skin = UIColor(red: 0.68, green: 0.48, blue: 0.35, alpha: 1)
        body = Self.shape(SCNCapsule(capRadius: hero == .liu ? 0.28 : hero == .wuYong ? 0.28 : 0.25, height: 0.72), color)
        body.position.y = 1.08; root.addChildNode(body)
        let head = Self.shape(SCNSphere(radius: 0.23), hero == .wuYong ? dark : skin)
        head.name = "head"; head.position.y = 1.67; root.addChildNode(head)
        let visor = Self.shape(SCNBox(width: 0.30, height: 0.09, length: 0.08, chamferRadius: 0.04), hero == .wuYong ? gold : hero == .ember ? UIColor.systemPurple : dark)
        visor.position = SCNVector3(0, 1.69, 0.20)
        if hero == .wuYong || hero == .ember { root.addChildNode(visor) }
        if hero == .wuYong {
            // Shogun kabuto golden crescent crest + broad samurai pauldrons.
            let crest = Self.shape(SCNTorus(ringRadius: 0.18, pipeRadius: 0.024), gold)
            crest.position = SCNVector3(0, 1.94, 0.15); crest.eulerAngles.x = .pi / 2; crest.scale = SCNVector3(1.15, 0.65, 1)
            root.addChildNode(crest)
            for sx in [Float(-0.39), Float(0.39)] {
                let pauldron = Self.shape(SCNBox(width: 0.20, height: 0.24, length: 0.30, chamferRadius: 0.04), color)
                pauldron.position = SCNVector3(sx, 1.38, 0); pauldron.eulerAngles.z = sx > 0 ? -0.30 : 0.30
                root.addChildNode(pauldron)
            }
        } else if hero == .gale {
            // Grand Inquisitor Templar crimson cross tabard + golden shoulder guards.
            let crossV = Self.shape(SCNBox(width: 0.09, height: 0.44, length: 0.04, chamferRadius: 0.01), crimson)
            crossV.position = SCNVector3(0, 1.12, 0.26); root.addChildNode(crossV)
            let crossH = Self.shape(SCNBox(width: 0.30, height: 0.09, length: 0.04, chamferRadius: 0.01), crimson)
            crossH.position = SCNVector3(0, 1.22, 0.26); root.addChildNode(crossH)
            for sx in [Float(-0.37), Float(0.37)] {
                let pauldron = Self.shape(SCNBox(width: 0.19, height: 0.20, length: 0.26, chamferRadius: 0.05), gold)
                pauldron.position = SCNVector3(sx, 1.38, 0); pauldron.eulerAngles.z = sx > 0 ? -0.24 : 0.24
                root.addChildNode(pauldron)
            }
        } else if hero == .liu {
            // Nonna floral/flame berserker shoulder crowns + crimson sash.
            let hair = Self.shape(SCNCapsule(capRadius: 0.225, height: 0.30), dark)
            hair.scale = SCNVector3(1, 0.40, 1); hair.position = SCNVector3(0, 1.83, -0.015); root.addChildNode(hair)
            for sx in [Float(-0.38), Float(0.38)] {
                let flower = Self.shape(SCNSphere(radius: 0.14), UIColor(red: 0.88, green: 0.28, blue: 0.16, alpha: 1))
                flower.scale = SCNVector3(1.1, 0.72, 1.1); flower.position = SCNVector3(sx, 1.40, 0)
                root.addChildNode(flower)
            }
            let sash = Self.shape(SCNBox(width: 0.16, height: 0.56, length: 0.05, chamferRadius: 0.02), UIColor.systemOrange)
            sash.position = SCNVector3(0, 1.12, 0.26); sash.eulerAngles.z = 0.25; root.addChildNode(sash)
        } else if hero == .ember {
            // Midnight dark emerald assassin hood/hair + violet shadow scarf.
            let hair = Self.shape(SCNCapsule(capRadius: 0.23, height: 0.30), dark)
            hair.scale = SCNVector3(1, 0.44, 1); hair.position = SCNVector3(0, 1.82, -0.015); root.addChildNode(hair)
            let scarf = Self.shape(SCNTorus(ringRadius: 0.24, pipeRadius: 0.055), UIColor(red: 0.34, green: 0.14, blue: 0.54, alpha: 1))
            scarf.position = SCNVector3(0, 1.44, 0); root.addChildNode(scarf)
        }
        let belt = Self.shape(SCNBox(width: 0.53, height: 0.16, length: 0.32, chamferRadius: 0.06), hero == .wuYong || hero == .gale ? gold : dark)
        belt.name = "hip"; belt.position.y = 0.74; root.addChildNode(belt)
        for (joint, elbow, x) in [(leftArm, leftElbow, Float(-0.37)), (rightArm, rightElbow, Float(0.37))] {
            joint.position = SCNVector3(x, 1.33, 0); root.addChildNode(joint)
            let arm = Self.shape(SCNCapsule(capRadius: 0.105, height: 0.30), hero == .gale ? color : dark)
            arm.position.y = -0.13; joint.addChildNode(arm)
            elbow.position.y = -0.28; joint.addChildNode(elbow)
            let forearm = Self.shape(SCNCapsule(capRadius: 0.09, height: 0.24), hero == .gale ? color : dark)
            forearm.position.y = -0.10; elbow.addChildNode(forearm)
            let fist = Self.shape(SCNBox(width: 0.21, height: 0.22, length: 0.25, chamferRadius: 0.08), skin)
            fist.name = x < 0 ? "duel.hand.left" : "duel.hand.right"
            fist.position = SCNVector3(0, -0.24, 0.04); elbow.addChildNode(fist)
        }
        let steel = UIColor(white: 0.85, alpha: 1)
        if hero == .wuYong {
            // Long curved-silhouette Odachi mounted on right hand socket.
            let weaponRoot = SCNNode(); weaponRoot.name = "duel.procedural.odachi"
            weaponRoot.position = SCNVector3(0, -0.25, 0.10)
            let hilt = Self.shape(SCNCylinder(radius: 0.025, height: 0.34), dark)
            hilt.position = SCNVector3(0, 0, -0.04); hilt.eulerAngles.x = .pi / 2
            let guardPlate = Self.shape(SCNBox(width: 0.14, height: 0.14, length: 0.025, chamferRadius: 0.01), gold)
            guardPlate.position = SCNVector3(0, 0, 0.13)
            let blade = Self.shape(SCNBox(width: 0.032, height: 0.095, length: 1.48, chamferRadius: 0.008), steel)
            blade.geometry?.firstMaterial?.metalness.contents = 0.85
            blade.geometry?.firstMaterial?.roughness.contents = 0.22
            blade.position = SCNVector3(0, 0.01, 0.88)
            weaponRoot.addChildNode(hilt); weaponRoot.addChildNode(guardPlate); weaponRoot.addChildNode(blade)
            rightElbow.addChildNode(weaponRoot); weaponBlades.append(blade)
        } else if hero == .gale {
            // Grand Inquisitor Cruciform Greatsword (right hand) + Holy Tome (left hand).
            let swordRoot = SCNNode(); swordRoot.name = "duel.procedural.greatsword"
            swordRoot.position = SCNVector3(0, -0.25, 0.10)
            let hilt = Self.shape(SCNCylinder(radius: 0.026, height: 0.36), dark)
            hilt.position = SCNVector3(0, 0, -0.04); hilt.eulerAngles.x = .pi / 2
            let crossGuard = Self.shape(SCNBox(width: 0.34, height: 0.055, length: 0.045, chamferRadius: 0.01), gold)
            crossGuard.position = SCNVector3(0, 0, 0.14)
            let blade = Self.shape(SCNBox(width: 0.042, height: 0.13, length: 1.42, chamferRadius: 0.01), steel)
            blade.geometry?.firstMaterial?.metalness.contents = 0.88
            blade.geometry?.firstMaterial?.roughness.contents = 0.20
            blade.position = SCNVector3(0, 0, 0.86)
            swordRoot.addChildNode(hilt); swordRoot.addChildNode(crossGuard); swordRoot.addChildNode(blade)
            rightElbow.addChildNode(swordRoot); weaponBlades.append(blade)
            let tome = Self.shape(SCNBox(width: 0.22, height: 0.28, length: 0.07, chamferRadius: 0.015), gold)
            tome.position = SCNVector3(0, -0.24, 0.14)
            leftElbow.addChildNode(tome); weaponBlades.append(tome)
        } else if hero == .liu {
            // Nonna Two-Handed Floral/Flame Great Axe.
            let axeRoot = SCNNode(); axeRoot.name = "duel.procedural.greataxe"
            axeRoot.position = SCNVector3(0, -0.25, 0.10)
            let shaft = Self.shape(SCNCylinder(radius: 0.030, height: 1.50), UIColor(red: 0.32, green: 0.18, blue: 0.10, alpha: 1))
            shaft.position = SCNVector3(0, 0, 0.45); shaft.eulerAngles.x = .pi / 2
            let headBlade = Self.shape(SCNBox(width: 0.05, height: 0.44, length: 0.38, chamferRadius: 0.03), steel)
            headBlade.geometry?.firstMaterial?.metalness.contents = 0.84
            headBlade.geometry?.firstMaterial?.roughness.contents = 0.25
            headBlade.position = SCNVector3(0, 0.06, 1.06)
            let collar = Self.shape(SCNSphere(radius: 0.075), UIColor.systemOrange)
            collar.position = SCNVector3(0, 0, 1.06)
            axeRoot.addChildNode(shaft); axeRoot.addChildNode(headBlade); axeRoot.addChildNode(collar)
            rightElbow.addChildNode(axeRoot); weaponBlades.append(headBlade)
        } else if hero == .ember {
            // Midnight Dual Ninjato Blades (both hands!).
            for (elbowNode, name) in [(rightElbow, "duel.procedural.ninjato.r"), (leftElbow, "duel.procedural.ninjato.l")] {
                let knifeRoot = SCNNode(); knifeRoot.name = name
                knifeRoot.position = SCNVector3(0, -0.24, 0.10)
                let hilt = Self.shape(SCNCylinder(radius: 0.022, height: 0.24), dark)
                hilt.position = SCNVector3(0, 0, -0.02); hilt.eulerAngles.x = .pi / 2
                let tsuba = Self.shape(SCNBox(width: 0.10, height: 0.10, length: 0.02, chamferRadius: 0.01), UIColor.systemPurple)
                tsuba.position = SCNVector3(0, 0, 0.10)
                let blade = Self.shape(SCNBox(width: 0.028, height: 0.072, length: 0.86, chamferRadius: 0.006), steel)
                blade.geometry?.firstMaterial?.metalness.contents = 0.90
                blade.geometry?.firstMaterial?.roughness.contents = 0.18
                blade.position = SCNVector3(0, 0, 0.54)
                knifeRoot.addChildNode(hilt); knifeRoot.addChildNode(tsuba); knifeRoot.addChildNode(blade)
                elbowNode.addChildNode(knifeRoot); weaponBlades.append(blade)
            }
        }
        for (joint, knee, x) in [(leftLeg, leftKnee, Float(-0.17)), (rightLeg, rightKnee, Float(0.17))] {
            joint.position = SCNVector3(x, 0.72, 0); root.addChildNode(joint)
            let leg = Self.shape(SCNCapsule(capRadius: 0.115, height: 0.35), dark); leg.position.y = -0.15; joint.addChildNode(leg)
            knee.position.y = -0.32; joint.addChildNode(knee)
            let shin = Self.shape(SCNCapsule(capRadius: 0.10, height: 0.34), dark); shin.position.y = -0.15; knee.addChildNode(shin)
            let foot = Self.shape(SCNBox(width: 0.24, height: 0.15, length: 0.40, chamferRadius: 0.05), hero == .liu || hero == .ember ? dark : color)
            foot.name = x < 0 ? "duel.foot.left" : "duel.foot.right"
            foot.position = SCNVector3(0, -0.33, 0.09); knee.addChildNode(foot); feet.append(foot)
        }
        shield = DuelOriginalVFX.makeGuardWardNode()
        shield.position = SCNVector3(0, 1.05, 0.48); shield.isHidden = true
        root.addChildNode(shield)
        if let presentedRoot = weapon?.instance.root ?? cascadeur?.root ?? original?.instance.root ?? character?.instance.root {
            for child in root.childNodes where child !== shield { child.isHidden = true }
            root.addChildNode(presentedRoot)
        }
    }
    func appendDisplayedCameraPoints(view: simd_float4x4, to points: inout [SIMD3<Float>]) throws {
        guard !root.isHidden else { return }
        guard let weapon else { throw DuelDisplayedSkinBounds.Failure.unsupportedGeometry }
        if let failure = weapon.displayedBoundsFailure { throw failure }
        guard let bounds = weapon.displayedBounds else { throw DuelDisplayedSkinBounds.Failure.unsupportedGeometry }
        try bounds.appendCameraPoints(view: view, to: &points)
    }
    private func bone(_ name: String) -> SCNNode? { original?.bone(name) ?? character?.bone(name) }
    func sourceBoneTransform(_ name: String) -> simd_float4x4? {
        guard let weapon, let index = weapon.asset.model.node(named: name),
              weapon.instance.nodes.indices.contains(index) else { return nil }
        return weapon.instance.nodes[index].simdWorldTransform
    }
    func sourceBoneTransforms(_ names: Set<String>, fighter: DuelGame.Fighter) -> [String: simd_float4x4] {
        weapon?.asset.sourceBoneTransforms(names, fighter: fighter) ?? [:]
    }
    private func reach(suffix: String, target: SIMD3<Float>, weight: Float) {
        if let original { original.reach(suffix: suffix, target: target, weight: weight) }
        else { character?.reach(suffix: suffix, target: target, weight: weight) }
    }
    func connectWrist(to other: DuelActor, hold: DuelGame.Grapple) {
        guard character != nil || original != nil else { return }
        let suffix = hold.direction > 0 ? "R" : "L"
        let name = hold.direction > 0 ? "duel.hand.right" : "duel.hand.left"
        let fall = min(1, Float(hold.age) / Float(DuelGame.Grapple.takedownTicks))
        let release = max(0, Float(hold.age - DuelGame.Grapple.takedownTicks - DuelGame.Grapple.holdTicks) / Float(DuelGame.Grapple.releaseTicks))
        let weight = fall * fall * (3 - 2 * fall) * (1 - release)
        if other.character == nil && other.original == nil {
            let heldArm = hold.direction > 0 ? other.rightArm : other.leftArm
            heldArm.eulerAngles.x = -3.85 * fall * fall * (3 - 2 * fall)
        } else if let shoulder = bone("upper_arm.\(suffix)"),
                  let capturedShoulder = other.bone("upper_arm.\(suffix)") {
            let contact = (shoulder.simdWorldPosition + capturedShoulder.simdWorldPosition) * 0.5
            other.reach(suffix: suffix, target: contact, weight: weight)
        }
        guard let target = other.bone("hand.\(suffix)") ?? other.root.childNode(withName: name, recursively: true) else { return }
        reach(suffix: suffix, target: target.simdWorldPosition, weight: weight)
    }
    static func shape(_ geometry: SCNGeometry, _ color: UIColor) -> SCNNode {
        let material = SCNMaterial(); material.diffuse.contents = color; material.roughness.contents = 0.7
        material.metalness.contents = 0.12; material.lightingModel = .physicallyBased
        geometry.materials = [material]; return SCNNode(geometry: geometry)
    }
    private func orient(yaw: Float, worldRoll: Float) {
        root.simdOrientation = simd_quatf(angle: worldRoll, axis: SIMD3<Float>(0, 0, 1)) *
            simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
    }
    func leftHandWorldPosition(fallback: SIMD3<Float>) -> SIMD3<Float> {
        if let cascadeur {
            return cascadeur.leftHandWorldPosition(fallback: fallback)
        }
        return fallback
    }
    func pose(_ fighter: DuelGame.Fighter, frame: Int, grapple: DuelGame.Grapple?, index: Int, phase: DuelGame.Phase, shadow: DuelShadowVisual? = nil, sourceTrailActive: Bool = false, sourceTrailEnabled: Bool = true, shogun: DuelShogunState? = nil, arenaKit: DuelArenaKitState? = nil, hitStopShiverX: Float = 0, subframeAlpha: Float = 1.0, hitStop: Int = 0, opponentWorldPos: SIMD3<Float>? = nil) {
        if let weapon {
            weapon.pose(fighter, root: root, shadow: shadow); shield.isHidden = true
            weapon.sourceTrailBinding?.update(clip: fighter.weaponPose?.clip ?? "",
                active: sourceTrailActive && shadow == nil,
                phaseBps: fighter.weaponPose.map { Int(($0.phase * 10_000).rounded()) },
                enabled: sourceTrailEnabled && phase == .fighting && shadow == nil)
            return
        }
        if let cascadeur {
            cascadeur.pose(fighter, tick: frame, grapple: grapple, index: index, phase: phase, shogun: shogun, arenaKit: arenaKit, hitStopShiverX: hitStopShiverX, subframeAlpha: subframeAlpha, hitStop: hitStop, opponentWorldPos: opponentWorldPos, root: root)
            shield.isHidden = !(fighter.guarding && fighter.stun > 0) || grapple != nil
            return
        }
        if let original {
            original.pose(fighter, tick: frame, grapple: grapple, index: index, phase: phase, root: root)
            shield.isHidden = !(fighter.guarding && fighter.stun > 0) || grapple != nil
            return
        }
        if let character {
            character.pose(fighter, tick: frame, grapple: grapple, index: index, phase: phase, root: root)
            shield.isHidden = !(fighter.guarding && fighter.stun > 0) || grapple != nil
            return
        }
        root.position = SCNVector3(Float(fighter.x) / 1000 + hitStopShiverX, Float(fighter.y) / 1000, 0)
        let yaw: Float = fighter.facing > 0 ? .pi / 2 : -.pi / 2
        orient(yaw: yaw, worldRoll: fighter.knockdown > 0 ? Float(fighter.facing) * -.pi / 2 : 0)
        if fighter.knockdown > 0 { root.position.y = 0.25; root.position.x -= Float(fighter.facing) * 0.95 }
        for joint in [leftElbow, rightElbow, leftKnee, rightKnee] { joint.eulerAngles = SCNVector3Zero }
        for foot in feet { foot.eulerAngles = SCNVector3Zero }
        let swing = fighter.walking ? sin(Float(frame) * 0.24) * 0.5 : 0
        leftLeg.eulerAngles.x = swing; rightLeg.eulerAngles.x = -swing
        leftArm.eulerAngles.x = -0.35 - swing * 0.3; rightArm.eulerAngles.x = -0.35 + swing * 0.3
        if fighter.y > 0 { leftLeg.eulerAngles.x = -0.7; rightLeg.eulerAngles.x = 0.45 }
        shield.isHidden = !(fighter.guarding && fighter.stun > 0)
        if fighter.guarding && fighter.stun > 0 { leftArm.eulerAngles.x = -1.2; rightArm.eulerAngles.x = -1.4 }
        if let shogun, shogun.heavyChargeTicks > 0 {
            let ratio = min(1, Float(shogun.heavyChargeTicks) / Float(DuelShogunState.heavyFullChargeTicks))
            rightArm.eulerAngles.x = 0.85 + 0.55 * ratio
            leftArm.eulerAngles.x = 0.65 + 0.40 * ratio
            orient(yaw: yaw, worldRoll: Float(fighter.facing) * 0.14 * ratio)
        }
        var armoredPose = false
        if let attack = fighter.attack {
            let data = DuelGame.data(attack.move, hero: fighter.hero, chargeTicks: attack.chargeTicks, ruleset: .shadowArena)
            armoredPose = data.armorStart >= 0 && attack.age >= data.armorStart && attack.age < data.armorEnd
            let recovery = Float(max(0, attack.age - data.startup - data.active)) / Float(max(1, data.recovery))
            let pose: Float = attack.age < data.startup ? 0.5 : -1.65 + min(1, recovery) * 1.3
            if fighter.hero == .wuYong && attack.move == .skill1 {
                let kickPhase: Float = attack.age < data.startup ? 0.4 : -1.45 + min(1, recovery) * 1.15
                rightLeg.eulerAngles.x = kickPhase
                rightKnee.eulerAngles.x = attack.age < data.startup ? 1.1 : 0.15
                orient(yaw: yaw, worldRoll: -Float(fighter.facing) * 0.12)
            } else if fighter.hero == .wuYong && attack.move == .shogunFierceReprisal {
                rightArm.eulerAngles.x = attack.age < data.startup ? -2.3 : -0.35 + min(1, recovery) * 0.8
                leftArm.eulerAngles.x = -1.6
                orient(yaw: yaw, worldRoll: -Float(fighter.facing) * 0.22)
            } else if fighter.hero == .wuYong && attack.move == .shogunDespotism {
                rightArm.eulerAngles.x = attack.age < data.startup ? 0.45 : -2.25 + min(1, recovery) * 1.5
                leftArm.eulerAngles.x = -0.9
            } else if attack.move == .inquisitorLightSpin {
                // Tower's Dogma: full spinning golden greatsword cleave!
                let spin = Float(attack.age) / Float(max(1, data.duration)) * .pi * 2 * Float(fighter.facing)
                rightArm.eulerAngles.x = -1.45; leftArm.eulerAngles.x = -1.20
                orient(yaw: yaw + spin, worldRoll: -Float(fighter.facing) * 0.14)
            } else if attack.move == .midnightRemoval {
                // Midnight Removal: dual-ninjato cross execute!
                let crossPose: Float = attack.age < data.startup ? 0.65 : -1.95 + min(1, recovery) * 1.4
                rightArm.eulerAngles.x = crossPose; leftArm.eulerAngles.x = crossPose
                orient(yaw: yaw, worldRoll: -Float(fighter.facing) * 0.20)
            } else {
                if attack.move == .cross { leftArm.eulerAngles.x = pose }
                else { rightArm.eulerAngles.x = pose }
                if attack.move == .heavy || attack.move == .skill2 { leftArm.eulerAngles.x = pose }
                if attack.move == .ultimate {
                    leftArm.eulerAngles.x = -0.75; rightArm.eulerAngles.x = -0.8
                    leftElbow.eulerAngles.x = -0.45; rightElbow.eulerAngles.x = -0.40
                    orient(yaw: yaw, worldRoll: -Float(fighter.facing) * 0.10)
                }
            }
        }
        if let hold = grapple {
            shield.isHidden = true
            let fall = min(1, Float(hold.age) / Float(DuelGame.Grapple.takedownTicks))
            let eased = fall * fall * (3 - 2 * fall)
            let release = max(0, Float(hold.age - DuelGame.Grapple.takedownTicks - DuelGame.Grapple.holdTicks) / Float(DuelGame.Grapple.releaseTicks))
            let direction = Float(hold.direction)
            if index == hold.attacker {
                let crouch = eased * (1 - release)
                root.position.x -= direction * 0.05 * crouch
                root.position.y = -0.38 * crouch; root.position.z = 0.55 * eased
                orient(yaw: yaw, worldRoll: -direction * 0.20 * crouch)
                leftLeg.eulerAngles.x = -0.90 * crouch; rightLeg.eulerAngles.x = -0.82 * crouch
                leftKnee.eulerAngles.x = 2.38 * crouch; rightKnee.eulerAngles.x = 2.36 * crouch
                feet[0].eulerAngles.x = -(leftLeg.eulerAngles.x + leftKnee.eulerAngles.x + 0.20 * crouch)
                feet[1].eulerAngles.x = -(rightLeg.eulerAngles.x + rightKnee.eulerAngles.x + 0.20 * crouch)
                let lowestSole = min(feet[0].worldPosition.y, feet[1].worldPosition.y) - 0.075
                root.position.y += max(0, -0.05 - lowestSole)
                let gripArm = direction > 0 ? rightArm : leftArm, gripElbow = direction > 0 ? rightElbow : leftElbow
                let supportArm = direction > 0 ? leftArm : rightArm, supportElbow = direction > 0 ? leftElbow : rightElbow
                supportArm.eulerAngles.x = -0.85 + 0.40 * crouch; gripArm.eulerAngles.x = -0.80 + 0.30 * crouch
                supportElbow.eulerAngles.x = -0.35; gripElbow.eulerAngles.x = -0.20
            } else {
                root.position.x += direction * (1.35 * eased + 0.30 * release)
                root.position.y = 0.25 * eased + sin(fall * .pi) * 0.25
                root.position.z = -0.08 * eased; orient(yaw: yaw, worldRoll: direction * .pi / 2 * eased)
                leftLeg.eulerAngles.x = -0.12; rightLeg.eulerAngles.x = 0.12
                leftKnee.eulerAngles.x = 0.18; rightKnee.eulerAngles.x = 0.35
                let heldArm = direction > 0 ? rightArm : leftArm, heldElbow = direction > 0 ? rightElbow : leftElbow
                let freeArm = direction > 0 ? leftArm : rightArm, freeElbow = direction > 0 ? leftElbow : rightElbow
                freeArm.eulerAngles.x = -0.90 * eased; heldArm.eulerAngles.x = -3.50 * eased
                freeElbow.eulerAngles.x = -0.55 * eased; heldElbow.eulerAngles.x = 0
            }
        }
        // Midnight Shadow Shift: phase transparently out!
        if case .midnight(let mid) = arenaKit, mid.isPhasedOut {
            root.opacity = 0.24
        } else {
            root.opacity = 1.0
        }
        let bodyEmission: UIColor
        let bladeEmission: UIColor
        if fighter.flash > 0 {
            bodyEmission = UIColor(red: 0.25, green: 0.10, blue: 0.02, alpha: 1)
            bladeEmission = UIColor.black
        } else if let shogun, shogun.isCataclysm {
            bodyEmission = UIColor(red: 0.42, green: 0.04, blue: 0.10, alpha: 1)
            bladeEmission = UIColor(red: 0.72, green: 0.08, blue: 0.16, alpha: 1)
        } else if let shogun, shogun.isInShadow {
            bodyEmission = UIColor(red: 0.18, green: 0.05, blue: 0.32, alpha: 1)
            bladeEmission = UIColor(red: 0.35, green: 0.10, blue: 0.65, alpha: 1)
        } else if let shogun, shogun.heavyChargeTicks > 0 {
            let r = CGFloat(min(1, Float(shogun.heavyChargeTicks) / Float(DuelShogunState.heavyFullChargeTicks)))
            bodyEmission = UIColor(red: 0.35 * r, green: 0.20 * r, blue: 0.02, alpha: 1)
            bladeEmission = UIColor(red: 0.60, green: 0.36, blue: 0.05, alpha: 1)
        } else if case .inquisitor(let inq) = arenaKit, inq.isInFormOfLight {
            bodyEmission = UIColor(red: 0.44, green: 0.32, blue: 0.06, alpha: 1)
            bladeEmission = UIColor(red: 0.78, green: 0.58, blue: 0.10, alpha: 1)
        } else if case .nonna(let nonna) = arenaKit, nonna.isInFlameForm {
            bodyEmission = UIColor(red: 0.50, green: 0.14, blue: 0.03, alpha: 1)
            bladeEmission = UIColor(red: 0.85, green: 0.26, blue: 0.04, alpha: 1)
        } else if case .nonna(let nonna) = arenaKit, nonna.empoweredStrikeReady {
            bodyEmission = UIColor(red: 0.22, green: 0.08, blue: 0.02, alpha: 1)
            bladeEmission = UIColor(red: 0.64, green: 0.28, blue: 0.04, alpha: 1)
        } else if case .midnight(let mid) = arenaKit, mid.isPhasedOut {
            bodyEmission = UIColor(red: 0.24, green: 0.08, blue: 0.52, alpha: 1)
            bladeEmission = UIColor(red: 0.42, green: 0.14, blue: 0.74, alpha: 1)
        } else if case .midnight(let mid) = arenaKit, mid.isInBlinkStance {
            bodyEmission = UIColor(red: 0.14, green: 0.28, blue: 0.42, alpha: 1)
            bladeEmission = UIColor(red: 0.28, green: 0.58, blue: 0.82, alpha: 1)
        } else if case .midnight(let mid) = arenaKit, mid.isInShadowForm {
            bodyEmission = UIColor(red: 0.20, green: 0.04, blue: 0.36, alpha: 1)
            bladeEmission = UIColor(red: 0.52, green: 0.10, blue: 0.78, alpha: 1)
        } else if armoredPose {
            bodyEmission = UIColor(red: 0.32, green: 0.26, blue: 0.08, alpha: 1)
            bladeEmission = UIColor(red: 0.45, green: 0.34, blue: 0.10, alpha: 1)
        } else {
            bodyEmission = UIColor.black
            bladeEmission = UIColor.black
        }
        body.geometry?.firstMaterial?.emission.contents = bodyEmission
        for blade in weaponBlades {
            blade.geometry?.firstMaterial?.emission.contents = bladeEmission
        }
    }
}

/// Renders Wu Yong's asynchronous Shadow Retinue phantom samurai (死士随从 / Absolute Power)
/// using the sculpted dark-lacquer PBR armored samurai + kabuto + odachi GLB.
@MainActor
private final class DuelShogunCompanionNode {
    let root = SCNNode()
    private let rig = SCNNode()
    private let smokeAnchor = SCNNode()
    private let strikeSlashNode: SCNNode
    private var shadowNodes: [SCNNode] = []
    private var armorMaterials: [SCNMaterial] = []
    private let inkSmoke = SCNParticleSystem()
    private var currentZ: Float = -0.58
    private var lastArmorEmission: UIColor?
    private var lastCastsShadow = false

    init() {
        root.opacity = 0.0
        root.isHidden = true
        root.addChildNode(rig)

        // Crisp ice-cyan horizontal katana slash arc sized 1:1 with companionStrikeReach (1.08m)!
        let slashPlane = SCNPlane(width: 1.04, height: 0.48)
        slashPlane.materials = [DuelOriginalVFX.makeHDRGlowMaterial(
            texture: DuelProceduralVFXAssets.slashCrescent,
            color: UIColor(red: 0.36, green: 0.90, blue: 1.0, alpha: 0.96),
            hdrBoost: 1.85
        )]
        strikeSlashNode = SCNNode(geometry: slashPlane)
        strikeSlashNode.position = SCNVector3(0.46, 1.08, 0.14)
        strikeSlashNode.eulerAngles = SCNVector3(0.18, 0, -0.08)
        strikeSlashNode.castsShadow = false
        strikeSlashNode.renderingOrder = 19
        strikeSlashNode.isHidden = true
        rig.addChildNode(strikeSlashNode)

        if let model = DuelEnvironmentAssetCache.cachedRetainer() {
            let inst = model.instantiate()
            inst.root.enumerateHierarchy { node, _ in
                if node.geometry != nil {
                    node.castsShadow = false
                    shadowNodes.append(node)
                }
                for mat in node.geometry?.materials ?? [] {
                    let matName = (mat.name ?? "").lowercased()
                    if matName.contains("eye") {
                        mat.emission.intensity = 3.2
                    } else {
                        armorMaterials.append(mat)
                    }
                }
            }
            rig.addChildNode(inst.root)
        }

        smokeAnchor.position = SCNVector3(0, 0.95, 0)
        rig.addChildNode(smokeAnchor)

        // Subtle ink-smoke wisps visible ONLY when the Retainer materializes for an attack!
        inkSmoke.particleImage = DuelProceduralVFXAssets.smokeWisp
        inkSmoke.particleColor = UIColor(red: 0.05, green: 0.09, blue: 0.14, alpha: 0.34)
        inkSmoke.birthRate = 0
        inkSmoke.particleLifeSpan = 0.36
        inkSmoke.particleSize = 0.18
        inkSmoke.particleSizeVariation = 0.06
        inkSmoke.particleVelocity = 0.38
        inkSmoke.spreadingAngle = 28
        inkSmoke.emittingDirection = SCNVector3(0, 1, 0)
        inkSmoke.blendMode = .alpha
        inkSmoke.isLightingEnabled = false
        smokeAnchor.addParticleSystem(inkSmoke)
    }

    func pose(_ shogun: DuelShogunState, frame: Int) {
        // Keep the arena crisp and uncluttered when idle: the Shadow Retainer stays dissolved in
        // shadow during .follow/.unconscious and materializes dramatically ONLY on Ranged summon!
        let isActionPhase = shogun.companionPhase == .windup ||
            shogun.companionPhase == .strike ||
            shogun.companionPhase == .recover
        if !isActionPhase {
            if !root.isHidden {
                root.isHidden = true
                root.opacity = 0.0
                strikeSlashNode.isHidden = true
                inkSmoke.birthRate = 0
                if lastCastsShadow {
                    lastCastsShadow = false
                    shadowNodes.forEach { $0.castsShadow = false }
                }
            }
            return
        }

        if root.isHidden {
            root.isHidden = false
            currentZ = -0.46
        }

        // DuelProp_ShogunRetainer.glb faces +X at yaw = 0 and -X at yaw = .pi.
        let yaw: Float = shogun.companionFacing > 0 ? 0 : .pi
        let targetZ: Float = shogun.companionPhase == .strike ? -0.14 : -0.34
        currentZ += (targetZ - currentZ) * 0.32

        let lungeX: Float
        let leanForward: Float
        let targetOpacity: CGFloat
        let smokeRate: CGFloat
        let armorEmission: UIColor
        switch shogun.companionPhase {
        case .windup:
            let t = min(1.0, CGFloat(shogun.companionTimer) / CGFloat(max(1, DuelShogunState.companionWindupTicks)))
            lungeX = -Float(shogun.companionFacing) * 0.14
            leanForward = -0.16
            targetOpacity = 0.35 + 0.57 * t
            smokeRate = 8
            armorEmission = UIColor(red: 0.06, green: 0.22, blue: 0.34, alpha: 1)
            strikeSlashNode.isHidden = true
        case .strike:
            let t = min(1.0, Float(shogun.companionTimer) / Float(max(1, DuelShogunState.companionStrikeTicks)))
            lungeX = Float(shogun.companionFacing) * 0.28
            leanForward = 0.30
            targetOpacity = 0.96
            smokeRate = 10
            armorEmission = UIColor(red: 0.10, green: 0.34, blue: 0.48, alpha: 1)
            strikeSlashNode.isHidden = false
            let slashScale = 0.72 + 0.48 * t
            strikeSlashNode.scale = SCNVector3(slashScale, slashScale, 1)
            strikeSlashNode.opacity = CGFloat(max(0.0, 1.0 - t * 0.72))
        case .recover:
            let t = min(1.0, CGFloat(shogun.companionTimer) / CGFloat(max(1, DuelShogunState.companionRecoverTicks)))
            lungeX = Float(shogun.companionFacing) * 0.10
            leanForward = 0.10
            targetOpacity = max(0.0, 0.90 * (1.0 - t))
            smokeRate = t < 0.5 ? 5 : 0
            armorEmission = UIColor(red: 0.04, green: 0.14, blue: 0.22, alpha: 1)
            strikeSlashNode.isHidden = true
        case .follow, .unconscious:
            return
        }

        let shouldCastShadow = targetOpacity >= 0.82
        if shouldCastShadow != lastCastsShadow {
            lastCastsShadow = shouldCastShadow
            shadowNodes.forEach { $0.castsShadow = shouldCastShadow }
        }

        root.position = SCNVector3(
            Float(shogun.companionX) / 1000 + lungeX,
            0.0,
            currentZ
        )
        root.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        // Negative local Z rotation tilts +Y forward toward local +X.
        rig.eulerAngles = SCNVector3(0, 0, -leanForward)
        root.opacity = targetOpacity
        inkSmoke.birthRate = smokeRate

        if lastArmorEmission != armorEmission {
            lastArmorEmission = armorEmission
            for mat in armorMaterials {
                mat.emission.contents = armorEmission
            }
        }
    }
}

/// Renders Liu Quanwei (Nonna)'s Blazing Hunt sculpted 3D PBR obsidian-and-molten-flame Spirit Wolf (花焰灵狼).
@MainActor
private final class DuelSpiritWolfNode {
    let root = SCNNode()
    private let rig = SCNNode()
    private let usesGLB: Bool

    init() {
        root.addChildNode(rig)
        let tailAnchor = SCNNode()

        if let model = DuelEnvironmentAssetCache.cachedSpiritWolf() {
            usesGLB = true
            let inst = model.instantiate()
            inst.root.scale = SCNVector3(0.92, 0.92, 0.92)
            inst.root.enumerateHierarchy { node, _ in
                node.castsShadow = (node.geometry != nil)
                for mat in node.geometry?.materials ?? [] {
                    let nm = (mat.name ?? "").lowercased()
                    if nm.contains("eye") {
                        mat.emission.intensity = 3.8
                    } else if nm.contains("flame") {
                        mat.emission.intensity = 2.4
                    } else {
                        mat.emission.intensity = 1.25
                    }
                }
            }
            rig.addChildNode(inst.root)
            tailAnchor.position = SCNVector3(-0.72, 0.62, 0)
            rig.addChildNode(tailAnchor)
        } else {
            usesGLB = false
            func spiritPart(_ geom: SCNGeometry, alpha: CGFloat = 0.62) -> SCNNode {
                let m = SCNMaterial()
                m.diffuse.contents = UIColor(red: 1.0, green: 0.48, blue: 0.10, alpha: alpha)
                m.emission.contents = UIColor(red: 1.0, green: 0.40, blue: 0.06, alpha: 1)
                m.lightingModel = .constant; m.blendMode = .add; m.writesToDepthBuffer = false
                geom.materials = [m]
                let n = SCNNode(geometry: geom); n.castsShadow = false
                return n
            }
            let torso = spiritPart(SCNCapsule(capRadius: 0.14, height: 0.76), alpha: 0.58)
            torso.eulerAngles.x = .pi / 2; torso.position = SCNVector3(0, 0.54, 0)
            rig.addChildNode(torso)
            let snout = spiritPart(SCNCone(topRadius: 0.03, bottomRadius: 0.12, height: 0.34), alpha: 0.78)
            snout.eulerAngles.x = .pi / 2; snout.position = SCNVector3(0, 0.64, 0.50)
            rig.addChildNode(snout)
            tailAnchor.position = SCNVector3(0, 0.60, -0.50)
            rig.addChildNode(tailAnchor)
        }

        let fireWisp = SCNParticleSystem()
        fireWisp.particleImage = DuelProceduralVFXAssets.smokeWisp
        fireWisp.particleColor = UIColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 0.45)
        fireWisp.birthRate = 28; fireWisp.particleLifeSpan = 0.34; fireWisp.particleSize = 0.30
        fireWisp.particleVelocity = 1.3; fireWisp.spreadingAngle = 28; fireWisp.blendMode = .additive
        fireWisp.isLightingEnabled = false
        tailAnchor.addParticleSystem(fireWisp)

        let embers = SCNParticleSystem()
        embers.particleImage = DuelProceduralVFXAssets.sparkNeedle
        embers.particleColor = UIColor(red: 1.0, green: 0.84, blue: 0.32, alpha: 1)
        embers.birthRate = 42; embers.particleLifeSpan = 0.30; embers.particleSize = 0.075
        embers.particleVelocity = 2.6; embers.stretchFactor = 0.06; embers.spreadingAngle = 32
        embers.blendMode = .additive; embers.isLightingEnabled = false
        tailAnchor.addParticleSystem(embers)
    }

    func pose(_ nonna: DuelNonnaState, frame: Int) {
        guard nonna.wolfActive else { root.isHidden = true; return }
        root.isHidden = false
        let phase = Float(frame) * 0.40
        let leap = abs(sin(phase)) * 0.22
        root.position = SCNVector3(Float(nonna.wolfX) / 1000, leap, 0.20)
        if usesGLB {
            // DuelProp_SpiritWolf.glb faces +X at yaw = 0 and -X at yaw = .pi.
            let yaw: Float = nonna.wolfFacing > 0 ? 0 : .pi
            root.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            rig.eulerAngles = SCNVector3(0, 0, cos(phase) * 0.16)
        } else {
            let yaw: Float = nonna.wolfFacing > 0 ? .pi / 2 : -.pi / 2
            root.eulerAngles = SCNVector3(0, yaw, 0)
        }
    }
}

/// Renders Liu Quanwei (Nonna)'s Fire Grip sculpted 3D PBR obsidian-and-solar-flame Spirit Owl (烈焰灵枭).
@MainActor
private final class DuelSpiritOwlNode {
    let root = SCNNode()
    private let rig = SCNNode()
    private let usesGLB: Bool
    private var leftWing: SCNNode?
    private var rightWing: SCNNode?

    init() {
        root.addChildNode(rig)
        let trailAnchor = SCNNode()

        if let model = DuelEnvironmentAssetCache.cachedSpiritOwl() {
            usesGLB = true
            let inst = model.instantiate()
            inst.root.scale = SCNVector3(0.86, 0.86, 0.86)
            inst.root.enumerateHierarchy { node, _ in
                node.castsShadow = false
                for mat in node.geometry?.materials ?? [] {
                    let nm = (mat.name ?? "").lowercased()
                    if nm.contains("eye") {
                        mat.emission.intensity = 4.2
                    } else if nm.contains("solar") {
                        mat.emission.intensity = 2.6
                    } else {
                        mat.emission.intensity = 1.20
                    }
                }
            }
            rig.addChildNode(inst.root)
            trailAnchor.position = SCNVector3(-0.34, 0.0, 0)
            rig.addChildNode(trailAnchor)
        } else {
            usesGLB = false
            let bodyGeom = SCNSphere(radius: 0.13)
            let bodyMat = SCNMaterial()
            bodyMat.diffuse.contents = UIColor(red: 1.0, green: 0.72, blue: 0.22, alpha: 0.82)
            bodyMat.emission.contents = UIColor(red: 1.0, green: 0.56, blue: 0.12, alpha: 1)
            bodyMat.lightingModel = .constant; bodyMat.blendMode = .add; bodyMat.writesToDepthBuffer = false
            bodyGeom.materials = [bodyMat]
            let core = SCNNode(geometry: bodyGeom)
            core.scale = SCNVector3(0.85, 0.90, 1.40); core.castsShadow = false
            rig.addChildNode(core)

            func makeWing(sign: Float) -> SCNNode {
                let pivot = SCNNode()
                pivot.position = SCNVector3(sign * 0.08, 0.02, 0)
                let plane = SCNPlane(width: 0.64, height: 0.34)
                plane.materials = [DuelOriginalVFX.makeHDRGlowMaterial(
                    texture: DuelProceduralVFXAssets.slashCrescent,
                    color: UIColor(red: 1.0, green: 0.58, blue: 0.14, alpha: 0.96),
                    hdrBoost: 2.25
                )]
                let wingMesh = SCNNode(geometry: plane)
                wingMesh.position = SCNVector3(sign * 0.28, 0, -0.02)
                wingMesh.eulerAngles = SCNVector3(-Float.pi / 2, sign > 0 ? 0 : .pi, 0)
                wingMesh.castsShadow = false
                pivot.addChildNode(wingMesh)
                return pivot
            }
            let lw = makeWing(sign: -1); let rw = makeWing(sign: 1)
            leftWing = lw; rightWing = rw
            rig.addChildNode(lw); rig.addChildNode(rw)
            rig.addChildNode(trailAnchor)
        }

        let wingTrail = SCNParticleSystem()
        wingTrail.particleImage = DuelProceduralVFXAssets.sparkNeedle
        wingTrail.particleColor = UIColor(red: 1.0, green: 0.78, blue: 0.28, alpha: 1)
        wingTrail.birthRate = 38; wingTrail.particleLifeSpan = 0.28; wingTrail.particleSize = 0.07
        wingTrail.particleVelocity = 1.6; wingTrail.stretchFactor = 0.05; wingTrail.spreadingAngle = 35
        wingTrail.blendMode = .additive; wingTrail.isLightingEnabled = false
        trailAnchor.addParticleSystem(wingTrail)
    }

    func pose(_ nonna: DuelNonnaState, frame: Int) {
        guard nonna.owlPhase != .idle else { root.isHidden = true; return }
        root.isHidden = false
        let facing: Int = nonna.owlPhase == .returning ? -nonna.owlFacing : nonna.owlFacing
        let bob = sin(Float(frame) * 0.28) * 0.10
        root.position = SCNVector3(Float(nonna.owlX) / 1000, 1.48 + bob, 0.22)
        if usesGLB {
            // DuelProp_SpiritOwl.glb faces +X at yaw = 0 and -X at yaw = .pi.
            let yaw: Float = facing > 0 ? 0 : .pi
            root.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
            let bank = sin(Float(frame) * 0.42) * 0.18
            let pitch: Float = nonna.owlPhase == .latched ? 0.12 : -0.14
            rig.eulerAngles = SCNVector3(bank, 0, pitch)
        } else {
            let yaw: Float = facing > 0 ? .pi / 2 : -.pi / 2
            root.eulerAngles = SCNVector3(0, yaw, 0)
            let flap = sin(Float(frame) * 0.52) * 0.56
            leftWing?.eulerAngles.z = flap
            rightWing?.eulerAngles.z = -flap
        }
    }
}

/// Renders Xu Xiao's (King of the Legion) ghostly iron 3D Shadow Chain (`DuelProp_LegionChain.glb`,
/// tiled across up to 4 unit-length segments so torus links keep crisp 1:1 proportions instead of stretching).
@MainActor
private final class DuelLegionChainNode {
    let root = SCNNode()
    private var segments: [SCNNode] = []
    private let tipCuffNode: SCNNode
    private let maxSegments = 5

    init() {
        let model = DuelEnvironmentAssetCache.cachedLegionChain()
        let linkMat = SCNMaterial()
        linkMat.lightingModel = .physicallyBased
        linkMat.diffuse.contents = UIColor(red: 0.14, green: 0.34, blue: 0.42, alpha: 1)
        linkMat.metalness.contents = 0.85
        linkMat.roughness.contents = 0.25
        linkMat.emission.contents = UIColor(red: 0.22, green: 0.78, blue: 0.96, alpha: 1)
        linkMat.emission.intensity = 1.6

        for idx in 0..<maxSegments {
            let seg = SCNNode()
            seg.position = SCNVector3(Float(idx), 0, 0)
            if let model {
                let inst = model.instantiate()
                inst.root.enumerateHierarchy { node, _ in
                    node.castsShadow = false
                    for mat in node.geometry?.materials ?? [] {
                        mat.emission.intensity = 1.65
                    }
                }
                seg.addChildNode(inst.root)
            } else {
                // Crisp procedural ghostly metallic chain fallback when private pack GLB is absent.
                for i in 0..<12 {
                    let torus = SCNTorus(ringRadius: 0.042, pipeRadius: 0.013)
                    torus.materials = [linkMat]
                    let n = SCNNode(geometry: torus)
                    n.position = SCNVector3(Float(i) * (0.94 / 12.0) + 0.03, 0, 0)
                    n.eulerAngles = SCNVector3(i % 2 == 0 ? Float.pi / 2 : 0, 0, 0)
                    n.castsShadow = false
                    seg.addChildNode(n)
                }
            }
            seg.isHidden = true
            root.addChildNode(seg)
            segments.append(seg)
        }

        // Single forged-iron snare shackle positioned ONLY at the leading tip of the chain!
        let cuff = SCNTorus(ringRadius: 0.11, pipeRadius: 0.022)
        cuff.materials = [linkMat]
        tipCuffNode = SCNNode(geometry: cuff)
        tipCuffNode.eulerAngles = SCNVector3(0, Float.pi / 2, 0)
        tipCuffNode.castsShadow = false
        tipCuffNode.isHidden = true
        root.addChildNode(tipCuffNode)
    }

    func pose(_ lk: DuelLegionKingState, origin: SIMD3<Float>, facing: Int, target: DuelGame.Fighter, frame: Int) {
        guard lk.chainActiveTicks > 0 else {
            root.isHidden = true
            tipCuffNode.isHidden = true
            return
        }
        root.isHidden = false
        let endX = lk.chainSnagged ? Float(target.x) / 1000 : Float(lk.chainTargetX) / 1000
        let endY = lk.chainSnagged ? (Float(target.y) / 1000 + 1.12) : origin.y
        let endPos = SIMD3<Float>(endX, endY, origin.z)
        let delta = endPos - origin
        let fullLen = max(0.35, simd_length(delta))
        // Sync visual extension 1:1 with DuelShadowArenaCollision's active hitbox duration!
        let activeTicks = max(12, DuelGame.data(.legionShadowChain, hero: .gale, ruleset: .shadowArena).active)
        let totalTicks = activeTicks + 2
        let extendTicks = max(4, Int((Double(activeTicks) * 0.55).rounded()))
        let elapsed = max(0, totalTicks - lk.chainActiveTicks)
        let extendFrac: Float = lk.chainSnagged
            ? 1.0
            : (elapsed < extendTicks
               ? Float(elapsed + 1) / Float(extendTicks)
               : (lk.chainActiveTicks <= 3 ? Float(lk.chainActiveTicks) / 3.0 : 1.0))
        let length = min(Float(maxSegments), max(0.30, fullLen * extendFrac))
        root.position = SCNVector3(origin.x, origin.y, origin.z)
        let dir = delta / fullLen
        let yaw = atan2(-dir.z, dir.x)
        let pitch = asin(max(-0.95, min(0.95, dir.y)))
        let whipRoll = sin(Float(frame) * 0.55) * (lk.chainSnagged ? 0.04 : 0.18)
        root.simdOrientation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) *
            simd_quatf(angle: pitch, axis: SIMD3<Float>(0, 0, 1)) *
            simd_quatf(angle: whipRoll, axis: SIMD3<Float>(1, 0, 0))
        // Tile segments end-to-end with subtle physical catenary gravity sag when flying, pulling taut on snag!
        let activeCount = max(1, min(maxSegments, Int(ceil(length))))
        let perSeg = length / Float(activeCount)
        let maxSag: Float = lk.chainSnagged ? 0.02 : min(0.16, length * 0.055)
        for (i, seg) in segments.enumerated() {
            if i < activeCount {
                seg.isHidden = false
                let uMid = (Float(i) + 0.5) / Float(activeCount)
                let sagY = -sin(uMid * Float.pi) * maxSag
                let slopeAngle = -cos(uMid * Float.pi) * maxSag * 1.4
                seg.position = SCNVector3(Float(i) * perSeg, sagY, 0)
                seg.eulerAngles = SCNVector3(0, 0, slopeAngle)
                seg.scale = SCNVector3(perSeg, 1.0, 1.0)
            } else {
                seg.isHidden = true
            }
        }
        tipCuffNode.isHidden = false
        tipCuffNode.position = SCNVector3(length, 0, 0)
        tipCuffNode.scale = lk.chainSnagged ? SCNVector3(1.18, 1.18, 1.18) : SCNVector3(1.0, 1.0, 1.0)
    }
}

/// Renders Sun Deng's (Monkey King) sculpted upright Ascension Jingu Pillar (`DuelProp_MonkeyPillar.glb`)
/// calibrated to 1.89m peak height so Sun Deng balances cleanly atop the cap without pelvis clipping.
@MainActor
private final class DuelMonkeyPillarNode {
    let root = SCNNode()
    private let rig = SCNNode()
    private var shadowNodes: [SCNNode] = []

    init() {
        root.addChildNode(rig)
        if let model = DuelEnvironmentAssetCache.cachedMonkeyPillar() {
            let inst = model.instantiate()
            DuelCascadeurCharacterInstance.applySF4PBRCalibration(to: inst.root)
            inst.root.enumerateHierarchy { node, _ in
                if node.geometry != nil {
                    node.castsShadow = true
                    shadowNodes.append(node)
                }
                node.categoryBitMask = DuelLightingCategory.world
            }
            rig.addChildNode(inst.root)
        } else {
            // Sculpted crimson-lacquer & burnished imperial gold Jingu Pillar fallback when private pack GLB is absent.
            let shaftMat = SCNMaterial()
            shaftMat.lightingModel = .physicallyBased
            shaftMat.diffuse.contents = UIColor(red: 0.62, green: 0.12, blue: 0.09, alpha: 1)
            shaftMat.roughness.contents = 0.35
            shaftMat.metalness.contents = 0.18
            let goldMat = SCNMaterial()
            goldMat.lightingModel = .physicallyBased
            goldMat.diffuse.contents = UIColor(red: 0.90, green: 0.72, blue: 0.24, alpha: 1)
            goldMat.metalness.contents = 0.88
            goldMat.roughness.contents = 0.24
            goldMat.emission.contents = UIColor(red: 0.32, green: 0.22, blue: 0.04, alpha: 1)

            let shaft = SCNCylinder(radius: 0.13, height: 2.22)
            shaft.materials = [shaftMat]
            let shaftNode = SCNNode(geometry: shaft)
            shaftNode.position = SCNVector3(0, 1.11, 0)
            rig.addChildNode(shaftNode)

            for yPos in [0.16, 2.08] as [Float] {
                let cap = SCNCylinder(radius: 0.165, height: 0.30)
                cap.materials = [goldMat]
                let capNode = SCNNode(geometry: cap)
                capNode.position = SCNVector3(0, yPos, 0)
                rig.addChildNode(capNode)
            }
        }
        let aura = SCNParticleSystem()
        aura.particleImage = DuelProceduralVFXAssets.sparkNeedle
        aura.particleColor = UIColor(red: 1.0, green: 0.84, blue: 0.32, alpha: 0.92)
        aura.birthRate = 24
        aura.particleLifeSpan = 0.40
        aura.particleSize = 0.06
        aura.particleVelocity = 1.4
        aura.spreadingAngle = 35
        aura.blendMode = .additive
        aura.isLightingEnabled = false
        let baseEmitter = SCNNode()
        baseEmitter.position = SCNVector3(0, 0.12, 0)
        baseEmitter.addParticleSystem(aura)
        root.addChildNode(baseEmitter)
    }

    private var wasVisible = false
    private var appearAge = 0
    private var currentZ: Float = 0.0

    func pose(_ mk: DuelMonkeyKingState, frame: Int) {
        guard mk.pillarShowTicks > 0 else {
            root.isHidden = true
            wasVisible = false
            appearAge = 0
            return
        }
        if !wasVisible {
            wasVisible = true
            appearAge = 0
            currentZ = mk.isPerchedOnPillar ? 0.0 : -0.26
        } else {
            appearAge = min(60, appearAge + 1)
        }
        root.isHidden = false
        // Explosive ground-burst emergence rising cleanly UP from beneath the courtyard stone (never a squat squashed drum!).
        let emergeY: Float
        if appearAge < 5 {
            let u = Float(appearAge + 1) / 5.0
            let ease = 1.0 - (1.0 - u) * (1.0 - u)
            emergeY = -1.95 * (1.0 - ease)
        } else {
            emergeY = 0.0
        }
        // Smooth underground sink + opacity dissolve on disappear (never squashes Y into a mini red cylinder!).
        let fade: Float = mk.pillarShowTicks < 10 ? max(0.0, Float(mk.pillarShowTicks) / 10.0) : 1.0
        let sinkY: Float = -2.20 * (1.0 - fade)
        let targetZ: Float = mk.isPerchedOnPillar ? 0.0 : -0.26
        currentZ += (targetZ - currentZ) * 0.22
        root.position = SCNVector3(Float(mk.pillarX) / 1000, emergeY + sinkY, currentZ)
        root.opacity = CGFloat(fade)
        let shouldCast = fade >= 0.65 && emergeY > -0.5
        for node in shadowNodes where node.castsShadow != shouldCast {
            node.castsShadow = shouldCast
        }
        // Fixed 0.84x vertical calibration aligns 2.25m pillar top to 1.89m beneath Monkey King's 2.12m perch pelvis.
        rig.scale = SCNVector3(1.0, 0.84, 1.0)
        rig.eulerAngles = SCNVector3(0, sin(Float(frame) * 0.04) * 0.05, 0)
    }
}





