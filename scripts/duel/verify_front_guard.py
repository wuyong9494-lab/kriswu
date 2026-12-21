#!/usr/bin/env python3
"""Inspect post-skin Wu traces produced by CaptureDefense or CaptureCourt.

Usage: python3 scripts/duel/verify_front_guard.py build/sf4-screenshots/ward.csv
Coordinates are metres, signed towards the opponent. Move IDs are numeric to
remain compatible with verify_wu_ward.py. The checks do not grade the artwork.
"""
import argparse
import csv
import math
from collections import defaultdict
from pathlib import Path

ATTACKS = {"jab": 1, "heavy": 4, "up": 6, "down": 7, "forward": 5, "back": 8, "reply": 6}
KICKS = {"kick": 9, "kickF": 10, "kickU": 11, "kickD": 12, "kickB": 13}
MIN_VERTICAL = math.cos(math.radians(25))


def spans(ticks):
    out = []
    for t in sorted(set(ticks)):
        if out and out[-1][1] + 1 == t:
            out[-1][1] = t
        else:
            out.append([t, t])
    return ",".join(str(a) if a == b else f"{a}-{b}" for a, b in out)


def verify(path, require_images=False):
    groups = defaultdict(list)
    errors = []
    with path.open(encoding="utf-8-sig", newline="") as src:
        reader = csv.DictReader(src)
        if not {"phase", "edgeDot", "bladeUp", "handShoulder", "damage"} <= set(reader.fieldnames or ()):
            print("Missing front-guard data. Run the updated CaptureDefense or CaptureCourt.")
            return 1
        for row in reader:
            key = row["test"]
            if key not in ATTACKS and key not in KICKS and key not in ("combo","block"):
                continue
            r = {k: float(v) for k, v in row.items() if k not in ("test", "shot")}
            if not all(map(math.isfinite, r.values())):
                raise ValueError(f"non-finite sample at row {reader.line_num}")
            r["shot"] = row["shot"]
            groups[int(r["side"]), key].append(r)

    for side in (1, -1):
        for key in (*ATTACKS, *KICKS, "combo", "block"):
            rows = groups[side, key]
            tag = ("R " if side == 1 else "L ") + key
            if not rows or [r["t"] for r in rows] != list(range(len(rows))):
                errors.append(tag + " missing or discontinuous ticks")
                continue
            bad = defaultdict(list)

            def check(row, condition, reason):
                if not condition:
                    bad[reason].append(int(row["t"]))

            phases = {r["phase"] for r in rows if r["phase"]}
            expected = {5} if key == "block" else {1, 2, 3}
            if key in ("reply", "jab"):
                expected.add(4)
            if key in KICKS or key == "combo":
                expected = set()
            if phases != expected:
                errors.append(f"{tag} photo phases {phases}, expected {expected}")
            for r in rows:
                check(r, r["face"] == side, "direction")
                check(r, r["bindError"] <= .005, "tip binding >5mm")
                if r["phase"]:
                    shot = r["shot"]
                    check(r, shot.startswith("front_") and shot.endswith(".jpg"), "photo path")
                    if require_images:
                        image = path.parent / shot
                        check(r, image.is_file() and image.stat().st_size > 0, "missing photo")

            if key in KICKS or key == "combo":
                # A kick connects with the leg. The blade must stay clear of
                # the floor and ahead of the root but its edge need not lead.
                combo = key == "combo"
                ids = []
                landed = []
                for r in rows:
                    move = r["move"]
                    if move and (not ids or move != ids[-1]):
                        ids.append(int(move))
                    check(r, min(r["guardX"], r["tipX"]) > 0, "blade behind root")
                    check(r, r["tipY"] > 0, "tip below floor")
                    if combo:
                        check(r, min(r["guardShoulder"], r["tipShoulder"], r["handShoulder"]) > -.035,
                              "grip/tip behind shoulder")
                        check(r, r["bladeUp"] >= -.10, "tip down")
                    if r["damage"] > 0:
                        landed.append(int(move))
                        if combo:
                            check(r, r["edgeDot"] > 0 and r["travel"] > .001, "back edge or stalled")
                wanted = [1, 2, 3] if combo else [KICKS[key]]
                if ids != wanted or (combo and landed != wanted):
                    errors.append(f"{tag} moves {ids}, contacts {landed}, expected {wanted}")
                if combo:
                    guard = [r for r in rows if r["guardHeld"] and r["guarding"]]
                    if len(guard) < 12 or len(rows) - 1 - guard[-1]["t"] < 12:
                        errors.append(f"{tag} missing guard or release after finisher")
                    else:
                        for r in guard[-5:]:
                            check(r, r["bladeUp"] >= MIN_VERTICAL, "post-combo guard tilted")
                    dots = [round(r["edgeDot"],3) for r in rows if r["damage"] > 0]
                    print(f"{tag:10} combo edge {dots}, held {len(guard)} ticks")
            elif key == "block":
                # Evaluate settled guard through first contact. Later recoil is
                # intentionally distinct from standing guard.
                contact = next((r["t"] for r in rows if r["blocks"]), -1)
                guard = [r for r in rows if 10 <= r["t"] <= contact]
                if not guard:
                    errors.append(tag + " no sustained block/contact")
                    continue
                for r in guard:
                    check(r, r["guardHeld"] and r["guarding"], "unbraced")
                    check(r, min(r["guardX"], r["tipX"], r["guardShoulder"], r["tipShoulder"]) > 0,
                          "guard behind")
                    check(r, r["bladeUp"] >= MIN_VERTICAL, "guard >25deg from vertical")
                lean = math.degrees(math.acos(max(-1, min(1, min(r["bladeUp"] for r in guard)))))
                print(f"{tag:10} guard t10-{contact:.0f}, max lean {lean:.1f} deg")
            else:
                active = [r for r in rows if r["move"]]
                if not active or {r["move"] for r in active} != {ATTACKS[key]}:
                    errors.append(tag + " unexpected move")
                    continue
                rest = [r for r in rows if r["t"] > active[-1]["t"]]
                if len(rest) < 12:
                    errors.append(tag + " incomplete return to idle")
                direct = []
                for r in rows:
                    if r["damage"] > 0 and not r["move"]:
                        print(f"{tag:10} separate HP loss outside move t{r['t']:.0f} hp={r['damage']:.0f}")
                    if r["t"] < active[0]["t"]:
                        continue
                    phase = ("idle" if not r["move"] else "raise" if r["age"] < r["start"] else
                             "active" if r["age"] < r["start"] + r["active"] else "recover")
                    check(r, min(r["guardX"], r["tipX"]) > 0, phase + " blade behind root")
                    check(r, min(r["guardShoulder"], r["tipShoulder"], r["handShoulder"]) > -.035,
                          phase + " grip/tip behind shoulder")
                    # A low follow-through is legitimate. Flag a hanging tip
                    # when the hand is elevated, during startup and at rest.
                    if phase in ("raise", "idle") or r["wy"] >= r["sy"] - .08:
                        check(r, r["bladeUp"] >= -.10, phase + " tip down")
                    if r["damage"] > 0 and r["move"]:
                        direct.append(f"t{r['t']:.0f}:{r['edgeDot']:+.3f}")
                        check(r, r["travel"] > .001 and r["edgeDot"] > 0, "back edge or stalled")
                if not direct:
                    errors.append(tag + " no direct damage sample")
                watched = active + rest
                mins = [min(r[k] for r in watched) for k in ("guardX", "tipX", "handShoulder", "bladeUp")]
                print(f"{tag:10} edge {','.join(direct)} min guard/tip/hand-vs-shoulder/up " +
                      " ".join(f"{v:+.3f}" for v in mins))
            for reason, ticks in bad.items():
                errors.append(f"{tag} {reason}: t{spans(ticks)}")
    for issue in errors:
        print("FAIL", issue)
    print(f"front guard: {len(errors)} issue groups")
    return int(bool(errors))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ward", type=Path)
    parser.add_argument("--require-images", action="store_true")
    args = parser.parse_args()
    raise SystemExit(verify(args.ward, args.require_images))
