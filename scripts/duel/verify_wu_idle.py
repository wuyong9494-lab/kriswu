#!/usr/bin/env python3
"""Inspect the grip on the live bones, not only the equipped sword's transform."""
import argparse
from collections import defaultdict
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import point, tracks
    from .verify_wu_shoulder import screen_arc
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import point, tracks
    from verify_wu_shoulder import screen_arc


def verify(path):
    windows = {"hold": range(240), "brace": range(48), "combo": range(110, 145)}
    cases = defaultdict(list)
    for r in read(path / "idle_wrist.csv"):
        cases[int(r["side"]), r["test"]].append(r)
    check(set(cases) == {(s, k) for s in (1, -1) for k in windows}, "Missing facing or exercise")
    for (side, name), rows in cases.items():
        check([int(r["t"]) for r in rows] == list(windows[name]), f"Incomplete {side} {name}")
        if name == "hold":
            check(float(rows[-1]["clock"]) - float(rows[0]["clock"]) > 3.74, "Short idle cycle")
        lengths, idle = [], []
        for i, r in enumerate(rows):
            t = int(r["t"])
            tag = f"{side} {name} t{t}"
            check(int(r["face"]) == side, f"Wrong facing {tag}")
            # Forward grip requires both thumb and index to stay guard-side
            # of the little finger. A reversed mount negates both projections.
            check(.07 < float(r["thumbLead"]) < .10 and .06 < float(r["indexLead"]) < .095,
                  f"Reversed or missing fingers {tag}")
            lengths.append([math.dist(point(r, a), point(r, b)) for a, b in
                            (("s", "e"), ("e", "w"), ("w", "g"), ("g", "b"), ("b", "t"))])
            shot = (name == "hold" and t % 4 == 0 or name == "brace" and t % 2 == 0 or
                    name == "combo" and t >= 126 and t % 3 == 0)
            if shot:
                file = f"idle_{side}_{name}_{t:03d}.jpg"
                check(r["shot"] == file and (path / file).stat().st_size > 1024, f"Missing view {tag}")
            if name == "hold" or name == "brace" and t >= 34 or name == "combo" and t >= 140:
                check(r["guard"] == r["move"] == "0", f"Not in idle {tag}")
                check(abs(float(r["twist"])) < 45 and abs(float(r["palm"])) < 65,
                      f"Excess palm roll {tag}")
                check(20 < float(r["elbow"]) < 38 and float(r["flex"]) < 25, f"Joint bend {tag}")
                check(side * (float(r["tx"]) - float(r["gx"])) > 1.25, f"Blade turned back {tag}")
                idle.append(r)
            if name == "brace" and 10 <= t < 20 or name == "combo" and 120 <= t <= 128:
                check(r["guard"] == "1" and float(r["ty"]) - float(r["by"]) > 1.4,
                      f"Lost vertical guard {tag}")
            if i and (name == "hold" or name == "brace" and t >= 20 or name == "combo" and t >= 129):
                for bone in ("e", "w", "g"):
                    limit = .012 if name == "hold" else .12
                    check(math.dist(point(r, bone), point(rows[i-1], bone)) < limit,
                          f"Jump in {bone} on return {tag}")
        for chain in zip(*lengths):
            check(max(chain) - min(chain) < .001, f"Bone stretch or socket drift {side} {name}")
        print(side, name, len(rows), "steps, peak settled wrist flex / twist / palm (degrees)",
              *(round(max(abs(float(r[k])) for r in idle), 2) for k in ("flex", "twist", "palm")),
              "min thumb lead (mm)", round(min(float(r["thumbLead"]) for r in rows) * 1000, 1))


def verify_lift(path, control=None):
    if control:
        compare(control, path)
        old = tracks(control)
    poses = tracks(path)
    for side in (1, -1):
        rows = poses[side, "combo"]
        if control:
            prior = old[side, "combo"]
            check(len(prior) == len(rows), "Different combo length")
            keys = "t move age start active total damage stop guardHeld guarding blocks deflects face".split()
            for a, b in zip(prior, rows):
                check(all(a[k] == b[k] for k in keys), f"Combat changed {side} {a['t']}")
        for t in (10, 36, 68):
            r = rows[t]
            check(int(r["damage"]) > 0 and float(r["edgeDot"]) > .8, f"Bad striking edge {side} t{t}")
            if control:
                for k in ("s", "e", "w", "h", "b", "t"):
                    check(math.dist(point(r, k), point(prior[t], k)) < .0001,
                          f"Changed contact position {side} {t} {k}")
        view = {}
        for name in ("follow", "grip"):
            masks = read(path / f"{name}_pixels_{side}.csv")
            surfaces = read(path / f"{name}_surfaces_{side}.csv")
            check(len(masks) == len(surfaces), f"Missing mesh samples {side}")
            for p, m in zip(masks, surfaces):
                if p["test"] != "combo":
                    continue
                t = int(p["t"])
                check(t not in view and int(m["t"]) == t, f"Wrong sample {side} {t}")
                check(p["visible"] == m["visible"] and p["total"] == m["total"] and
                      0 <= int(p["visible"]) <= int(p["total"]) and int(p["total"]) > 0,
                      f"Invalid depth sample {side} {t}")
                if 50 <= t <= 57:
                    for part in ("opponent", "legs", "body", "top", "details", "armor", "other"):
                        check(int(m[part]) == 0, f"Hand crossing {part} {side} t{t}")
                view[t] = p
        ratios = []
        for t in range(50, 58):
            r, p = rows[t], view[t]
            tag = f"{side} t{t}"
            check(r["damage"] == r["stop"] == "0", f"Contact during transition {tag}")
            ratios.append(int(p["visible"]) / int(p["total"]))
            check(ratios[-1] >= (.20 if t <= 52 else .15), f"Obscured grip {tag}")
            for k in ("w", "h"):
                check(math.dist(point(r, k), point(rows[t-1], k)) < .135, f"Jumping {k} {tag}")
            check(0 <= float(r["bindError"]) < .001, f"Unbound weapon {tag}")
        arc = screen_arc(rows, [view[t] for t in sorted(view)], side, "combo")
        print(side, "lift to contact (degrees)", round(arc, 2), "visible glove (%)",
              *(round(x*100, 1) for x in ratios))
        check(arc > 60, f"Short projected third cut {side}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--control", type=Path)
    args = parser.parse_args()
    verify(args.capture)
    verify_lift(args.capture, args.control)
