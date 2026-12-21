extends Node3D
# Lighting and sound for a SceneView (a child of it, made by scene_view.gd).
#
# Scene data (scene_view.gd keeps it, this draws it):
#   "lighting": {"on": 0|1, "amb": "dark"|"dim"|"bright"}   off = evenly lit (as before)
#   "lights": [{x, z, y, b, d, c, neg, on}]   b/d = bright/dim radius in squares,
#             c = "rrggbb", neg 1 = darkness (takes light away, even when lighting
#             is off), on = name of an object it follows (else it stands free)
#   "sounds": [{x, z, y, s, r, v, on}]       s = built-in loop (sounds.gd LOOPS) or a
#             file in Foundry's data folder, r = how far it carries, v = volume 0-1
# Objects whose kind has a "light" (props.gd: torch, candles, lantern, brazier,
# campfire) give light by themselves. Characters carry the light set on their
# Foundry token (token light bright/dim), passed in by main.gd.
#
# Light levels for the rules: light_at() = 0 dark, 1 dim, 2 bright, walls that
# block light (scene_view.light_blocked) stop it. Visuals are plain point lights
# with shadows by quality; nothing is ray traced.
#
# Quality (0 low, 1 medium, 2 high) limits how many lights shine at once and
# how many cast shadows; set by main.gd from the launch screen (F2 cycles).

const Props := preload("res://props.gd")
const Sounds := preload("res://sounds.gd")

const AMB := {"dark": 0, "dim": 1, "bright": 2}
const MAX_ON := [6, 12, 24]        # lights shining at once, by quality
const MAX_SHADOWS := [0, 3, 8]     # of those, how many cast shadows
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
var quality := 1
var dm := false                   # the DM's client: sees in the dark unless previewing
var preview_dark := false         # DM: show the darkness players see
var show_marks := false           # DM: little markers on free lights and sounds
var vision := {"mode": "basic", "range": 0.0}   # the player's own sight (from Foundry)
var dirty := true                 # rebuild lights and sounds next frame

var _sources: Array = []          # {node: OmniLight3D, b, d, neg, prop: id or -1, name, pos}
var _players: Array = []          # {node: AudioStreamPlayer3D, r, v, prop, name, pos, muffled}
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
	_vision_light.visible = false
	add_child(_vision_light)


func lighting_on() -> bool:
	return int(view.lighting.get("on", 0)) == 1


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


func rebuild() -> void:
	dirty = false
	_clear()
	for l in view.lights:
		_add_source(l["x"], l["z"], float(l["y"]) + float(l.get("h", 1.5)), l["b"], l["d"], Color(str(l["c"])), l["neg"], -1, str(l.get("on", "")))
		if show_marks:
			_mark(Vector3(l["x"], float(l["y"]) + 0.3, l["z"]), "darkness" if l["neg"] else "light", Color(0.3, 0.3, 0.4) if l["neg"] else Color(1, 0.85, 0.4))
	for id in view.props:
		var o: Dictionary = view.props[id]
		var li := Props.light_of(o["kind"])
		if li.size() == 4:
			_add_source(o["x"], o["z"], float(o["y"]) + float(li[3]) * float(o["size"]), li[0], li[1], Color(str(li[2])), 0, id, "")
	for s in view.sounds:
		_add_player(s)
		if show_marks:
			_mark(Vector3(s["x"], float(s["y"]) + 0.3, s["z"]), "sound: " + str(s["s"]).get_file(), Color(0.5, 0.9, 1))
	apply_env()
	_pick_lights()


func _add_source(x: float, z: float, y: float, b: float, d: float, c: Color, neg: int, prop: int, attach: String) -> void:
	var n := OmniLight3D.new()
	n.light_color = c
	n.omni_range = maxf(d, 0.5)
	n.omni_attenuation = 1.2
	n.light_energy = 3.0 if neg else 1.6
	n.light_negative = neg == 1
	n.position = Vector3(x, y, z)
	add_child(n)
	var src := {"node": n, "b": b, "d": d, "neg": neg, "prop": prop, "name": attach.to_lower(), "pos": n.position, "dy": y - _ground_y(prop, attach)}
	_sources.append(src)


func _ground_y(prop: int, attach: String) -> float:
	if prop >= 0 and view.props.has(prop):
		return float(view.props[prop]["y"])
	var id: int = view.prop_by_name(attach) if attach != "" else -1
	return float(view.props[id]["y"]) if id >= 0 else 0.0


func _add_player(s: Dictionary) -> void:
	var p := AudioStreamPlayer3D.new()
	p.position = Vector3(s["x"], float(s["y"]) + float(s.get("h", 1.0)), s["z"])
	p.max_distance = float(s["r"])
	p.unit_size = maxf(1.0, float(s["r"]) / 4.0)
	p.volume_db = linear_to_db(maxf(0.01, float(s["v"])))
	p.attenuation_filter_cutoff_hz = 20500.0
	p.bus = Sounds.BUS_AMBIENT  # Settings > Audio > Ambient
	add_child(p)
	var entry := {"node": p, "r": s["r"], "v": s["v"], "name": str(s.get("on", "")).to_lower(), "pos": p.position, "muffled": false}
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

# Lighting off: the old even light. On: dark (or dim) where no lamp shines; the
# DM still sees enough to build unless previewing the players' darkness.
func apply_env() -> void:
	view.apply_sky()  # which calls adjust_env() back


func adjust_env() -> void:
	var env: Environment = view.env
	if env == null:
		return
	env.tonemap_exposure = 1.0
	var on := lighting_on()
	var sees_dark := dm and not preview_dark
	if on and not sees_dark:
		var amb: int = AMB.get(str(view.lighting.get("amb", "dark")), 0)
		if amb == 0:
			env.ambient_light_color = Color(0.03, 0.03, 0.04)
			if view.sun != null:
				view.sun.light_energy = 0.0
		elif amb == 1:
			env.ambient_light_color = Color(0.16, 0.16, 0.19)
			if view.sun != null:
				view.sun.light_energy = minf(view.sun.light_energy, 0.12)
		if not dm and vision["mode"] == "amp":
			env.tonemap_exposure = 1.8  # low-light vision: dim looks bright
	elif on and sees_dark:
		env.ambient_light_color = env.ambient_light_color * 0.75
	_post.visible = on and not sees_dark
	var mat := _post.material as ShaderMaterial
	mat.set_shader_parameter("gain", 1.6 if vision["mode"] != "basic" and not dm else 1.0)
	_vision_light.visible = on and not dm and vision["mode"] == "darkvision" and float(vision["range"]) > 0.0
	_vision_light.omni_range = maxf(0.5, float(vision["range"]))
	_vision_light.shadow_enabled = quality >= 1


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
		add_child(n)
		c = {"node": n}
		_carried[key] = c
	var n2: OmniLight3D = c["node"]
	c["holder"] = holder
	c["b"] = float(lt[0])
	c["d"] = maxf(float(lt[1]), float(lt[0]))
	c["neg"] = 1 if lt.size() > 3 and int(lt[3]) == 1 else 0
	n2.omni_range = maxf(0.5, c["d"])
	n2.light_color = Color(str(lt[2])) if str(lt[2]).is_valid_html_color() else Color(1, 0.8, 0.55)
	n2.light_negative = c["neg"] == 1
	n2.light_energy = 3.0 if c["neg"] == 1 else 1.6


# ---------------- Rules: light levels ----------------

# 0 dark, 1 dim, 2 bright at p (feet height); darkness sources win over light.
func light_at(p: Vector3) -> int:
	if dirty:
		rebuild()
	var at := p + Vector3(0, 1.0, 0)
	var level := 2
	if lighting_on():
		level = AMB.get(str(view.lighting.get("amb", "dark")), 0)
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
			out.append({"pos": (c["holder"] as Node3D).global_position + Vector3(0, 1.2, 0), "b": c["b"], "d": c["d"], "neg": c["neg"]})
	return out


# ---------------- Every frame ----------------

func _process(delta: float) -> void:
	if view == null:
		return
	if dirty:
		rebuild()
	_t_attach -= delta
	_t_sound -= delta
	_t_pick -= delta
	if _t_attach <= 0.0:
		_t_attach = 0.1
		_follow()
	if _t_sound <= 0.0:
		_t_sound = 0.25
		_muffle()
	if _t_pick <= 0.0:
		_t_pick = 0.5
		_pick_lights()


# Lights and sounds that belong to an object follow it (scripted movement).
func _follow() -> void:
	for s in _sources:
		var id: int = s["prop"]
		if id < 0 and s["name"] != "":
			id = view.prop_by_name(s["name"])
		if id >= 0 and view.props.has(id):
			var o: Dictionary = view.props[id]
			var p := Vector3(o["x"], float(o["y"]) + float(s["dy"]) if s["prop"] >= 0 else float(o["y"]) + 1.5, o["z"])
			(s["node"] as Node3D).position = p
			s["pos"] = p
	for e in _players:
		if e["name"] != "":
			var id: int = view.prop_by_name(e["name"])
			if id >= 0:
				var o2: Dictionary = view.props[id]
				var p2 := Vector3(o2["x"], float(o2["y"]) + 1.0, o2["z"])
				(e["node"] as Node3D).position = p2
				e["pos"] = p2
	for c in _carried.values():
		if is_instance_valid(c.get("holder")) and is_instance_valid(c["node"]):
			(c["node"] as Node3D).global_position = (c["holder"] as Node3D).global_position + Vector3(0, 1.2, 0)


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


# Only the lights nearest the camera shine, and fewer cast shadows (quality).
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
		list.append([n.global_position.distance_squared_to(from), n])
	for c in _carried.values():
		if is_instance_valid(c["node"]):
			var n2: OmniLight3D = c["node"]
			if on or int(c["neg"]) == 1:
				list.append([n2.global_position.distance_squared_to(from) * 0.5, n2])  # carried lights matter more
			else:
				n2.visible = false
	list.sort_custom(func(a, b): return a[0] < b[0])
	var q := clampi(quality, 0, 2)
	for i in list.size():
		var n3: OmniLight3D = list[i][1]
		n3.visible = i < MAX_ON[q]
		n3.shadow_enabled = i < MAX_SHADOWS[q] and not n3.light_negative
