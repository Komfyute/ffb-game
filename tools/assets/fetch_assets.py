"""Download the third-party assets listed in manifest.json into
assets/third_party/<source>/<name>/ and write assets/third_party/CREDITS.md.
Re-running skips what is already there.  usage: python3 -I tools/assets/fetch_assets.py"""
import io, json, os, sys, urllib.request, zipfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(ROOT, "assets", "third_party")
UA = {"User-Agent": "ffb-game-asset-fetch/1.0"}
credits = []


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
        return r.read()


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)


def done(folder):
    return os.path.isdir(folder) and any(not n.startswith(".") for n in os.listdir(folder))


def ph_texture(name, asset, res):
    folder = os.path.join(OUT, "polyhaven", name)
    credits.append(f"| {name} | Poly Haven texture `{asset}` | CC0 | https://polyhaven.com/a/{asset} |")
    if done(folder):
        return
    files = json.loads(get(f"https://api.polyhaven.com/files/{asset}"))
    for key, suffix in [("Diffuse", "albedo"), ("nor_gl", "normal"), ("Rough", "roughness"), ("AO", "ao"), ("Displacement", "height")]:
        if key in files:
            save(os.path.join(folder, f"{name}_{suffix}.jpg"), get(files[key][res]["jpg"]["url"]))


def ph_hdri(name, asset, res):
    folder = os.path.join(OUT, "polyhaven", name)
    credits.append(f"| {name} | Poly Haven HDRI `{asset}` | CC0 | https://polyhaven.com/a/{asset} |")
    if done(folder):
        return
    files = json.loads(get(f"https://api.polyhaven.com/files/{asset}"))
    save(os.path.join(folder, f"{name}.hdr"), get(files["hdri"][res]["hdr"]["url"]))


def ph_model(name, asset, res):
    folder = os.path.join(OUT, "polyhaven", name)
    credits.append(f"| {name} | Poly Haven model `{asset}` | CC0 | https://polyhaven.com/a/{asset} |")
    if done(folder):
        return
    gltf = json.loads(get(f"https://api.polyhaven.com/files/{asset}"))["gltf"][res]["gltf"]
    save(os.path.join(folder, f"{asset}.gltf"), get(gltf["url"]))
    for rel, info in gltf.get("include", {}).items():
        save(os.path.join(folder, rel), get(info["url"]))


def acg_material(name, asset, res):
    folder = os.path.join(OUT, "ambientcg", name)
    credits.append(f"| {name} | ambientCG `{asset}` | CC0 | https://ambientcg.com/view?id={asset} |")
    if done(folder):
        return
    archive = zipfile.ZipFile(io.BytesIO(get(f"https://ambientcg.com/get?file={asset}_{res}.zip")))
    rename = {"Color": "albedo", "NormalGL": "normal", "Roughness": "roughness", "AmbientOcclusion": "ao", "Displacement": "height", "Opacity": "opacity", "Metalness": "metallic"}
    for member in archive.namelist():
        stem, ext = os.path.splitext(member)
        kind = stem.rsplit("_", 1)[-1]
        if ext.lower() == ".jpg" and kind in rename:
            save(os.path.join(folder, f"{name}_{rename[kind]}.jpg"), archive.read(member))


def bk_model(name, asset_id):
    folder = os.path.join(OUT, "blendkit", name)
    meta = json.loads(get(f"https://www.blenderkit.com/api/v1/assets/{asset_id}/"))
    title = meta.get("name", asset_id)
    author = (meta.get("author") or {}).get("fullName", "?")
    license_name = {"royalty_free": "BlendKit Royalty Free", "cc_zero": "CC0"}.get(meta.get("license"), meta.get("license", "?"))
    credits.append(f"| {name} | BlendKit \"{title}\" by {author} | {license_name} | https://www.blenderkit.com/asset-gallery-detail/{asset_id}/ |")
    if done(folder):
        return
    godot = [f for f in meta.get("files", []) if f.get("fileType") == "gltf_godot"]
    if not godot:
        print(f"  ! {name}: no Godot glTF", file=sys.stderr)
        return
    target = json.loads(get(godot[0]["downloadUrl"] + "?scene_uuid=00000000-0000-0000-0000-000000000000"))["filePath"]
    save(os.path.join(folder, f"{name}.glb"), get(target))


def bk_blend(name, asset_id):
    """The author's original .blend, for models whose BlendKit glTF bake is
    broken (tools/assets/optimize.py builds those from it)."""
    folder = os.path.join(OUT, "blendkit", name, "original")
    if done(folder):
        return
    meta = json.loads(get(f"https://www.blenderkit.com/api/v1/assets/{asset_id}/"))
    blend = [f for f in meta.get("files", []) if f.get("fileType") == "blend"]
    if not blend:
        print(f"  ! {name}: no .blend", file=sys.stderr)
        return
    target = json.loads(get(blend[0]["downloadUrl"] + "?scene_uuid=00000000-0000-0000-0000-000000000000"))["filePath"]
    save(os.path.join(folder, f"{name}.blend"), get(target))
    save(os.path.join(folder, ".gdignore"), b"")


def main():
    manifest = json.load(open(os.path.join(os.path.dirname(__file__), "manifest.json")))
    jobs = [
        ("polyhaven_textures", ph_texture), ("ambientcg_materials", acg_material),
        ("polyhaven_hdris", ph_hdri), ("polyhaven_models", ph_model),
    ]
    for section, fn in jobs:
        entries = manifest[section]
        res = entries.get("_resolution")
        for name, asset in entries.items():
            if name.startswith("_"):
                continue
            print(f"{section}: {name}", flush=True)
            fn(name, asset, res)
    for name, asset in manifest["blendkit_models"].items():
        print(f"blendkit: {name}", flush=True)
        bk_model(name, asset)
    for name in manifest.get("blendkit_blends", []):
        print(f"blendkit .blend: {name}", flush=True)
        bk_blend(name, manifest["blendkit_models"][name])
    lines = ["# Third-party assets", "", "Fetched by `tools/assets/fetch_assets.py` from `tools/assets/manifest.json`.", "",
             "| Name | Asset | License | Source |", "|---|---|---|---|"] + credits
    save(os.path.join(OUT, "CREDITS.md"), ("\n".join(lines) + "\n").encode())


main()
import glob, subprocess
subprocess.run([sys.executable, "-I", os.path.join(os.path.dirname(__file__), "patch_glb_webp.py")] + glob.glob(os.path.join(OUT, "blendkit", "*", "*.glb")))
