"""Split GLB models into .gltf + .bin + image files, so Godot uses the images
in place instead of extracting a second copy of every embedded texture, and
models in one folder that share a texture (the trees) store it once.
The .glb.import settings (and its UIDs) move to the .gltf.import.
usage: python3 -I tools/assets/glb_to_gltf.py assets/models/x/x.glb ..."""
import hashlib, json, os, re, struct, sys

EXT = {"image/png": ".png", "image/jpeg": ".jpg", "image/webp": ".webp"}


def split(glb_path):
    folder = os.path.dirname(glb_path)
    stem = os.path.basename(glb_path)[:-4]
    data = open(glb_path, "rb").read()
    json_len = struct.unpack("<I", data[12:16])[0]
    doc = json.loads(data[20:20 + json_len])
    bin_start = 20 + json_len + 8
    blob = data[bin_start:bin_start + struct.unpack("<I", data[20 + json_len:24 + json_len])[0]]
    views = doc["bufferViews"]
    image_views = {}
    for image in doc.get("images", []):
        if "bufferView" not in image:
            continue
        view = views[image["bufferView"]]
        raw = blob[view.get("byteOffset", 0):view.get("byteOffset", 0) + view["byteLength"]]
        name = re.sub(r"[^A-Za-z0-9_.-]+", "_", image.get("name") or hashlib.sha1(raw).hexdigest()[:8]) + EXT[image["mimeType"]]
        path = os.path.join(folder, name)
        # Same name, different pixels (another model's texture): keep both.
        if os.path.exists(path) and open(path, "rb").read() != raw:
            name = name.replace(".", "_%s." % stem, 1)
            path = os.path.join(folder, name)
        open(path, "wb").write(raw)
        image_views[image["bufferView"]] = True
        del image["bufferView"]
        image["uri"] = name
    # Repack the remaining buffer views (geometry) into the .bin.
    new_blob = bytearray()
    remap = {}
    for i, view in enumerate(views):
        if i in image_views:
            continue
        while len(new_blob) % 4:
            new_blob.append(0)
        start = view.get("byteOffset", 0)
        remap[i] = len(remap)
        view["byteOffset"] = len(new_blob)
        new_blob += blob[start:start + view["byteLength"]]
    doc["bufferViews"] = [v for i, v in enumerate(views) if i in remap]
    for accessor in doc.get("accessors", []):
        if "bufferView" in accessor:
            accessor["bufferView"] = remap[accessor["bufferView"]]
    doc["buffers"] = [{"byteLength": len(new_blob), "uri": stem + ".bin"}]
    open(os.path.join(folder, stem + ".bin"), "wb").write(new_blob)
    json.dump(doc, open(os.path.join(folder, stem + ".gltf"), "w"), separators=(",", ":"))
    imp = glb_path + ".import"
    if os.path.exists(os.path.join(folder, stem + ".gltf.import")):
        pass  # re-export: keep the import settings (and UIDs) already there
    elif os.path.exists(imp):
        text = open(imp).read().replace(stem + ".glb", stem + ".gltf")
        text = re.sub(r'^(path|dest_files)=.*\n', "", text, flags=re.M)
        open(os.path.join(folder, stem + ".gltf.import"), "w").write(text)
    if os.path.exists(imp):
        os.remove(imp)
    os.remove(glb_path)


if __name__ == "__main__":
    for arg in sys.argv[1:]:
        split(arg)
        print("split", arg)
