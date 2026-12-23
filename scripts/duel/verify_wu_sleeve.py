"""Bake the two Wu skins from Unity's displayed joints and intersect them in Blender.

blender -b --factory-startup --python-exit-code 1 -P scripts/duel/verify_wu_sleeve.py -- CAPTURE
The two skins have separate joint lists. Use every nonzero influence, including
the actual thumb, wrist and elbow helpers, without fitting the authored curves.
This tests the base skin before any GPU vertex displacement.
"""
import argparse
import csv
import itertools
from pathlib import Path
import sys

from mathutils.bvhtree import BVHTree
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_wu_cuff import load, rotation
from review_wu_rig import SCALE


def skin(doc, array, name):
    node, = [n for n in doc["nodes"] if n.get("name") == name]
    prim, = doc["meshes"][node["mesh"]]["primitives"]
    rig = doc["skins"][node["skin"]]
    inverse = array(rig["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
    xyz, joints, weights = (array(prim["attributes"][k]) for k in ("POSITION", "JOINTS_0", "WEIGHTS_0"))
    if not np.allclose(weights.sum(axis=1), 1., atol=1e-4):
        raise ValueError("Unnormalized weights in " + name)
    influences = {}
    for j in np.unique(joints[weights > 0]):
        k = doc["nodes"][rig["joints"][j]]["name"]
        ids, cols = np.where((joints == j) & (weights > 0))
        local = xyz[ids].astype(float) @ inverse[j,:3,:3].T + inverse[j,:3,3]
        local[:, 0] *= -1  # glTF to Unity
        influences[k] = ids, weights[ids, cols, None], local
    faces = array(prim["indices"]).reshape(-1, 3)

    def bake(pose):
        result = np.zeros_like(xyz, dtype=float)
        for bone, (ids, wt, points) in influences.items():
            rot, offset = pose[bone]
            result[ids] += wt * (points @ rot.T + offset)
        return result
    return set(influences), faces, bake


def intersect(mesh, vertices, lo, hi):
    # Retain every triangle whose axis-aligned bounds could touch the glove.
    # A long triangle can cross without having a single vertex inside it.
    p = vertices[mesh]
    keep = ((p.max(axis=1) >= lo) & (p.min(axis=1) <= hi)).all(axis=1)
    chosen = mesh[keep]
    ids, remap = np.unique(chosen.ravel(), return_inverse=True)
    if not len(ids):
        return None
    return BVHTree.FromPolygons(vertices[ids].tolist(), remap.reshape(-1, 3).tolist(), all_triangles=True)


def key(r):
    return r["test"], int(r["side"]), int(r["t"])


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("capture", type=Path)
    ap.add_argument("--glb", type=Path, default=Path("App/Resources/DuelCharacters/DuelChar_wuYong.glb"))
    ap.add_argument("--exits-only", action="store_true", help="targeted heavy and linked recovery capture")
    ap.add_argument("--right-only", action="store_true", help="legacy captures of right-facing bouts only")
    args = ap.parse_args(sys.argv[sys.argv.index("--")+1:])
    doc, array = load(args.glb)
    gj, gf, glove = skin(doc, array, "Reed_Glove_R")
    sj, sf, sleeve = skin(doc, array, "Flame_Top")
    required = gj | sj
    expected = set()
    outcomes = (args.capture / "heavy_outcomes.csv").is_file()
    files = ["heavy_outcomes.csv"] if outcomes else ["cadence.csv"]
    if not outcomes and not args.exits_only:
        files.append("last_cut.csv")
    if (args.capture / "posture_arc.csv").is_file():
        files.append("posture_arc.csv")
    for file in files:
        with (args.capture / file).open() as data:
            expected.update(key(r) for r in csv.DictReader(data) if not args.right_only or r["side"] == "1")
    if (args.capture / "ko_light.csv").is_file():
        with (args.capture / "ko_light.csv").open() as data:
            expected.update(("ko", int(r["side"]), int(r["t"])) for r in csv.DictReader(data)
                            if not args.right_only or r["side"] == "1")
    failed = []
    total = 0
    with (args.capture / "rig.csv").open() as data:
        for frame, sample in itertools.groupby(csv.DictReader(data), key):
            if args.right_only and frame[1] != 1:
                continue
            expected.remove(frame)
            if outcomes and frame[0] == "old":
                continue  # editor-only control with the pre-fix body animation
            pose = {}
            for r in sample:
                if r["bone"] in required:
                    rot = rotation(*(float(r["q"+i]) for i in "xyzw"))
                    scale = np.array([float(r.get("s"+i, SCALE)) for i in "xyz"])
                    if not np.isfinite(scale).all() or np.abs(scale).min() < .01:
                        raise ValueError(f"Invalid scale {frame}")
                    pose[r["bone"]] = rot * scale, np.array([float(r[i]) for i in "xyz"])
            if set(pose) != required:
                raise ValueError(f"Missing bone(s) {frame}: {required-set(pose)}")
            g, s = glove(pose), sleeve(pose)
            if not np.isfinite(g).all() or not np.isfinite(s).all():
                raise ValueError(f"Invalid joint {frame}")
            a = intersect(sf, s, g.min(axis=0), g.max(axis=0))
            if a is not None:
                b = intersect(gf, g, s.min(axis=0), s.max(axis=0))
                if b is not None and a.overlap(b):
                    failed.append(frame)
            total += 1
    if expected or not total:
        raise ValueError(f"Incomplete glove replay ({len(expected)} poses missing)")
    if failed:
        raise ValueError(f"Right glove through sleeve in {len(failed)} of {total} frames, first: {failed[:10]}")
    print(f"PASS Wu right glove / sleeve {total} frames, {len(required)} joints, {len(gf)} + {len(sf)} faces")


if __name__ == "__main__":
    main()
