extends Node3D
# Lighting and sound for a SceneView (a child of it, made by scene_view.gd).
#
# Scene data (scene_view.gd keeps it, this draws it):
#   "lighting": {"on": 0|1, "amb": 0-100}   off = evenly lit; amb = base light in percent
#             (older scenes: "dark", "dim" or "bright", see BASE_WORDS)
#   "lights": [{x, z, y, b, d, c, neg, on}]   b/d = bright/dim radius in squares,
#             c = "rrggbb", neg 1 = darkness (takes light away, even when lighting
#             is off), on = name of the object or character it follows (else it stands free)
#             optional: h = height above its level (1.5), e = brightness in percent (100),
#             sh 0 = objects cast no shadow in it, off 1 = switched off
#   "sounds": [{x, z, y, s, r, v, on}]       s = built-in loop (sounds.gd LOOPS) or a
#             file in Foundry's data folder, r = how far it carries, v = volume 0-1
# Objects whose kind has a "light" (props.gd: torch, candles, lantern, brazier,
# campfire) give light by themselves. Characters carry the light set on their
# Foundry token (token light bright/dim), passed in by main.gd.
#
# Light levels for the rules: light_at() = 0 dark, 1 dim, 2 bright, walls that
# block light (scene_view.light_blocked) stop it. Visuals are plain point lights
# with shadows by quality; nothing is ray traced. LIGHT_CODE gives them their
# falloff: full light to the bright radius, then evenly down to nothing at the dim one.
#
# Walls, floors, roofs and shut doors block every light at every quality: a light
# that can't cast shadows doesn't shine. Quality (0 low, 1 medium, 2 high) limits
# how many lights shine at once and in how many of them objects and characters cast
# shadows too; set by main.gd from the launch screen (F2 cycles).

const Props := preload("res://props.gd")
const Sounds := preload("res://sounds.gd")
const SceneFog := preload("res://scene_fog.gd")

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
# share one shader). ATTENUATION is Godot's falloff (1 - x^4)^2 times the shadow,
# x = distance / range; a light carries its bright / dim radius in light_specular.
const LIGHT_MARK := "scene_fx_light"
const LIGHT_CODE := """
// scene_fx_light
instance uniform float holds_light = 0.0;  // 1 on what holds a light: lit on every side
void light() {
	float amount;
	if (LIGHT_IS_DIRECTIONAL) {
		amount = clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * ATTENUATION;
	} else {
		float x = pow(max(1.0 - sqrt(clamp(ATTENUATION, 0.0, 1.0)), 0.0), 0.25);
		float level = clamp((1.0 - x) / max(1.0 - SPECULAR_AMOUNT * 0.5, 0.001), 0.0, 1.0);
		amount = pow(level, 2.2) * max(smoothstep(0.0, 0.15, dot(NORMAL, LIGHT)), holds_light * 0.7);
	}
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * amount;
	SPECULAR_LIGHT += LIGHT_COLOR / PI * amount * ALBEDO * METALLIC;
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
var fog := SceneFog.new()         # draws the scene's fog (scene_view.fog)
var quality := 1
var dm := false                   # the DM's client: sees in the dark unless previewing
var preview_dark := false         # DM: show the darkness players see
var show_marks := false           # DM: little markers on free lights and sounds
var vision := {"mode": "basic", "range": 0.0}   # the player's own sight (from Foundry)
var dirty := true                 # rebuild lights and sounds next frame
var find_character: Callable      # set by main: a character's name (lower case) -> its node, or null
var own: Node3D                   # set by main: our own character ...
var own_bodies: Array = []        # ... and the bodies shown for it (one casts its shadow)
var grid: Node3D                  # set by main: the grid under the scene (hidden in the dark)

var _sources: Array = []          # {node: OmniLight3D, b, d, neg, prop: id or -1, name, pos, h, holder, person}
var _players: Array = []          # {node: AudioStreamPlayer3D, r, v, prop, name, pos, muffled, holder}
var _layered := {}                # nodes on a visual layer of their own -> that layer
var _fresh: Array = []            # new meshes whose materials need LIGHT_CODE
var _lit := {}                    # materials already looked at (instance ids)
var _carried := {}                # key -> {node: OmniLight3D, holder: Node3D, b, d, neg}
var _marks: Node3D
var _vision_light: OmniLight3D
var _post: ColorRect
var _post_layer: CanvasLayer
var _t_attach := 0.0
var _t_sound := 0.0
var _t_pick := 0.0


func _ready() -> void:
	_marks = Node3D.new()
	add_child(_marks)
	fog.fx = self
	add_child(fog)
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
	_vision_light.light_specular = 0.0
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
		RenderingServer.shader_set_code(shader, code + LIGHT_CODE)


# The radii, falloff and strength of a light (LIGHT_CODE reads them).
static func _shape(n: OmniLight3D, b: float, d: float, neg: bool, strength := 1.0) -> void:
	n.omni_range = maxf(d, 0.5)
	n.omni_attenuation = 0.0
	n.light_specular = clampf(b / n.omni_range, 0.0, SOFTEST)
	n.light_negative = neg
	n.light_energy = (3.0 if neg else 1.0) * strength
	n.shadow_bias = SHADOW_BIAS
	n.shadow_normal_bias = SHADOW_NORMAL_BIAS


# ---------------- Building ----------------

func _clear() -> void:
	for s in _sources:
		(s["node"] as Node).queue_free()
	for p in _players:
		(p["node"] as Node).queue_free()
	for c in _marks.get_children():
		c.queue_free()
	_sources = []
	_players = []
	_t_attach = 0.0  # what they follow is looked up in this same frame


func rebuild() -> void:
	dirty = false
	_clear()
	for l in view.lights:
		var lit: bool = int(l.get("off", 0)) == 0 and float(l.get("e", 100.0)) > 0.0
		if lit:
			_add_source(Vector3(l["x"], float(l["y"]) + float(l.get("h", 1.5)), l["z"]), l["b"], l["d"], Color(str(l["c"])), l["neg"], -1, str(l.get("on", "")),
					0.0, float(l.get("e", 100.0)) / 100.0, int(l.get("sh", 1)) == 1)
		if show_marks:
			_mark(Vector3(l["x"], float(l["y"]) + 0.3, l["z"]), ("darkness" if l["neg"] else "light") + ("" if lit else " (off)"), Color(0.3, 0.3, 0.4) if l["neg"] else Color(1, 0.85, 0.4))
	for id in view.props:
		var o: Dictionary = view.props[id]
		var li := Props.light_of(o["kind"])
		if li.size() == 4:
			_add_source(Vector3(o["x"], float(o["y"]) + float(li[3]) * float(o["size"]), o["z"]), li[0], li[1], Color(str(li[2])), 0, id, "", float(li[3]))
	for s in view.sounds:
		_add_player(s)
		if show_marks:
			_mark(Vector3(s["x"], float(s["y"]) + 0.3, s["z"]), "sound: " + str(s["s"]).get_file(), Color(0.5, 0.9, 1))
	apply_env()
	_follow()
	_ride()
	_pick_lights()


# h: the light's height in the object that gives it (prop >= 0), at size 1.
# strength: 1 = normal brightness; shadow: objects and characters may cast shadows in it.
func _add_source(at: Vector3, b: float, d: float, c: Color, neg: int, prop: int, attach: String, h := 0.0, strength := 1.0, shadow := true) -> void:
	var n := OmniLight3D.new()
	n.light_color = c
	_shape(n, b, d, neg == 1, strength)
	n.position = at
	add_child(n)
	_sources.append({"node": n, "b": b, "d": d, "neg": neg, "prop": prop, "name": attach.to_lower(), "pos": at,
		"h": h, "holder": null, "person": false, "sh": shadow})


func _add_player(s: Dictionary) -> void:
	var p := AudioStreamPlayer3D.new()
	p.position = Vector3(s["x"], float(s["y"]) + float(s.get("h", 1.0)), s["z"])
	p.max_distance = float(s["r"])
	p.unit_size = maxf(1.0, float(s["r"]) / 4.0)
	p.volume_db = linear_to_db(maxf(0.01, float(s["v"])))
	p.max_db = maxf(p.max_db, p.volume_db)  # volumes above 1 are louder close by too
	p.attenuation_filter_cutoff_hz = 20500.0
	p.bus = Sounds.BUS_AMBIENT  # Settings > Audio > Ambient
	add_child(p)
	var entry := {"node": p, "r": s["r"], "v": s["v"], "name": str(s.get("on", "")).to_lower(), "pos": p.position, "muffled": false, "holder": null}
	_players.append(entry)
	var name := str(s["s"])
	if sounds != null:
		sounds.fetch_loop(name, func(stream: AudioStream):
			if is_instance_valid(p) and stream != null:
				p.stream = stream
				p.play())


func _mark(pos: Vector3, text: String, colour: Color) -> void:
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
	env.background_energy_multiplier = 1.0
	var on := lighting_on()
	var sees_dark := dm and not preview_dark
	var base := 1.0
	if on and not sees_dark:
		base = base_light(view.lighting.get("amb", 0))
		var strength := pow(base, 2.2)  # so that 50 % looks half as bright
		env.ambient_light_color = env.ambient_light_color * base
		env.background_energy_multiplier = strength
		if view.sun != null:
			view.sun.light_energy *= strength
		if not dm and vision["mode"] == "amp":
			env.tonemap_exposure = 1.8  # low-light vision: dim looks bright
	elif on and sees_dark:
		env.ambient_light_color = env.ambient_light_color * 0.75
	if grid != null:
		grid.visible = base >= 0.995  # it glows by itself: not in the dark
	_post.visible = on and not sees_dark
	var mat := _post.material as ShaderMaterial
	mat.set_shader_parameter("gain", 1.6 if vision["mode"] != "basic" and not dm else 1.0)
	_vision_light.visible = on and not dm and vision["mode"] == "darkvision" and float(vision["range"]) > 0.0
	_vision_light.omni_range = maxf(0.5, float(vision["range"]))
	fog.refresh()  # as bright as the scene now is


func set_vision(v) -> void:
	vision = {"mode": "basic", "range": 0.0}
	if v is Dictionary:
		vision["mode"] = str(v.get("mode", "basic")) if str(v.get("mode", "")) in ["basic", "darkvision", "amp"] else "basic"
		vision["range"] = clampf(float(v.get("range", 0.0)), 0.0, 200.0)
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
	if c.is_empty() or not is_instance_valid(c["node"]):
		var n := OmniLight3D.new()
		n.visible = false  # until _pick_lights has looked at it
		add_child(n)
		c = {"node": n}
		_carried[key] = c
		_t_pick = 0.0
	var n2: OmniLight3D = c["node"]
	c["holder"] = holder
	c["b"] = float(lt[0])
	c["d"] = maxf(float(lt[1]), float(lt[0]))
	c["neg"] = 1 if lt.size() > 3 and int(lt[3]) == 1 else 0
	n2.light_color = Color(str(lt[2])) if str(lt[2]).is_valid_html_color() else Color(1, 0.8, 0.55)
	_shape(n2, c["b"], c["d"], c["neg"] == 1)


# ---------------- Rules: light levels ----------------

# 0 dark, 1 dim, 2 bright at p (feet height); darkness sources win over light.
func light_at(p: Vector3) -> int:
	if dirty:
		rebuild()
	var at := p + Vector3(0, 1.0, 0)
	var level := 2
	if lighting_on():
		var base := base_light(view.lighting.get("amb", 0))
		level = 0 if base < BASE_DIM else (1 if base <= BASE_BRIGHT else 2)
	var dark := false
	for s in _all_sources():
		var pos: Vector3 = s["pos"]
		var dist := pos.distance_to(at)
		if dist > float(s["d"]) or view.light_blocked(pos, at, "l"):
			continue
		if int(s["neg"]) == 1:
			dark = true
		elif lighting_on():
			level = maxi(level, 2 if dist <= float(s["b"]) else 1)
	return 0 if dark else level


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
	if dirty:
		rebuild()
	_t_attach -= delta
	_t_sound -= delta
	_t_pick -= delta
	if _t_attach <= 0.0:
		_t_attach = 0.1
		_follow()
	_ride()
	if _t_sound <= 0.0:
		_t_sound = 0.25
		_muffle()
	if _t_pick <= 0.0:
		_t_pick = 0.5
		_pick_lights()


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
			s["pos"] = h.global_transform * Vector3(0, s["h"], 0)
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
			e["muffled"] = blocked
			var p: AudioStreamPlayer3D = e["node"]
			p.attenuation_filter_cutoff_hz = 900.0 if blocked else 20500.0
			p.volume_db = linear_to_db(maxf(0.01, float(e["v"]))) - (9.0 if blocked else 0.0)


# Only the lights nearest the camera shine (quality), characters' lights first.
# Walls cast shadows in all of them, objects and characters only in the first few
# (quality). What holds a light casts no shadow in it.
func _pick_lights() -> void:
	var cam := get_viewport().get_camera_3d()
	var from := cam.global_position if cam != null else Vector3.ZERO
	var on := lighting_on()
	var list: Array = []
	for s in _sources:
		var n: OmniLight3D = s["node"]
		# Lighting off: only darkness shows (lamps would wash out the even light).
		var wanted := on or int(s["neg"]) == 1
		if not wanted:
			n.visible = false
			continue
		list.append([n.global_position.distance_squared_to(from), n, s["holder"], s["person"], s["sh"]])
	for key in _carried.keys():
		var c: Dictionary = _carried[key]
		if not is_instance_valid(c["holder"]):
			(c["node"] as Node).queue_free()  # its character left
			_carried.erase(key)
			continue
		var n2: OmniLight3D = c["node"]
		# A body hidden because we play it: our own light ("me") stands in for its light.
		if (on or int(c["neg"]) == 1) and (key == "me" or (c["holder"] as Node3D).visible):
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
		n3.shadow_enabled = n3.visible and not n3.light_negative
		if not n3.visible:
			continue
		var objects: bool = e[4] and lit < OBJECT_SHADOWS[q] and n3.shadow_enabled
		lit += 1
		if not e[3]:
			placed += 1
		var mask := 0xFFFFFFFF if objects else WALLS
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


func _set_layer(holder: Node, layer: int, holds: float) -> void:
	for g in holder.find_children("*", "GeometryInstance3D", true, false):
		if g.layers != layer:
			g.layers = layer
		if g.get_instance_shader_parameter("holds_light") != holds:
			g.set_instance_shader_parameter("holds_light", holds)
