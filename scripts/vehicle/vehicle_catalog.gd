class_name VehicleCatalog
extends RefCounted
## Every VehiclePreset in res://resources/vehicles, sorted by `order`. Drop a new
## .tres file there and it shows up in the menus.

const FOLDER := "res://resources/vehicles"


static func all() -> Array[VehiclePreset]:
	var presets: Array[VehiclePreset] = []
	for path in ResourceUtil.list_resources(FOLDER):
		var preset := load(path) as VehiclePreset
		if preset != null:
			presets.append(preset)
	presets.sort_custom(func(a: VehiclePreset, b: VehiclePreset) -> bool:
		return a.order < b.order if a.order != b.order else a.id < b.id
	)
	return presets


static func find(id: String) -> VehiclePreset:
	for preset in all():
		if preset.id == id:
			return preset
	return null
