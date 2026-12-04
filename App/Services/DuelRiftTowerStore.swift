import Foundation

/// Persistent `@MainActor` progression & active run store for《裂隙九重天》Roguelite Tower
/// and hero mastery tracking. Uses UserDefaults JSON encoding (zero external dependencies).
@MainActor
final class DuelRiftTowerStore: ObservableObject {
    static let shared = DuelRiftTowerStore()

    @Published private(set) var progress: DuelRiftTowerProgress

    private let defaults: UserDefaults
    private let storageKey = "com.kriswu.bladerift.riftTowerProgress.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(DuelRiftTowerProgress.self, from: data) {
            self.progress = decoded
        } else {
            self.progress = DuelRiftTowerProgress()
        }
    }

    var activeRun: DuelRiftRunState? { progress.activeRun }

    @discardableResult
    func startNewRun(hero: DuelGame.Hero, seed: UInt64 = UInt64(Date().timeIntervalSince1970) ^ 0x5249_4654) -> DuelRiftRunState {
        let run = DuelRiftRunState(hero: hero, seed: seed == 0 ? 0x5249_4654_0001 : seed)
        progress.activeRun = run
        persist()
        return run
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
        progress.totalParries += max(0, parries)
        if won {
            progress.totalMatchesWon += 1
            progress.highestFloorCleared = max(progress.highestFloorCleared, run.currentFloor)
            progress.awardMastery(hero: run.hero, xp: floorSpec.isBoss ? 120 : 65, honor: floorSpec.honorReward)
            DuelRiftTower.completeCurrentFloor(
                run: &run,
                remainingHealth: remainingHealth,
                maxHealth: maxHealth,
                parries: parries,
                guardBreaks: guardBreaks,
                damage: damage
            )
            if run.isCompleted {
                progress.totalTowerClears += 1
            }
        } else {
            run.isDefeated = true
            run.pendingDraftChoices = []
            progress.awardMastery(hero: run.hero, xp: 25, honor: max(10, floorSpec.honorReward / 4))
        }
        progress.activeRun = run
        persist()
    }

    func recordStandardMatch(hero: DuelGame.Hero, won: Bool, parries: Int) {
        progress.totalParries += max(0, parries)
        if won {
            progress.totalMatchesWon += 1
            progress.awardMastery(hero: hero, xp: 50, honor: 20)
        } else {
            progress.awardMastery(hero: hero, xp: 20, honor: 8)
        }
        persist()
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

    private func persist() {
        if let data = try? JSONEncoder().encode(progress) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
