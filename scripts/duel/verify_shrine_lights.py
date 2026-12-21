#!/usr/bin/env python3
"""Check colour and detail in paired CaptureLook output. Requires Pillow."""

import argparse
import csv
from collections import Counter
from pathlib import Path
from statistics import median, pstdev

from PIL import Image

# Fixed camera poses from CaptureLook. Reproject these if the lens or blocking changes.
PANELS = {
    "1_stance": ((237, 386), (1322, 386)),
    "-1_stance": ((237, 386), (1322, 386)),
    "1_guard": ((266, 406), (1293, 406)),
    "-1_guard": ((266, 406), (1293, 406)),
    "1_contact": ((226, 384), (1319, 384)),
}
SHRINE = "look_BambooShrine_"


def pixels(image, bounds):
    part = image.crop(bounds)
    return [part.getpixel((x, y)) for y in range(part.height) for x in range(part.width)]


def luma(p):
    return .2126*p[0] + .7152*p[1] + .0722*p[2]


def panel(image, x, y):
    if image.size != (1560, 720) or image.mode != "RGB":
        raise ValueError("Expected the 1560x720 RGB perspective capture")
    patch = pixels(image, (x-10, y-18, x+11, y+19))
    middle = pixels(image, (x-5, y-5, x+6, y+6))
    ends = [p for offset in (-16, 16)
            for p in pixels(image, (x-7, y+offset-2, x+8, y+offset+3))]
    center = median(map(luma, middle))
    edge = median(map(luma, ends))
    white = sum(r > 240 and g > 225 and b > 155 for r, g, b in patch)
    return (round(center, 2), round(edge, 2), round(center-edge, 2),
            round(median(r-b for r, g, b in middle), 2), white)


def check_lights(folder, control=None):
    for pose, positions in PANELS.items():
        shot = SHRINE + pose + ".png"
        for label, (x, y) in zip(("L", "R"), positions):
            with Image.open(folder / shot) as image:
                new = panel(image, x, y)
            old = ()
            if control:
                with Image.open(control / shot) as image:
                    old = panel(image, x, y)
                if old[4] < 600 or new[4] >= old[4]*.5:
                    raise ValueError(f"Check the HDR control and panel highlight {pose} {label}: {old}, {new}")
            if new[0] < 115 or new[2] < 12 or new[3] < 35:
                raise ValueError(f"Missing warm light or falloff in {pose} {label}: {new}")
            yield (shot, label, x, y, *new, *old)


def check_hdr(folder):
    # Run on the dedicated camera-format pair. Select the old flat highlight only,
    # then measure the same pixels after the higher precision intermediate.
    shot = SHRINE + "1_stance.png"
    with Image.open(folder / ("ldr_"+shot)) as a, Image.open(folder / shot) as b:
        for name, rect in (("SunDeng", (1102,353,1136,399)), ("WuYong", (275,274,518,454))):
            old, new = pixels(a, rect), pixels(b, rect)
            bright = Counter(p for p in old if min(p) > 180)
            if not bright:
                raise ValueError("Missing comparison highlight on " + name)
            key = bright.most_common(1)[0][0]
            sample = [i for i, p in enumerate(old) if max(abs(x-y) for x,y in zip(p,key)) <= 1]
            before, after = [pstdev(luma(frame[i]) for i in sample) for frame in (old, new)]
            if len(sample) < 45 or after <= before+1.5:
                raise ValueError("Check the intermediate colour buffer on " + name)
            print(name, len(sample), "sampled pixels, luma SD", round(before,2), "->", round(after,2))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("directory", type=Path)
    ap.add_argument("--control", type=Path, help="Previous HDR lighting capture")
    ap.add_argument("--hdr-pair", type=Path, help="Folder recorded with LOOK_HDR_PAIR=1")
    ap.add_argument("--csv", type=Path)
    args = ap.parse_args()
    if args.hdr_pair:
        check_hdr(args.hdr_pair)
    rows = list(check_lights(args.directory, args.control))
    if args.csv:
        fields = ["center", "ends", "falloff", "warmth", "palePixels"]
        with args.csv.open("w", newline="", encoding="utf-8") as f:
            writer = csv.writer(f)
            writer.writerow(["shot","side","x","y"] + fields + (["old_"+k for k in fields] if args.control else []))
            writer.writerows(rows)
    print(len(rows), "panels, minimum falloff", min(row[6] for row in rows))


if __name__ == "__main__":
    main()
