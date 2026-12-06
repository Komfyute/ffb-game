class_name LapRecords
extends RefCounted
## The best lap times of each time-trial level (top ten, fastest first),
## kept in user://lap_records.cfg. Each entry: time (s), car name, weather name,
## date ("YYYY-MM-DD").

const PATH := "user://lap_records.cfg"
const KEEP := 10

var path: String = PATH
var _config := ConfigFile.new()


func _init(file_path: String = PATH) -> void:
	path = file_path
	_config.load(path)


## The level's records, fastest first.
func top(level_id: String) -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	list.assign(_config.get_value(level_id, "laps", []))
	return list


## Adds a lap; returns its rank (1 = best) or 0 when it is not in the top ten.
func add(level_id: String, time: float, car: String, weather: String) -> int:
	var list: Array[Dictionary] = top(level_id)
	var entry := {"time": time, "car": car, "weather": weather, "date": Time.get_date_string_from_system()}
	var rank: int = list.size()
	for i in list.size():
		if time < float(list[i].time):
			rank = i
			break
	if rank >= KEEP:
		return 0
	list.insert(rank, entry)
	list.resize(mini(list.size(), KEEP))
	_config.set_value(level_id, "laps", list)
	_config.save(path)
	return rank + 1


## "1:23.456"
static func format_time(seconds: float) -> String:
	var ms: int = roundi(seconds * 1000.0)
	return "%d:%02d.%03d" % [ms / 60000, (ms / 1000) % 60, ms % 1000]
