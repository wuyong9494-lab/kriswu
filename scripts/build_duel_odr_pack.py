#!/usr/bin/env python3
"""3D Asset Budget Auditor & SHA-256 On-Demand Resource (ODR) Manifest Builder.

Audits GLB/HDR/JSON files in `App/Resources/DuelCharacters` (and optionally `App/Arena3D`),
reports per-mesh vertex/triangle/animation/texture budgets, flags high-poly bloat, and generates
a verified SHA-256 `DuelOnDemandPackManifest` JSON compatible with ShiftCore's
`DuelOnDemandPackManifest` & `DuelOnDemandAssetPackStore`.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path
from typing import Any

DEFAULT_PACK_ID = "duel-3d-heroes-pack"
DEFAULT_MAX_TRIS_WARN = 50_000
DEFAULT_MAX_MB_WARN = 6.0


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def is_safe_filename(name: str) -> bool:
    if not name or len(name) > 180:
        return False
    if name.startswith(".") or ".." in name or "/" in name or "\\" in name or "\x00" in name:
        return False
    return all(ord(ch) >= 0x20 and ord(ch) != 0x7F for ch in name)


def inspect_glb(path: Path) -> dict[str, Any]:
    data = path.read_bytes()
    if len(data) < 20 or data[:4] != b"glTF":
        return {"validGLB": False, "byteSize": len(data)}
    jlen = struct.unpack_from("<I", data, 12)[0]
    g = json.loads(data[20 : 20 + jlen].decode("utf-8"))
    bvs = g.get("bufferViews", [])
    accs = g.get("accessors", [])
    img_bvs = {img["bufferView"] for img in g.get("images", []) if "bufferView" in img}
    anim_bvs: set[int] = set()
    for anim in g.get("animations", []):
        for sampler in anim.get("samplers", []):
            for key in ("input", "output"):
                acc_idx = sampler.get(key)
                if acc_idx is not None and "bufferView" in accs[acc_idx]:
                    anim_bvs.add(accs[acc_idx]["bufferView"])

    tex_bytes = sum(bvs[i]["byteLength"] for i in img_bvs)
    anim_bytes = sum(bvs[i]["byteLength"] for i in (anim_bvs - img_bvs))
    mesh_bytes = sum(
        bv["byteLength"] for idx, bv in enumerate(bvs) if idx not in img_bvs and idx not in anim_bvs
    )

    total_verts = 0
    total_tris = 0
    heavy_meshes: list[dict[str, Any]] = []
    for mi, mesh in enumerate(g.get("meshes", [])):
        m_verts = 0
        m_tris = 0
        for prim in mesh.get("primitives", []):
            pos_idx = prim.get("attributes", {}).get("POSITION")
            if pos_idx is None:
                continue
            vc = int(accs[pos_idx]["count"])
            ic = int(accs[prim["indices"]]["count"]) if "indices" in prim else vc
            m_verts += vc
            m_tris += ic // 3
        total_verts += m_verts
        total_tris += m_tris
        if m_tris > DEFAULT_MAX_TRIS_WARN:
            heavy_meshes.append({"index": mi, "name": mesh.get("name", f"mesh_{mi}"), "verts": m_verts, "tris": m_tris})

    return {
        "validGLB": True,
        "byteSize": len(data),
        "meshBytes": mesh_bytes,
        "animBytes": anim_bytes,
        "textureBytes": tex_bytes,
        "animations": len(g.get("animations", [])),
        "verts": total_verts,
        "tris": total_tris,
        "heavyMeshes": heavy_meshes,
    }


def build_manifest(
    source_dir: Path,
    *,
    version: str = "1.2.0",
    pack_id: str = DEFAULT_PACK_ID,
    odr_tag: str = DEFAULT_PACK_ID,
    base_download_url: str | None = None,
    allowed_exts: tuple[str, ...] = (".glb", ".hdr", ".json"),
) -> dict[str, Any]:
    if not source_dir.is_dir():
        raise FileNotFoundError(f"Asset directory not found: {source_dir}")
    entries: list[dict[str, Any]] = []
    for item in sorted(source_dir.iterdir(), key=lambda p: p.name):
        if not item.is_file():
            continue
        if item.name == "manifest.json":
            continue
        if item.suffix.lower() not in allowed_exts:
            continue
        if not is_safe_filename(item.name):
            raise ValueError(f"Unsafe asset filename: {item.name}")
        entries.append(
            {
                "filename": item.name,
                "sha256": sha256_file(item),
                "byteSize": item.stat().st_size,
            }
        )
    if not entries:
        raise ValueError(f"No packable assets found in {source_dir}")
    manifest: dict[str, Any] = {
        "schemaVersion": 1,
        "packID": pack_id,
        "odrTag": odr_tag,
        "version": version,
        "entries": entries,
    }
    if base_download_url:
        manifest["baseDownloadURL"] = base_download_url
    return manifest


def audit_directory(source_dir: Path, max_tris_warn: int = DEFAULT_MAX_TRIS_WARN, max_mb_warn: float = DEFAULT_MAX_MB_WARN) -> dict[str, Any]:
    files: list[dict[str, Any]] = []
    warnings: list[str] = []
    total_bytes = 0
    for item in sorted(source_dir.iterdir(), key=lambda p: p.name):
        if not item.is_file() or item.name.startswith("."):
            continue
        size = item.stat().st_size
        total_bytes += size
        rec: dict[str, Any] = {"filename": item.name, "byteSize": size}
        if item.suffix.lower() == ".glb":
            info = inspect_glb(item)
            rec.update(info)
            if info.get("tris", 0) > max_tris_warn:
                warnings.append(f"{item.name}: {info['tris']:,} tris exceeds {max_tris_warn:,} mobile budget")
            if size / 1e6 > max_mb_warn:
                warnings.append(f"{item.name}: {size / 1e6:.2f} MB exceeds {max_mb_warn:.1f} MB single-file budget")
        files.append(rec)
    return {
        "directory": str(source_dir),
        "fileCount": len(files),
        "totalBytes": total_bytes,
        "totalMB": round(total_bytes / 1e6, 2),
        "warnings": warnings,
        "files": files,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Audit 3D fighter assets and build SHA-256 ODR manifest.")
    parser.add_argument("directory", type=Path, help="Asset directory (e.g. App/Resources/DuelCharacters)")
    parser.add_argument("--version", default="1.2.0", help="Pack version string")
    parser.add_argument("--pack-id", default=DEFAULT_PACK_ID)
    parser.add_argument("--odr-tag", default=DEFAULT_PACK_ID)
    parser.add_argument("--base-url", default=None, help="Optional HTTPS base download URL")
    parser.add_argument("--write-manifest", type=Path, default=None, help="Output path for manifest.json")
    parser.add_argument("--audit-only", action="store_true", help="Print audit summary JSON")
    args = parser.parse_args(argv)

    report = audit_directory(args.directory)
    if args.write_manifest is not None:
        manifest = build_manifest(
            args.directory,
            version=args.version,
            pack_id=args.pack_id,
            odr_tag=args.odr_tag,
            base_download_url=args.base_url,
        )
        args.write_manifest.parent.mkdir(parents=True, exist_ok=True)
        args.write_manifest.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(f"Wrote {len(manifest['entries'])} entries ({sum(e['byteSize'] for e in manifest['entries'])/1e6:.2f} MB) -> {args.write_manifest}")
    if args.audit_only or args.write_manifest is None:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
