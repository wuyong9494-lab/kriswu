"""Check Wu’s captured skeleton, both combat directions and post-pose sword meshes."""
import csv
from collections import defaultdict
import math
from pathlib import Path
import sys

if __package__:
    from .verify_wu_steel import SHOTS, gaps, pose
    from .verify_wu_space import hand_coverage
    from .verify_wu_linked_arm import shoulder
    from .verify_wu_turn import motion
    from .verify_wu_shoulder import measurements
else:
    from verify_wu_steel import SHOTS, gaps, pose
    from verify_wu_space import hand_coverage
    from verify_wu_linked_arm import shoulder
    from verify_wu_turn import motion
    from verify_wu_shoulder import measurements


def read(source):
    with source.open(newline="") as stream:
        return list(csv.DictReader(stream))


STEPS = {"probe", "retreat", "tap", "block", "break"}


# Attack ages, independent of repeated simulation ticks during hit stop.
# Require the elbow and hand to travel in the cut direction, and the humerus
# to move relative to its own socket. A lunge or a wrist flick alone fails.
# Columns: test, move, load, finish, vertical direction, elbow/wrist m, upper arm degrees.
SWINGS = (
    ("jab", 1, 6, 13, -1, .32, .55, 60),
    ("combo", 1, 6, 13, -1, .32, .55, 60),
    ("combo", 2, 4, 12, -1, .29, .32, 55),
    ("heavy", 4, 14, 22, -1, .35, .65, 70),
    ("forward", 5, 8, 17, -1, .22, .34, 55),
    ("down", 7, 6, 20, -1, .17, .25, 42),
    ("back", 8, 9, 19, -1, .25, .48, 52),
    ("up", 6, 8, 21, 1, .28, .35, 32),
    ("reply", 6, 7, 14, -1, .11, .32, 50),
)


def swing_checks(samples, side):
    def upper(row):
        return tuple(float(row["e"+axis]) - float(row["s"+axis]) for axis in "xyz")

    for name, move, start, finish, direction, elbow, hand, angle in SWINGS:
        frames = {}
        for row in samples[side, name]:
            if int(row["move"]) == move:
                frames.setdefault(int(row["age"]), row)
        key = f"{side} {name} move {move}"
        if start not in frames or finish not in frames:
            raise ValueError(f"Missing swing endpoint {key}")
        a, b = frames[start], frames[finish]
        u, v = upper(a), upper(b)
        cosine = sum(x*y for x, y in zip(u, v)) / (math.hypot(*u) * math.hypot(*v))
        arc = math.degrees(math.acos(max(-1., min(1., cosine))))
        de, dw = (direction * (float(b[k])-float(a[k])) for k in ("ey", "wy"))
        if not (de >= elbow and dw >= hand and arc >= angle):
            raise ValueError(f"Weak arm swing {key}: elbow {de:.3f} m, hand {dw:.3f} m, upper arm {arc:.1f} deg")
        print(f"Swing {key}: elbow {de:.3f} m, hand {dw:.3f} m, upper arm {arc:.1f} deg")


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
        swing_checks(samples, side)
        linked = samples[side, "combo"]
        # A clean triangle test cannot tell if the far hand is completely
        # behind the cuirass, or if the guard brushes past the face.
        errors = []
        hand_coverage(base / f"glove_{side}.csv", side, read(base / f"space_{side}.csv"),
                      errors, check_retraction=True)
        if errors:
            raise ValueError(f"Obscured hand during cut: {errors}")
        for r in linked:
            if r["move"] == "2":
                for part, zone, clearance in gaps(pose(r)):
                    if part in ("blade", "guard") and clearance < 0:
                        raise ValueError(f"{part} near {zone} during second cut {side} t{r['t']}")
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
