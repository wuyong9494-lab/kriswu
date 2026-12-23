#!/usr/bin/env python3
"""Check the shoulder and elbow from the second swing through the linked lift."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import point, tracks
    from .verify_wu_space import compare_exchanges, cross_recovery, free_shoulder, hand_coverage
    from .verify_wu_shoulder import check_surface
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import point, tracks
    from verify_wu_space import compare_exchanges, cross_recovery, free_shoulder, hand_coverage
    from verify_wu_shoulder import check_surface


def relative(r, bone):
    return tuple(a-b for a, b in zip(point(r, bone), point(r, "ch")))


def shoulder(track, side):
    check(len(track) > 68, f"Incomplete combo {side}")
    gaps = []
    for t in range(26, 56):
        r = track[t]
        tag = f"linked shoulder {side} t{t}"
        # The second cut stops at age 12 for seven extra camera ticks.
        age = min(t - 24, 12) if t <= 43 else t - (31 if t < 52 else 52)
        check(int(r["face"]) == side and int(r["move"]) == (2 if t < 52 else 3)
              and int(r["age"]) == age, f"Wrong pose {tag}")
        gaps.append(float(r["heady"]) - float(r["sy"]))
        check(gaps[-1] > .005, f"Raised shoulder at {side} t{t}")
        check(19 < float(r["flex"]) < 99 and abs(float(r["roll"])) < 67
              and abs(float(r["foreRoll"])) < 35 and 0 <= float(r["wrist"]) < 32
              and 0 <= float(r["bindError"]) < .001, f"Joint or grip limit {tag}")
        check(float(r["step"]) < 34, f"Upper arm jump {tag}")
        if 36 <= t <= 43:
            for bone in ("s", "e", "w", "h", "t"):
                check(math.dist(relative(r, bone), relative(track[36], bone)) < .001,
                      f"Moved {bone} during hit stop {tag}")
    for a, b in (("s", "e"), ("e", "w")):
        lengths = [math.dist(point(r, a), point(r, b)) for r in track[26:56]]
        check(.2 < min(lengths) and max(lengths) < .4 and max(lengths)-min(lengths) < .001,
              f"Arm stretched {side} {a}-{b}")
    for t in (36, 68):
        check(int(track[t]["damage"]) > 0 and float(track[t]["edgeDot"]) > .8,
              f"Changed contact {side} t{t}")
    print(side, "minimum head-to-shoulder vertical gap (cm)", round(100 * min(gaps), 2))


def world(r, bone):
    return tuple(a+b for a, b in zip(point(r, bone), point(r, "r")))


def roll_about_line(start, tip, position, degrees):
    # The recorded mesh point differs from the visual tip marker by <0.2 mm.
    # Reconstruct the whole arc from the old pose, independently of the IK.
    length = math.dist(tip, start)
    check(length > 1, "Invalid weapon segment")
    axis = [(a-b)/length for a, b in zip(tip, start)]
    v = [a-b for a, b in zip(position, start)]
    dot = sum(a*b for a, b in zip(v, axis))
    sine, cosine = math.sin(math.radians(degrees)), math.cos(math.radians(degrees))
    result = []
    for i in range(3):
        cross = axis[i-2]*v[i-1] - axis[i-1]*v[i-2]
        result.append(start[i] + v[i]*cosine + cross*sine + axis[i]*dot*(1-cosine))
    return tuple(result)


def check_control(before, after, side):
    check(len(before) == len(after), f"Changed combo length {side}")
    # Only the follow-through banks. There is no extra bank at impact.
    bank = {45: -3, 46: -11, 47: -21, 48: -24, 49: -25, 50: -23, 51: -10}
    drift = residual = 0.
    for t, (a, b) in enumerate(zip(before, after)):
        tag = f"{side} combo t{t}"
        for field in ("move", "age", "face", "damage", "stop", "blocks", "deflects"):
            check(a[field] == b[field], f"Changed {field} {tag}")
        for bone in ("head", "ch", "s", "e"):
            if bone in ("s", "e") and 27 <= t <= 54:
                continue
            check(math.dist(world(a, bone), world(b, bone)) < .0001, f"Drifted {bone} {tag}")
        for bone in ("b", "t"):
            error = math.dist(world(a, bone), world(b, bone))
            check(error < .0001, f"Drifted {bone} {tag}")
            drift = max(drift, error)
        for bone in ("w", "h", "c"):
            target = roll_about_line(world(a, "b"), world(a, "t"), world(a, bone), bank.get(t, 0))
            error = math.dist(target, world(b, bone))
            check(error < .0001, f"Incorrect {bone} arc {tag}")
            residual = max(residual, error)
    print(side, len(before), "combo samples, maximum guard/tip drift and grip arc error (mm)",
          round(1000*drift, 4), round(1000*residual, 4))


def verify(path, control=None):
    current = tracks(path)
    if control:
        compare(control, path)
        compare_exchanges(control, path)
        original = tracks(control)
    grip_capture = (path / "sleeve_angles.csv").is_file()
    for side in (1, -1):
        track = current[side, "combo"]
        shoulder(track, side)
        # Reuse the full exchange thresholds in the short grip recording.
        # That recording only includes combo frames in space and glove.
        errors = []
        hand_coverage(path / f"glove_{side}.csv", side, read(path / f"space_{side}.csv"),
                      errors, check_retraction=True, combo_only=grip_capture)
        cross_recovery(path, side, track, errors, grip_capture=grip_capture)
        free_shoulder(path, side, track, errors)
        check(not errors, str(errors))
        if control:
            check_control(original[side, "combo"], track, side)
        # Link probes stop on the second hit. Turn probes start at 52.
        check_surface(path, side, "follow", 51, first=37)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    args = parser.parse_args()
    verify(args.directory, args.control)
