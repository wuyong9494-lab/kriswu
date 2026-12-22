#!/usr/bin/env python3
"""Check camera projection from CaptureCourt and/or CaptureLook. No game asset dependencies."""
import argparse
import csv
import itertools
import math
from pathlib import Path
import struct
import subprocess

STAGES = {"BambooShrine", "Sanctuary", "CrimsonCliff", "FrostBridge"}


def rows(base, name):
    with (base / name).open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def top_gap(path):
    # Uniform near-black camera clear colour spanning the top six rows.
    # The old Sanctuary guard exposed a continuous band on 44% of the screen.
    pixels = subprocess.check_output([
        "magick", str(path), "-gravity", "North", "-crop", "x6+0+0", "+repage",
        "-scale", "256x1!", "-colorspace", "Gray", "-depth", "8", "gray:-"])
    if len(pixels) != 256:
        raise ValueError(f"Invalid sky strip for {path.name}")
    spans = itertools.groupby(pixels, key=lambda value: value < 15)
    return max((len(list(group)) for dark, group in spans if dark), default=0) / 256


def check_look(base, sky, errors, stages, finish=False, resume=False):
    sample = rows(base, "framing.csv")
    expected = set()
    for stage in stages:
        for side in (1, -1):
            if resume and stage=="Sanctuary" and side==1:
                continue
            poses = ["stance", "guard"]
            if finish:
                poses.append("contact")
                if stage == "Sanctuary":
                    poses.extend(("meet", "deflect"))
            elif stage in ("Sanctuary", "BambooShrine"):
                poses.extend(("rise", "return"))
            if side == 1 and not finish:
                poses.append("contact")
            expected.update(f"look_{stage}_{side}_{pose}.png" for pose in poses)
    seen = set()
    top = []
    for row in sample:
        name = row["shot"]
        path = base / name
        if name not in expected or name in seen:
            errors.append(f"Unexpected shot {name}")
            continue
        seen.add(name)
        with path.open("rb") as f:
            magic, w, h = struct.unpack(">8s8xII", f.read(24))
        if magic != b"\x89PNG\r\n\x1a\n" or (w,h) != (int(row["width"]),int(row["height"])):
            errors.append(f"Bad PNG dimensions {name}")
        for field in ("rootX", "rootY", "headX", "headY", "tipX", "tipY", "opponentX", "opponentY"):
            if not 0 <= float(row[field]) <= 1:
                errors.append(f"{name} {field} outside viewport")
        if finish:
            with (base / ("before_" + name)).open("rb") as f:
                control = struct.unpack(">8s8xII", f.read(24))
            if control != (magic, w, h):
                errors.append(f"Reference dimensions differ on {name}")
        if sky and row["stage"] == "Sanctuary":
            band = top_gap(path)
            top.append(band)
            if band > .25:
                errors.append(f"Inspect sky in {name}: dark span {band:.1%}")
    if expected - seen:
        errors.append(f"Missing {sorted(expected - seen)}")
    print(f"Stage frames {len(seen)} across {len(stages)} stages")
    if top:
        print(f"Widest uninterrupted dark band at Sanctuary top {max(top):.1%}")


def check_traces(base, errors):
    sample = rows(base, "ward.csv")
    prev = None
    jumps = []
    seen = set()
    count = 0
    for row in sample:
        group = (row["side"],row["test"])
        seen.add(group)
        tick = int(row["t"])
        z = -float(row["camZ"])
        if not math.isfinite(z) or z <= 0 or not 0 < float(row["fov"]) < 180:
            errors.append(f"{group} tick {tick}: invalid camera")
            continue
        if prev and prev[0] == group and prev[1] + 1 == tick:
            jumps.append((abs(z/prev[2]-1),group,tick))
        prev = group,tick,z
        outside = [k for k in ("viewTipX","viewTipY","viewRootY","viewHeadY","otherHeadY")
                   if not 0 <= float(row[k]) <= 1]
        if outside:
            if count < 5:
                errors.append(f"{group} tick {tick}: clipped {outside}")
            count += 1
    required = {"kickU","forward","block","combo","reply","jab","heavy","cross"}
    for side in ("1","-1"):
        missing = required - {key for s,key in seen if s == side}
        if missing:
            errors.append(f"Side {side} missing {sorted(missing)}")
    if not jumps:
        errors.append("No consecutive projected samples")
        return
    print(f"Combat ticks {len(sample)} across {len(seen)} mirrored cases, out of bounds {count}")
    jump, group, tick = max(jumps)
    # A single 60 Hz jump above this threshold in a normal scripted exchange
    # signals an emergency fit firing too late. No cinematic shots in this trace.
    if jump > .06:
        errors.append(f"Camera Z jump {jump:.2%} in {group} at {tick}")
    print(f"Largest consecutive camera Z change {jump:.2%} in {group} tick {tick}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--sky",action="store_true",help="Inspect Sanctuary sky with ImageMagick 7")
    parser.add_argument("--stage", action="append", choices=sorted(STAGES), help="Verify a selected stage (repeatable)")
    parser.add_argument("--finish",action="store_true",help="Verify paired Wu steel captures")
    parser.add_argument("--finish-resume",action="store_true",help="Only the missing Sanctuary left and both bamboo directions")
    args = parser.parse_args()
    if args.finish_resume:
        args.finish=True
    errors = []
    if (args.folder / "framing.csv").exists():
        stages = set(args.stage or STAGES)
        if args.finish:
            stages = {"Sanctuary", "BambooShrine"}
        check_look(args.folder, args.sky, errors, stages, args.finish, args.finish_resume)
        # Older and wake-only captures don't contain contact samples.
        if (args.folder / "ground.csv").is_file():
            if __package__:
                from .verify_ground import verify
            else:
                from verify_ground import verify
            verify(args.folder, stages)
    elif args.sky or args.stage:
        errors.append("Missing framing.csv for stage check")
    if (args.folder / "ward.csv").exists():
        check_traces(args.folder, errors)
    elif not (args.folder / "framing.csv").exists():
        errors.append("Missing ward.csv or framing.csv")
    if errors:
        raise SystemExit("\n".join(errors))


if __name__ == "__main__":
    main()
