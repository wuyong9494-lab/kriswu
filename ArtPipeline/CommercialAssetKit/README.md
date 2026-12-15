# BladeRift Phase 4 Commercial Asset Intake Kit

Automated intake pipeline for licensed Unity Asset Store / Fab packs dropped into the private repository `wuyong9494-lab/kriswu-duel-private-assets/CommercialPacks/`.

## Directory Layout

Place unpacked commercial packs inside `wuyong9494-lab/kriswu-duel-private-assets/CommercialPacks/` using these subfolders so `SF4CommercialAssetImporter.cs` applies optimal iOS Metal settings automatically:

- `CommercialPacks/Characters/` — Humanoid character FBX/GLB models + textures (Humanoid Avatar, `optimizeGameObjects=false` for bone-tracked hitboxes/spring-cloth, MikkTSpace tangents, ASTC 4x4 normals / ASTC 6x6 albedo+ORM at 2048px).
- `CommercialPacks/Animations/` — Retargeted Humanoid mocap combat FBX clips (Optimal compression + curve resampling).
- `CommercialPacks/Environments/` — Dojo / Shrine / Bridge URP environment packs (Built-in Standard materials auto-upgraded to URP Lit, ASTC 6x6 2048px).
- `CommercialPacks/VFX/` — Flipbooks, slash ribbons, particles (Clamp wrap, ASTC 4x4 1024px, mipmaps disabled).
- `CommercialPacks/Audio/` — Licensed foley / sword steel / taiko WAV/OGG banks.

## Local & CI Quality Gate

Run the automated binary quality gate locally (also runs automatically in `.github/workflows/bladerift-testflight.yml`):

```bash
python3 ArtPipeline/CommercialAssetKit/verify_commercial_asset_gate.py --self-test
python3 ArtPipeline/CommercialAssetKit/verify_commercial_asset_gate.py ../kriswu-duel-private-assets/CommercialPacks
```

Checks enforced:
1. Original IP naming purity (zero `sf4_`/`nekki`/`shadowfight`/`meshy_`/`tripo_` filenames, nodes, meshes, materials, or clips).
2. Real GLB binary inspection: triangle winding vs vertex normals, negative-scale / negative-determinant transforms, vertex `TANGENT` attributes for normal-mapped meshes, and BlendShape displacement >= 1mm.
3. FBX binary/ASCII header integrity.
4. PNG IHDR power-of-two dimensions & mobile ASTC size budgets.
