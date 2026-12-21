#!/usr/bin/env python3
"""Measure Wu's live trail separately from the blade and hit sparks in CaptureLook."""
import argparse
import csv
import math
from pathlib import Path

import numpy as np
from PIL import Image


def require(test, label):
    if not test:
        raise ValueError(label)


def load_frame(path, width):
    with Image.open(path) as im:
        require(im.format == "PNG" and im.mode == "RGB" and im.size == (width, 720),
                f"Bad capture: {path.name}")
        return np.asarray(im, dtype=np.float32) @ np.array([.2126, .7152, .0722], np.float32)


def projected_path(rows, hit, width, height):
    # Each added sample contributes three pairs of vertices after the first
    # ring. This fixed first cut never drops an intermediate tip sample.
    pairs = int(rows[hit]["vertices"]) // 2
    require(pairs >= 4 and (pairs-1) % 3 == 0, "Unexpected ribbon topology")
    begin = hit - (pairs-1)//3
    require(begin >= 0 and all(int(rows[j]["samples"]) == 1+int(rows[j-1]["samples"])
                               for j in range(begin+1, hit+1)), "Nonconsecutive tip samples")
    return np.array([(width*float(r["tipU"]), height*(1-float(r["tipV"])))
                     for r in rows[begin:hit+1]])


def measure(clean, rendered, path, threshold=24, half_width=28):
    # Rain, moving bamboo and postprocessing can also change between renders.
    # Restrict both images to the same corridor around the logged tip polyline.
    # Its margin covers the wide core, render depth bias and camera movement.
    diff = rendered - clean
    y, x = np.nonzero(diff >= threshold)
    candidates = np.stack([x+.5, y+.5], axis=1)
    mask = np.zeros(len(x), dtype=bool)
    for a, b in zip(path, path[1:]):
        tangent = b-a
        t = np.clip((candidates-a) @ tangent / max(1e-8, tangent @ tangent), 0, 1)
        gap = candidates - a - t[:, None]*tangent
        mask |= np.sum(gap*gap, axis=1) <= (half_width * clean.shape[0]/720)**2
    dots = candidates[mask]
    require(len(dots) >= 8, "Missing visible trail")
    point = path[-1]
    center = np.mean(dots, axis=0)
    axis = np.linalg.eigh(np.cov(dots.T))[1][:, -1]
    lo, hi = np.percentile((dots-center) @ axis, [2, 98])
    reach = max(1., hi-lo)
    distance = np.min(np.linalg.norm(dots-point, axis=1))
    return dict(area=len(dots), length=round(reach, 2), areaPerLength=round(len(dots)/reach, 2),
                nearTip=round(float(distance), 2), bright=int((diff[y[mask], x[mask]] >= 64).sum()))


def audit(base, stage, side, rows, strict):
    key = f"{stage} {side:+d}"
    width = 1280 if stage == "Sanctuary" else 1560
    require([int(row["tick"]) for row in rows] == list(range(55)), f"{key}: incomplete timeline")
    hp = [int(row["hp"]) for row in rows]
    drops = [i for i in range(1, len(rows)) if hp[i] < hp[i-1]]
    require(len(drops) == 1, f"{key}: expected a single hit")
    hit = drops[0]
    main = rows[hit]
    stop = int(main["stop"])
    require(0 < stop < len(rows)-hit-1, f"{key}: invalid hit-stop")
    def axis(row):
        return tuple(float(row["tip"+k]) - float(row["base"+k]) for k in "XYZ")

    for i, row in enumerate(rows):
        vals = [float(row[p]) for p in ("baseX","baseY","baseZ","tipX","tipY","tipZ","tipU","tipV")]
        require(all(map(math.isfinite, vals)), f"{key}: non-finite transform")
        require(0 <= int(row["vertices"]) <= 80, f"{key}: invalid ribbon mesh")
        if hit <= i < hit+stop:
            require(int(row["stop"]) == stop-(i-hit), f"{key}: skipped hit-stop")
            require(row["hp"] == main["hp"], f"{key}: repeated damage during stop")
            # SF4CombatEngine may release the attacking side two ticks early.
            if int(row["stop"]) > 2:
                require(all(row[f] == main[f] for f in ("age","vertices","samples")),
                        f"{key}: changed ribbon during shared stop at {i}")
                require(math.dist(axis(row), axis(main)) < .001,
                        f"{key}: relative tip moved during shared stop at {i}")
        if row["frame"]:
            name = f"wake_{stage}_{side}_{i:02}.png"
            if side == 1 and i == hit:
                name = f"look_{stage}_1_contact.png"
            require(row["frame"] == name and (base/name).is_file(), f"{key}: wrong frame at {i}")
    require(int(rows[hit+stop]["stop"]) == 0 and int(rows[-1]["vertices"]) == 0,
            f"{key}: stuck hit-stop or lingering trail")
    if stage == "Sanctuary":
        needed = {9, hit, hit+3, hit+8, hit+11, hit+15, hit+23}
        require({i for i, r in enumerate(rows) if r["frame"]} == needed, f"{key}: missing sequence")
    name = main["frame"]
    require(name and int(main["vertices"]) >= 4, f"{key}: missing hit frame")
    if strict:
        require(hit == 10 and stop == 6 and hp[hit-1]-hp[hit] == 268,
                f"{key}: light cut timing or damage changed")
    path = projected_path(rows, hit, width, 720)
    clean = load_frame(base/("clean_"+name), width)
    old = measure(clean, load_frame(base/("wide_"+name), width), path)
    live = measure(clean, load_frame(base/name, width), path)
    if strict:
        require(live["area"] < old["area"]*.65, f"{key}: broad white wake")
        require(live["length"] >= .55*old["length"], f"{key}: lost the arc")
        require(live["nearTip"] < 24, f"{key}: detached tip")
    print(f'{key} hit {hit}, hold {stop}, light area {old["area"]} -> {live["area"]}, '
          f'length {old["length"]} -> {live["length"]}, nearest tip {live["nearTip"]} px')
    return dict(stage=stage, side=side, tick=hit, hold=stop, damage=hp[hit-1]-hp[hit],
                **{"old_"+k: v for k,v in old.items()}, **live)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    groups = {}
    with (args.folder/"wake.csv").open(encoding="utf-8-sig", newline="") as src:
        for row in csv.DictReader(src):
            groups.setdefault((row["stage"], int(row["side"])), []).append(row)
    require(set(groups) == {(s,d) for s in ("Sanctuary","BambooShrine") for d in (-1,1)},
            "Expected two courts in both directions")
    out = [audit(args.folder, stage, side, data, args.strict) for (stage,side), data in groups.items()]
    if args.csv:
        with args.csv.open("w", encoding="utf-8", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=out[0].keys())
            writer.writeheader()
            writer.writerows(out)


if __name__ == "__main__":
    main()
