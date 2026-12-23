"""Validate the non-rendering rig capture before an offline refit."""
import csv
from collections import defaultdict
import math
from pathlib import Path
import sys


def verify(base):
    parts = {"WuView_arm_r", "WuView_forearm_r", "WuView_hand_r", "WuView_weapon_r",
             "WuView_arm_l", "WuView_hand_l", "head", "chest", "pelvis"}
    shots = defaultdict(set)
    keys = {"jab","combo","heavy","up","forward","down","back","reply","kick",
            "kickU","kickD","kickB","kickF","flinch","rollF","rollB","throwF","throwB"}
    with (base/"rig.csv").open(newline="") as src:
        for row in csv.DictReader(src):
            name, tick = row["test"], int(row["t"])
            if name not in keys:
                continue
            if not all(math.isfinite(float(row[k])) for k in ("x", "y", "z")):
                raise ValueError(f"Non-finite position {name} {tick}")
            if abs(math.hypot(*(float(row["q"+c]) for c in "xyzw"))-1) > .0001:
                raise ValueError(f"Bad rotation {name} {tick}")
            shots[name, tick].add(row["bone"])
    for name in keys:
        ticks = sorted(t for k, t in shots if k == name)
        if not ticks or ticks != list(range(len(ticks))):
            raise ValueError(f"Missing steps {name}")
        for t in ticks:
            if parts - shots[name, t]:
                raise ValueError(f"Missing joints {name} {t} {parts - shots[name, t]}")
    print(len(shots), "skeleton samples", len(keys), "traces")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
