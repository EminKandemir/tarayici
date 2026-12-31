"""Synthetic test scene, step 2 (Blender, headless): build and render.

  blender.exe -b --factory-startup -P blender_sahne.py -- <doku_klasoru> <foto_klasoru> [ilk_n]

Reads sahne.json + textures written by doku_uret.py.  Units: Blender metres,
scene described in millimetres (x 0.001).  Materials are pure emission, so the
pictures are identical from every direction (no highlights): this checks the
mechanics of the pipeline, not real-photo behaviour.
"""
import json
import math
import os
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
DOKU, FOTO = os.path.abspath(argv[0]), os.path.abspath(argv[1])
ILK_N = int(argv[2]) if len(argv) > 2 else None
MM = 0.001

with open(os.path.join(DOKU, "sahne.json"), encoding="utf-8") as f:
    SAHNE = json.load(f)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def malzeme(ad, dosya):
    mat = bpy.data.materials.new(ad)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = bpy.data.images.load(os.path.join(DOKU, dosya))
    tex.interpolation = "Cubic"
    emi = nt.nodes.new("ShaderNodeEmission")
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(tex.outputs["Color"], emi.inputs["Color"])
    nt.links.new(emi.outputs["Emission"], out.inputs["Surface"])
    return mat


def nesne(ad, kose_listesi, yuzler, uvler, mat):
    """Mesh from vertices (mm), faces (index tuples) and per-loop UVs."""
    mesh = bpy.data.meshes.new(ad)
    mesh.from_pydata([tuple(c * MM for c in v) for v in kose_listesi], [], yuzler)
    uv = mesh.uv_layers.new(name="uv")
    for i, (u, v) in enumerate(uvler):
        uv.data[i].uv = (u, v)
    mesh.materials.append(mat)
    mesh.update()
    obj = bpy.data.objects.new(ad, mesh)
    scene.collection.objects.link(obj)
    return obj


def duzlem(ad, merkez, boyut, aci_derece, z, mat):
    """Flat rectangle.  Image top -> +Y, image left -> -X, so seen from above
    (+Z) the picture reads exactly as printed (not mirrored)."""
    cx, cy = merkez
    hx, hy = boyut[0] / 2, boyut[1] / 2
    a = math.radians(aci_derece)
    ca, sa = math.cos(a), math.sin(a)
    kose = []
    for x, y in ((-hx, -hy), (hx, -hy), (hx, hy), (-hx, hy)):
        kose.append((cx + ca * x - sa * y, cy + sa * x + ca * y, z))
    return nesne(ad, kose, [(0, 1, 2, 3)], [(0, 0), (1, 0), (1, 1), (0, 1)], mat)


def kutu(ad, merkez, boyut, z0, mat):
    cx, cy = merkez
    hx, hy, h = boyut[0] / 2, boyut[1] / 2, boyut[2]
    v = [(cx - hx, cy - hy, z0), (cx + hx, cy - hy, z0), (cx + hx, cy + hy, z0), (cx - hx, cy + hy, z0),
         (cx - hx, cy - hy, z0 + h), (cx + hx, cy - hy, z0 + h), (cx + hx, cy + hy, z0 + h), (cx - hx, cy + hy, z0 + h)]
    yuz = [(4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7), (3, 2, 1, 0)]
    uv = []
    for k in range(6):  # each face gets its own sixth of the texture
        u0, v0 = (k % 3) / 3, (k // 3) / 2
        uv += [(u0, v0), (u0 + 1 / 3, v0), (u0 + 1 / 3, v0 + 1 / 2), (u0, v0 + 1 / 2)]
    return nesne(ad, v, yuz, uv, mat)


duzlem("masa", (0, 0), (1400, 1400), 0, -0.5, malzeme("masa", "masa.png"))
duzlem("sayfa", (0, 0), (210, 297), 0, 0.0, malzeme("sayfa", "sayfa.png"))
for s in SAHNE["seritler"]:
    duzlem(s["ad"], s["merkez_mm"], s["boyut_mm"], s["aci_derece"], 0.0, malzeme(s["ad"], s["doku"]))
kutu("kutu", SAHNE["kutu"]["merkez_mm"], SAHNE["kutu"]["boyut_mm"], 0.0, malzeme("kutu", "kutu.png"))
kutu("kup", SAHNE["kup"]["merkez_mm"], SAHNE["kup"]["boyut_mm"], SAHNE["kup"]["taban_z_mm"],
     malzeme("kup", "kup.png"))

world = bpy.data.worlds.new("dunya")
world.use_nodes = True
bg = world.node_tree.nodes.get("Background")
if bg is not None:
    bg.inputs[0].default_value = (0.35, 0.37, 0.4, 1.0)
scene.world = world

for motor in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT"):
    try:
        scene.render.engine = motor
        break
    except TypeError:
        continue
print("motor:", scene.render.engine)
try:
    scene.eevee.taa_render_samples = 16
except AttributeError:
    pass
scene.view_settings.view_transform = "Standard"
scene.render.resolution_x = SAHNE["genislik_px"]
scene.render.resolution_y = SAHNE["yukseklik_px"]
scene.render.resolution_percentage = 100
try:
    scene.render.image_settings.media_type = "IMAGE"
except (AttributeError, TypeError):
    pass
scene.render.image_settings.file_format = "JPEG"
scene.render.image_settings.quality = 95

kam_veri = bpy.data.cameras.new("kamera")
kam_veri.lens = SAHNE["odak_mm"]
kam_veri.sensor_width = SAHNE["sensor_mm"]
kam_veri.sensor_fit = "HORIZONTAL"
kam_veri.clip_start, kam_veri.clip_end = 0.02, 20.0
kam = bpy.data.objects.new("kamera", kam_veri)
scene.collection.objects.link(kam)
scene.camera = kam

os.makedirs(FOTO, exist_ok=True)
liste = SAHNE["kameralar"][:ILK_N] if ILK_N else SAHNE["kameralar"]
for k in liste:
    konum = Vector(k["konum_mm"]) * MM
    hedef = Vector(k["hedef_mm"]) * MM
    kam.location = konum
    kam.rotation_euler = (hedef - konum).to_track_quat("-Z", "Y").to_euler()
    scene.render.filepath = os.path.join(FOTO, k["ad"])
    bpy.ops.render.render(write_still=True)
print("bitti:", len(liste))
