@tool
class_name TerrainSurfaces
extends Node
## Tells the SurfaceResolver what each painted Terrain3D texture is to a tyre:
## texture id -> surface key (grass, gravel, dirt, ...). Where two textures are
## blended the one with more weight wins. Place one next to the Terrain3D.

## Surface key where the terrain has no data or the texture is not in `keys`.
const FALLBACK := &"grass"

@export var terrain: Node3D
## Index = Terrain3D texture id; value = surface key looked up in RoadConditions.
@export var keys: Array[StringName] = [&"grass", &"gravel", &"grass", &"gravel", &"gravel"]


func _enter_tree() -> void:
	if not Engine.is_editor_hint():
		SurfaceResolver.terrain_surfaces = self


func _exit_tree() -> void:
	if SurfaceResolver.terrain_surfaces == self:
		SurfaceResolver.terrain_surfaces = null


## True when `collider` is this terrain (or a node under it).
func owns(collider: Object) -> bool:
	if terrain == null or not (collider is Node):
		return false
	return collider == terrain or terrain.is_ancestor_of(collider)


func key_at(point: Vector3) -> StringName:
	var data: Object = terrain.get(&"data")
	if data == null:
		return FALLBACK
	# x = base id, y = overlay id, z = overlay blend (0..1).
	var ids: Vector3 = data.call(&"get_texture_id", point)
	var id: int = int(ids.y) if ids.z > 0.5 else int(ids.x)
	return keys[id] if id >= 0 and id < keys.size() else FALLBACK
