#!/usr/bin/env python3
"""Match every Court contact emitter to the independent combat trace for the same tick."""
from collections import Counter
import csv
import math
from pathlib import Path
import sys


def read(path):
    with path.open(encoding='utf-8-sig', newline='') as f:
        yield from csv.DictReader(f)


def expected(before, after, hero):
    """Prefer break over deflect, and reply over the underlying strike."""
    def grew(key):
        return int(after[key]) > int(before[key])

    if grew("breaks"):
        return "Break"
    if grew("crossings"):
        return "Crossing"
    if grew("deflects"):
        return "StrongCatch" if after["test"] == "strong" else "Deflect"
    if grew("blocks"):
        return "Guard"
    if grew("replyHits"):
        return "Reply"
    if int(after["otherhp"]) < int(before["otherhp"]):
        blunt = hero in ("SunDeng", "LiuQuanwei") or "Kick" in after["move"]
        return "Blunt" if blunt else "Cut"
    if int(after["hp"]) < int(before["hp"]):
        # Only the opponent's basic weapon strike is used in this exercise.
        return "Blunt" if hero == "XuXiao" else "Cut"
    return None


def audit(root):
    errors = []
    totals = Counter()
    matched = 0
    blade_report = []
    depths = []
    with_markers = False
    measured = {"guard": [], "rising cut": [], "low, back and combo": []}
    for hero in ("WuYong", "XuXiao", "SunDeng", "LiuQuanwei"):
        cases = {}
        for r in read(root / f"round_{hero}.csv"):
            key = (int(r["side"]), r["test"], float(r["gap"]), int(r["t"]))
            if key in cases:
                raise ValueError(f"{hero} repeated tick {key}")
            cases[key] = r
        for side in (1, -1):
            serial, age = 0, 0.
            counts = Counter()
            seen = set()
            for r in read(root / f"fx_{hero}_{side}.csv"):
                t = int(r["tick"])
                key = side, r["key"], float(r["gap"]), t
                if not t:
                    serial, age = 0, 0.
                n, vertices = int(r["serial"]), int(r["vertices"])
                elapsed = float(r["age"])
                fresh = n > serial
                actual = r["kind"] if fresh else None
                if n - serial not in (0, 1):
                    errors.append((hero, key, "event jump", serial, n))
                if fresh:
                    counts[actual] += 1
                    if vertices <= 0 or not all(0 <= float(r[d]) <= 1 for d in ("x", "y")):
                        errors.append((hero, key, "missing mesh or offscreen"))
                    # Judge only first-frame contacts on Wu's rendered blade.
                    # Other attacks may use the foot, staff, forearm or a sweep.
                    if hero == "WuYong":
                        distance = float(r["bladePx"])
                        # A sweep can hit between samples. Rank unsolved offsets
                        # separately from the guard and rising-cut regression tests.
                        if actual in {"Cut", "Reply"} and r["key"] != "open":
                            if not math.isfinite(distance) or distance < 0:
                                errors.append((hero, key, "invalid blade measurement", distance))
                            if "axisDistance" in r:
                                with_markers |= "zoneAX" in r
                                axis, radius = float(r["axisDistance"]), float(r["zoneRadius"])
                                if not (0 <= axis < math.inf and 0 < radius < 1):
                                    errors.append((hero, key, "missing struck volume", axis, radius))
                                depths.append((side, key[1], t, distance, axis, radius, round(axis - radius, 6)))
                            direction = "R" if side == 1 else "L"
                            pose = f"live_{direction}_{key[1]}_{t}.jpg"
                            if not (root / pose).is_file():
                                pose = f"front_{direction}_{key[1]}_impact.jpg"
                            blade_report.append((distance, side, key[1], t, actual, pose if (root / pose).is_file() else ""))
                        if actual in {"Guard", "Break", "StrongCatch", "Deflect"}:
                            measured["guard"].append(distance)
                            if not 0 <= distance <= 4:
                                errors.append((hero, key, "glint off guard", distance))
                        elif actual == "Reply" or (actual == "Cut" and r["key"] == "up"):
                            measured["rising cut"].append(distance)
                            if not 0 <= distance <= 12:
                                errors.append((hero, key, "glint off rising cut", distance))
                        elif actual == "Cut" and r["key"] in ("down", "back", "combo"):
                            measured["low, back and combo"].append(distance)
                            if not 0 <= distance <= 12:
                                errors.append((hero, key, "glint off fitted cut", distance))
                if n and (not math.isfinite(elapsed) or elapsed < 0 or
                          (not fresh and elapsed < age) or (elapsed >= .245 and vertices)):
                    errors.append((hero, key, "invalid age or lingering mesh", elapsed, vertices))
                if not n and vertices:
                    errors.append((hero, key, "mesh before contact"))
                if key in cases:
                    if key in seen:
                        errors.append((hero, key, "duplicate"))
                    seen.add(key)
                    prev = cases[key[:3] + (t-1,)] if t else cases[key]
                    want = expected(prev, cases[key], hero)
                    if actual != want:
                        errors.append((hero, key, "expected", want, "got", actual))
                    matched += 1
                    if actual:
                        totals[actual] += 1
                elif hero != "WuYong" or key[1] not in ("heavy", "combo", "reply"):
                    errors.append((hero, key, "missing round row"))
                serial, age = n, elapsed
            missing = {k for k in cases if k[0] == side} - seen
            if missing or not seen or not counts:
                errors.append((hero, side, "missing trace or events", len(missing)))
            print(hero, side, len(seen), "ticks", sum(counts.values()), "contacts including arm checks")
    with (root / "blade_distance.csv").open("w", newline="") as f:
        out = csv.writer(f)
        out.writerow(["distance_px_640x360", "side", "test", "tick", "kind", "pose_reference"])
        for row in sorted(blade_report, reverse=True):
            out.writerow(row)
            if row[0] > 40:
                print("inspect WuYong blade", row[1], row[2], row[3], round(row[0], 1), "px")
    if depths:
        # A projected coincidence and a 3D intersection are distinct observations.
        # This uses the displayed centerline and the original struck capsule only.
        with (root / "contact3d.csv").open("w", newline="") as f:
            out = csv.writer(f)
            out.writerow(["side", "test", "tick", "glint_px", "axisDistance_m", "radius_m", "signedGap_m"])
            out.writerows(depths)
        separated = [row for row in depths if row[-1] > 0]
        print("WuYong 3D intersections", len(depths)-len(separated), "of", len(depths),
              "largest signed gap", max(row[-1] for row in depths), "m")
        if len(depths) != 20:
            errors.append(("WuYong", "incomplete depth samples", len(depths)))
    for name, values in measured.items():
        if len(values) != {"guard": 12, "rising cut": 4, "low, back and combo": 10}[name]:
            errors.append(("WuYong", "unexpected contact count", name, len(values)))
        if values:
            print("WuYong", name, len(values), "contacts, max distance", round(max(values), 2), "px at 640 x 360")
    print("matched", matched, "ticks", sum(totals.values()), "contacts", dict(totals))
    print("contact errors", len(errors), errors[:8])
    failed = bool(errors)
    # Earlier builds did not capture Wu's full heavy recovery or 3D volumes.
    if any(root.glob("heavy_motion_*.csv")) or any(root.glob("sweep_?_*.jpg")):
        from verify_wu_heavy import audit as audit_heavy
        failed |= audit_heavy(root)
    if with_markers or any(root.glob("arc_?_*.jpg")):
        from verify_wu_depth import audit as audit_depth
        failed |= audit_depth(root)
    if any(root.glob("space_*.csv")):
        from verify_wu_space import audit as audit_space
        failed |= audit_space(root)
    return failed


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
