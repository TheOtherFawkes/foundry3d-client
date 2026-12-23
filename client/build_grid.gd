extends MeshInstance3D
# The see-through grid at the height the GM builds on (Scene mode, only on the GM's
# screen; the Grid switch on the bottom line). The strong lines are the edges of the
# floor squares; the faint ones the Segment size, where rooms, walls and stairs snap.
# One flat square under the camera whose shader works out the lines, so it has no edge
# in sight and costs one draw call. Walls and floors hide it as they hide each other.

const LIFT := 0.04  # above a floor's own thickness and what is painted on it

const SHADER := "shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never, fog_disabled, skip_vertex_transform;
uniform float snap = 0.5;
uniform vec2 middle;
uniform float reach = 40.0;
varying vec2 at;

void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	at = w.xz;
	VERTEX = (VIEW_MATRIX * vec4(w, 1.0)).xyz;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

// 1 on a line of a grid with lines at whole numbers, `wide` pixels; fades where lines get too close.
float lines(vec2 p, float wide) {
	vec2 px = max(fwidth(p), vec2(0.00001));
	vec2 far = abs(fract(p - 0.5) - 0.5) / px;
	vec2 on = (1.0 - smoothstep(wide * 0.5, wide * 0.5 + 1.0, far)) * (1.0 - smoothstep(0.12, 0.4, px));
	return max(on.x, on.y);
}

void fragment() {
	float strong = lines(at + 0.5, 1.0);
	float faint = lines(at / snap, 0.6);
	ALBEDO = vec3(0.62, 0.85, 1.0);
	ALPHA = max(strong * 0.32, faint * 0.13) * (1.0 - smoothstep(reach * 0.5, reach, distance(at, middle)));
}
"

var dm                         # dm_mode.gd
var _mat := ShaderMaterial.new()


func setup(owner_dm) -> void:
	dm = owner_dm
	mesh = PlaneMesh.new()
	(mesh as PlaneMesh).size = Vector2(2, 2)
	_mat.shader = Shader.new()
	_mat.shader.code = SHADER
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visible = false


func _process(_delta: float) -> void:
	visible = dm.active and dm.edit_mode and dm.grid_button.button_pressed
	if not visible:
		return
	var reach: float = maxf(20.0, dm.camera.position.distance_to(dm.focus) * 3.0)
	position = Vector3(dm.focus.x, dm.view.edit_level + LIFT, dm.focus.z)
	scale = Vector3(reach, 1.0, reach)
	_mat.set_shader_parameter("snap", maxf(dm.builder.seg_spin.value, 0.01))
	_mat.set_shader_parameter("middle", Vector2(dm.focus.x, dm.focus.z))
	_mat.set_shader_parameter("reach", reach)
