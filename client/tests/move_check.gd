extends Node
# Checks that the GM can move players' characters, and that the player's screen goes along.
# Run it with: node tools/check_moves.js (that also puts the rules bot's part in between).
# --part=gm: drags and right clicks as with a real mouse, writes what the GM's game sends.
# --part=player: plays back what the bot made of a walk and a jump, on that player's screen;
#   then looks around while the character is down with a roll waiting.

const ROOM := {"p": [[-9, -7], [9, -7], [9, 7], [-9, 7]], "h": 2.5}
const SCENE := {"format": 1, "rooms": [ROOM, {"p": [[4, -6], [8, -6], [8, -2], [4, -2]], "h": 2.5, "y": 3.0}],
	"lines": [{"a": [0, -7], "b": [0, 7], "h": 2.5}], "doors": [[0, 0, 1, 0, "gate", 0]]}

var m
var dm
var sent: Array = []
var bad := 0
var part := ""
var file := ""


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--part="):
			part = a.trim_prefix("--part=")
		if a.begins_with("--file="):
			file = a.trim_prefix("--file=")
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1920, 1080)
	await _wait(20)
	dm = m.dm
	if part == "gm":
		await _gm()
	else:
		await _player()
	print("MOVE CHECK (%s): %d problems" % [part, bad])
	get_tree().quit(1 if bad else 0)


func _check(ok: bool, text: String) -> void:
	print(("ok       " if ok else "PROBLEM  ") + text)
	if not ok:
		bad += 1


func _wait(n := 6) -> void:
	for i in n:
		await get_tree().process_frame


func _msg(d: Dictionary) -> void:
	d["to"] = "all"
	d["from"] = "bot"
	m._on_module_message(d)


# ---------------- The GM's screen ----------------

func _people(p1: Vector3) -> Dictionary:
	return {"type": "positions", "scene": "hall", "playersScene": "hall", "players": [
		{"userId": "p1", "name": "Mike", "x": p1.x, "y": p1.y, "z": p1.z, "rot": 0.0},
		{"userId": "p2", "name": "Ann", "x": -4.3, "y": 0.0, "z": 2.4, "rot": 0.0, "away": true}], "enemies": [
		{"id": "a", "name": "Skeleton", "type": "skeleton-minion", "x": -2.0, "z": 2.0, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false}]}


func _at(p: Vector3) -> Vector2:
	return dm.camera.unproject_position(p)


func _mouse(at: Vector2, button := MOUSE_BUTTON_LEFT, down = null, shift := false) -> void:
	var e: InputEventMouse
	if down == null:
		e = InputEventMouseMotion.new()
		e.button_mask = MOUSE_BUTTON_MASK_LEFT
	else:
		e = InputEventMouseButton.new()
		e.button_index = button
		e.pressed = down
		if shift:
			(Input.action_press if down else Input.action_release).call("select_add")
	e.position = at
	e.global_position = at
	if e is InputEventMouseButton:
		Input.parse_input_event(e)  # (is the button held?)
		Input.flush_buffered_events()
	else:
		get_viewport().push_input(e, true)


func _click(at: Vector2, button := MOUSE_BUTTON_LEFT, shift := false) -> void:
	_mouse(at, button, true, shift)
	await _wait(2)
	_mouse(at, button, false, shift)
	await _wait(2)


func _drag(a: Vector2, b: Vector2) -> void:
	_mouse(a, MOUSE_BUTTON_LEFT, true)
	for k in 5:
		await _wait(1)
		_mouse(a.lerp(b, (k + 1) / 5.0))
	_check(b.distance_to(a) < 10 or dm.box_start != null or dm.drag_marks.any(func(x): return x.visible), "  while dragging it shows where they would stand")
	_mouse(b, MOUSE_BUTTON_LEFT, false)
	await _wait(2)
	_check(not dm.drag_marks.any(func(x): return x.visible), "  and no longer after it")


func _of(type: String) -> Array:
	return sent.filter(func(d): return d["type"] == type)


func _gm() -> void:
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": ["attack"], "initiative": "party"})
	await _wait(10)
	await dm.view.load_data(SCENE)
	dm.loaded_scene = "hall"
	dm.shown_scene = "hall"
	dm._mark_saved()
	dm._set_edit_mode(false)
	dm.send = func(d): sent.append(d)
	var p1 := Vector3(-3.6, 0, -2.2)
	_msg(_people(p1))
	dm.focus = Vector3(0, 0, 0)
	dm.zoom = 16.0
	dm._update_camera()
	await _wait(20)
	var up := Vector3(0, 0.5, 0)
	var ann := Vector3(-4.3, 0, 2.4)
	var bones := Vector3(-2, 0, 2)

	await _click(_at(p1 + up))
	_check(dm.picked_players == ["p1"] and dm.selected_player == "p1" and sent.all(func(d): return not d["type"].ends_with("-move")), "a click picks a player and moves nobody")
	_check(dm.rings[0].visible, "... with a ring under them")
	sent.clear()
	await _drag(_at(p1), _at(Vector3(2.4, 0, 1.3)))
	var mv := _of("player-move")
	_check(mv.size() == 1 and mv[0]["userId"] == "p1" and Vector2(mv[0]["x"], mv[0]["z"]).distance_to(Vector2(2.4, 1.3)) < 0.15 and mv[0]["scene"] == "hall", "a drag puts them there, through the wall: %s" % str(mv))
	var out := {"drag": mv[0] if not mv.is_empty() else {}}
	sent.clear()
	await _drag(_at(p1), _at(Vector3(6, 3, -4)))
	mv = _of("player-move")
	_check(mv.size() == 1 and absf(mv[0]["y"] - 3.0) < 0.01, "a drag onto the upper floor puts them on it: %s" % str(mv))

	sent.clear()
	await _click(_at(Vector3(-6, 0, -4)), MOUSE_BUTTON_RIGHT)
	await _wait(60)
	var od := _of("enemy-orders")
	_check(od.size() == 1 and od[0]["orders"].size() == 1 and od[0]["orders"][0].get("userId") == "p1", "a right click on the ground: they walk there")
	sent.clear()
	await _click(_at(Vector3(4, 0, 3)), MOUSE_BUTTON_RIGHT)
	await _wait(60)
	od = _of("enemy-orders")
	_check(od.size() == 1 and od[0]["orders"][0]["path"].size() >= 2, "... also round the wall, through the door: %s" % str(od))
	out["walk"] = od[0] if not od.is_empty() else {}

	await _click(_at(ann + up), MOUSE_BUTTON_LEFT, true)
	_check(dm.picked_players == ["p1", "p2"], "Shift + click adds another player")
	await _click(_at(ann + up), MOUSE_BUTTON_LEFT, true)
	_check(dm.picked_players == ["p1"], "... and takes them out again")
	await _drag(_at(Vector3(-7, 0, -5)), _at(Vector3(-0.5, 0, 5)))
	_check(dm.picked_players.size() == 2 and dm.selection == ["a"], "a box picks players and creatures together")
	_check(dm.panels != null and dm.inspect_type.text == "" and dm.creature_buttons["play"].disabled, "... Play as is off for several")
	sent.clear()
	await _click(_at(Vector3(-6, 0, 0)), MOUSE_BUTTON_RIGHT)
	await _wait(60)
	od = _of("enemy-orders")
	_check(od.size() == 1 and od[0]["orders"].size() == 3 and od[0]["orders"].filter(func(o): return o.has("userId")).size() == 2, "a right click sends all three")
	sent.clear()
	await _drag(_at(ann), _at(ann + Vector3(-2, 0, 2)))
	mv = _of("player-move")
	_check(mv.size() == 2 and _of("enemy-move").size() == 1 and absf(mv.filter(func(d): return d["userId"] == "p1")[0]["x"] - (p1.x - 2)) < 0.15, "a drag of one of them takes all three along")
	_check(_of("enemy-move")[0]["x"] == -4 and _of("enemy-move")[0]["z"] == 4, "... creatures on squares, as before")
	await _click(_at(bones + up))
	_check(dm.selection == ["a"] and dm.picked_players.is_empty(), "a click on one of several picks just that one")
	sent.clear()
	await _click(_at(p1 + up), MOUSE_BUTTON_RIGHT)
	await _wait(60)
	od = _of("enemy-orders")
	_check(od.size() == 1 and od[0]["orders"][0].get("attack") == "p1", "a right click on a player with a creature picked still attacks")
	dm._set_selection([], ["p2"])
	sent.clear()
	await _click(_at(p1 + up), MOUSE_BUTTON_RIGHT)
	await _wait(60)
	od = _of("enemy-orders")
	_check(od.size() == 1 and od[0]["orders"][0].get("userId") == "p2" and not od[0]["orders"][0].has("attack"), "... with only a player picked they walk there")
	# A fight, and it is somebody else's turn.
	_msg({"type": "turn-state", "scene": "hall", "active": true, "turnId": 1, "round": 1, "current": {"kind": "player", "userId": "p1", "name": "Mike"},
		"order": [{"userId": "p1", "name": "Mike"}, {"userId": "p2", "name": "Ann"}, {"id": "a", "name": "Skeleton"}], "allowance": 6})
	sent.clear()
	await _click(_at(Vector3(-6, 0, 0)), MOUSE_BUTTON_RIGHT)
	await _wait(60)
	_check(_of("enemy-orders").size() == 1, "in a fight they walk on anybody's turn")
	await _click(_at(Vector3(-7, 0, 5)))
	_check(dm.picked_players.is_empty() and dm.selected_player == "", "a click on nothing picks nobody")
	# The walk as the GM sees it.
	FileAccess.open(file, FileAccess.WRITE).store_string(JSON.stringify(out))


# ---------------- The player's screen ----------------

func _player() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	m.link.user_id = "p1"
	_msg({"type": "joined", "role": "player", "character": {"name": "Mike", "hp": 5, "maxHp": 5}, "position": {"x": -3.6, "z": -2.2, "y": 0}})
	await m.view.load_data(SCENE)
	m.load_state = ""
	m.load_name = "hall"
	await _wait(30)
	if m._scene_here() != "hall":
		for prop in m.get_property_list():
			if prop["name"] == "scene_name":
				m.set("scene_name", "hall")
	_check(m._scene_here() == "hall", "(the scene is there)")
	_msg(_people(Vector3(-3.6, 0, -2.2)))
	m.token.rotation.y = 1.0
	_msg({"type": "turn-state", "scene": "hall", "active": true, "turnId": 1, "round": 1, "current": {"kind": "player", "userId": "p2", "name": "Ann"},
		"order": [{"userId": "p1", "name": "Mike"}, {"userId": "p2", "name": "Ann"}], "allowance": 6})
	Input.action_press("move_forward")  # they push against it all the way
	var start := Time.get_ticks_msec()
	var list: Array = data["walk"]
	var last: Vector3 = m.token.position
	var worst := 0.0
	var frame := 1.0
	var goal := Vector3.ZERO
	while not list.is_empty() or not m.me_led.is_empty():
		var now := Time.get_ticks_msec()
		while not list.is_empty() and now - start >= float(list[0]["t"]):
			var one: Dictionary = list.pop_front()["msg"]
			if one["type"] == "path":
				goal = Vector3(one["points"][-1][0], 0, one["points"][-1][1])
			_msg(one)
		await get_tree().process_frame  # (comes before the frame's own work: what moved is of the one before)
		now = Time.get_ticks_msec()
		worst = maxf(worst, m.token.position.distance_to(last) / maxf(frame, 0.005))
		last = m.token.position
		frame = get_process_delta_time()
		if now - start > 30000:
			break
	Input.action_release("move_forward")
	_check(m.me_led.is_empty() and Vector2(last.x - goal.x, last.z - goal.z).length() < 0.02, "the player's screen walks along to the end")
	_check(worst < 9.0, "... smoothly (fastest moment: %.1f squares a second)" % worst)
	_check(absf(m.token.rotation.y - 1.0) < 0.001, "... and the view stays theirs")
	_check(last.y < 0.01, "... on the ground")
	await get_tree().create_timer(0.5).timeout
	_check(m.token.position.distance_to(last) < 0.01, "... and nothing pulls them back")
	_msg(data["jump"])
	_check(Vector2(m.token.position.x - data["jump"]["x"], m.token.position.z - data["jump"]["z"]).length() < 0.01, "a drag by the GM puts them there at once")
	await get_tree().create_timer(1.0).timeout
	_check(m.last_sent.distance_to(Vector2(data["jump"]["x"], data["jump"]["z"])) < 0.01, "... and they stay there")
	_msg({"type": "turn-state", "scene": "hall", "active": false})
	var z: float = m.token.position.z
	Input.action_press("move_forward")
	await get_tree().create_timer(0.3).timeout
	Input.action_release("move_forward")
	_check(m.token.position.distance_to(Vector3(data["jump"]["x"], 0, z)) > 0.3, "... and can walk again")

	# Down, with the Broken question open.
	m.look_mode = true
	m.here_ms = -100000
	_msg({"type": "fallen", "as": "", "down": {"state": "out", "title": "Down", "text": "Broken", "after": []}})
	_msg({"type": "prompt", "id": 1, "step": 1, "name": "Mike", "title": "Broken", "text": "Roll", "choices": [{"id": "roll", "label": "Roll d4"}]})
	await _wait(5)
	_check(m.roll_prompt.panel.visible and m.death.stage == "out", "the question is open while they are down")
	if DisplayServer.get_name() == "headless":
		print("(looking around is only checked with a screen: SCREEN=1)")
	for stage in ["out", "dead", "after"] if DisplayServer.get_name() != "headless" else []:
		m.death.stage = stage
		await _wait(3)
		m._update_mouse_capture()
		_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "%s: the mouse looks around" % stage)
		var yaw: float = m.death.yaw
		var e := InputEventMouseMotion.new()
		e.relative = Vector2(80, 10)
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			m._look_input(e)
			_check(absf(m.death.yaw - yaw) > 0.05 and absf(m.camera.rotation.y - m.death.yaw) < 0.01, "%s: ... and the view turns" % stage)
	m.death.stage = "out"
	_key("free_mouse")
	await _wait(3)
	_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Tab frees the mouse for the button")
	_key("free_mouse")
	await _wait(3)
	m.roll_prompt.send = func(d): sent.append(d)
	_key("prompt_1")
	await _wait(3)
	_check(_of("prompt-answer").size() == 1, "R rolls")


func _key(action: String) -> void:
	for e in InputMap.action_get_events(action):
		if e is InputEventKey:
			var k := (e as InputEventKey).duplicate() as InputEventKey
			k.pressed = true
			get_viewport().push_input(k)
			return
