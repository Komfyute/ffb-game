"""Renders a grass card texture from Poly Haven's grass_medium_01 (CC0).

The scan is 1.6 M triangles, far too heavy for the game; its side view, on
a transparent background with flat (albedo-only) shading, becomes an
alpha-clipped card texture (albedo only, unlit). tools/world/make_prop_scenes.gd builds the
crossed-card clump mesh that carries it.

usage: blender -b --python tools/assets/grass_card.py
"""
import bpy
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SOURCE = os.path.join(ROOT, "assets/third_party/polyhaven/grass_card_source/grass_medium_01.gltf")
# The glTF's JPG colour texture has no alpha; Poly Haven ships the mask apart.
ALPHA = os.path.join(ROOT, "assets/third_party/polyhaven/grass_card_source/textures/grass_medium_01_alpha_1k.png")
ALPHA_URL = "https://dl.polyhaven.org/file/ph-assets/Models/png/1k/grass_medium_01/grass_medium_01_alpha_1k.png"
OUT = os.path.join(ROOT, "assets/textures/foliage/grass_card.png")
WIDTH, HEIGHT = 1024, 384
LAYERS = 9
CARD_M = 1.0 # width of the scan the card shows (m); the scan is a long strip


def main():
    if not os.path.exists(ALPHA):
        import urllib.request
        request = urllib.request.Request(ALPHA_URL, headers={"User-Agent": "ffb-game-asset-fetch"})
        with urllib.request.urlopen(request) as response, open(ALPHA, "wb") as fh:
            fh.write(response.read())
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mask = bpy.data.images.load(ALPHA)
    mask.colorspace_settings.name = "Non-Color"
    bpy.ops.import_scene.gltf(filepath=SOURCE)
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    points = [o.matrix_world @ v.co for o in meshes for v in o.data.vertices]
    lo = [min(p[i] for p in points) for i in range(3)]
    hi = [max(p[i] for p in points) for i in range(3)]
    width, depth, height = hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]
    print("grass patch %.2f x %.2f m, %.2f m tall" % (width, depth, height))
    # The scan is a row of separate tufts: overlay shifted copies of the row
    # (linked data, no extra memory) so a 1 m window holds a dense clump.
    import random
    random.seed(7)
    for k in range(1, LAYERS):
        shift = random.uniform(0.3, width - CARD_M - 0.3) - (width - CARD_M) / 2
        for o in meshes:
            copy = o.copy()
            bpy.context.scene.collection.objects.link(copy)
            copy.location.x += shift
            copy.location.y += 0.02 * k
    # Albedo only: the colour texture straight to the image (emission), cut
    # by the texture's alpha, so the game can light the card itself.
    for mat in bpy.data.materials:
        if not mat.use_nodes:
            continue
        nodes, links = mat.node_tree.nodes, mat.node_tree.links
        tex = next(n for n in nodes if n.type == "TEX_IMAGE" and "diff" in n.image.name)
        out = next(n for n in nodes if n.type == "OUTPUT_MATERIAL")
        emit = nodes.new("ShaderNodeEmission")
        clear = nodes.new("ShaderNodeBsdfTransparent")
        mix = nodes.new("ShaderNodeMixShader")
        links.new(tex.outputs["Color"], emit.inputs["Color"])
        alpha = nodes.new("ShaderNodeTexImage")
        alpha.image = mask
        links.new(tex.inputs["Vector"].links[0].from_socket, alpha.inputs["Vector"]) if tex.inputs["Vector"].links else None
        links.new(alpha.outputs["Color"], mix.inputs["Fac"])
        links.new(clear.outputs[0], mix.inputs[1])
        links.new(emit.outputs[0], mix.inputs[2])
        links.new(mix.outputs[0], out.inputs["Surface"])
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 16
    scene.cycles.device = "CPU"
    scene.world = bpy.data.worlds.new("black")
    scene.render.film_transparent = True
    scene.render.resolution_x = WIDTH
    scene.render.resolution_y = HEIGHT
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "Standard"
    # Side view along +Y, framed to the patch's width with the base at the bottom.
    cam_data = bpy.data.cameras.new("cam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = CARD_M
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    view_h = CARD_M * HEIGHT / WIDTH
    cam.location = ((lo[0] + hi[0]) / 2, lo[1] - 10.0, lo[2] + view_h / 2)
    cam.rotation_euler = (1.5708, 0.0, 0.0)
    scene.camera = cam
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    scene.render.filepath = OUT
    bpy.ops.render.render(write_still=True)
    print("card height covers %.2f m of %.2f m" % (view_h, height))


main()
