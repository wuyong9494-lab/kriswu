#!/usr/bin/env python3
"""Check the linked draw and its 3D glove crossings on both sides of the court."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, read
    from .verify_wu_cut_entry import point, tracks
else:
    from verify_wu_brace import check, read
    from verify_wu_cut_entry import point, tracks


def motion(track, bone):
    # Include the last cross sample and the unchanged frame of contact.
    # This catches discontinuities at both ends of the authored turn.
    samples = [point(r, bone) for r in track[51:69]]
    vectors = [tuple(b - a for a, b in zip(u, v)) for u, v in zip(samples, samples[1:])]
    changes = [math.dist(u, v) for u, v in zip(vectors, vectors[1:])]
    return max(math.hypot(*v) for v in vectors), math.sqrt(sum(d*d for d in changes)/len(changes))


def surface(base, side):
    probes = read(base / f"turn_{side}.csv")
    check([int(r["t"]) for r in probes] == list(range(52, 69)), f"Incomplete turn on side {side}")
    check(len({r["gloveFaces"] for r in probes}) == 1, f"Glove topology changed on side {side}")
    counts = ("opponent", "legs", "details", "top", "body", "armor", "other")
    problems = []
    if "gloveBindError" in probes[0]:
        errors = [float(r["gloveBindError"]) for r in probes]
        check(all(0 <= e < .001 for e in errors), f"Invalid glove space {side} {errors}")
        print(side, "maximum glove skinning error (mm)", round(max(errors)*1000, 3))
    for row in probes:
        total, visible, hidden = (int(row[k]) for k in ("total", "visible", "hiddenByOpponent"))
        label = f"{side} t{row['t']}"
        check(total > 0 and 0 <= visible <= total and 0 <= hidden <= total-visible,
              f"Invalid glove coverage {label}")
        check(int(row["gloveFaces"]) > 0 and int(row["nearbyFaces"]) > 0,
              f"Missing mesh data {label}")
        crossings = {k: int(row[k]) for k in counts if int(row[k])}
        print(label, "visible", f"{visible/total:.1%}", "opponent occlusion", f"{hidden/total:.1%}",
              "crossed faces", crossings)
        # Flame_Top also contains the opposite sleeve. Transverse
        # crossings at the hand-off are not a legitimate wrist seam.
        if any(k in crossings for k in ("opponent", "legs", "body", "top")):
            problems.append(f"Glove surface crossing {label} {crossings}")
        if int(row["t"]) in (56, 58, 68) and visible * 5 < total:
            problems.append(f"Obscured grip {label} {visible}/{total}")
    return problems


def verify(base, control=None):
    current = tracks(base)
    old = tracks(control) if control else None
    problems = []
    for side in (1, -1):
        track = current[side, "combo"]
        check(len(track) > 68 and int(track[51]["move"]) == 2, f"Missing cross {side}")
        for tick in range(52, 69):
            r = track[tick]
            check(int(r["move"]) == 3 and int(r["age"]) == tick - 52, f"Turn timing {side} {tick}")
            check(float(r["bindError"]) < .001 and float(r["step"]) <= 40,
                  f"Binding or shoulder jump {side} {tick}")
        hit = track[68]
        check(int(hit["damage"]) > 0 and float(hit["edgeDot"]) > .8,
              f"Wrong edge at contact {side}")
        for bone, peak, rms in (("s", .16, .052), ("e", .16, .045), ("w", .18, .055),
                                ("h", .18, .06), ("t", .43, .11)):
            now = motion(track, bone)
            print(side, bone, "peak step / RMS change in step (m)", *(round(x, 4) for x in now))
            check(now[0] < peak and now[1] < rms, f"Turn discontinuity {side} {bone} {now}")
        if old:
            prior = old[side, "combo"]
            check(len(prior) == len(track), f"Combo duration changed {side}")
            for tick, (a, b) in enumerate(zip(prior, track)):
                if 52 <= tick < 68:
                    continue
                for bone in ("s", "e", "w", "h", "b", "t"):
                    check(math.dist(point(a, bone), point(b, bone)) < .005,
                          f"Outside linked draw {side} t{tick} {bone}")
            drop = float(prior[55]["sy"]) - float(track[55]["sy"])
            print(side, "shoulder drop from previous turn at t55 (cm)", round(drop*100, 2))
        problems.extend(surface(base, side))
    check(not problems, "\n".join(problems))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--control", type=Path, help="Previous capture with the same combat spacing")
    args = parser.parse_args()
    verify(args.folder, args.control)
