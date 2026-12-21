#!/usr/bin/env python3
"""Run Swift trial QA without UIKit. Optionally pass the Unity trial_*.jsonl folder.
Set SWIFT to a Swift interpreter path if it is not on PATH.
"""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def extract(path, start, stop):
    source = (ROOT / path).read_text(encoding="utf-8")
    try:
        first = source.index(start)
        return source[first:source.index(stop, first)] + "\n"
    except ValueError:
        raise SystemExit(f"{path}: cannot extract {start!r} through {stop!r}")


def production_code():
    core = "Sources/ShiftCore/DuelGame.swift"
    bridge = "App/Services/DuelUnityBridge.swift"
    return "".join([
        "import Foundation\nenum DuelGame {\n",
        extract(core, "public enum Hero:", "public var name:"), "}\n",
        extract(core, "public enum Difficulty:", "public struct Buttons:"), "}\n",
        # Only auxiliary loadout types are stubbed. Use nonzero talent bits to test isolation.
        """enum DuelMatchFormat { case solo1v1, team }
struct DuelHeroTalentLoadout { let packedByte: UInt8 = 42; static let standard = Self() }
enum DuelStageTheme { case sanctuary, bambooShrine, crimsonCliff, frostBridge }
struct DuelRiftFloor { let floor = 3; let isBoss = true }
enum DuelRiftRelic { case thunderParry, crimsonEdge, bloodMoon, shadowSurge, ironWill,
    windStep, executionBlade, steelBastion, lightningCombo, vampiricGuard, titanImpact, phoenixAsh }
enum DuelPracticeDummyMode: Int { case stand = 0, counterAttack = 2 }
""",
        extract("App/Views/DuelView.swift", "enum DuelCourtTrial:", "static func riftTower("), "}\n",
        extract(bridge, "extension DuelSetup {", "/// 60Hz input snapshot"),
        extract(bridge, "struct DuelUnityHudSnapshot:", "/// Manages optional Unity-as-a-Library"),
    ])


CHECKS = r"""
typealias HUD = DuelUnityHudSnapshot
func check(_ pass: Bool, _ label: String, line: Int = #line) {
    if !pass { print("FAIL [Swift line \(line)] \(label)"); exit(1) }
}

func packet(_ changes: [String: Any] = [:]) throws -> HUD {
    let base: [String: Any] = [
        "p1Hp":1000, "p1MaxHp":1000, "p1Energy":0, "p1Guard":1000, "p1UltReady":false,
        "p2Hp":900, "p2MaxHp":900, "p2Energy":0, "p2Guard":1000, "p1Wins":0, "p2Wins":0,
        "comboHits":0, "matchOver":false, "winnerIndex":-1, "courtRules":true]
    let data = try JSONSerialization.data(withJSONObject: base.merging(changes) { _, new in new })
    return try JSONDecoder().decode(HUD.self, from: data)
}

func testFeedback() throws {
    var notes = CourtExchangeFeedback()
    let start = try packet()
    notes.observe(start)
    let caught = try packet(["roundTimeSeconds":86, "deflectP1":1, "p2Guard":760])
    notes.observe(caught)
    check(notes.assisted && notes.cue(caught) == "接刃成功", "catch incorrectly described as tap")
    check(notes.retry(.precision, caught, hero:.wuYong).contains("接刃"), "wrong catch advice")
    let perfect = try packet(["roundTimeSeconds":82, "deflectP1":2, "precisionP1":1,
                              "p2Guard":219, "banner":"强接 · 回澜"])
    notes.observe(perfect)
    check(!notes.assisted && notes.cue(perfect) == "弹刀成功", "opponent's banner leaked")
    let recovered = try packet(["roundTimeSeconds":70, "deflectP1":2, "precisionP1":1])
    notes.observe(recovered)
    check(notes.retry(.fracture, recovered, hero:.wuYong).contains("22%"), "posture low point")
    check(Set(DuelGame.Hero.allCases.map { notes.retry(.riposte, recovered, hero:$0) }).count == 4,
          "missing fighter coaching")
    let strong = try packet(["roundTimeSeconds":60, "deflectP1":3, "precisionP1":1, "banner":"强接 · 断潮"])
    notes.observe(strong)
    check(notes.cue(strong) == "强接成功", "lost enhanced catch")
    notes.observe(start)
    check(!notes.assisted && notes.lowestEnemyGuard == 1000, "retry carried previous data")
    print("PASS: local catch vs parry, posture low point, fighter-specific replay advice")
}

func testLaunchAndScoring() throws {
    let suite = "trial.qa.\(UUID().uuidString)"
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let start = try packet()
    check(start.precisionP1 == 0 && start.replyHitsP1 == 0, "legacy JSON defaults")
    let invalidEnd = try packet(["matchOver":true, "winnerIndex":0, "precisionP1":2])
    let assisted = try packet(["matchOver":true, "winnerIndex":0, "p1Wins":1,
                               "deflectP1":4, "precisionP1":1, "replyHitsP1":1])
    check(DuelCourtTrial.precision.seals(assisted) == 0 && DuelCourtTrial.fracture.seals(assisted) == 0 &&
          DuelCourtTrial.riposte.seals(assisted) == 3, "assisted deflections must not count as precise")
    let interruptions = try [packet(["p1AutoPilotActive":true]), packet(["p2ControlMode":1]),
                             packet(["p2ControlMode":2]), packet(["standoffActive":true])]
    for trial in DuelCourtTrial.allCases {
        for hero in DuelGame.Hero.allCases {
            for level in DuelGame.Difficulty.allCases {
                let tag = "\(trial.title)/\(hero.rawValue)/\(level.rawValue)"
                let setup = DuelSetup(hero:hero, difficulty:level, mode:.versus, courtTrial:trial)
                let p = DuelUnityLaunchPayload(setup:setup, tvCast60Mode:false, p2ControlMode:2,
                    localPlayerSeat:1, p1Variant20:3, p2Variant20:2, ghostAiEnabled:true,
                    ghostProfilePacked:11, enable20ClashBind:false, masterTrialStage:2,
                    standoffEnabled:true, p1AutoPilot:true, p1GhostProfilePacked:99, p1MetaDamageBps:17500)
                let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String:Any]
                check(json["courtTrial"] as? Bool == true && p.courtRules && p.roundsToWin == 1, tag)
                check(p.p2ControlMode == 0 && p.localPlayerSeat == 0 && !p.ghostAiEnabled &&
                      !p.p1AutoPilot && p.p1TalentPacked == 0 && p.p1MetaDamageBps == 10000 &&
                      p.masterTrialStage == 0 && p.p1Variant20 == 0 && p.p2Variant20 == 0 &&
                      !p.standoffEnabled && p.ghostProfilePacked == 0 && p.p1GhostProfilePacked == 0, tag)
                check(DuelSetup(hero:hero, difficulty:level, mode:.practice, courtTrial:trial).courtTrial == nil, tag)
                check(DuelSetup(hero:hero, difficulty:level, mode:.versus, p2ControlMode:2, courtTrial:trial).courtTrial == nil, tag)
                check(trial.best(hero:hero, difficulty:level, store:store) == 0, "leaked record \(tag)")
                for (winner, hp, seals) in [(1,0,1), (0,599,2), (0,600,3), (1,0,1)] {
                    let end = try packet(["matchOver":true, "winnerIndex":winner, "p1Hp":hp,
                        "p1Wins":1-winner, "p2Wins":winner, "precisionP1":2, "replyHitsP1":1, "breakP1":1])
                    var run = CourtTrialAttempt()
                    check(!run.accept(end) && run.accept(start) && !run.canScore(start, setup:setup), tag)
                    check(!run.canScore(invalidEnd, setup:setup), "invalid score \(tag)")
                    check(run.accept(end) && run.canScore(end, setup:setup) && trial.seals(end) == seals, tag)
                    for hud in interruptions {
                        var invalid = CourtTrialAttempt()
                        check(invalid.accept(start) && invalid.accept(hud) && invalid.accept(end) &&
                              !invalid.canScore(end, setup:setup), "interrupt \(tag)")
                    }
                    trial.record(end, hero:hero, difficulty:level, store:store)
                }
                check(trial.best(hero:hero, difficulty:level, store:store) == 3, "best \(tag)")
            }
        }
    }
    print("PASS: trial launch, eligibility, seal thresholds and isolated best scores")
}

func testCapture(_ path: String, _ hero: DuelGame.Hero) throws {
    let lines = try String(contentsOfFile:path, encoding:.utf8).split(whereSeparator: \.isNewline)
    check(lines.count == 4, "\(path): expected start, earned, end, reset")
    let rows = try lines.map { try JSONDecoder().decode(HUD.self, from: Data($0.utf8)) }
    let setup = DuelSetup(hero:hero, difficulty:.learning, mode:.versus, courtTrial:.riposte)
    var run = CourtTrialAttempt()
    for row in rows.prefix(3) { check(run.accept(row), path) }
    let earned = rows[1], end = rows[2]
    for row in [rows[0], rows[3]] {
        check(row.courtRules && !row.p1AutoPilotActive && !row.matchOver && row.p1Wins == 0 && row.p2Wins == 0 &&
              row.precisionP1 == 0 && row.replyHitsP1 == 0 && row.breakP1 == 0, "start/reset \(path)")
    }
    check(!earned.matchOver && earned.p1Hp == earned.p1MaxHp && earned.p1Hp > 0, path)
    check(DuelCourtTrial.precision.progress(earned) == 1 && DuelCourtTrial.riposte.progress(earned) == 1, path)
    check(run.canScore(end, setup:setup) && end.winnerIndex == 0 && end.p1Wins == 1 && end.p2Wins == 0, path)
    check(DuelCourtTrial.riposte.seals(end) == 3 && DuelCourtTrial.precision.seals(end) == 0, path)
    var retry = CourtTrialAttempt()
    check(!retry.accept(end) && retry.accept(rows[3]) && !retry.canScore(rows[3], setup:setup), path)
    print("PASS: \(path)")
}

do {
    try testLaunchAndScoring()
    try testFeedback()
    let heroes: [DuelGame.Hero] = [.wuYong, .gale, .ember, .liu]
    for (path, hero) in zip(CommandLine.arguments.dropFirst(), heroes) { try testCapture(path, hero) }
} catch { print("FAIL: \(error)"); exit(1) }
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hud_folder", nargs="?", type=Path)
    folder = parser.parse_args().hud_folder
    files = []
    if folder:
        if not folder.is_dir():
            parser.error(f"not a directory: {folder}")
        for name in ("WuYong", "XuXiao", "SunDeng", "LiuQuanWei"):
            target = f"trial_{name}.jsonl"
            matches = [f for f in folder.iterdir() if f.name.casefold() == target.casefold() and f.is_file()]
            if len(matches) != 1:
                parser.error(f"expected one {target} in {folder}")
            files.append(str(matches[0].resolve()))
    with tempfile.TemporaryDirectory(prefix="court-trials-") as tmp:
        script = Path(tmp) / "trial.swift"
        script.write_text(production_code() + CHECKS, encoding="utf-8")
        env = dict(os.environ, HOME=tmp, TMPDIR=tmp, XDG_CONFIG_HOME=tmp, XDG_CACHE_HOME=tmp)
        swift = env.get("SWIFT", "swift")
        try:
            result = subprocess.run([swift, "-module-cache-path", tmp + "/cache", str(script), *files], env=env)
        except FileNotFoundError:
            parser.error("set SWIFT to the Swift interpreter path")
        raise SystemExit(result.returncode)


if __name__ == "__main__":
    main()
