extends Node3D
# One source of darkness: a body of black smoke that no light and no sight gets through,
# like Foundry's darkness sources. Made by scene_fx.gd for lights with "neg" 1 and for
# characters whose Foundry token gives darkness.
#
# Its shape: a dome of `radius` around the source, straight down below it to the floor. Walls
# and shut doors that stop light stop it, and so do the floor below, the next floor above
# and the room's roof.
# - What is seen: a shader follows each line of sight through that shape. (Godot's own fog
#   volumes need the Forward+ renderer; this game uses Compatibility.)
# - Light: an unseen mesh of the same shape casts shadows on its own visual layer (LAYER).
# - Rules: covers() and thickness() use the same shape and numbers as the shader, so what
#   counts as hidden is what looks hidden.
# With `smoke` (lights with "neg" 2) it is smoke or fog of a colour instead: thinner, lit by the
# lamps near it, blown along by the wind outside, and it stops no light.

const Rooms := preload("res://rooms.gd")
const LAYER := 4            # visual layer 3: only this, so a light can leave it out
const RAYS := 512           # directions in which the nearest wall is looked up
const CASTER_SIDES := 96
const SIGMA := 5.0          # how much a metre of it swallows
const SOFT := 0.5           # metres from its edge to full strength (small ones: less)
const HIDDEN := 1.6         # sight that has lost this much (5 times less light) sees nothing
const MIN_DOWN := 2.0       # it reaches at least this far below its source
const GM_MOST := 0.45       # the GM sees through it while building
const STEPS := [14, 22, 32] # by graphics quality
const SMOKE := 0.9          # the same as SIGMA for smoke of 100 %
const LAMPS := 4            # the nearest lamps light smoke
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D wall_tex : filter_linear, repeat_enable;  // direction -> metres to the wall
uniform vec3 centre;
uniform float radius = 4.0;
uniform float low = -2.0;      // from the centre down to the floor
uniform float high = 4.0;      // ... and up to the ceiling
uniform bool walled = false;
uniform float sigma = 5.0;
uniform float soft = 0.5;
uniform int steps = 22;
uniform float pierce = 0.0;    // senses that work in it reach this far
uniform float most = 1.0;
uniform vec3 fog_tint : source_color = vec3(0.0);
uniform vec4 haze = vec4(0.0);  // the distance fog (scene_fog.gd haze)
uniform bool smoke = false;
uniform vec3 colour = vec3(0.5);    // of the smoke, linear, as are the lights
uniform vec3 even_light = vec3(1.0);
uniform int lamps = 0;
uniform vec4 lamp_at[4];            // from the centre; w = how far it shines
uniform vec4 lamp_light[4];         // its light; w = how far at full brightness
uniform vec2 blown = vec2(0.0);     // how far the wind has carried it
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Where a line is between two heights.
vec2 slab(float o, float d, float y0, float y1) {
	if (abs(d) < 0.00001) {
		return o >= y0 && o <= y1 ? vec2(-1e6, 1e6) : vec2(1.0, -1.0);
	}
	float a = (y0 - o) / d;
	float b = (y1 - o) / d;
	return vec2(min(a, b), max(a, b));
}

// Where a line is inside a circle or ball: a t^2 + 2 b t + c < 0.
vec2 round_part(float a, float b, float c) {
	if (a < 0.0000001) {
		return c < 0.0 ? vec2(-1e6, 1e6) : vec2(1.0, -1.0);
	}
	float h = b * b - a * c;
	if (h <= 0.0) {
		return vec2(1.0, -1.0);
	}
	h = sqrt(h);
	return vec2((-b - h) / a, (-b + h) / a);
}

vec2 both(vec2 a, vec2 b) {
	return vec2(max(a.x, b.x), min(a.y, b.y));
}

float amount(vec3 p) {
	vec2 q = p.xz + centre.xz - blown;
	float t = TIME * 0.12;
	float n = texture(noise_tex, q / 9.0 + vec2(t * 0.3, p.y * 0.13 - t * 0.4)).r * 0.6
			+ texture(noise_tex, q.yx / 4.0 + vec2(p.y * 0.21 + t * 0.5, t * 0.2)).r * 0.4;
	float edge = radius - clamp(n - 0.25, 0.0, 0.5) * soft;  // smoke has no smooth edge
	float far = length(vec3(p.x, max(p.y, 0.0), p.z));
	float s = 1.0 - smoothstep(edge - soft, edge, far);
	if (walled && length(p.xz) > texture(wall_tex, vec2(atan(p.z, p.x) / 6.2831853, 0.5)).r) {
		s = 0.0;
	}
	return smoke ? s * (0.45 + 1.1 * smoothstep(0.25, 0.55, n)) : s;
}

void fragment() {
	vec3 eye = INV_VIEW_MATRIX[3].xyz;
	vec3 dir = normalize(world - eye);
	vec3 o = eye - centre;
	float r2 = radius * radius;
	vec2 under = both(slab(o.y, dir.y, low, min(0.0, high)), round_part(dot(dir.xz, dir.xz), dot(o.xz, dir.xz), dot(o.xz, o.xz) - r2));
	vec2 dome = both(slab(o.y, dir.y, 0.0, high), round_part(1.0, dot(o, dir), dot(o, o) - r2));
	vec2 part = under.x >= under.y ? dome : (dome.x >= dome.y ? under : vec2(min(under.x, dome.x), max(under.y, dome.y)));
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, d) * 2.0 - 1.0, 1.0);
	float t0 = max(part.x, max(pierce, 0.0));
	float t1 = min(part.y, length(v.xyz / v.w));
	if (part.x >= part.y || t0 >= t1) {
		discard;
	}
	float len = (t1 - t0) / float(steps);
	float at = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float sum = 0.0;
	vec3 seen = vec3(0.0);
	for (int i = 0; i < steps; i++) {
		vec3 p = o + dir * (t0 + (float(i) + at) * len);
		float more = amount(p) * len * sigma;
		if (smoke && more > 0.0) {
			vec3 light = vec3(0.0);  // the brightest lamp counts, as everywhere (lamp_share.gd)
			for (int k = 0; k < lamps; k++) {
				float x = clamp((lamp_at[k].w - distance(p, lamp_at[k].xyz)) / max(lamp_at[k].w - lamp_light[k].w, 0.01), 0.0, 1.0);
				light = max(light, lamp_light[k].rgb * pow(x, 2.2));
			}
			seen += (even_light + light) * exp(-sum) * (1.0 - exp(-more));
		}
		sum += more;
		if (sum > 7.0) {
			break;
		}
	}
	// Seen through the scene's distance fog.
	float away = max(part.x, 0.0);
	float far = haze.z > 0.0 ? pow(smoothstep(haze.y, haze.z, away), haze.w) : 1.0 - exp(-haze.x * away);
	ALBEDO = fog_tint * far;
	if (smoke) {
		vec3 c = min(colour * seen / max(1.0 - exp(-sum), 0.0001), vec3(1.0));
		ALBEDO += mix(c * 12.92, pow(c, vec3(1.0 / 2.4)) * 1.055 - 0.055, step(vec3(0.0031308), c)) * (1.0 - far);  // nothing else makes screen colours of it
	}
	ALPHA = (1.0 - exp(-sum)) * most;
}
"""

static var _shader: Shader

var fx                      # scene_fx.gd
var radius := 4.0
var smoke := false
var colour := Color.GRAY
var thick := 1.0            # of smoke: 1 = 100 %
var _box: MeshInstance3D    # what the shader draws on
var _caster: MeshInstance3D
var _mat: ShaderMaterial
var _at := Vector3.INF      # where the shape below was worked out for
var _sig := 0
var _walled := false
var _walls := PackedFloat32Array()  # direction -> metres to the nearest wall
var _low := -MIN_DOWN
var _high := 4.0
var _soft := SOFT
var _blown := Vector2.ZERO
var _t_lamps := 0           # msec when its lamps were last looked up


func _ready() -> void:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	_box = MeshInstance3D.new()
	_box.mesh = BoxMesh.new()
	_box.material_override = _mat
	_box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box.set_meta("no_pick", true)
	add_child(_box)
	if smoke:
		return
	_caster = MeshInstance3D.new()
	_caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_caster.layers = LAYER
	_caster.set_meta("no_pick", true)
	add_child(_caster)


func set_radius(r: float) -> void:
	if r != radius:
		radius = r
		_at = Vector3.INF


# Who looks at it, and how: the GM while building, or somebody with their own senses.
func show_as(most: float, pierce: float, quality: int, noise, tint: Color, haze: Vector4) -> void:
	_mat.set_shader_parameter("most", most)
	_mat.set_shader_parameter("pierce", pierce)
	_mat.set_shader_parameter("steps", STEPS[quality])
	_mat.set_shader_parameter("noise_tex", noise)
	_mat.set_shader_parameter("fog_tint", tint)
	_mat.set_shader_parameter("haze", haze)


# Smoke: the light on it, and how the wind carries it (m/s). Its lamps are looked up twice a second.
func light_smoke(even: Color, wind: Vector2, delta: float) -> void:
	_blown += wind * delta
	_mat.set_shader_parameter("blown", _blown)
	_mat.set_shader_parameter("even_light", Vector3(even.r, even.g, even.b))
	if Time.get_ticks_msec() - _t_lamps < 500:
		return
	_t_lamps = Time.get_ticks_msec()
	var c := colour.srgb_to_linear()
	_mat.set_shader_parameter("colour", Vector3(c.r, c.g, c.b))
	var list: Array = fx.shining().filter(func(n): return n.light_energy > 0.0 and n.global_position.distance_to(_at) < radius + n.omni_range \
			and not fx.view.light_blocked(n.global_position, _at, "l"))
	list.sort_custom(func(a, b): return a.global_position.distance_squared_to(_at) < b.global_position.distance_squared_to(_at))
	var at := PackedVector4Array()
	var light := PackedVector4Array()
	for n in list.slice(0, LAMPS):
		var p: Vector3 = n.global_position - _at
		var l: Color = n.light_color.srgb_to_linear() * n.light_energy
		at.append(Vector4(p.x, p.y, p.z, n.omni_range))
		light.append(Vector4(l.r, l.g, l.b, fx.LampShare.bright_of(n) * n.omni_range))
	_mat.set_shader_parameter("lamps", at.size())
	at.resize(LAMPS)
	light.resize(LAMPS)
	_mat.set_shader_parameter("lamp_at", at)
	_mat.set_shader_parameter("lamp_light", light)


func _sigma() -> float:
	return SMOKE * thick if smoke else SIGMA


# ---------------- Rules ----------------

# How strong it is at a point: 0 outside, 1 well inside (the shader's amount() without the smoke).
func amount(p: Vector3) -> float:
	var q := p - _at
	if q.y < _low or q.y > _high:
		return 0.0
	var far := Vector3(q.x, maxf(q.y, 0.0), q.z).length()
	if far >= radius:
		return 0.0
	if _walled:
		var i := int(fposmod(atan2(q.z, q.x) / TAU, 1.0) * RAYS) % RAYS
		if Vector2(q.x, q.z).length() > _walls[i]:
			return 0.0
	return 1.0 - smoothstep(radius - _soft, radius, far)


func covers(p: Vector3) -> bool:
	return amount(p) > 0.5


# How much of what is seen from a at b it swallows (stops counting at HIDDEN).
func thickness(a: Vector3, b: Vector3) -> float:
	var near := Geometry3D.get_closest_point_to_segment(_at, a, b)
	var flat := Geometry2D.get_closest_point_to_segment(Vector2(_at.x, _at.z), Vector2(a.x, a.z), Vector2(b.x, b.z))
	if near.distance_to(_at) >= radius and flat.distance_to(Vector2(_at.x, _at.z)) >= radius:
		return 0.0
	var n := maxi(1, ceili(a.distance_to(b) / 0.1))
	var step := a.distance_to(b) / n
	var sum := 0.0
	for i in n:
		sum += amount(a.lerp(b, (i + 0.5) / n)) * step * _sigma()
		if sum >= HIDDEN:
			break
	return sum


# ---------------- Its shape ----------------

# Works the shape out anew when it moved or the walls and doors around it changed.
func update_shape() -> void:
	var view = fx.view
	var sig := hash([view._build_gen, view.wall_parts.size(), view.segments.size(), view.walls.size(), view.door_open.keys(), view.roofs.size()])
	var here := global_position
	if sig == _sig and here.distance_to(_at) < 0.03:
		return
	_sig = sig
	_at = here
	_soft = radius * 0.4 if smoke else minf(SOFT, radius * 0.3)
	_find_floors(view)
	_find_walls(view)
	if not smoke:
		_make_caster()
	var up := minf(_high, radius)
	(_box.mesh as BoxMesh).size = Vector3(radius * 2.0, up - _low, radius * 2.0)
	_box.position = Vector3(0, (up + _low) / 2.0, 0)
	# Drawn over everything see-through behind its near side, and under what is in front of it.
	_box.sorting_offset = radius
	for p in [["centre", _at], ["radius", radius], ["low", _low], ["high", _high], ["walled", _walled], ["sigma", _sigma()], ["smoke", smoke], ["soft", _soft]]:
		_mat.set_shader_parameter(p[0], p[1])


func _find_floors(view) -> void:
	_low = -maxf(radius, MIN_DOWN)
	_high = radius
	var p := Vector2(_at.x, _at.z)
	for list in [view.shapes, view.grounds]:
		for sh in list:
			var dy := float(sh["y"]) - _at.y
			if not Rooms.inside([sh], p):
				continue
			if dy <= 0.0 and absf(float(sh["y"])) > 0.01:
				_low = maxf(_low, dy - 0.02)
			elif dy > 0.0:
				_high = minf(_high, dy - 0.02)
			if dy <= 0.0 and sh.has("room") and view.rooms[sh["room"]]["roof"]:
				var top := dy + float(view.rooms[sh["room"]]["h"])
				if top > 0.0:
					_high = minf(_high, top)



func _find_walls(view) -> void:
	_walls.resize(RAYS)
	_walls.fill(radius * 2.0)
	_walled = false
	var c := Vector2(_at.x, _at.z)
	for w in view.light_walls(_at.y, _at.y + minf(radius, 1.0) * 0.5, smoke):
		var a: Vector2 = w[0] - c
		var b: Vector2 = w[1] - c
		if Geometry2D.get_closest_point_to_segment(Vector2.ZERO, a, b).length() >= radius:
			continue
		var along := b - a
		var side := a.cross(along)
		if absf(side) < 0.0001:
			continue  # it points straight at the source
		_walled = true
		var from := a.angle()
		var turn := wrapf(b.angle() - from, -PI, PI)
		if turn < 0.0:
			from += turn
			turn = -turn
		for i in range(floori(from / TAU * RAYS - 0.5), ceili((from + turn) / TAU * RAYS - 0.5) + 1):
			var ang := clampf((i + 0.5) * TAU / RAYS, from, from + turn)
			var t := side / Vector2.from_angle(ang).cross(along)
			var k := posmod(i, RAYS)
			if t > 0.0 and t < _walls[k]:
				_walls[k] = t
	if _walled:
		var img := Image.create_from_data(RAYS, 1, false, Image.FORMAT_RF, _walls.to_byte_array())
		img.convert(Image.FORMAT_RH)  # old graphics chips can't blend between full floats
		_mat.set_shader_parameter("wall_tex", ImageTexture.create_from_image(img))


# The mesh that keeps light out: rings from the bottom up, a little inside the walls.
func _make_caster() -> void:
	var rings: Array = [[0.0, _low], [1.0, _low], [1.0, minf(0.0, _high)]]  # [share of the radius, height]
	for i in range(1, 7):
		var a := PI / 2.0 * i / 6.0
		rings.append([cos(a), minf(sin(a) * radius, _high)])
	var verts := PackedVector3Array()
	var index := PackedInt32Array()
	for ring in rings:
		for i in CASTER_SIDES:
			var ang := (i + 0.5) * TAU / CASTER_SIDES
			var r: float = minf(ring[0] * radius, _walls[int((i + 0.5) * RAYS / CASTER_SIDES)] - 0.02)
			verts.append(Vector3(cos(ang) * maxf(r, 0.0), ring[1], sin(ang) * maxf(r, 0.0)))
	for k in rings.size() - 1:
		for i in CASTER_SIDES:
			var a := k * CASTER_SIDES + i
			var b := k * CASTER_SIDES + (i + 1) % CASTER_SIDES
			index.append_array([a, b, a + CASTER_SIDES, b, b + CASTER_SIDES, a + CASTER_SIDES])
			# Both sides stop light: one inside it stays inside.
			index.append_array([a, a + CASTER_SIDES, b, b, a + CASTER_SIDES, b + CASTER_SIDES])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_caster.mesh = mesh
