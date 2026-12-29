extends Node3D
# Difficult ground (view.hard): areas in which a metre uses up more than a metre of a turn's movement. The rules bot
# counts it (rules-bot/ground.js). This draws the areas this computer knows of, and works out how far one gets over
# them. A player's computer only ever gets those the GM shows ("ground" from the bot); the GM's has all of them.

const RAYS := 180              # directions reach() looks in; the same in reach.gd's shader
const NEAR := 1.2              # as in ground.js: this far up or down still counts as on it

# Whatever ground the camera sees inside a square gets stripes, and an edge where the area ends.
const CODE := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
varying flat vec3 middle;
varying flat vec4 ends;
varying flat vec4 tint;
void vertex() {
	middle = MODEL_MATRIX[3].xyz;
	ends = INSTANCE_CUSTOM;
	tint = COLOR;
}
void fragment() {
	vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, textureLod(depth_tex, SCREEN_UV, 0.0).r) * 2.0 - 1.0, 1.0);
	vec3 p = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec3 n = normalize(cross(dFdx(p), dFdy(p)));
	vec3 off = p - middle;
	if (abs(off.x) > 0.5 || abs(off.z) > 0.5 || abs(off.y) > 0.7 || abs(n.y) < 0.35) {
		discard;
	}
	float s = fract((p.x + p.z) * 1.5);
	float soft = clamp(fwidth(p.x + p.z) * 1.5, 0.001, 0.5);
	float a = 0.12 + 0.3 * smoothstep(0.36 - soft, 0.36, s) * (1.0 - smoothstep(0.64, 0.64 + soft, s));
	vec4 gap = vec4(0.5 - off.x, 0.5 - off.z, 0.5 + off.x, 0.5 + off.z);
	vec4 edge = ends * (1.0 - step(vec4(0.05), gap));
	a = max(a, 0.75 * max(max(edge.x, edge.y), max(edge.z, edge.w)));
	ALBEDO = tint.rgb;
	ALPHA = a * tint.a;
}
"""
const SHOWN := Color(0.85, 0.55, 0.15)
const HIDDEN := Color(0.65, 0.35, 0.95)   # only the GM sees these

var map := {}                  # Vector2i square -> [[factor, height, on the ground storey], ...]
var box := Rect2()             # around all of them
var rev := 0                   # changes with every other list
var _mesh := MultiMeshInstance3D.new()


func _init() -> void:
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = CODE
	_mesh.material_override = m
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh.multimesh = MultiMesh.new()
	_mesh.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_mesh.multimesh.use_colors = true
	_mesh.multimesh.use_custom_data = true
	_mesh.multimesh.mesh = BoxMesh.new()
	(_mesh.multimesh.mesh as BoxMesh).size = Vector3(1, 1.4, 1)
	add_child(_mesh)


# areas: [{f, y, cells: [[x, z, height?]], show}] as in ground.js.
func set_areas(areas: Array) -> void:
	map = {}
	box = Rect2()
	rev += 1
	var draw: Array = []  # [place, edges, color]
	for a in areas:
		if not a is Dictionary or not a.get("cells") is Array:
			continue
		var y := float(a.get("y", 0.0))
		var own := {}
		for c in a["cells"]:
			if c is Array and c.size() >= 2:
				own[Vector2i(int(c[0]), int(c[1]))] = float(c[2]) if c.size() > 2 else y
		for c: Vector2i in own:
			var r := Rect2(Vector2(c) - Vector2(0.5, 0.5), Vector2.ONE)
			box = r if map.is_empty() else box.merge(r)
			if not map.has(c):
				map[c] = []
			map[c].append([float(a.get("f", 1.0)), own[c], absf(y) < 0.01])
			var ends := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)].map(func(d): return 0.0 if own.has(c + d) else 1.0)
			draw.append([Vector3(c.x, own[c], c.y), Color(ends[0], ends[1], ends[2], ends[3]), SHOWN if bool(a.get("show", false)) else HIDDEN])
	var mm := _mesh.multimesh
	mm.instance_count = draw.size()
	for i in draw.size():
		mm.set_instance_transform(i, Transform3D(Basis(), draw[i][0]))
		mm.set_instance_custom_data(i, draw[i][1])
		mm.set_instance_color(i, draw[i][2])
	_mesh.visible = not draw.is_empty()


# How many metres one metre uses up here (ground.js factor()).
func factor(at: Vector3) -> float:
	return _factor(Vector2i(roundi(at.x), roundi(at.z)), at.y, NEAR, NEAR) if not map.is_empty() else 1.0


func _factor(c: Vector2i, y: float, near: float, near_ground: float) -> float:
	var f := -1.0
	for a in map.get(c, []):
		if absf(a[1] - y) <= (near_ground if a[2] else near):
			f = maxf(f, a[0])
	return f if f >= 0.0 else 1.0


# How far one gets from here in each of RAYS directions with so much movement left, straight on over the areas
# (walls don't count, as with the plain circle). Empty = the same everywhere: `left`.
func reach(at: Vector3, left: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var from := Vector2(at.x, at.z)
	if map.is_empty() or left <= 0.0:
		return out
	var far := (from - box.get_center()).abs() - box.size / 2.0
	if maxf(far.x, far.y) >= left:
		return out
	out.resize(RAYS)
	for i in RAYS:
		var dir := Vector2.from_angle(TAU * i / RAYS)
		var c := Vector2i(roundi(from.x), roundi(from.y))
		var step := Vector2i(1 if dir.x > 0.0 else -1, 1 if dir.y > 0.0 else -1)
		var gone := 0.0
		var have := left
		while have > 0.0:
			# To where the ray leaves this square.
			var tx := (c.x + step.x * 0.5 - from.x) / dir.x if absf(dir.x) > 0.00001 else INF
			var tz := (c.y + step.y * 0.5 - from.y) / dir.y if absf(dir.y) > 0.00001 else INF
			var next := maxf(minf(tx, tz), gone)
			var f := _factor(c, at.y, NEAR, NEAR + 0.6 * gone)
			if (next - gone) * f >= have:
				gone += have / f
				break
			have -= (next - gone) * f
			gone = next
			if tx < tz:
				c.x += step.x
			else:
				c.y += step.y
			if (c.x - box.get_center().x) * step.x > box.size.x / 2.0 or (c.y - box.get_center().y) * step.y > box.size.y / 2.0:
				gone += have  # past all of them
				break
		out[i] = gone
	return out
