class_name LevelCatalog
extends RefCounted
## Every Level in res://resources/levels, grouped by category in a fixed order
## and sorted inside each category. Drop a new .tres there to add a level.

const FOLDER := "res://resources/levels"
const CONDITIONS_FOLDER := "res://resources/conditions"
## Category display order; unknown categories follow in name order.
const CATEGORY_ORDER := ["기초", "노면", "돌발 상황", "교통", "자유 주행", "타임 트라이얼"]


static func all() -> Array[Level]:
	var levels: Array[Level] = []
	for path in ResourceUtil.list_resources(FOLDER):
		var level := load(path) as Level
		if level == null:
			push_warning("LevelCatalog: %s is not a Level" % path)
			continue
		var problems: PackedStringArray = level.validate()
		if not problems.is_empty():
			push_error("LevelCatalog: %s skipped: %s" % [path, ", ".join(problems)])
			continue
		levels.append(level)
	levels.sort_custom(func(a: Level, b: Level) -> bool:
		var ca: int = _category_rank(a.category)
		var cb: int = _category_rank(b.category)
		if ca != cb:
			return ca < cb
		if a.category != b.category:
			return a.category < b.category
		return a.order < b.order if a.order != b.order else a.id < b.id
	)
	return levels


static func categories(levels: Array[Level]) -> PackedStringArray:
	var out := PackedStringArray()
	for level in levels:
		if not out.has(level.category):
			out.append(level.category)
	return out


static func conditions() -> Array[RoadConditions]:
	var list: Array[RoadConditions] = []
	for path in ResourceUtil.list_resources(CONDITIONS_FOLDER):
		var c := load(path) as RoadConditions
		if c != null:
			list.append(c)
	var order := ["dry", "wet", "snow", "black_ice"]
	list.sort_custom(func(a: RoadConditions, b: RoadConditions) -> bool:
		var ia: int = order.find(a.id) if order.has(a.id) else 99
		var ib: int = order.find(b.id) if order.has(b.id) else 99
		return ia < ib if ia != ib else a.id < b.id
	)
	return list


static func _category_rank(category: String) -> int:
	var index: int = CATEGORY_ORDER.find(category)
	return index if index >= 0 else CATEGORY_ORDER.size()
