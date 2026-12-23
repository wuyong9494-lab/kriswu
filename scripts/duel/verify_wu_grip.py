#!/usr/bin/env python3
"""Separate projected occlusion from baked right-glove triangle crossings."""
import argparse
from collections import defaultdict
import math
from pathlib import Path

if __package__:
    from .verify_court_pressure import verify as verify_pressure
    from .verify_court_pursuit import verify as verify_pursuit
    from .verify_wu_brace import check, read
    from .verify_wu_idle import verify as verify_idle, verify_lift
    from .verify_wu_line import verify as verify_line
    from .verify_wu_linked_arm import verify as verify_linked_arm
    from .verify_wu_opener import verify as verify_opener
    from .verify_wu_release import FIRST_IDLE
    from .verify_wu_settle import verify as verify_settle
    from .verify_wu_shoulder import verify as verify_shoulder
else:
    from verify_court_pressure import verify as verify_pressure
    from verify_court_pursuit import verify as verify_pursuit
    from verify_wu_brace import check, read
    from verify_wu_idle import verify as verify_idle, verify_lift
    from verify_wu_line import verify as verify_line
    from verify_wu_linked_arm import verify as verify_linked_arm
    from verify_wu_opener import verify as verify_opener
    from verify_wu_release import FIRST_IDLE
    from verify_wu_settle import verify as verify_settle
    from verify_wu_shoulder import verify as verify_shoulder


PARTS = ("legs", "opponent", "details", "top", "body", "armor", "other")
MASKS = PARTS + ("weapon",)
WINDOWS = {name: range(t-4, t+12) for name, t in FIRST_IDLE.items()}
WINDOWS["forward"] = range(32, FIRST_IDLE["forward"]+12)
WINDOWS["combo"] = range(52, 69)
WINDOWS["retreat"] = range(13)
WINDOWS["kickD"] = range(26, 47)
WINDOWS["kick"] = range(FIRST_IDLE["kick"]+12)
WINDOWS["kickU"] = range(39, FIRST_IDLE["kickU"]+12)

# The rear view lost the whole hand as the breastplate turned or the
# crouch bottomed out. Check the expanded landing windows independently
# of the deeper mesh test. A hidden hand need not intersect anything.
# The leg and hip are between the match camera and the sword hand
# during extension. Check actual geometry at every step, and require
# a readable hand as the foot descends back into the stance.
CARRY = {"forward": WINDOWS["forward"], "kick": range(30, FIRST_IDLE["kick"]+12),
         "kickU": WINDOWS["kickU"], "kickD": WINDOWS["kickD"], "retreat": WINDOWS["retreat"]}


def samples(path, side):
    pixels, meshes, poses = (read(path / f"grip_{tag}_{side}.csv") for tag in ("pixels", "surfaces", "pose"))
    expected = {(name, t) for name, times in WINDOWS.items() for t in times}
    check(len(pixels) == len(meshes) == len(poses) == len(expected), f"Incomplete pass {side}")
    for p, m, r in zip(pixels, meshes, poses):
        sample = p["test"], int(p["t"])
        label = f"{side:+} {sample}"
        check(sample in expected, f"Duplicate or unexpected {label}")
        expected.remove(sample)
        check(p["test"] == r["test"] and p["t"] == m["t"] == r["t"] and int(r["face"]) == side,
              f"Misaligned records {label}")
        check(all(math.isfinite(float(v)) for row in (p, m, r) for k, v in row.items() if k != "test"),
              f"Non-finite samples {label}")
        total, visible = int(p["total"]), int(p["visible"])
        check(int(p["hands"]) == 1 and int(m["gloveFaces"]) > 0 and total > 0 and 0 <= visible <= total,
              f"No projected glove {label}")
        check(0 <= float(m["gloveBindError"]) <= .00001, f"Baked skin mismatch {label}")
        check(all(int(p[k]) >= 0 for k in MASKS) and sum(int(p[k]) for k in MASKS) + visible == total,
              f"Broken mask {label}")
        check(int(m["total"]) == total and int(m["visible"]) == visible and
              m["hiddenByOpponent"] == p["opponent"], f"Wrong mesh sample {label}")
        check(all(int(m[k]) >= 0 for k in PARTS) and sum(int(m[k]) for k in PARTS) <= int(m["nearbyFaces"]),
              f"Invalid intersection counts {label}")
        yield sample, p, m, r


def verify_forward(directory):
    """Check the display socket against the untouched arm on the same clavicle."""
    shots = read(directory / "forward_shoulder.csv")
    check(len(shots) == 2*(80 + 64), "Missing forward shoulder tracks")
    for side in (1, -1):
        for name, count in (("forward", 80), ("whiff", 64)):
            track = [r for r in shots if int(r["side"]) == side and r["test"] == name]
            tag = f"{side:+} {name}"
            check([int(r["t"]) for r in track] == list(range(count)), f"Missing ticks {tag}")
            check(all(int(r["face"]) == side for r in track), f"Reversed {tag}")
            hp = int(track[0]["foeHP"]) - int(track[-1]["foeHP"])
            pause = max(int(r["stop"]) for r in track)
            check((hp, pause) == ((245, 8) if name == "forward" else (0, 0)), f"Wrong contact {tag}")
            active = [r for r in track if int(r["motion"]) != 0]
            check(len(active) == 52+pause and all(int(r["motion"]) == 5 for r in active), f"Wrong cut {tag}")
            by_age = {int(r["age"]): r for r in active}
            check(list(by_age) == list(range(52)), f"Skipped move ages {tag}")
            for r in active:
                check(float(r["radius"]) > .1 and abs(float(r["radius"])-float(r["rawRadius"])) < .001,
                      f"Stretched clavicle {tag} at {r['t']}")
            drop = [float(r["rawY"]) - float(r["shoulderY"]) for r in by_age.values()]
            check(all(abs(d) < .002 for d in drop[14:25]+drop[51:]), f"Shoulder changed at contact or exit {tag}")
            check(all(.023 < d < .046 for d in drop[31:39]), f"Forward shrug {tag}")
            check(max(abs(drop[i]-drop[i-1]) for i in range(25,52)) < .011, f"Socket snapped {tag}")
            clearance = min(float(by_age[i]["sy"]) - float(by_age[i]["ey"]) for i in range(40,52))
            check(clearance > .064, f"High trailing elbow {tag}")
            print(tag, "peak drop / minimum late elbow clearance (mm)",
                  round(max(drop[24:])*1000, 1), round(clearance*1000, 1))


def verify(path, control=None):
    if (path / "opener_body_1.csv").exists():
        verify_opener(path)
    if (path / "forward_shoulder.csv").exists() or (path / "return_R_forward_032.jpg").exists():
        verify_forward(path)
    if control:
        prior = {(int(r["side"]), r["test"], int(r["t"])): r for r in read(control / "ward.csv")
                 if r["test"] in WINDOWS}
    problems = []
    for side in (1, -1):
        groups = defaultdict(list)
        for (name, t), p, m, r in samples(path, side):
            label = f"{side:+} {name} t{t}"
            if control:
                old = prior[side, name, t]
                for k, v in r.items():
                    if k in ("test", "face", "move", "t", "age"):
                        check(old[k] == v, f"Different action {label} {k}")
                    else:
                        check(abs(float(old[k])-float(v)) <= .001, f"Different pose or camera {label} {k}")
            if name == "kick":
                check(int(r["move"]) == (9 if t < FIRST_IDLE["kick"] else 0), f"Kick timing {label}")
                if t < FIRST_IDLE["kick"]:
                    age = t if t < 11 else max(11, t - 6)
                    check(int(r["age"]) == age, f"Changed kick freeze {label}")
            if name in CARRY:
                check(int(p["yaw"]) == int(p["pitch"]) == 0, f"Diagnostic camera {label}")
                check(0 < float(r["viewTipX"]) < 1 and 0 < float(r["viewTipY"]) < 1,
                      f"Off-screen sword tip {label}")
                if t in CARRY[name] and int(p["visible"]) == 0:
                    print(label, "hand hidden", {k:p[k] for k in MASKS if int(p[k])})
                    problems.append(label)
            crossed = {k: int(m[k]) for k in PARTS if int(m[k])}
            if crossed:
                print(label, "crossed faces", crossed)
            # The hanging waist fitting shares the details mesh. Even
            # a fully visible hand can pass through its triangles.
            if crossed:
                problems.append(label)
            groups[name].append((int(p["visible"])/int(p["total"]), t, max(MASKS, key=lambda k: int(p[k]))))
        for name, group in groups.items():
            lo, frame, cover = min(group)
            print(side, name, "minimum", f"{lo:.1%}", "at", frame, "leading mask", cover,
                  "fully hidden", sum(v == 0 for v, _, _ in group))
    check(not problems, f"Grip visibility or intersection failures ({len(set(problems))} frames). First cases {problems[:5]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path, help="Matching full defense capture")
    args = parser.parse_args()
    verify(args.directory, args.control)
    # Older archives lack the pivot and steel probes. Once either probe
    # is present require both, including the return on each facing.
    if any(args.directory.glob("sword_legs_*.csv")) or any(args.directory.glob("pivot_surfaces_*.csv")):
        verify_shoulder(args.directory)
    if any(args.directory.glob("follow_*.csv")):
        verify_linked_arm(args.directory)
    if (args.directory / "idle_wrist.csv").exists():
        verify_idle(args.directory)
        verify_lift(args.directory)
    if (args.directory / "pressure_clearance.csv").exists():
        verify_pressure(args.directory)
    if (args.directory / "lines.csv").exists() or any(args.directory.glob("line_*.csv")):
        verify_line(args.directory)
    if (args.directory / "pursuit.csv").exists() or any(args.directory.glob("pursuit_*.jpg")):
        verify_pursuit(args.directory)
    if any(args.directory.glob("settle_*")):
        verify_settle(args.directory)
    if any(args.directory.glob("flinch_*.csv")):
        if __package__:
            from .verify_wu_flinch import verify as verify_flinch
        else:
            from verify_wu_flinch import verify as verify_flinch
        verify_flinch(args.directory)
