extends VBoxContainer
# The player's own characters as small portraits, one click (or a key) from each
# other. Shows only with two or more. It knows nothing about switching: main.gd
# gives it the list (message "party" of the rules bot), what each one looks like,
# and what to do with a click, so another HUD can take its place.
# entry: {actorId, tokenId, userId, name, type, dead, here, current, by, follow: goes along with us}
# A right click tells one what to do: follow, stay, go, or belong to another player.

const InputActions := preload("res://input_actions.gd")
const Avatar := preload("res://avatar.gd")
const SIZE := 60

var pick: Callable            # set by main: play this entry
var order: Callable           # set by main: ("follow" | "stay" | "go" | "give", entry, player's user id)
var players: Callable         # set by main: () -> the other players here [{id, name}]
var body_of: Callable         # set by main: entry -> its Avatar in the scene, or null
var look_of: Callable         # set by main: entry -> its look ({} = the one from its name)

var entries: Array = []
var waiting := false          # asked for another character; no walking until it is there
var turn_key := ""            # whose turn it is ("p:<user id>" or "e:<token id>"), "" = nobody's
var row: HFlowContainer
var tiles: Array = []         # per entry: {button, name, port, avatar, camera, shown}
var _wait := 0.0
var _menu := PopupMenu.new()
var _of := {}                 # whose menu is open


func _ready() -> void:
	row = HFlowContainer.new()
	add_child(row)
	add_child(_menu)
	_menu.index_pressed.connect(func(i: int):
		var a: Array = _menu.get_item_metadata(i)
		order.call(a[0], _of, a[1]))
	InputActions.on_changed(_tips)


static func key_of(e: Dictionary) -> String:
	return "e:" + str(e.get("tokenId", "")) if str(e.get("tokenId", "")) != "" else "p:" + str(e.get("userId", ""))


# The entry this turn-state or attack side ({userId} or {id}) means, or {}.
func find(side: Dictionary) -> Dictionary:
	for e in entries:
		if str(e.get("tokenId", "")) != "":
			if str(e["tokenId"]) == str(side.get("id", "")):
				return e
		elif str(e.get("userId", "")) != "" and str(e["userId"]) == str(side.get("userId", "")):
			return e
	return {}


func show_list(list: Array) -> void:
	entries = list.filter(func(e): return e is Dictionary)
	for t in tiles:
		t["button"].queue_free()
	tiles.clear()
	for e in entries:
		_add_tile(e)
	_tips()
	_mark()
	_wait = 0.0


func set_turn(side: Dictionary) -> void:
	var e := find(side)
	turn_key = "" if e.is_empty() else key_of(e)
	_mark()


# The character a key press goes to: the one whose turn it is, else the next one
# (dir -1: the one before) that stands in the scene and nobody else is in.
func next(dir: int) -> Dictionary:
	var at := 0
	for i in entries.size():
		if bool(entries[i].get("current", false)):
			at = i
		elif turn_key != "" and key_of(entries[i]) == turn_key:
			return entries[i]
	for i in range(1, entries.size()):
		var e: Dictionary = entries[posmod(at + dir * i, entries.size())]
		if bool(e.get("here", false)) and str(e.get("by", "")) == "":
			return e
	return {}


func _add_tile(e: Dictionary) -> void:
	var b := Button.new()
	b.custom_minimum_size = Vector2(SIZE + 8, SIZE + 24)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(func(): pick.call(e))
	b.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			b.accept_event()
			open_menu(e, b))
	row.add_child(b)
	var port := SubViewport.new()
	port.size = Vector2i(SIZE, SIZE)
	port.own_world_3d = true
	port.transparent_bg = true
	port.render_target_update_mode = SubViewport.UPDATE_DISABLED
	b.add_child(port)
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.6
	var cam := Camera3D.new()
	cam.environment = env
	cam.fov = 40.0
	port.add_child(cam)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.6, PI - 0.5, 0)
	port.add_child(sun)
	var pic := TextureRect.new()
	pic.texture = port.get_texture()
	pic.position = Vector2(4, 4)
	pic.size = Vector2(SIZE, SIZE)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pic.modulate = Color(0.45, 0.45, 0.45) if bool(e.get("dead", false)) or not bool(e.get("here", false)) else Color.WHITE
	b.add_child(pic)
	var l := Label.new()
	l.text = str(e.get("name", "?"))
	l.add_theme_font_size_override("font_size", 12)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.position = Vector2(2, SIZE + 4)
	l.size = Vector2(SIZE + 4, 18)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(l)
	tiles.append({"button": b, "name": l, "port": port, "avatar": null, "camera": cam, "shown": ""})


func anyone_follows() -> bool:
	return entries.any(func(e): return bool(e.get("follow", false)) and not bool(e.get("current", false)))


func open_menu(e: Dictionary, at: Control) -> void:
	_menu.clear()
	_of = e
	var mine := str(e.get("by", "")) == "" and bool(e.get("here", false)) and not bool(e.get("dead", false)) and not bool(e.get("current", false))
	if mine:
		var now := bool(e.get("follow", false))
		_item("Stay here" if now else "Follow me", "stay" if now else "follow")
		_item("Go to where I look", "go")
		for p in players.call() if str(e.get("tokenId", "")) != "" else []:
			_item("Give to " + str(p["name"]), "give", str(p["id"]))
	if _menu.item_count == 0:
		return
	_menu.reset_size()
	_menu.popup(Rect2i(Vector2i(at.get_screen_position() + Vector2(0, at.size.y)), Vector2i.ZERO))


func _item(text: String, what: String, to := "") -> void:
	_menu.add_item(text)
	_menu.set_item_metadata(-1, [what, to])


func _tips() -> void:
	for i in tiles.size():
		var e: Dictionary = entries[i]
		var t := str(e.get("name", "?"))
		if bool(e.get("dead", false)):
			t += " (dead)"
		if bool(e.get("current", false)):
			t += "\nYou are playing this character."
		elif str(e.get("by", "")) != "":
			t += "\n%s's player is in this character right now." % e["by"]
		elif not bool(e.get("here", false)):
			t += "\nNot in the scene. Click to bring this character in, beside you, and play it."
		else:
			t += ("\nFollows you." if bool(e.get("follow", false)) else "\nStays where it is.") + "\nClick to play this character, right click to tell it what to do."
		tiles[i]["button"].tooltip_text = t + "\n" + InputActions.fmt("{next_character}: next character   {previous_character}: previous\n{followers}: all stay here or follow you   {followers_go}: all go to where you look")


# Yellow frame: the one we play. Green name: the one whose turn it is.
func _mark() -> void:
	for i in tiles.size():
		var frame := StyleBoxFlat.new()
		frame.bg_color = Color(0.16, 0.16, 0.19)
		frame.set_corner_radius_all(4)
		if bool(entries[i].get("current", false)):
			frame.border_color = Color(0.95, 0.8, 0.2)
			frame.set_border_width_all(2)
		for state in ["normal", "hover", "pressed"]:
			tiles[i]["button"].add_theme_stylebox_override(state, frame)
		tiles[i]["name"].add_theme_color_override("font_color", Color(0.4, 1, 0.4) if turn_key != "" and key_of(entries[i]) == turn_key else Color.WHITE)


# Once a second: a new look, or a body whose files have arrived, gets a new picture.
func _process(delta: float) -> void:
	_wait -= delta
	if _wait > 0.0 or not is_visible_in_tree():
		return
	_wait = 1.0
	for i in tiles.size():
		_draw_portrait(tiles[i], entries[i])


func _draw_portrait(t: Dictionary, e: Dictionary) -> void:
	var body = body_of.call(e)
	var look = null
	var path := ""
	if str(e.get("tokenId", "")) == "":
		look = look_of.call(e)
	elif body != null and body.last_look is Dictionary:
		look = body.last_look
	elif body != null and body.model != null:
		path = body.get_meta("model_path", "")
	else:
		return
	if look is Dictionary and look.is_empty():
		look = Avatar.default_look(str(e.get("name", "")))
	var key := path if look == null else str(hash(look))
	if body != null and key != "":
		key += str(body.stand)
	if key == "":
		return
	if t["avatar"] == null or t["shown"] != key:
		if t["avatar"] != null:
			t["avatar"].queue_free()
		var a := Avatar.new()
		a.stand = body.stand if body != null else {}
		t["port"].add_child(a)
		if look == null:
			a.use_fixed_model(path)
		else:
			a.apply_look(look)
		t["avatar"] = a
		t["shown"] = key
	var eyes: float = t["avatar"].eye_height()
	# The avatar faces -Z; head and shoulders fill the picture.
	# The classic figures have big heads, the realistic bodies and imported models small ones.
	var realistic: bool = look is Dictionary and (look.has("base") or look.has("model"))
	if t["avatar"].is_object():
		var box: AABB = t["avatar"].body_box()
		var mid := box.get_center()
		var far := maxf(box.size.y, maxf(box.size.x, box.size.z)) * 0.6 / tan(deg_to_rad(t["camera"].fov / 2.0)) + box.size.z / 2.0
		t["camera"].look_at_from_position(mid + Vector3(0.35, 0.25, -0.9).normalized() * far, mid)
		t["port"].render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	if t["avatar"].model is Avatar.Flat:
		# The whole picture.
		var tall: float = Avatar.Flat.TOP * t["avatar"].model.scale.y
		var most: float = maxf(tall, tall * t["avatar"].model.aspect)
		var mid := Vector3(0, tall / 2.0, 0)
		t["camera"].look_at_from_position(mid + Vector3(0, 0, -most * 0.55 / tan(deg_to_rad(t["camera"].fov / 2.0))), mid)
		t["port"].render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	var at := Vector3(0, eyes * (0.97 if realistic else 0.94), 0)
	t["camera"].look_at_from_position(at + Vector3(0.1, 0.04, -0.45 if realistic else -1.1) * eyes, at)
	t["port"].render_target_update_mode = SubViewport.UPDATE_ONCE
