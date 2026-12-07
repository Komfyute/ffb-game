class_name GateObjective
extends LevelObjective
## Drive through a series of gates in order. Each gate sits at a route distance
## and a lateral offset; it counts when the car crosses its distance with the
## car centre inside the gate's width; missing one fails the attempt.
## Offsetting the gates left and right makes a slalom; one wide gate at the end
## of a road makes "reach this point".

## Route distance of each gate (m), ascending.
@export var gate_s: PackedFloat32Array = PackedFloat32Array()
## Lateral offset of each gate centre (m, right positive). Missing entries = 0.
@export var gate_lateral: PackedFloat32Array = PackedFloat32Array()
## Opening width of every gate (m).
@export var gate_width: float = 6.0

const GATE_COLOR := Color(1.0, 0.72, 0.12)

var passed: int = 0
var _arches: Array[Node3D] = []


func start(runner: LevelRunner) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = GATE_COLOR
	material.emission_enabled = true
	material.emission = GATE_COLOR
	material.emission_energy_multiplier = 0.5
	for i in gate_s.size():
		var arch := Node3D.new()
		arch.name = "Gate%d" % i
		runner.props.add_child(arch)
		arch.global_transform = runner.route_frame(gate_s[i], _lateral(i))
		var half: float = gate_width * 0.5
		_bar(arch, Vector3(half, 1.6, 0.0), Vector3(0.14, 3.2, 0.14), material)
		_bar(arch, Vector3(-half, 1.6, 0.0), Vector3(0.14, 3.2, 0.14), material)
		_bar(arch, Vector3(0.0, 3.2, 0.0), Vector3(gate_width + 0.14, 0.14, 0.14), material)
		_arches.append(arch)


func update(runner: LevelRunner, _delta: float) -> Status:
	while passed < gate_s.size() and runner.car_s() >= gate_s[passed]:
		if absf(runner.car_lateral() - _lateral(passed)) > gate_width * 0.5:
			_mark(passed, Color(0.9, 0.25, 0.2))
			return fail("게이트를 놓쳤습니다")
		_mark(passed, Color(0.3, 0.85, 0.4))
		passed += 1
	if passed >= gate_s.size():
		for arch in _arches:
			arch.queue_free()
		return Status.DONE
	return Status.RUNNING


func progress_text(_runner: LevelRunner) -> String:
	return "게이트 %d / %d" % [passed, gate_s.size()]


func result_lines(_runner: LevelRunner) -> PackedStringArray:
	var lines := PackedStringArray()
	if gate_s.size() > 1:
		lines.append("게이트        %d / %d" % [passed, gate_s.size()])
	return lines


func _lateral(index: int) -> float:
	return gate_lateral[index] if index < gate_lateral.size() else 0.0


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
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 0.4
	for child in _arches[index].get_children():
		if child is MeshInstance3D:
			child.material_override = material
