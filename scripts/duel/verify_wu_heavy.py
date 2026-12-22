#!/usr/bin/env python3
"""Check Wu's full heavy sequence against independent arm, hit and screen logs."""
import csv
import math
from pathlib import Path
import sys


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        yield from csv.DictReader(f)


def audit(root):
    errors = []
    arms = [r for r in rows(root / "ward.csv") if r["test"] == "heavy"]
    for side, label in (("1", "R"), ("-1", "L")):
        motion = root / f"heavy_motion_{side}.csv"
        if not motion.is_file():
            errors.append((label, "missing motion log"))
            continue
        frames = list(rows(motion))
        arm = [r for r in arms if r["side"] == side]
        fx = [r for r in rows(root / f"fx_WuYong_{side}.csv") if r["key"] == "heavy"]
        if not len(frames) == len(arm) == len(fx) == 104:
            errors.append((label, "incomplete sweep", len(frames), len(arm), len(fx)))
            continue
        contacts, hits = [], []
        prev_hp, prev_serial = int(frames[0]["opponentHP"]), 0
        for t, (pose, bone, event) in enumerate(zip(frames, arm, fx)):
            if not (t == int(pose["tick"]) == int(bone["t"]) == int(event["tick"]) and
                    pose["age"] == bone["age"] and pose["stop"] == bone["stop"]):
                errors.append((label, t, "desynchronized logs"))
            name = f"sweep_{label}_{t:03d}.jpg"
            if pose["shot"] != name or not (root / name).is_file() or not (root / name).stat().st_size:
                errors.append((label, t, "missing or mislabeled frame"))
            if not all(math.isfinite(float(pose[k])) for k in ("headGap", "torsoGap", "sole")):
                errors.append((label, t, "non-finite position"))
            if "inclination" in pose:
                dx, dy, dz = (float(bone["head"+c]) - float(bone["ch"+c]) for c in "xyz")
                lean = math.degrees(math.atan2(math.hypot(dx, dz), dy))
                pitch = math.degrees(math.atan2(dx * int(side), dy))
                if not abs(float(pose["inclination"]) - lean) <= .01:
                    errors.append((label, t, "torso log mismatch"))
                if 8 <= int(pose["age"]) <= 25 and int(bone["move"]) == 4:
                    if not (0 < pitch < 44 and 20 < lean <= 49 and float(bone["heady"]) >= 1.05
                            and float(bone["sy"]) > float(bone["chy"])):
                        errors.append((label, t, "heavy torso folded", pitch, lean, bone["heady"]))
            hp, serial = int(pose["opponentHP"]), int(event["serial"])
            if prev_hp - hp != int(bone["damage"]):
                errors.append((label, t, "damage disagreement"))
            if hp != prev_hp:
                hits.append((t, prev_hp - hp))
            if serial != prev_serial:
                contacts.append((t, event["kind"]))
            prev_hp, prev_serial = hp, serial
        # The fixed encounter has no charge, other attacks or input after the heavy.
        if hits != [(22, 439)] or contacts != [(22, "Cut")]:
            errors.append((label, "hit timing or damage", hits, contacts))
        if not all(int(r["move"]) == 0 for r in arm[-12:]):
            errors.append((label, "did not settle back into idle"))
        pose, bone, event = frames[22], arm[22], fx[22]
        head, torso = float(pose["headGap"]), float(pose["torsoGap"])
        px = float(event["bladePx"])
        distance, radius = float(event["axisDistance"]), float(event["zoneRadius"])
        edge = float(bone["edgeDot"])
        if not (0 <= px <= 4 and 0 <= distance <= radius and 0 < radius < 1):
            errors.append((label, "steel missed volume or glint", px, distance, radius))
        if not (edge > 0 and float(bone["travel"]) > .001 and int(bone["move"]) == 4):
            errors.append((label, "blade stalled or blunt edge first", edge))
        if not (head > 0 and torso > 0):
            errors.append((label, "overran opponent", head, torso))
        print(f"WuYong heavy {label} t22: {px:.4f} px, blade to axis {distance:.4f} m, "
              f"radius {radius:.4f} m, head gap {head:.3f} m, chest gap {torso:.3f} m, edge {edge:.3f}")
    print("heavy errors", len(errors), errors[:8])
    return bool(errors)


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
