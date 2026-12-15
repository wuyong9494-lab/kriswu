import Foundation

/// Persistent `@MainActor` progression & active run store for《裂隙九重天》Roguelite Tower
/// and hero mastery tracking. Uses UserDefaults JSON encoding (zero external dependencies).
@MainActor
final class DuelRiftTowerStore: ObservableObject {
    static let shared = DuelRiftTowerStore()

    @Published private(set) var progress: DuelRiftTowerProgress
    @Published private(set) var completedTrialIDs: Set<String>

    private let defaults: UserDefaults
    private let storageKey = "com.kriswu.bladerift.riftTowerProgress.v1"
    private let trialsKey = "com.kriswu.bladerift.comboTrials.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(DuelRiftTowerProgress.self, from: data) {
            self.progress = decoded
        } else {
            self.progress = DuelRiftTowerProgress()
        }
        let savedTrials = defaults.stringArray(forKey: trialsKey) ?? []
        self.completedTrialIDs = Set(savedTrials)
        mergeFromCloud()
        DuelCloudSyncStore.shared.startObserving { [weak self] in
            self?.mergeFromCloud()
            DuelCloudSyncStore.shared.pullControlPreferencesInto(DuelControlPreferences.shared)
        }
    }

    var activeRun: DuelRiftRunState? { progress.activeRun }

    func isTrialCompleted(_ trialID: String) -> Bool {
        completedTrialIDs.contains(trialID)
    }

    func completedTrialsCount(for hero: DuelGame.Hero) -> Int {
        DuelComboTrial.trials(for: hero).filter { completedTrialIDs.contains($0.id) }.count
    }

    @discardableResult
    func completeComboTrial(_ trial: DuelComboTrial) -> Bool {
        let inserted = completedTrialIDs.insert(trial.id).inserted
        if inserted {
            progress.awardMastery(hero: trial.hero, xp: trial.rewardXP, honor: 35)
            persist()
            DuelGameCenterService.shared.unlockAchievement(.dojoTrialClear)
            if completedTrialsCount(for: trial.hero) >= DuelComboTrial.trials(for: trial.hero).count {
                DuelGameCenterService.shared.unlockAchievement(.dojoHeroMaster)
            }
            reportMasteryToGameCenter(hero: trial.hero)
        }
        return inserted
    }

    @discardableResult
    func startNewRun(hero: DuelGame.Hero, seed: UInt64 = UInt64(Date().timeIntervalSince1970) ^ 0x5249_4654) -> DuelRiftRunState {
        let run = DuelRiftRunState(
            hero: hero,
            seed: seed == 0 ? 0x5249_4654_0001 : seed,
            rerollsRemaining: progress.metaUpgrades.initialRerollsPerRun
        )
        progress.activeRun = run
        persist()
        return run
    }

    @discardableResult
    func startDailyRun(hero: DuelGame.Hero, date: Date = Date()) -> DuelRiftRunState {
        let daily = DuelRiftTower.dailyChallenge(for: date)
        let run = DuelRiftRunState(
            hero: hero,
            seed: daily.seed,
            rerollsRemaining: progress.metaUpgrades.initialRerollsPerRun,
            isDailyChallenge: true,
            dailyTitle: daily.title
        )
        progress.activeRun = run
        persist()
        return run
    }

    @discardableResult
    func rerollDraft() -> DuelRiftRunState? {
        guard var run = progress.activeRun, DuelRiftTower.rerollDraft(in: &run) else { return nil }
        progress.activeRun = run
        persist()
        return run
    }

    @discardableResult
    func purchaseMetaUpgrade(_ kind: DuelDojoMetaUpgrades.Kind) -> Bool {
        guard progress.purchaseMetaUpgrade(kind) else { return false }
        persist()
        return true
    }

    func awardHonor(_ amount: Int) {
        guard amount > 0 else { return }
        progress.honorTokens += amount
        persist()
    }

    func recordFloorOutcome(
        won: Bool,
        remainingHealth: Int,
        maxHealth: Int,
        parries: Int,
        guardBreaks: Int,
        damage: Int
    ) {
        guard var run = progress.activeRun else { return }
        let floorSpec = run.activeFloorSpec
        let clearedFloor = run.currentFloor
        progress.totalParries += max(0, parries)
        if won {
            progress.totalMatchesWon += 1
            progress.highestFloorCleared = max(progress.highestFloorCleared, clearedFloor)
            progress.awardMastery(hero: run.hero, xp: floorSpec.isBoss ? 120 : 65, honor: floorSpec.honorReward)
            DuelRiftTower.completeCurrentFloor(
                run: &run,
                remainingHealth: remainingHealth,
                maxHealth: maxHealth,
                parries: parries,
                guardBreaks: guardBreaks,
                damage: damage,
                metaHealBonusBps: progress.metaUpgrades.clearHealBonusBps
            )
            if run.isCompleted {
                progress.totalTowerClears += 1
                if run.isDailyChallenge {
                    let daily = DuelRiftTower.dailyChallenge()
                    if progress.clearedDailyDateKeys.insert(daily.dateKey).inserted {
                        progress.awardMastery(hero: run.hero, xp: 240, honor: daily.bonusHonor)
                    }
                }
                DuelGameCenterService.shared.unlockAchievement(.towerFullClear)
            }
            if clearedFloor >= 3 {
                DuelGameCenterService.shared.unlockAchievement(.towerAct1Clear)
            }
            DuelGameCenterService.shared.reportScore(progress.highestFloorCleared, leaderboard: .riftTowerBestFloor)
        } else {
            run.isDefeated = true
            run.pendingDraftChoices = []
            progress.awardMastery(hero: run.hero, xp: 25, honor: max(15, floorSpec.honorReward / 3))
        }
        progress.activeRun = run
        persist()
        reportMasteryToGameCenter(hero: run.hero)
    }

    func recordStandardMatch(hero: DuelGame.Hero, won: Bool, parries: Int) {
        progress.totalParries += max(0, parries)
        if won {
            progress.totalMatchesWon += 1
            progress.awardMastery(hero: hero, xp: 50, honor: 25)
        } else {
            progress.awardMastery(hero: hero, xp: 20, honor: 10)
        }
        persist()
        reportMasteryToGameCenter(hero: hero)
    }

    @discardableResult
    func prepareOpeningDraft() -> DuelRiftRunState? {
        guard var run = progress.activeRun else { return nil }
        DuelRiftTower.prepareOpeningDraft(in: &run)
        progress.activeRun = run
        persist()
        return run
    }

    @discardableResult
    func chooseOpeningRelic(_ relic: DuelRiftRelic) -> DuelRiftRunState? {
        guard var run = progress.activeRun else { return nil }
        DuelRiftTower.chooseOpeningRelic(relic, in: &run)
        progress.activeRun = run
        persist()
        return run
    }

    @discardableResult
    func chooseRelic(_ relic: DuelRiftRelic) -> DuelRiftRunState? {
        guard var run = progress.activeRun else { return nil }
        DuelRiftTower.chooseRelic(relic, in: &run)
        progress.activeRun = run
        persist()
        return run
    }

    func abandonRun() {
        progress.activeRun = nil
        persist()
    }

    private func reportMasteryToGameCenter(hero: DuelGame.Hero) {
        let totalXP = progress.heroMasteryXP.values.reduce(0, +)
        DuelGameCenterService.shared.reportScore(totalXP, leaderboard: .totalMasteryXP)
        if progress.masteryLevel(for: hero) >= 5 {
            DuelGameCenterService.shared.unlockAchievement(.heroMasteryLevel5)
        }
    }

    private func mergeFromCloud() {
        let pulled = DuelCloudSyncStore.shared.pullMergedProgress()
        var changed = false
        if pulled.bestFloor > progress.highestFloorCleared {
            progress.highestFloorCleared = pulled.bestFloor
            changed = true
        }
        if pulled.completedTowers > progress.totalTowerClears {
            progress.totalTowerClears = pulled.completedTowers
            changed = true
        }
        if !pulled.completedTrials.isSubset(of: completedTrialIDs) {
            completedTrialIDs.formUnion(pulled.completedTrials)
            changed = true
        }
        for hero in DuelGame.Hero.allCases {
            let cloudXP = DuelCloudSyncStore.shared.pullHeroXP(for: hero.rawValue)
            if cloudXP > (progress.heroMasteryXP[hero.rawValue] ?? 0) {
                progress.heroMasteryXP[hero.rawValue] = cloudXP
                changed = true
            }
        }
        if changed {
            if let data = try? JSONEncoder().encode(progress) {
                defaults.set(data, forKey: storageKey)
            }
            defaults.set(Array(completedTrialIDs).sorted(), forKey: trialsKey)
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(progress) {
            defaults.set(data, forKey: storageKey)
        }
        defaults.set(Array(completedTrialIDs).sorted(), forKey: trialsKey)
        DuelCloudSyncStore.shared.pushProgress(
            bestFloor: progress.highestFloorCleared,
            completedTowers: progress.totalTowerClears,
            heroXP: progress.heroMasteryXP,
            completedTrialIDs: completedTrialIDs
        )
    }
}
