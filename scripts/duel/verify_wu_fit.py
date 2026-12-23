"""Check Wu’s captured skeleton, both combat directions and post-pose sword meshes."""
import csv
from collections import defaultdict
import math
from pathlib import Path
import sys

if __package__:
    from .verify_wu_steel import SHOTS
    from .verify_wu_linked_arm import shoulder
    from .verify_wu_turn import motion
    from .verify_wu_shoulder import measurements
else:
    from verify_wu_steel import SHOTS
    from verify_wu_linked_arm import shoulder
    from verify_wu_turn import motion
    from verify_wu_shoulder import measurements


def read(source):
    with source.open(newline="") as stream:
        return list(csv.DictReader(stream))


STEPS = {"probe", "retreat", "tap", "block", "break"}


def motion_checks(base):
    samples = defaultdict(list)
    for r in read(base / "ward.csv"):
        if r["test"] in SHOTS | STEPS:
            samples[int(r["side"]), r["test"]].append(r)
    for side in (-1, 1):
        for tag in sorted(SHOTS | STEPS):
            trial = samples[side, tag]
            if not trial or [int(r["t"]) for r in trial] != list(range(len(trial))):
                raise ValueError(f"Missing movement {side} {tag}")
            if tag == "block":
                slide = [int(r["guardSlide"]) for r in trial if r["guarding"] == "1"]
                if not slide or max(slide) < 1 or slide[-1] > 0:
                    raise ValueError(f"Missing block or settled guard on {side}")
            if tag in STEPS:
                hands = [[float(row["w"+c]) for c in "xyz"] for row in trial]
                if max(math.dist(a, b) for a, b in zip(hands, hands[1:])) >= .21:
                    raise ValueError(f"Hand jump on {side} {tag}")
            for r in trial:
                if not (0 <= float(r["bindError"]) < .005 and int(r["face"]) == side
                        and 0 < float(r["viewTipX"]) < 1 and 0 < float(r["viewTipY"]) < 1):
                    raise ValueError(f"Direction, grip or camera error {side} {tag} {r['t']}")
                if not tag.startswith("kick") and int(r["damage"]) > 0:
                    if not (float(r["edgeDot"]) > .8 and float(r["travel"]) > .001):
                        raise ValueError(f"Blade failed to lead {side} {tag} {r['t']}")
        linked = samples[side, "combo"]
        shoulder(linked, side)
        step, rms = motion(linked, "t")
        if not (step < .43 and rms < .11):
            raise ValueError(f"Discontinuous linked turn {side} {step} {rms}")
        _, _, _, _, wrist, grip, _, turn, roll, _ = measurements(samples[side, "kickB"][:58])
        if not (turn < 35 and roll < 30 and wrist < .165 and grip < .17):
            raise ValueError(f"Pivot jump {side} {turn} {roll} {wrist} {grip}")


def mesh_checks(base, shots):
    groups = {"step": STEPS, "form": SHOTS, "flinch": {"flinch"}, "pivot": {"rollF", "rollB", "throwF", "throwB"}}
    errors = []
    for prefix, labels in groups.items():
        expected = {(s, k, t) for k, t in shots if k in labels for s in (-1, 1)}
        coverage = defaultdict(set)
        hits = set()
        for r in read(base / (prefix + "_steel.csv")):
            key = int(r["side"]), r["test"], int(r["t"])
            if r["part"] == "offHand" and "offHand" in coverage[key]:
                raise ValueError(f"Multiple empty gloves at {key}")
            coverage[key].add(r["part"])
            if int(r["triangles"]) <= 0:
                raise ValueError(f"Empty surface {key}")
            for section in ("blade", "guard", "tail"):
                if int(r[section]) != 0:
                    hits.add((*key, section, r["part"]))
        if set(coverage) != expected or any(not {"body", "top", "legs", "armor", "details", "offHand"} <= v for v in coverage.values()):
            errors.append(f"{prefix} missed surfaces or steps")
        print(prefix, "steel samples", len(coverage), "intersections", len(hits))
        if hits:
            errors.append(f"{prefix} {sorted(hits)[:15]}")
    if errors:
        raise ValueError(" / ".join(errors))



def verify(base):
    parts = {"WuView_arm_r", "WuView_forearm_r", "WuView_hand_r", "WuView_weapon_r",
             "WuView_arm_l", "WuView_hand_l", "head", "chest", "pelvis"}
    shots = defaultdict(set)
    keys = STEPS | {"jab","combo","heavy","up","forward","down","back","reply","kick",
            "kickU","kickD","kickB","kickF","flinch","rollF","rollB","throwF","throwB"}
    with (base/"rig.csv").open(newline="") as src:
        for row in csv.DictReader(src):
            name, tick = row["test"], int(row["t"])
            if name not in keys:
                continue
            if not all(math.isfinite(float(row[k])) for k in ("x", "y", "z")):
                raise ValueError(f"Non-finite position {name} {tick}")
            if not abs(math.hypot(*(float(row["q"+c]) for c in "xyzw"))-1) <= .0001:
                raise ValueError(f"Bad rotation {name} {tick}")
            shots[name, tick].add(row["bone"])
    for name in keys:
        ticks = sorted(t for k, t in shots if k == name)
        if not ticks or ticks != list(range(len(ticks))):
            raise ValueError(f"Missing steps {name}")
        for t in ticks:
            if parts - shots[name, t]:
                raise ValueError(f"Missing joints {name} {t} {parts - shots[name, t]}")
    print(len(shots), "skeleton samples", len(keys), "traces")
    motion_checks(base)
    mesh_checks(base, shots)


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
