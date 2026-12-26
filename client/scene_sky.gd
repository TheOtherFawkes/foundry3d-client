extends Node3D
# The sky of a SceneView (a child of scene_fx.gd), what stands in the far distance, and the
# players' draw distance.
#
# Scene data (scene_view.gd keeps it, this draws it):
#   "sky": {k: "dark" | "image", t: "file:..." (a picture all around: Library category "sky" or a
#          file of the host), h: hour of the day,
#          c: 1 = the hour of the world clock (world_clock.gd),
#          dusk, night: "file:..." = the pictures for those, else NAMED}. Older words for a picture: NAMED.
#   "distance": {on 0|1, d = how far players see (m), trees, hills, mountains, clouds 0|1 = what
#          stands on the horizon, size = how tall that is in percent}; DEFAULTS
#
# With an hour the scene's own picture is the sky of the day; those for dusk and night fade in and
# out as the sun moves. How light the scene is, where the sun stands and which colour the distance
# fades to are read from the picture, so any picture works. With the world clock, how fast that goes
# and how light it is come from the GM's two curves.
#
# Draw distance: Godot's own fog (scene_fog.gd) turns what is far into the colour of the horizon.
# From graphics quality 1 on, the veil also lets it dissolve into the sky and the landscape behind
# it. Nothing beyond is drawn at all (far_plane). The GM's view from above never fades.
#
# The landscape is drawn by the veil too: strips of pictures on rings around the scene, the near
# ones shifting more than the far ones as one walks.

const AssetCache := preload("res://asset_cache.gd")
const Textures := preload("res://textures.gd")

const DEFAULTS := {"on": 1, "d": 150.0, "trees": 1, "hills": 1, "mountains": 1, "clouds": 1, "size": 100.0}
const NAMED := {"day": "file:skies/Day with clouds.jpg", "dusk": "file:skies/Dusk.jpg",
		"night": "file:skies/Starry night.jpg", "overcast": "file:skies/Overcast.jpg"}
# Without the picture: [top, horizon, ambient light, sun].
const PLAIN := {
	"day": [Color(0.22, 0.42, 0.78), Color(0.66, 0.76, 0.9), Color(0.7, 0.7, 0.72), 1.0],
	"dusk": [Color(0.16, 0.12, 0.32), Color(0.95, 0.5, 0.3), Color(0.55, 0.45, 0.45), 0.6],
	"night": [Color(0.01, 0.01, 0.04), Color(0.05, 0.06, 0.13), Color(0.22, 0.24, 0.32), 0.15],
	"overcast": [Color(0.45, 0.47, 0.5), Color(0.62, 0.63, 0.65), Color(0.6, 0.62, 0.65), 0.5],
}
const DARK := Color(0.07, 0.07, 0.09)
# From far to near: picture, times around the horizon, how far away (m), height above the horizon
# (as a slope), how much of it the haze leaves at DEFAULTS.d.
const LAYERS := [
	["clouds", "file:backdrops/Clouds.png", 2.0, 5000.0, 0.34, 0.55],
	["mountains", "file:backdrops/Mountains.png", 2.0, 2500.0, 0.26, 0.6],
	["hills", "file:backdrops/Hills.png", 2.0, 900.0, 0.13, 0.7],
	["trees", "file:backdrops/Trees.png", 2.0, 400.0, 0.085, 0.8],
]
const BIGGEST := 8192              # wider pictures don't fit on every graphics card

# What the sky shader and the veil have in common.
const CODE := """
uniform sampler2D pic_a : source_color, filter_linear, repeat_enable;
uniform sampler2D pic_b : source_color, filter_linear, repeat_enable;
// Darkens the glow on the horizon of the night's picture, 1 everywhere else (_evened).
uniform sampler2D even_a : hint_default_white, filter_linear, repeat_enable;
uniform sampler2D even_b : hint_default_white, filter_linear, repeat_enable;
uniform bool has_a = false;
uniform bool has_b = false;
uniform vec4 turns = vec4(0.0);  // how far the pictures are turned (parts of a circle)
uniform float blend = 0.0;       // 0 = a, 1 = b
uniform vec3 top_a : source_color;
uniform vec3 low_a : source_color;
uniform vec3 top_b : source_color;
uniform vec3 low_b : source_color;
uniform vec3 fade : source_color;  // the colour of the distance
uniform float energy = 1.0;
uniform float band = 0.05;       // how high the haze on the horizon reaches
uniform float cover = 0.0;       // how much of the sky the scene's fog hides

vec3 one_sky(sampler2D pic, sampler2D even, bool has, float turn, vec3 top, vec3 low, vec3 d) {
	if (!has) {
		return mix(low, top, sqrt(max(d.y, 0.0)));
	}
	vec2 uv = vec2(atan(d.x, -d.z) / TAU + 0.5 + turn, acos(clamp(d.y, -1.0, 1.0)) / PI);
	return textureLod(pic, uv, 0.0).rgb * textureLod(even, uv, 0.0).rgb;
}

vec3 sky_at(vec3 d) {
	vec3 c = vec3(0.0);
	if (blend < 1.0) {
		c += one_sky(pic_a, even_a, has_a, turns.x, top_a, low_a, d) * (1.0 - blend);
	}
	if (blend > 0.0) {
		c += one_sky(pic_b, even_b, has_b, turns.y, top_b, low_b, d) * blend;
	}
	return mix(c * energy, fade, max(1.0 - smoothstep(0.0, band, d.y), cover));
}
"""
const SKY := "shader_type sky;\n" + CODE + """
void sky() {
	COLOR = sky_at(EYEDIR);
}
"""
const VEIL := """
#ifdef DISSOLVE
render_mode unshaded, fog_disabled, shadows_disabled, cull_front, depth_draw_never, depth_test_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec4 haze = vec4(0.0);  // density, or where the distance begins to fade and ends, and its curve
#else
render_mode unshaded, fog_disabled, shadows_disabled, cull_front, depth_draw_never;
#endif
""" + CODE + """
uniform sampler2D strip_0 : source_color, filter_linear, repeat_enable;
uniform sampler2D strip_1 : source_color, filter_linear, repeat_enable;
uniform sampler2D strip_2 : source_color, filter_linear, repeat_enable;
uniform sampler2D strip_3 : source_color, filter_linear, repeat_enable;
uniform vec4 shown = vec4(0.0);    // how clearly each strip shows
uniform vec4 around = vec4(1.0);
uniform vec4 tall = vec4(0.1);
uniform mat4 aside = mat4(0.0);    // columns: how far the eye is from the middle of each ring (ring = 1)
uniform vec3 lit = vec3(1.0);
varying vec3 way;

void vertex() {
	way = (MODEL_MATRIX * vec4(VERTEX, 0.0)).xyz;
}

vec3 strip(vec3 under, sampler2D pic, int i, vec3 d) {
	if (shown[i] <= 0.0 || d.y <= 0.0) {
		return under;
	}
	float flat_part = max(length(d.xz), 0.0001);
	vec2 e = d.xz / flat_part;
	vec2 o = aside[i].xy;
	float b = dot(o, e);
	float s = sqrt(max(b * b + 1.0 - dot(o, o), 0.0)) - b;  // from the eye to the ring
	float up = d.y / flat_part * s / tall[i];
	if (up >= 1.0) {
		return under;
	}
	vec2 p = o + e * s;
	vec4 t = textureLod(pic, vec2(atan(p.x, -p.y) / TAU * around[i] + float(i) * 0.37, 1.0 - up), 0.0);
	float clear = shown[i] * (i == 0 ? 1.0 : smoothstep(0.0, 0.5, up)) * (1.0 - cover);
	return i == 0 ? mix(under, t.rgb * lit, t.a * clear) : mix(under, mix(fade, t.rgb * lit, clear), t.a);
}

void fragment() {
	vec3 d = normalize(way);
	vec3 c = sky_at(d);
	c = strip(c, strip_0, 0, d);
	c = strip(c, strip_1, 1, d);
	c = strip(c, strip_2, 2, d);
	c = strip(c, strip_3, 3, d);
	ALBEDO = c;
#ifdef DISSOLVE
	float z = texture(depth_tex, SCREEN_UV).r;
	if (z > 0.0) {
		vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, z) * 2.0 - 1.0, 1.0);
		float away = length(v.xyz / v.w);
		ALPHA = haze.x > 0.0 ? 1.0 - exp(-haze.x * away) : pow(smoothstep(haze.y, haze.z, away), haze.w);
	} else {
		ALPHA = 1.0;
	}
#endif
}
"""

static var _known := {}            # picture id -> what _read found in it, without the picture

var fx                             # scene_fx.gd
var fade := DARK                   # the colour of the distance (sRGB), as bright as the scene is
var ambient := Color(0.6, 0.6, 0.6)  # the light this sky gives, before the scene's lighting dims it
var _held := {}                    # picture id -> texture, those in use
var _asked := {}                   # picture id -> true while it is fetched or read
var _failed := {}
var _sky_mat := ShaderMaterial.new()
var _veil_mats: Array[ShaderMaterial] = []  # plain, dissolving
var _veil := MeshInstance3D.new()
var _middle = null                 # where the rings stand around: the spawn point, else the origin
var _always := false               # some object is seen however far away it is
var _next_look := 0
var _seen_at: Array = []           # what the world clock made of the sky last: _clock_look()
var _any := false                  # something stands on the horizon


static func clean(d) -> Dictionary:
	var out := DEFAULTS.duplicate()
	if d is Dictionary:
		for k in DEFAULTS:
			var v = d.get(k)
			if not (v is int or v is float or v is bool) or not is_finite(float(v)):
				continue
			out[k] = (1 if v else 0) if DEFAULTS[k] is int else snappedf(maxf(0.0, float(v)), 0.01)
	return out


# A scene's sky from its data. Scenes from before there was a draw distance never had their sky
# chosen when it says dark: those that are lit and have open land get the open sky.
static func sky_of(data: Dictionary) -> Dictionary:
	var sk: Dictionary = data["sky"] if data.get("sky") is Dictionary else {"k": "dark"}
	if data.has("distance") or str(sk.get("k", "dark")) != "dark":
		return sk
	var li = data.get("lighting")
	if li is Dictionary and li.get("on"):
		return sk
	var open: bool = data.get("terrain") is Dictionary or not (data.get("rooms") is Array and not data["rooms"].is_empty())
	for g in data["grounds"] if data.get("grounds") is Array else []:
		open = open or (g is Dictionary and int(g.get("u", 0)) == 1)
	return {"k": "day"} if open else sk


# The pictures a scene needs, for the downloads (asset_cache.gd).
static func pictures(data) -> Array:
	if not data is Dictionary or not (data.has("format") or data.has("sky") or data.has("distance")):
		return []  # a change that has nothing to do with the sky
	var sk := sky_of(data)
	var k := str(sk.get("k", "dark"))
	if k == "dark":
		return []
	var out := [NAMED.get(k, str(sk.get("t", "")))]
	if sk.has("h") or sk.has("c"):
		out += [at_time(sk, "dusk"), at_time(sk, "night")]
	var dist := clean(data.get("distance"))
	for l in LAYERS:
		if dist[l[0]] == 1:
			out.append(l[1])
	return out


# The picture for "dusk" or "night": the one the GM chose, else the usual one.
static func at_time(sk: Dictionary, time: String) -> String:
	return str(sk[time]) if sk.has(time) else NAMED[time]


func _ready() -> void:
	_sky_mat.shader = Shader.new()
	_sky_mat.shader.code = SKY
	for how in ["", "#define DISSOLVE\n"]:
		var m := ShaderMaterial.new()
		m.shader = Shader.new()
		m.shader.code = "shader_type spatial;\n" + how + VEIL
		m.render_priority = RenderingServer.MATERIAL_RENDER_PRIORITY_MIN  # before all else that is see-through
		_veil_mats.append(m)
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 24
	ball.rings = 12
	_veil.mesh = ball
	_veil.material_override = _veil_mats[0]
	_veil.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_veil.extra_cull_margin = 16384.0
	_veil.ignore_occlusion_culling = true
	_veil.set_meta("no_pick", true)
	_veil.visible = false
	add_child(_veil)


# ---------------- Pictures ----------------

func _path(id: String) -> Array:
	var e: Dictionary = Textures.library().get(id, {})
	if not e.is_empty():
		return [str(e["key"]), str(e["path"])]
	var ac = AssetCache.instance
	var key := "files/" + Textures.FOLDER + "/" + id.trim_prefix("file:")
	return [key, ac.local_path(key)] if ac != null and not id.contains("/") else ["", ""]


# The picture, or null: then it is fetched and read, and the sky is made anew.
func _picture(id: String) -> Texture2D:
	if _held.has(id):
		return _held[id]
	if _asked.has(id) or _failed.has(id) or not Textures.is_valid_id(id):
		return null
	var at := _path(id)
	if at[0] == "":
		return null
	_asked[id] = true
	fx.view.tex.loading[id] = true
	var use := func():
		var task := [-1]
		var here := func(r):
			WorkerThreadPool.wait_for_task_completion(task[0])
			_asked.erase(id)
			fx.view.tex.loading.erase(id)
			if r == null:
				_failed[id] = true
				fx.view.tex.failed[id] = true
				push_warning("Could not load the sky picture %s" % id)
			else:
				_held[id] = ImageTexture.create_from_image(r["img"])
				r.erase("img")
				_known[id] = r
			fx.view.apply_sky()
		task[0] = WorkerThreadPool.add_task(func():
			var r = _read(at[1])
			if is_instance_valid(self):
				here.call_deferred(r))
	var ac = AssetCache.instance
	if FileAccess.file_exists(at[1]) and not at[0].begins_with("files/") or ac == null or not ac.ensure([at[0]], use):
		use.call()
	return null


# In the background: {img, low = colour above the horizon, mean, sun = way to the brightest spot,
# even = what takes the glow of a far town or a sunset off a night's horizon (else the night has a light
# that wanders around the scene with the hour), low_even = low without it}.
static func _read(path: String):
	var img := Textures.read_file(path)
	if img == null or img.is_empty():
		return null
	if img.get_width() > BIGGEST:
		img.resize(BIGGEST, maxi(1, img.get_height() * BIGGEST / img.get_width()))
	img.convert(Image.FORMAT_RGBA8 if img.detect_alpha() != Image.ALPHA_NONE else Image.FORMAT_RGB8)
	var small: Image = img.duplicate()
	small.convert(Image.FORMAT_RGB8)
	small.resize(64, 64, Image.INTERPOLATE_LANCZOS)
	var low := Color(0, 0, 0)
	var mean := Color(0, 0, 0)
	var best := -1.0
	var sun := Vector2.ZERO
	for y in 32:
		for x in 64:
			var c := small.get_pixel(x, y)
			mean += c / 2048.0
			if y >= 26 and y < 30:  # not the lowest: often land
				low += c.srgb_to_linear() / 256.0
			var bright := c.get_luminance()
			if bright > best:
				best = bright
				sun = Vector2((x + 0.5) / 64.0, (y + 0.5) / 64.0)
	var even := _evened(small)
	var low_even := Color(0, 0, 0)
	for y in range(26, 30):
		for x in 64:
			low_even += (small.get_pixel(x, y) * even.get_pixel(x, y)).srgb_to_linear() / 256.0
	return {"img": img, "low": low.linear_to_srgb(), "mean": mean, "sun": sun, "even": even, "low_even": low_even.linear_to_srgb()}


# How much to darken each part of a small sky picture, colour by colour, so that its horizon is no
# brighter than the sky usually is higher up. Nothing changes high up (stars, the Milky Way).
static func _evened(small: Image) -> Image:
	var soft: Image = small.duplicate()
	soft.resize(48, 48, Image.INTERPOLATE_BILINEAR)
	soft.resize(64, 64, Image.INTERPOLATE_CUBIC)
	var usual := Color()
	for c in 3:
		var high := []
		for y in range(4, 20):
			for x in 64:
				high.append(soft.get_pixel(x, y)[c])
		high.sort()
		usual[c] = high[high.size() / 2]
	var out := Image.create_empty(64, 64, false, Image.FORMAT_RGB8)
	for y in 64:
		var near := smoothstep(16.0, 25.0, y)
		for x in 64:
			var g := Color()
			for c in 3:
				g[c] = lerpf(1.0, minf(1.0, usual[c] / maxf(soft.get_pixel(x, y)[c], 0.001)), near)
			out.set_pixel(x, y, g)
	return out


func forget_failures() -> void:
	_failed.clear()


# ---------------- The sky ----------------

# One of the skies that are shown (time: "dusk", "night" or "" = the scene's own): {tex, top, low, ambient, sun = light 0-1, at = where its sun is or null}.
func _one(id: String, shown := true, time := "") -> Dictionary:
	var word = NAMED.find_key(id)
	var p: Array = PLAIN[time if time != "" else word if word != null else "day"]
	var out := {"tex": _picture(id) if shown else null, "top": p[0], "low": p[1], "ambient": p[2], "sun": p[3], "at": null}
	if out["tex"] != null or (not shown and _known.has(id)):
		var k: Dictionary = _known[id]
		var bright: float = k["mean"].get_luminance()
		var day := smoothstep(0.15, 0.5, bright)
		var light := (PLAIN["night"][2] as Color).lerp(PLAIN["day"][2], day)
		var hue: Color = k["mean"] / maxf(bright, 0.01)
		out["ambient"] = light * Color.WHITE.lerp(hue, 0.35)
		out["ambient"].a = 1.0
		out["sun"] = maxf(day, 0.15)
		out["low"] = k["low"]
		out["at"] = k["sun"]
		if time == "night" or id == NAMED["night"]:
			out["low"] = k["low_even"]
			if not k.has("even_tex"):
				k["even_tex"] = ImageTexture.create_from_image(k["even"])
			out["even"] = k["even_tex"]
	return out


# Puts the sky up; scene_fx.gd adjust_env dims it afterwards (energy).
func apply() -> void:
	var view = fx.view
	var env: Environment = view.env
	var sky: Dictionary = view.sky
	view._sky_waiting = ""
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.background_energy_multiplier = 1.0
	if sky["k"] == "dark":
		_held.clear()
		fade = DARK
		env.background_mode = Environment.BG_COLOR
		env.background_color = DARK
		env.ambient_light_color = Color(0.6, 0.6, 0.6)
		if view.sun != null:
			view.sun.light_energy = 1.0
			view.sun.rotation_degrees = Vector3(-55, 30, 0)
		return
	var ids: Array = [sky["t"], sky["t"]]
	var times := ["", ""]
	var mixed := 0.0
	var hour: float = view.sky_hour()
	var clocked: bool = sky.has("c")
	_seen_at = _clock_look() if clocked else []
	# How high the sun stands: 1 = noon, 0 = sunrise and sunset, -1 = midnight.
	var e := sin((hour - 6.0) / 12.0 * PI) if hour >= 0.0 else 1.0
	if hour >= 0.0:
		# Night, then dusk, then the scene's own sky as the sun climbs.
		var dawn := smoothstep(-0.25, 0.05, e)
		var day := smoothstep(0.05, 0.35, e)
		if clocked:
			dawn = minf(_seen_at[1] * 2.0, 1.0)
			day = maxf(_seen_at[1] * 2.0 - 1.0, 0.0)
		times = ["night", "dusk"] if day <= 0.0 else ["dusk", ""]
		ids = times.map(func(w): return at_time(sky, w) if w != "" else sky["t"])
		mixed = dawn if day <= 0.0 else day
	var a := _one(ids[0], true, times[0])
	var b := _one(ids[1], true, times[1])
	ambient = (a["ambient"] as Color).lerp(b["ambient"], mixed)
	var shine := lerpf(a["sun"], b["sun"], mixed)
	if clocked:
		# As bright as the curve says, measured by what the scene's own sky gives by day.
		if not _known.has(sky["t"]):
			_picture(sky["t"])  # (at night only its brightness is needed)
		var own := _one(sky["t"], false)
		var want: float = own["ambient"].get_luminance() * _seen_at[2]
		ambient *= want / maxf(ambient.get_luminance(), 0.01)
		ambient.a = 1.0
		shine = own["sun"] * _seen_at[2]
	env.ambient_light_color = ambient
	var turn := [0.0, 0.0]
	if view.sun != null:
		view.sun.light_energy = shine
		view.sun.rotation_degrees = Vector3(-55, 30, 0)
		if hour >= 0.0:
			view.sun.light_energy *= smoothstep(-0.05, 0.3, e)
			var yaw: float = 30.0 - (hour - 12.0) * 15.0
			view.sun.rotation_degrees = Vector3(-clampf(e * 90.0, 8.0, 85.0), yaw, 0)
			for i in 2:  # the pictures turn with the sun
				var at = [a, b][i]["at"]
				if at != null:
					turn[i] = fposmod(at.x - (0.5 + 0.5 - yaw / 360.0), 1.0)
		elif a["at"] != null:
			# The light comes from where the picture is brightest, so shadows fit it.
			view.sun.rotation_degrees = Vector3(-clampf((0.5 - a["at"].y) * 180.0, 25.0, 85.0), -(a["at"].x - 1.0) * 360.0, 0)
	fade = (a["low"] as Color).srgb_to_linear().lerp((b["low"] as Color).srgb_to_linear(), mixed).linear_to_srgb()
	var strips := []
	for l in LAYERS:
		strips.append(_picture(l[1]) if view.distance[l[0]] == 1 else null)
	_any = strips.any(func(t): return t != null)
	for m in [_sky_mat] + _veil_mats:
		m.set_shader_parameter("pic_a", a["tex"])
		m.set_shader_parameter("pic_b", b["tex"])
		m.set_shader_parameter("even_a", a.get("even"))
		m.set_shader_parameter("even_b", b.get("even"))
		m.set_shader_parameter("has_a", a["tex"] != null)
		m.set_shader_parameter("has_b", b["tex"] != null)
		m.set_shader_parameter("turns", Vector4(turn[0], turn[1], 0, 0))
		m.set_shader_parameter("blend", mixed)
		for n in [["a", a], ["b", b]]:
			m.set_shader_parameter("top_" + n[0], n[1]["top"])
			m.set_shader_parameter("low_" + n[0], n[1]["low"])
	for m in _veil_mats:
		for i in LAYERS.size():
			m.set_shader_parameter("strip_%d" % i, strips[i])
	var keep := ids + LAYERS.filter(func(l): return view.distance[l[0]] == 1).map(func(l): return l[1])
	for id in _held.keys():
		if not id in keep:
			_held.erase(id)
	if _asked.has(sky["t"]) or _failed.has(sky["t"]):
		view._sky_waiting = sky["t"]
	if not env.sky is Sky or env.sky.sky_material != _sky_mat:
		env.sky = Sky.new()
		env.sky.radiance_size = Sky.RADIANCE_SIZE_64
		env.sky.sky_material = _sky_mat
	env.background_mode = Environment.BG_SKY


# How bright the scene is now, and how far one sees in it. fog: the scene's fog as it is drawn
# (scene_fog.gd): {colour, cover, haze}.
func show_as(fog: Dictionary, above: bool) -> void:
	var view = fx.view
	var dark: bool = view.sky["k"] == "dark"
	var dissolve: bool = not above and fog["haze"] != Vector4.ZERO and fx.quality > 0
	_veil.visible = not dark and (dissolve or _any)
	if dark:
		return
	_veil.material_override = _veil_mats[1 if dissolve else 0]
	var d: float = view.distance["d"] if view.distance["on"] == 1 and not above else 0.0
	var band := 0.04 + (9.0 / maxf(d, 9.0) if d > 0.0 else 0.0)
	var energy := pow(fx.strength, 1.0 / 2.2)  # these shaders count in screen colours
	var bright := clampf(ambient.srgb_to_linear().get_luminance() / 0.45, 0.0, 1.0) * energy
	for m in [_sky_mat] + _veil_mats:
		_put(m, "fade", fog["colour"])
		_put(m, "energy", energy)
		_put(m, "band", band)
		_put(m, "cover", fog["cover"])
	var shown := Vector4.ZERO
	var tall := Vector4.ONE
	var around := Vector4.ONE
	for i in LAYERS.size():
		var l: Array = LAYERS[i]
		if view.distance[l[0]] == 1 and _held.has(l[1]) and view.distance["size"] > 0.0:
			# Thick air hides what is far: half as clear at a quarter of the usual distance.
			shown[i] = l[5] * (1.0 if d <= 0.0 else minf(1.25 * d / (d + DEFAULTS["d"] * 0.25), 1.2))
			shown[i] = minf(shown[i], 1.0)
		tall[i] = l[4] * maxf(view.distance["size"], 0.01) / 100.0
		around[i] = l[2]
	for m in _veil_mats:
		m.set_shader_parameter("shown", shown)
		m.set_shader_parameter("tall", tall)
		m.set_shader_parameter("around", around)
		m.set_shader_parameter("lit", Vector3(bright, bright, bright))
	_veil_mats[1].set_shader_parameter("haze", fog["haze"])


# Setting the sky's material makes its reflections anew: only when something changed.
func _put(m: ShaderMaterial, key: String, v) -> void:
	if m.get_shader_parameter(key) != v:
		m.set_shader_parameter(key, v)


# How far the camera has to draw on a player's screen.
func far_plane() -> float:
	var env: Environment = fx.view.env
	if Time.get_ticks_msec() > _next_look:
		_next_look = Time.get_ticks_msec() + 500
		_always = fx.view.sees_always()
	if env == null or not env.fog_enabled or env.fog_mode != Environment.FOG_MODE_DEPTH or _always:
		return 4000.0
	return maxf(env.fog_depth_end * 1.05, 10.0)


# [hour, sky curve, light curve] now.
func _clock_look() -> Array:
	var h: float = fx.view.clock.sky_hour()
	return [h, fx.view.clock.value("sky", h), fx.view.clock.value("light", h)]


func _process(_delta: float) -> void:
	if fx.view.sky.has("c") and fx.view.env != null and fx.view.sky["k"] != "dark":
		# Only when there is a difference to see (0.02 h = a third of a degree of the sun's way).
		var now := _clock_look()
		if _seen_at.is_empty() or absf(now[0] - _seen_at[0]) > 0.02 or absf(now[1] - _seen_at[1]) > 0.002 or absf(now[2] - _seen_at[2]) > 0.002:
			fx.apply_env()
	if not _veil.visible:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var at := cam.global_position
	_veil.global_position = at
	_veil.scale = Vector3.ONE * cam.far * 0.95
	var middle: Vector3 = fx.view.spawn if fx.view.spawn != null else Vector3.ZERO
	var off := Vector2(at.x - middle.x, 0.0 if fx.view.road.on() else at.z - middle.z)  # (they go along with a party on the road)
	var rings := Projection(Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO)
	for i in LAYERS.size():
		var o: Vector2 = off / LAYERS[i][3]
		o /= 1.0 + o.length() * 1.6  # never reached, however far one walks
		rings[i] = Vector4(o.x, o.y, 0, 0)
	for m in _veil_mats:
		m.set_shader_parameter("aside", rings)
