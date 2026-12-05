"""Blender batch: EZ-Tree raw meshes -> game-ready trees.

  blender -b --python tools/assets/trees/finish_trees.py -- [id ...]

For each assets/third_party/eztree/<id>.glb (+ .json look):
- scale to the target height, origin at the trunk base;
- bark: tinted colour + normal + roughness textures, UVs scaled the way
  EZ-Tree repeats them;
- leaves: alpha-clipped, double-sided, tinted;
- export assets/models/trees/<id>.gltf;
- render a front view (Cycles, transparent) and build a crossed-quad impostor
  for the far LOD: assets/models/trees/<id>_impostor.gltf + its texture.
"""
import json
import math
import os
import sys

import bpy

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from glb_to_gltf import split  # noqa: E402
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
RAW = os.path.join(ROOT, "assets", "third_party", "eztree")
OUT = os.path.join(ROOT, "assets", "models", "trees")
TEX = os.path.join(RAW, "textures")
IMPOSTOR_PX = 512


def srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def tint(value):
    r, g, b = (value >> 16) & 255, (value >> 8) & 255, value & 255
    return (srgb_to_linear(r / 255), srgb_to_linear(g / 255), srgb_to_linear(b / 255), 1.0)


def image(path, non_color=False):
    img = bpy.data.images.load(path, check_existing=True)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    return img


def bark_material(look):
    kind = look["bark"]["type"]
    mat = bpy.data.materials.new(f"bark_{kind}")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    col = nodes.new("ShaderNodeTexImage")
    col.image = image(os.path.join(TEX, "bark", f"{kind}_color_1k.jpg"))
    mix = nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    links.new(col.outputs["Color"], mix.inputs["A"])
    mix.inputs["B"].default_value = tint(look["bark"]["tint"])
    links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    rough = nodes.new("ShaderNodeTexImage")
    rough.image = image(os.path.join(TEX, "bark", f"{kind}_roughness_1k.jpg"), True)
    links.new(rough.outputs["Color"], bsdf.inputs["Roughness"])
    nor = nodes.new("ShaderNodeTexImage")
    nor.image = image(os.path.join(TEX, "bark", f"{kind}_normal_1k.jpg"), True)
    nmap = nodes.new("ShaderNodeNormalMap")
    links.new(nor.outputs["Color"], nmap.inputs["Color"])
    links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def leaf_material(look):
    kind = look["leaves"]["type"]
    mat = bpy.data.materials.new(f"leaves_{kind}")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    col = nodes.new("ShaderNodeTexImage")
    col.image = image(os.path.join(TEX, "leaves", f"{kind}_color.png"))
    mix = nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    links.new(col.outputs["Color"], mix.inputs["A"])
    mix.inputs["B"].default_value = tint(look["leaves"]["tint"])
    links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    links.new(col.outputs["Alpha"], bsdf.inputs["Alpha"])
    bsdf.inputs["Roughness"].default_value = 0.7
    mat.blend_method = "CLIP" if hasattr(mat, "blend_method") else mat.blend_method
    mat.alpha_threshold = look["leaves"]["alphaTest"] if hasattr(mat, "alpha_threshold") else 0.5
    mat.use_backface_culling = False
    return mat


def process(tree_id):
    look = json.load(open(os.path.join(RAW, f"{tree_id}.json")))
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(RAW, f"{tree_id}.glb"))
    bark = bpy.data.objects["bark"]
    leaves = bpy.data.objects["leaves"]
    for o in (bark, leaves):
        o.select_set(True)
    bpy.context.view_layer.objects.active = bark
    bpy.ops.object.parent_clear(type="CLEAR_KEEP_TRANSFORM")
    for o in list(bpy.context.scene.objects):
        if o.type != "MESH":
            bpy.data.objects.remove(o)
    # Scale to the target height, trunk base at the origin.
    verts = [bark.matrix_world @ v.co for v in bark.data.vertices] + [leaves.matrix_world @ v.co for v in leaves.data.vertices]
    top = max(v.z for v in verts)
    base = min(v.z for v in (bark.matrix_world @ v.co for v in bark.data.vertices))
    factor = look["height"] / (top - base)
    for o in (bark, leaves):
        o.location = (o.location - Vector((0, 0, base))) * factor
        o.scale = o.scale * factor
        bpy.context.view_layer.objects.active = o
        o.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    # Bark UVs repeat like EZ-Tree's texture.repeat (x, 1/y).
    sx, sy = look["bark"]["textureScale"]["x"], look["bark"]["textureScale"]["y"]
    for loop_uv in bark.data.uv_layers.active.data:
        loop_uv.uv = (loop_uv.uv.x * sx, loop_uv.uv.y / sy)
    bark.data.materials.clear()
    bark.data.materials.append(bark_material(look))
    leaves.data.materials.clear()
    leaves.data.materials.append(leaf_material(look))
    tris = sum(len(p.vertices) - 2 for p in bark.data.polygons) + sum(len(p.vertices) - 2 for p in leaves.data.polygons)
    height = max(v.co.z for v in leaves.data.vertices)
    width = max(max(abs(v.co.x) for v in leaves.data.vertices), max(abs(v.co.y) for v in leaves.data.vertices)) * 2.0
    # One mesh, two surfaces (bark, leaves), named after the tree.
    bpy.ops.object.select_all(action="DESELECT")
    bark.select_set(True)
    leaves.select_set(True)
    bpy.context.view_layer.objects.active = bark
    bpy.ops.object.join()
    bark.name = tree_id
    bark.data.name = tree_id
    os.makedirs(OUT, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, f"{tree_id}.glb"), export_format="GLB", use_selection=True)
    split(os.path.join(OUT, f"{tree_id}.glb"))  # -> .gltf + images shared by the trees
    print(f"== {tree_id}: height {height:.1f} m, crown {width:.1f} m, tris {tris}")
    render_impostor(tree_id, width, height)


def render_impostor(tree_id, width, height):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 32
    scene.cycles.device = "CPU"
    scene.render.film_transparent = True
    aspect = width / height
    scene.render.resolution_x = int(IMPOSTOR_PX * min(1.0, aspect)) or 1
    scene.render.resolution_y = int(IMPOSTOR_PX * min(1.0, 1.0 / aspect)) or 1
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.8, 0.85, 0.9, 1)
    scene.world = world
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy = 2.5
    sun.rotation_euler = (math.radians(50), 0, math.radians(30))
    scene.collection.objects.link(sun)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = max(width, height)
    cam.location = (0, -100, height * 0.5)
    cam.rotation_euler = (math.radians(90), 0, 0)
    scene.collection.objects.link(cam)
    scene.camera = cam
    tex_path = os.path.join(OUT, f"{tree_id}_impostor.png")
    scene.render.filepath = tex_path
    bpy.ops.render.render(write_still=True)
    # Two crossed quads carrying the render.
    for o in list(scene.objects):
        bpy.data.objects.remove(o)
    mat = bpy.data.materials.new(f"{tree_id}_impostor")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    tex = nodes.new("ShaderNodeTexImage")
    tex.image = bpy.data.images.load(tex_path)
    links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
    bsdf.inputs["Roughness"].default_value = 0.9
    mat.use_backface_culling = False
    half = max(width, height) * 0.5
    w, h = (half * min(1.0, aspect)), height
    verts, faces, uvs = [], [], []
    for angle in (0.0, math.pi * 0.5):
        c, s = math.cos(angle), math.sin(angle)
        base = len(verts)
        for x, z, u, v in ((-w, 0, 0, 0), (w, 0, 1, 0), (w, h, 1, 1), (-w, h, 0, 1)):
            verts.append((x * c, x * s, z))
            uvs.append((u, v))
        faces.append((base, base + 1, base + 2, base + 3))
    mesh = bpy.data.meshes.new(f"{tree_id}_impostor")
    mesh.from_pydata(verts, [], faces)
    layer = mesh.uv_layers.new()
    for poly in mesh.polygons:
        for li in poly.loop_indices:
            layer.data[li].uv = uvs[mesh.loops[li].vertex_index]
    for poly in mesh.polygons:
        poly.use_smooth = True
    # Normals point up so the quads light like a crown, not a card.
    mesh.materials.append(mat)
    obj = bpy.data.objects.new(f"{tree_id}_impostor", mesh)
    scene.collection.objects.link(obj)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, f"{tree_id}_impostor.glb"), export_format="GLB", use_selection=True)
    split(os.path.join(OUT, f"{tree_id}_impostor.glb"))


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ids = argv or sorted(f[:-5] for f in os.listdir(RAW) if f.endswith(".json"))
    for tree_id in ids:
        process(tree_id)


main()
