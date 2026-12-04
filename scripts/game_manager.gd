extends Node
## Scene router for the driving-lesson flow. The menu asks Game to start a
## scenario; Game spawns its world, applies the car setup and road surface, adds
## the scenario overlay, and swaps the scene. It also returns to the menu.

const MENU_SCENE_PATH := "res://scenes/menu/main_menu.tscn"

var current_scenario: Scenario = null
var current_preset: VehiclePreset = null


## Loads a scenario's world, applies the preset/surface to the car before it
## enters the tree, adds the gradeable lesson (if any) and the overlay, then
## swaps it in.
func start_scenario(scenario: Scenario, preset: VehiclePreset = null) -> void:
	if scenario == null or scenario.world_scene == null:
		push_error("Game.start_scenario: scenario or world scene is missing")
		return
	var preset_to_use: VehiclePreset = preset if preset != null else scenario.vehicle_preset
	var world: Node = scenario.world_scene.instantiate()
	var car: Car = _find_car(world)
	if car != null:
		if preset_to_use != null:
			preset_to_use.apply_to(car)
		if scenario.surface != null:
			scenario.surface.apply_to(car)

	var overlay := ScenarioOverlay.new()
	overlay.scenario = scenario
	overlay.car = car
	overlay.menu_requested.connect(go_to_menu)
	overlay.restart_requested.connect(restart_scenario)

	# Gradeable objective: the runner is a child of the world, so it is freed and
	# rebuilt with the scene on retry. It finds the centreline in the world.
	var runner: LessonRunner = null
	if scenario.course != null and scenario.course.kind != Course.Kind.NONE and car != null:
		var centerline: Path3D = _find_centerline(world)
		if centerline != null:
			runner = LessonRunner.new()
			runner.car = car
			runner.path = centerline
			runner.course = scenario.course
	overlay.lesson = runner

	current_scenario = scenario
	current_preset = preset_to_use
	world.add_child(overlay)
	if runner != null:
		world.add_child(runner)
	_swap_scene(world)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Reloads the current scenario with the same car setup (retry).
func restart_scenario() -> void:
	if current_scenario != null:
		start_scenario(current_scenario, current_preset)


func go_to_menu() -> void:
	var menu: Node = (load(MENU_SCENE_PATH) as PackedScene).instantiate()
	current_scenario = null
	current_preset = null
	_swap_scene(menu)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _swap_scene(scene: Node) -> void:
	# Deferred so it is safe to call from a button press or during startup.
	_do_swap.call_deferred(scene)


func _do_swap(scene: Node) -> void:
	var old_scene: Node = get_tree().current_scene
	get_tree().root.add_child(scene)
	get_tree().current_scene = scene
	if old_scene != null:
		old_scene.queue_free()


func _find_car(node: Node) -> Car:
	if node is Car:
		return node
	for child in node.get_children():
		var found: Car = _find_car(child)
		if found != null:
			return found
	return null


func _find_centerline(node: Node) -> Path3D:
	if node is Path3D:
		return node
	for child in node.get_children():
		var found: Path3D = _find_centerline(child)
		if found != null:
			return found
	return null