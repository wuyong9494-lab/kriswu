#!/usr/bin/env python3
"""Validate the launched forward cut and second combo strike in the live camera."""
import argparse
import csv
import math
from pathlib import Path
import sys


def rows(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        yield from csv.DictReader(f)


def hand_coverage(path, side, data, errors, check_retraction, *, combo_only=False):
    """Depth samples from both fighters. A positive 2D grip gap can hide a buried hand."""
    expected = {(name, t) for name, ticks in (("forward", (10, 13, 14, 24, 28)),
                                             ("combo", (32, 35, 36, 45, 49))) for t in ticks}
    if combo_only:
        expected = {key for key in expected if key[0] == "combo"}
    if not path.is_file():
        errors.append((side, "missing hand coverage"))
        return
    poses = {(r["test"], int(r["t"])): r for r in data}
    for hand in rows(path):
        key = hand["test"], int(hand["t"])
        if key not in expected or key not in poses:
            errors.append((side, key, "unexpected hand capture"))
            continue
        expected.remove(key)
        total, visible, legs, enemy = (int(hand[k]) for k in ("total", "visible", "legs", "opponent"))
        if (int(hand["hands"]) != 1 or total <= 0 or min(visible, legs, enemy) < 0 or
                visible + legs + enemy > total):
            errors.append((side, key, "invalid depth counts"))
            continue
        if not (hand["gripX"] == poses[key]["gripX"] and 0 <= float(hand["gripY"]) <= 360):
            errors.append((side, key, "camera or pose mismatch"))
        if "pitch" in hand:
            groups = [int(hand[k]) for k in ("details", "top", "weapon", "body", "armor", "other")]
            if (min(groups) < 0 or visible + legs + enemy + sum(groups) != total or
                    int(hand["pitch"]) or int(hand["yaw"])):
                errors.append((side, key, "invalid occluders or diagnostic projection"))
        if check_retraction and key[0] == "combo":
            # Check both sides independently. An outward component on the
            # free shoulder improved the far view but crowded the near grip.
            floors = {32: (20, 45), 35: (40, 75), 36: (40, 75),
                      45: (32, 80), 49: (35, 65)}
            minimum = floors[key[1]][int(side > 0)]
            if 100 * visible < minimum * total:
                errors.append((side, key, "lost grip visibility", visible, total))
        if key in (("combo", 45), ("combo", 49)):
            print("WuYong", side, key, f"follow-through glove visible {visible/total:.1%}")
        if key in (("forward", 14), ("combo", 36)):
            print("WuYong", side, key, f"right glove visible {visible/total:.1%}, leg mask {legs/total:.1%}")
            if visible * 4 < total or legs * 4 > total:
                errors.append((side, key, "obscured glove on contact", visible, legs, total))
    if expected:
        errors.append((side, "missing hand samples", sorted(expected)))


def cross_recovery(root, side, arm, errors, *, grip_capture=False):
    """The late recoil once unfurled 87 degrees in five active ticks."""
    label = "R" if side > 0 else "L"
    for t in range(30, 58):
        frame = root / (f"cut_{side}_combo_{t:03}.jpg" if grip_capture else f"cross_{label}_{t:03}.jpg")
        if not frame.is_file() or not frame.stat().st_size:
            errors.append((side, t, "missing chain frame"))
    active = [r for r in arm if r["move"] == "2" and 12 <= int(r["age"]) <= 20
              and int(r["stop"]) == 0]
    if [int(r["age"]) for r in active] != list(range(12, 21)):
        errors.append((side, "incomplete second-cut recovery"))
        return
    rolls = [float(r["roll"]) for r in active]
    # Upper-arm axial rotation is relative to the clavicle. Tracking only
    # quaternion step or absolute roll misses abrupt direction changes.
    steps = [abs(b-a) for a, b in zip(rolls, rolls[1:])]
    if not all(delta <= 15 for delta in steps):
        errors.append((side, "rapid arm roll in second cut", max(steps)))
    print(f"WuYong {label} Cross recovery max axial step {max(steps):.2f} deg")


def free_shoulder(root, side, arm, errors):
    samples = list(rows(root / f"free_{side}.csv"))
    if len(samples) != len(arm) or len(samples) < 55:
        errors.append((side, "incomplete free shoulder"))
        return
    sizes = ("clavicle", "upper", "lower")
    for field in sizes:
        lengths = [float(r[field]) for r in samples]
        if not all(.1 < v < .5 for v in lengths) or max(lengths)-min(lengths) > .001:
            errors.append((side, field, "length drift"))
    last = 0.
    for i, (pose, trace) in enumerate(zip(samples, arm)):
        if any(pose[k] != trace[k] for k in ("t", "move", "age", "stop")):
            errors.append((side, i, "free arm out of sync"))
        turn = float(pose["turn"])
        if not (0 <= turn <= 24 and abs(turn-last) <= 8.1):
            errors.append((side, i, "free shoulder step", turn, last))
        if not 27 <= i <= 51 and turn > .1:
            errors.append((side, i, "retraction leaked into another swing"))
        if 36 <= i <= 49 and not float(pose["gap"]) > .18:
            errors.append((side, i, "shoulder crowded the grip"))
        if 36 <= i <= 48 and not (22 <= turn <= 24):
            errors.append((side, i, "lost clearance"))
        last = turn
    print("WuYong", side, "free arm length spread in mm",
          *(round(1000*(max(float(r[k]) for r in samples)-min(float(r[k]) for r in samples)), 3)
            for k in sizes))


def audit(root):
    errors = []
    marks = {}
    for arm in rows(root / "ward.csv"):
        if arm["test"] in ("forward", "combo"):
            marks.setdefault((int(arm["side"]), arm["test"]), []).append(arm)
    count = 0
    has_gloves = any(root.glob("glove_*.csv"))
    has_chain = any(root.glob("cross_?_???.jpg"))
    has_free = any(root.glob("free_*.csv"))
    for side in (1, -1):
        table = root / f"space_{side}.csv"
        if not table.is_file():
            errors.append((side, "missing display trace"))
            continue
        data = list(rows(table))
        if has_gloves or any(r["test"] == "combo" and float(r["stride"]) > .19 for r in data):
            hand_coverage(root / f"glove_{side}.csv", side, data, errors, has_free)
        for key, move, hit in (("forward", 5, 14), ("combo", 2, 36)):
            group = side, key
            arm = marks.get(group, [])
            samples = [r for r in data if r["test"] == key]
            if len(samples) != len(arm) or len(samples) <= hit:
                errors.append((group, "missing frames", len(arm), len(samples)))
                continue
            if key == "combo":
                # The older short recovery returned most of the offset by t49
                # and did not yet write a dedicated frame sequence.
                long_recovery = len(samples) > 49 and float(samples[49]["stride"]) > .20
                if has_chain or long_recovery:
                    cross_recovery(root, side, arm, errors)
                if has_free:
                    free_shoulder(root, side, arm, errors)
            previous = 0.
            peak = 0.
            # Reserve 45 mm only during the close second cut. The third
            # cut must inherit the same 270 mm of space as before.
            limit = .235 if key == "forward" else .27
            contact_limit = .235 if key == "forward" else .315
            if abs(float(samples[hit]["stride"]) - contact_limit) > .0001:
                errors.append((group, "wrong impact stride", samples[hit]["stride"]))
            for t, (r, bone) in enumerate(zip(samples, arm)):
                if int(r["t"]) != t or any(r[k] != bone[k] for k in ("t", "age", "move", "stop")):
                    errors.append((group, t, "mismatched ticks"))
                stride = float(r["stride"])
                cap = limit
                if key == "combo" and int(r["move"]) == 2 and 6 <= int(r["age"]) <= 18:
                    age = int(r["age"])
                    u = min(1., (age - 6) / 5., (18 - age) / 6.)
                    cap += .045 * u**2 * (3 - 2*u)
                    if abs(stride - cap) > .00001:
                        errors.append((group, t, "wrong second step", stride, cap))
                # Limit per-step correction at 60 Hz and allow for decimal rounding.
                if not (-1e-5 <= stride <= cap + .00001 and abs(stride-previous) <= .03501):
                    errors.append((group, t, "stride discontinuity", previous, stride))
                peak = max(peak, abs(stride-previous))
                if key == "combo" and "queued" in r:
                    # This capture records the actual input buffer and hit confirm.
                    # The follow-up may retain the second cut's space, never add to it.
                    current, age = int(r["move"]), int(r["age"])
                    if current == 1:
                        if age <= 11 or (r["queued"], r["confirmed"]) != ("1", "1"):
                            # The step cut has its own 18 cm compensation before
                            # any link. Match that curve exactly, independent of
                            # the second cut's larger 27 cm allowance.
                            expected = 0.
                            if (root / f"opener_body_{side}.csv").is_file():
                                phase = min(1., age / 7.)
                                expected = min(previous + .035, .18 * phase**2 * (3 - 2*phase))
                            if abs(stride - expected) > .00001:
                                errors.append((group, t, "unconfirmed link moved", stride, expected))
                    elif current == 3:
                        if stride > previous + 1e-5 or (age >= 32 and stride > 1e-5):
                            errors.append((group, t, "unexpected finisher travel", stride))
                        if age <= 18 and abs(stride - limit) > .0001:
                            errors.append((group, t, "lost inherited space", stride))
                    elif current not in (1, 2) and stride > 1e-5:
                        errors.append((group, t, "stride outside chain", current, stride))
                elif int(r["move"]) != move and abs(stride) > 1e-5:
                    # Historical recordings only carried the first four steps.
                    if not (key == "combo" and int(r["move"]) == 3 and int(r["age"]) <= 4
                            and previous > 0 and abs(previous - stride - .035) <= .00001):
                        errors.append((group, t, "stride outside move", r["move"], stride))
                previous = stride
                if not all(0 <= float(r[k]) <= 640 for k in ("gripX", "tipX", "heelX", "headX")):
                    errors.append((group, t, "marker off screen"))
                if not abs(float(r["sole"])) <= .01 or not 0 < float(r["rootGap"]) < math.inf:
                    errors.append((group, t, "invalid grounding or root order"))
            r = samples[hit]
            if int(r["move"]) != move or int(arm[hit]["damage"]) <= 0 or not 0 <= float(r["flashX"]) <= 640:
                errors.append((group, "missed expected hit"))
                continue
            # Horizontal silhouette margins at 640 x 360, not a mesh visibility test.
            margins = [side*(float(r["flashX"])-float(r[k])) for k in ("heelX", "gripX", "headX")]
            if any(x < limit for x, limit in zip(margins, (25, 32, 35))):
                errors.append((group, hit, "crowded contact", margins))
            print("WuYong", side, key, "t", hit, "heel/grip/head px",
                  *(round(x, 1) for x in margins), "max stride step", round(peak, 4))
            count += 1
    if count != 4:
        errors.append(("incomplete spacing audit", count))
    print("space errors", len(errors), errors[:6])
    return bool(errors)


def compare_exchanges(old, new):
    """Match both live weapon segments, including the active crossing window."""
    files = [list(rows(path / "round_WuYong.csv")) for path in (old, new)]
    if not files[0] or len(files[0]) != len(files[1]):
        raise ValueError("Need control and candidate recorded in the same mode")
    peak = 0.
    for a, b in zip(*files):
        if any(a[k] != b[k] for k in ("test", "side", "t", "move", "age", "face", "stop",
                                      "hp", "otherhp", "guard", "myguard", "crossings", "blocks", "deflects")):
            raise ValueError(f"Changed exchange on side {b['side']} {b['test']} tick {b['t']}")
        for end in ("b", "t", "ob", "ot"):
            def pos(r):
                return tuple(float(r[end+axis]) for axis in "xyz")
            delta = math.dist(pos(a), pos(b))
            if not delta <= .0001:
                raise ValueError(f"Moved weapon {end} on side {b['side']} {b['test']} tick {b['t']}")
            peak = max(peak, delta)
    print(f"{len(files[0])} paired weapon samples, maximum change {1000*peak:.4f} mm")


def compare_blades(old, new):
    compare_exchanges(old, new)
    # The three-hit chain is a ward-only sequence. Check the live grip,
    # sword base and skinned tip in world space, separately from round data.
    tracks = [[r for r in rows(path / "ward.csv") if r["test"] == "combo"] for path in (old, new)]
    if len(tracks[0]) != len(tracks[1]) or not tracks[0]:
        raise ValueError("Missing combo control")
    peak = 0.
    for a, b in zip(*tracks):
        if any(a[k] != b[k] for k in ("side","t","age","move","stop","damage","face")):
            raise ValueError("Mismatched combo control")
        for end in ("w", "h", "b", "t"):
            def world(r):
                return tuple(float(r["r"+k])+float(r[end+k]) for k in "xyz")
            delta = math.dist(world(a), world(b))
            if not delta <= .0001:
                raise ValueError(f"Combo {end} moved on side {b['side']} step {b['t']}")
            peak = max(peak, delta)
    print(f"{len(tracks[0])} grip and blade samples in combos, maximum change {1000*peak:.4f} mm")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path, help="matching capture before a presentation edit that preserves weapon paths")
    args = parser.parse_args()
    if args.control:
        compare_blades(args.control, args.directory)
    sys.exit(audit(args.directory))
