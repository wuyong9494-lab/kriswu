#!/usr/bin/env python3
"""Rebuild the two existing public scenery files. No actor, prop, or downloaded input."""

import argparse
import json
import struct
import subprocess
import tempfile
from hashlib import sha256
from pathlib import Path

import numpy as np
from grove_geometry import cloister, gate, grove, ivy
from sanctuary_arch import build_arch

BASE = "fb50661056a9dbaf76278b1525cf509a634cf530"
SOURCES = {
    "BambooShrine": "47034478c755db81dc3a0b5f07938cc74223736b2c9552405d3654fc29f492ad",
    "Sanctuary": "731a1f78a4d14b93d018a4b93d31f03394c8a9761487da3186b4fd1ee39775da",
}
ROOT = Path(__file__).resolve().parents[2]
TYPES = {5123: "<u2", 5125: "<u4", 5126: "<f4"}
SIZES = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def normalized(a):
    length = np.linalg.norm(a, axis=1)
    if not np.isfinite(length).all() or np.any(length < 1e-9):
        raise ValueError("Non-finite or degenerate vector")
    return a / length[:, None]


def tangents(p, n, uv, f):
    a, b, c = f.T
    e1, e2 = p[b] - p[a], p[c] - p[a]
    if np.min(np.linalg.norm(np.cross(e1, e2), axis=1)) < 1e-10:
        raise ValueError("Collapsed face")
    u, v = uv[b] - uv[a], uv[c] - uv[a]
    det = u[:, 0] * v[:, 1] - u[:, 1] * v[:, 0]
    inv = np.divide(1, det, out=np.zeros_like(det), where=np.abs(det) > 1e-10)[:, None]
    s = (e1 * v[:, 1, None] - e2 * u[:, 1, None]) * inv
    t = (e2 * u[:, 0, None] - e1 * v[:, 0, None]) * inv
    tan, bitan = np.zeros_like(n), np.zeros_like(n)
    for index in (a, b, c):
        np.add.at(tan, index, s)
        np.add.at(bitan, index, t)
    tan -= n * np.sum(n * tan, axis=1)[:, None]
    # Some inherited cylinder cap UVs are singular.
    bad = np.linalg.norm(tan, axis=1) < 1e-8
    axis = np.eye(3)[np.argmin(np.abs(n[bad]), axis=1)]
    tan[bad] = np.cross(axis, n[bad])
    tan = normalized(tan)
    hand = np.where(np.sum(np.cross(n, tan) * bitan, axis=1) < 0, -1, 1)
    return np.column_stack([tan, hand])


def combine(a, b):
    return (
        *[np.concatenate([x, y]) for x, y in zip(a[:3], b[:3])],
        np.concatenate([a[3], b[3] + len(a[0])]),
    )


class Stage:
    def __init__(self, raw):
        magic, version, size, js, kind = struct.unpack_from("<4sIII4s", raw)
        assert (magic, version, size, kind) == (b"glTF", 2, len(raw), b"JSON")
        self.doc = json.loads(raw[20 : 20 + js])
        self.buf = raw[28 + js :]
        self.primitives = {m["name"]: m["primitives"][0] for m in self.doc["meshes"]}
        self.mats = {m["name"]: m for m in self.doc["materials"]}
        self.changes = {}

    def payload(self, i):
        v = self.doc["bufferViews"][i]
        start = v.get("byteOffset", 0)
        return self.buf[start : start + v["byteLength"]]

    def read(self, i):
        a = self.doc["accessors"][i]
        return np.frombuffer(
            self.payload(a["bufferView"]),
            dtype=TYPES[a["componentType"]],
            offset=a.get("byteOffset", 0),
            count=a["count"] * SIZES[a["type"]],
        ).reshape(a["count"], -1)

    def mesh(self, name):
        prim = self.primitives[name]
        return (
            *(self.read(prim["attributes"][key]) for key in ("POSITION", "NORMAL", "TEXCOORD_0")),
            self.read(prim["indices"]).reshape(-1, 3),
        )

    def replace(self, name, surface):
        prim = self.primitives[name]
        p, n, uv = (np.asarray(a, float) for a in surface[:3])
        f = np.asarray(surface[3], int)
        assert len(p) == len(n) == len(uv) and 0 <= f.min() and f.max() < len(p) < 65535
        n = normalized(n)
        attrs = {"POSITION": p, "NORMAL": n, "TEXCOORD_0": uv, "TANGENT": tangents(p, n, uv, f)}
        for key, array in attrs.items():
            assert np.isfinite(array).all()
            self.changes[prim["attributes"][key]] = array.astype("<f4")
        self.changes[prim["indices"]] = f.astype("<u2").reshape(-1, 1)

    def export(self):
        # Each view in these two static glTFs holds one attribute or one embedded
        # image. Pack only reachable buffers so the superseded meshes cost no RAM.
        d = self.doc
        views, accessors, blob = [], [], bytearray()

        def put(data, target=None):
            blob.extend(b"\0" * (-len(blob) % 4))
            view = {"buffer": 0, "byteOffset": len(blob), "byteLength": len(data)}
            if target:
                view["target"] = target
            blob.extend(data)
            views.append(view)
            return len(views) - 1

        def write(i):
            a = dict(d["accessors"][i])
            arr = self.changes[i] if i in self.changes else self.read(i)
            a["bufferView"] = put(arr.tobytes(), 34963 if a["type"] == "SCALAR" else 34962)
            a.update(count=len(arr), byteOffset=0)
            if arr.dtype == np.dtype("<u2"):
                a["componentType"] = 5123
            for key, op in (("min", np.min), ("max", np.max)):
                if key in a:
                    a[key] = op(arr, axis=0).tolist()
            accessors.append(a)
            return len(accessors) - 1

        for img in d["images"]:
            img["bufferView"] = put(self.payload(img["bufferView"]))
        for prim in self.primitives.values():
            prim["attributes"] = {key: write(i) for key, i in prim["attributes"].items()}
            prim["indices"] = write(prim["indices"])
        d.update(accessors=accessors, bufferViews=views, buffers=[{"byteLength": len(blob)}])
        js = json.dumps(d, separators=(",", ":"), allow_nan=False).encode()
        js += b" " * (-len(js) % 4)
        blob.extend(b"\0" * (-len(blob) % 4))
        return (
            struct.pack("<4sIII4s", b"glTF", 2, 28 + len(js) + len(blob), len(js), b"JSON")
            + js
            + struct.pack("<I4s", len(blob), b"BIN\0")
            + blob
        )


def bamboo(s):
    gate_red, dark, stone, lamps = gate()
    stalks, leaves = grove()
    s.replace("BambooShrine_ToriiGate", gate_red.surface())
    s.replace("BambooShrine_DarkTrim", dark.surface())
    # The first 102 vertices / 60 triangles are the two old plinths.
    p, n, uv, f = s.mesh("BambooShrine_RuinsStone")
    assert f[:60].max() == 101 and f[60:].min() == 102
    p = p.copy()
    # Move just the two inner lanterns and their cores away from head level.
    for start, dx in ((102, -1.03), (353, 1.03)):
        p[start : start + 251, 0] += dx
    keep = p[102:], n[102:], uv[102:], f[60:] - 102
    s.replace("BambooShrine_RuinsStone", combine(keep, stone.surface()))
    glow = "BambooShrine_LanternGlow"
    p, n, uv, f = s.mesh(glow)
    p = p.copy()
    p[:24, 0] -= 1.03
    p[24:48, 0] += 1.03
    # Give every paper face a continuous unit square. Separate U bands let
    # the four fireboxes and both hanging lights share one material and draw.
    assert len(uv) == 96
    uv = uv.copy()
    for offset in range(0, 96, 4):
        face = uv[offset : offset + 4]
        span = np.ptp(face, axis=0)
        assert np.all(span > 0)
        face[:] = (face - face.min(axis=0)) / span
        axis = np.argmax(np.abs(n[offset]))
        face[:, 0] += (2, 4, 0)[axis]  # side panels, caps, front/back
    lp, ln, lu, lf = lamps.surface()
    lu[:, 0] += 6
    lu[:, 1] = (lp[:, 1].max() - lp[:, 1]) / np.ptp(lp[:, 1])
    s.replace(glow, combine((p, n, uv, f), (lp, ln, lu, lf)))
    s.replace("BambooShrine_BambooStalks", stalks.surface())
    s.replace("BambooShrine_Foliage", leaves.surface())
    lantern = s.mats["Mat_LanternGlow"]
    lantern["name"] = "Mat_ShrineLanternPaper"
    lantern["emissiveFactor"] = [1, 0.26, 0.048]
    lantern["pbrMetallicRoughness"]["baseColorFactor"] = [0.93, 0.29, 0.07, 1.0]
    s.mats["Mat_BambooLeaves"]["normalTexture"]["scale"] = 0.40
    s.mats["Mat_BambooLeaves"]["alphaCutoff"] = 0.385
    s.mats["Mat_ToriiVermilion"]["normalTexture"]["scale"] = 0.32
    s.mats["Mat_DarkLacquer"]["normalTexture"]["scale"] = 0.46


def sanctuary(s, source):
    for name, mesh in build_arch(source).items():
        s.replace(name, mesh)
    far = "Sanctuary_MidgroundCloister"
    p, n, uv, f = s.mesh(far)
    # Two 13-piece arch runs sit between the column and debris batches.
    keep = np.ones(len(p), bool)
    keep[3208:6328] = False
    assert not np.any(keep[f].any(1) != keep[f].all(1))
    fixed = (p[keep], n[keep], uv[keep], (keep.cumsum() - 1)[f[keep[f].all(1)]])
    s.replace(far, combine(fixed, cloister()))
    s.replace("Sanctuary_CrimsonFoliage", ivy().surface())
    vines = s.mats["Mat_CrimsonVines"]
    vines["normalTexture"]["scale"] = 0.43
    vines["alphaCutoff"] = 0.42
    vines["pbrMetallicRoughness"]["roughnessFactor"] = 0.89


def verify(before, after):
    old, new = Stage(before), Stage(after)
    for key in ("nodes", "scenes", "textures", "samplers", "extensionsUsed"):
        assert old.doc[key] == new.doc[key], key
    assert list(old.primitives) == list(new.primitives)
    for left, right in zip(old.doc["images"], new.doc["images"], strict=True):
        assert old.payload(left["bufferView"]) == new.payload(right["bufferView"])
    tris = 0
    for name, prim in new.primitives.items():
        assert prim["material"] == old.primitives[name]["material"]
        attrs = prim["attributes"]
        p, n = (new.read(attrs[k]) for k in ("POSITION", "NORMAL"))
        uv = new.read(attrs["TEXCOORD_0"]) if "TEXCOORD_0" in attrs else None
        f = new.read(prim["indices"]).reshape(-1, 3)
        t = new.read(prim["attributes"]["TANGENT"])
        assert len(p) == len(n) == len(t) and (uv is None or len(uv) == len(p))
        assert f.min() >= 0 and f.max() < len(p)
        assert np.all(np.isfinite(p)) and (uv is None or np.all(np.isfinite(uv)))
        assert np.max(np.abs(np.linalg.norm(n, axis=1) - 1)) < 0.002, name
        assert np.max(np.abs(np.linalg.norm(t[:, :3], axis=1) - 1)) < 0.002, name
        assert np.max(np.abs(np.sum(n * t[:, :3], axis=1))) < 0.003, name
        assert set(t[:, 3]) <= {-1, 1}
        if name.endswith(("Floor", "Flagstones", "SkyCyclorama", "MossyTerrain")):
            assert all(np.array_equal(a, b) for a, b in zip(old.mesh(name), new.mesh(name)))
        tris += len(f)
    print(f"{tris:,} triangles, {len(new.primitives)} draws before batching, {len(after):,} bytes")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("output", type=Path)
    ap.add_argument("--source", type=Path, help="Original GLBs, otherwise read from Git")
    args = ap.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name, digest in SOURCES.items():
            file = f"DuelStage_{name}.glb"
            raw = (
                (args.source / file).read_bytes()
                if args.source
                else subprocess.check_output(
                    ["git", "show", f"{BASE}:App/Resources/DuelCharacters/{file}"], cwd=ROOT
                )
            )
            if sha256(raw).hexdigest() != digest:
                raise ValueError(f"Unsupported source geometry in {file}")
            stage = Stage(raw)
            if name == "BambooShrine":
                bamboo(stage)
            else:
                source = Path(tmp) / file
                source.write_bytes(raw)
                sanctuary(stage, source)
            out = stage.export()
            print(name, end=" ")
            verify(raw, out)
            (args.output / file).write_bytes(out)


if __name__ == "__main__":
    main()
