extends Node3D
# Rain, snow and wind of a SceneView (a child of scene_fx.gd).
#
# Scene data (scene_view.gd keeps it, this draws it); {} = this scene never had any:
#   "weather": {k "clear" | "rain" | "snow", a = strength in percent (100 = steady),
#               w = wind (m/s), dir = where it blows to in degrees (0 = up on the map, 90 = right)}
# The wind blows without rain or snow too: from about 2 m/s on it is heard, from 4 m/s on thin streaks
# of dust fly by, and it carries smoke, flames and the mist outside along.
# scene_view.weather_over = what a script or the GM in Play mode made of it, for now.
#
# No physics and no particle nodes: the shader works out where every drop is from its
# number and the time, in a box around the eyes. What it may not fall through comes from
# the cover map: for every quarter square around the eyes the height of the highest thing
# there (roof, upper floor, terrain, object). Drops below it aren't drawn, splashes lie on
# it. So it is dry under every roof, while the rain outside shows through doors and windows.
# The map is made in tiles, a little per frame, and only when something there changed.
# Graphics quality (scene_fx.gd) sets how many drops there are and how far they go.
#
# The shaders are adapted from NIMBLUX Lite rain (https://github.com/kai777123/godot-4-free-rain-vfx):
#
# MIT License. Copyright (c) 2026 gennai
# Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
# associated documentation files (the "Software"), to deal in the Software without restriction, including
# without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the
# following conditions: The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT
# LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO
# EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
# IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR
# THE USE OR OTHER DEALINGS IN THE SOFTWARE.

const Rooms := preload("res://rooms.gd")
const Props := preload("res://props.gd")
const Sounds := preload("res://sounds.gd")
const Effects := preload("res://effects.gd")
const FLAKE := "res://weather/circle_05.png"  # CC0, see weather/CREDITS.md
const DEFAULTS := {"k": "clear", "a": 100.0, "w": 1.0, "dir": 90.0, "v": 1.0}  # v = how loud it is
const KINDS := {
	"rain": {"fall": 13.0, "size": 0.014, "stretch": 0.045, "color": Color(0.74, 0.79, 0.86, 0.6), "count": [3000, 8000, 16000], "sound": "rain"},
	"snow": {"fall": 1.1, "size": 0.045, "stretch": 0.0, "color": Color(0.95, 0.97, 1.0, 0.9), "count": [2500, 6000, 12000], "sound": ""},
}
# The wind itself; it falls as rain does, only hardly.
const WIND := {"fall": 0.5, "size": 0.022, "stretch": 0.11, "color": Color(0.9, 0.88, 0.82, 0.6), "count": [600, 1200, 2400], "sound": "wind"}
const CALM := 2.0                    # m/s: up to here nobody hears it
const STORM := 10.0                  # m/s: here it is as loud as steady rain
const SPLASHES := [500, 1200, 2400]   # by quality
const REACH := [11.0, 14.0, 18.0]    # squares of weather around the eyes, by quality
const HEIGHT := 14.0                 # of the box the drops are in
const CELL := 0.25                   # of the cover map
const MAP := 256                     # cells a side; the map repeats every MAP * CELL squares
const TILE := 32                     # cells a side
const MOST_REACH := (MAP - TILE) * CELL / 2.0  # what surely fits the map
const DRY := 1.0e6                   # cover where nothing is known yet
const BUDGET_USEC := 2000            # making the map takes at most about this long per frame
const HEAD := 0.5                    # a roof counts when it is this far above the feet
const EARS := [1.5, 4.0, 8.0, 14.0]  # how far away open sky is looked for, for the sound

const HASH := """
uint pcg(uint v) {
	uint state = v * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return (word >> 22u) ^ word;
}
float rand(uint n) {
	return float(pcg(n) >> 8u) / 16777215.0;
}
vec4 rand4(uint index, uint stream) {
	uint h = pcg(index ^ pcg(1u + stream * 9973u));
	return vec4(rand(h), rand(h + 1u), rand(h + 2u), rand(h + 3u));
}
uniform sampler2D cover : filter_nearest, repeat_enable;
float cover_at(vec2 p) {
	return texelFetch(cover, ivec2(mod(floor(p / CELL), MAP)), 0).r;
}
"""
# The scene's lights light it from every side (the falloff of scene_fx.gd LIGHT_CODE).
const LIT := """
global uniform sampler2D lamps_info : filter_nearest, repeat_disable;  // lamp_share.gd
void light() {
	float lit = ATTENUATION * 0.5;
	if (LIGHT_IS_DIRECTIONAL) {
		DIFFUSE_LIGHT += LIGHT_COLOR / PI * lit;
	}
	if (!LIGHT_IS_DIRECTIONAL) {
		float x = pow(max(1.0 - sqrt(clamp(ATTENUATION, 0.0, 1.0)), 0.0), 0.25);
		lit = pow(clamp((1.0 - x) / max(1.0 - texelFetch(lamps_info, ivec2(int(SPECULAR_AMOUNT * 0.5), 1), 0).w, 0.001), 0.0, 1.0), 2.2);
		DIFFUSE_LIGHT = max(DIFFUSE_LIGHT, LIGHT_COLOR / PI * lit);
	}
}
"""
const HEADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, world_vertex_coords, shadows_disabled, specular_disabled%s;
const float CELL = 0.25;
const float MAP = 256.0;
"""
const DROPS := """
uniform vec3 centre;
uniform vec3 box = vec3(28.0, 14.0, 28.0);
uniform vec3 moved;            // how far everything has fallen and blown so far
uniform vec3 velocity = vec3(0.0, -13.0, 0.0);
uniform float amount = 1.0;
uniform float size = 0.014;
uniform float stretch = 0.045; // length of a streak in seconds; 0 = flakes
uniform float time = 0.0;
uniform vec4 color : source_color = vec4(1.0);
uniform sampler2D flake : filter_linear_mipmap, repeat_disable;
varying float strength;
varying float tone;

void vertex() {
	uint i = uint(VERTEX.x + 0.5);
	vec2 corner = UV;
	vec4 r = rand4(i, 0u);
	vec4 r2 = rand4(i, 1u);
	strength = 0.0;
	tone = 0.85 + 0.3 * r2.w;
	VERTEX = centre;
	NORMAL = vec3(0.0, 1.0, 0.0);
	if (r.w < amount) {
		float speed = 1.0 + (r2.x * 2.0 - 1.0) * 0.2;
		vec3 lo = centre - box * 0.5;
		vec3 p = r.xyz * box + moved * vec3(1.0, speed, 1.0);
		if (stretch == 0.0) {
			p.xz += vec2(sin(time * (0.6 + r2.x) + r.x * TAU), cos(time * (0.5 + r2.y) + r.z * TAU)) * 0.25;
		}
		p = lo + mod(p - lo, box);
		vec3 rel = (p - centre) / (box * 0.5);
		float fade = 1.0 - smoothstep(0.7, 1.0, length(rel.xz));
		fade *= 1.0 - smoothstep(0.8, 1.0, abs(rel.y));
		vec3 to_eye = INV_VIEW_MATRIX[3].xyz - p;
		float dist = max(length(to_eye), 0.001);
		fade *= smoothstep(0.4, 1.0, dist);
		if (fade > 0.0 && p.y > cover_at(p.xz)) {
			float real = size * (1.0 + (r2.z * 2.0 - 1.0) * 0.35);
			float wide = max(real, dist * 0.0026);  // never thinner than a pixel, but fainter
			strength = fade * clamp(real / wide, 0.0, 1.0);
			vec3 n = to_eye / dist;
			if (stretch > 0.0) {
				vec3 v = velocity * vec3(1.0, speed, 1.0);
				vec3 side = normalize(cross(normalize(v), n) + vec3(1e-5, 0.0, 0.0));
				VERTEX = p - v * stretch * (1.0 - corner.y) + side * (corner.x - 0.5) * wide;
			} else {
				vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), n) + vec3(1e-5, 0.0, 0.0));
				VERTEX = p + (side * (corner.x - 0.5) + cross(n, side) * (corner.y - 0.5)) * wide * 2.0;
			}
		}
	}
}

void fragment() {
	float a;
	if (stretch > 0.0) {
		a = (1.0 - abs(UV.x * 2.0 - 1.0)) * smoothstep(0.0, 0.85, UV.y) * (1.0 - smoothstep(0.94, 1.0, UV.y));
	} else {
		a = texture(flake, UV).r;  // white on black
	}
	ALBEDO = color.rgb * tone;
	ROUGHNESS = 1.0;
	ALPHA = clamp(a * strength * color.a, 0.0, 1.0);
}
"""
const SPLASH := """
uniform vec3 centre;
uniform float reach = 9.0;
uniform float time = 0.0;
uniform float amount = 1.0;
uniform vec4 color : source_color = vec4(1.0);
varying float phase;
varying float strength;
varying vec4 random;

void vertex() {
	uint i = uint(VERTEX.x + 0.5);
	vec4 r = rand4(i, 7u);
	float t = time * (0.9 + 0.5 * r.x) + r.y * 8.0;
	phase = fract(t);
	random = rand4(i * 7919u + uint(floor(t)), 11u);
	strength = 0.0;
	vec2 corner = UV;
	VERTEX = centre;
	NORMAL = vec3(0.0, 1.0, 0.0);
	if (random.z < amount && phase < 0.46) {
		vec2 lo = centre.xz - reach;
		vec2 at = lo + mod(random.xy * reach * 2.0 - lo, reach * 2.0);
		float y = cover_at(at);
		vec3 p = vec3(at.x, y, at.y);
		vec3 to_eye = INV_VIEW_MATRIX[3].xyz - p;
		float fade = 1.0 - smoothstep(reach * 0.6, reach, distance(at, centre.xz));
		if (fade > 0.0 && y < 1.0e5) {
			float s = 0.2 * (0.7 + 0.6 * random.w);
			vec3 side = normalize(cross(vec3(0.0, 1.0, 0.0), vec3(to_eye.x, 0.0, to_eye.z)) + vec3(1e-4, 0.0, 0.0));
			VERTEX = p + side * (corner.x - 0.5) * s + vec3(0.0, (1.0 - corner.y) * s * 0.75, 0.0);
			strength = fade;
		}
	}
}

void fragment() {
	float life = clamp(phase * 2.2, 0.0, 1.0);
	vec2 p = vec2(UV.x - 0.5, 1.0 - UV.y);
	float a = 0.0;
	for (int i = 0; i < 7; i++) {
		float f = float(i);
		float turn = (f / 6.0 - 0.5) * 2.2 + (random.x - 0.5) * 0.4;
		float speed = 0.55 + 0.35 * fract(random.y * 7.0 + f * 0.37);
		vec2 c = vec2(sin(turn) * speed * 0.45, cos(turn) * speed * 1.25) * life - vec2(0.0, 1.35 * life * life);
		c.y = max(c.y, 0.0);
		float r = 0.035 * (1.0 - life * 0.5);
		a += 1.0 - smoothstep(r * 0.4, r, length(p - c));
	}
	a += (1.0 - smoothstep(0.0, 0.04, abs(p.x))) * (1.0 - smoothstep(0.0, 0.35 * (1.0 - life) + 0.001, p.y)) * (1.0 - life) * 0.7;
	ALBEDO = color.rgb;
	ROUGHNESS = 1.0;
	ALPHA = clamp(a * (1.0 - life * 0.7) * strength * color.a, 0.0, 1.0);
}
"""

static var _shaders := {}
static var _meshes := {}
static var _roofy: RegEx
static var _roofy_kinds := {}     # kind -> whether it is a roof

var fx                            # scene_fx.gd
var from_above := Callable()      # set by main: true while the GM looks from above
var gm_shows := Callable()        # set by main: the GM's own "Weather" switch
var own_only := Callable()        # set by main: true while the GM builds the scene (Scene mode): only its own weather

var _layers := {}                 # kind -> {node, mat, now: strength (1 = 100 %), moved: Vector3, sound: AudioStreamPlayer or null}
var _splash: MeshInstance3D
var _splash_mat: ShaderMaterial
var _wind := Vector2.ZERO
var _fade := 0.0                  # seconds the change under way takes
var _time := 0.0
var _tint := Color.WHITE
var _q := -1

# The cover map.
var _texture: ImageTexture
var _cells := PackedFloat32Array()
var _held := {}                   # place in the map -> the tile it holds
var _stale := {}                  # tile -> true: something there changed
var _made := {}                   # tile -> msec when it was made
var _job := {}                    # the tile being made: {k, cells, props: [id, ...], i}
var _todo := {}                   # objects whose place isn't known yet
var _spots := {}                  # object id -> {box: AABB, tiles: [...], meshes: [[MeshInstance3D], ...]}
var _on_tile := {}                # tile -> {object id: true}
var _sig := 0
var _new_sig := 0
var _steady := 0
var _t_look := 0.0

# The sound.
var _open: PackedFloat32Array     # per direction and distance: how open the way out is there (0-1)
var _open_i := 0
var _outside := 1.0               # 1 = in the open, 0 = shut in
var _loud := 1.0                  # the weather's own volume, on its way to what it is set to
var _t_carry := 0.0
var _roofy_ids: Array = []
var _roofy_gen := -1
var _roofy_sum := 0               # changes when other objects are roofs
var _roof_spots := {}             # id of such an object -> [its node, where it was, _spot_of]
var _t_roofy := 0
var _turn := 0                    # whose shelter _carry looks up next


static func clean(d) -> Dictionary:
	if not d is Dictionary or d.is_empty():
		return {}
	var out := DEFAULTS.duplicate()
	if KINDS.has(str(d.get("k", ""))):
		out["k"] = str(d["k"])
	for k in ["a", "w", "dir", "v"]:
		var v = d.get(k)
		if (v is int or v is float) and is_finite(float(v)):
			out[k] = snappedf(float(v) if k == "dir" else maxf(0.0, float(v)), 0.0001)
	return out


func _ready() -> void:
	_open.resize(12 * EARS.size())
	_splash = _new_node()
	_splash_mat = _splash.material_override


func _new_node() -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.material_override = ShaderMaterial.new()
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.set_meta("no_pick", true)
	n.visible = false
	add_child(n)
	return n


# On low quality lamps don't light it: every lamp would draw it once more.
static func _shader(code: String, lit: bool) -> Shader:
	var key := [code, lit]
	if not _shaders.has(key):
		var s := Shader.new()
		s.code = HEADER % ("" if lit else ", unshaded") + HASH + code + (LIT if lit else "")
		_shaders[key] = s
	return _shaders[key]


# `count` quads: each corner has its quad's number in x, and which corner it is in UV.
static func _quads(count: int) -> ArrayMesh:
	if _meshes.has(count):
		return _meshes[count]
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var index := PackedInt32Array()
	verts.resize(count * 4)
	uvs.resize(count * 4)
	index.resize(count * 6)
	for i in count:
		for c in 4:
			verts[i * 4 + c] = Vector3(i, c % 2, 0)
			uvs[i * 4 + c] = Vector2(c % 2, c / 2)
		for c in 6:
			index[i * 6 + c] = i * 4 + [0, 1, 3, 0, 3, 2][c]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = index
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_meshes[count] = m
	return m


# ---------------- What falls ----------------

# The weather there is now, with every key of DEFAULTS.
func now() -> Dictionary:
	var v = fx.view
	var w: Dictionary = v.weather if v.weather_over == null or (own_only.is_valid() and own_only.call()) else v.weather_over
	return DEFAULTS if w.is_empty() else w


# The weather changed: it gets there in `seconds`.
func change(seconds := 0.0) -> void:
	_fade = seconds
	if seconds <= 0.0:
		for k in _layers:
			_layers[k]["now"] = _wanted(k)
		_wind = _wanted_wind()


func _wanted(kind: String) -> float:
	var w := now()
	if kind == "wind":
		return maxf(0.0, float(w["w"]) - CALM) / (STORM - CALM)
	return float(w["a"]) / 100.0 if w["k"] == kind else 0.0


func _wanted_wind() -> Vector2:
	var w := now()
	var a := deg_to_rad(w["dir"])
	return Vector2(sin(a), -cos(a)) * float(w["w"])


# The wind on its way to what it is set to, in m/s, with its gusts.
func wind_now() -> Vector2:
	return _wind * (1.0 + 0.25 * sin(_time * 0.9) * sin(_time * 0.37 + 1.0))


# Whether this weather can be heard.
static func heard(w: Dictionary) -> bool:
	return w.get("k", "clear") == "rain" or float(w.get("w", 0.0)) > CALM


# Whether something is outside, where the wind gets at it.
func is_open(n: Node3D) -> bool:
	var v = fx.view
	_roofs_of_objects()  # (their list may be a second old: the answer goes with it)
	var key := hash([v._load_gen, v._build_gen, v.roofs.size(), v.props.size(), _roofy_sum, v.props_moved, n.global_position.snappedf(0.1)])
	if n.get_meta("open_key", 0) != key:
		n.set_meta("open_key", key)
		n.set_meta("open", not inside(n.global_position))
	return n.get_meta("open")


# The even light, without lamps: what all sides of a thing get (linear).
func even_light(outside: bool) -> Color:
	var env: Environment = fx.view.env
	if env == null:
		return Color.WHITE
	var light: Color = env.ambient_light_color.srgb_to_linear()
	if outside and fx.view.sun != null:
		light += fx.view.sun.light_color.srgb_to_linear() * fx.view.sun.light_energy * 0.5
	return Color(minf(light.r, 1.0), minf(light.g, 1.0), minf(light.b, 1.0))


# The scene's light changed. Only for low quality: else the lights do it.
func refresh() -> void:
	if fx == null or fx.view.env == null:
		return
	_tint = even_light(true).linear_to_srgb()
	_q = -1


# With darkness in the scene it is drawn first, as the mist is (scene_fog.gd).
func behind_darkness(on: bool) -> void:
	for l in _layers.values():
		l["mat"].render_priority = -1 if on else 0
	_splash_mat.render_priority = -1 if on else 0


static func _of(kind: String) -> Dictionary:
	return WIND if kind == "wind" else KINDS[kind]


func _layer(kind: String) -> Dictionary:
	if not _layers.has(kind):
		var n := _new_node()
		var player: AudioStreamPlayer = null
		if _of(kind)["sound"] != "" and fx.sounds != null:
			player = AudioStreamPlayer.new()
			player.bus = Sounds.BUS_WEATHER
			player.volume_db = -80.0
			add_child(player)
			fx.sounds.fetch_loop(_of(kind)["sound"], func(s: AudioStream): player.stream = s)
		_layers[kind] = {"node": n, "mat": n.material_override, "now": 0.0 if _fade > 0.0 else _wanted(kind), "moved": Vector3.ZERO, "sound": player}
		_q = -1
	return _layers[kind]


func _process(delta: float) -> void:
	if fx == null or fx.view == null:
		return
	var want: String = now()["k"]
	if KINDS.has(want):
		_layer(want)
	if _wanted("wind") > 0.0:
		_layer("wind")
	var any := false
	for k in _layers:
		var l: Dictionary = _layers[k]
		l["now"] = move_toward(l["now"], _wanted(k), delta * maxf(1.0, maxf(l["now"], _wanted(k))) / maxf(_fade, 0.001))
		any = any or l["now"] > 0.0
	_wind = _wind.lerp(_wanted_wind(), 1.0 if _fade <= 0.0 else minf(1.0, delta * 3.0 / _fade))
	_time += delta
	_carry(delta)
	var above: bool = from_above.is_valid() and from_above.call()
	var shown: bool = any and (not above or not gm_shows.is_valid() or gm_shows.call())
	var cam := get_viewport().get_camera_3d()
	if not shown or cam == null:
		for l in _layers.values():
			l["node"].visible = false
			if l["sound"] != null:
				l["sound"].stop()
		_splash.visible = false
		if not any and not _held.is_empty():
			forget()
		return
	var q := clampi(fx.quality, 0, 2)
	var eye := cam.global_position
	var centre := eye + Vector3(0, 2.0, 0)
	var reach: float = REACH[q]
	var high := HEIGHT
	if above:
		# Around what the GM looks at, not around the camera high above it.
		var ahead := -cam.global_basis.z
		var far := clampf((eye.y - fx.view.edit_level) / maxf(-ahead.y, 0.05), 1.0, 100000.0)
		reach = clampf(far * 0.9, reach, MOST_REACH)
		high = clampf(far, HEIGHT, 30.0)
		centre = eye + ahead * far + Vector3(0, high * 0.4, 0)
	_look()
	_make_map(Vector2(centre.x, centre.z), reach)
	if q != _q:
		_set_quality(q)
	var box := Vector3(reach * 2.0, high, reach * 2.0)
	var aabb := AABB(centre - box * 0.6, box * 1.2)
	for k in _layers:
		var l: Dictionary = _layers[k]
		var n: MeshInstance3D = l["node"]
		n.visible = l["now"] > 0.0
		if not n.visible:
			continue
		var many: int = _of(k)["count"][q] * maxi(1, ceili(l["now"])) * (2 if above else 1)  # it is a bigger box
		var mesh := _quads(many)
		if n.mesh != mesh:
			n.mesh = mesh
		n.custom_aabb = aabb
		var v := Vector3(_wind.x, -float(_of(k)["fall"]), _wind.y)
		l["moved"] = (l["moved"] as Vector3) + v * delta
		if (l["moved"] as Vector3).length() > 20000.0:
			l["moved"] = Vector3.ZERO  # keeps the numbers exact
		var m: ShaderMaterial = l["mat"]
		m.set_shader_parameter("centre", centre)
		m.set_shader_parameter("box", box)
		m.set_shader_parameter("moved", l["moved"])
		m.set_shader_parameter("velocity", v)
		m.set_shader_parameter("amount", l["now"] / maxi(1, ceili(l["now"])) if k != "wind" else minf(1.0, maxf(0.0, l["now"] - 0.25)))
		m.set_shader_parameter("time", _time)
	var rain: float = _layers["rain"]["now"] if _layers.has("rain") else 0.0
	_splash.visible = rain > 0.0
	if _splash.visible:
		var many2: int = SPLASHES[q] * maxi(1, ceili(rain))
		if _splash.mesh != _quads(many2):
			_splash.mesh = _quads(many2)
		_splash.custom_aabb = aabb
		_splash_mat.set_shader_parameter("centre", centre)
		_splash_mat.set_shader_parameter("reach", minf(reach, 10.0))
		_splash_mat.set_shader_parameter("time", _time)
		_splash_mat.set_shader_parameter("amount", rain / maxi(1, ceili(rain)))
	_hear(eye, above, delta)


# The wind carries what burns and smokes along, unless it stands inside.
func _carry(delta: float) -> void:
	_t_carry -= delta
	if _t_carry > 0.0:
		return
	_t_carry = 0.2
	var list := get_tree().get_nodes_in_group(Effects.IN_WIND)
	if list.is_empty():
		return
	# One at a time: a big scene has many roofs. New ones at once, a few ms of them.
	var fresh := list.filter(func(p): return not p.has_meta("open_key"))
	var start := Time.get_ticks_usec()
	for p in fresh:
		is_open(p)
		if Time.get_ticks_usec() - start > 3000:
			break
	if fresh.is_empty():
		_turn = (_turn + 1) % list.size()
		is_open(list[_turn])
	var push := wind_now() * 0.12
	for p: CPUParticles3D in list:
		p.gravity = p.get_meta("gravity") + (Vector3(push.x, 0, push.y) if p.get_meta("open", false) else Vector3.ZERO)


func _set_quality(q: int) -> void:
	_q = q
	var lit := q > 0
	for k in _layers:
		var m: ShaderMaterial = _layers[k]["mat"]
		m.shader = _shader(DROPS, lit)
		m.set_shader_parameter("size", _of(k)["size"])
		m.set_shader_parameter("stretch", _of(k)["stretch"])
		m.set_shader_parameter("color", _shade(_of(k)["color"], lit))
		m.set_shader_parameter("cover", _texture)
		if k == "snow" and ResourceLoader.exists(FLAKE):
			m.set_shader_parameter("flake", load(FLAKE))
	_splash_mat.shader = _shader(SPLASH, lit)
	_splash_mat.set_shader_parameter("color", _shade(Color(0.78, 0.83, 0.9, 0.65), lit))
	_splash_mat.set_shader_parameter("cover", _texture)


func _shade(c: Color, lit: bool) -> Color:
	return c if lit else Color(c.r * _tint.r, c.g * _tint.g, c.b * _tint.b, c.a)


# ---------------- Sound ----------------

# Full in the open; indoors dull and softer, less so near an open door or window, and
# softer still the more lies between the ears and the sky.
func _hear(ear: Vector3, above: bool, delta: float) -> void:
	var sky := _cover(Vector2(ear.x, ear.z))
	var want := 1.0
	if not above and sky > ear.y:
		for i in 4:  # a few directions per frame
			_open_i = (_open_i + 1) % _open.size()
			var a := TAU * float(_open_i % 12) / 12.0
			var d: float = EARS[_open_i / 12]
			var p := ear + Vector3(sin(a), 0, cos(a)) * d
			var free: bool = _cover(Vector2(p.x, p.z)) < ear.y and not fx.view.light_blocked(p, ear, "s")
			_open[_open_i] = 1.0 - d / 18.0 if free else 0.0
		want = 0.0
		for v in _open:
			want = maxf(want, v)
		want *= 0.8
	_outside = move_toward(_outside, want, delta * 2.0)
	var bus := AudioServer.get_bus_index(Sounds.BUS_WEATHER)
	if bus >= 0 and AudioServer.get_bus_effect_count(bus) > 0:
		(AudioServer.get_bus_effect(bus, 0) as AudioEffectLowPassFilter).cutoff_hz = 500.0 * pow(40.0, _outside)
	var deep := 0.0 if sky >= DRY else maxf(0.0, sky - ear.y - 2.0)
	var silent: bool = fx.hushed or Sounds.silent(Sounds.BUS_WEATHER)
	var w := now()
	var sounding: bool = _layers.values().any(func(l): return l["sound"] != null and l["sound"].playing)
	if heard(w):  # what ends keeps the volume it had
		_loud = move_toward(_loud, w["v"], delta * 5.0) if sounding else float(w["v"])
	for k in _layers:
		var l: Dictionary = _layers[k]
		var p: AudioStreamPlayer = l["sound"]
		if p == null or p.stream == null:
			continue
		if silent:
			p.stop()
			continue
		if l["now"] > 0.0 and not p.playing:
			p.play(fmod(_time, p.stream.get_length()))
		elif l["now"] <= 0.0:
			p.stop()
		p.volume_db = linear_to_db(maxf(sqrt(l["now"]) * _loud * (wind_now().length() / maxf(_wind.length(), 0.01) if k == "wind" else 1.0), 0.0001)) - (1.0 - _outside) * (10.0 + deep * 2.0)


# ---------------- Inside or outside, for the rules ----------------

# Whether somebody whose feet are at p is inside: under a ceiling, a roof square, the floor
# of a higher storey, or an object that is a roof. Trees keep the rain off, but nobody is inside.
func inside(p: Vector3) -> bool:
	var q := Vector2(p.x, p.z)
	var v = fx.view
	for e in v._roof_shapes:
		if float(e[1]["y"]) + float(e[1]["h"]) > p.y + HEAD and Rooms.inside([e[0]], q):
			return true
	for list in [v.shapes, v.grounds]:
		for s in list:
			if float(s["y"]) > p.y + HEAD and Rooms.inside([s], q):
				return true
	if v.hollow.over(p):
		return true
	if v.WALL_HEIGHT > p.y + HEAD and v.roofs.has(v.floor_key(roundi(p.x), roundi(p.z))):
		return true
	for id in _roofs_of_objects():
		var o = v.props.get(id)
		if o == null or not is_instance_valid(o["node"]):
			continue
		# Many ask, and roofs hardly ever move: what is worked out for each is kept.
		var at: Transform3D = (o["node"] as Node3D).global_transform
		var known = _roof_spots.get(id)
		if known == null or known[0] != o["node"] or known[1] != at:
			known = [o["node"], at, _spot_of(o)]
			_roof_spots[id] = known
		var box: AABB = known[2]["box"]
		if box.end.y > p.y + HEAD and p.x >= box.position.x and p.x <= box.end.x and p.z >= box.position.z and p.z <= box.end.z and _top(known[2], p.x, p.z) > p.y + HEAD:
			return true
	return false


# The objects that are roofs; looked up anew at most once a second.
func _roofs_of_objects() -> Array:
	if Time.get_ticks_msec() - _t_roofy < 1000 and _roofy_gen == fx.view._load_gen:
		return _roofy_ids
	_t_roofy = Time.get_ticks_msec()
	if _roofy_gen != fx.view._load_gen:
		_roof_spots.clear()
	_roofy_gen = fx.view._load_gen
	if _roofy == null:
		_roofy = RegEx.create_from_string("(?i)roof|overhang|canopy|awning|tent(?![a-z])")
	_roofy_ids = []
	for id in fx.view.props:
		var kind: String = fx.view.props[id]["kind"]
		if not _roofy_kinds.has(kind):
			_roofy_kinds[kind] = _roofy.search(kind.get_file()) != null
		if _roofy_kinds[kind]:
			_roofy_ids.append(id)
	_roofy_sum = hash(_roofy_ids)
	return _roofy_ids


# ---------------- The cover map ----------------

func _cover(p: Vector2) -> float:
	var c := Vector2i((p / CELL).floor())
	var k := Vector2i((Vector2(c) / TILE).floor())
	if _held.get(_place(k)) != k:
		return DRY
	return _cells[posmod(c.y, MAP) * MAP + posmod(c.x, MAP)]


static func _place(k: Vector2i) -> Vector2i:
	return Vector2i(posmod(k.x, MAP / TILE), posmod(k.y, MAP / TILE))


# It is clear now: nothing to keep up to date.
func forget() -> void:
	if _texture != null:
		_cells.fill(DRY)
		_show_map()
	_held.clear()
	_stale.clear()
	_made.clear()
	_job = {}
	_todo = {}
	_spots.clear()
	_on_tile.clear()
	_sig = 0
	_new_sig = 0


# The terrain was shaped there: its tiles are made again.
func ground_changed(area: Rect2) -> void:
	for k in _held.values() + ([_job["k"]] if not _job.is_empty() else []):
		if Rect2(Vector2(k) * TILE * CELL, Vector2(TILE, TILE) * CELL).intersects(area):
			_stale[k] = true


# Notices changed floors and roofs once they stay the same for a moment.
func _look() -> void:
	var v = fx.view
	_t_look -= get_process_delta_time()
	if _t_look > 0.0 or v.scene_loading:
		return
	_t_look = 0.2
	var sig := hash([v._load_gen, v._build_gen, v.roofs.keys(), v.cutting_gen])
	if sig != _new_sig:
		_new_sig = sig
		_steady = 0
		if _sig != 0:
			return
	_steady += 1
	if sig == _sig or (_steady < 2 and _sig != 0):
		return
	if _sig == 0:
		_todo = {}
		for id in v.props:
			_todo[id] = true
	_sig = sig
	for k in _held.values():
		_stale[k] = true
	_job = {}


# Whether it has to hear about objects.
func watching() -> bool:
	return _sig != 0


# An object came, moved, changed or went.
func object_changed(id: int) -> void:
	_roof_spots.erase(id)
	if watching():
		_todo[id] = true


# Where an object is now: the tiles it touched and touches are made again.
func _place_object(id: int) -> void:
	if _spots.has(id):
		for k in _spots[id]["tiles"]:
			_stale[k] = true
			(_on_tile.get(k, {}) as Dictionary).erase(id)
		_spots.erase(id)
	var o = fx.view.props.get(id)
	if o == null or not is_instance_valid(o["node"]) or Props.is_sprite_kind(o["kind"]):
		return
	var spot := _spot_of(o)
	var box: AABB = spot["box"]
	if spot["meshes"].is_empty() or maxf(box.size.x, box.size.z) < CELL:
		return
	var step := TILE * CELL
	for z in range(floori(box.position.z / step), floori(box.end.z / step) + 1):
		for x in range(floori(box.position.x / step), floori(box.end.x / step) + 1):
			var k := Vector2i(x, z)
			spot["tiles"].append(k)
			_stale[k] = true
			_on_tile.get_or_add(k, {})[id] = true
	_spots[id] = spot


# {box: around all of it, tiles, meshes: [[its way back into the mesh, triangles], ...]}
func _spot_of(o: Dictionary) -> Dictionary:
	var out := {"box": AABB(), "tiles": [], "meshes": []}
	for n in (o["node"] as Node).find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or mi.has_meta("no_pick"):
			continue
		var tm: TriangleMesh = fx.view._tri_mesh(mi.mesh)
		if tm == null:
			continue
		var box: AABB = mi.global_transform * mi.mesh.get_aabb()
		out["box"] = box if out["meshes"].is_empty() else (out["box"] as AABB).merge(box)
		out["meshes"].append([mi.global_transform, mi.global_transform.affine_inverse(), tm])
	return out


# The highest point of an object at (x, z), or -INF beside it.
static func _top(spot: Dictionary, x: float, z: float) -> float:
	var best := -INF
	var from := Vector3(x, (spot["box"] as AABB).end.y + 1.0, z)
	for m in spot["meshes"]:
		var inv: Transform3D = m[1]
		var hit := (m[2] as TriangleMesh).intersect_ray(inv * from, inv.basis * Vector3.DOWN)
		if not hit.is_empty():
			best = maxf(best, ((m[0] as Transform3D) * (hit["position"] as Vector3)).y)
	return best


func _make_map(at: Vector2, reach: float) -> void:
	if _texture == null:
		_cells.resize(MAP * MAP)
		_cells.fill(DRY)
		_texture = ImageTexture.create_from_image(Image.create_from_data(MAP, MAP, false, Image.FORMAT_RF, _cells.to_byte_array()))
		_q = -1
	if _sig == 0:
		return
	var start := Time.get_ticks_usec()
	var changed := false
	for id in _todo.keys():
		if Time.get_ticks_usec() - start >= BUDGET_USEC:
			break
		_todo.erase(id)
		_place_object(id)
	while Time.get_ticks_usec() - start < BUDGET_USEC:
		if _job.is_empty() and not _next_tile(at, reach):
			break
		if _work():
			changed = true
	if changed:
		_show_map()


func _show_map() -> void:
	_texture.update(Image.create_from_data(MAP, MAP, false, Image.FORMAT_RF, _cells.to_byte_array()))


# Picks the nearest tile that is missing or out of date. False when there is none.
func _next_tile(at: Vector2, reach: float) -> bool:
	var step := TILE * CELL
	var lo := Vector2i(((at - Vector2(reach, reach)) / step).floor())
	var hi := Vector2i(((at + Vector2(reach, reach)) / step).floor())
	var best = null
	var best_d := INF
	for z in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var k := Vector2i(x, z)
			if _held.get(_place(k)) == k and (not _stale.has(k) or Time.get_ticks_msec() - int(_made.get(k, 0)) < 500):
				continue
			var d := ((Vector2(k) + Vector2(0.5, 0.5)) * step).distance_squared_to(at)
			if d < best_d:
				best_d = d
				best = k
	if best == null:
		return false
	_stale.erase(best)
	_job = {"k": best, "cells": PackedFloat32Array(), "props": (_on_tile.get(best, {}) as Dictionary).keys(), "i": 0}
	return true


# One step of the tile being made; true when it is finished and in the map.
func _work() -> bool:
	var k: Vector2i = _job["k"]
	var corner := Vector2(k) * TILE * CELL
	if _job["cells"].is_empty():
		_job["cells"] = _structure(corner)
		return false
	if _job["i"] < _job["props"].size():
		var spot = _spots.get(_job["props"][_job["i"]])
		_job["i"] += 1
		if spot != null:
			_job["cells"] = _add_object(_job["cells"], corner, spot)
		return false
	var cells: PackedFloat32Array = _job["cells"]
	var place := _place(k)
	for z in TILE:
		for x in TILE:
			_cells[(place.y * TILE + z) * MAP + place.x * TILE + x] = cells[z * TILE + x]
	_held[place] = k
	_made[k] = Time.get_ticks_msec()
	_job = {}
	return true


func _add_object(cells: PackedFloat32Array, corner: Vector2, spot: Dictionary) -> PackedFloat32Array:
	var box: AABB = spot["box"]
	for z in range(clampi(floori((box.position.z - corner.y) / CELL), 0, TILE), clampi(ceili((box.end.z - corner.y) / CELL), 0, TILE)):
		for x in range(clampi(floori((box.position.x - corner.x) / CELL), 0, TILE), clampi(ceili((box.end.x - corner.x) / CELL), 0, TILE)):
			var i := z * TILE + x
			if cells[i] < box.end.y:
				cells[i] = maxf(cells[i], _top(spot, corner.x + (x + 0.5) * CELL, corner.y + (z + 0.5) * CELL))
	return cells


# The highest floor, stair, roof or ground of every cell of a tile.
func _structure(corner: Vector2) -> PackedFloat32Array:
	var v = fx.view
	var cells := PackedFloat32Array()
	cells.resize(TILE * TILE)
	if not v.terrain.flat_in(Rect2(corner, Vector2(TILE, TILE) * CELL)):
		for z in TILE:
			for x in TILE:
				cells[z * TILE + x] = v.terrain.height_at(corner.x + (x + 0.5) * CELL, corner.y + (z + 0.5) * CELL)
		for s in v._terrain_shapes():  # the terrain is cut away inside buildings standing on it
			cells = _fill(cells, corner, s, float(s["y"]), true)
	for s in v.shapes:
		cells = _fill(cells, corner, s, float(s["y"]), false)
	for g in v.grounds:
		if float(g["y"]) > 0.01:
			cells = _fill(cells, corner, g, float(g["y"]), false)
	for e in v._roof_shapes:
		cells = _fill(cells, corner, e[0], float(e[1]["y"]) + float(e[1]["h"]), false)
	if not v.hollow.is_empty():
		for z in TILE:
			for x in TILE:
				cells[z * TILE + x] = maxf(cells[z * TILE + x], v.hollow.top(corner + Vector2(x + 0.5, z + 0.5) * CELL))
	var size := TILE * CELL
	for r in v.roofs.values():
		if r["x"] + 0.5 > corner.x and r["x"] - 0.5 < corner.x + size and r["z"] + 0.5 > corner.y and r["z"] - 0.5 < corner.y + size:
			var at := Vector2(r["x"], r["z"])
			cells = _fill(cells, corner, {"outer": Rooms.rect(at - Vector2(0.5, 0.5), at + Vector2(0.5, 0.5)), "holes": []}, v.WALL_HEIGHT + v.FLOOR_THICK, false)
	for r in v.ramps:
		var reach: float = (r["a"] as Vector2).distance_to(r["b"]) if r["k"] == "spiral" else r["w"] / 2.0
		var box := Rect2(r["a"], Vector2.ZERO)
		if r["k"] != "spiral":
			box = box.expand(r["b"])
		box = box.grow(reach)
		for z in range(clampi(floori((box.position.y - corner.y) / CELL), 0, TILE), clampi(ceili((box.end.y - corner.y) / CELL), 0, TILE)):
			for x in range(clampi(floori((box.position.x - corner.x) / CELL), 0, TILE), clampi(ceili((box.end.x - corner.x) / CELL), 0, TILE)):
				var t: float = v._ramp_t(r, corner + Vector2(x + 0.5, z + 0.5) * CELL)
				if t >= 0.0:
					cells[z * TILE + x] = maxf(cells[z * TILE + x], v._ramp_height(r, t))
	return cells


# Raises (or sets) the cells whose middle is on a floor {outer, holes} to y.
static func _fill(cells: PackedFloat32Array, corner: Vector2, s: Dictionary, y: float, set_it: bool) -> PackedFloat32Array:
	var size := TILE * CELL
	if not _reaches(s["outer"], corner, size):
		return cells
	var rows: Array = []  # per row of cells: where the outline crosses it
	rows.resize(TILE)
	for ring in [s["outer"]] + s["holes"]:
		var n: int = ring.size()
		for i in n:
			var a: Vector2 = (ring[i] - corner) / CELL
			var b: Vector2 = (ring[(i + 1) % n] - corner) / CELL
			if a.y > b.y:
				var c := a
				a = b
				b = c
			for z in range(maxi(ceili(a.y - 0.5), 0), mini(ceili(b.y - 0.5), TILE)):
				if rows[z] == null:
					rows[z] = []
				rows[z].append(a.x + (b.x - a.x) * (z + 0.5 - a.y) / (b.y - a.y))
	for z in TILE:
		if rows[z] == null:
			continue
		rows[z].sort()
		for i in range(0, rows[z].size() - 1, 2):
			for x in range(maxi(ceili(rows[z][i] - 0.5), 0), mini(ceili(rows[z][i + 1] - 0.5), TILE)):
				cells[z * TILE + x] = y if set_it else maxf(cells[z * TILE + x], y)
	return cells


static func _reaches(ring: PackedVector2Array, corner: Vector2, size: float) -> bool:
	var lo := Vector2(INF, INF)
	var hi := -lo
	for p in ring:
		lo = lo.min(p)
		hi = hi.max(p)
	return hi.x > corner.x and lo.x < corner.x + size and hi.y > corner.y and lo.y < corner.y + size
