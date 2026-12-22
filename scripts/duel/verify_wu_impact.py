#!/usr/bin/env python3
"""Audit Wu's two mirrored steel cuts on both stages in CaptureLook."""
import argparse
import csv
import math
from collections import defaultdict
from itertools import product
from pathlib import Path


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_file(directory, name):
    path = directory / name
    require(path.is_file() and path.stat().st_size > 0, f"Missing capture {name}")


def verify(directory, first_image=0):
    require(0 <= first_image < 560 and first_image%2 == 0, "Invalid first image index")
    traces = defaultdict(list)
    with (directory / "impact.csv").open(encoding="utf-8-sig", newline="") as stream:
        for row in csv.DictReader(stream):
            traces[row["stage"], int(row["side"]), row["attack"]].append(row)
    cases = set(product(("Sanctuary", "BambooShrine"), (1, -1), ("jab", "heavy")))
    require(set(traces) == cases, "Incomplete or unexpected coverage")
    results = {}
    absolute = -1
    for (stage, side, attack), rows in traces.items():
        case = f"{stage}_{side}_{attack}"
        ticks = 56 if attack == "jab" else 84
        require([int(r["tick"]) for r in rows] == list(range(ticks)), f"Timeline {case}")
        hits = [i for i, r in enumerate(rows) if int(r["damage"]) > 0]
        require(hits == [10 if attack == "jab" else 22], f"Contact timing {case}: {hits}")
        hit = hits[0]
        contact = rows[hit]
        require(0 < float(contact["u"]) < 1 and 0 < float(contact["v"]) < 1,
                f"Offscreen contact {case}")
        require(int(contact["stop"]) >= 2 and abs(float(contact["age"])-1/60) < 1e-5,
                f"First spark time {case}")
        damage = int(contact["damage"])
        require(int(rows[-1]["hp"]) == int(rows[0]["hp"]) - damage, f"HP mismatch {case}")
        for i, row in enumerate(rows):
            absolute += 1
            key = f"cut_{case}_{i:02d}"
            require(all(math.isfinite(float(v)) for k, v in row.items()
                        if k not in ("stage", "attack", "frame")), f"Invalid measurement {key}")
            require(int(row["serial"]) == int(i >= hit), f"Repeated or early emission {key}")
            vertices = int(row["vertices"])
            age = float(row["age"])
            if i < hit or age >= .20:
                require(vertices == 0, f"Unexpected visible mesh {key}")
            elif age <= .10:
                require(vertices > 0, f"Early disappearance {key}")
            if i > hit:
                require(row["sweep"] == contact["sweep"], f"Re-aimed after contact {key}")
                if int(row["stop"]) > 0:
                    require(abs(age-2/60) < 1e-5, f"Hit-stop not held {key}")
                require(age >= float(rows[i-1]["age"]), f"Spark rewound {key}")
            if absolute < first_image:
                require(not row["frame"], f"Unexpected prior image {key}")
                continue
            if i == hit:
                for prefix in ("", "clean_", "old_"):
                    check_file(directory, prefix+key+".png")
            if not i % 2:
                require(row["frame"] == key+".jpg", f"Frame index {key}")
                check_file(directory, row["frame"])
                if vertices > 0:
                    check_file(directory, "old_"+row["frame"])
        require(int(rows[-1]["vertices"]) == 0, f"Still visible at rest {case}")
        results[stage, side, attack] = (hit, damage, int(contact["stop"]))
        print(case, "hit", hit, "damage", damage, "stop", contact["stop"],
              "local sweep (deg)", round(math.degrees(float(contact["sweep"])), 1))
    for stage, attack in product(("Sanctuary", "BambooShrine"), ("jab", "heavy")):
        require(results[stage,1,attack] == results[stage,-1,attack], f"Asymmetric result {stage} {attack}")
    print(len(results), "cuts,", sum(map(len,traces.values())), "steps")
    return traces


def combine(parts, destination):
    """Join archived draws only after comparing every replayed input step."""
    import shutil
    import tempfile

    require(not destination.exists(), f"Output directory already exists: {destination}")
    result = []
    sources = []
    for base in parts:
        with (base / "impact.csv").open(encoding="utf-8-sig", newline="") as stream:
            more = list(csv.DictReader(stream))
        require(len(result) < len(more) <= 560, f"No new steps in {base}")
        for i, (old, new) in enumerate(zip(result, more)):
            require(not new["frame"], f"Duplicate render at step {i}")
            for col in old:
                if col == "frame":
                    continue
                if col in ("stage", "side", "attack", "tick", "damage", "hp", "stop", "serial", "vertices"):
                    same = old[col] == new[col]
                else:
                    same = abs(float(old[col])-float(new[col])) < .0001
                require(same, f"Different {col} at step {i} in {base}")
        # A timeout could interrupt a draw between writing the PNG and
        # flushing its row. Only keep frames explicitly listed in the trace.
        sources.extend([base] * (len(more) - len(result)))
        result.extend(more[len(result):])
    require(len(result) == 560, f"Only {len(result)} of 560 steps available")
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        target = Path(tmp)/"film"
        target.mkdir()
        with (target/"impact.csv").open("w", newline="", encoding="utf-8") as out:
            writer = csv.DictWriter(out, fieldnames=list(result[0]))
            writer.writeheader()
            writer.writerows(result)
        for row, directory in zip(result, sources):
            shot = row["frame"]
            if not shot:
                continue
            require(Path(shot).name == shot and shot.endswith(".jpg"), f"Invalid frame {shot}")
            names = [shot]
            if int(row["vertices"]) > 0:
                names.append("old_"+shot)
            if int(row["damage"]) > 0:
                names.extend(prefix+shot[:-4]+".png" for prefix in ("", "old_", "clean_"))
            for name in names:
                check_file(directory, name)
                shutil.copyfile(directory / name, target / name)
        verify(target)
        target.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--first-image", type=int, default=0, help="skip only previously saved images")
    parser.add_argument("--combine", nargs="+", type=Path, help="ordered archive directories to merge")
    args = parser.parse_args()
    if args.combine:
        if args.first_image:
            parser.error("--combine expects all parts, starting at step 0")
        combine(args.combine, args.directory)
    else:
        verify(args.directory, args.first_image)
