"""Give glTF textures that only reference EXT_texture_webp a plain `source` too,
so Godot's importer (which requires it) loads the WebP image.
usage: python3 -I patch_glb_webp.py file.glb ..."""
import json, struct, sys

for path in sys.argv[1:]:
    data = open(path, "rb").read()
    json_len = struct.unpack("<I", data[12:16])[0]
    doc = json.loads(data[20:20 + json_len])
    patched = 0
    for tex in doc.get("textures", []):
        webp = tex.get("extensions", {}).get("EXT_texture_webp")
        if "source" not in tex and webp is not None:
            tex["source"] = webp["source"]
            patched += 1
    if not patched:
        continue
    doc["extensionsRequired"] = [e for e in doc.get("extensionsRequired", []) if e != "EXT_texture_webp"]
    if not doc["extensionsRequired"]:
        del doc["extensionsRequired"]
    blob = json.dumps(doc, separators=(",", ":")).encode()
    blob += b" " * ((4 - len(blob) % 4) % 4)
    rest = data[20 + json_len:]
    out = data[:8] + struct.pack("<I", 12 + 8 + len(blob) + len(rest)) + struct.pack("<I", len(blob)) + b"JSON" + blob + rest
    open(path, "wb").write(out)
    print(f"{path}: {patched} textures patched")
