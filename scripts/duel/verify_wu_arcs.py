#!/usr/bin/env python3
"""Inspect each normal sword wind-up through the first reactive frames."""
import math
import sys
from pathlib import Path

if __package__:
    from .verify_court_pressure import verify as verify_pressure
    from .verify_wu_depth import audit as depth_errors
    from .verify_wu_opener import verify_glove
    from .verify_wu_brace import read, check
    from .verify_wu_cut_entry import point
else:
    from verify_court_pressure import verify as verify_pressure
    from verify_wu_depth import audit as depth_errors
    from verify_wu_opener import verify_glove
    from verify_wu_brace import read, check
    from verify_wu_cut_entry import point


# Startup ticks and minimum change in elevation from apex to impact.
# The rising cut dips and then lifts, so its range uses the low point.
ARCS = dict(jab=(10, 26), heavy=(22, 54), forward=(14, 38),
            up=(15, 10), back=(16, 41), down=(16, 55))


def verify_reply(rows, label):
    # Include the very last held guard, not just the first two attack samples.
    begin = next((i for i, r in enumerate(rows) if r["move"] == "6" and r["age"] == "0"), -1)
    check(begin > 0 and int(rows[begin - 1]["deflects"]) > 0, f"Missing parry before {label}")
    arc = rows[begin-1:begin+16]
    check([int(r["age"]) for r in arc[1:]] == list(range(16)), f"Interrupted {label}")
    hits = [r for r in rows if int(r["damage"]) > 0]
    check(hits == [arc[-1]] and float(hits[0]["edgeDot"]) > .7, f"Missed edge {label}")
    step = max(float(r["step"]) for r in arc[1:])
    check(step < 35, f"Upper arm snapped on {label} {step:.2f}")
    for bone, limit in (("e", .20), ("w", .22), ("t", .54)):
        peak = max(math.dist(point(a, bone), point(b, bone)) for a, b in zip(arc, arc[1:]))
        check(peak <= limit, f"Jump {label} {bone} {peak:.3f}")
        print(label, bone, "peak step (m)", round(peak, 3), "arm (deg)", round(step, 2))


def verify_reads(path):
    # The last exchange uses identical attacks and the same AI up to contact.
    # Only the player's final directional sample can differ between the forks.
    raw = read(path / "blade_read.csv")
    expected = 0
    for side in (1, -1):
        for level, repeats in ((0, 2), (1, 3), (2, 2)):
            for last in (1, 0):
                label = (side, level, last)
                traces = [r for r in raw if (int(r["side"]), int(r["level"]), int(r["final"])) == label]
                for turn in range(repeats+1):
                    rows = [r for r in traces if int(r["pass"]) == turn]
                    final = turn == repeats
                    ticks = list(range(-5, 31 if final else 1))
                    expected += len(ticks)
                    check([int(r["t"]) for r in rows] == ticks, f"Missing blade read {label} {turn}")
                    impact = rows[5]
                    direction = last if final else 1
                    check(all(r["player"] == "1" and r["clashes"] == "0" for r in rows[:5])
                          and int(impact["player"]) == direction and impact["clashes"] == "1"
                          and impact["stop"] == "3" and impact["hp"] == rows[0]["hp"]
                          and impact["foeHP"] == rows[0]["foeHP"], f"Contact changed {label} {turn}")
                    if not final:
                        continue
                    rival = -1 if level else 0
                    check(all(int(r["rival"]) == rival for r in rows[:6]), f"Uncommitted read {label}")
                    recovery = ((11, 4) if last else (4, 8)) if level else ((4, 9) if last else (6, 6))
                    check((int(impact["stun"]),int(impact["foeStun"])) == recovery,
                          f"Wrong advantage {label}")
                    for col, delay in zip(("move", "foeMove"), recovery):
                        earliest = next((int(r["t"]) for r in rows[5:] if r[col] != "None"), -1)
                        check(earliest == delay+4, f"Reply timing {label} {col} {earliest}")
                    if level == 2:
                        for tick in ticks:
                            image = path / f"read_{side}_{last}_{tick+5:02}.jpg"
                            check(image.is_file() and image.stat().st_size, f"Missing {image.name}")
                    print("Blade read", label, "recovery", recovery, "HP loss",
                          int(impact["hp"])-int(rows[-1]["hp"]), int(impact["foeHP"])-int(rows[-1]["foeHP"]))
    check(len(raw) == expected, "Extra blade read ticks")


def verify_empty_arm(path, side):
    # Check the actual empty sleeve in the same camera as the sword hand.
    # A correction at the shoulder must not stretch the elbow or simply move
    # the occlusion to an adjacent sample.
    pixels = read(path / f"lift_pixels_{side}.csv")
    track = read(path / f"lift_free_{side}.csv")
    check([int(r["t"]) for r in track] == list(range(23)) and
          all(r["age"] == r["t"] for r in track), f"Missing heavy free arm {side}")
    for a, b in (("s", "e"), ("e", "w")):
        size = [math.dist(point(row, a), point(row, b)) for row in track]
        check(min(size) > .2 and max(size) - min(size) < .001, f"Stretched free arm {side} {a}")
    check([int(r["t"]) for r in pixels] == list(range(23)), f"Missing heavy coverage {side}")
    visible = min(int(r["visible"])/int(r["total"]) for r in pixels[:10])
    check(visible >= .2, f"Heavy sleeve hides grip {side} {visible:.1%}")
    speed = max(math.dist(point(a, "w"), point(b, "w")) for a, b in zip(track[:9], track[1:10]))
    elbow = max(math.dist(point(a, "e"), point(b, "e")) for a, b in zip(track[:9], track[1:10]))
    check(speed < .22 and elbow < .22, f"Heavy lift jump {side} wrist {speed:.3f} elbow {elbow:.3f}")
    print(side, "heavy lift minimum visible", round(100*visible, 1), "free wrist peak", round(speed, 4))


def verify_directional(path, side, key, lead, shoulder):
    # Include the seam after the last adjusted key. A smoother local arm
    # angle can still hide a large shift of the torso or the wrist.
    name = f"{key} {side}"
    turn, reach = {"forward": (28, .15), "down": (25, .115), "back": (27, .13)}[key]

    def peak(bone):
        return max(math.dist(point(a, bone), point(b, bone)) for a, b in zip(lead[:9], lead[1:10]))

    check(shoulder < turn, f"Upper arm turn {name} {shoulder:.2f}")
    check(peak("w") < reach and peak("s") < .165, f"Hand or shoulder jump {name}")
    check(all(float(r["bindError"]) < .005 for r in lead), f"Lost sword {name}")

    def load(prefix):
        rows = [r for r in read(path / f"lead_{prefix}_{side}.csv") if r["test"] == key]
        check([int(r["t"]) for r in rows] == list(range(9)), f"Missing {prefix} {name}")
        return rows

    sleeve = load("free")
    pixels = load("pixels")
    for a, b in (("s", "e"), ("e", "w")):
        size = [math.dist(point(r, a), point(r, b)) for r in sleeve]
        check(min(size) > .2 and max(size) - min(size) < .001, f"Stretch {name}")
    check(all(r["hands"] == "1" and 0 <= int(r["visible"]) <= int(r["total"]) and
              int(r["total"]) > 0 for r in pixels), f"Bad glove projection {name}")
    minimum = min((int(r["visible"])/int(r["total"]), int(r["t"])) for r in pixels)
    check(minimum[0] >= .20, f"Sleeve hides {name} grip {minimum}")
    if key == "back":
        for joint in ("e", "w"):
            jump = max(math.dist(point(a, joint), point(b, joint)) for a, b in zip(sleeve, sleeve[1:]))
            check(jump < .23, f"Rear cut free arm {name} {joint} {jump:.3f}")
    print(name, "wrist step", round(peak("w"), 4), "minimum glove", round(100*minimum[0], 1), "t", minimum[1])


def verify(path):
    verify_reads(path)
    # Legacy footage predates the heavy-versus-light input matrix.
    if (path / "pressure.csv").exists() or (path / "pressure_edge.csv").exists():
        verify_pressure(path)
    check(not depth_errors(path), "Blade separated from the struck volume")
    data = read(path / "ward.csv")
    for side in (1, -1):
        direction = "R" if side > 0 else "L"
        reply = [r for r in data if int(r["side"]) == side and r["test"] == "reply"]
        verify_glove(path, side, "heavy")
        verify_empty_arm(path, side)
        verify_glove(path, side, "combo")
        verify_reply(reply, f"{direction} reply")
        for t in range(10, 43):
            shot = path / f"reply_{direction}_{t:03}.jpg"
            check(shot.is_file() and shot.stat().st_size > 0, f"Missing {shot.name}")
        for key, (hit, minimum) in ARCS.items():
            rows = [r for r in data if int(r["side"]) == side and r["test"] == key]
            tag = f"{direction} {key}"
            check([int(r["t"]) for r in rows[:hit+11]] == list(range(hit+11)), f"Missing frames {tag}")
            for i in range(hit+11):
                shot = path / f"lead_{direction}_{key}_{i:03}.jpg"
                check(shot.is_file() and shot.stat().st_size > 0, f"No capture {shot}")
            check(int(rows[hit]["damage"]) > 0 and float(rows[hit]["edgeDot"]) > .7, f"Bad edge {tag}")
            lead = rows[:hit+1]
            check([int(r["age"]) for r in lead] == list(range(hit+1)), f"Interrupted {tag}")
            pitch = [math.degrees(math.asin(float(r["bladeUp"]))) for r in lead]
            swing = pitch[-1]-min(pitch) if key == "up" else max(pitch)-pitch[-1]
            check(swing >= minimum, f"Short arc {tag} {swing:.1f}")
            shoulder = max(float(r["step"]) for r in lead)
            check(shoulder < 35, f"Upper arm snapped {tag} {shoulder:.1f}")
            for r in lead:
                check(abs(float(r["roll"])) <= 67 and abs(float(r["foreRoll"])) < 35 and
                      19 < float(r["flex"]) < 99 and float(r["wrist"]) < 32, f"Joint limit {tag}")
            for bone, limit in (("e", .222), ("w", .236), ("t", .54)):
                peak = max(math.dist(point(a, bone), point(b, bone)) for a, b in zip(lead, lead[1:]))
                check(peak <= limit, f"Jump {tag} {bone} {peak:.3f}")
            if key in ("forward", "down", "back"):
                verify_directional(path, side, key, lead, shoulder)
            if key == "heavy":
                # Check the hand itself. A smooth shoulder can still send
                # the wrist sideways too quickly during the grounded turn.
                drift = max(math.dist(point(a, "w"), point(b, "w")) for a, b in zip(lead, lead[1:]))
                check(drift < .17 and shoulder < 26, f"Heavy entry jump {tag} {drift} {shoulder}")
                check(all(0 < float(r["viewTipX"]) < 1 and 0 < float(r["viewTipY"]) < 1 and
                          float(r["bindError"]) < .005 for r in lead), f"Lost blade on {tag}")
                check(float(lead[-1]["edgeDot"]) > .9 and int(lead[-1]["damage"]) == 439,
                      f"Heavy contact changed {tag}")
            print(tag, "elevation range / upper arm step", round(swing, 1), round(shoulder, 1))


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
