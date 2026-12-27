extends Node3D
# Attacks and abilities that work on an area (a child of main.gd, for players and the GM).
#
# start() lets the shape follow the mouse (or the crosshair): a circle where one looks or around
# whoever does it, a cone or a line from them. It lies on the ground, stops at walls, and
# everybody in it has a ring and is named. A click uses it, Shift + click on somebody leaves
# them out, a right click or Esc takes it back. Afterwards everyone sees for a moment where it
# went (show_used, the bot's message "area").
#
# area: {shape: "circle" | "cone" | "line", size, angle (degrees, cone), width (line), self
# (a circle around whoever does it), walls (they stop it)}, in squares; from the rules module or the GM.

const InputActions := preload("res://input_actions.gd")
const Reach := preload("res://reach.gd")
const MistLight := preload("res://mist_light.gd")

const BODY := 0.3        # who is touched counts, not only who stands in it with the middle
const EYE := 0.9         # walls count at this height, as in scene_view.gd blocks_line
const DIRS := MistLight.DIRS
const LASTS := 1.6       # seconds everyone sees where it went
const TINT := Color(1.0, 0.45, 0.12, 0.3)
const NO := Color(0.6, 0.6, 0.6, 0.25)   # it can't be used there
# Laid over whatever ground is there, as in reach.gd. ways: how far each direction is free of walls.
const SHAPE := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D ways : filter_nearest, repeat_disable;
uniform vec4 color : source_color;
uniform int kind;        // 0 circle, 1 cone, 2 line
uniform float size;
uniform float half_angle;
uniform float half_width;
uniform float way;
varying flat vec3 at;
void vertex() {
	at = MODEL_MATRIX[3].xyz;
}
void fragment() {
	vec4 v = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, textureLod(depth_tex, SCREEN_UV, 0.0).r) * 2.0 - 1.0, 1.0);
	vec3 p = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec3 n = normalize(cross(dFdx(p), dFdy(p)));
	vec3 off = p - at;
	float r = length(off.xz);
	float turn = atan(off.z, off.x);
	float d = length(off) - size;           // below 0 = inside
	if (kind == 1) {
		float a = abs(mod(turn - way + PI, TAU) - PI) - half_angle;
		d = max(d, a < 1.5 ? r * sin(a) : r);
	} else if (kind == 2) {
		vec2 dir = vec2(cos(way), sin(way));
		d = max(d, max(-dot(off.xz, dir), abs(off.x * dir.y - off.z * dir.x) - half_width));
	}
	d = max(d, r - texelFetch(ways, ivec2(int(floor(turn / TAU * 256.0 + 256.0)) & 255, 0), 0).r);
	if (d > 0.0 || abs(n.y) < 0.35 || abs(off.y) > 0.4 * r + 0.6) {
		discard;
	}
	ALBEDO = color.rgb;
	ALPHA = max(color.a, smoothstep(-0.09, -0.05, d) * color.a * 3.0);
}
"""

var main
var now := {}            # what is aimed: {area, range, name, me (key), from (-> its place), use (area, keys), ok (-> still allowed), off (called if it is put nowhere)}
var hit: Array = []      # who is in it: "p:<user id>" or "e:<enemy id>"
var text := ""           # what one reads about it
var good := false        # it can be used there
var _at = null           # where it is (Vector3), null = nowhere
var _way := 0.0          # which way a cone or line goes (radians, from +X to +Z)
var _reach := {}         # {dist, los} to where it is aimed
var _spared := {}        # left out by hand
var _key: Array = []
var _shape: MeshInstance3D
var _rings: Array = []
var _used: Array = []    # shapes that fade: [node, seconds]


func active() -> bool:
	return not now.is_empty()


func start(what: Dictionary) -> void:
	stop()
	now = what
	if _shape == null:
		_shape = _make_shape()


func stop() -> void:
	var off = now.get("off")
	now = {}
	hit = []
	text = ""
	_at = null
	_spared = {}
	_key = []
	if _shape != null:
		_shape.visible = false
	_mark([])
	if off is Callable:
		off.call()


# Another shape for what is being aimed.
func change(area: Dictionary) -> void:
	now["area"] = area
	_key = []


# Mouse and keys while it is aimed. True if it was for us.
func input(event: InputEvent) -> bool:
	if not active():
		return false
	if event.is_action_pressed("cancel") and not InputActions.is_typing(self):
		stop()
		main.roll_label.text = "Not used."
		return true
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		stop()
		main.roll_label.text = "Not used."
		return true
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var no := click(event.shift_pressed or (Input.is_action_pressed("select_add") and not main.running()))
		if no != "":
			main.roll_label.text = no
		return true
	return false


# Uses it, or leaves out whoever is under the mouse (or takes them in again). Returns why not, or "".
func click(spare: bool) -> String:
	if spare:
		var key := _under()
		if key != "" and (hit.has(key) or _spared.has(key)):
			if _spared.has(key):
				_spared.erase(key)
			else:
				_spared[key] = true
			_key = []
		return ""
	_key = []
	_follow()
	if not good:
		return text
	var area: Dictionary = (now["area"] as Dictionary).merged({"at": [snappedf(_at.x, 0.01), snappedf(_at.y, 0.01), snappedf(_at.z, 0.01)], "way": snappedf(_way, 0.001)}).merged(_reach)
	var use: Callable = now["use"]
	var who := hit
	now.erase("off")
	stop()
	use.call(area, who)
	return ""


func hint() -> String:
	return "Click: use it here. Shift + click on somebody: leave them out. %s: don't" % InputActions.key_text("cancel")


func _process(delta: float) -> void:
	for u in _used:
		u[1] -= delta
		var c: Color = u[2]
		(u[0].material_override as ShaderMaterial).set_shader_parameter("color", Color(c, c.a * clampf(u[1] / LASTS, 0.0, 1.0) * 1.5))
		if u[1] <= 0.0:
			u[0].queue_free()
	_used = _used.filter(func(u): return u[1] > 0.0)
	if not active():
		return
	if not main.joined or main.load_state != "" or not now["ok"].call():
		stop()
		return
	_follow()


# Where it is now and who is in it: worked out anew when something it depends on has moved, and 4 times a second.
func _follow() -> void:
	var from: Vector3 = now["from"].call()
	var free: bool = Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
	if free and get_viewport().gui_get_hovered_control() != null and not _key.is_empty():
		return  # over a window: it stays where it was
	var screen: Vector2 = main.pointer._aim()
	var key := [screen, main.camera.global_transform, from, Time.get_ticks_msec() / 250]
	if key == _key:
		return
	_key = key
	var area: Dictionary = now["area"]
	_at = from
	_reach = {"dist": 0.0, "los": true}
	if not area.get("self", false):
		_at = _spot(screen, from)
	elif area["shape"] != "circle":
		var d: Vector3 = main.camera.project_ray_normal(screen)
		var seen = main.pointer.spot(screen) if free else null
		if seen != null and Vector2(seen.x - from.x, seen.z - from.z).length() > 0.05:
			d = seen - from
		_way = atan2(d.z, d.x)
	_shape.visible = _at != null
	if _at == null:
		good = false
		hit = []
		_mark([])
		text = "%s: aim at the ground." % now["name"]
		return
	var all := _everybody(from)
	hit = all.keys().filter(func(k): return not _spared.has(k) and covers(area, _at, _way, all[k]) \
			and not (area.get("self", false) and k == now["me"]) \
			and (not area.get("walls", true) or not main.view.blocks_line(_at, all[k])))
	if not area.get("self", false):
		_reach = {"dist": snappedf(from.distance_to(_at), 0.01), "los": not main.view.blocks_line(from, _at)}
	var verdict := Reach.judge(now.get("range"), _reach["dist"], _reach["los"])
	good = verdict["ok"]
	# (whom one can't see isn't given away)
	var seen_ones := hit.filter(func(k): return not main._playing() or k == now["me"] or not (main._in_the_dark(k) or main.view.blocks_line(from, all[k])))
	var names := seen_ones.map(func(k): return "you" if main._playing() and k == now["me"] else str(main._target_entry(k)["name"]))
	text = "%s: %s" % [now["name"], "nobody" if names.is_empty() else "%d in it: %s" % [names.size(), ", ".join(PackedStringArray(names))]]
	if not good:
		text = "%s: %s" % [now["name"], verdict["text"]]
	lay(_shape, area, _at, _way, TINT if good else NO)
	_mark(seen_ones.map(func(k): return all[k]) if good else [])


# The spot on the ground a circle is aimed at, or null.
func _spot(screen: Vector2, from: Vector3):
	var p = main.pointer.spot(screen)
	if p == null:
		return null
	if main.view.blocks_line(from, p):
		# On the face of a wall: just before it.
		var near: Vector3 = p + Vector3(from.x - p.x, 0, from.z - p.z).limit_length(0.15)
		if not main.view.blocks_line(from, near):
			p = near
	return Vector3(p.x, main.view.ground_at(Vector2(p.x, p.z), p.y), p.z)


# Everybody it could hit: key -> their feet. Not the dead.
func _everybody(from: Vector3) -> Dictionary:
	var out := {}
	for id in main.enemies:
		if not main.enemies[id]["dead"]:
			out["e:" + id] = (main.enemies[id]["node"] as Node3D).position
	for id in main.others:
		if str(main.others[id].get("down", "")) != "dead":
			out["p:" + id] = (main.others[id]["node"] as Node3D).position
	out[now["me"]] = from
	return out


func _under() -> String:
	var screen: Vector2 = main.pointer._aim()
	if main._playing():
		return main._char_at(screen)
	var t: Dictionary = main.dm.picker.char_at(screen)
	return "" if t.is_empty() else "p:" + str(t["userId"]) if t.has("userId") else "e:" + str(t["id"])


# Whether whoever stands at p is in it.
static func covers(area: Dictionary, at: Vector3, way: float, p: Vector3) -> bool:
	var d := p - at
	if d.length() > float(area["size"]) + BODY:
		return false
	var flat := Vector2(d.x, d.z)
	match area["shape"]:
		"cone":
			var a := absf(angle_difference(way, flat.angle())) - deg_to_rad(float(area["angle"])) / 2.0
			return a <= 0.0 or flat.length() * (sin(a) if a < PI / 2.0 else 1.0) <= BODY
		"line":
			var dir := Vector2.from_angle(way)
			return flat.dot(dir) >= -BODY and absf(flat.cross(dir)) <= float(area["width"]) / 2.0 + BODY
	return true


# ---------------- What one sees ----------------

func _make_shape() -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = BoxMesh.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta("no_pick", true)
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = SHAPE
	node.material_override = m
	add_child(node)
	return node


func lay(node: MeshInstance3D, area: Dictionary, at: Vector3, way: float, tint: Color) -> void:
	var size := float(area["size"])
	(node.mesh as BoxMesh).size = Vector3(size * 2.0 + 0.2, size * 1.2 + 1.4, size * 2.0 + 0.2)
	node.position = at
	var m := node.material_override as ShaderMaterial
	m.set_shader_parameter("kind", {"cone": 1, "line": 2}.get(area["shape"], 0))
	m.set_shader_parameter("size", size)
	m.set_shader_parameter("half_angle", deg_to_rad(float(area.get("angle", 360.0))) / 2.0)
	m.set_shader_parameter("half_width", float(area.get("width", 1.0)) / 2.0)
	m.set_shader_parameter("way", way)
	m.set_shader_parameter("color", tint)
	var ways := free_ways(at, size) if area.get("walls", true) else _no_walls()
	m.set_shader_parameter("ways", ImageTexture.create_from_image(Image.create_from_data(DIRS, 1, false, Image.FORMAT_RF, ways.to_byte_array())))


static func _no_walls() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(DIRS)
	out.fill(MistLight.FAR)
	return out


# How far one gets from here in each direction before something that blocks_line counts stands in the way.
func free_ways(at: Vector3, size: float) -> PackedFloat32Array:
	var out := _no_walls()
	var view = main.view
	var here := Vector2(at.x, at.z)
	var y := at.y + EYE
	var cast := func(a: Vector2, b: Vector2):
		if Geometry2D.get_closest_point_to_segment(here, a, b).distance_to(here) < size:
			MistLight._cast(a - here, b - here, out, PackedFloat32Array())
	for wp in view.wall_parts:
		if not wp.get("lintel", false) and y > float(wp["y"]) and y < float(wp["y"]) + float(wp["h"]) and not view._wall_passes(wp, view.SIGHT_PASS, "vb"):
			cast.call(wp["a"], wp["b"])
	for i in view.segments.size():
		if view._seg_door[i] != "" and not view._seg_open(i) and y > float(view._seg_y[i]) and y < float(view._seg_y[i]) + float(view._seg_height[i]):
			cast.call(view.segments[i][0], view.segments[i][1])
	for w in view.walls.values():
		var mid := Vector2(float(w["x"]), float(w["z"]))
		var half := Vector2(0.5, 0) if w["axis"] == "x" else Vector2(0, 0.5)
		cast.call(mid - half, mid + half)
	for o in view._stones.values():
		var off := Vector2(o["x"], o["z"]) - here
		if off.length() < size + float(o["size"]):
			var half: Vector2 = off.normalized().orthogonal() * view.stone_half(o, y)
			if half != Vector2.ZERO:
				cast.call(here + off - half, here + off + half)
	view.hull.first_walls(Vector3(at.x, y, at.z), size, y, out)
	return out


# Rings under whoever is in it.
func _mark(spots: Array) -> void:
	while _rings.size() < spots.size():
		var ring := Reach.make_ground_ring()
		add_child(ring)
		_rings.append(ring)
	for i in _rings.size():
		if i < spots.size():
			Reach.lay_ground_ring(_rings[i], spots[i], 0.45, 0.09, Color(1.0, 0.2, 0.1, 0.95))
		else:
			_rings[i].visible = false


# Somebody used one: everyone sees where, for a moment.
func show_used(msg: Dictionary) -> void:
	var area: Dictionary = msg["area"] if msg.get("area") is Dictionary else {}
	var at: Array = msg.get("at", [])
	if not area.has("size") or at.size() != 3:
		return
	var node := _make_shape()
	var tint := Color(TINT, 0.4)
	lay(node, area, Vector3(at[0], at[1], at[2]), float(msg.get("way", 0.0)), tint)
	_used.append([node, LASTS, tint])
