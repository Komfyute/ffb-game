class_name ResourceUtil
extends RefCounted
## Small helpers for data-driven content folders.


## Paths of the .tres/.res files in a folder (and its subfolders), sorted. Works
## in exported builds, where resources are listed with a .remap suffix.
static func list_resources(folder: String) -> PackedStringArray:
	var out := PackedStringArray()
	_collect(folder, out)
	out.sort()
	return out


static func _collect(folder: String, out: PackedStringArray) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	for sub in dir.get_directories():
		_collect(folder.path_join(sub), out)
	for file in dir.get_files():
		var name: String = file.trim_suffix(".remap")
		if name.ends_with(".tres") or name.ends_with(".res"):
			var path: String = folder.path_join(name)
			if not out.has(path):
				out.append(path)
