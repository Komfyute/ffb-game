"""Make Godot save each model's mesh as its own resource (<model>.res next to
the GLB), so scenes can use plain MeshInstance3D nodes with their own
visibility ranges, shadows and colliders, and use the hand-made material
resources/materials/buildings/<name>.tres for every glTF material of that name
(see REMATERIAL in optimize.py). Run after the first import, then
`godot --headless --import` again.  usage: python3 -I tools/assets/setup_imports.py"""
import glob, json, os, re

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
for imp in glob.glob(os.path.join(ROOT, "assets", "models", "**", "*.gltf.import"), recursive=True):
    stem = os.path.basename(imp)[:-len(".gltf.import")]
    res = "res://" + os.path.relpath(os.path.join(os.path.dirname(imp), stem + ".res"), ROOT)
    # glTF naming v2 names meshes "<node>_<mesh>"; the Blender tools name both after the model.
    meshes = '"meshes": {"%s_%s": {"save_to_file/enabled": true, "save_to_file/path": "%s"}}' % (stem, stem, res)
    mats = []
    for mat in json.load(open(imp[:-len(".import")])).get("materials", []):
        path = os.path.join("resources", "materials", "buildings", mat["name"] + ".tres")
        if os.path.exists(os.path.join(ROOT, path)):
            mats.append('"%s": {"use_external/enabled": true, "use_external/path": "res://%s"}' % (mat["name"], path))
    sub = "_subresources={%s%s}\n" % ('"materials": {%s}, ' % ", ".join(mats) if mats else "", meshes)
    text = open(imp).read()
    new = re.sub(r"^_subresources=.*?\n(?=gltf/|\Z)", sub, text, flags=re.M | re.S)
    if new != text:
        open(imp, "w").write(new)
        print("set", os.path.relpath(imp, ROOT))
