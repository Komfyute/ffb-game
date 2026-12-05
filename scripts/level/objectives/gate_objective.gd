class_name GateObjective
extends LevelObjective
## Drive through a series of gates in order. Each gate sits at a route distance
## and a lateral offset; it counts when the car crosses its distance with the
## car centre inside the gate's width. Offsetting the gates left and right makes
## a slalom; one wide gate at the end of a road makes "reach this point".

## Route distance of each gate (m), ascending.
@export var gate_s: PackedFloat32Array = PackedFloat32Array()
## Lateral offset of each gate centre (m, right positive). Missing entries = 0.
@export var gate_lateral: PackedFloat32Array = PackedFloat32Array()
## Opening width of every gate (m).
@export var gate_width: float = 6.0
## Missing a gate fails the attempt; otherwise it costs `miss_penalty` points.
@export var miss_fails: bool = true
@export var miss_penalty: float = 15.0
## Build the visible arches.
@export var show_gates: bool = true
@export var gate_color: Color = Color(1.0, 0.72, 0.12)

var passed: int = 0
var missed: int = 0
var _arches: Array[Node3D] = []


func start(runner: LevelRunner) -> void:
	passed = 0
	missed = 0
	if show_gates:
		_build_arches(runner)


func update(runner: LevelRunner, _delta: float) -> Status:
	while passed + missed < gate_s.size() and runner.car_s() >= gate_s[passed + missed]:
		var index: int = passed + missed
		var offset: float = runner.car_lateral() - _lateral(index)
		if absf(offset) <= gate_width * 0.5:
			passed += 1
			_mark(index, Color(0.3, 0.85, 0.4))
		else:
			missed += 1
			_mark(index, Color(0.9, 0.25, 0.2))
			if miss_fails:
				return fail("게이트를 놓쳤습니다")
			runner.say("게이트를 놓쳤습니다", "warning", 2.0)
	if passed + missed >= gate_s.size():
		_clear_arches()
		return Status.DONE
	return Status.RUNNING


func progress_text(_runner: LevelRunner) -> String:
	return "게이트 %d / %d" % [passed, gate_s.size()]


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	var lines := PackedStringArray()
	if gate_s.size() > 1:
		lines.append("게이트        %d / %d" % [passed, gate_s.size()])
	return lines


func penalty_points() -> float:
	return 0.0 if miss_fails else missed * miss_penalty


func _lateral(index: int) -> float:
	return gate_lateral[index] if index < gate_lateral.size() else 0.0


func _build_arches(runner: LevelRunner) -> void:
	_clear_arches()
	var material := StandardMaterial3D.new()
	material.albedo_color = gate_color
	material.emission_enabled = true
	material.emission = gate_color
	material.emission_energy_multiplier = 0.5
	for i in gate_s.size():
		var frame: Transform3D = runner.route_frame(gate_s[i], _lateral(i))
		var arch := Node3D.new()
		arch.name = "Gate%d" % i
		runner.props_root().add_child(arch)
		arch.global_transform = frame
		var half: float = gate_width * 0.5
		_bar(arch, Vector3(half, 1.6, 0.0), Vector3(0.14, 3.2, 0.14), material)
		_bar(arch, Vector3(-half, 1.6, 0.0), Vector3(0.14, 3.2, 0.14), material)
		_bar(arch, Vector3(0.0, 3.2, 0.0), Vector3(gate_width + 0.14, 0.14, 0.14), material)
		_arches.append(arch)


func _bar(parent: Node3D, pos: Vector3, size: Vector3, material: Material) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = material
	mesh.position = pos
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh)


func _mark(index: int, color: Color) -> void:
	if index >= _arches.size() or not is_instance_valid(_arches[index]):
		return
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 0.4
	for child in _arches[index].get_children():
		if child is MeshInstance3D:
			child.material_override = material


func _clear_arches() -> void:
	for arch in _arches:
		if is_instance_valid(arch):
			arch.queue_free()
	_arches.clear()
