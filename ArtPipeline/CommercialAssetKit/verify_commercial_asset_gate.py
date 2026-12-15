#!/usr/bin/env python3
"""
BladeRift Commercial Asset Intake Quality Gate (Phase 4 Ready).

Audits licensed Unity Asset Store / Fab packs staged under:
  - <private-assets-repo>/CommercialPacks/
  - UnityDuelArena/Assets/CommercialPacks/

Performs real binary & geometric inspection (zero fake checks, pure Python stdlib):
  1. IP & naming purity: rejects legacy / third-party prefixes (`sf4_`, `nekki`,
     `shadowfight`, `meshy_`, `tripo_`, etc.) on filenames, directories, GLB nodes,
     meshes, materials, and animation clips.
  2. Real GLB 2.0 binary audit:
     - Validates GLB magic/version and JSON/BIN chunks.
     - Detects negative-scale / negative-determinant node transforms.
     - Reads actual triangle indices, vertex positions, and vertex normals from the
       BIN buffer to detect inside-out / inverted triangle winding (>45% flipped).
     - Enforces vertex `TANGENT` attributes on normal-mapped `TRIANGLES` primitives.
     - Verifies morph targets / BlendShapes have genuine vertex displacement >= 1mm.
     - Checks mobile 120Hz iOS Metal triangle & joint budgets.
  3. FBX header validation (binary & ASCII) + non-empty check.
  4. PNG IHDR binary audit: verifies valid PNG signature, power-of-two dimensions,
     and iOS Metal ASTC 4x4/6x6 size budgets.

Run `--self-test` to verify all positive & negative gates against synthetic fixtures.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import struct
import sys
import tempfile
import zlib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

FORBIDDEN_TOKENS = (
    "sf4_",
    "nekki",
    "shadowfight",
    "shadow_fight",
    "meshy_",
    "tripo_",
    "mixamo_stolen",
)

HERO_MAX_TRIANGLES = 65_000
HERO_MAX_JOINTS = 128
MAX_MOBILE_TEXTURE_DIM = 2048
MAX_ENV_TEXTURE_DIM = 4096
MIN_BLENDSHAPE_DELTA_M = 0.001  # 1mm real vertex displacement

COMPONENT_STRUCT_MAP: Dict[int, Tuple[str, int]] = {
    5120: ("b", 1),  # BYTE
    5121: ("B", 1),  # UNSIGNED_BYTE
    5122: ("h", 2),  # SHORT
    5123: ("H", 2),  # UNSIGNED_SHORT
    5125: ("I", 4),  # UNSIGNED_INT
    5126: ("f", 4),  # FLOAT
}

TYPE_COMP_COUNT: Dict[str, int] = {
    "SCALAR": 1,
    "VEC2": 2,
    "VEC3": 3,
    "VEC4": 4,
    "MAT2": 4,
    "MAT3": 9,
    "MAT4": 16,
}


@dataclass
class AssetAuditReport:
    scanned_files: int = 0
    errors: List[str] = field(default_factory=list)
    warnings: List[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return len(self.errors) == 0


def _contains_forbidden_token(text: str) -> Optional[str]:
    lowered = text.lower()
    for token in FORBIDDEN_TOKENS:
        if token in lowered:
            return token
    return None


def _is_power_of_two(n: int) -> bool:
    return n > 0 and (n & (n - 1)) == 0


def _mat3_det_from_mat4_col_major(m: Sequence[float]) -> float:
    # glTF matrices are column-major: m[col*4 + row]
    a, d, g = m[0], m[4], m[8]
    b, e, h = m[1], m[5], m[9]
    c, f, i = m[2], m[6], m[10]
    return a * (e * i - f * h) - d * (b * i - c * h) + g * (b * f - c * e)


def _read_accessor_values(
    gltf: dict, bin_chunk: bytes, accessor_index: int
) -> List[Tuple[float, ...]]:
    accessors = gltf.get("accessors") or []
    buffer_views = gltf.get("bufferViews") or []
    if accessor_index < 0 or accessor_index >= len(accessors):
        return []
    acc = accessors[accessor_index]
    bv_index = acc.get("bufferView")
    if bv_index is None or bv_index < 0 or bv_index >= len(buffer_views):
        return []
    bv = buffer_views[bv_index]
    comp_type = acc.get("componentType")
    acc_type = acc.get("type")
    count = int(acc.get("count", 0))
    if comp_type not in COMPONENT_STRUCT_MAP or acc_type not in TYPE_COMP_COUNT:
        return []

    fmt_char, comp_size = COMPONENT_STRUCT_MAP[comp_type]
    num_comps = TYPE_COMP_COUNT[acc_type]
    elem_size = comp_size * num_comps
    stride = int(bv.get("byteStride") or elem_size)
    base_offset = int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
    elem_fmt = f"<{num_comps}{fmt_char}"

    out: List[Tuple[float, ...]] = []
    chunk_len = len(bin_chunk)
    for idx in range(count):
        pos = base_offset + idx * stride
        if pos + elem_size > chunk_len:
            break
        out.append(struct.unpack_from(elem_fmt, bin_chunk, pos))
    return out


def audit_glb(path: Path, report: AssetAuditReport) -> None:
    rel = path.name
    raw = path.read_bytes()
    if len(raw) < 20:
        report.errors.append(f"{rel}: GLB file truncated (<20 bytes)")
        return

    magic, version, total_len = struct.unpack_from("<4sII", raw, 0)
    if magic != b"glTF" or version != 2:
        report.errors.append(f"{rel}: invalid GLB header (magic={magic!r}, version={version})")
        return
    if total_len > len(raw):
        report.errors.append(f"{rel}: declared GLB length {total_len} exceeds file size {len(raw)}")
        return

    offset = 12
    json_bytes = b""
    bin_bytes = b""
    while offset + 8 <= len(raw):
        chunk_len, chunk_type = struct.unpack_from("<II", raw, offset)
        offset += 8
        chunk_data = raw[offset : offset + chunk_len]
        offset += chunk_len
        if chunk_type == 0x4E4F534A:  # JSON
            json_bytes = chunk_data
        elif chunk_type == 0x004E4942:  # BIN
            bin_bytes = chunk_data

    if not json_bytes:
        report.errors.append(f"{rel}: missing JSON chunk")
        return

    try:
        gltf = json.loads(json_bytes.decode("utf-8"))
    except Exception as exc:
        report.errors.append(f"{rel}: invalid JSON chunk ({exc})")
        return

    # 1. Check IP naming purity inside GLB structures
    for section in ("nodes", "meshes", "materials", "animations", "skins"):
        for idx, item in enumerate(gltf.get(section) or []):
            name = str(item.get("name") or "")
            tok = _contains_forbidden_token(name)
            if tok:
                report.errors.append(
                    f"{rel}: forbidden IP token '{tok}' in {section}[{idx}].name='{name}'"
                )

    # 2. Check negative-scale / negative-determinant transforms on nodes
    for idx, node in enumerate(gltf.get("nodes") or []):
        n_name = node.get("name") or f"node_{idx}"
        scale = node.get("scale")
        if scale and len(scale) == 3:
            prod = float(scale[0]) * float(scale[1]) * float(scale[2])
            if prod < 0.0:
                report.errors.append(
                    f"{rel}: node '{n_name}' has negative scale product {prod:.3f} (causes inverted culling on Metal)"
                )
        matrix = node.get("matrix")
        if matrix and len(matrix) == 16:
            det = _mat3_det_from_mat4_col_major(matrix)
            if det < 0.0:
                report.errors.append(
                    f"{rel}: node '{n_name}' has negative 3x3 determinant {det:.3f} (inside-out transform)"
                )

    # 3. Skin joint budget
    for idx, skin in enumerate(gltf.get("skins") or []):
        joint_count = len(skin.get("joints") or [])
        if joint_count > HERO_MAX_JOINTS:
            report.warnings.append(
                f"{rel}: skin[{idx}] has {joint_count} joints (> {HERO_MAX_JOINTS} recommended mobile budget)"
            )

    materials = gltf.get("materials") or []
    total_triangles = 0

    # 4. Inspect mesh primitives: winding vs normals, TANGENT presence, BlendShape deltas
    for m_idx, mesh in enumerate(gltf.get("meshes") or []):
        m_name = mesh.get("name") or f"mesh_{m_idx}"
        for p_idx, prim in enumerate(mesh.get("primitives") or []):
            mode = prim.get("mode", 4)  # 4 == TRIANGLES
            if mode != 4:
                continue
            attrs = prim.get("attributes") or {}
            mat_idx = prim.get("material")
            uses_normal_map = (
                mat_idx is not None
                and 0 <= mat_idx < len(materials)
                and materials[mat_idx].get("normalTexture") is not None
            )
            if uses_normal_map and "TANGENT" not in attrs:
                report.errors.append(
                    f"{rel}: mesh '{m_name}' prim[{p_idx}] uses normalTexture without vertex TANGENT attribute"
                )

            pos_acc = attrs.get("POSITION")
            nrm_acc = attrs.get("NORMAL")
            idx_acc = prim.get("indices")
            positions = _read_accessor_values(gltf, bin_bytes, pos_acc) if pos_acc is not None else []
            normals = _read_accessor_values(gltf, bin_bytes, nrm_acc) if nrm_acc is not None else []

            if idx_acc is not None:
                raw_indices = _read_accessor_values(gltf, bin_bytes, idx_acc)
                tri_indices = [int(v[0]) for v in raw_indices]
            else:
                tri_indices = list(range(len(positions)))

            tri_count = len(tri_indices) // 3
            total_triangles += tri_count

            if tri_count > 0 and positions and len(normals) == len(positions):
                sample_step = max(1, tri_count // 1500)
                checked = 0
                inverted = 0
                for t in range(0, tri_count, sample_step):
                    i0, i1, i2 = tri_indices[t * 3], tri_indices[t * 3 + 1], tri_indices[t * 3 + 2]
                    if max(i0, i1, i2) >= len(positions):
                        continue
                    p0, p1, p2 = positions[i0], positions[i1], positions[i2]
                    e1 = (p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2])
                    e2 = (p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2])
                    fn = (
                        e1[1] * e2[2] - e1[2] * e2[1],
                        e1[2] * e2[0] - e1[0] * e2[2],
                        e1[0] * e2[1] - e1[1] * e2[0],
                    )
                    fn_len = math.sqrt(fn[0] * fn[0] + fn[1] * fn[1] + fn[2] * fn[2])
                    if fn_len < 1e-10:
                        continue
                    n0, n1, n2 = normals[i0], normals[i1], normals[i2]
                    an = (n0[0] + n1[0] + n2[0], n0[1] + n1[1] + n2[1], n0[2] + n1[2] + n2[2])
                    dot = fn[0] * an[0] + fn[1] * an[1] + fn[2] * an[2]
                    checked += 1
                    if dot < 0.0:
                        inverted += 1

                if checked > 0 and (inverted / checked) > 0.45:
                    pct = 100.0 * inverted / checked
                    report.errors.append(
                        f"{rel}: mesh '{m_name}' prim[{p_idx}] has inverted triangle winding ({pct:.1f}% triangles oppose vertex normals)"
                    )

            # Verify BlendShape / morph target real vertex displacement (>= 1mm)
            for t_idx, target in enumerate(prim.get("targets") or []):
                delta_acc = target.get("POSITION")
                if delta_acc is None:
                    continue
                deltas = _read_accessor_values(gltf, bin_bytes, delta_acc)
                max_mag = 0.0
                for d in deltas:
                    mag = math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2])
                    if mag > max_mag:
                        max_mag = mag
                if max_mag < MIN_BLENDSHAPE_DELTA_M:
                    report.errors.append(
                        f"{rel}: mesh '{m_name}' prim[{p_idx}] morph target[{t_idx}] max vertex delta is {max_mag*1000:.3f}mm (< 1.0mm — empty/fake BlendShape)"
                    )

    if total_triangles > HERO_MAX_TRIANGLES:
        report.warnings.append(
            f"{rel}: total triangle count {total_triangles:,} exceeds mobile 120Hz hero budget ({HERO_MAX_TRIANGLES:,})"
        )


def audit_fbx(path: Path, report: AssetAuditReport) -> None:
    rel = path.name
    raw = path.read_bytes()
    if len(raw) < 32:
        report.errors.append(f"{rel}: FBX file truncated (<32 bytes)")
        return
    is_binary = raw.startswith(b"Kaydara FBX Binary  \x00")
    is_ascii = b"; FBX" in raw[:256] or b"FBXHeaderExtension" in raw[:1024]
    if not (is_binary or is_ascii):
        report.errors.append(f"{rel}: unrecognized FBX signature (corrupt or non-FBX payload)")


def audit_png(path: Path, report: AssetAuditReport) -> None:
    rel = path.name
    raw = path.read_bytes()
    if len(raw) < 29 or raw[:8] != b"\x89PNG\r\n\x1a\n" or raw[12:16] != b"IHDR":
        report.errors.append(f"{rel}: invalid PNG header / missing IHDR")
        return
    width, height, bit_depth, color_type = struct.unpack_from(">IIBB", raw, 16)
    if width <= 0 or height <= 0:
        report.errors.append(f"{rel}: zero PNG dimensions ({width}x{height})")
        return
    if not (_is_power_of_two(width) and _is_power_of_two(height)):
        report.errors.append(
            f"{rel}: non-power-of-two texture {width}x{height} (breaks iOS Metal ASTC mipmap pyramid)"
        )
    if bit_depth not in (8, 16):
        report.warnings.append(
            f"{rel}: unusual PNG bit depth {bit_depth} (color_type={color_type}); recommend 8-bit/16-bit for ASTC"
        )
    is_env = any(k in str(path).lower() for k in ("sky", "env", "hdri", "stage", "terrain"))
    max_dim = MAX_ENV_TEXTURE_DIM if is_env else MAX_MOBILE_TEXTURE_DIM
    if width > max_dim or height > max_dim:
        report.warnings.append(
            f"{rel}: texture {width}x{height} exceeds recommended {max_dim}px mobile budget (will be downscaled by SF4CommercialAssetImporter)"
        )


def scan_directory(root: Path) -> AssetAuditReport:
    report = AssetAuditReport()
    if not root.exists():
        report.errors.append(f"Directory does not exist: {root}")
        return report

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        filenames.sort()
        rel_dir = Path(dirpath).relative_to(root)
        for part in rel_dir.parts:
            tok = _contains_forbidden_token(part)
            if tok:
                report.errors.append(f"{rel_dir}: forbidden IP token '{tok}' in directory name")

        for fname in filenames:
            if fname.startswith(".") or fname.endswith(".meta"):
                continue
            fpath = Path(dirpath) / fname
            ext = fpath.suffix.lower()
            if ext not in (".glb", ".fbx", ".png"):
                continue
            report.scanned_files += 1
            tok = _contains_forbidden_token(fname)
            if tok:
                report.errors.append(f"{fpath.relative_to(root)}: forbidden IP token '{tok}' in filename")

            if ext == ".glb":
                audit_glb(fpath, report)
            elif ext == ".fbx":
                audit_fbx(fpath, report)
            elif ext == ".png":
                audit_png(fpath, report)

    return report


# ── Synthetic Self-Test Fixture Builders ──────────────────────────────────────

def _build_synthetic_glb(
    *,
    mesh_name: str = "mofeng_katana_mesh",
    invert_winding: bool = False,
    negative_scale: bool = False,
    include_tangent: bool = True,
    use_normal_map: bool = True,
    morph_delta_m: Optional[float] = 0.005,
) -> bytes:
    positions = [
        (0.0, 0.0, 0.0),
        (1.0, 0.0, 0.0),
        (0.0, 1.0, 0.0),
    ]
    normals = [(0.0, 0.0, 1.0)] * 3
    tangents = [(1.0, 0.0, 0.0, 1.0)] * 3
    indices = [0, 2, 1] if invert_winding else [0, 1, 2]

    bin_parts: List[bytes] = []
    buffer_views: List[dict] = []
    accessors: List[dict] = []

    def add_buf(data: bytes, comp_type: int, acc_type: str, count: int) -> int:
        offset = sum(len(p) for p in bin_parts)
        pad = (4 - (len(data) % 4)) % 4
        bin_parts.append(data + b"\x00" * pad)
        bv_idx = len(buffer_views)
        buffer_views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(data)})
        acc_idx = len(accessors)
        accessors.append(
            {
                "bufferView": bv_idx,
                "componentType": comp_type,
                "count": count,
                "type": acc_type,
            }
        )
        return acc_idx

    pos_bytes = b"".join(struct.pack("<3f", *p) for p in positions)
    nrm_bytes = b"".join(struct.pack("<3f", *n) for n in normals)
    idx_bytes = struct.pack("<3H", *indices)

    pos_acc = add_buf(pos_bytes, 5126, "VEC3", 3)
    nrm_acc = add_buf(nrm_bytes, 5126, "VEC3", 3)
    idx_acc = add_buf(idx_bytes, 5123, "SCALAR", 3)

    attrs: Dict[str, int] = {"POSITION": pos_acc, "NORMAL": nrm_acc}
    if include_tangent:
        tan_bytes = b"".join(struct.pack("<4f", *t) for t in tangents)
        attrs["TANGENT"] = add_buf(tan_bytes, 5126, "VEC4", 3)

    prim: dict = {"attributes": attrs, "indices": idx_acc, "mode": 4, "material": 0}
    if morph_delta_m is not None:
        delta_bytes = b"".join(
            struct.pack("<3f", 0.0, morph_delta_m if i == 2 else 0.0, 0.0) for i in range(3)
        )
        prim["targets"] = [{"POSITION": add_buf(delta_bytes, 5126, "VEC3", 3)}]

    bin_chunk = b"".join(bin_parts)
    mat: dict = {"name": "mofeng_steel_mat"}
    if use_normal_map:
        mat["normalTexture"] = {"index": 0}

    node: dict = {"name": "mofeng_root", "mesh": 0}
    if negative_scale:
        node["scale"] = [-1.0, 1.0, 1.0]

    gltf = {
        "asset": {"version": "2.0"},
        "buffers": [{"byteLength": len(bin_chunk)}],
        "bufferViews": buffer_views,
        "accessors": accessors,
        "materials": [mat],
        "meshes": [{"name": mesh_name, "primitives": [prim]}],
        "nodes": [node],
    }
    json_chunk = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    json_pad = (4 - (len(json_chunk) % 4)) % 4
    json_chunk += b" " * json_pad
    bin_pad = (4 - (len(bin_chunk) % 4)) % 4
    bin_chunk += b"\x00" * bin_pad

    total_len = 12 + 8 + len(json_chunk) + 8 + len(bin_chunk)
    header = struct.pack("<4sII", b"glTF", 2, total_len)
    j_hdr = struct.pack("<II", len(json_chunk), 0x4E4F534A)
    b_hdr = struct.pack("<II", len(bin_chunk), 0x004E4942)
    return header + j_hdr + json_chunk + b_hdr + bin_chunk


def _build_synthetic_png(width: int, height: int) -> bytes:
    ihdr_payload = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    ihdr_crc = zlib.crc32(b"IHDR" + ihdr_payload) & 0xFFFFFFFF
    ihdr = struct.pack(">I", len(ihdr_payload)) + b"IHDR" + ihdr_payload + struct.pack(">I", ihdr_crc)
    iend_crc = zlib.crc32(b"IEND") & 0xFFFFFFFF
    iend = struct.pack(">I", 0) + b"IEND" + struct.pack(">I", iend_crc)
    return b"\x89PNG\r\n\x1a\n" + ihdr + iend


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="bladerift_gate_selftest_") as tmp:
        root = Path(tmp)

        # Case 1: Clean commercial hero GLB + POT PNG -> MUST PASS
        clean_dir = root / "clean_pack"
        clean_dir.mkdir()
        (clean_dir / "mofeng_commercial_v1.glb").write_bytes(_build_synthetic_glb())
        (clean_dir / "mofeng_albedo_1024.png").write_bytes(_build_synthetic_png(1024, 1024))
        (clean_dir / "chixiao_anim.fbx").write_bytes(b"Kaydara FBX Binary  \x00\x1a\x00" + b"\x00" * 32)
        r_clean = scan_directory(clean_dir)
        assert r_clean.ok and r_clean.scanned_files == 3, f"Clean pack should pass, got: {r_clean.errors}"

        # Case 2: Inverted winding + negative scale -> MUST FAIL with both errors
        inv_dir = root / "inverted_pack"
        inv_dir.mkdir()
        (inv_dir / "xuanyuan_bad_winding.glb").write_bytes(
            _build_synthetic_glb(invert_winding=True, negative_scale=True)
        )
        r_inv = scan_directory(inv_dir)
        assert not r_inv.ok, "Inverted winding pack must fail"
        assert any("inverted triangle winding" in e for e in r_inv.errors), r_inv.errors
        assert any("negative scale" in e for e in r_inv.errors), r_inv.errors

        # Case 3: Fake sub-mm BlendShape + missing TANGENT with normal map -> MUST FAIL
        fake_dir = root / "fake_bs_pack"
        fake_dir.mkdir()
        (fake_dir / "youming_fake_bs.glb").write_bytes(
            _build_synthetic_glb(include_tangent=False, use_normal_map=True, morph_delta_m=0.0001)
        )
        r_fake = scan_directory(fake_dir)
        assert not r_fake.ok, "Fake BlendShape + missing TANGENT pack must fail"
        assert any("TANGENT" in e for e in r_fake.errors), r_fake.errors
        assert any("BlendShape" in e for e in r_fake.errors), r_fake.errors

        # Case 4: Forbidden prefix & non-POT texture -> MUST FAIL
        bad_ip_dir = root / "bad_ip_pack"
        bad_ip_dir.mkdir()
        (bad_ip_dir / "nekki_legacy_hero.glb").write_bytes(_build_synthetic_glb(mesh_name="sf4_body"))
        (bad_ip_dir / "bad_tex.png").write_bytes(_build_synthetic_png(777, 513))
        r_bad = scan_directory(bad_ip_dir)
        assert not r_bad.ok, "Forbidden IP + non-POT PNG must fail"
        assert any("forbidden IP token 'nekki'" in e for e in r_bad.errors), r_bad.errors
        assert any("forbidden IP token 'sf4_'" in e for e in r_bad.errors), r_bad.errors
        assert any("non-power-of-two" in e for e in r_bad.errors), r_bad.errors

    print("verify_commercial_asset_gate self-test PASSED (4/4 test suites verified)")
    return 0


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="BladeRift Commercial Asset Intake Quality Gate")
    parser.add_argument("target_dir", nargs="?", help="Directory containing commercial packs to audit")
    parser.add_argument("--self-test", action="store_true", help="Run built-in synthetic fixture self-tests")
    args = parser.parse_args(argv)

    if args.self_test:
        return run_self_test()

    if not args.target_dir:
        parser.error("Provide target_dir or --self-test")

    report = scan_directory(Path(args.target_dir))
    print(f"Scanned {report.scanned_files} commercial asset files in {args.target_dir}")
    for w in report.warnings:
        print(f"[WARN] {w}")
    for e in report.errors:
        print(f"[ERROR] {e}", file=sys.stderr)

    if report.ok:
        print("Commercial Asset Intake Gate: PASS")
        return 0
    print(f"Commercial Asset Intake Gate: FAIL ({len(report.errors)} errors)", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
