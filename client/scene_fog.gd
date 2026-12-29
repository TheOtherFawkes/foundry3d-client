extends Node3D
# Fog of a SceneView (a child of scene_fx.gd). Two parts that work together:
#  - distance fog: Godot's own Environment fog, dimmed to the scene's light; it is also
#    what the players' draw distance is made with (scene_sky.gd);
#  - mist: slowly drifting sheets just above the floors, lit by the scene's lights (mist_light.gd).
#
# Scene data (scene_view.gd keeps it, this draws it); {} = this scene never had fog:
#   "fog": {on 0|1, c "rrggbb",
#           dd = distance fog density, st = how far from the eyes it starts (m), md = mist density (both per metre of air, 0 = none),
#           h = mist height above the floor (m), sp = drift speed (m/s),
#           dir = where it drifts to in degrees (0 = up on the map, 90 = right),
#           in / out 0|1 = mist inside rooms (and under roof squares) / outside them,
#           lo / hi = only on floors between these heights (m); missing = every storey}
#
# The mist is made in tiles around the camera, cut to the rooms, so it ends at
# walls and stays under ceilings.
# Flat sheets vanish seen edge-on: while the player's eyes are inside the mist,
# upright sheets around them take over for the level part of the view.
# Graphics quality (scene_fx.gd) sets how many sheets there are and how far they go.

const Rooms := preload("res://rooms.gd")
const MistLight := preload("res://mist_light.gd")
const TEXTURE := "res://fog/perlin 8 - 256x256.png"  # CC0, see fog/CREDITS.md
const DEFAULTS := {"on": 0, "c": "c4ccd4", "dd": 0.03, "st": 30.0, "md": 0.6, "h": 1.0, "sp": 0.3, "dir": 90.0, "in": 1, "out": 1}
const SHEETS := [4, 7, 11]           # mist sheets above each other, by quality
const UPRIGHT := [5, 8, 12]          # upright sheets, by quality
const REACH := [24.0, 36.0, 48.0]    # metres of mist around the player, by quality
const GM_REACH := 96.0               # the GM's view from above: to see further, the tiles get bigger, not more
const TILE := 8.0
const BUDGET_USEC := 2000            # building tiles takes at most this long per frame
const GAP := 0.05                    # the mist stays this far below ceilings
const SHADER := """
#ifdef LAMPS
render_mode blend_add, depth_draw_never, cull_disabled, unshaded, fog_disabled;
uniform vec4 haze = vec4(0.0);  // distance fog: density, or where it begins and ends, and its curve
#else
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled;
#endif
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.8);
uniform float density = 0.6;
uniform float height = 1.0;
uniform float sheets = 7.0;
uniform vec2 drift = vec2(0.0);
uniform vec2 blown = vec2(0.0);  // the same by the wind, for mist under the open sky
uniform vec2 centre = vec2(0.0);
uniform float reach = 36.0;
uniform float inside = 0.0;      // 1 = the eyes are in the mist
uniform bool upright = false;    // the upright sheets:
uniform float base = 0.0;        //   the floor they stand on
uniform float room = 1000000.0;  //   the room below the ceiling there
uniform vec2 ahead = vec2(0.0, -1.0);
""" + MistLight.CODE + """
varying vec3 world;
varying float level;   // 0 at the floor, 1 at the top of the mist
varying float slab;    // metres of mist this sheet stands for
varying float open;    // 1 = nothing is above it

float cloud(vec2 p) {
	return clamp((texture(noise_tex, p).r - 0.18) / 0.42, 0.0, 1.0);  // the picture's own range
}

void vertex() {
	if (upright) {
		float t = 1.0 - float(INSTANCE_ID) / sheets;  // the farthest first
		float far = reach * 0.7 * pow(t, 1.7);
		slab = far - reach * 0.7 * pow(max(t - 1.0 / sheets, 0.0), 1.7);
		level = UV.y;
		vec2 at = centre + ahead * far + vec2(-ahead.y, ahead.x) * (UV.x - 0.5) * (far * 5.0 + 2.0);
		VERTEX = vec3(at.x, base + level * min(room, height), at.y);
	} else {
		float top = min(UV.x, height);  // UV.x = room below the ceiling
		level = (float(INSTANCE_ID) + 0.5) / sheets;
		slab = top / sheets;
		VERTEX.y += level * top;
	}
	open = step(900000.0, upright ? room : UV.x);
	NORMAL = vec3(0.0, 1.0, 0.0);
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Two layers of cloud at different sizes, turned and moving at different speeds.
	vec2 gone = drift + blown * open;
	vec2 p = world.xz - gone * (0.8 + 0.4 * level);
	vec2 q = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * (world.xz - gone * 0.45);
	if (upright) {
		p += world.y * vec2(1.3, 0.9);
		q += world.y * vec2(0.9, 1.4);
	}
	float big = cloud(q / 19.0 + level * 0.07);
	float small = cloud(p / 7.0 + vec2(level * 0.11, big * 0.12));
	float n = big * 0.6 + small * 0.4;
	float body = smoothstep(0.12, 0.72, n) * 1.6;
	float upper = 1.0 - smoothstep(0.15, 1.0, level + (0.5 - n) * 0.8);  // uneven top
	vec3 eye = INV_VIEW_MATRIX[3].xyz;
	float slope = abs(normalize(eye - world).y);
	float steep = smoothstep(0.08, 0.3, slope);
	float depth = slab / max(slope, 0.12) * mix(1.0, steep, inside);  // seen flat, a sheet is thicker
	if (upright) {
		depth = slab * (1.0 - steep) * inside;
	}
	float a = 1.0 - exp(-density * body * upper * depth);
	// Soft where it meets walls, floors and characters.
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, d) * 2.0 - 1.0, 1.0);
	a *= smoothstep(0.0, clamp(height * 0.5, 0.05, 0.6), VERTEX.z - v.z / v.w);
	if (!upright) {
		a *= smoothstep(0.0, max(slab * 1.5, 0.02), abs(eye.y - world.y));  // no line at eye height
	}
	a *= 1.0 - smoothstep(reach * 0.65, reach, distance(world.xz, centre));
#ifndef LAMPS
	ALBEDO = tint;
	ROUGHNESS = 1.0;
	ALPHA = a;
#else
	if (a < 0.002) {
		discard;
	}
	float away = length(VERTEX);
	vec3 light = lamps(world, tint);
	float most = max(max(light.r, light.g), max(light.b, 1.0));  // above 1 only the alpha can carry it
	ALBEDO = light / most;
	ALPHA = most * a * (haze.z > 0.0 ? 1.0 - pow(smoothstep(haze.y, haze.z, away), haze.w) : exp(-haze.x * away));
#endif
}

#ifndef LAMPS
// Only the sun: the lamps come on top (LAMPS).
void light() {
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * ATTENUATION * 0.5;
}
#endif
"""

var fx                            # scene_fx.gd
var from_above := Callable()      # set by main: true while the GM looks from above
var gm_shows := Callable()        # set by main: the GM's own "Show fog to me"

var _mat: ShaderMaterial          # the flat sheets ...
var _up_mat: ShaderMaterial       # ... and the upright ones
var _lit: Array[ShaderMaterial] = []  # the lamps' light on each of them
var _up: MultiMeshInstance3D
var _lamps := MistLight.new()
var _in_mist := 0.0               # how far the player's eyes are in the mist (0-1)
var _under := {}                  # the floor under the player: {"base", "room"}, {} = no mist there
var _tiles := {}                  # Vector2i -> {"gen": int, "nodes": [[floor height, MultiMeshInstance3D], ...]}
var _tile := TILE                 # their size now (_update_tiles)
var _retired: Array = []          # [floor height, node] of the last size, until the new ones are made
var _gen := 0                     # goes up when the floors change: older tiles are made again
var _sig := 0
var _areas: Array = []            # rooms: {outer, holes, y, cap, bb, ground: stands on the ground}
var _squares: Array = []          # roof squares in rows (Rect2)
var _balconies: Array = []        # floors without walls above the ground
var _drift := Vector2.ZERO
var _blown := Vector2.ZERO
var _above := false
var _quality := -1
var _shown := true
var _t_look := 0.0
var _new_sig := 0
var _steady := 0                  # looks since the floors last changed


static func clean(d) -> Dictionary:
	if not d is Dictionary or d.is_empty():
		return {}
	var out := {}
	for k in DEFAULTS:
		var v = d.get(k)
		if k == "c":
			out[k] = str(v).to_lower() if v is String and v.length() == 6 and v.is_valid_hex_number() else DEFAULTS[k]
		elif not (v is int or v is float or v is bool) or not is_finite(float(v)):
			out[k] = DEFAULTS[k]
		elif DEFAULTS[k] is int:
			out[k] = 1 if v else 0
		else:
			out[k] = snappedf(float(v) if k in ["sp", "dir"] else maxf(0.0, float(v)), 0.0001)
	for k in ["lo", "hi"]:
		var v = d.get(k)
		if (v is int or v is float) and is_finite(float(v)):
			out[k] = snappedf(float(v), 0.0001)
	return out


func _ready() -> void:
	_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = "shader_type spatial;\n" + SHADER
	_mat.shader = sh
	_up_mat = ShaderMaterial.new()
	_up_mat.shader = sh
	# The lamps' light is drawn on top, all lamps at once.
	var lit := Shader.new()
	lit.code = "shader_type spatial;\n#define LAMPS\n" + SHADER
	for i in 2:
		_lit.append(ShaderMaterial.new())
		_lit[i].shader = lit
	_up_both("upright", true)
	behind_darkness(false)
	_lamps.fog = self
	_lamps.mats = _lit
	_up = MultiMeshInstance3D.new()
	_up.multimesh = MultiMesh.new()
	_up.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_up.multimesh.mesh = QuadMesh.new()
	_up.material_override = _up_mat
	_up.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_up.layers = MistLight.LAYER
	_up.set_meta("no_pick", true)
	_up.visible = false
	add_child(_up)
	var img: Image = null
	if ResourceLoader.exists(TEXTURE):
		img = (load(TEXTURE) as Texture2D).get_image()
	elif FileAccess.file_exists(TEXTURE):
		img = Image.load_from_file(TEXTURE)  # not imported by the editor yet
	if img == null:
		push_warning("Fog: %s is missing, so there is no mist." % TEXTURE)
		return
	if img.is_compressed():
		img.decompress()
	img.generate_mipmaps()
	_both("noise_tex", ImageTexture.create_from_image(img))


func _both(key: String, value) -> void:
	_flat_both(key, value)
	_up_both(key, value)


func _flat_both(key: String, value) -> void:
	_mat.set_shader_parameter(key, value)
	_lit[0].set_shader_parameter(key, value)


func _up_both(key: String, value) -> void:
	_up_mat.set_shader_parameter(key, value)
	_lit[1].set_shader_parameter(key, value)


# The smoke picture, also for darkness (dark_volume.gd); null when it is missing.
func noise():
	return _mat.get_shader_parameter("noise_tex")


# With darkness in the scene the mist is drawn first, or it would show in front of darkness it is behind.
func behind_darkness(on: bool) -> void:
	for m in _lit:
		m.render_priority = -1 if on else 0
	for m in [_mat, _up_mat]:  # the lamps' light goes on top of all the mist
		m.render_priority = _lit[0].render_priority - 1


func _mist_on() -> bool:
	var f: Dictionary = fx.view.fog
	return _shown and int(f.get("on", 0)) == 1 and f["md"] > 0.0 and f["h"] > 0.0 \
			and _mat.get_shader_parameter("noise_tex") != null


# The fog settings or the scene's light changed.
func refresh() -> void:
	if fx == null or _mat == null:
		return
	var f: Dictionary = fx.view.fog
	var env: Environment = fx.view.env
	var on: bool = _shown and int(f.get("on", 0)) == 1
	if env != null:
		_set_haze(env, f["dd"] if on else 0.0)
	if not _mist_on():
		_drop_all()
		return
	_both("tint", Color(f["c"]))
	_both("density", f["md"])
	_both("height", f["h"])
	for t in _tiles.values():
		for n in t["nodes"]:
			_fit_box(n[1])
	_t_look = 0.0


# Godot's fog: the scene's own (its density) and the players' draw distance, whichever there is.
func _set_haze(env: Environment, thick: float) -> void:
	var view = fx.view
	var dist: Dictionary = view.distance
	var ends: bool = dist["on"] == 1 and dist["d"] > 0.0 and not _above
	var d: float = maxf(dist["d"], 0.01)
	var from: float = view.fog["st"] if thick > 0.0 else 0.0
	env.fog_enabled = thick > 0.0 or ends
	env.fog_light_energy = 1.0
	env.fog_sun_scatter = 0.0
	env.fog_depth_curve = 1.0
	env.fog_density = 1.0
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = _dimmed(fx.sky.fade)
	if thick > 0.0:
		# Lamps can't light this fog: it is as bright as the base light and the sun make it.
		var light := env.ambient_light_color.srgb_to_linear()
		if view.sun != null:
			light += view.sun.light_color.srgb_to_linear() * view.sun.light_energy * 0.5
		var c := Color(view.fog["c"]).srgb_to_linear()
		env.fog_light_color = Color(c.r * minf(light.r, 1.0), c.g * minf(light.g, 1.0), c.b * minf(light.b, 1.0)).linear_to_srgb()
	if not _above and thick > 0.0 and from <= 0.0 and (not ends or thick * d >= 4.6):
		env.fog_mode = Environment.FOG_MODE_EXPONENTIAL  # one sees less far in the fog anyway
		env.fog_density = thick
	elif not _above and env.fog_enabled:
		# Clear up to where the first of the two starts; halfway to the end as thick as both together.
		var begin := INF
		var end := INF
		if thick > 0.0:
			begin = from
			end = from + 2.1 / thick
		if ends:
			begin = minf(begin, d * 0.4)
			end = minf(end, d)
		var mid := (begin + end) * 0.5
		var clear := exp(-thick * maxf(mid - from, 0.0)) * (1.0 - smoothstep(d * 0.4, d, mid) if ends else 1.0)
		env.fog_depth_begin = begin
		env.fog_depth_end = end
		env.fog_depth_curve = maxf(log(1.0 - clear) / log(0.5), 0.6)  # less and it would start with a jump
	# The further away the fog starts, the more of the sky and the horizon shows over it.
	var cover := 1.0 - exp(-100.0 * thick * exp(-from / 30.0))
	env.fog_sky_affect = cover if view.sky["k"] == "dark" else 0.0  # the picture hides itself
	view.tint_far(env.fog_light_color)
	fx.sky.show_as({"colour": env.fog_light_color, "cover": cover, "haze": haze()}, _above)


func _dimmed(c: Color) -> Color:
	var l: Color = c.srgb_to_linear() * float(fx.strength)
	return Color(l.r, l.g, l.b).linear_to_srgb()


# The distance fog as shaders want it: density, or where it begins and ends, and its curve.
func haze() -> Vector4:
	var env: Environment = fx.view.env
	if env == null or not env.fog_enabled:
		return Vector4.ZERO
	if env.fog_mode == Environment.FOG_MODE_EXPONENTIAL:
		return Vector4(env.fog_density, 0.0, 0.0, 1.0)
	return Vector4(0.0, env.fog_depth_begin, env.fog_depth_end, env.fog_depth_curve)


func _process(delta: float) -> void:
	if fx == null or fx.view == null:
		return
	var above: bool = from_above.is_valid() and from_above.call()
	var shown: bool = not above or not gm_shows.is_valid() or gm_shows.call()
	if above != _above or shown != _shown or fx.quality != _quality:
		_quality = fx.quality
		_above = above
		_shown = shown
		refresh()
	var cam := get_viewport().get_camera_3d()
	if not _shown or cam == null or int(fx.view.fog.get("on", 0)) != 1:
		return
	var f: Dictionary = fx.view.fog
	var q := clampi(fx.quality, 0, 2)
	var at := cam.global_position
	var reach: float = REACH[q]
	if _above:
		# Measured from what the GM looks at, not from the camera high above it.
		var ahead := -cam.global_basis.z
		var far := clampf((at.y - fx.view.edit_level) / maxf(-ahead.y, 0.05), 1.0, 100000.0)
		at += ahead * far
		reach = maxf(far * 1.5, reach)
		var env: Environment = fx.view.env
		if env != null and env.fog_enabled:
			var begin: float = far + f["st"]
			var end: float = begin + 3.0 / f["dd"]
			if absf(env.fog_depth_begin - begin) > 0.1 or absf(env.fog_depth_end - end) > 0.1:
				env.fog_depth_begin = begin
				env.fog_depth_end = end
	if not _mist_on():
		return
	var a := deg_to_rad(f["dir"])
	_drift += Vector2(sin(a), -cos(a)) * f["sp"] * delta
	_both("drift", _drift)
	var wind: Vector2 = fx.weather.wind_now()
	_blown += (wind - wind.limit_length(1.0)) * 0.3 * delta  # up to 1 m/s, a scene's usual breeze, only its own drift
	_both("blown", _blown)
	_both("centre", Vector2(at.x, at.z))
	_both("reach", reach)
	_t_look -= delta
	if _t_look <= 0.0:
		_t_look = 0.2
		_look(q)
		_under = {} if _above else _floor_under(cam.global_position)
	_update_upright(cam, reach, q, delta)
	if _gen > 0 and not fx.view.scene_loading:
		_update_tiles(Vector2(at.x, at.z), reach, q)
	if _gen > 0:
		var any: bool = _lamps.update()
		if any != (_mat.next_pass != null):
			_mat.next_pass = _lit[0] if any else null
			_up_mat.next_pass = _lit[1] if any else null
		for m in _lit:
			m.set_shader_parameter("haze", haze())


# ---------------- Inside the mist ----------------

# The mist on the floor below the player's eyes: {"base": its height, "room": below the ceiling}, or {}.
func _floor_under(eye: Vector3) -> Dictionary:
	var f: Dictionary = fx.view.fog
	var p := Vector2(eye.x, eye.z)
	var base: float = fx.view.ground_at(p, eye.y - 0.5)
	for s in _areas:
		if absf(s["y"] - base) < 0.05 and s["bb"].has_point(p) and Rooms.inside([s], p):
			return {"base": base, "room": s["cap"], "storey": s["y"]} if f["in"] == 1 and _storey_on(s["y"]) else {}
	for r in _squares:
		if absf(base) < 0.05 and r.has_point(p):
			return {"base": base, "room": fx.view.WALL_HEIGHT - GAP, "storey": 0.0} if f["in"] == 1 and _storey_on(0.0) else {}
	var storey := 0.0 if fx.view._on_terrain(base) else base
	return {"base": base, "room": INF, "storey": storey} if f["out"] == 1 and _storey_on(storey) else {}


func _update_upright(cam: Camera3D, reach: float, q: int, delta: float) -> void:
	var eye := cam.global_position
	var want := 0.0
	if not _under.is_empty():
		var top := minf(_under["room"], fx.view.fog["h"])
		want = 1.0 - smoothstep(top * 0.75, top, eye.y - _under["base"])
		_up_both("base", _under["base"])
		_up.set_instance_shader_parameter("storey", _lamps.storey(_under["storey"]))
		_up_both("room", minf(_under["room"], 1.0e6))
	_in_mist = move_toward(_in_mist, want, delta * 3.0)
	_both("inside", _in_mist)
	_up.visible = _in_mist > 0.0
	if not _up.visible:
		return
	if _up.multimesh.instance_count != UPRIGHT[q]:
		_up.multimesh.instance_count = UPRIGHT[q]
		for i in UPRIGHT[q]:
			_up.multimesh.set_instance_transform(i, Transform3D.IDENTITY)
		_up_both("sheets", float(UPRIGHT[q]))
	var ahead := Vector2(-cam.global_basis.z.x, -cam.global_basis.z.z)
	if ahead.length() > 0.01:
		_up_both("ahead", ahead.normalized())
	_up.custom_aabb = AABB(eye - Vector3.ONE * reach, Vector3.ONE * reach * 2.0)


# ---------------- Which floors there are ----------------

# The terrain was shaped there: its tiles are made again.
func ground_changed(area: Rect2) -> void:
	for k in _tiles:
		if Rect2(Vector2(k) * _tile, Vector2(_tile, _tile)).intersects(area):
			_tiles[k]["gen"] = -1


# Notices changed floors and rooms; waits until they stay the same for a moment.
func _look(q: int) -> void:
	var v = fx.view
	for t in _tiles.values():
		for n in t["nodes"]:
			(n[1] as Node3D).visible = v._shown(n[0])
	for n in _retired:
		(n[1] as Node3D).visible = v._shown(n[0])
	if v.scene_loading:
		return
	var f: Dictionary = v.fog
	var sig := hash([v._build_gen, v.wall_parts.size(), v.segments.size(), v.walls.size(), v.roofs.keys(), v.cutting_gen,
			_sheets(q), f["in"], f["out"], f.get("lo"), f.get("hi")])
	if sig != _new_sig:
		_new_sig = sig
		_steady = 0
		if _gen > 0:
			return
	_steady += 1
	if sig == _sig or (_steady < 2 and _gen > 0):
		return
	_sig = sig
	_gen += 1
	_flat_both("sheets", float(_sheets(q)))
	_areas = []
	for s in v.shapes:
		var room: Dictionary = v.rooms[s["room"]]
		var y := float(s["y"])
		_areas.append({"outer": s["outer"], "holes": s["holes"], "y": y, "bb": _bbox(s["outer"]),
				"cap": float(room["h"]) - GAP if room["roof"] else INF, "ground": absf(y) < 0.01 or v._on_terrain(y)})
	_balconies = []
	for g in v.grounds:
		if absf(float(g["y"])) > 0.01:
			_balconies.append({"outer": g["outer"], "holes": g["holes"], "y": float(g["y"]), "bb": _bbox(g["outer"])})
	# Roof squares: neighbours along x become one strip.
	_squares = []
	var cells: Array = v.roofs.values().map(func(r): return Vector2i(r["z"], r["x"]))
	cells.sort()
	for c: Vector2i in cells:
		if not _squares.is_empty() and _squares[-1].position.y == c.x - 0.5 and _squares[-1].end.x == c.y - 0.5:
			_squares[-1].size.x += 1.0
		else:
			_squares.append(Rect2(c.y - 0.5, c.x - 0.5, 1.0, 1.0))
	_lamps.set_scene(_storeys())


# The heights of all floors, the ground first.
func _storeys() -> Array:
	var out := {0.0: true}
	for s in _areas + _balconies:
		out[s["y"]] = true
	return out.keys()


# Tall mist gets more sheets, up to twice as many.
func _sheets(q: int) -> int:
	return ceili(SHEETS[q] * clampf(float(fx.view.fog["h"]) / 1.5, 1.0, 2.0))


func _storey_on(y: float) -> bool:
	var f: Dictionary = fx.view.fog
	return y >= float(f.get("lo", -INF)) - 0.01 and y <= float(f.get("hi", INF)) + 0.01


# ---------------- Tiles ----------------

func _update_tiles(at: Vector2, reach: float, q: int) -> void:
	var start := Time.get_ticks_usec()
	var tile := TILE
	while reach > GM_REACH * tile / TILE:
		tile *= 2.0
	if tile > _tile or (tile < _tile and reach < GM_REACH * _tile / TILE * 0.45):  # (not back and forth around one distance)
		_retire()
		_tile = tile
	var here := Vector2i((at / _tile).floor())
	var r := ceili(reach / _tile)
	for k: Vector2i in _tiles.keys():
		if maxi(absi(k.x - here.x), absi(k.y - here.y)) > r + 1:
			_drop(k)
	for ring in r + 1:  # the nearest first
		for x in range(-ring, ring + 1):
			for z in range(-ring, ring + 1):
				if maxi(absi(x), absi(z)) != ring:
					continue
				var k := here + Vector2i(x, z)
				if _tiles.has(k) and _tiles[k]["gen"] == _gen:
					continue
				var corner := Vector2(k) * _tile
				if at.distance_to(at.clamp(corner, corner + Vector2(_tile, _tile))) > reach:
					continue
				_make_tile(k, _sheets(q))
				if Time.get_ticks_usec() - start > BUDGET_USEC:
					return
	_drop_retired()


# Other tile sizes are coming: the tiles there are stay in sight until all new ones are made.
func _retire() -> void:
	if not _retired.is_empty():  # still being replaced: these were never complete
		for k in _tiles.keys():
			_drop(k)
		return
	for k in _tiles:
		for n in _tiles[k]["nodes"]:
			_retired.append(n)
	for k in _tiles.keys():
		_tiles[k]["nodes"] = []
		_drop(k)


func _drop_retired() -> void:
	for n in _retired:
		(n[1] as Node).queue_free()
	_retired = []


func _drop(k: Vector2i) -> void:
	for n in _tiles[k]["nodes"]:
		(n[1] as Node).queue_free()
	_tiles.erase(k)


func _drop_all() -> void:
	_up.visible = false
	_drop_retired()
	for k in _tiles.keys():
		_drop(k)


func _make_tile(k: Vector2i, sheets: int) -> void:
	if _tiles.has(k):
		_drop(k)
	var nodes: Array = []
	var by_floor := {}  # floor height -> [vertices, room below the ceiling per vertex]
	for p in _pieces(Rect2(Vector2(k) * _tile, Vector2(_tile, _tile))):
		_add_piece(by_floor, p)
	for y in by_floor:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = by_floor[y][0]
		arrays[Mesh.ARRAY_TEX_UV] = by_floor[y][1]
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = sheets
		for i in sheets:
			mm.set_instance_transform(i, Transform3D.IDENTITY)
		var n := MultiMeshInstance3D.new()
		n.multimesh = mm
		n.material_override = _mat
		n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		n.layers = MistLight.LAYER
		n.set_instance_shader_parameter("storey", _lamps.storey(y))
		n.visible = fx.view._shown(y)
		n.set_meta("no_pick", true)
		_fit_box(n)
		add_child(n)
		nodes.append([y, n])
	_tiles[k] = {"gen": _gen, "nodes": nodes}


# The shader lifts the sheets: the box used for drawing and lights covers them all.
func _fit_box(n: MultiMeshInstance3D) -> void:
	var box := n.multimesh.mesh.get_aabb()
	box.size.y += float(fx.view.fog["h"])
	n.custom_aabb = box


func _add_piece(by_floor: Dictionary, p: Dictionary) -> void:
	var tris := PackedVector2Array()
	for i in Geometry2D.triangulate_polygon(p["poly"]):
		tris.append(p["poly"][i])
	if tris.is_empty():
		return
	var verts := PackedVector3Array()
	if p["drape"]:
		var m: ArrayMesh = fx.view.terrain.drape(tris, 0.03)
		if m.get_surface_count() == 0:
			return
		var arr := m.surface_get_arrays(0)
		var index = arr[Mesh.ARRAY_INDEX]
		if index is PackedInt32Array and not index.is_empty():
			for i in index:
				verts.append(arr[Mesh.ARRAY_VERTEX][i])
		else:
			verts = arr[Mesh.ARRAY_VERTEX]
	else:
		for t in tris:
			verts.append(Vector3(t.x, p["y"] + 0.03, t.y))
	var caps := PackedVector2Array()
	caps.resize(verts.size())
	caps.fill(Vector2(minf(p["cap"], 1.0e6), 0.0))
	if not by_floor.has(p["y"]):
		by_floor[p["y"]] = [PackedVector3Array(), PackedVector2Array()]
	by_floor[p["y"]][0].append_array(verts)
	by_floor[p["y"]][1].append_array(caps)


# The mist's outlines in one tile: [{poly, y, cap, drape}, ...].
func _pieces(tile: Rect2) -> Array:
	var f: Dictionary = fx.view.fog
	var square := Rooms.rect(tile.position, tile.end)
	var near := _areas.filter(func(s): return s["bb"].intersects(tile))
	var strips := _squares.filter(func(r): return r.intersects(tile)).map(func(r): return Rooms.rect(r.position, r.end))
	var grounded := near.filter(func(s): return s["ground"])
	var out: Array = []
	if f["in"] == 1:
		for s in near:
			if _storey_on(s["y"]):
				_put(out, _inside([square], s), s["y"], s["cap"], false)
		if _storey_on(0.0):
			for r in strips:
				_put(out, _minus_shapes(Geometry2D.intersect_polygons(square, r), grounded), 0.0, fx.view.WALL_HEIGHT - GAP, false)
	if f["out"] == 1:
		if _storey_on(0.0):
			var open := _minus_shapes([square], grounded)
			for r in strips:
				open = _minus(open, r)
			_put(out, open, 0.0, INF, not fx.view.terrain.flat_in(tile))
		for b in _balconies:
			if b["bb"].intersects(tile) and _storey_on(b["y"]):
				_put(out, _minus_shapes(_inside([square], b), near.filter(func(s): return absf(s["y"] - b["y"]) < 0.01)), b["y"], INF, false)
	return out


# Adds outlines on floor y; where a higher floor lies over them it is their ceiling.
func _put(out: Array, polys: Array, y: float, cap: float, drape: bool) -> void:
	var over := (_areas + _balconies).filter(func(s): return s["y"] > y + 0.05 and s["y"] < y + cap and not (drape and s.get("ground", false)))
	over.sort_custom(func(a, b): return a["y"] < b["y"])
	for poly in polys:
		var rest: Array = [poly]
		for s in over:
			if rest.is_empty():
				break
			if not s["bb"].intersects(_bbox(poly)):
				continue
			for p in _inside(rest, s):
				var base := y
				if drape:
					base = maxf(y, fx.view.terrain.height_at(p[0].x, p[0].y))
				out.append({"poly": p, "y": y, "cap": maxf(minf(cap, s["y"] - base - GAP), 0.0), "drape": drape})
			rest = _minus_shapes(rest, [s])
		for p in rest:
			out.append({"poly": p, "y": y, "cap": cap, "drape": drape})


# ---------------- Cutting outlines ----------------

static func _bbox(p: PackedVector2Array) -> Rect2:
	var r := Rect2(p[0], Vector2.ZERO)
	for q in p:
		r = r.expand(q)
	return r


# The parts of `polys` on a floor {outer, holes}.
static func _inside(polys: Array, s: Dictionary) -> Array:
	var out: Array = []
	for p in polys:
		out.append_array(Geometry2D.intersect_polygons(p, s["outer"]).filter(func(q): return Rooms.area(q) > 0.005))
	for h in s["holes"]:
		out = _minus(out, h)
	return out


# The parts of `polys` off those floors; the holes of a floor (courtyards) count as off it.
static func _minus_shapes(polys: Array, shapes: Array) -> Array:
	var out := polys
	for s in shapes:
		var yards: Array = []
		for h in s["holes"]:
			for p in out:
				yards.append_array(Geometry2D.intersect_polygons(p, h).filter(func(q): return Rooms.area(q) > 0.005))
		out = _minus(out, s["outer"])
		out.append_array(yards)
	return out


# `polys` without `cut`. No result has a hole: a piece around the whole cut is split through it first.
static func _minus(polys: Array, cut: PackedVector2Array) -> Array:
	var out: Array = []
	var bb := _bbox(cut)
	for p in polys:
		var pb := _bbox(p)
		if not pb.intersects(bb):
			out.append(p)
			continue
		var left := Geometry2D.clip_polygons(p, cut)
		if left.any(func(q): return Geometry2D.is_polygon_clockwise(q)):
			left = []
			var mid := bb.get_center().x
			for half in [Rooms.rect(pb.position, Vector2(mid, pb.end.y)), Rooms.rect(Vector2(mid, pb.position.y), pb.end)]:
				for h in Geometry2D.intersect_polygons(p, half):
					left.append_array(Geometry2D.clip_polygons(h, cut).filter(func(q): return not Geometry2D.is_polygon_clockwise(q)))
		out.append_array(left.filter(func(q): return Rooms.area(q) > 0.005))
	return out
