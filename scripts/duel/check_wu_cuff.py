"""Check Wu's authored sword grips against his actual skinned cuff.

From repo root with the private rig staged:
blender -b -t 2 --factory-startup --python-exit-code 1 -P scripts/duel/check_wu_cuff.py

This is a local preflight. Both meshes are evaluated in right forearm space,
so a turn of the entire character has no effect. The Unity captures still
check the live blend, opposite arm, torso and other fighter on each facing.
"""
import argparse
import json
import math
from pathlib import Path
import re
import struct
import sys

from mathutils import Quaternion
from mathutils.bvhtree import BVHTree
import numpy as np


def load(path):
    data = path.read_bytes()
    if data[:4] != b"glTF":
        raise ValueError("Stage the private Wu GLB before checking the cuff")
    size = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + size])
    if data[24 + size:28 + size] != b"BIN\x00":
        raise ValueError("Expected the Wu rig's embedded binary chunk")

    def array(key):
        a = doc["accessors"][key]
        view = doc["bufferViews"][a["bufferView"]]
        n = {"SCALAR": 1, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
        kind = np.dtype({5121: "u1", 5123: "<u2", 5125: "<u4", 5126: "<f4"}[a["componentType"]])
        if "sparse" in a or a.get("normalized") or view["buffer"] != 0:
            raise ValueError("Unsupported Wu accessor")
        offset = 28 + size + view.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = view.get("byteStride", kind.itemsize * n)
        return np.ndarray((a["count"], n), kind, data, offset, (stride, kind.itemsize))

    return doc, array


def rotation(x, y, z, w):
    return np.array(Quaternion((w, x, y, z)).normalized().to_matrix())


def mesh(doc, array, name):
    # The glove and sleeve use different skins. Joint numbers are local to each.
    nodes = doc["nodes"]
    parent = {child: i for i, node in enumerate(nodes) for child in node.get("children", [])}
    node, = [node for node in nodes if node.get("name") == name]
    primitive, = doc["meshes"][node["mesh"]]["primitives"]
    skin = doc["skins"][node["skin"]]
    inverse = array(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
    xyz, joints, weights = (array(primitive["attributes"][k]) for k in ("POSITION", "JOINTS_0", "WEIGHTS_0"))
    triangles = array(primitive["indices"]).reshape(-1, 3)
    vertex = np.column_stack([xyz, np.ones(len(xyz))])
    assigned = np.zeros(len(xyz))
    influences = []

    for j in np.unique(joints[weights > 0]):
        idx = skin["joints"][j]
        transform = inverse[j].astype(float)
        while idx in parent and nodes[idx]["name"] != "WuView_forearm_r":
            bone = nodes[idx]
            # Rotation at either joint comes from the pose. Keep its children
            # in the authored local space and add the joint origin when baking.
            if bone["name"] in ("WuView_hand_r", "WuView_forearm_twist_r"):
                break
            local = np.eye(4)
            local[:3, 3] = bone.get("translation", (0, 0, 0))
            local[:3, :3] = rotation(*bone.get("rotation", (0, 0, 0, 1))) * bone.get("scale", (1, 1, 1))
            transform = local @ transform
            idx = parent[idx]
        key = nodes[idx]["name"]
        if key not in ("WuView_hand_r", "WuView_forearm_twist_r", "WuView_forearm_r"):
            continue
        ids, cols = np.where((joints == j) & (weights > 0))
        wt = weights[ids, cols].astype(float)
        np.add.at(assigned, ids, wt)
        origin = np.zeros(3) if key == "WuView_forearm_r" else np.array(nodes[idx]["translation"])
        influences.append((ids, wt[:, None], vertex[ids] @ transform[:3].T, key, origin))

    # Exclude the left sleeve and any mixed triangles joining the upper arm.
    keep = np.abs(assigned - 1.) < 1.e-4
    faces = triangles[keep[triangles].all(axis=1)].tolist()
    if not faces or (name == "Reed_Glove_R" and len(faces) != len(triangles)):
        raise ValueError(f"Unexpected forearm binding in {name}")

    def bake(pose):
        result = np.zeros_like(xyz, dtype=float)
        for ids, wt, local, key, origin in influences:
            np.add.at(result, ids, wt * (local @ pose[key].T + origin))
        return BVHTree.FromPolygons(result.tolist(), faces, all_triangles=True)
    return bake


def poses(source):
    tracks = (("lowRise", 0, 22), ("crossTurn", 0, 16), ("longCut", 3, 18),
              ("heavyExit", 23, 6), ("secondReturn", 21, 19),
              ("advancingCut", 4, 20), ("breakLift", 0, 40))
    for track, start, count in tracks:
        body = source.split("static readonly Pose[] " + track + " =")[1].split("};")[0]
        keys = re.findall(r"new Pose\((\d+),\s*(.+?)\)\s*\),", body)
        if [int(t) for t, _ in keys] != list(range(start, start + count)):
            raise ValueError(f"Incomplete wrist keys in {track}")
        for tick, key in keys:
            x, y, z, w = map(float, key.rsplit("new Quaternion(", 1)[1].replace("f", "").split(","))
            # Match WuDisplayPose's shortest signed twist and half-angle cuff.
            roll = math.remainder(2 * math.atan2(y, w), math.tau)
            angle = .5 * (roll + math.radians(25))
            # Unity's x reflection conjugates these rotations back into glTF.
            yield track, tick, {
                "WuView_hand_r": rotation(x, -y, -z, w),
                "WuView_forearm_twist_r": rotation(0, -math.sin(angle / 2), 0, math.cos(angle / 2)),
                "WuView_forearm_r": np.eye(3),
            }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--glb", type=Path, default=Path("App/Resources/DuelCharacters/DuelChar_wuYong.glb"))
    parser.add_argument("--form", type=Path, default=Path("UnityDuelArena/Assets/Scripts/Combat/SF4WuSwordForm.cs"))
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    doc, array = load(args.glb)
    glove, cuff = (mesh(doc, array, name) for name in ("Reed_Glove_R", "Flame_Top"))
    failures = []
    total = 0
    for track, tick, pose in poses(args.form.read_text()):
        faces = {i for _, i in glove(pose).overlap(cuff(pose))}
        total += 1
        if faces:
            failures.append(f"{track} age {tick} ({len(faces)} cuff faces)")
    if failures:
        raise ValueError("Glove through cuff: " + ", ".join(failures))
    print(f"PASS Wu glove and cuff, {total} authored poses")


if __name__ == "__main__":
    main()
