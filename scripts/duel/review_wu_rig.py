"""Open a cadence capture as an isolated 60 Hz Blender motion study.

blender -b --factory-startup --python-exit-code 1 -P scripts/duel/review_wu_rig.py -- CAPTURE OUT.blend
Uses the private game's GLB and the displayed joints in rig.csv. The fighter stays
at the origin. Opponents, effects, cloth simulation and camera shake are omitted.
"""
import argparse
import csv
from pathlib import Path
import sys

import bpy
import numpy as np
from mathutils import Matrix, Quaternion, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_wu_cuff import load

SCALE = 1.113
# The game's importer mirrors glTF X. Unity Y is Blender Z.
SWAP = Matrix(((1, 0, 0), (0, 0, 1), (0, 1, 0)))
MIRROR = Matrix.Diagonal((-1, 1, 1))
REST = SWAP @ MIRROR
COLORS = ((.58,.34,.20), (.10,.06,.04), (.78,.84,.91), (.53,.32,.15),
          (.66,.41,.18), (.34,.036,.027), (.12,.055,.042), (.28,.05,.03),
          (.12,.055,.052), (.64,.36,.09), (.075,.045,.028), (.23,.095,.034))


def tracks(file, requested):
    by_clip = {name: {} for name in requested}
    with file.open() as stream:
        for row in csv.DictReader(stream):
            if row["test"] not in by_clip or row["side"] != "1":
                continue
            key = int(row["t"])
            frame = by_clip[row["test"]].setdefault(key, {})
            rot = Quaternion([float(row["q"+a]) for a in "wxyz"]).normalized()
            transform = (SWAP @ rot.to_matrix() @ MIRROR).to_4x4()
            transform.translation = SWAP @ Vector([float(row[a]) for a in "xyz"])
            frame[row["bone"]] = transform
    frames = []
    for name, clip in by_clip.items():
        if not clip or sorted(clip) != list(range(len(clip))):
            raise ValueError(f"Incomplete rig track {name}")
        bpy.context.scene.timeline_markers.new(name, frame=len(frames)+1)
        frames.extend(clip[i] for i in range(len(clip)))
    return frames


def bind_pose(doc, array):
    # A skin's joint indices address its own table. Shared joints can be
    # collapsed only when their inverse bind transforms agree.
    bind = {}
    for skin in doc["skins"]:
        ibm = array(skin["inverseBindMatrices"]).reshape(-1, 4, 4)
        for node, m in zip(skin["joints"], ibm):
            name = doc["nodes"][node]["name"]
            rest = REST.to_4x4() @ Matrix(m.T.tolist()).inverted()
            rest.translation *= SCALE
            if name in bind and not np.allclose(rest, bind[name], atol=2e-5):
                raise ValueError(f"Incompatible bind frames for {name}")
            bind[name] = rest
    return bind


def animate(frames, bind):
    rig = bpy.data.armatures.new("WuYong")
    actor = bpy.data.objects.new("WuYong", rig)
    bpy.context.collection.objects.link(actor)
    bpy.context.view_layer.objects.active = actor
    bpy.ops.object.mode_set(mode="EDIT")
    # Each sample is an absolute bone transform, never reapply its parent.
    for name, rest in bind.items():
        b = rig.edit_bones.new(name)
        b.tail = (0,.05,0)
        b.matrix = rest
    bpy.ops.object.mode_set(mode="OBJECT")
    actor.hide_render = True
    rig.display_type = "STICK"
    actor.show_in_front = False
    action = bpy.data.actions.new("WuYong | display rig")
    actor.animation_data_create().action = action
    for bone in actor.pose.bones:
        local = bone.bone.matrix_local.inverted()
        data = []
        last = None
        for sample in frames:
            delta = local @ sample[bone.name]
            q = delta.to_quaternion()
            if last and q.dot(last) < 0:
                q.negate()
            last = q
            data.append((*delta.translation, *q))
        for i, values in enumerate(zip(*data)):
            path = bone.path_from_id("location" if i < 3 else "rotation_quaternion")
            curve = action.fcurves.new(path, index=i if i < 3 else i-3, action_group=bone.name)
            curve.keyframe_points.add(len(values))
            xy = np.column_stack((np.arange(1, len(values)+1), values))
            curve.keyframe_points.foreach_set("co", xy.ravel())
            curve.update()
    return actor


def geometry(doc, array, actor, bind):
    for node in doc["nodes"]:
        if "mesh" not in node:
            continue
        mesh = bpy.data.meshes.new(node["name"])
        part = bpy.data.objects.new(node["name"], mesh)
        bpy.context.collection.objects.link(part)
        index = node["mesh"]
        prim, = doc["meshes"][index]["primitives"]
        attrs = prim["attributes"]
        xyz = array(attrs["POSITION"]) * SCALE
        if "skin" in node:
            points = xyz @ np.array(REST).T
        elif node["name"] == "Wu_Headgear":
            points = xyz @ np.array(bind["head"].to_3x3()).T + np.array(bind["head"].translation)
        else:
            raise ValueError(node["name"])
        faces = array(prim["indices"]).reshape(-1, 3)
        mesh.from_pydata(points.tolist(), [], faces.tolist())
        mesh.update()
        mesh.polygons.foreach_set("use_smooth", np.ones(len(mesh.polygons), dtype=bool))
        mat = bpy.data.materials.new(node["name"])
        mat.diffuse_color = (*COLORS[index], 1.)
        mesh.materials.append(mat)
        if "skin" in node:
            ids = doc["skins"][node["skin"]]["joints"]
            groups = [part.vertex_groups.new(name=doc["nodes"][i]["name"]) for i in ids]
            joints = array(attrs["JOINTS_0"])
            weights = array(attrs["WEIGHTS_0"])
            for k, (joints_k, w) in enumerate(zip(joints.tolist(), weights.tolist())):
                for j, value in zip(joints_k, w):
                    if value:
                        groups[j].add([k], value, "ADD")
        else:
            part.vertex_groups.new(name="head").add(list(range(len(points))), 1., "REPLACE")
        part.modifiers.new("Display", "ARMATURE").object = actor


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("capture", type=Path)
    ap.add_argument("output", type=Path)
    ap.add_argument("--glb", type=Path, default=Path("App/Resources/DuelCharacters/DuelChar_wuYong.glb"))
    ap.add_argument("--clips", nargs="+", default=["block", "deflect", "last", "combo_60_0", "forward_60_0"])
    args = ap.parse_args(sys.argv[sys.argv.index("--")+1:])
    if not bpy.app.background:
        raise RuntimeError("Use a separate background Blender process")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    doc, array = load(args.glb)
    frames = tracks(args.capture / "rig.csv", args.clips)
    bind = bind_pose(doc, array)
    actor = animate(frames, bind)
    geometry(doc, array, actor, bind)
    scene.render.fps = 60
    scene.frame_end = len(frames)
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.render.resolution_x = 900
    scene.render.resolution_y = 580
    scene.world = bpy.data.worlds.new("Court")
    scene.world.color = (.016, .025, .036)
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.background_type = "WORLD"
    scene.display.shading.show_cavity = True
    bpy.ops.object.camera_add(location=(.55,-6,1.4), rotation=(1.5707963,0,0))
    scene.camera = bpy.context.object
    scene.camera.data.type = "ORTHO"
    scene.camera.data.ortho_scale = 5.2
    scene.camera.select_set(False)
    for area in bpy.context.screen.areas:
        if area.type == "VIEW_3D":
            view = area.spaces.active
            view.overlay.show_overlays = False
            view.shading.background_type = "WORLD"
            view.shading.color_type = "MATERIAL"
            view.shading.show_cavity = True
            area.spaces.active.region_3d.view_perspective = "CAMERA"
    # Start inside the posture finish. The marker names retain the test ID.
    marker = scene.timeline_markers.get("last")
    scene.frame_set(marker.frame + 12 if marker else 1)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(args.output.resolve()), compress=True)


if __name__ == "__main__":
    main()
