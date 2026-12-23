#!/usr/bin/env python3
"""Check the rising cut, rear kick and linked third cut from the combat camera."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, read
    from .verify_wu_cut_entry import point
    from .verify_wu_turn import surface
else:
    from verify_wu_brace import check, read
    from verify_wu_cut_entry import point
    from verify_wu_turn import surface


def rows(trace, side, name):
    result = [r for r in trace if int(r["side"]) == side and r["test"] == name]
    check(result and all(int(r["t"]) == i and int(r["face"]) == side
                         for i, r in enumerate(result)), f"Missing frames or turn {side} {name}")
    return result


def peak(track, bone):
    return max(math.dist(point(a, bone), point(b, bone)) for a, b in zip(track, track[1:]))


def measurements(track):
    headroom = min(float(r["heady"]) - float(r["sy"]) for r in track)
    arc = [math.degrees(math.asin(float(r["bladeUp"]))) for r in track]
    return (headroom, peak(track, "head"), peak(track, "s"), peak(track, "e"), peak(track, "w"),
            peak(track, "h"), peak(track, "t"), max(float(r["step"]) for r in track),
            max(abs(float(a["roll"]) - float(b["roll"])) for a, b in zip(track, track[1:])),
            arc[-1] - min(arc))


def screen_arc(track, masks, side, move):
    """Angular span of the projected grip-to-tip line through first contact."""
    start, hit = (0, 15) if move == "up" else (52, 68)
    samples = [p for p in masks if p["test"] == move and start <= int(p["t"]) <= hit]
    check([int(p["t"]) for p in samples] == list(range(start, hit+1)), f"Incomplete arc {side} {move}")
    angles = []
    for p in samples:
        t = int(p["t"])
        r = track[t]
        # MeasureSwordHand uses top-left camera pixels. The tip is in
        # bottom-left viewport coordinates. Face right for both captures.
        x, y = float(p["gripX"]), float(p["gripY"])
        dx = side * (640 * float(r["viewTipX"]) - x)
        dy = y - 360 * (1 - float(r["viewTipY"]))
        tag = f"{side} {move} t{t}"
        check(0 < x < 640 and 0 < y < 360 and dx > 0 and math.isfinite(dy), f"Bad blade axis {tag}")
        check(int(p["yaw"]) == int(p["pitch"]) == 0, f"Diagnostic view in arc {tag}")
        angles.append(math.degrees(math.atan2(dy, dx)))
    return max(angles) - min(angles)


def check_lead(track, masks, side, move):
    """A glove can be fully behind the breastplate without touching a triangle."""
    # Test the edited lift separately from the unchanged contact and recovery.
    start, stop, clearance = (1, 14, .145) if move == "up" else (52, 59, .20)
    lead = [p for p in masks if p["test"] == move and start <= int(p["t"]) < stop]
    check([int(p["t"]) for p in lead] == list(range(start, stop)), f"Incomplete lift {side} {move}")
    for p in lead:
        t = int(p["t"])
        tag = f"{side} {move} t{t}"
        r = track[t]
        ahead = side * (float(r["hx"]) - float(r["chx"]))
        check(ahead > clearance, f"Grip drawn back against ribs {tag} ({ahead:.3f} m)")
        total, visible = int(p["total"]), int(p["visible"])
        check(0 < total and 0 <= visible <= total, f"Invalid projected glove {tag}")
        # On the hand-off the far glove emerges from the ribs over two ticks.
        # Allow the transition frame only while the wrist clears the torso.
        emerges = move == "combo" and t == start
        minimum = .01 if emerges else .15
        check(visible >= total * minimum, f"Obscured lifting hand {tag} ({visible}/{total})")
    arc = screen_arc(track, masks, side, move)
    print(side, move, "grip-to-tip screen arc (deg)", round(arc, 2))
    check(arc >= (40 if move == "up" else 57), f"Short projected arc {side} {move}")


def check_surface(path, side, key, last, first=0):
    move = {"rise": "up", "pivot": "kickB", "follow": "combo"}[key]
    masks = read(path / f"{key}_pixels_{side}.csv")
    mesh = read(path / f"{key}_surfaces_{side}.csv")
    check(len(mesh) == len(masks) == last - first + 1, f"Missing glove audit {side} {key}")
    for t, (p, m) in enumerate(zip(masks, mesh), first):
        tag = f"{side} {key} glove at {t}"
        check(int(p["t"]) == int(m["t"]) == t and p["hands"] == "1" and p["test"] == move
              and int(p["yaw"]) == int(p["pitch"]) == 0
              and int(m["gloveFaces"]) > 0 and 0 <= float(m["gloveBindError"]) < .00001, tag)
        check(int(p["total"]) > 0 and p["total"] == m["total"] and p["visible"] == m["visible"]
              and 0 <= int(p["visible"]) <= int(p["total"]), f"Invalid mask {tag}")
        if int(p["visible"]) == 0:
            print(tag, "occluded in projection")
        for part in ("opponent", "legs", "body", "top", "details", "armor", "other"):
            check(int(m[part]) == 0, f"Triangle crossing {tag} with {part}")
    return masks


def steel(path, side):
    data = read(path / f"sword_legs_{side}.csv")
    expected = {(name, t) for name, ticks in (("up", range(35)), ("combo", range(52, 69)),
                                               ("kickB", range(58))) for t in ticks}
    check(len(data) == len(expected) and {(r["test"], int(r["t"])) for r in data} == expected,
          f"Incomplete sword coverage {side}")
    check(len({(r["swordFaces"], r["legFaces"]) for r in data}) == 1,
          f"Mesh topology changed on side {side}")
    for row in data:
        tag = f"{side} {row['test']} t{row['t']}"
        check(min(int(row[k]) for k in ("swordFaces", "legFaces")) > 0, f"Missing mesh {tag}")
        check(int(row["crossings"]) == 0, f"Sword crosses leg {tag}")
        check(all(float(row[k]) == 0 for k in ("alongMin", "alongMax", "dx", "dy", "dz")),
              f"Unexpected contact location {tag}")


def compare(old, new, start, end):
    """Only the edited windows may differ. Do not accept a shifted contact or a changed guard."""
    check(len(old) == len(new), "Changed duration")
    for i, (a, b) in enumerate(zip(old, new)):
        tag = f"{b['side']} {b['test']} t{i}"
        for field in "age move start active total damage stop deflects blocks guardHeld guarding".split():
            check(a[field] == b[field], f"Changed {field} {tag}")
        if b["test"] == "kickB" and i >= 12:
            # A kick hits with the foot. Preserve the body at contact but
            # let the arm carry the blade past the leg during the landing.
            for bone in ("r", "s", "head"):
                check(math.dist(point(a, bone), point(b, bone)) < .001, f"Changed pivot {bone} {tag}")
        elif int(b["damage"]):
            check(math.dist(point(a, "c"), point(b, "c")) < .005, f"Shifted strike {tag}")
        if i < start or i >= end:
            for bone in ("s", "e", "w", "h", "t", "b", "head"):
                check(math.dist(point(a, bone), point(b, bone)) < .001, f"Changed {bone} {tag}")


def verify(path, control=None):
    data = read(path / "ward.csv")
    base = read(control / "ward.csv") if control else None
    # Windows are half-open camera ticks, including hit stop. Move ages
    # pause during contact, so the end of a window is not the clip age.
    windows = (("up", 0, 30, 15, 6), ("combo", 52, 67, 68, 3), ("kickB", 0, 58, 12, 13))
    for side in (1, -1):
        for name, start, end, hit, move in windows:
            tag = f"{side} {name}"
            track = rows(data, side, name)
            if base:
                compare(rows(base, side, name), track, start, end)
            check(len(track) >= max(end, hit + 1) and all(int(track[t]["age"]) == t - start and
                  int(track[t]["move"]) == move for t in range(start, hit + 1)), f"Wrong phase {tag}")
            check(int(track[hit]["damage"]) > 0, f"Missing hit {tag}")
            if name != "kickB":
                check(float(track[hit]["edgeDot"]) > .8 and float(track[hit]["travel"]) > .001,
                      f"Wrong edge {tag}")
            window = track[max(0, start-1):hit+1]
            for r in track[max(0, start - 1):max(end, hit + 1)]:
                check(0 <= float(r["bindError"]) < .001 and 19 < float(r["flex"]) < 99
                      and 0 <= float(r["wrist"]) < 32 and abs(float(r["roll"])) < 67
                      and abs(float(r["foreRoll"])) < 35, f"Joint limit or grip {tag} t{r['t']}")
                check(0 < float(r["viewTipX"]) < 1 and 0 < float(r["viewTipY"]) < 1,
                      f"Tip outside camera {tag} t{r['t']}")
            metrics = measurements(window)
            room, head, shoulder, elbow, wrist, grip, tip, turn, roll, arc = metrics
            print(tag, "headroom, head, shoulder, elbow, wrist, grip, tip, turn, roll, rise",
                  *(round(x, 4) for x in metrics))
            if name == "up":
                check(room > .035 and head < .15 and shoulder < .12, f"Shoulder hike {tag}")
                check(turn < 22 and grip < .14 and tip < .43 and arc > 23, f"Short or abrupt rise {tag}")
                for r in window:
                    check(min(float(r[k]) for k in ("guardX", "tipX")) > 0 and
                          min(float(r[k]) for k in ("guardShoulder", "tipShoulder", "handShoulder")) > -.035
                          and float(r["bladeUp"]) >= -.10, f"Lost forward guard {tag} t{r['t']}")
                masks = check_surface(path, side, "rise", 34)
                check_lead(track, masks, side, name)
            elif name == "combo":
                check(turn < 33.5 and roll < 31 and wrist < .13 and grip < .15, f"Locked arm {tag}")
                for row in read(path / f"turn_{side}.csv"):
                    check(all(int(row[k]) == 0 for k in ("details", "armor", "other")),
                          f"Glove contact with armour {tag} t{row['t']}")
                check_lead(track, read(path / f"grip_pixels_{side}.csv"), side, name)
                problems = surface(path, side)
                check(not problems, " ".join(problems))
            else:
                check(turn < 35 and roll < 30 and wrist < .165 and grip < .17, f"Pivot jump {tag}")
                check(min(math.dist(point(r, "e"), point(r, "ch")) for r in window) > .18,
                      f"Elbow folds into torso {tag}")
                check(len(track) >= 60 and int(track[48]["move"]) == 13 and int(track[49]["move"]) == 0,
                      f"Missing landing {tag}")
                landing = track[47:60]
                check(peak(landing, "h") < .20 and peak(landing, "t") < .40,
                      f"Grip jumps on return {tag}")
                check_surface(path, side, "pivot", 57)
        steel(path, side)
        if base:
            compare(rows(base, side, "reply"), rows(data, side, "reply"), 0, 0)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    args = parser.parse_args()
    verify(args.directory, args.control)
    print("PASS rising cut, third cut and rear kick on both sides")
