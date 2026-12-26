extends Node3D
# What a player sees while their character is down: the character falls over, the view
# rises above the body, and the grim reaper stands somewhere near and watches. It never
# moves while it is on screen; once out of view it stands somewhere else. When the
# character dies, it comes for the player the next time they look at it (at once, when
# there was no unconscious stage); then the screen goes black: YOU DIED, and what follows.
#
# Who is down, how, and the words come from the game system's rules (message "fallen" from
# the rules bot, rules-bot/systems/README.md "Down and dead"). Nobody else sees any of this:
# on other screens the body just lies there. main.gd calls update() instead of walking.

const Avatar := preload("res://avatar.gd")
const Reaper := preload("res://reaper_model.gd")

const RISE_TIME := 8.0      # seconds until the view is all the way up
const RISE := 3.4           # how far above the ground that is, in squares (lower under a ceiling)
const BACK := 0.7           # and how far behind the body
const DOWN_PITCH := -1.25   # it ends up looking down at the body, unless the player looks around
const APPEARS := 2.5        # seconds before the reaper is there
const MOVES_AFTER := 0.4    # seconds out of view before it stands somewhere else
const AT_ONCE := 4.0        # killed outright: seconds until it comes
const STARED_AT := 5.0      # they never took their eyes off it: it comes anyway
const NEVER_SEEN := 25.0    # nor did they ever look at it
const TURN := 0.45          # the view turns to it before it comes, seconds
const RUSH := 0.75          # seconds until it is there
const TITLE_AT := 0.7       # after the screen went black
const NEXT_AT := 3.4        # what follows

var main                    # main.gd
var stage := ""             # "" = up, "out", "dead" (it hunts), "rush", "black", "after" (dead, staying with the body)
var down := {}              # the latest "fallen": {state, title, text, after, seen}
var t := 0.0                # seconds in this stage
var up_for := 0.0           # seconds since the view began to rise
var at_once := false        # no unconscious stage
var body: Avatar
var body_fell := false      # it was seen falling (else it already lies there)
var eye := 0.85             # where the view started, above the ground
var top := RISE
var back := Vector3.ZERO
var yaw := 0.0
var pitch := 0.0
var pitch_from := 0.0
var looked := false         # the player moved the view themselves: it no longer tilts by itself
var at := Vector3.INF       # where the body lies
var reaper: Node3D
var placed := false
var away := 0.0             # seconds it has been out of view
var was_seen := false       # since it stands where it stands
var let_go := false         # dead: they looked elsewhere since
var tries := 0.0
var rush_from := Vector3.ZERO
var turn_from := Quaternion.IDENTITY

var layer: CanvasLayer
var black: ColorRect
var sign_box: PanelContainer
var sign_text: Label
var choices: VBoxContainer
var strip: VBoxContainer
var strip_text: Label
var strip_row: HBoxContainer
var veil := 0.0             # black that fades away (back on their feet)
var choices_for := ""


func _ready() -> void:
	layer = CanvasLayer.new()
	layer.layer = 8  # over the game's own panels, under the rolls somebody is asked for (9) and the windows
	add_child(layer)
	black = ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(black)
	sign_box = PanelContainer.new()
	var paint := StyleBoxFlat.new()
	paint.bg_color = Color(0.96, 0.87, 0.08)
	paint.skew = Vector2(0.18, 0.0)
	paint.content_margin_left = 60
	paint.content_margin_right = 60
	paint.content_margin_top = 4
	paint.content_margin_bottom = 4
	sign_box.add_theme_stylebox_override("panel", paint)
	sign_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	black.add_child(sign_box)
	sign_text = Label.new()
	sign_text.add_theme_color_override("font_color", Color.BLACK)
	sign_text.add_theme_color_override("font_outline_color", Color.BLACK)
	sign_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sign_box.add_child(sign_text)
	choices = VBoxContainer.new()
	choices.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	choices.grow_horizontal = Control.GROW_DIRECTION_BOTH
	choices.grow_vertical = Control.GROW_DIRECTION_BOTH
	choices.add_theme_constant_override("separation", 8)
	black.add_child(choices)
	strip = VBoxContainer.new()
	strip.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	strip.offset_top = -100  # above the hotbar
	strip.offset_bottom = -100
	strip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	strip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(strip)
	strip_text = Label.new()
	strip_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	strip_text.add_theme_font_size_override("font_size", 18)
	strip_text.add_theme_color_override("font_outline_color", Color.BLACK)
	strip_text.add_theme_constant_override("outline_size", 6)
	strip.add_child(strip_text)
	strip_row = HBoxContainer.new()
	strip_row.alignment = BoxContainer.ALIGNMENT_CENTER
	strip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(strip_row)
	_show_ui()


func active() -> bool:
	return stage != ""


# The buttons on the black screen need the mouse.
func wants_mouse() -> bool:
	return stage == "black" and choices.visible


# The rules bot: how it stands with the character we are in (null = up). fresh: it happens
# now, not some time before we joined or went into this character.
func set_down(d, fresh: bool) -> void:
	if not d is Dictionary or not str(d.get("state", "")) in ["out", "dead"]:
		if active():
			veil = 1.0
			reset()
		return
	var was := str(down.get("state", ""))
	down = d
	var dead := str(d["state"]) == "dead"
	if not active():
		_begin(fresh)
		if not dead:
			stage = "out"
		elif bool(d.get("seen", false)):
			_go_black()
		else:
			stage = "dead"
			at_once = true
	elif dead and was == "out":
		stage = "dead"
		t = 0.0
		at_once = false
		let_go = false
	elif not dead and was == "dead":
		# Not dead after all, but still down.
		stage = "out"
		t = 0.0
	_show_ui()


func _begin(fresh: bool) -> void:
	t = 0.0
	up_for = 0.0
	var cam: Camera3D = main.camera
	var token: Node3D = main.token
	eye = clampf(cam.position.y - token.position.y, 0.3, 3.0)
	yaw = token.rotation.y
	pitch = main.look_pitch
	pitch_from = pitch
	looked = false
	at = Vector3.INF
	placed = false
	was_seen = false
	body_fell = fresh
	veil = 0.0


# Up again, or into another character: everything as it was.
func reset() -> void:
	stage = ""
	down = {}
	if body != null:
		body.queue_free()
		body = null
	if reaper != null:
		reaper.queue_free()
		reaper = null
	placed = false
	_show_ui()


func look(turn: float, tilt: float) -> void:
	if stage == "rush" or stage == "black":
		return
	looked = true
	yaw = wrapf(yaw + turn, -PI, PI)
	pitch = clampf(pitch + tilt, -PI / 2.0 + 0.02, 1.4)


# The camera, from main.gd _update_camera (also between frames, when the mouse moves).
func place_camera(camera: Camera3D) -> void:
	if stage == "rush":
		return  # _rush aims it
	var k := smoothstep(0.0, 1.0, up_for / RISE_TIME)
	if not looked:
		pitch = lerpf(pitch_from, DOWN_PITCH, k)
	camera.position = main.token.position + Vector3(0, lerpf(eye, top, k), 0) + back * k
	camera.rotation = Vector3(pitch, yaw, 0)


# Every frame while down, instead of walking.
func update(delta: float) -> void:
	if main.view.scene_loading or main.load_state != "":
		return
	t += delta
	up_for += delta
	_lay_body(delta)
	main._update_camera()
	match stage:
		"out", "dead":
			_watch(delta)
			if stage == "dead":
				_hunt()
		"rush":
			_rush()
		"black":
			_black()


func _process(delta: float) -> void:
	veil = maxf(veil - delta / 0.8, 0.0)
	var dressing: bool = main.look_editor.is_open()
	black.visible = not dressing and (stage == "black" or veil > 0.0)
	black.color.a = 1.0 if stage == "black" else veil
	strip.offset_bottom = -126.0 * main.hud.unit()  # above the health piece
	strip.offset_top = strip.offset_bottom
	strip.visible = not dressing and stage in ["out", "dead", "after"] and up_for > 1.5 and not main.roll_prompt.panel.visible
	if stage in ["black", "after"]:
		_fill_choices()


# ---------------- The body ----------------

func _lay_body(delta: float) -> void:
	var here: Vector3 = main.token.position
	if body == null:
		body = Avatar.new()
		if not main.dress_like_me(body):
			body.free()
			body = null  # the character we play isn't in the scene yet
			return
		add_child(body)
		body.set_dead(true, not body_fell)
		body.rotation.y = main.token.rotation.y
	if at.distance_to(here) > 0.01:
		if at.distance_to(here) > 3.0:
			placed = false  # it was moved: the reaper comes along
		at = here
		body.position = here
		top = _headroom(here)
		var b := Vector3(0, 0, 1).rotated(Vector3.UP, main.token.rotation.y)
		back = Vector3.ZERO if main.view.blocks_line(here, here + b * (BACK + 0.3)) else b * BACK
		_keep_inside(here)
	body.stand_on(main.view.footing)
	body.set_motion(0.0, false, delta)


# How high the view can rise: not through a ceiling, a roof or the next storey's floor.
func _headroom(p: Vector3) -> float:
	var v = main.view
	var q := Vector2(p.x, p.z)
	var low := INF
	for e in v._roof_shapes:
		var y := float(e[1]["y"]) + float(e[1]["h"])
		if y > p.y + 0.5 and v.Rooms.inside([e[0]], q):
			var c: Array = v.ceiling_over(q, float(e[1]["y"]))
			low = minf(low, y - (float(c[1]) if c.size() > 1 else 0.0))
	for list in [v.shapes, v.grounds]:
		for s in list:
			if float(s["y"]) > p.y + 0.5 and v.Rooms.inside([s], q):
				low = minf(low, float(s["y"]))
	if v.WALL_HEIGHT > p.y + 0.5 and v.roofs.has(v.floor_key(roundi(p.x), roundi(p.z))):
		low = minf(low, v.WALL_HEIGHT)
	return clampf(low - 0.3 - p.y, 0.6, RISE)


# The way up ends before the rock of a carved cave and before whatever would stop the camera of the
# character editor (look_camera.gd).
func _keep_inside(p: Vector3) -> void:
	var from := p + Vector3(0, minf(eye, top), 0)
	var way := p + Vector3(0, top, 0) + back - from
	var far := way.length()
	if far < 0.01:
		return
	var free: float = main.look_camera.free_way(from, from + way)
	var rock = main.view.rock
	if rock.ceiling(Vector2(p.x, p.z), p.y) > -INF:
		var d := 0.0
		while d < free and rock.at(from + way * (d / far)) > 0.3:
			d += 0.05
		free = minf(free, d)
	top = from.y - p.y + way.y * free / far
	back *= free / far


# ---------------- The reaper ----------------

func _watch(delta: float) -> void:
	if up_for < APPEARS:
		return
	if reaper == null:
		reaper = Reaper.build()
		if reaper == null:
			return  # its models aren't here: the rest goes on without it
		reaper.visible = false
		add_child(reaper)
		Reaper.pose(reaper, Reaper.STRIKE, Reaper.WATCHING)
	var hidden := placed and _hidden(reaper.position)
	if placed and not hidden and _on_screen(reaper.position):
		away = 0.0
		was_seen = was_seen or _clear(reaper.position)
		return
	away += delta
	tries -= delta
	if placed and not hidden and (not was_seen or away < MOVES_AFTER):
		_face_us()
		return
	if tries <= 0.0:
		tries = 0.1
		_find_spot()


# Somewhere near the body where it can be seen from here, but isn't right now.
func _find_spot() -> bool:
	var v = main.view
	for i in 60:  # the first ones with room for the scythe, the last ones for narrow tunnels
		var q := Vector2.from_angle(randf() * TAU) * randf_range(1.6, 5.5) + Vector2(at.x, at.z)
		var p := Vector3(q.x, v.ground_at(q, at.y), q.y)
		if absf(p.y - at.y) > 1.2 or (placed and p.distance_to(reaper.position) < 1.5):
			continue
		if not v.can_stand(p, 0.35) or (i < 24 and v._wall_gap(p, 0.35) < (1.2 if i < 14 else 0.3)) or _on_screen(p) or not _clear(p):
			continue
		reaper.position = p + Vector3(0, v.footing.foot(q, p.y), 0)
		reaper.visible = true
		placed = true
		was_seen = false
		away = 0.0
		_face_us()
		return true
	return false


func _face_us() -> void:
	var d: Vector3 = main.camera.position - reaper.position
	if Vector2(d.x, d.z).length() > 0.05:
		reaper.rotation.y = atan2(-d.x, -d.z)


# Whether any of it could be in the picture if it stood at p, scythe and all (rather once
# too often than once too seldom). Walls don't count here, see _hidden.
func _on_screen(p: Vector3) -> bool:
	var cam: Camera3D = main.camera
	var d := cam.global_position - p
	var ahead := Vector3(d.x, 0, d.z).normalized()
	var side := ahead.cross(Vector3.UP)
	for plane in cam.get_frustum():
		var out := true
		for y in [-0.2, 2.6]:
			for x in [-1.5, 1.5]:
				for z in [-0.6, 1.0]:
					out = out and plane.is_point_over(p + Vector3(0, y, 0) + side * x + ahead * z)
		if out:
			return false
	return true


# Walls hide all of it.
func _hidden(p: Vector3) -> bool:
	var from: Vector3 = main.camera.position - Vector3(0, main.view.EYE, 0)
	var d := from - p
	var side := Vector3(d.x, 0, d.z).normalized().cross(Vector3.UP)
	for q in [Vector3.ZERO, Vector3(0, 1.6, 0), side * 1.4, side * -1.4, side * 1.4 + Vector3(0, 1.6, 0), side * -1.4 + Vector3(0, 1.6, 0)]:
		if not main.view.blocks_line(from, p + q):
			return false
	return true


# No wall between the view and it.
func _clear(p: Vector3) -> bool:
	return not main.view.blocks_line(main.camera.position - Vector3(0, main.view.EYE, 0), p)


# They look at it: it is well inside the picture.
func _looked_at() -> bool:
	if not placed:
		return false
	var cam: Camera3D = main.camera
	var head := reaper.position + Vector3(0, 1.3, 0)
	if cam.is_position_behind(head) or not _clear(reaper.position):
		return false
	var size := get_viewport().get_visible_rect().size
	var s := cam.unproject_position(head) / size - Vector2(0.5, 0.5)
	return absf(s.x) < 0.33 and absf(s.y) < 0.4


func _hunt() -> void:
	if at_once:
		if up_for > AT_ONCE and (placed or up_for > AT_ONCE + 2.0):
			_begin_rush()
		return
	var seen := _looked_at()
	if not seen:
		let_go = true
	if (seen and (let_go or t > STARED_AT)) or t > NEVER_SEEN:
		_begin_rush()


func _begin_rush() -> void:
	if not placed:
		_go_black()  # nowhere to stand: it takes them unseen
		return
	stage = "rush"
	t = 0.0
	rush_from = reaper.position
	turn_from = main.camera.quaternion
	_show_ui()


func _rush() -> void:
	var cam: Camera3D = main.camera
	var gap := cam.position - rush_from
	var flat := Vector3(gap.x, 0, gap.z).normalized() if Vector2(gap.x, gap.z).length() > 0.05 else Vector3(0, 0, 1).rotated(Vector3.UP, yaw)
	var goal := cam.position - flat * 0.55 - Vector3(0, 1.25, 0)
	var k := clampf((t - TURN) / RUSH, 0.0, 1.0)
	if k > 0.0 and not reaper.has_meta("comes"):
		reaper.set_meta("comes", true)
		Reaper.strike(reaper)
		main.sounds.play("whoosh")
	reaper.position = rush_from.lerp(goal, k * k * k)
	_face_us()
	var head := reaper.position + Vector3(0, 1.45, 0)
	if head.distance_to(cam.position) > 0.1:
		var to := Transform3D.IDENTITY.looking_at(head - cam.position, Vector3.UP).basis.get_rotation_quaternion()
		cam.quaternion = turn_from.slerp(to, smoothstep(0.0, 1.0, minf(t / TURN, 1.0)))
	if k >= 1.0:
		_go_black()


# ---------------- The black screen and what follows ----------------

func _go_black() -> void:
	stage = "black"
	t = 0.0
	if reaper != null:
		reaper.queue_free()
		reaper = null
		placed = false
	yaw = main.token.rotation.y
	if not bool(down.get("seen", false)):
		down["seen"] = true
		main.sounds.play("thud")
		main._send({"type": "death-seen"})
	_show_ui()


func _black() -> void:
	if main.sheet.is_open():
		_stay()  # the sheet lies under the black
		return
	var shown := t >= TITLE_AT
	if shown and not sign_box.visible:
		main.sounds.play("bell")
	sign_box.visible = shown
	var screen := get_viewport().get_visible_rect().size
	sign_text.add_theme_font_size_override("font_size", int(clampf(screen.x / maxf(sign_text.text.length() * 0.85, 4.0), 24.0, screen.y * 0.24)))
	sign_box.reset_size()
	sign_box.pivot_offset = sign_box.size / 2.0
	sign_box.rotation = deg_to_rad(-4.0)
	# It slams in, and later makes room for what follows.
	var k := smoothstep(NEXT_AT - 0.5, NEXT_AT, t)
	sign_box.scale = Vector2.ONE * lerpf(1.0 + 0.5 * pow(1.0 - clampf((t - TITLE_AT) / 0.18, 0.0, 1.0), 2.0), 0.36, k)
	sign_box.position = Vector2(screen.x / 2.0, lerpf(screen.y * 0.45, screen.y * 0.085, k)) - sign_box.size / 2.0
	if t >= NEXT_AT and not choices.visible:
		choices.visible = true
		if str(down.get("after", "")) == "new" and not main.char_creator.is_open():
			main.char_creator.open()


# Dead, but looking on.
func _stay() -> void:
	stage = "after"
	t = 0.0
	up_for = maxf(up_for, RISE_TIME)
	looked = false
	pitch_from = DOWN_PITCH
	main.char_creator.close()
	_show_ui()


func _show_ui() -> void:
	sign_text.text = str(down.get("title", ""))
	strip_text.text = str(down.get("text", ""))
	strip_row.visible = stage == "after"
	if stage != "black":
		choices.visible = false
		sign_box.visible = false
	choices_for = ""


# A new character, or one of ours that is still alive.
func _fill_choices() -> void:
	var others: Array = main.party.entries.filter(func(e): return not bool(e.get("current", false)) and not bool(e.get("dead", false)) and str(e.get("by", "")) == "")
	var key := stage + str(others.map(func(e): return [e.get("name"), e.get("actorId"), e.get("tokenId")]))
	if key == choices_for:
		return
	choices_for = key
	var box: Container = choices if stage == "black" else strip_row
	for c in box.get_children():
		box.remove_child(c)
		c.queue_free()
	if stage == "black":
		var l := Label.new()
		l.text = str(down.get("text", ""))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(l)
	_button(box, "New character", "Makes a new character and plays it.", main.char_creator.open)
	for e in others:
		_button(box, "Play " + str(e.get("name", "?")), "This one is yours too.", main._go_into.bind(e))
	if stage == "black":
		_button(box, "Stay with the body", "Look on from above. You can still make a new character from there.", _stay)


func _button(box: Node, text: String, tip: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	box.add_child(b)
