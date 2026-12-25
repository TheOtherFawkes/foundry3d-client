extends RefCounted

const Models := preload("res://models.gd")

const RING_MOST := 8.0         # squares

# The player's ring, laid over whatever ground is really there (as brush_marker.gd does): every
# point that is as far from the feet as the weapon reaches, up and down hill too. Not on walls
# and bodies. In a box around the ring, so that no more of the screen than that is looked at.
const GROUND_RING := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec4 color : source_color;
uniform float far;
uniform float width;
uniform bool uneven = false;
uniform float fars[180];  // uneven: how far in each direction (hard_ground.gd reach)
varying flat vec3 feet;
void vertex() {
	feet = MODEL_MATRIX[3].xyz;
}
void fragment() {
	vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, textureLod(depth_tex, SCREEN_UV, 0.0).r) * 2.0 - 1.0, 1.0);
	vec3 p = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec3 n = normalize(cross(dFdx(p), dFdy(p)));
	vec3 off = p - feet;
	float d = length(off);
	float to = far;
	float wide = width;
	if (uneven) {
		float at = fract(atan(off.z, off.x) / TAU + 1.0) * 180.0;
		int i = int(at) % 180;
		float a0 = fars[i];
		float a1 = fars[(i + 1) % 180];
		to = mix(a0, a1, fract(at));
		wide *= sqrt(1.0 + pow((a1 - a0) / (TAU / 180.0 * max(d, 0.05)), 2.0)); // where it runs outwards it stays as thick
	}
	float soft = fwidth(d);
	float a = smoothstep(to - wide - soft, to - wide, d) * (1.0 - smoothstep(to, to + soft, d));
	if (a <= 0.0 || abs(n.y) < 0.35 || abs(off.y) > 0.6 * length(off.xz) + 0.1) {
		discard;
	}
	ALBEDO = color.rgb;
	ALPHA = color.a * a;
}
"""

# How far something reaches and whether a target is within it. The distances and
# the words come from the game system's rules (rules-bot "range"): this only
# measures, compares and draws. The rules decide again when it is really used.
# They count in squares; what people read is in metres.
#   range: {bands: [{to: squares, label, ok?, dr?}], sight, tooFar, blocked}, or empty = no limit


# {ok, text} for a target at this distance (squares) with (los) or without a clear line.
# Distances count to a tenth of a square, and line() shows what counted.
static func judge(reach, dist: float, los: bool) -> Dictionary:
	var words := {"ok": true, "text": ""}
	if reach is Dictionary and not (reach as Dictionary).is_empty():
		if bool(reach.get("sight", false)) and not los:
			return {"ok": false, "text": str(reach.get("blocked", ""))}
		var bands: Array = reach.get("bands", [])
		if not bands.is_empty():
			words = {"ok": false, "text": str(reach.get("tooFar", ""))}
		for b in bands:
			if roundf(dist * 10.0) / 10.0 <= float(b.get("to", 0)):
				words = {"ok": bool(b.get("ok", true)), "text": str(b.get("label", ""))}
				break
	return words


# How far the player's own ring for it goes, or 0 for none. At a bow's range it would only be
# a line on the horizon (it was taken for the border of the map), so beyond RING_MOST there is
# none, unless the rules say so themselves ("ring": true or false).
static func ring_of(reach) -> float:
	var far := farthest(reach)
	return far if far > 0.0 and bool((reach as Dictionary).get("ring", far <= RING_MOST)) else 0.0


# The farthest it can be used from, or 0 when there is no limit.
static func farthest(reach) -> float:
	var far := 0.0
	if reach is Dictionary:
		for b in reach.get("bands", []):
			if bool(b.get("ok", true)):
				far = maxf(far, float(b.get("to", 0)))
	return far


# "Goblin: 4.8 m. Too far (Sword)": dist is in squares, shown in metres at the scene's scale.
static func line(who: String, what: String, dist: float, verdict: Dictionary) -> String:
	return "%s: %s m" % [who, metres(roundf(dist * 10.0) / 10.0)] + ("" if verdict["text"] == "" else ". %s" % verdict["text"]) + ("" if what == "" else " (%s)" % what)


# Squares as metres, without needless zeros: "1.5", "1.65", "12.3".
static func metres(squares: float) -> String:
	var m := squares * Models.SQUARE
	return String.num(m, 2 if m < 9.995 else 1)


static func color(verdict: Dictionary) -> Color:
	return Color(0.6, 1.0, 0.6) if verdict["ok"] else Color(1.0, 0.6, 0.45)


# A thin ring on the ground, set to a size with size_ring().
static func make_ring() -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.rings = 64
	mesh.ring_segments = 4
	ring.mesh = mesh
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.3, 0.2, 0.9)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring.material_override = m
	ring.visible = false
	return ring


# Shows the ring around `at`, or hides it when there is no limit to show.
static func size_ring(ring: MeshInstance3D, at: Vector3, far: float, width := 0.05) -> void:
	ring.visible = far > 0.0
	if not ring.visible:
		return
	var mesh := ring.mesh as TorusMesh
	if absf(mesh.outer_radius - far) > 0.005:
		mesh.outer_radius = far
		mesh.inner_radius = maxf(far - width, 0.005)
	ring.position = at + Vector3(0, 0.05, 0)


# The player's own ring (GROUND_RING).
static func make_ground_ring() -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	ring.mesh = BoxMesh.new()
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = GROUND_RING
	ring.material_override = m
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.visible = false
	return ring


# Around these feet, far and width in squares; far 0 = hidden. fars: not as far in every direction (hard_ground.gd reach).
static func lay_ground_ring(ring: MeshInstance3D, feet: Vector3, far: float, width: float, tint: Color, fars := PackedFloat32Array()) -> void:
	ring.visible = far > 0.0
	if not ring.visible:
		return
	for f in fars:
		far = maxf(far, f)
	var out := (far + 0.1) * 2.0
	(ring.mesh as BoxMesh).size = Vector3(out, far * 1.1 + 0.2, out)
	var m := ring.material_override as ShaderMaterial
	m.set_shader_parameter("far", far)
	m.set_shader_parameter("uneven", not fars.is_empty())
	if not fars.is_empty():
		m.set_shader_parameter("fars", fars)
	m.set_shader_parameter("width", minf(width, far))
	m.set_shader_parameter("color", tint)
	ring.position = feet
