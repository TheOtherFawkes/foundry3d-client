extends Node3D
# Lighting and sound for a SceneView (a child of it, made by scene_view.gd).
#
# Scene data (scene_view.gd keeps it, this draws it):
#   "lighting": {"on": 0|1, "amb": 0-100}   off = evenly lit; amb = base light in percent
#             (older scenes: "dark", "dim" or "bright", see BASE_WORDS)
#   "lights": [{x, z, y, b, d, c, neg, on}]   b/d = bright/dim radius in squares,
#             c = "rrggbb", neg 1 = darkness instead of light: nothing shines or sees into
#             or through it, also when lighting is off (dark_volume.gd; d = its radius), on = name of the object or character it follows (else it stands free)
#             optional: h = height above its level (1.5), e = brightness in percent (100),
#             sh 0 = objects cast no shadow in it, off 1 = switched off
#   "sounds": [{x, z, y, s, r, v, on}]       s = built-in loop (sounds.gd LOOPS) or a
#             file in Foundry's data folder, r = how far it carries, v = volume 0-1
# Some objects give light by themselves (scene_view.light_of). Characters carry the light set on their
# Foundry token (token light bright/dim), passed in by main.gd.
#
# Light levels for the rules: light_at() = 0 dark, 1 dim, 2 bright, walls that
# block light (scene_view.light_blocked) and darkness stop it. dark_between() = darkness
# hides one character from another. Visuals are plain point lights
# with shadows by quality; nothing is ray traced. LIGHT_CODE gives them their
# falloff: full light to the bright radius, then evenly down to nothing at the dim one.
# Lights don't add up: the brightest one counts (light_at, and lamp_share.gd on screen).
#
# Walls, floors, roofs and shut doors block every light at every quality: a light
# that can't cast shadows doesn't shine. Quality (0 low, 1 medium, 2 high) limits
# how many lights shine at once and in how many of them objects and characters cast
# shadows too; set by main.gd from the launch screen (F2 cycles).

const Props := preload("res://props.gd")
const Sounds := preload("res://sounds.gd")
const SceneFog := preload("res://scene_fog.gd")
const SceneSky := preload("res://scene_sky.gd")
const SceneWeather := preload("res://scene_weather.gd")
const DarkVolume := preload("res://dark_volume.gd")
const MistLight := preload("res://mist_light.gd")
const LampShare := preload("res://lamp_share.gd")

const BASE_WORDS := {"dark": 0.0, "dim": 0.27, "bright": 1.0}  # base light in older scenes (dim: as bright as it was)
const BASE_DIM := 0.1              # rules: less base light than this counts as dark ...
const BASE_BRIGHT := 0.5           # ... and more than this as bright
const CARRY_HEIGHT := 1.2          # a character's light, above its feet (at normal size)
const OBJECT_HEIGHT := 1.5         # a light that follows a named object, above that object
const SOFTEST := 0.9               # bright radius: at most this share of the dim radius (no hard ring)
const SHADOW_ATLAS := 4096         # shadow map size: room for 32 lights
const SHADOW_BIAS := 0.1           # Godot's own values push shadows so far that low objects lose theirs;
const SHADOW_NORMAL_BIAS := 0.4    # much less than this draws stripes
const HOLDER_LAYERS := 16          # visual layers 5-20: one per object or character in whose light objects cast shadows
# Added to every standard material's shader (all materials with the same settings
# share one shader), by with_light(). ATTENUATION is Godot's falloff (1 - x^4)^2 times the
# shadow, x = distance / range; light_specular tells which lamp of lamp_share.gd it is.
const LIGHT_MARK := "scene_fx_light"
const HOLDS := "instance uniform float holds_light = 0.0;  // 1 on what holds a light: lit on every side"
const LIGHT_CODE := """
// scene_fx_light
void light() {
	if (LIGHT_IS_DIRECTIONAL) {
		float amount = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
		DIFFUSE_LIGHT += LIGHT_COLOR / PI * amount;
		SPECULAR_LIGHT += LIGHT_COLOR / PI * amount * ALBEDO * METALLIC;
	} else {
		// (l_: names the shaders this goes into don't have)
		int l_me = int(SPECULAR_AMOUNT * 0.5);
		vec4 l_at = texelFetch(lamps_info, ivec2(l_me, 0), 0);
		vec4 l_look = texelFetch(lamps_info, ivec2(l_me, 1), 0);
		float l_x = distance(lamp_spot, l_at.xyz) / max(l_at.w, 0.001);
		float l_all_sides = holds_light * 0.7;
		float l_side = max(smoothstep(0.0, 0.15, dot(NORMAL, LIGHT)), l_all_sides);
		float l_amount = pow(lamp_even(l_x, l_look.w), 2.2) * l_side;
		if (l_amount > 0.0) {
			// ATTENUATION without Godot's own falloff = the shadow.
			float l_x4 = l_x * l_x * l_x * l_x;
			float l_shadow = clamp(ATTENUATION / max((1.0 - l_x4) * (1.0 - l_x4), 0.0001), 0.0, 1.0);
			vec3 l_share = vec3(1.0);
			int l_others = int(texelFetch(lamps_info, ivec2(l_me, 2), 0).r);
			if (l_others > 0 && l_shadow > 0.0) {
				// How bright each lamp looks here, in even steps for the eye (hence no pow 2.2).
				vec3 l_own = l_look.rgb * lamp_even(l_x, l_look.w) * sqrt(l_side);
				vec3 l_sum = l_own;
				vec3 l_most = l_own;
				vec3 l_normal = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
				ivec4 l_four;
				for (int l_i = 0; l_i < l_others; l_i++) {
					if (l_i % 4 == 0) {
						l_four = ivec4(texelFetch(lamps_info, ivec2(l_me, 3 + l_i / 4), 0));
					}
					int l_k = l_four[l_i % 4];
					vec4 l_its = texelFetch(lamps_info, ivec2(l_k, 0), 0);
					vec3 l_d = lamp_spot - l_its.xyz;
					if (dot(l_d, l_d) >= l_its.w * l_its.w) {
						continue;
					}
					float l_far = length(l_d);
					float l_face = max(smoothstep(0.0, 0.15, dot(l_normal, -l_d) / max(l_far, 0.001)), l_all_sides);
					if (l_face <= 0.0) {
						continue;
					}
					vec4 l_shine = texelFetch(lamps_info, ivec2(l_k, 1), 0);
					vec3 l_gives = l_shine.rgb * lamp_even(l_far / l_its.w, l_shine.w) * sqrt(l_face);
					if (max(l_gives.r, max(l_gives.g, l_gives.b)) < 0.004) {
						continue;  // (too little to see; what follows is the slow part)
					}
					l_gives *= sqrt(lamp_seen(l_k, l_d + l_normal * 0.2));
					l_sum += l_gives;
					l_most = max(l_most, l_gives);
				}
				if (l_sum != l_own) {
					vec3 l_mine = max(ALBEDO, vec3(0.002)) * LIGHT_COLOR / PI * l_amount;
					l_share = lamp_linear(lamp_encoded(l_mine) * l_most / max(l_sum, vec3(0.00001))) / max(l_mine, vec3(0.00001));
				}
			}
			vec3 l_light = LIGHT_COLOR / PI * l_amount * l_shadow * l_share;
			DIFFUSE_LIGHT += l_light;
			SPECULAR_LIGHT += l_light * ALBEDO * METALLIC;
		}
	}
}
"""
const MAX_ON := [6, 12, 24]        # lights shining at once, by quality
const OBJECT_SHADOWS := [0, 3, 8]  # in how many lights objects and characters cast shadows (walls: in all)
const MAX_LIT := 31                # lights with room in the shadow map (32, one is the darkvision light)
const WALLS := 1                   # visual layers: walls, floors, roofs, doors ...
const OBJECTS := 2                 # ... and objects, characters
const POST_SHADER := """
shader_type canvas_item;
// Dark and dim parts of the picture lose their colour (night vision is grey).
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float grey_below = 0.22;
uniform float gain = 1.0;
void fragment() {
	vec3 c = texture(screen_tex, SCREEN_UV).rgb;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	float keep = smoothstep(grey_below * 0.35, grey_below, l);
	COLOR = vec4(mix(vec3(l) * gain, c * mix(gain, 1.0, keep), keep), 1.0);
}
"""

var view                          # the SceneView
var sounds: Sounds                # set by main: loads sound files from Foundry
var sky := SceneSky.new()         # the sky, the players' draw distance, the landscape far away
var strength := 1.0               # how bright the scene's light is for whoever looks (0-1)
var fog := SceneFog.new()         # draws the scene's fog (scene_view.fog)
var weather := SceneWeather.new() # rain, snow and wind (scene_view.weather), and who is inside
var quality := 1
var dm := false                   # the DM's client: sees in the dark unless previewing
var preview_dark := false         # DM: show the darkness players see
var show_marks := false           # DM: little markers on free lights and sounds
var hushed := false:              # the GM pressed Stop all: placed sounds and the rain are silent
	set(v):
		hushed = v
		_play_placed()
var vision := {"mode": "basic", "range": 0.0, "pierce": 0.0}   # the player's own sight (from Foundry)
var dirty := true                 # rebuild lights and sounds next frame
var moved := false                # the same, when only lights, sounds or things that shine came, went or moved
var find_character: Callable      # set by main: a character's name (lower case) -> its node, or null
var own: Node3D                   # set by main: our own character ...
var own_bodies: Array = []        # ... and the bodies shown for it (one casts its shadow)

var lamps := LampShare.new()      # what each lamp gives where several shine
var _sources: Array = []          # {node: OmniLight3D (neg: DarkVolume), b, d, neg, prop: id or -1, name, pos, h, holder, person}
var _old_sources := {}            # while rebuilding: those from before not used again yet, by how they shine
var _players: Array = []          # {node: AudioStreamPlayer3D, r, v, prop, name, pos, muffled, holder}
var _layered := {}                # nodes on a visual layer of their own -> that layer
var _fresh: Array = []            # new meshes whose materials need LIGHT_CODE
var _lit := {}                    # materials already looked at (instance ids)
var _carried := {}                # key -> {node: OmniLight3D (neg: DarkVolume), holder: Node3D, b, d, neg}
var _marks: Node3D
var _vision_light: OmniLight3D
var _post: ColorRect
var _post_layer: CanvasLayer
var _t_attach := 0.0
var _t_sound := 0.0
var _t_pick := 0.0
var _t_dark := 0.0
var _dark_at := 0                 # msec when _update_dark last ran


func _exit_tree() -> void:
	lamps.clear()


func _ready() -> void:
	lamps.fx = self
	_marks = Node3D.new()
	add_child(_marks)
	sky.fx = self
	add_child(sky)
	fog.fx = self
	add_child(fog)
	weather.fx = self
	add_child(weather)
	_post_layer = CanvasLayer.new()
	_post_layer.layer = -5   # over the 3D picture, under every panel
	add_child(_post_layer)
	_post = ColorRect.new()
	_post.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_post.set_anchors_preset(Control.PRESET_FULL_RECT)
	var m := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = POST_SHADER
	m.shader = sh
	_post.material = m
	_post.visible = false
	_post_layer.add_child(_post)
	_vision_light = OmniLight3D.new()
	_vision_light.light_color = Color(0.85, 0.88, 1.0)
	_vision_light.light_energy = 0.55
	_vision_light.omni_attenuation = 0.0  # LIGHT_CODE works out the falloff
	_vision_light.light_cull_mask = 0xFFFFFFFF & ~MistLight.LAYER
	_vision_light.shadow_bias = SHADOW_BIAS
	_vision_light.shadow_normal_bias = SHADOW_NORMAL_BIAS
	_vision_light.shadow_enabled = true
	_vision_light.shadow_caster_mask = WALLS
	_vision_light.visible = false
	add_child(_vision_light)
	var vp := get_viewport()
	vp.positional_shadow_atlas_size = SHADOW_ATLAS
	for i in 4:
		vp.set_positional_shadow_atlas_quadrant_subdiv(i, Viewport.SHADOW_ATLAS_QUADRANT_SUBDIV_16)
	add_to_group("_native_shader_source_visualizer")  # Material.inspect_native_shader_code() answers this group
	get_tree().node_added.connect(_on_node_added)
	for n in get_tree().root.find_children("*", "GeometryInstance3D", true, false):
		_on_node_added(n)


func lighting_on() -> bool:
	return int(view.lighting.get("on", 0)) == 1


# The base light setting as 0 (black) to 1 (evenly lit).
static func base_light(v) -> float:
	if v is float or v is int:
		return clampf(float(v) / 100.0, 0.0, 1.0)
	return float(BASE_WORDS.get(str(v), 0.0))


# ---------------- Falloff on every material ----------------

func _on_node_added(n: Node) -> void:
	if n is MeshInstance3D or n is MultiMeshInstance3D:
		_fresh.append(n)


# Asks for the shader of every material not seen yet; _inspect_shader gets it before the frame is drawn.
func _light_materials() -> void:
	if _lit.size() > 20000:
		_lit.clear()
	for n in _fresh:
		if not is_instance_valid(n):
			continue
		_sort_shadow(n)
		var mats: Array = [n.material_override, n.material_overlay]
		var mesh: Mesh = null
		if n is MeshInstance3D:
			mesh = n.mesh
			for i in n.get_surface_override_material_count():
				mats.append(n.get_surface_override_material(i))
		elif n.multimesh != null:
			mesh = n.multimesh.mesh
		if mesh != null:
			for i in mesh.get_surface_count():
				mats.append(mesh.surface_get_material(i))
		for m in mats:
			if m is BaseMaterial3D and not _lit.has(m.get_instance_id()):
				_lit[m.get_instance_id()] = true
				if m.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED:
					m.inspect_native_shader_code()
	_fresh.clear()


# Walls and the like stop light from both sides; objects and characters go on
# their own visual layer, so that lights can leave their shadows out.
func _sort_shadow(n: GeometryInstance3D) -> void:
	if n.get_parent() == view or view._room_root.is_ancestor_of(n):
		if n.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
			n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		return
	if n.layers != WALLS:
		return
	var p: Node = n.get_parent()
	while p != null and p != view and not p.has_method("set_motion"):  # avatar.gd
		p = p.get_parent()
	if p != null:
		n.layers = OBJECTS


func _inspect_shader(shader: RID) -> void:
	var code := RenderingServer.shader_get_code(shader)
	if code != "" and not code.contains(LIGHT_MARK):
		RenderingServer.shader_set_code(shader, with_light(code, true))


# A shader's code with the scene's own light(). holds: its things can hold a light.
static func with_light(code: String, holds := false) -> String:
	LampShare.setup()
	var head := LampShare.HEAD + (HOLDS if holds else "const float holds_light = 0.0;") + "\n"
	return code.replace("void fragment() {", head + "void fragment() {\n\tlamp_spot = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;") + LIGHT_CODE


# The radii, falloff and strength of a light (LIGHT_CODE reads them).
static func _shape(n: OmniLight3D, b: float, d: float, strength := 1.0) -> void:
	n.omni_range = maxf(d, 0.5)
	n.omni_attenuation = 0.0
	n.set_meta("bright", clampf(b / n.omni_range, 0.0, SOFTEST))
	n.light_energy = strength
	n.light_cull_mask = 0xFFFFFFFF & ~MistLight.LAYER  # the mist works its light out itself
	n.shadow_bias = SHADOW_BIAS
	n.shadow_normal_bias = SHADOW_NORMAL_BIAS


# ---------------- Building ----------------

# Everything the scene says now. What is the same as before stays; what only moved is moved.
func rebuild() -> void:
	var all := dirty
	dirty = false
	moved = false
	_t_attach = 0.0  # what they follow is looked up in this same frame
	_t_dark = 0.0
	var had := _sources
	_sources = []
	for e in had:
		_old_sources.get_or_add(e["key"], []).append(e)
	var marks: Array = _marks.get_children()
	marks.reverse()
	for l in view.lights:
		var lit: bool = int(l.get("off", 0)) == 0 and (float(l.get("e", 100.0)) > 0.0 or int(l["neg"]) == 1)
		if lit:
			_add_source(Vector3(l["x"], float(l["y"]) + float(l.get("h", 1.5)), l["z"]), l["b"], l["d"], Color(str(l["c"])), l["neg"], -1, str(l.get("on", "")),
					0.0, float(l.get("e", 100.0)) / 100.0, int(l.get("sh", 1)) == 1, float(l["y"]))
		if show_marks:
			_mark(marks, Vector3(l["x"], float(l["y"]) + 0.3, l["z"]), ["light", "darkness", "smoke"][int(l["neg"])] + ("" if lit else " (off)"), [Color(1, 0.85, 0.4), Color(0.3, 0.3, 0.4), Color(0.7, 0.7, 0.7)][int(l["neg"])])
	var shine := {}  # kind -> its light
	for id in view.props:
		var o: Dictionary = view.props[id]
		var kind: String = o["kind"]
		if not shine.has(kind):
			shine[kind] = view.light_of(kind)
		if o.has("shine"):  # a laid item: the light of the item, not of what it looks like
			var own: Array = o["shine"]
			if not own.is_empty() and o["node"] != null:
				_add_source((o["node"] as Node3D).global_transform * (own[3] as Vector3), own[0], own[1], Color(str(own[2])), 0, id, "")
				_sources[-1]["tip"] = own[3]
			continue
		var li: Array = shine[kind]
		if not li.is_empty() and li[4] > 0.0:
			_add_source(Vector3(o["x"], float(o["y"]) + float(li[3]) * float(o["size"]), o["z"]), li[0], li[1], Color(str(li[2])), 0, id, "", float(li[3]), li[4] / 100.0)
	# Those that play the same file play on: their volume, place and reach just change.
	var old := _players
	_players = []
	for s in view.sounds:
		var at := old.find_custom(func(e): return e["s"] == str(s["s"]))
		if at >= 0:
			_players.append(old.pop_at(at))
			_shape_player(_players[-1], s)
		else:
			_add_player(s)
		if show_marks:
			_mark(marks, Vector3(s["x"], float(s["y"]) + 0.3, s["z"]), "sound: " + str(s["s"]).get_file(), Color(0.5, 0.9, 1))
	for p in old:
		(p["node"] as Node).queue_free()
	for list in _old_sources.values():
		for e in list:
			(e["node"] as Node).queue_free()
	_old_sources.clear()
	for m in marks:
		m.queue_free()
	if all:
		apply_env()
	_follow()
	_ride()
	_update_dark()
	_pick_lights()


# h: the light's height in the object that gives it (prop >= 0), at size 1.
# strength: 1 = normal brightness; shadow: objects and characters may cast shadows in it.
func _add_source(at: Vector3, b: float, d: float, c: Color, neg: int, prop: int, attach: String, h := 0.0, strength := 1.0, shadow := true, level := 0.0) -> void:
	var key := [b, d, c, neg, strength]  # an old one that shines the same way
	var same: Array = _old_sources.get(key, [])
	var n: Node3D
	if not same.is_empty():
		var k := same.find_custom(func(e): return e["prop"] == prop and (prop >= 0 or (e["pos"] as Vector3).is_equal_approx(at)))
		n = same.pop_at(k)["node"]  # (none in its place: the last one)
	elif neg > 0:
		n = _new_dark(d)
		n.smoke = neg == 2
		n.colour = c
		n.thick = strength
	else:
		n = OmniLight3D.new()
		n.light_color = c
		_shape(n, b, d, strength)
	n.position = at
	if n.get_parent() == null:
		add_child(n)
	_sources.append({"key": key, "node": n, "b": b, "d": d, "neg": neg, "prop": prop, "name": attach.to_lower(), "pos": at,
		"h": h, "holder": null, "person": false, "sh": shadow, "level": level})


func _add_player(s: Dictionary) -> void:
	var p := AudioStreamPlayer3D.new()
	p.bus = Sounds.BUS_AMBIENT  # Settings > Audio > Ambient
	add_child(p)
	var entry := {"node": p, "s": str(s["s"])}
	_shape_player(entry, s)
	_players.append(entry)
	if sounds != null:
		sounds.fetch_loop(entry["s"], func(stream: AudioStream):
			if is_instance_valid(p) and stream != null:
				p.stream = stream
				_play_placed())


# The sounds placed in the scene play, or not where nobody could hear them (Stop all, a volume at 0).
func _play_placed() -> void:
	var off := hushed or Sounds.silent(Sounds.BUS_AMBIENT)
	for e in _players:
		var p: AudioStreamPlayer3D = e["node"]
		if off or float(e["v"]) <= 0.0:
			p.stop()
		elif p.stream != null and not p.playing:
			p.play()


func _shape_player(e: Dictionary, s: Dictionary) -> void:
	var p: AudioStreamPlayer3D = e["node"]
	p.position = Vector3(s["x"], float(s["y"]) + float(s.get("h", 1.0)), s["z"])
	p.max_distance = float(s["r"])
	p.unit_size = maxf(1.0, float(s["r"]) / 4.0)
	e.merge({"r": s["r"], "v": s["v"], "name": str(s.get("on", "")).to_lower(), "pos": p.position, "holder": null}, true)
	_set_muffled(e, e.get("muffled", false))


func _set_muffled(e: Dictionary, on: bool) -> void:
	e["muffled"] = on
	var p: AudioStreamPlayer3D = e["node"]
	p.attenuation_filter_cutoff_hz = 900.0 if on else 20500.0
	var db := linear_to_db(maxf(0.0001, float(e["v"])))
	p.volume_db = db - (9.0 if on else 0.0)
	# Close by Godot makes a sound louder, up to this. It goes with the volume, or a sound turned
	# down would stay as loud as ever for whoever stands near it.
	p.max_db = minf(db + 3.0, maxf(3.0, db))


# old: marks from before, the next one last.
func _mark(old: Array, pos: Vector3, text: String, colour: Color) -> void:
	if not old.is_empty():
		var had: Label3D = old.pop_back()
		if had.text != text:
			had.text = text
		if had.modulate != colour:
			had.modulate = colour
		had.position = pos
		return
	var l := Label3D.new()
	l.text = text
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.modulate = colour
	l.pixel_size = 0.01
	l.outline_size = 6
	l.position = pos
	_marks.add_child(l)


# ---------------- Environment ----------------

# Lighting off: the old even light. On: only the base light (0-100 %) where no lamp
# shines; the DM still sees enough to build unless previewing the players' darkness.
func apply_env() -> void:
	view.apply_sky()  # which calls adjust_env() back


func adjust_env() -> void:
	var env: Environment = view.env
	if env == null:
		return
	env.tonemap_exposure = 1.0
	strength = 1.0
	var on := lighting_on()
	var sees_dark := dm and not preview_dark
	var base := 1.0
	if on and not sees_dark:
		base = base_light(view.lighting.get("amb", 0))
		strength = pow(base, 2.2)  # so that 50 % looks half as bright
		env.ambient_light_color = env.ambient_light_color * base
		if view.sun != null:
			view.sun.light_energy *= strength
		if not dm and vision["mode"] == "amp":
			env.tonemap_exposure = 1.8  # low-light vision: dim looks bright
	elif on and sees_dark:
		env.ambient_light_color = env.ambient_light_color * 0.75
	env.background_energy_multiplier = strength if view.sky["k"] == "dark" else 1.0  # a picture dims itself
	_post.visible = on and not sees_dark
	var mat := _post.material as ShaderMaterial
	mat.set_shader_parameter("gain", 1.6 if vision["mode"] != "basic" and not dm else 1.0)
	_vision_light.visible = on and not dm and vision["mode"] == "darkvision" and float(vision["range"]) > 0.0
	_vision_light.omni_range = maxf(0.5, float(vision["range"]))
	_vision_light.shadow_caster_mask = WALLS if float(vision["pierce"]) > 0.0 else WALLS | DarkVolume.LAYER
	fog.refresh()  # as bright as the scene now is
	weather.refresh()
	_t_dark = 0.0


func set_vision(v) -> void:
	vision = {"mode": "basic", "range": 0.0, "pierce": 0.0}
	if v is Dictionary:
		vision["mode"] = str(v.get("mode", "basic")) if str(v.get("mode", "")) in ["basic", "darkvision", "amp"] else "basic"
		vision["range"] = clampf(float(v.get("range", 0.0)), 0.0, 200.0)
		vision["pierce"] = maxf(float(v.get("pierce", 0.0)), 0.0)  # senses that work in darkness sources
	apply_env()


# Where the player's eyes are (the darkvision light rides along).
func set_eyes(p: Vector3) -> void:
	_vision_light.position = p


# ---------------- Carried lights (Foundry token light) ----------------

# lt = [bright, dim, "rrggbb", negative] or null. holder: the character's node.
func set_carried(key: String, holder: Node3D, lt) -> void:
	if not lt is Array or lt.size() < 3 or holder == null:
		if _carried.has(key):
			(_carried[key]["node"] as Node).queue_free()
			_carried.erase(key)
		return
	var c: Dictionary = _carried.get(key, {})
	var neg := 1 if lt.size() > 3 and int(lt[3]) == 1 else 0
	var dist := maxf(float(lt[1]), float(lt[0]))
	if c.is_empty() or not is_instance_valid(c["node"]) or int(c["neg"]) != neg:
		if not c.is_empty() and is_instance_valid(c["node"]):
			(c["node"] as Node).queue_free()
		var n: Node3D = _new_dark(dist) if neg == 1 else OmniLight3D.new()
		n.visible = false  # until _pick_lights has looked at it
		add_child(n)
		c = {"node": n}
		_carried[key] = c
		_t_pick = 0.0
		_t_dark = 0.0
	c["holder"] = holder
	c["b"] = float(lt[0])
	c["d"] = dist
	c["neg"] = neg
	if neg == 1:
		(c["node"] as DarkVolume).set_radius(dist)
		(c["node"] as Node3D).global_position = _hand(holder)
		return
	var n2: OmniLight3D = c["node"]
	n2.light_color = Color(str(lt[2])) if str(lt[2]).is_valid_html_color() else Color(1, 0.8, 0.55)
	_shape(n2, c["b"], c["d"])


# ---------------- Darkness ----------------

func _new_dark(d: float) -> Node3D:
	var n := DarkVolume.new()
	n.fx = self
	n.radius = maxf(d, 0.05)
	return n


# Darkness and smoke.
func _dark_volumes() -> Array:
	var out: Array = []
	for s in _sources + _carried.values():
		if int(s["neg"]) > 0 and is_instance_valid(s["node"]) and (s["node"] as Node).is_inside_tree():
			out.append(s["node"])
	return out


# Their shapes follow walls, doors and whoever carries them, their look follows who is looking.
func _update_dark() -> void:
	var list := _dark_volumes()
	fog.behind_darkness(not list.is_empty())
	weather.behind_darkness(not list.is_empty())
	if list.is_empty():
		return
	var haze: Vector4 = Vector4.ZERO if fog.from_above.is_valid() and fog.from_above.call() else fog.haze()
	var building := dm and not preview_dark
	var delta := minf((Time.get_ticks_msec() - _dark_at) / 1000.0, 0.5)
	_dark_at = Time.get_ticks_msec()
	for n in list:
		n.update_shape()
		n.show_as(DarkVolume.GM_MOST if building else 1.0, 0.0 if dm else float(vision["pierce"]), clampi(quality, 0, 2), fog.noise(),
				view.env.fog_light_color if view.env != null else Color.BLACK, haze)
		if n.smoke:
			var out: bool = weather.is_open(n)
			n.light_smoke(weather.even_light(out), weather.wind_now() * 0.4 if out else Vector2.ZERO, delta)


# True when darkness or smoke hides one of two characters from the other (a, b: where their feet are).
func dark_between(a: Vector3, b: Vector3) -> bool:
	if dirty or moved:
		rebuild()
	var up := Vector3(0, view.EYE, 0)
	return _dark_on(a + up, b + up)


# light = whether it stops light: smoke doesn't.
func _dark_on(a: Vector3, b: Vector3, light := false) -> bool:
	var sum := 0.0
	for n in _dark_volumes():
		if light and n.smoke:
			continue
		sum += n.thickness(a, b)
		if sum >= DarkVolume.HIDDEN:
			return true
	return false


# ---------------- Rules: light levels ----------------

# 0 dark, 1 dim, 2 bright at p (feet height). In darkness it is dark whatever shines there.
func light_at(p: Vector3) -> int:
	if dirty or moved:
		rebuild()
	var at := p + Vector3(0, 1.0, 0)
	for n in _dark_volumes():
		if not n.smoke and n.covers(at):
			return 0
	var level := 2
	if lighting_on():
		var base := base_light(view.lighting.get("amb", 0))
		level = 0 if base < BASE_DIM else (1 if base <= BASE_BRIGHT else 2)
	if not lighting_on():
		return level
	for s in _all_sources():
		var pos: Vector3 = s["pos"]
		var dist := pos.distance_to(at)
		if int(s["neg"]) > 0 or dist > float(s["d"]) or view.light_blocked(pos, at, "l") or _dark_on(pos, at, true):
			continue
		level = maxi(level, 2 if dist <= float(s["b"]) else 1)
	return level


func _all_sources() -> Array:
	var out: Array = _sources.duplicate()
	for c in _carried.values():
		if is_instance_valid(c.get("holder")):
			out.append({"pos": _hand(c["holder"]), "b": c["b"], "d": c["d"], "neg": c["neg"]})
	return out


# ---------------- Every frame ----------------

func _process(delta: float) -> void:
	if view == null:
		return
	if not _fresh.is_empty():
		_light_materials()
	if dirty or moved:
		rebuild()
	_t_attach -= delta
	_t_sound -= delta
	_t_pick -= delta
	if _t_attach <= 0.0:
		_t_attach = 0.1
		_follow()
	_ride()
	_t_dark -= delta
	if _t_dark <= 0.0:
		_t_dark = 0.05
		_update_dark()
	if _t_sound <= 0.0:
		_t_sound = 0.25
		_play_placed()
		_muffle()
	if _t_pick <= 0.0:
		_t_pick = 0.5
		_pick_lights()
	lamps.update(shining(), delta)


# Finds what each light and sound belongs to: its own object, or the object or
# character it follows by name. Ten times a second; _ride moves them every frame.
func _follow() -> void:
	for s in _sources + _players:
		var id: int = s.get("prop", -1)
		if id < 0 and s["name"] == "":
			continue
		var who = null
		if id < 0:
			id = view.prop_by_name(s["name"])
			if id < 0 and find_character.is_valid():
				who = find_character.call(s["name"])
		s["person"] = who != null
		if id >= 0 and view.props.has(id):
			who = view.props[id]["node"]
		s["holder"] = who


# Every frame, so lights move as smoothly as what carries them.
func _ride() -> void:
	for s in _sources:
		if not is_instance_valid(s["holder"]):
			continue
		var h: Node3D = s["holder"]
		if s["person"]:
			s["pos"] = _hand(h)
		elif s["prop"] >= 0:
			s["pos"] = h.global_transform * (s["tip"] if s.has("tip") else Vector3(0, s["h"], 0))
		else:
			s["pos"] = h.global_position + Vector3(0, OBJECT_HEIGHT, 0)
		(s["node"] as Node3D).global_position = s["pos"]
	for e in _players:
		if is_instance_valid(e["holder"]):
			e["pos"] = (e["holder"] as Node3D).global_position + Vector3(0, 1.0, 0)
			(e["node"] as Node3D).global_position = e["pos"]
	for c in _carried.values():
		if is_instance_valid(c.get("holder")) and is_instance_valid(c["node"]):
			(c["node"] as Node3D).global_position = _hand(c["holder"])


# Where a character holds its light (higher on a taller one).
static func _hand(holder: Node3D) -> Vector3:
	return holder.global_position + Vector3(0, CARRY_HEIGHT * holder.global_basis.get_scale().y, 0)


# Sounds behind walls that stop sound are quieter and duller.
func _muffle() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var ear := cam.global_position
	for e in _players:
		var blocked: bool = view.light_blocked(e["pos"], ear, "s")
		if blocked != e["muffled"]:
			_set_muffled(e, blocked)


# Only the lights nearest the camera shine (quality), characters' lights first.
# Walls cast shadows in all of them, objects and characters only in the first few
# (quality). What holds a light casts no shadow in it.
func _pick_lights() -> void:
	var cam := get_viewport().get_camera_3d()
	var from := cam.global_position if cam != null else Vector3.ZERO
	var on := lighting_on()
	var list: Array = []
	for s in _sources:
		if int(s["neg"]) > 0:
			(s["node"] as Node3D).visible = not dm or view.shown_at((s["node"] as Node3D).global_position, s["level"])
			continue
		var n: OmniLight3D = s["node"]
		if not on:  # lamps would wash out the even light
			n.visible = false
			continue
		list.append([n.global_position.distance_squared_to(from), n, s["holder"], s["person"], s["sh"]])
	for key in _carried.keys():
		var c: Dictionary = _carried[key]
		if not is_instance_valid(c["holder"]):
			(c["node"] as Node).queue_free()  # its character left
			_carried.erase(key)
			continue
		# A body hidden because we play it: our own light ("me") stands in for its light.
		var shown: bool = key == "me" or (c["holder"] as Node3D).visible
		if int(c["neg"]) == 1:
			(c["node"] as Node3D).visible = shown
			continue
		var n2: OmniLight3D = c["node"]
		if on and shown:
			list.append([n2.global_position.distance_squared_to(from), n2, c["holder"], true, true])
		else:
			n2.visible = false
	list.sort_custom(func(a, b): return a[0] < b[0] if a[3] == b[3] else a[3])
	var q := clampi(quality, 0, 2)
	var lit := 0      # lights shining
	var placed := 0   # of those, not a character's
	var used := 0     # visual layers given out
	var layers := {}  # holder -> its visual layer
	for e in list:
		var n3: OmniLight3D = e[1]
		n3.visible = lit < MAX_LIT and (e[3] or placed < MAX_ON[q])
		n3.shadow_enabled = n3.visible
		if not n3.visible:
			continue
		var objects: bool = e[4] and lit < OBJECT_SHADOWS[q] and n3.shadow_enabled
		lit += 1
		if not e[3]:
			placed += 1
		var mask := 0xFFFFFFFF if objects else WALLS | DarkVolume.LAYER
		if is_instance_valid(e[2]):
			if not layers.has(e[2]):
				layers[e[2]] = OBJECTS
			if objects:
				if layers[e[2]] == OBJECTS and used < HOLDER_LAYERS:
					layers[e[2]] = 1 << (19 - used)
					used += 1
				mask = mask & ~int(layers[e[2]])
		if n3.shadow_caster_mask != mask:
			n3.shadow_caster_mask = mask
	if layers.has(own):
		for body in own_bodies:
			layers[body] = layers[own]
	for h in _layered:
		if is_instance_valid(h) and not layers.has(h):
			_set_layer(h, OBJECTS, 0.0)
	for h in layers:
		_set_layer(h, layers[h], 1.0)
	_layered = layers


# Every lamp that shines now (for the mist).
func shining() -> Array:
	var out: Array = []
	for s in _sources + _carried.values():
		if is_instance_valid(s["node"]) and s["node"] is OmniLight3D and s["node"].visible:
			out.append(s["node"])
	if _vision_light.visible:
		out.append(_vision_light)
	return out


func _set_layer(holder: Node, layer: int, holds: float) -> void:
	for g in holder.find_children("*", "GeometryInstance3D", true, false):
		if g.layers != layer:
			g.layers = layer
		if g.get_instance_shader_parameter("holds_light") != holds:
			g.set_instance_shader_parameter("holds_light", holds)
