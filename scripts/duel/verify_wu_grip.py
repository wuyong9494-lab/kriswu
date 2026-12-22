#!/usr/bin/env python3
"""Separate projected occlusion from baked right-glove triangle crossings."""
import argparse
from collections import defaultdict
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, read
    from .verify_wu_release import FIRST_IDLE
else:
    from verify_wu_brace import check, read
    from verify_wu_release import FIRST_IDLE


PARTS = ("legs", "opponent", "details", "top", "body", "armor", "other")
MASKS = PARTS + ("weapon",)
WINDOWS = {name: range(t-4, t+12) for name, t in FIRST_IDLE.items()}
WINDOWS["forward"] = range(48, FIRST_IDLE["forward"]+12)
WINDOWS["combo"] = range(52, 69)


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


def verify(path, control=None):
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
            crossed = {k: int(m[k]) for k in PARTS if int(m[k])}
            if crossed:
                print(label, "crossed faces", crossed)
            if any(k in crossed for k in ("opponent", "legs", "body", "top", "armor")):
                problems.append(label)
            groups[name].append((int(p["visible"])/int(p["total"]), t, max(MASKS, key=lambda k: int(p[k]))))
        for name, group in groups.items():
            lo, frame, cover = min(group)
            print(side, name, "minimum", f"{lo:.1%}", "at", frame, "leading mask", cover,
                  "fully hidden", sum(v == 0 for v, _, _ in group))
    check(not problems, f"Glove intersections on {len(problems)} frames. First cases {problems[:5]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path, help="Matching full defense capture")
    args = parser.parse_args()
    verify(args.directory, args.control)
