extends CanvasLayer
# Pings and the measuring tool, for the GM and players (a child of main.gd).
#
# Ping: a spot everybody who sees this scene is shown, with a name in that user's Foundry
# colour ("Ann (Mike)": the character and its player; GM; or whom the GM is playing), through walls too; an arrow at the edge of the screen while it is out of view.
# As in Foundry and Roll20 the GM holds the left button still (Play mode, Select); players
# press the middle button; {ping} does it everywhere. The bot passes it on ("ping").
#
# Measuring: the straight line through space from one point to another, in metres, on this
# screen only. Click, click (or drag). On a character it goes to where they stand, the same
# as attacks measure. A player gets the distance from themselves until they click.

const InputActions := preload("res://input_actions.gd")
const Models := preload("res://models.gd")

const HELP := "Click a point, then another (or drag): the straight distance between them in metres, heights included. On a character it counts from where they stand. Right click: take the line away."
const HOLD_MS := 500           # as in Foundry
const LASTS := 5.0             # seconds a ping shows: time enough to turn round
const EDGE := 46.0             # how far from the edge of the screen the arrow is

var main
var measuring := false         # a player's tool; the GM's is dm.tool / dm.gm_tool
var line: Array = []           # [from] while the other end follows the mouse, or [from, to]
var _pings: Array = []         # {at, name, color, t}
var _at = null                 # where the free end is now (Vector3 or null)
var _hold = null               # the screen point the left button is held on
var _hold_ms := 0
var _pressed = null            # where the left button began the line (a drag ends it)
var _scene := ""
var _key: Array = []           # what _at was worked out for
var _draw: Control


func _ready() -> void:
	layer = -1  # over the world, under every window
	_draw = Control.new()
	_draw.set_anchors_preset(Control.PRESET_FULL_RECT)
	_draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_draw.draw.connect(_paint)
	add_child(_draw)


# ---------------- Pings ----------------

# Shows everybody the spot at this point of the screen.
func ping(screen: Vector2) -> void:
	var at = spot(screen)
	if at == null:
		_say("Nothing there to ping.")
		return
	var here: String = main._scene_here()
	if here == "":  # never saved: nobody else can see it
		_add({"x": at.x, "y": at.y, "z": at.z, "name": "", "color": ""})
		_say("Only you see this ping: the scene was never saved.")
		return
	main._send({"type": "ping", "scene": here, "x": snappedf(at.x, 0.01), "y": snappedf(at.y, 0.01), "z": snappedf(at.z, 0.01)})


# Someone's ping (main.gd has checked that it is in the scene on this screen).
func _add(msg: Dictionary) -> void:
	var who := str(msg.get("name", ""))
	if str(msg.get("player", "")) != "":
		who += " (%s)" % msg["player"]
	_pings.append({"at": Vector3(float(msg.get("x", 0.0)), float(msg.get("y", 0.0)), float(msg.get("z", 0.0))),
		"name": who, "color": Color.from_string(str(msg.get("color", "")), Color(1.0, 0.75, 0.2)), "t": 0.0})


# ---------------- Measuring ----------------

func on() -> bool:
	if main._playing():
		return measuring
	return (main.dm.tool if main.dm.edit_mode else main.dm.gm_tool) == "measure"


func clear() -> void:
	line = []
	_pressed = null


func toggle() -> void:
	clear()
	if main._playing():
		measuring = not measuring
	elif main.dm.edit_mode:
		main.dm._set_tool("select" if on() else "measure")
	else:
		main.dm._use_gm_tool("select" if on() else "measure")


# What the measuring player reads at the bottom of the screen ("" = not measuring).
func hint() -> String:
	return InputActions.fmt("Measuring. Click: from here to there. {measure}: done") if measuring else ""


static func metres(a: Vector3, b: Vector3) -> String:
	var d := a.distance_to(b) * Models.SQUARE
	return ("%.2f m" if d < 9.995 else "%.1f m") % d


# ---------------- Mouse and keys ----------------

# Mouse and keys on the map, for the GM and players. True if it was one of ours.
func input(event: InputEvent) -> bool:
	if event is InputEventKey:
		if InputActions.is_typing(self) or event.echo:
			return false
		if event.is_action_pressed("ping", false, true):
			if get_viewport().gui_get_hovered_control() == null or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				ping(_aim())
			return true
		if event.is_action_pressed("measure", false, true):
			toggle()
			return true
		return false
	if not event is InputEventMouseButton:
		return false
	var at := _aim() if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else (event as InputEventMouseButton).position
	if event.button_index == MOUSE_BUTTON_MIDDLE and main._playing():
		if event.pressed:
			ping(at)
		return true
	if event.button_index == MOUSE_BUTTON_LEFT:
		_hold = at if event.pressed and _may_hold() else null
		_hold_ms = Time.get_ticks_msec()
	if not on():
		return false
	if event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			clear()
		return true
	if event.button_index != MOUSE_BUTTON_LEFT:
		return false
	if event.pressed:
		var p = spot(at)
		if p == null:
			_say("Nothing there to measure to.")
		elif line.size() == 1:
			line.append(p)
		else:
			line = [p]
			_pressed = at
	elif _pressed != null:
		if at.distance_to(_pressed) > 8.0 and line.size() == 1:
			var p = spot(at)
			if p != null:
				line.append(p)  # dragged from one to the other
		_pressed = null
	return true


# Esc: takes the line away first, then (a player's) the tool. True if there was something.
func cancel() -> bool:
	if not on() or (line.is_empty() and not measuring):
		return false
	if line.is_empty():
		measuring = false
	clear()
	return true


# Holding the button still pings only where a click does nothing else than pick.
func _may_hold() -> bool:
	var dm = main.dm
	return not main._playing() and not dm.edit_mode and dm.gm_tool in ["select", "measure"] and dm.aiming.is_empty() \
			and not dm.target_mode and (dm.npc_dialog == null or dm.npc_dialog.armed.is_empty())


func _aim() -> Vector2:
	return get_viewport().get_visible_rect().size / 2.0 if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else get_viewport().get_mouse_position()


# The point in the world seen at this point of the screen, or null. A character there
# counts as the spot it stands on.
func spot(screen: Vector2):
	var cam: Camera3D = main.camera
	var from := cam.project_ray_origin(screen)
	var hit: Dictionary = main.view.surface_hit(from, cam.project_ray_normal(screen))
	var far: float = from.distance_to(hit["position"]) if not hit.is_empty() else INF
	var who = null
	if main._playing():
		var key: String = main._char_at(screen)
		if key != "" and not main._in_the_dark(key):
			who = main._target_entry(key)["node"]
	else:
		var t: Dictionary = main.dm.picker.char_at(screen)
		who = main.dm._node_of(t) if not t.is_empty() else null
	if who != null and from.distance_to(who.position) < far + 1.5:  # (not one behind a wall)
		return who.position
	if not hit.is_empty():
		return hit["position"]
	return main.dm._ground_point(screen) if not main._playing() else null


func _say(text: String) -> void:
	if main._playing():
		main.roll_label.text = text
	else:
		main.dm._status(text)


# ---------------- On the screen ----------------

func _process(delta: float) -> void:
	if not main.joined or main.load_state != "" or main._scene_here() != _scene:
		_scene = main._scene_here() if main.joined else ""
		_pings = []
		_hold = null
		clear()
	if not main.joined or not main._playing():
		measuring = false
	if _hold != null:
		if _hold.distance_to(get_viewport().get_mouse_position()) > main.dm.CLICK_SLOP or not _may_hold():
			_hold = null
		elif Time.get_ticks_msec() - _hold_ms >= HOLD_MS:
			ping(_hold)
			_hold = null
			main.dm.held_still()
			if on() and _pressed != null:
				clear()  # it was a ping, not the start of a line
	for p in _pings:
		p["t"] += delta
	_pings = _pings.filter(func(p): return p["t"] < LASTS)
	_follow()
	if on() or not _pings.is_empty():
		_draw.visible = true
		_draw.queue_redraw()
	else:
		_draw.visible = false


# Where the free end is: worked out anew only when the mouse or the camera has moved.
func _follow() -> void:
	if not on() or line.size() == 2 or (Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and get_viewport().gui_get_hovered_control() != null):
		_at = null
		_key = []
		return
	var now := [_aim(), main.camera.global_transform, Time.get_ticks_msec() / 250]
	if now != _key:
		_key = now
		_at = spot(now[0])


func _paint() -> void:
	for p in _pings:
		_paint_ping(p)
	if not on():
		return
	var a = line[0] if not line.is_empty() else (main.token.position if main._playing() else null)
	var b = line[1] if line.size() == 2 else _at
	if not line.is_empty():
		_dot(a)
	if b != null:
		_dot(b)
	if a == null or b == null:
		return
	var ends := _in_front(a, b)
	if not line.is_empty() and not ends.is_empty():
		_draw.draw_line(ends[0], ends[1], Color(0, 0, 0, 0.7), 5.0, true)
		_draw.draw_line(ends[0], ends[1], Color(1.0, 0.85, 0.3), 2.5, true)
	# The number stands at the far end; when that is out of sight, at the middle of the screen.
	var room := _room()
	var at: Vector2 = main.camera.unproject_position(b) if not main.camera.is_position_behind(b) else room.get_center()
	at = at.clamp(room.position + Vector2(8, 40), room.end - Vector2(150, 12))
	_text(at + Vector2(16, -14), metres(a, b) + (" from you" if line.is_empty() else ""), Color(1.0, 0.92, 0.6), 22)


func _dot(at: Vector3) -> void:
	if not main.camera.is_position_behind(at):
		var p: Vector2 = main.camera.unproject_position(at)
		_draw.draw_circle(p, 6.0, Color(0, 0, 0, 0.7))
		_draw.draw_circle(p, 4.0, Color(1.0, 0.85, 0.3))


# The part of a line in the world that is in front of the camera, on the screen, or [].
func _in_front(a: Vector3, b: Vector3) -> PackedVector2Array:
	var cam: Camera3D = main.camera
	var ahead := -cam.global_basis.z
	var near := cam.near + 0.01
	var da := (a - cam.global_position).dot(ahead)
	var db := (b - cam.global_position).dot(ahead)
	if da < near and db < near:
		return PackedVector2Array()
	if da < near:
		a = a.lerp(b, (near - da) / (db - da))
	elif db < near:
		b = b.lerp(a, (near - db) / (da - db))
	return PackedVector2Array([cam.unproject_position(a), cam.unproject_position(b)])


# Rings spreading on the ground, a marker above them and the name; or an arrow at the edge.
func _paint_ping(p: Dictionary) -> void:
	var cam: Camera3D = main.camera
	var at: Vector3 = p["at"]
	var fade := clampf((LASTS - p["t"]) * 2.0, 0.0, 1.0)
	var col := Color(p["color"], fade)
	var dark := Color(0, 0, 0, 0.7 * fade)
	var room := _room()
	var on_screen: bool = not cam.is_position_behind(at) and room.has_point(cam.unproject_position(at))
	if on_screen:
		var size := maxf(0.6, cam.global_position.distance_to(at) * 0.04)
		for i in 2:
			var k := fposmod(p["t"] - 0.5 * i, 1.0)
			if p["t"] < 0.5 * i:
				continue
			var ring := PackedVector2Array()
			for n in 33:
				var q := at + Vector3(cos(TAU * n / 32.0), 0.0, sin(TAU * n / 32.0)) * size * k
				if cam.is_position_behind(q):
					ring.clear()
					break
				ring.append(cam.unproject_position(q))
			if ring.size() > 1:
				_draw.draw_polyline(ring, Color(dark, dark.a * (1.0 - k)), 6.0, true)
				_draw.draw_polyline(ring, Color(col, fade * (1.0 - k)), 3.0, true)
		var tip: Vector2 = cam.unproject_position(at) + Vector2(0, -6.0 - 10.0 * absf(sin(p["t"] * PI * 1.5)))
		_arrow(tip, Vector2.DOWN, col, dark)
		_text(tip + Vector2(0, -32), p["name"], col, 18, true)
		return
	# Out of view: which way to turn. Behind us it is left or right, never "up".
	var there: Vector3 = cam.global_transform.affine_inverse() * at
	var way := Vector2(there.x, -there.y)
	if there.z > 0.0:
		way = Vector2(signf(there.x) if there.x != 0.0 else 1.0, 0.0)
	else:
		way = cam.unproject_position(at) - room.get_center()
	way = way.normalized() if way.length() > 0.001 else Vector2.RIGHT
	var half := room.size / 2.0 - Vector2(EDGE, EDGE)
	var out := room.get_center() + way * minf(half.x / maxf(absf(way.x), 0.0001), half.y / maxf(absf(way.y), 0.0001))
	_arrow(out + way * 12.0, way, col, dark)
	_text((out - way * 16.0).clamp(room.position + Vector2(70, 40), room.end - Vector2(70, 20)) + Vector2(0, -18), p["name"], col, 18, true)


func _arrow(tip: Vector2, way: Vector2, col: Color, dark: Color) -> void:
	var side := way.orthogonal()
	_draw.draw_colored_polygon(PackedVector2Array([tip + way * 4.0, tip - way * 26.0 + side * 15.0, tip - way * 26.0 - side * 15.0]), dark)
	_draw.draw_colored_polygon(PackedVector2Array([tip, tip - way * 23.0 + side * 10.0, tip - way * 23.0 - side * 10.0]), col)


func _text(at: Vector2, text: String, col: Color, size: int, middle := false) -> void:
	if text == "":
		return
	var font := _draw.get_theme_default_font()
	if middle:
		at.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x / 2.0
	_draw.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 6, Color(0, 0, 0, 0.9 * col.a))
	_draw.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


# The part of the screen no bar or docked window covers.
func _room() -> Rect2:
	var r := get_viewport().get_visible_rect()
	if main._playing():
		return r
	var dm = main.dm
	var left: float = dm.frame.strip.size.x
	var right := r.end.x
	for c: Control in [main.panels.docks["left"], main.panels.slot_cols["left"], main.panels.docks["right"], main.panels.slot_cols["right"]]:
		if not c.is_visible_in_tree():
			continue
		if c.get_global_rect().get_center().x < r.size.x / 2.0:
			left = maxf(left, c.get_global_rect().end.x)
		else:
			right = minf(right, c.get_global_rect().position.x)
	return Rect2(left, dm.top_bar.size.y, right - left, dm.frame.line.global_position.y - dm.top_bar.size.y)
