#!/usr/bin/env python3
"""Check the first rendered impact on Unity host-input and fixed-tick paths.

Run on the court-bouts directory from [contact-time] [steel-fit] [unity-only].
No iOS playback or hardware latency is measured here.
"""
import argparse
from collections import Counter, defaultdict
import csv
import math
from pathlib import Path

if __package__:
    from .verify_wu_cadence import check_finish, rows, verify as verify_cadence
else:
    from verify_wu_cadence import check_finish, rows, verify as verify_cadence


def timeline(folder):
    grouped = defaultdict(list)
    serial = 0
    for row in rows(folder / "contact_time.csv"):
        key = int(row["side"]), row["test"]
        if int(row["t"]) != len(grouped[key]):
            raise ValueError(f"Out-of-order frame for {key}: {row['t']}")
        if not grouped[key]:
            require(int(row["sounds"]) == serial, f"Unexpected audio event between trials at {key}")
        serial = int(row["sounds"])
        grouped[key].append(row)
    return grouped


def require(value, label):
    if not value:
        raise ValueError(label)


def verify_ko(folder):
    sides = defaultdict(list)
    for r in rows(folder / "ko_light.csv"):
        sides[int(r["side"])].append(r)
    require(set(sides) == {-1, 1}, "Missing KO facing")
    for side, frames in sides.items():
        require([int(r["t"]) for r in frames] == list(range(46)), f"Incomplete KO {side}")
        for i, r in enumerate(frames):
            require((r["health"], r["ko"]) == (("1", "0") if i < 37 else ("0", "1")),
                    f"Wrong KO timing {side} {i}")
            if i < 37:
                continue
            if i == 37:
                require(r["kind"] == "Break" and int(r["vertices"]) > 0,
                        f"Missing winning cut sparks {side}")
            # The fixed-tick runner advances the existing 400 ms light once
            # before drawing contact. It must stay on the KO decay curve.
            expected = 11.5 * (1 - (i-36)/24)**2
            require(abs(float(r["light"]) - expected) < .001, f"KO light overwritten {side} {i}")
        print("KO", side, "light at 37 / 45", frames[37]["light"], frames[45]["light"])


def compare(folder, baseline, *, posture_only=False):
    columns = {
        "cadence.csv": "side test t move age stop hp press path zone bladeFraction gap",
        "last_cut.csv": "side test t move age stop hp foeHP posture enemyPosture "
                        "blocks deflects breaks dizzy reply input effect",
    }
    if posture_only:
        del columns["cadence.csv"]
    for name, keys in columns.items():
        actual = list(rows(folder / name))
        old = list(rows(baseline / name))
        require(len(actual) == len(old), f"Row count changed in {name}")
        for i, (a, b) in enumerate(zip(actual, old)):
            for k in keys.split():
                require(a[k] == b[k], f"{name} {i} changed {k} {a[k]} vs {b[k]}")
        print("Compared", name, len(actual), "frames")


def verify(folder, output=None, *, posture_only=False):
    if posture_only:
        check_finish(folder)
    else:
        verify_cadence(folder)
    tracks = timeline(folder)
    expected = Counter()
    for filename in ("cadence.csv", "last_cut.csv"):
        for r in rows(folder / filename):
            key = int(r["side"]), r["test"]
            i = int(r["t"])
            expected[key] += 1
            require(i < len(tracks[key]), f"Missing contact sample {key} {i}")
            sample = tracks[key][i]
            expected_hp = r["hp"] if filename == "cadence.csv" else r["foeHP"]
            require(sample["foeHP"] == expected_hp and
                    all(r[k] == sample[k] for k in ("move", "age", "stop")),
                    f"Contact and pose sampled at different times {key} {i}")
    require(Counter({k: len(v) for k, v in tracks.items()}) == expected, "Missing contact samples")
    counts = Counter()
    measured = []
    for (side, case), samples in tracks.items():
        fixed = case in ("last", "deflect", "block")
        kind = case.split("_")[0]
        hz = 60 if fixed else int(case.split("_")[1])
        # The mix counter is per engine, the spark slots are per round.
        require(int(samples[0]["serial"]) == 0, f"Stale contact on {side} {case}")
        for i in range(1, len(samples)):
            prev, r = samples[i-1], samples[i]
            label = f"{side} {case} frame {i}"
            loss = int(prev["foeHP"]) - int(r["foeHP"])
            added = int(r["serial"]) - int(prev["serial"])
            sounds = int(r["sounds"]) - int(prev["sounds"])
            impact = fixed and i == 14
            steel = loss > 0 and kind != "kickD"
            require(added == int(impact or loss > 0), f"Unexpected spark timing {label}")
            require(sounds == int(steel), f"Unexpected odachi mix {label}")
            if not added:
                continue
            if impact:
                expected_kind = {"block": "Guard", "last": "Break", "deflect": "Deflect"}[case]
            elif fixed:
                expected_kind = "Break"
            else:
                expected_kind = "Cut" if steel else "Blunt"
            require(r["kind"] == expected_kind, f"Wrong spark {label}")
            require(int(r["stop"]) > 0 and int(r["vertices"]) > 0, f"Invisible hit {label}")
            require(0 < float(r["seconds"]) <= 1 / hz + .00001, f"Stale or delayed burst {label}")
            load = float(r["ownLoad"] if impact else r["foeLoad"])
            require(0 < load <= 1, f"No force on target at {label}")
            if steel:
                body = "hitHeavy" if kind in ("heavy", "last") else "hitLight"
                require(r["body"] == body, f"Unexpected body voice {label}")
                for prefix in ("edge", "body"):
                    require(0 < float(r[prefix+"Level"]) <= 1 and .55 <= float(r[prefix+"Rate"]) <= 1.85,
                            f"Invalid voice settings {label}")
            peak = 0
            if impact and case != "block":
                peak = 2.5  # Stage clamps requests under 2.5.
            if loss > 0 and kind in ("heavy", "last"):
                peak = 2.8
            offset = None
            if not peak:
                require(abs(float(r["light"])) < .001, f"Unexpected light {label}")
            else:
                p = float(r["x"]), max(.45, float(r["y"])), -.95
                light = tuple(float(r[k+"Light"]) for k in "xyz")
                offset = math.dist(p, light)
                require(offset < .0002, f"Flash away from spark {label} ({offset})")
                require(abs(float(r["light"]) - peak) < .001, f"Missing first-frame peak {label}")
                require(i + 1 < len(samples) and float(samples[i+1]["light"]) < peak, f"Repeated peak {label}")
                counts["peak"] += 1
            counts["steel" if steel else "guard" if impact else "kick"] += 1
            measured.append(dict(side=side, case=case, hz=hz, frame=i, loss=loss, stop=r["stop"],
                                 spark=r["kind"], vertices=r["vertices"], load=load, odachi=sounds,
                                 body=r["body"] if steel else "", light=r["light"], offset=offset))
    coverage = (2, 6, 0, 6) if posture_only else (122, 6, 10, 16)
    require((counts["steel"], counts["guard"], counts["kick"], counts["peak"]) == coverage,
            f"Unexpected coverage {counts}")
    print("Contacts", len(measured), dict(counts))
    if output:
        with output.open("w", newline="") as fp:
            writer = csv.DictWriter(fp, fieldnames=measured[0])
            writer.writeheader()
            writer.writerows(measured)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--csv", type=Path)
    parser.add_argument("--control", type=Path, help="previous cadence capture")
    args = parser.parse_args()
    verify(args.capture, args.csv)
    verify_ko(args.capture)
    if args.control:
        compare(args.capture, args.control)
