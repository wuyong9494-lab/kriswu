import json
import struct
import tempfile
import unittest
from pathlib import Path

from scripts import build_duel_odr_pack as odr


def make_minimal_glb(vertex_count: int = 3) -> bytes:
    positions = b"".join(struct.pack("<fff", float(i), 0.0, 0.0) for i in range(vertex_count))
    indices = b"".join(struct.pack("<H", i) for i in range(vertex_count))
    while len(indices) % 4 != 0:
        indices += b"\x00"
    bin_chunk = positions + indices
    gltf = {
        "asset": {"version": "2.0"},
        "buffers": [{"byteLength": len(bin_chunk)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(positions)},
            {"buffer": 0, "byteOffset": len(positions), "byteLength": vertex_count * 2},
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": vertex_count, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5123, "count": vertex_count, "type": "SCALAR"},
        ],
        "meshes": [
            {"name": "TriMesh", "primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}
        ],
    }
    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "
    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_chunk)
    return (
        b"glTF"
        + struct.pack("<II", 2, total_len)
        + struct.pack("<I", len(json_bytes))
        + b"JSON"
        + json_bytes
        + struct.pack("<I", len(bin_chunk))
        + b"BIN\x00"
        + bin_chunk
    )


class TestBuildDuelODRPack(unittest.TestCase):
    def test_build_manifest_generates_verified_sha256_entries(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            glb = root / "DuelChar_wuYong.glb"
            cfg = root / "DuelChar_wuYong.json"
            glb.write_bytes(make_minimal_glb(6))
            cfg.write_text('{"hero":"wuYong"}\n', encoding="utf-8")

            manifest = odr.build_manifest(root, version="1.2.3", base_download_url="https://cdn.example.com/duel")
            self.assertEqual(manifest["schemaVersion"], 1)
            self.assertEqual(manifest["odrTag"], "duel-3d-heroes-pack")
            self.assertEqual(manifest["version"], "1.2.3")
            self.assertEqual(manifest["baseDownloadURL"], "https://cdn.example.com/duel")
            names = [e["filename"] for e in manifest["entries"]]
            self.assertEqual(names, ["DuelChar_wuYong.glb", "DuelChar_wuYong.json"])
            for entry in manifest["entries"]:
                self.assertEqual(len(entry["sha256"]), 64)
                self.assertEqual(entry["byteSize"], (root / entry["filename"]).stat().st_size)

    def test_audit_directory_inspects_glb_and_flags_budget_warnings(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "DuelChar_test.glb").write_bytes(make_minimal_glb(9))
            report = odr.audit_directory(root, max_tris_warn=2, max_mb_warn=10.0)
            self.assertEqual(report["fileCount"], 1)
            self.assertEqual(report["files"][0]["tris"], 3)
            self.assertEqual(len(report["warnings"]), 1)

    def test_filename_safety_rejects_traversal(self) -> None:
        self.assertFalse(odr.is_safe_filename("../evil.glb"))
        self.assertFalse(odr.is_safe_filename(".hidden"))
        self.assertFalse(odr.is_safe_filename("a/b.glb"))
        self.assertTrue(odr.is_safe_filename("DuelChar_xuXiao.glb"))


if __name__ == "__main__":
    unittest.main()
