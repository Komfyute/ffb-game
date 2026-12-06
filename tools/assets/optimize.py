"""Blender batch: turn downloaded models into game-ready GLBs.

  blender -b --python tools/assets/optimize.py -- [name ...]

For each entry in MODELS: import the raw model from assets/third_party, apply
transforms, join every mesh into one object, merge materials that share the
same textures, shrink textures to a budget, decimate to a triangle budget
(planar dissolve first, then collapse, keeping UV seams and material borders),
scale it, put the origin at the bottom centre and export to
assets/models/<name>/<name>.gltf. The raw folders are ignored by Godot
(.gdignore); only the optimised GLBs are imported.
"""
import glob
import os
import sys

import bpy

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glb_to_gltf import split  # noqa: E402
import simplify_materials  # noqa: E402
import bmesh
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RAW = os.path.join(ROOT, "assets", "third_party")
OUT = os.path.join(ROOT, "assets", "models")

# name: (raw path, triangle budget, max texture size, scale, rotate_z_deg)
# Budget 0 = keep the model's own mesh: no decimation. Buildings with thin
# parts (floor slabs, mullions, window panes, roof sheets) fall apart when
# collapsed far down (holes, folded faces, broken normals, z-fighting); they
# keep their mesh and Godot's automatic LODs simplify them with distance.
# Names in ATLAS also get every opaque material baked into one atlas
# (colour + roughness) so the model draws with one material.
MODELS = {
    "apartment_tall": ("blendkit/apartment_tall/apartment_tall.glb", 10000, 1024, 1.0, 0),
    "office_concrete": ("blendkit/office_concrete/office_concrete.glb", 0, 1024, 1.0, 0),
    "office_glass": ("blendkit/office_glass/original/office_glass.blend", 0, 1024, 1.0, 0),
    "office_white": ("blendkit/office_white/original/office_white.blend", 0, 1024, 1.0, 0),
    "office_dark": ("blendkit/office_dark/original/office_dark.blend", 0, 1024, 1.0, 0),
    "office_flat": ("blendkit/office_flat/original/office_flat.blend", 0, 1024, 1.0, 0),
    "office_modern": ("blendkit/office_modern/original/office_modern.blend", 0, 1024, 1.0, 0),
    "office_low": ("blendkit/office_low/original/office_low.blend", 0, 1024, 1.0, 0),
    "house_modern": ("blendkit/house_modern/original/house_modern.blend", 0, 1024, 1.0, 0),
    "house_small": ("blendkit/house_small/house_small.glb", 0, 1024, 1.0, 0),
    "house_onestory": ("blendkit/house_onestory/original/house_onestory.blend", 0, 1024, 1.0, 0),
    "house_wood": ("blendkit/house_wood/house_wood.glb", 6000, 1024, 1.0, 0),
    "traffic_light": ("blendkit/traffic_light/traffic_light.glb", 8000, 512, 1.8, 0),
    "street_lamp": ("blendkit/street_lamp/street_lamp.glb", 5000, 512, 2.3, 0),
    "guardrail": ("blendkit/guardrail/guardrail.glb", 3000, 512, 1.0, 0),
    "guardrail_end": ("blendkit/guardrail_end/guardrail_end.glb", 3000, 512, 1.0, 0),
    "sign_speed": ("blendkit/sign_speed/sign_speed.glb", 4000, 512, 1.0, 0),
    "sign_warning": ("blendkit/sign_warning/sign_warning.glb", 2000, 512, 1.0, 0),
    "sign_gantry": ("blendkit/sign_gantry/sign_gantry.glb", 10000, 1024, 1.0, 0),
    "traffic_cone": ("blendkit/traffic_cone/traffic_cone.glb", 1200, 512, 1.0, 0),
    "road_barrier": ("polyhaven/road_barrier/concrete_road_barrier_02.gltf", 6000, 1024, 1.0, 0),
    "power_box": ("polyhaven/power_box/power_box_01.gltf", 4000, 512, 1.0, 0),
    "trash_can": ("polyhaven/trash_can/metal_trash_can.gltf", 4000, 512, 1.0, 0),
    "rock_a": ("polyhaven/rock_a/rock_07.gltf", 4000, 1024, 8.0, 0),
    "rock_b": ("polyhaven/rock_b/rock_09.gltf", 4000, 1024, 15.0, 0),
    "shrub": ("polyhaven/shrub/shrub_03.gltf", 8000, 1024, 1.5, 0),
    # Street furniture and roadside clutter.
    "bench": ("blendkit/bench/bench.glb", 1500, 512, 1.0, 0),
    "fire_hydrant": ("polyhaven/fire_hydrant/fire_hydrant.gltf", 1200, 512, 1.0, 0),
    "utility_box": ("polyhaven/utility_box/utility_box_02.gltf", 1500, 512, 1.0, 0),
    "planter": ("polyhaven/planter/planter_box_02.gltf", 1500, 512, 1.0, 0),
    "mailbox": ("blendkit/mailbox/mailbox.glb", 800, 256, 1.0, 0),
    "billboard": ("blendkit/billboard/billboard.glb", 2500, 1024, 1.0, 0),
    "fence_wood": ("blendkit/fence_wood/fence_wood.glb", 600, 512, 1.0, 0),
    "hay_bale": ("blendkit/hay_bale/hay_bale.glb", 400, 512, 1.0, 0),
    "power_pole": ("polyhaven/power_pole/modular_electricity_poles.gltf", 2500, 512, 1.5, 0),
    # Nature clutter (drawn by the Terrain3D instancer).
    "stump": ("polyhaven/stump/tree_stump_01.gltf", 800, 512, 1.0, 0),
    "log": ("polyhaven/log/dead_tree_trunk.gltf", 1200, 512, 1.0, 0),
    "rock_moss_a": ("polyhaven/rock_moss/rock_moss_set_01.gltf", 900, 512, 1.0, 0),
    "rock_moss_b": ("polyhaven/rock_moss/rock_moss_set_01.gltf", 900, 512, 1.0, 0),
    "boulder": ("polyhaven/boulder/boulder_01.gltf", 1200, 1024, 1.0, 0),
    "fern": ("polyhaven/fern/fern_02.gltf", 1200, 512, 1.0, 0),
    "shrub_b": ("polyhaven/shrub_b/shrub_02.gltf", 2500, 512, 1.0, 0),
    "dandelion": ("polyhaven/dandelion/dandelion_01.gltf", 500, 256, 1.5, 0),
    # Marina Bay: skyline towers (own meshes and tiling materials: an atlas
    # cannot hold a 200 m facade's detail) and palms.
    "tower_glass": ("blendkit/tower_glass/original/tower_glass.blend", 0, 1024, 1.0, 0),
    "tower_slim": ("blendkit/tower_slim/tower_slim.glb", 0, 1024, 1.0, 0),
    "tower_blue": ("blendkit/tower_blue/original/tower_blue.blend", 0, 1024, 1.0, 0),
    "tower_bands": ("blendkit/tower_bands/tower_bands.glb", 0, 1024, 1.0, 0),
    # BlendKit's own bake of these two is broken (mostly empty texture, half the
    # faces with zero-area UVs): built from the original .blend instead, see
    # REMATERIAL.
    "tower_res_a": ("blendkit/tower_res_a/original/tower_res_a.blend", 0, 1024, 1.0, 0),
    "tower_res_b": ("blendkit/tower_res_b/original/tower_res_b.blend", 0, 1024, 1.0, 0),
    "palm_a": ("blendkit/palm_a/original/palm_a.blend", 0, 1024, 1.0, 0),
    "palm_bent": ("blendkit/palm_bent/palm_bent.glb", 4400, 1024, 1.0, 0),
}
# Scanned models whose vertices are split along every UV seam: weld before
# decimating (modelled props and buildings keep their split, hard edges).
WELD = {"boulder", "rock_moss_a", "rock_moss_b", "stump", "log", "fern", "shrub_b", "dandelion", "rock_a", "rock_b", "shrub"}
# Sets holding several models: keep only the objects whose names match.
KEEP = {
    "fire_hydrant": r"^fire_hydrant(_cap_0[1-3])?$",
    "power_pole": r"^preset_02_",
    "rock_moss_a": r"^rock_moss_set_01_rock01$",
    "rock_moss_b": r"^rock_moss_set_01_rock05$",
    "fern": r"^fern_02_b$",
    "shrub_b": r"^shrub_02_c$",
    "dandelion": r"^dandelion_01_c_LOD0$",
    # Rooftop AC units: 12k triangles nobody sees from the street.
    "tower_res_a": r"^(highrise 3|tank|weird roof things.*)$",
    "tower_res_b": r"^(Cube.003|weird roof things.*)$",
}
# Models whose materials are procedural Blender node trees (nothing glTF can
# carry): every source material becomes a bare slot with the given name, and
# the Godot import maps each slot name to resources/materials/buildings/<slot>.tres
# (tiling textures, triplanar where the source used object coordinates).
# A source material missing here falls back to "tower_trim".
REMATERIAL = {
    "tower_res_a": {
        "Polished Concrete.001": "tower_res_a_facade", "windows.001": "tower_windows",
        "roof1.001": "tower_roof", "building_concrete.001": "tower_roof",
        "stainless.001": "tower_metal", "water tank": "tower_metal", "AC.002": "tower_metal",
        "smooth.001": "tower_trim",
    },
    "tower_res_b": {
        "building_concrete": "tower_res_b_facade", "Concrete Tiles": "tower_res_b_panels",
        "windows.002": "tower_windows", "stainless": "tower_metal", "AC.001": "tower_metal",
        "smooth": "tower_trim",
    },
}
# Image textures of a source material saved for the hand-made materials:
# (model, source material) -> path under the project.
SAVE_IMAGES = {
    ("tower_res_a", "windows.001"): "assets/textures/buildings/tower_windows.png",
}


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def import_model(path):
    if path.endswith(".blend"):
        bpy.ops.wm.open_mainfile(filepath=path)
        # Godot names the mesh after the glTF scene too ("<scene>_<mesh>"): keep
        # the name a glTF import gives, which the .import settings expect.
        bpy.context.scene.name = "Scene"
        # Bake the modifier stacks (bevels, weighted normals, geometry nodes
        # and their instances) into plain meshes: join() would drop them.
        bpy.ops.object.select_all(action="DESELECT")
        for o in bpy.context.scene.objects:
            if o.type in ("MESH", "CURVE", "FONT") and o.visible_get():
                o.select_set(True)
                bpy.context.view_layer.objects.active = o
        bpy.ops.object.convert(target="MESH")
        return [o for o in bpy.context.scene.objects if o.type == "MESH" and o.visible_get()]
    bpy.ops.import_scene.gltf(filepath=path)
    return [o for o in bpy.context.scene.objects if o.type == "MESH"]


def rematerial(obj, name):
    """Replaces every material with a bare slot named after REMATERIAL[name]
    and keeps only the UV layer the source rendered with (the hand-made
    materials tile over it or ignore it)."""
    mapping = REMATERIAL[name]
    mesh = obj.data
    for (model, source), rel in SAVE_IMAGES.items():
        mat = bpy.data.materials.get(source)
        if model != name or mat is None:
            continue
        img = next(n.image for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and n.image)
        path = os.path.join(ROOT, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        # Re-encoded through a fresh image: saving a packed image writes its
        # original bytes, and Godot's loader rejects these JPEGs.
        out = bpy.data.images.new("save", img.size[0], img.size[1], alpha=False)
        out.pixels.foreach_set(list(img.pixels))
        out.filepath_raw = path
        out.file_format = "PNG"
        out.save()
    used = {p.material_index for p in mesh.polygons}
    targets = []
    remap = {}
    for i, slot in enumerate(obj.material_slots):
        if i not in used:
            continue
        source = slot.material.name if slot.material else None
        target = mapping.get(source)
        if target is None:
            print(f"   {name}: material {source!r} -> tower_trim (not in REMATERIAL)")
            target = "tower_trim"
        if target not in targets:
            targets.append(target)
        remap[i] = targets.index(target)
    # (Set after rebuilding the slots: clearing them resets every index.)
    indices = [remap.get(p.material_index, 0) for p in mesh.polygons]
    mesh.materials.clear()
    for k, target in enumerate(targets):
        mat = bpy.data.materials.get(target) or bpy.data.materials.new(target)
        # Distinct colours: the glTF exporter merges materials that look alike.
        mat.diffuse_color = (0.2 + 0.15 * k, 0.5, 0.8 - 0.15 * k, 1.0)
        mesh.materials.append(mat)
    for slot in obj.material_slots:
        slot.link = "DATA"
    mesh.polygons.foreach_set("material_index", indices)
    render = next((l.name for l in mesh.uv_layers if l.active_render), None)
    for layer in [l.name for l in mesh.uv_layers if l.name != render]:
        mesh.uv_layers.remove(mesh.uv_layers[layer])


def join(meshes):
    bpy.ops.object.select_all(action="DESELECT")
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    # Make instanced data single-user so transforms apply to each copy.
    bpy.ops.object.make_single_user(object=True, obdata=True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    # Remove empties left from the hierarchy.
    for o in list(bpy.context.scene.objects):
        if o != obj:
            bpy.data.objects.remove(o)
    obj.parent = None
    return obj


def material_key(mat):
    if mat is None or not mat.use_nodes:
        return ("plain", tuple(mat.diffuse_color) if mat else None)
    images = sorted(n.image.name for n in mat.node_tree.nodes if n.type == "TEX_IMAGE" and n.image)
    bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    values = ()
    if bsdf is not None:
        values = tuple(round(v, 3) for v in bsdf.inputs["Base Color"].default_value) + (
            round(bsdf.inputs["Roughness"].default_value, 3), round(bsdf.inputs["Metallic"].default_value, 3),
            mat.blend_method)
    return (tuple(images), values)


def merge_materials(obj):
    seen = {}
    remap = {}
    for i, slot in enumerate(obj.material_slots):
        key = material_key(slot.material)
        if key in seen:
            remap[i] = seen[key]
        else:
            seen[key] = i
    if not remap:
        return
    mesh = obj.data
    for poly in mesh.polygons:
        poly.material_index = remap.get(poly.material_index, poly.material_index)
    # Drop the now unused slots from the end down.
    used = {p.material_index for p in mesh.polygons}
    bpy.context.view_layer.objects.active = obj
    for i in reversed(range(len(obj.material_slots))):
        if i not in used:
            obj.active_material_index = i
            bpy.ops.object.material_slot_remove()


ATLAS = {
    # name: atlas size (px)
    # Sized to keep the source's texel density (its baked parts are 1024 px
    # each, about 20-40 px/m on the facades).
    "apartment_tall": 4096, "office_concrete": 4096, "office_glass": 4096, "office_white": 4096,
    "office_dark": 4096, "office_flat": 4096, "office_modern": 4096, "office_low": 4096,
    "house_modern": 4096, "house_small": 2048, "house_onestory": 4096, "house_wood": 2048,
    "billboard": 1024,
}


def is_cutout(mat):
    """Materials that need their alpha (railings, foliage): kept as they are."""
    if mat is None or not mat.use_nodes:
        return False
    for node in mat.node_tree.nodes:
        if node.type == "BSDF_PRINCIPLED":
            alpha = node.inputs["Alpha"]
            if not alpha.is_linked:
                return alpha.default_value < 0.99
            # Only an alpha image with real holes in it: procedural alpha
            # (node groups) and all-white opacity maps are opaque surfaces.
            image, channel = _alpha_image(alpha)
            return image is not None and _has_holes(image, channel)
    return False


def _alpha_image(sock, depth=0):
    for link in sock.links:
        node = link.from_node
        if node.type == "TEX_IMAGE" and node.image:
            return node.image, link.from_socket.name
        if node.type == "GROUP" or depth > 6:
            continue
        for inp in node.inputs:
            found = _alpha_image(inp, depth + 1)
            if found[0] is not None:
                return found
    return None, None


def _has_holes(image, channel):
    import numpy as np
    px = np.empty(image.size[0] * image.size[1] * 4, dtype=np.float32)
    image.pixels.foreach_get(px)
    a = px[3::4] if channel == "Alpha" else px[0::4]
    return a.size > 0 and float((a < 0.5).mean()) > 0.01


def glassiness(node):
    """How much a Principled BSDF is window glass: transmissive, or (as many
    models fake it) a near-black mirror-smooth dielectric."""
    if node.inputs["Transmission Weight"].links:
        return 1.0
    glass = node.inputs["Transmission Weight"].default_value
    rough = node.inputs["Roughness"]
    base = node.inputs["Base Color"]
    if not rough.links and not base.links and rough.default_value < 0.12:
        c = base.default_value
        if 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] < 0.08 and node.inputs["Metallic"].default_value < 0.5:
            glass = 1.0
    return glass


class FlatPrincipled:
    """Context for baking: every Principled BSDF in the given materials is made
    a plain dielectric (metallic and transmission 0), so Cycles' diffuse colour
    pass returns the real base colour even for metal and glass (which would
    otherwise bake black; glass is paled so it reads as reflective coated
    glass). With `reflectivity`, the base colour is replaced by
    how mirror-like the surface is instead: max(metallic, 0.7 * transmission),
    so glass and metal can be told apart from paint in one grey map."""

    def __init__(self, materials, reflectivity=False):
        self.materials = [m for m in materials if m is not None and m.use_nodes]
        self.reflectivity = reflectivity
        self.saved = []

    def __enter__(self):
        for mat in self.materials:
            tree = mat.node_tree
            for node in tree.nodes:
                if node.type != "BSDF_PRINCIPLED":
                    continue
                state = {}
                for key in ("Base Color", "Metallic", "Transmission Weight"):
                    sock = node.inputs[key]
                    state[key] = (sock.default_value[:] if key == "Base Color" else sock.default_value,
                                  [l.from_socket for l in sock.links])
                self.saved.append((tree, node, state))
                metal_from = state["Metallic"][1]
                glass = glassiness(node)
                if self.reflectivity:
                    for l in list(node.inputs["Base Color"].links):
                        tree.links.remove(l)
                    if metal_from:  # a metallic map: bake it as is
                        tree.links.new(metal_from[0], node.inputs["Base Color"])
                    else:
                        v = max(node.inputs["Metallic"].default_value, 0.7 * glass)
                        node.inputs["Base Color"].default_value = (v, v, v, 1.0)
                else:
                    # Glass: a pale, mirror-like tint, so with the metal map it
                    # reflects the sky and the street like coated office glass
                    # (its own dark tint would make it a black slab once it is
                    # no longer transparent).
                    if glass > 0.5 and not node.inputs["Base Color"].links:
                        c = node.inputs["Base Color"].default_value
                        pale = (0.55, 0.6, 0.65)
                        node.inputs["Base Color"].default_value = tuple(c[k] + (pale[k] - c[k]) * 0.6 for k in range(3)) + (1.0,)
                for key in ("Metallic", "Transmission Weight"):
                    for l in list(node.inputs[key].links):
                        tree.links.remove(l)
                    node.inputs[key].default_value = 0.0
        return self

    def __exit__(self, *exc):
        for tree, node, state in self.saved:
            for key, (value, sources) in state.items():
                sock = node.inputs[key]
                for l in list(sock.links):
                    tree.links.remove(l)
                sock.default_value = value
                for src in sources:
                    tree.links.new(src, sock)
        return False


def glass_from_pixels(albedo, rough, metal):
    """Many models carry their windows as baked textures: near-black and
    mirror-smooth. Find those texels in the baked atlas and treat them like
    glass (pale tint + reflective), as FlatPrincipled does for glass
    materials."""
    import numpy as np
    n = albedo.size[0] * albedo.size[1]
    a = np.empty(n * 4, dtype=np.float32)
    r = np.empty(n * 4, dtype=np.float32)
    m = np.empty(n * 4, dtype=np.float32)
    albedo.pixels.foreach_get(a)
    rough.pixels.foreach_get(r)
    metal.pixels.foreach_get(m)
    a = a.reshape(n, 4)
    r = r.reshape(n, 4)
    m = m.reshape(n, 4)
    lum = a[:, 0] * 0.2126 + a[:, 1] * 0.7152 + a[:, 2] * 0.0722  # linear
    glass = np.clip((0.35 - r[:, 0]) / 0.1, 0.0, 1.0) * np.clip((0.06 - lum) / 0.03, 0.0, 1.0)
    pale = np.array([0.55, 0.6, 0.65], dtype=np.float32) ** 2.2  # linear
    a[:, :3] += (pale - a[:, :3]) * (glass * 0.6)[:, None]
    m[:, :3] = np.maximum(m[:, :3], (0.7 * glass)[:, None])
    albedo.pixels.foreach_set(a.ravel())
    metal.pixels.foreach_set(m.ravel())
    print(f"   glass texels: {glass.mean() * 100:.1f}%")


def bake_atlas(obj, size, name):
    """Bakes the colour, roughness and reflectivity (metal, glass) of every
    opaque material into one atlas on a fresh UV layout and replaces those
    materials with one that uses it. Cut-out materials keep their own
    textures (and their original UVs)."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    # Several samples per texel: anti-aliases the tiled source textures
    # (one sample left them aliased and noisy).
    scene.cycles.samples = 16
    mesh = obj.data
    slots = [s.material for s in obj.material_slots]
    cutout = {i for i, m in enumerate(slots) if is_cutout(m)}
    # (Hold layers by name: adding a layer invalidates Python references.)
    source_name = mesh.uv_layers.active.name
    mesh.uv_layers[source_name].active_render = True  # materials sample here
    mesh.uv_layers.new(name="atlas")  # starts as a copy of the source
    mesh.uv_layers.active = mesh.uv_layers["atlas"]  # the bake writes here
    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bm = bmesh.from_edit_mesh(mesh)
    for f in bm.faces:
        f.select = f.material_index not in cutout
    bmesh.update_edit_mesh(mesh)
    bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=0.002, scale_to_bounds=True)
    bpy.ops.object.mode_set(mode="OBJECT")
    albedo = bpy.data.images.new(f"{name}_albedo", size, size, alpha=False)
    rough = bpy.data.images.new(f"{name}_roughness", size, size, alpha=False)
    rough.colorspace_settings.name = "Non-Color"
    metal = bpy.data.images.new(f"{name}_metallic", size, size, alpha=False)
    metal.colorspace_settings.name = "Non-Color"
    dummy = bpy.data.images.new("dummy", 8, 8)
    targets = []
    for i, mat in enumerate(slots):
        if mat is None or not mat.use_nodes:
            continue
        node = mat.node_tree.nodes.new("ShaderNodeTexImage")
        mat.node_tree.nodes.active = node
        targets.append((i, node))
    passes = [(albedo, "DIFFUSE", {"pass_filter": {"COLOR"}}, False),
              (rough, "ROUGHNESS", {}, None),
              (metal, "DIFFUSE", {"pass_filter": {"COLOR"}}, True)]
    for image, bake_type, kwargs, reflectivity in passes:
        for i, node in targets:
            node.image = dummy if i in cutout else image
        if reflectivity is None:
            bpy.ops.object.bake(type=bake_type, margin=8, use_clear=True, **kwargs)
        else:
            with FlatPrincipled(slots, reflectivity):
                bpy.ops.object.bake(type=bake_type, margin=8, use_clear=True, **kwargs)
    for i, node in targets:
        slots[i].node_tree.nodes.remove(node)
    glass_from_pixels(albedo, rough, metal)
    # One material for the atlas, sampled through the new layout.
    mat = bpy.data.materials.new(f"{name}_atlas")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    tex_a = nodes.new("ShaderNodeTexImage")
    tex_a.image = albedo
    tex_r = nodes.new("ShaderNodeTexImage")
    tex_r.image = rough
    links.new(tex_a.outputs["Color"], bsdf.inputs["Base Color"])
    links.new(tex_r.outputs["Color"], bsdf.inputs["Roughness"])
    tex_m = nodes.new("ShaderNodeTexImage")
    tex_m.image = metal
    links.new(tex_m.outputs["Color"], bsdf.inputs["Metallic"])
    # Cut-out faces keep their source UVs in the atlas layer (they were not
    # unwrapped), so after dropping the source layer their textures still fit.
    keep = [slots[i] for i in sorted(cutout)]
    remap = {}
    for i in range(len(slots)):
        remap[i] = 1 + sorted(cutout).index(i) if i in cutout else 0
    # (Set after rebuilding the slots: clearing them resets every index.)
    indices = [remap[p.material_index] for p in mesh.polygons]
    mesh.materials.clear()
    mesh.materials.append(mat)
    for m in keep:
        mesh.materials.append(m)
    mesh.polygons.foreach_set("material_index", indices)
    mesh.uv_layers.remove(mesh.uv_layers[source_name])
    mesh.uv_layers["atlas"].name = "UVMap"
    mesh.uv_layers["UVMap"].active_render = True
    return len(keep)


def material_uv_layer(mat, default):
    """Name of the UV layer the material's image textures read (its UV Map
    node, else the mesh's render layer)."""
    if mat is None or not mat.use_nodes:
        return default
    for node in mat.node_tree.nodes:
        if node.type == "UVMAP" and node.uv_map:
            return node.uv_map
        if node.type == "NORMAL_MAP" and node.uv_map:
            return node.uv_map
    return default


def unify_uvs(obj):
    """Leaves one UV layer: per face, the one its material samples.

    Joined models keep every source UV layer, and baked BlendKit materials
    read a second one; glTF then names it with texCoord 1 or 2, which Godot
    ignores (it always samples UV1), so those textures came out scrambled."""
    mesh = obj.data
    if len(mesh.uv_layers) == 0:
        return
    render = next((l.name for l in mesh.uv_layers if l.active_render), mesh.uv_layers[0].name)
    sources = [material_uv_layer(slot.material, render) for slot in obj.material_slots] or [render]
    names = [l.name for l in mesh.uv_layers]
    if len(names) == 1:
        return
    final = mesh.uv_layers.new(name="final")
    data = {n: [tuple(d.uv) for d in mesh.uv_layers[n].data] for n in names}
    for poly in mesh.polygons:
        src = sources[poly.material_index] if poly.material_index < len(sources) else render
        layer = data.get(src, data[render])
        for li in poly.loop_indices:
            final.data[li].uv = layer[li]
    for n in names:
        mesh.uv_layers.remove(mesh.uv_layers[n])
    mesh.uv_layers["final"].name = "UVMap"
    mesh.uv_layers["UVMap"].active = True
    mesh.uv_layers["UVMap"].active_render = True
    # Materials now read the only layer.
    for slot in obj.material_slots:
        mat = slot.material
        if mat is None or not mat.use_nodes:
            continue
        for node in mat.node_tree.nodes:
            if node.type in ("UVMAP", "NORMAL_MAP"):
                node.uv_map = ""


def shrink_textures(max_size):
    for img in bpy.data.images:
        if img.size[0] == 0:
            continue
        w, h = img.size
        if max(w, h) > max_size:
            f = max_size / max(w, h)
            img.scale(max(1, int(w * f)), max(1, int(h * f)))


def triangles(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def decimate(obj, budget, weld=True):
    bpy.context.view_layer.objects.active = obj
    if budget <= 0 or triangles(obj) <= budget:
        return
    mod = obj.modifiers.new("planar", "DECIMATE")
    mod.decimate_type = "DISSOLVE"
    mod.angle_limit = 0.0175  # 1 degree
    mod.delimit = {"UV", "MATERIAL", "SEAM", "SHARP"}
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.quads_convert_to_tris()
    bpy.ops.object.mode_set(mode="OBJECT")
    tris = triangles(obj)
    if tris > budget and weld:
        # Scans often split every vertex along UV seams; weld them first or
        # the collapse cannot remove enough edges to reach the budget. (Not
        # for modelled buildings: there split vertices are hard edges.)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.remove_doubles(threshold=0.0001)
        bpy.ops.object.mode_set(mode="OBJECT")
        tris = triangles(obj)
    if tris > budget:
        mod = obj.modifiers.new("collapse", "DECIMATE")
        mod.decimate_type = "COLLAPSE"
        mod.ratio = budget / tris
        mod.use_collapse_triangulate = True
        bpy.ops.object.modifier_apply(modifier=mod.name)


def ground(obj, scale, rotate_z):
    import math
    obj.scale = (scale, scale, scale)
    obj.rotation_euler = (0.0, 0.0, math.radians(rotate_z))
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    corners = [Vector(v.co) for v in obj.data.vertices]
    lo = Vector((min(c.x for c in corners), min(c.y for c in corners), min(c.z for c in corners)))
    hi = Vector((max(c.x for c in corners), max(c.y for c in corners), max(c.z for c in corners)))
    offset = Vector(((lo.x + hi.x) * 0.5, (lo.y + hi.y) * 0.5, lo.z))
    for v in obj.data.vertices:
        v.co -= offset
    return hi - lo


def process(name, spec):
    raw, budget, max_tex, scale, rot = spec
    reset()
    meshes = import_model(os.path.join(RAW, raw))
    if name in KEEP:
        import re
        keep = [m for m in meshes if re.search(KEEP[name], m.name)]
        for m in [m for m in meshes if m not in keep]:
            bpy.data.objects.remove(m)
        meshes = keep
    if not meshes:
        print(f"!! {name}: no meshes")
        return
    before = sum(triangles(m) for m in meshes)
    obj = join(meshes)
    obj.name = name
    obj.data.name = name
    if name in REMATERIAL:
        rematerial(obj, name)
    else:
        unify_uvs(obj)
        shrink_textures(max_tex)
        if raw.endswith(".blend"):
            # Original node setups: rebuild them as plain Principled BSDFs
            # (all of them for a glTF export; for an atlas only what Cycles
            # cannot bake as it is).
            for mat in {s.material for s in obj.material_slots if s.material and s.material.use_nodes}:
                if name not in ATLAS or simplify_materials.needs_rebuild(mat):
                    info = simplify_materials.simplify(mat)
                    print(f"   {name}: {mat.name}: {info}")
        merge_materials(obj)
    shrink_textures(max_tex)
    decimate(obj, budget, weld=name in WELD)
    if name in ATLAS:
        kept = bake_atlas(obj, ATLAS[name], name)
        print(f"   {name}: atlas {ATLAS[name]} px, {kept} cut-out materials kept")
    size = ground(obj, scale, rot)
    os.makedirs(os.path.join(OUT, name), exist_ok=True)
    # Drop the previous export's images: split() would keep a stale one of the
    # same name and give the new one a suffixed name beside it.
    for f in os.listdir(os.path.join(OUT, name)):
        if f.split(".import")[0].rsplit(".", 1)[-1] in ("webp", "png", "jpg"):
            os.remove(os.path.join(OUT, name, f))
    out = os.path.join(OUT, name, f"{name}.glb")
    bpy.ops.export_scene.gltf(filepath=out, export_format="GLB", export_image_format="WEBP", export_image_quality=85,
                              export_apply=True, export_yup=True)
    # glTF with the images beside it: Godot uses them in place (no second, extracted copy).
    split(out)
    print(f"== {name}: tris {before} -> {triangles(obj)}, materials {len(obj.material_slots)}, size {size.x:.2f} x {size.y:.2f} x {size.z:.2f} m")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    names = argv or list(MODELS)
    for name in names:
        try:
            process(name, MODELS[name])
        except Exception as exc:  # keep going; report at the end
            print(f"!! {name}: {exc}")


main()
