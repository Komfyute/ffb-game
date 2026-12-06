"""Import settings for material textures (Godot imports images as 2D
lossless without mipmaps unless told otherwise): VRAM-compressed with
mipmaps, normal maps as normal maps, Terrain3D packs keeping their alpha.
Model textures (building atlases are baked at 4K) import at most 2048 px:
a quarter of the video memory, for the integrated-GPU target.
Run after a first import, then `godot --headless --import` again.
usage: python3 -I tools/assets/setup_texture_imports.py"""
import glob, json, os, re

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
MODEL_SIZE_LIMIT = 2048
FOLDERS = ["assets/third_party/polyhaven", "assets/third_party/ambientcg", "assets/textures", "assets/models"]


def set_param(text, key, value):
    pattern = re.compile(r"^%s=.*$" % re.escape(key), re.M)
    if pattern.search(text):
        return pattern.sub(f"{key}={value}", text)
    return text.replace("[params]\n", f"[params]\n\n{key}={value}", 1) if False else text + f"{key}={value}\n"


# Images that some glTF model uses as its normal map (their names do not say so).
gltf_normals = set()
for gltf in glob.glob(os.path.join(ROOT, "assets", "models", "**", "*.gltf"), recursive=True):
    doc = json.load(open(gltf))
    for mat in doc.get("materials", []):
        if "normalTexture" in mat:
            tex = doc["textures"][mat["normalTexture"]["index"]]
            source = tex.get("source", tex.get("extensions", {}).get("EXT_texture_webp", {}).get("source"))
            uri = doc["images"][source].get("uri")
            if uri:
                gltf_normals.add(os.path.normpath(os.path.join(os.path.dirname(gltf), uri)))

for folder in FOLDERS:
    for imp in glob.glob(os.path.join(ROOT, folder, "**", "*.import"), recursive=True):
        src = imp[:-len(".import")]
        if not src.lower().endswith((".jpg", ".png", ".webp")):
            continue
        name = os.path.basename(src).lower()
        text = open(imp).read()
        if 'importer="texture"' not in text:
            continue
        new = set_param(text, "compress/mode", "2")
        new = set_param(new, "mipmaps/generate", "true")
        new = set_param(new, "detect_3d/compress_to", "0")
        is_normal = ("_normal" in name and "_normal_rough" not in name) or os.path.normpath(src) in gltf_normals
        new = set_param(new, "compress/normal_map", "1" if is_normal else "2")
        if os.path.relpath(src, ROOT).startswith("assets/models" + os.sep):
            new = set_param(new, "process/size_limit", str(MODEL_SIZE_LIMIT))
        if name.endswith("_roughness.jpg"):
            new = set_param(new, "roughness/mode", "2")  # red channel
        if new != text:
            open(imp, "w").write(new)
            print("set", os.path.relpath(imp, ROOT))
