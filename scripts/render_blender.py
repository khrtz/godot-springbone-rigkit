"""Renders the recorded demo run in Blender, without and with leg colliders side by side.

    blender -b --python scripts/render_blender.py -- --without out/render/without.json \
        --with out/render/with.json --out out/render/frames [--still T] [--from T0 --to T1 --step N]
        [--width 800 --height 400 --samples 32]

The JSON files come from tools/measure.gd --record (figure frame: x right, y up, z forward). Legs are
cylinders with round ends, skirt joints small spheres (red when inside a leg), chains thin tubes, the
skirt a thin translucent surface through the joints. Writes one PNG per frame (or one still).
Runs in the background (-b): no window. Cycles, GPU when one is available, else CPU.
"""
import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None, cast=str):
    if name in argv:
        return cast(argv[argv.index(name) + 1])
    return default


WITHOUT = json.loads(Path(arg("--without")).read_text())["frames"]
WITH = json.loads(Path(arg("--with")).read_text())["frames"]
OUT = Path(arg("--out", "out/render/frames")).resolve()
STILL = arg("--still", None, float)
T0 = arg("--from", 0.0, float)
T1 = arg("--to", 1e9, float)
STEP = arg("--step", 1, int)
W = arg("--width", 800, int)
H = arg("--height", 400, int)
SAMPLES = arg("--samples", 32, int)
ENGINE = arg("--engine", "cycles")   # cycles | eevee

AZIMUTH = math.radians(52.0)      # camera angle from the figures' front
SPACING = 1.25                    # distance between the two figures (m)
TORSO_LEN = 0.30                  # the torso is context only: drawn this long from the spine root
JOINT_R = 0.013
JOINT_R_IN = 0.027
TUBE_R = 0.0045


def g2b(p):
    """Godot (x, y up, z forward) -> Blender (x, y back, z up); the figure faces -Y."""
    return Vector((p[0], -p[2], p[1]))


def material(name, rgb, rough=0.5, alpha=1.0, metallic=0.0, sheen=0.0, spec=0.5, emit=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*rgb, 1.0)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metallic
    if sheen > 0 and "Sheen Weight" in b.inputs:
        b.inputs["Sheen Weight"].default_value = sheen
    if "Specular IOR Level" in b.inputs:
        b.inputs["Specular IOR Level"].default_value = spec
    if emit > 0:
        b.inputs["Emission Color"].default_value = (*rgb, 1.0)
        b.inputs["Emission Strength"].default_value = emit
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
        if hasattr(m, "surface_render_method"):
            m.surface_render_method = "BLENDED"
    return m


def srgb(h):
    h = h.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def setup_render(scene):
    scene.render.use_persistent_data = True
    if ENGINE == "eevee":
        scene.render.engine = "BLENDER_EEVEE"
        scene.eevee.taa_render_samples = SAMPLES
        if hasattr(scene.eevee, "use_shadows"):
            scene.eevee.use_shadows = True
        if hasattr(scene.eevee, "use_raytracing"):
            scene.eevee.use_raytracing = True
        _common(scene)
        print("render engine: eevee")
        return
    scene.render.engine = "CYCLES"
    prefs = bpy.context.preferences.addons["cycles"].preferences
    device = "CPU"
    for kind in ("OPTIX", "CUDA", "HIP", "ONEAPI", "METAL"):
        try:
            prefs.compute_device_type = kind
            prefs.get_devices()
            if any(d.type == kind for d in prefs.devices):
                for d in prefs.devices:
                    d.use = d.type == kind
                device = "GPU"
                break
        except TypeError:
            continue
    scene.cycles.device = device
    scene.cycles.samples = SAMPLES
    scene.cycles.use_denoising = True
    _common(scene)
    print("render device:", device)


def _common(scene):
    scene.render.resolution_x = W
    scene.render.resolution_y = H
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    scene.view_settings.exposure = 0.5
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Base Contrast" if "AgX - Base Contrast" in [
        i.identifier for i in scene.view_settings.bl_rna.properties["look"].enum_items] else "None"


def setup_world(scene):
    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.82, 0.84, 0.87, 1.0)
    bg.inputs["Strength"].default_value = 0.55
    bpy.ops.mesh.primitive_plane_add(size=60, location=(0, 0, 0))
    floor = bpy.context.object
    floor.data.materials.append(material("floor", srgb("#e9eaec"), rough=0.55))
    bpy.ops.object.light_add(type="SUN", location=(0, 0, 5))
    sun = bpy.context.object
    sun.data.energy = 3.2
    sun.data.angle = math.radians(6)
    sun.rotation_euler = (math.radians(45), 0, math.radians(-105))   # from the camera's side, front left
    bpy.ops.object.light_add(type="AREA", location=(-2.5, -3.0, 2.6))
    fill = bpy.context.object
    fill.data.energy = 180
    fill.data.size = 3.0
    d = Vector((0, 0, 0.6)) - fill.location
    fill.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def setup_camera(scene):
    target = Vector((0.0, 0.0, 0.72))
    dist = 4.9
    cam_dir = Vector((-math.sin(AZIMUTH), -math.cos(AZIMUTH), 0.0))
    loc = target + cam_dir * dist + Vector((0, 0, 1.25))
    bpy.ops.object.camera_add(location=loc)
    cam = bpy.context.object
    cam.rotation_euler = (target - loc).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 50
    scene.camera = cam
    right = Vector((math.cos(AZIMUTH), -math.sin(AZIMUTH), 0.0))
    return right


class Figure:
    def __init__(self, name, offset, frame0, mats):
        self.offset = offset
        self.mats = mats
        coll = bpy.data.collections.new(name)
        bpy.context.scene.collection.children.link(coll)
        self.coll = coll
        self.legs = []
        for i, leg in enumerate(frame0["legs"]):
            self.legs.append(self._capsule(f"{name}_leg{i}", leg["r"], mats["leg"]))
        body = frame0["body"]
        self.spine = self._capsule(f"{name}_spine", body["spine_r"], mats["body"])
        self.chains = frame0["chains"]
        nc, nr = len(self.chains), len(self.chains[0])
        self.nc, self.nr = nc, nr
        self.joints = []
        for c in range(nc):
            row = []
            for r in range(1, nr):
                bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=8, radius=1.0)
                o = bpy.context.object
                o.name = f"{name}_j{c}_{r}"
                bpy.ops.object.shade_smooth()
                self._move(o)
                row.append(o)
            self.joints.append(row)
        self.tubes = []
        for c in range(nc):
            cu = bpy.data.curves.new(f"{name}_tube{c}", "CURVE")
            cu.dimensions = "3D"
            cu.bevel_depth = TUBE_R
            cu.bevel_resolution = 3
            sp = cu.splines.new("POLY")
            sp.points.add(nr - 1)
            o = bpy.data.objects.new(f"{name}_tube{c}", cu)
            o.data.materials.append(mats["joint"])
            coll.objects.link(o)
            self.tubes.append(o)
        # the skirt surface: one ring of vertices per joint row, closed around
        verts = [(0, 0, 0)] * (nc * nr)
        faces = []
        for r in range(nr - 1):
            for c in range(nc):
                c1 = (c + 1) % nc
                faces.append((r * nc + c, r * nc + c1, (r + 1) * nc + c1, (r + 1) * nc + c))
        me = bpy.data.meshes.new(f"{name}_skirt")
        me.from_pydata(verts, [], faces)
        me.update()
        so = bpy.data.objects.new(f"{name}_skirt", me)
        coll.objects.link(so)
        so.data.materials.append(mats["cloth"])
        for p in me.polygons:
            p.use_smooth = True
        sub = so.modifiers.new("subd", "SUBSURF")
        sub.levels = sub.render_levels = 2
        sol = so.modifiers.new("solid", "SOLIDIFY")
        sol.thickness = 0.003
        self.skirt = so

    def _move(self, o):
        for c in o.users_collection:
            c.objects.unlink(o)
        self.coll.objects.link(o)

    def _capsule(self, name, r, mat):
        parts = []
        bpy.ops.mesh.primitive_cylinder_add(vertices=48, radius=r, depth=1.0, end_fill_type="NOTHING")  # the end spheres close it
        cyl = bpy.context.object
        cyl.name = name + "_cyl"
        bpy.ops.object.shade_smooth()
        for k in range(2):
            bpy.ops.mesh.primitive_uv_sphere_add(segments=48, ring_count=24, radius=r)
            s = bpy.context.object
            s.name = f"{name}_end{k}"
            bpy.ops.object.shade_smooth()
            parts.append(s)
        for o in [cyl] + parts:
            o.data.materials.append(mat)
            self._move(o)
        return (cyl, parts[0], parts[1])

    def _place_capsule(self, cap, a, b):
        cyl, e0, e1 = cap
        a, b = g2b(a) + self.offset, g2b(b) + self.offset
        d = b - a
        cyl.location = (a + b) / 2
        cyl.rotation_euler = d.to_track_quat("Z", "Y").to_euler()
        cyl.scale = (1, 1, d.length)
        e0.location = a
        e1.location = b

    def set_frame(self, fr):
        for cap, leg in zip(self.legs, fr["legs"]):
            self._place_capsule(cap, leg["a"], leg["b"])
        sa, sb = Vector(fr["body"]["spine_a"]), Vector(fr["body"]["spine_b"])
        self._place_capsule(self.spine, sa, sa + (sb - sa).normalized() * TORSO_LEN)
        chains, inside = fr["chains"], fr["inside"]
        me = self.skirt.data
        for c in range(self.nc):
            for r in range(self.nr):
                p = g2b(chains[c][r]) + self.offset
                me.vertices[r * self.nc + c].co = p
                self.tubes[c].data.splines[0].points[r].co = (p.x, p.y, p.z, 1.0)
                if r >= 1:
                    o = self.joints[c][r - 1]
                    o.location = p
                    hit = inside[c][r]
                    o.scale = (JOINT_R_IN,) * 3 if hit else (JOINT_R,) * 3
                    o.data.materials.clear()
                    o.data.materials.append(self.mats["hit" if hit else "joint"])
        me.update()


def main():
    clear_scene()
    scene = bpy.context.scene
    setup_render(scene)
    setup_world(scene)
    right = setup_camera(scene)
    mats = {
        "body": material("body", srgb("#b9bec6"), rough=0.8, spec=0.2),
        # legs see-through, so the joints that sank into them stay visible
        "leg": material("leg", srgb("#9ea6b1"), rough=0.8, spec=0.2, alpha=0.6),
        "joint": material("joint", srgb("#3a3f47"), rough=0.35, metallic=0.2),
        "hit": material("hit", srgb("#e0281e"), rough=0.3, emit=0.6),
        "cloth": material("cloth", srgb("#7d8aa0"), rough=0.8, alpha=0.55, sheen=0.4),
    }
    left = Figure("without", -right * SPACING / 2, WITHOUT[0], mats)
    rght = Figure("with", right * SPACING / 2, WITH[0], mats)
    OUT.mkdir(parents=True, exist_ok=True)
    by_t = {round(f["t"], 3): f for f in WITH}
    if STILL is not None:
        i = min(range(len(WITHOUT)), key=lambda k: abs(WITHOUT[k]["t"] - STILL))
        todo = [i]
    else:
        todo = [k for k, f in enumerate(WITHOUT) if T0 - 1e-4 <= f["t"] <= T1 + 1e-4][::STEP]
    for n, i in enumerate(todo):
        fw = WITHOUT[i]
        fc = by_t.get(round(fw["t"], 3)) or min(WITH, key=lambda f: abs(f["t"] - fw["t"]))
        left.set_frame(fw)
        rght.set_frame(fc)
        bpy.context.view_layer.update()
        scene.render.filepath = str(OUT / (f"still.png" if STILL is not None else f"f{n:04d}.png"))
        bpy.ops.render.render(write_still=True)
        print("rendered", scene.render.filepath, "t=%.3f" % fw["t"])


main()
