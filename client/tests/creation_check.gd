extends Node
# The game's side of tools/stand_in.js (check_creation.js, check_music.js): runs the whole game, passes its messages to the rules
# bot there and back, and does what it is told: press a button with the mouse, look something up.

class Link extends "res://foundry_link.gd":
	var out: Callable

	func send_module(data: Dictionary) -> void:
		out.call(data)

var m
var tcp := StreamPeerTCP.new()
var text := PackedByteArray()
var args := {}
var mouse_at := Vector2.ZERO


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		args[a.get_slice("=", 0).trim_prefix("--")] = a.substr(a.find("=") + 1)
	m = load("res://main.tscn").instantiate()
	add_child(m)
	if not args.has("real"):  # (then it keeps its real connection)
		var link := Link.new()
		link.out = func(d): _write({"send": d})
		link.user_id = args["user"]
		link.base_url = args["url"]
		m.add_child(link)
		m.link = link
		link.gms = {"bot": true, "gm": true, "p1": false, "p2": false}
		link.module_message.connect(m._on_module_message)
	tcp.connect_to_host("127.0.0.1", int(args["port"]))
	while tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		tcp.poll()
		await get_tree().process_frame
	for i in 20:
		await get_tree().process_frame
	_write({"ready": 1})


func _write(d: Dictionary) -> void:
	tcp.put_data((JSON.stringify(d) + "\n").to_utf8_buffer())


func _process(_delta: float) -> void:
	tcp.poll()
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return
	if tcp.get_available_bytes() > 0:
		text.append_array(tcp.get_data(tcp.get_available_bytes())[1])
	var i := text.find(10)
	while i >= 0:
		var o: Dictionary = JSON.parse_string(text.slice(0, i).get_string_from_utf8())
		text = text.slice(i + 1)
		if o.has("msg"):
			m.link._on_event("module.foundry3d", [o["msg"], o.get("by", "bot")])  # as Foundry's server does
		else:
			_do(o)
		i = text.find(10)


func _do(o: Dictionary) -> void:
	var v = null
	if o.has("see"):
		v = _see(o["see"])
	elif o.has("press"):
		v = await _press(o["press"])
	elif o.has("do"):
		_run("static func run(m):\n\t%s\n" % o["do"])
	elif o.has("mouse"):
		await _mouse(o["mouse"])
	elif o.has("type"):
		for ch in o["type"]:
			for on in [true, false]:
				var e := InputEventKey.new()
				e.unicode = ch.unicode_at(0) if on else 0
				e.keycode = OS.find_keycode_from_string(ch.to_upper())  # (so that hotkeys would hear it too)
				e.physical_keycode = e.keycode
				e.pressed = on
				get_viewport().push_input(e)
		await _wait(2)
	elif o.has("size"):
		get_window().size = Vector2i(o["size"][0], o["size"][1])
		await _wait(12)
	elif o.has("key"):
		for on in [true, false]:
			var e := InputEventKey.new()
			e.keycode = OS.find_keycode_from_string(o["key"])
			e.physical_keycode = e.keycode
			e.shift_pressed = o.get("shift", false)
			e.ctrl_pressed = o.get("ctrl", false)
			e.pressed = on
			get_viewport().push_input(e)
			await _wait(2)
	elif o.has("shot"):
		await _wait(12)
		get_viewport().get_texture().get_image().save_png(o["shot"])
	elif o.has("join"):
		m._on_logged_in(args["user"])
	_write({"id": o["id"], "v": v})


func _wait(n: int) -> void:
	for i in n:
		await get_tree().process_frame


# Any line of GDScript about the game, m.
func _see(code: String):
	var v = _run("static func run(m):\n\t%s%s\n" % ["" if code.contains(".set_") or code.begins_with("m._") or code.contains(".toggle") or code.contains(".select(") or code.contains(".change(") or code.contains(".reset_") else "return ", code])
	return [v.position.x, v.position.y, v.size.x, v.size.y] if v is Rect2 else v


func _run(code: String):
	var s := GDScript.new()
	s.source_code = code
	s.reload()
	return s.run(m)


# Points on the screen: pressed at the first, let go at the last. up = false: it stays down.
func _mouse(o: Dictionary) -> void:
	var points: Array = o["at"]
	for i in points.size():
		var steps := 1 if i == 0 else 6
		var a := Vector2(points[maxi(i - 1, 0)][0], points[maxi(i - 1, 0)][1])
		var b := Vector2(points[i][0], points[i][1])
		for k in range(1, steps + 1):
			_event(a.lerp(b, float(k) / steps), null, i > 0 or o.get("held", false), o)
			await _wait(1)
		if i == 0 and not o.get("held", false):
			_event(b, true, true, o)
			await _wait(2)
	if o.get("up", true):
		await _wait(4)
		_event(Vector2(points[-1][0], points[-1][1]), false, false, o)
	await _wait(3)


func _event(at: Vector2, on, down: bool, o: Dictionary) -> void:
	if DisplayServer.get_name() != "headless":
		get_viewport().warp_mouse(at)  # what is dragged looks there
	var e: InputEventMouse = InputEventMouseMotion.new() if on == null else InputEventMouseButton.new()
	if on != null:
		e.button_index = {"right": MOUSE_BUTTON_RIGHT, "middle": MOUSE_BUTTON_MIDDLE, "wheel": MOUSE_BUTTON_WHEEL_DOWN}.get(o.get("button"), MOUSE_BUTTON_LEFT)
		e.pressed = on
	else:
		e.relative = at - mouse_at
	mouse_at = at
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	e.ctrl_pressed = o.get("ctrl", false)
	e.shift_pressed = o.get("shift", false)
	e.position = at
	e.global_position = at
	if o.get("real", false):  # (the gizmo asks Input whether the button is still down)
		Input.parse_input_event(e)
	else:
		get_viewport().push_input(e, true)


# With the mouse, so it also has to be on the screen with nothing over it.
func _press(label: String) -> String:
	var all: Array = m.find_children("*", "BaseButton", true, false)
	for b in all.filter(func(x): return x.get_viewport() != get_viewport()) + all.filter(func(x): return x.get_viewport() == get_viewport()):  # (a dialog's first)
		if not (b is Button and b.text == label and b.is_visible_in_tree()):
			continue
		if b.disabled:
			return "it is off"
		var s: Node = b.get_parent()
		while s != null:
			if s is ScrollContainer:
				s.ensure_control_visible(b)
				await _wait(3)
			s = s.get_parent()
		var at: Vector2 = b.get_global_transform_with_canvas() * (b.size / 2.0)
		if b.get_viewport() is Window and b.get_viewport() != get_viewport():
			at += Vector2(b.get_viewport().position)
		if not get_viewport().get_visible_rect().has_point(at):
			return "it is off the screen"
		var hit := [false]
		b.pressed.connect(func(): hit[0] = true, CONNECT_ONE_SHOT)
		for on in [null, true, false]:
			var e: InputEventMouse = InputEventMouseMotion.new() if on == null else InputEventMouseButton.new()
			if on != null:
				e.button_index = MOUSE_BUTTON_LEFT
				e.pressed = on
			e.position = at
			e.global_position = at
			get_viewport().push_input(e, true)
			await _wait(2)
		return "" if hit[0] else "the click didn't reach it"
	return "there is no such button"
