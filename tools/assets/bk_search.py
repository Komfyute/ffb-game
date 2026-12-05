"""Search free BlendKit models that have a Godot glTF, printing game-relevant stats.
usage: python3 -I bk_search.py "query words" [max_faces] [count]"""
import json, sys, urllib.parse, urllib.request

query = sys.argv[1]
max_faces = int(sys.argv[2]) if len(sys.argv) > 2 else 60000
count = int(sys.argv[3]) if len(sys.argv) > 3 else 40
url = "https://www.blenderkit.com/api/v1/search/?" + urllib.parse.urlencode(
    {"query": f"asset_type:model is_free:true {query}", "page_size": count})
data = json.load(urllib.request.urlopen(url, timeout=30))
for r in data.get("results", []):
    p = r.get("dictParameters") or {}
    has_godot = any(f.get("fileType") == "gltf_godot" for f in r.get("files", []))
    faces = p.get("faceCount") or 0
    if not has_godot or faces > max_faces:
        continue
    dims = "%.1fx%.1fx%.1f" % (p.get("dimensionX", 0), p.get("dimensionY", 0), p.get("dimensionZ", 0))
    print(f"{r['id']} | {r['name'][:40]:40} | {faces:>7} f | {dims:>16} m | obj {p.get('objectCount')} | tex {p.get('textureCount')} | {p.get('modelStyle')} | {r['license']} | {r['thumbnailMiddleUrl']}")
