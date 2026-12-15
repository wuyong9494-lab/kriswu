import Foundation
import GameKit
import ReplayKit
import StoreKit
import UIKit

// MARK: - 1. Game Center Leaderboards & Achievements (Zero-Friction Non-Blocking Auth)

@MainActor
final class DuelGameCenterService: ObservableObject {
    enum LeaderboardID: String {
        case riftTowerBestFloor = "com.kriswu.bladerift.lb.tower_floor"
        case totalMasteryXP = "com.kriswu.bladerift.lb.mastery_xp"
    }

    enum AchievementID: String, CaseIterable {
        case firstPerfectParry = "com.kriswu.bladerift.ach.first_parry"
        case firstPerfectEvade = "com.kriswu.bladerift.ach.first_evade"
        case firstGuardBreak = "com.kriswu.bladerift.ach.first_guard_break"
        case comboFiveHit = "com.kriswu.bladerift.ach.combo_5"
        case towerAct1Clear = "com.kriswu.bladerift.ach.tower_act1"
        case towerFullClear = "com.kriswu.bladerift.ach.tower_9_clear"
        case dojoTrialClear = "com.kriswu.bladerift.ach.dojo_first"
        case dojoHeroMaster = "com.kriswu.bladerift.ach.dojo_hero_master"
        case heroMasteryLevel5 = "com.kriswu.bladerift.ach.mastery_lv5"
        case flawlessVictory = "com.kriswu.bladerift.ach.flawless_round"
        case firstRiftExecution = "com.kriswu.bladerift.ach.first_deathblow"
        case standoffMaster = "com.kriswu.bladerift.ach.standoff_master"
    }

    static let shared = DuelGameCenterService()

    @Published private(set) var isAuthenticated = false
    @Published private(set) var playerDisplayName: String?

    private var didConfigureHandler = false
    private var reportedAchievementIDs: Set<String> = []

    private init() {}

    /// Quietly checks Game Center status without forcing a blocking modal on cold launch
    /// (Guideline 5.1.1 guest-play compliant).
    func configureSilently() {
        guard !didConfigureHandler else { return }
        didConfigureHandler = true
        GKLocalPlayer.local.authenticateHandler = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                let local = GKLocalPlayer.local
                self?.isAuthenticated = local.isAuthenticated
                self?.playerDisplayName = local.isAuthenticated ? local.displayName : nil
            }
        }
    }

    func reportScore(_ score: Int, leaderboard: LeaderboardID) {
        guard GKLocalPlayer.local.isAuthenticated, score > 0 else { return }
        let lbID = leaderboard.rawValue
        Task {
            await Self.submitLeaderboardScore(score, leaderboardID: lbID)
        }
    }

    func unlockAchievement(_ id: AchievementID, percent: Double = 100.0) {
        guard GKLocalPlayer.local.isAuthenticated else { return }
        let achID = id.rawValue
        let clamped = min(100.0, max(0.0, percent))
        if clamped >= 100.0 {
            guard reportedAchievementIDs.insert(achID).inserted else { return }
        }
        Task {
            await Self.submitAchievement(identifier: achID, percent: clamped)
        }
    }

    private nonisolated static func submitLeaderboardScore(_ score: Int, leaderboardID: String) async {
        try? await GKLeaderboard.submitScore(
            score,
            context: 0,
            player: GKLocalPlayer.local,
            leaderboardIDs: [leaderboardID]
        )
    }

    private nonisolated static func submitAchievement(identifier: String, percent: Double) async {
        let ach = GKAchievement(identifier: identifier)
        ach.percentComplete = percent
        ach.showsCompletionBanner = true
        try? await GKAchievement.report([ach])
    }
}

// MARK: - 2. iCloud Key-Value Cross-Device Sync (Tower, Mastery, Trials, Controls)

@MainActor
final class DuelCloudSyncStore {
    static let shared = DuelCloudSyncStore()

    private let kvs = NSUbiquitousKeyValueStore.default
    private var startedObserving = false

    private enum Keys {
        static let bestFloor = "bladerift.kvs.bestFloor"
        static let completedTowers = "bladerift.kvs.completedTowers"
        static let completedTrials = "bladerift.kvs.completedTrials"
        static let heroXPPrefix = "bladerift.kvs.heroXP."
        static let floatingJoystick = "bladerift.kvs.floatingJoystick"
        static let controlStyle = "bladerift.kvs.controlStyle"
        static let buttonScale = "bladerift.kvs.buttonScale"
        static let hudOpacity = "bladerift.kvs.hudOpacity"
        static let hapticsEnabled = "bladerift.kvs.hapticsEnabled"
    }

    private init() {}

    func startObserving(onExternalMerge: @escaping @MainActor @Sendable () -> Void) {
        guard !startedObserving else { return }
        startedObserving = true
        kvs.synchronize()
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: kvs,
            queue: .main
        ) { _ in
            Task { @MainActor in
                onExternalMerge()
            }
        }
    }

    func pushProgress(
        bestFloor: Int,
        completedTowers: Int,
        heroXP: [String: Int],
        completedTrialIDs: Set<String>
    ) {
        let mergedBest = max(bestFloor, Int(kvs.longLong(forKey: Keys.bestFloor)))
        let mergedClears = max(completedTowers, Int(kvs.longLong(forKey: Keys.completedTowers)))
        kvs.set(Int64(mergedBest), forKey: Keys.bestFloor)
        kvs.set(Int64(mergedClears), forKey: Keys.completedTowers)

        for (heroKey, xp) in heroXP {
            let k = Keys.heroXPPrefix + heroKey
            let merged = max(xp, Int(kvs.longLong(forKey: k)))
            kvs.set(Int64(merged), forKey: k)
        }

        let existingTrials = Set((kvs.array(forKey: Keys.completedTrials) as? [String]) ?? [])
        let unionTrials = Array(existingTrials.union(completedTrialIDs)).sorted()
        kvs.set(unionTrials, forKey: Keys.completedTrials)
        kvs.synchronize()
    }

    func pullMergedProgress() -> (bestFloor: Int, completedTowers: Int, completedTrials: Set<String>) {
        let best = Int(kvs.longLong(forKey: Keys.bestFloor))
        let clears = Int(kvs.longLong(forKey: Keys.completedTowers))
        let trials = Set((kvs.array(forKey: Keys.completedTrials) as? [String]) ?? [])
        return (best, clears, trials)
    }

    func pullHeroXP(for heroRaw: String) -> Int {
        Int(kvs.longLong(forKey: Keys.heroXPPrefix + heroRaw))
    }

    func pushControlPreferences(
        floatingJoystick: Bool,
        controlStyleRaw: String,
        buttonScale: Double,
        hudOpacity: Double,
        hapticsEnabled: Bool
    ) {
        kvs.set(floatingJoystick, forKey: Keys.floatingJoystick)
        kvs.set(controlStyleRaw, forKey: Keys.controlStyle)
        kvs.set(buttonScale, forKey: Keys.buttonScale)
        kvs.set(hudOpacity, forKey: Keys.hudOpacity)
        kvs.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        kvs.synchronize()
    }

    func pullControlPreferencesInto(_ prefs: DuelControlPreferences) {
        let hasFloating = kvs.object(forKey: Keys.floatingJoystick) != nil
        let hasScale = kvs.object(forKey: Keys.buttonScale) != nil
        let hasOpacity = kvs.object(forKey: Keys.hudOpacity) != nil
        let hasHaptics = kvs.object(forKey: Keys.hapticsEnabled) != nil
        prefs.applyCloudSnapshot(
            floatingJoystick: hasFloating ? kvs.bool(forKey: Keys.floatingJoystick) : nil,
            controlStyleRaw: kvs.string(forKey: Keys.controlStyle),
            buttonScale: hasScale ? kvs.double(forKey: Keys.buttonScale) : nil,
            hudOpacity: hasOpacity ? kvs.double(forKey: Keys.hudOpacity) : nil,
            hapticsEnabled: hasHaptics ? kvs.bool(forKey: Keys.hapticsEnabled) : nil
        )
    }
}

// MARK: - 3. StoreKit 2 Fair Cosmetics Storefront (100% Zero Pay-to-Win)

@MainActor
final class DuelStoreKitService: ObservableObject {
    enum CosmeticProductID: String, CaseIterable, Identifiable, Sendable {
        case seasonPass = "com.kriswu.bladerift.pass.season1"
        case allHeroMasterPack = "com.kriswu.bladerift.pack.allheroes"
        case celestialBladeAura = "com.kriswu.bladerift.skin.celestial_aura"
        case obsidianCrownArmor = "com.kriswu.bladerift.skin.obsidian_crown"

        var id: String { rawValue }
        var fallbackTitle: String {
            switch self {
            case .seasonPass: return "刀意演武令 · 第一赛季"
            case .allHeroMasterPack: return "全武者宗师典藏包"
            case .celestialBladeAura: return "流金剑气幻化"
            case .obsidianCrownArmor: return "玄铁鎏金甲胄染色"
            }
        }
        var fallbackSubtitle: String {
            switch self {
            case .seasonPass: return "纯外观战令 · 限定武器光效与处决徽记（零数值加成）"
            case .allHeroMasterPack: return "永久解锁全部首发与首年原创武者外观与试炼皮肤"
            case .celestialBladeAura: return "全武器斩击与完美弹反附带鎏金流光特效"
            case .obsidianCrownArmor: return "全英雄解锁暗黑锻钢与赤金战损外观方案"
            }
        }
        var fallbackPrice: String {
            switch self {
            case .seasonPass: return "¥45"
            case .allHeroMasterPack: return "¥128"
            case .celestialBladeAura: return "¥18"
            case .obsidianCrownArmor: return "¥30"
            }
        }
    }

    static let shared = DuelStoreKitService()

    @Published private(set) var products: [Product] = []
    @Published private(set) var ownedProductIDs: Set<String> = []
    @Published private(set) var statusMessage: String?

    private var updatesTask: Task<Void, Never>?

    private init() {}

    func startListening() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = result {
                    self.ownedProductIDs.insert(transaction.productID)
                    await transaction.finish()
                }
            }
        }
        Task { [weak self] in
            await self?.refreshEntitlements()
        }
    }

    func loadCatalog() async {
        let ids = CosmeticProductID.allCases.map(\.rawValue)
        if let fetched = try? await Product.products(for: ids) {
            products = fetched.sorted { $0.price < $1.price }
        }
        await refreshEntitlements()
    }

    func refreshEntitlements() async {
        var owned: Set<String> = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil {
                owned.insert(transaction.productID)
            }
        }
        ownedProductIDs = owned
    }

    func purchase(_ productID: CosmeticProductID) async {
        guard let product = products.first(where: { $0.id == productID.rawValue }) else {
            statusMessage = "商品目录正在连接 App Store，请稍后重试"
            return
        }
        do {
            let outcome = try await product.purchase()
            switch outcome {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    ownedProductIDs.insert(transaction.productID)
                    await transaction.finish()
                    statusMessage = "已解锁：\(product.displayName)"
                } else {
                    statusMessage = "交易校验失败，未扣款"
                }
            case .userCancelled:
                statusMessage = nil
            case .pending:
                statusMessage = "订单等待家庭共享/审核确认"
            @unknown default:
                statusMessage = nil
            }
        } catch {
            statusMessage = "购买未完成：\(error.localizedDescription)"
        }
    }

    func restorePurchases() async {
        try? await StoreKit.AppStore.sync()
        await refreshEntitlements()
        statusMessage = ownedProductIDs.isEmpty ? "未发现可恢复的外观项目" : "已恢复 \(ownedProductIDs.count) 项典藏外观"
    }
}

// MARK: - 4. ReplayKit Highlight Clip Recorder

@MainActor
final class DuelHighlightRecorder: NSObject, ObservableObject {
    static let shared = DuelHighlightRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var isAvailable = false

    private override init() {
        super.init()
        let recorder = RPScreenRecorder.shared()
        recorder.delegate = self
        isAvailable = recorder.isAvailable
    }

    func toggleRecording() {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else { return }
        if isRecording {
            recorder.stopRecording { previewController, _ in
                Task { @MainActor in
                    let shared = DuelHighlightRecorder.shared
                    shared.isRecording = false
                    if let preview = previewController, let host = Self.topViewController() {
                        preview.previewControllerDelegate = shared
                        // Configure popover anchor on iPad so ReplayKit presentation never crashes with NSGenericException.
                        if let pop = preview.popoverPresentationController {
                            pop.sourceView = host.view
                            pop.sourceRect = CGRect(
                                x: host.view.bounds.midX,
                                y: host.view.bounds.midY,
                                width: 1,
                                height: 1
                            )
                            pop.permittedArrowDirections = []
                        }
                        host.present(preview, animated: true)
                    }
                }
            }
        } else {
            recorder.isMicrophoneEnabled = false
            recorder.startRecording { error in
                let started = (error == nil)
                Task { @MainActor in
                    DuelHighlightRecorder.shared.isRecording = started
                }
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        let hostWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role != .windowExternalDisplayNonInteractive }
            .flatMap(\.windows)
            .first { $0.isKeyWindow && !DuelUnityRuntime.isUnityWindowStatic($0) }
        var top = hostWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

extension DuelHighlightRecorder: RPScreenRecorderDelegate {
    nonisolated func screenRecorderDidChangeAvailability(_ screenRecorder: RPScreenRecorder) {
        let available = screenRecorder.isAvailable
        Task { @MainActor in
            DuelHighlightRecorder.shared.isAvailable = available
        }
    }

    nonisolated func screenRecorder(_ screenRecorder: RPScreenRecorder, didStopRecordingWith previewViewController: RPPreviewViewController?, error: Error?) {
        Task { @MainActor in
            DuelHighlightRecorder.shared.isRecording = false
        }
    }
}

extension DuelHighlightRecorder: RPPreviewViewControllerDelegate {
    nonisolated func previewControllerDidFinish(_ previewController: RPPreviewViewController) {
        Task { @MainActor in
            previewController.dismiss(animated: true)
        }
    }
}
private struct DuelUncheckedSendableBox<T>: @unchecked Sendable { let value: T }
@MainActor
final class DuelRemoteOnlineService: NSObject, ObservableObject {
    static let shared = DuelRemoteOnlineService()

    @Published private(set) var isSearching: Bool = false
    @Published private(set) var isConnected: Bool = false
    @Published private(set) var statusText: String = "全球/好友远程联机就绪"
    @Published private(set) var localSeat: Int = 0
    @Published private(set) var remotePlayerName: String = ""
    @Published private(set) var remoteHeroRaw: String = ""
    @Published private(set) var remoteIsModern: Bool = true
    @Published private(set) var pingMs: Int = 24

    var onRemoteMatchReady: ((Int, String, Bool) -> Void)?
    var onRemoteInputWire: ((String) -> Void)?
    var onRemoteSyncAnchor: ((String) -> Void)?
    var onRemoteDisconnected: (() -> Void)?

    private var activeMatch: GKMatch?
    private var localHeroRaw: String = "ember"
    private var localIsModern: Bool = true
    private var handshakeCompleted: Bool = false
    private var lastPingSentAt: TimeInterval = 0

    func startQuickMatch(localHeroRaw: String, isModern: Bool) {
        guard GKLocalPlayer.local.isAuthenticated else {
            DuelGameCenterService.shared.configureSilently()
            statusText = "请先在系统设置登录 Game Center 以开启远程联机"
            return
        }
        disconnect()
        self.localHeroRaw = localHeroRaw
        self.localIsModern = isModern
        self.isSearching = true
        self.statusText = "正在通过 Game Center 搜索远程对手..."

        let req = GKMatchRequest()
        req.minPlayers = 2
        req.maxPlayers = 2
        GKMatchmaker.shared().findMatch(for: req) { [weak self] match, error in
            let matchBox = match.map { DuelUncheckedSendableBox(value: $0) }
            let errText = error?.localizedDescription
                                                   Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSearching = false
                if let errText {
                    self.statusText = "匹配中断：\(errText)"
                    return
                }
                guard let matchBox else {
                    self.statusText = "未找到远程房间"
                    return
                }
                self.bindMatch(matchBox.value)
            }
        }
    }

    func presentInviteMatchmaker(localHeroRaw: String, isModern: Bool) {
        guard GKLocalPlayer.local.isAuthenticated else {
            DuelGameCenterService.shared.configureSilently()
            statusText = "请先在系统设置登录 Game Center 以邀请远程好友"
            return
        }
        disconnect()
        self.localHeroRaw = localHeroRaw
        self.localIsModern = isModern

        let req = GKMatchRequest()
        req.minPlayers = 2
        req.maxPlayers = 2
        #if canImport(UIKit)
        guard let vc = GKMatchmakerViewController(matchRequest: req) else { return }
        vc.matchmakerDelegate = self
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
           let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene.windows.first?.rootViewController {
            var top = root
            while let presented = top.presentedViewController { top = presented }
            statusText = "正在打开远程好友邀请面板..."
            top.present(vc, animated: true)
        }
        #endif
    }

    private func bindMatch(_ match: GKMatch) {
        activeMatch = match
        match.delegate = self
        handshakeCompleted = false
        if match.expectedPlayerCount == 0, let peer = match.players.first {
            finalizeConnection(peerDisplayName: peer.displayName, peerPlayerID: peer.gamePlayerID)
        } else {
            statusText = "等待远程对手进入竞技场..."
        }
    }

    private func finalizeConnection(peerDisplayName: String, peerPlayerID: String) {
        isConnected = true
        remotePlayerName = peerDisplayName
        let myID = GKLocalPlayer.local.gamePlayerID
        let peerID = peerPlayerID
        localSeat = (myID <= peerID) ? 0 : 1
        statusText = "已连接 \(peerDisplayName) · 正在同步英雄..."
        sendReliablePacket("H|\(localHeroRaw)|\(localIsModern ? 1 : 0)|\(DuelEsportsEcosystemStore.shared.selectedP1WarriorId)")
        sendPing()
    }

    func sendInputWire(_ wire: String) {
        guard let match = activeMatch, isConnected else { return }
        guard let data = "I|\(wire)".data(using: .utf8) else { return }
        try? match.sendData(toAllPlayers: data, with: .unreliable)
    }

    func sendSyncAnchor(_ anchor: String) {
        guard let match = activeMatch, isConnected, localSeat == 0 else { return }
        guard let data = "S|\(anchor)".data(using: .utf8) else { return }
        try? match.sendData(toAllPlayers: data, with: .unreliable)
    }

    func sendPing() {
        guard let match = activeMatch, isConnected else { return }
        lastPingSentAt = Date().timeIntervalSince1970
        if let data = "P|\(lastPingSentAt)".data(using: .utf8) {
            try? match.sendData(toAllPlayers: data, with: .unreliable)
        }
    }

    private func sendReliablePacket(_ text: String) {
        guard let match = activeMatch, let data = text.data(using: .utf8) else { return }
        try? match.sendData(toAllPlayers: data, with: .reliable)
    }

    func disconnect() {
        if isSearching {
            GKMatchmaker.shared().cancel()
        }
        activeMatch?.disconnect()
        activeMatch?.delegate = nil
        activeMatch = nil
        isSearching = false
        isConnected = false
        handshakeCompleted = false
    }

    private func handleIncomingPacket(_ text: String) {
        if text.hasPrefix("I|") {
            let wire = String(text.dropFirst(2))
            onRemoteInputWire?(wire)
        } else if text.hasPrefix("S|") {
            let anchor = String(text.dropFirst(2))
            onRemoteSyncAnchor?(anchor)
        } else if text.hasPrefix("H|") {
            let parts = text.split(separator: "|").map(String.init)
            if parts.count >= 3 {
                remoteHeroRaw = parts[1]
                remoteIsModern = parts[2] == "1"
                if parts.count >= 4, let rw = Int(parts[3]) { DuelEsportsEcosystemStore.shared.applyP2Warrior(DuelEsportsEcosystemStore.warriorOption(forId: rw)) }
                if !handshakeCompleted {
                    handshakeCompleted = true
                    sendReliablePacket("H|\(localHeroRaw)|\(localIsModern ? 1 : 0)|\(DuelEsportsEcosystemStore.shared.selectedP1WarriorId)")
                    statusText = "远程对决开始 · 对手：\(remotePlayerName)"
                    onRemoteMatchReady?(localSeat, remoteHeroRaw, remoteIsModern)
                }
            }
        } else if text.hasPrefix("P|") {
            let ts = String(text.dropFirst(2))
            if let data = "Q|\(ts)".data(using: .utf8) {
                try? activeMatch?.sendData(toAllPlayers: data, with: .unreliable)
            }
        } else if text.hasPrefix("Q|") {
            if let sent = Double(text.dropFirst(2)) {
                let rtt = max(6, Int((Date().timeIntervalSince1970 - sent) * 1000.0))
                pingMs = min(999, rtt)
            }
        }
    }
}

extension DuelRemoteOnlineService: GKMatchDelegate {
    nonisolated func match(_ match: GKMatch, didReceive data: Data, fromRemotePlayer player: GKPlayer) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        Task { @MainActor [weak self] in
            self?.handleIncomingPacket(text)
        }
    }

    nonisolated func match(_ match: GKMatch, player: GKPlayer, didChange state: GKPlayerConnectionState) {
        let expectedCount = match.expectedPlayerCount
        let peerName = player.displayName
        let peerID = player.gamePlayerID
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch state {
            case .connected:
                if expectedCount == 0 {
                    self.finalizeConnection(peerDisplayName: peerName, peerPlayerID: peerID)
                }
            case .disconnected:
                self.statusText = "远程对手已断开连接"
                self.isConnected = false
                self.onRemoteDisconnected?()
            default:
                break
            }
        }
    }
}

#if canImport(UIKit)
extension DuelRemoteOnlineService: GKMatchmakerViewControllerDelegate {
    nonisolated func matchmakerViewControllerWasCancelled(_ viewController: GKMatchmakerViewController) {
        Task { @MainActor [weak self] in
            viewController.dismiss(animated: true)
            self?.isSearching = false
            self?.statusText = "已取消远程邀请"
        }
    }

    nonisolated func matchmakerViewController(_ viewController: GKMatchmakerViewController, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            viewController.dismiss(animated: true)
            self?.isSearching = false
            self?.statusText = "远程联机失败：\(error.localizedDescription)"
        }
    }

    nonisolated func matchmakerViewController(_ viewController: GKMatchmakerViewController, didFind match: GKMatch) {
        let matchBox = DuelUncheckedSendableBox(value: match)
        Task { @MainActor [weak self] in
            viewController.dismiss(animated: true)
            self?.isSearching = false
            self?.bindMatch(matchBox.value)
        }
    }
}
#endif
