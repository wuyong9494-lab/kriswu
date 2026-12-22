#!/usr/bin/env python3
"""Verify fixed-tick CaptureCourt traces. No Unity or third-party dependencies."""
import csv
import math
import sys
from collections import defaultdict
from pathlib import Path

# Jab startup/active ticks and the distinct response to a successful deflection.
heroes = {"WuYong": (10, 6, "WeaponUp"), "XuXiao": (14, 8, "Heavy"),
          "SunDeng": (12, 6, "WeaponForward"), "LiuQuanwei": (9, 6, "Cross")}
attacks = "jab heavy up down forward back kick kickF kickB kickU kickD".split()
allowed = set(("None Jab Cross Finisher Heavy WeaponForward WeaponUp WeaponDown WeaponBack "
               "Kick KickForward KickUp KickDown KickBack WakeupKick ThrowForward ThrowBack "
               "RollForward RollBack DashForward DashBack").split())
events = ("deflects", "blocks", "breaks", "crossings")
distances = (1.05, 1.30, 1.55, 1.80, 2.05, 4.0)


def read_traces(path):
    sets = defaultdict(list)
    with path.open() as src:
        for row in csv.DictReader(src):
            for k, v in row.items():
                if k not in ("hero", "test", "source", "shot", "move", "othermove"):
                    row[k] = float(v) if "." in v else int(v)
                    if not math.isfinite(row[k]):
                        raise ValueError(f"{path}: invalid {k}={v}")
            sets[row["side"], row["test"], row["gap"]].append(row)
    return sets


def measure(rows, key, check):
    """Allow source limits and hitstop, never accelerated playback or skipped ticks."""
    samples, speed, freezes = 0, 0, 0
    for a, b in zip(rows, rows[1:]):
        if a["move"] == "None" or a["move"] != b["move"] or a["source"] != b["source"]:
            continue
        elapsed = b["age"] - a["age"]
        delta = 60 * (b["seconds"] - a["seconds"])
        speed = max(speed, delta)
        check(elapsed in (0, 1) and -.0002 <= delta <= elapsed + .0002,
              (key, a["t"], a["move"], elapsed, round(delta, 4)))
        if elapsed == 1 and delta < .0002:
            freezes += 1
        if .9998 <= delta <= 1.0002:
            samples += 1
    check(samples > 1, key+" no natural-speed samples")
    return samples, speed, freezes


def timing(sets, side, check):
    samples, speed, freezes = 0, 0, 0
    for key in attacks:
        rows = sets[side, key, 1.62]
        check(len(rows) == 80, key+" incomplete")
        check(any(r["move"] != "None" for r in rows), key+" did not start")
        count, peak, stopped = measure(rows, key, check)
        samples += count
        speed = max(speed, peak)
        freezes += stopped
    for key, wanted in (("probe", "DashForward"), ("retreat", "DashBack")):
        rows = sets[side, key, 1.62]
        check(len(rows) == 80 and any(r["move"] == wanted for r in rows), key+" wrong step")
    for key, length in (("miss", 15), ("full", 26)):
        rows = sets[side, key, 4.]
        check(len(rows) == 80, key+" incomplete")
        check(all(r["held"] == max(0, length-r["t"]) for r in rows), key+" duration")
        check(all(r["cooldown"] == max(0, 65-r["t"]) for r in rows), key+" cooldown")
        check(all(r["move"] == "None" for r in rows), key+" phantom action")
        check(all(r["shadowIn"] == (r["t"] == 0) and r["verticalIn"] == 0 for r in rows),
              key+" expected one neutral tap")
        if key == "full":
            check(all(r["energy"] == 100 for r in rows), "spent full meter on a miss")
    return samples, round(speed, 5), freezes


def exchanges(sets, hero, side, check):
    startup, active, response = heroes[hero]
    enemy, enemy_active, _ = heroes["SunDeng" if hero == "XuXiao" else "XuXiao"]
    crossed = []
    damage = 0
    loss = {}
    for key, gap in ([(k, 1.3) for k in ("open", "tap", "shadow", "strong", "block", "reply", "break")]
                     + [("shadow", 4.)] + [("cross", g) for g in distances]):
        rows = sets[side, key, gap]
        attack = max(0, startup-enemy) if key == "cross" else 16 if key == "block" else 0
        live = attack + enemy
        near = gap < 4

        def require(ok, reason):
            check(ok, (key, gap, reason))

        require(len(rows) == live + (60 if key == "reply" else 22), "incomplete exchange")
        if len(rows) <= live:
            continue
        first, last = rows[0], rows[-1]
        for r in rows:
            require(r["precision"] == (r["deflects"] if key in ("tap","break","reply") else 0),
                    "manual parry credit")
            require(r["replyHits"] == int(key == "reply" and r["otherhp"] < first["otherhp"]),
                    "unconfirmed or duplicate reply credit")
            require(r["breakCredit"] == r["breaks"], "wrong posture break credit")
        require(first["face"] == side, "wrong facing")
        require([r["t"] for r in rows if r["otherIn"]] == [attack], "expected one opposing jab")
        require(rows[attack]["othermove"] == "Jab", "jab failed to launch")
        require(rows[live-1]["otherage"] == enemy-1, "unexpected incoming startup")
        if key == "block":
            require(all(r["guardIn"] for r in rows), "lost guard")
        if key in ("tap", "break", "reply"):
            require([r["t"] for r in rows if r["guardIn"]] == [live-3], "not a single timely tap")
        if key in ("shadow", "strong"):
            length = 26 if key == "strong" else 15
            require(all(r["verticalIn"] == 0 for r in rows), "unexpected direction")
            require([r["t"] for r in rows if r["shadowIn"]] == [live-6], "wrong shadow input")
            require(rows[live-6]["held"] == length and rows[live-1]["held"] == length-5, "catch not armed")
        if key == "cross":
            require([r["t"] for r in rows if r["weaponIn"]] == [live-startup], "unsynchronized swing")
            require(rows[live-1]["move"] == "Jab" and rows[live-1]["age"] == startup-1,
                    "jab not synchronized")
        # Both blades must be in the active part of their swings to cross.
        # Some separations only produce a body hit, or miss altogether.
        contact = next((r for r in rows if any(r[k] for k in events)), None)
        crossing = key == "cross" and near and contact is not None
        parry = key in ("tap", "shadow", "strong", "break", "reply") and near
        expected = (int(parry), int(key == "block"), int(key == "break"), int(crossing))
        actual = tuple(last[k] for k in events)
        require(actual == expected, ("event counts", actual, expected))
        if key == "open":
            require(last["hp"] < first["hp"], "unguarded control did not take a hit")
        if key != "open" and (key != "cross" or crossing or not near):
            require(last["hp"] == first["hp"], "unexpected P1 damage")
            if key != "reply":
                require(last["otherhp"] == first["otherhp"], "unexpected P2 damage")
        if not contact:
            continue
        window = min(active, enemy_active) if key == "cross" else enemy_active
        require(live <= contact["t"] < live + window, ("not on contact", contact["t"], live))
        require(contact["otherhp"] == first["otherhp"], "free counter damage")
        if crossing:
            crossed.append(gap)
            require(contact["myguard"] < first["myguard"] and contact["guard"] < first["guard"],
                    "clash did not cost both fighters posture")
            require(last["stun"] == last["stop"] == 0, "clash did not release")
        if key == "block":
            require(contact["myguard"] < first["myguard"], "guard held at no posture cost")
            require(contact["riposte"] == 0, "held guard awarded a riposte")
        if parry:
            require(contact["riposte"] == 24, "wrong response window")
            if key != "break":
                require(contact["guard"] < first["guard"], "opponent lost no posture")
        if key in ("shadow", "strong"):
            loss[key] = first["guard"] - contact["guard"]
            if key == "strong":
                require(all(r["energy"] == 100 for r in rows[:contact["t"]]) and contact["energy"] == 0,
                        "full meter must be spent on contact")
            else:
                require(first["energy"] == 0 and contact["energy"] == 10, "normal catch energy")
        if key == "break":
            # A broken opponent starts the dizzy period with a fresh partial bar.
            require(first["guard"] == 25 and contact["dizzy"] == 66, "no posture opening")
        if key == "reply":
            inputs = [r for r in rows if r["weaponIn"]]
            require(len(inputs) == 1 and inputs[0]["t"] > contact["t"], "not one weapon response")
            action = next((r for r in rows if r["move"] != "None"), None)
            require(action and action["move"] == response and action["age"] == 0
                    and action["riposte"] == 0, "wrong or accelerated response")
            measure(rows, key, require)
            damage = first["otherhp"] - last["otherhp"]
            hit = next((r for r in rows if r["otherhp"] < first["otherhp"]), None)
            require(damage > 0 and hit and hit["move"] == response, "response did not deal damage")
            if hero == "LiuQuanwei" and hit:
                before = rows[hit["t"]-1]
                require(hit["myguard"] - before["myguard"] == 130 and before["guard"] - hit["guard"] == 130,
                        "missing posture transfer")
    check(loss.get("strong", 0) - loss.get("shadow", 0) == 100, ("enhanced posture loss", loss))
    check(bool(crossed), "no real-time crossing")
    return crossed, damage, loss.get("shadow"), loss.get("strong")


def audit(root):
    errors, log = [], []
    for hero in heroes:
        sets = read_traces(root / ("round_" + hero + ".csv"))
        for side in (1, -1):
            def check(ok, reason):
                if not ok:
                    errors.append((hero, side, reason))

            for (orientation, key, gap), rows in sets.items():
                if orientation != side:
                    continue
                check(all(r["hero"] == hero and r["t"] == i for i, r in enumerate(rows)),
                      (key, gap, "wrong trace or missing ticks"))
                check(all(r["bind"] == 0 for r in rows), (key, gap, "entered modal bind"))
                check(all(r["legacy"] == 0 and r["move"] in allowed and r["othermove"] in allowed for r in rows),
                      (key, gap, "legacy move or passive"))
            speed = timing(sets, side, check)
            crossed, damage, normal, strong = exchanges(sets, hero, side, check)
            if side == 1:
                right = crossed
            else:
                check(right == crossed, ("direction bias", right, crossed))
            log.append([hero, side, *speed, " / ".join(map(str, crossed)), damage, normal, strong])
            print(*log[-1])
    with (root / "fight_summary.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["hero", "side", "source_steps_1x", "peak_speed", "at_limit", "crossings_m", "response_damage",
                    "normal_posture_loss", "enhanced_posture_loss"])
        w.writerows(log)
    print("errors", len(errors), errors[:15])
    return bool(errors)


if __name__ == "__main__":
    root = Path(sys.argv[1])
    failed = audit(root)
    # Historical captures lack the contact stream. If one file exists,
    # require a complete set for all four fighters and both directions.
    if any(root.glob("fx_*_*.csv")):
        from verify_court_contacts import audit as audit_contacts
        failed |= audit_contacts(root)
    sys.exit(failed)
