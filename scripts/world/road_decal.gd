class_name RoadDecal
extends RefCounted
## Flat translucent strips laid on a road along a Path3D: puddle sheen, an ice
## glaze, painted markings for a level. Pure visuals, no collision.

## Lift above the road surface to avoid z-fighting (m).
const LIFT := 0.025


## A strip from from_s to to_s, half_width either side of `lateral`.
static func strip(path: Path3D, from_s: float, to_s: float, lateral: float, half_width: float,
		tint: Color, opacity: float, step: float = 1.0) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count: int = maxi(1, ceili((to_s - from_s) / step))
	var previous_left := Vector3.ZERO
	var previous_right := Vector3.ZERO
	for i in count + 1:
		var s: float = lerpf(from_s, to_s, float(i) / count)
		var frame: Transform3D = RouteTracker.frame_at(path, s, lateral)
		var up := Vector3.UP * LIFT
		var left: Vector3 = frame.origin - frame.basis.x * half_width + up
		var right: Vector3 = frame.origin + frame.basis.x * half_width + up
		if i > 0:
			st.set_normal(Vector3.UP)
			st.add_vertex(previous_left)
			st.add_vertex(previous_right)
			st.add_vertex(right)
			st.add_vertex(previous_left)
			st.add_vertex(right)
			st.add_vertex(left)
		previous_left = left
		previous_right = right
	var mesh := MeshInstance3D.new()
	mesh.mesh = st.commit()
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(tint, clampf(opacity, 0.0, 1.0) * 0.6)
	material.metallic = 0.6
	material.roughness = 0.05
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material_override = material
	return mesh
