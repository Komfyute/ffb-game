"""Moves project files and rewrites every reference to them.

usage: python3 -I tools/move_paths.py OLD=NEW [OLD=NEW ...]

OLD and NEW are project-relative paths of files or folders. Each file moves
together with its .uid and .import companions (git mv when tracked), then every
text file of the project (scripts, scenes, resources, import settings, docs)
has "res://OLD" and plain "OLD" path mentions replaced with NEW. Afterwards
run `godot --headless --import` so Godot reimports the moved sources.
"""
import os, subprocess, sys

SKIP_DIRS = {".git", ".godot", "addons", "node_modules", "third_party", "bk_assets"}
TEXT_EXT = {".gd", ".tscn", ".tres", ".import", ".godot", ".gdshader", ".gdshaderinc",
            ".py", ".sh", ".md", ".json", ".mjs", ".cfg", ".txt"}


def tracked(path):
    return subprocess.run(["git", "ls-files", "--error-unmatch", path],
                          capture_output=True).returncode == 0


def move(old, new):
    os.makedirs(os.path.dirname(new) or ".", exist_ok=True)
    if tracked(old):
        subprocess.run(["git", "mv", old, new], check=True)
    else:
        os.rename(old, new)


def move_file(old, new):
    move(old, new)
    for ext in (".uid", ".import"):
        if os.path.exists(old + ext):
            move(old + ext, new + ext)


def text_files():
    for base, dirs, files in os.walk("."):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for f in files:
            if os.path.splitext(f)[1] in TEXT_EXT or f == "project.godot":
                yield os.path.join(base, f)


def main():
    pairs = [a.split("=", 1) for a in sys.argv[1:]]
    for old, new in pairs:
        if os.path.isdir(old):
            move(old, new)
        else:
            move_file(old, new)
    changed = 0
    for path in text_files():
        with open(path, encoding="utf-8", errors="surrogateescape") as fh:
            text = fh.read()
        out = text
        for old, new in pairs:
            out = out.replace("res://" + old, "res://" + new)
            out = out.replace(old, new)
        if out != text:
            with open(path, "w", encoding="utf-8", errors="surrogateescape") as fh:
                fh.write(out)
            changed += 1
    print(f"moved {len(pairs)}, rewrote {changed} files")


if __name__ == "__main__":
    main()
