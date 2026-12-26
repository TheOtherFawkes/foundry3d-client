extends VBoxContainer
# Selection, Play mode: what the picked creatures do by themselves (stay, wander, patrol a route
# clicked on the map, run away), what they are doing now, and the marks that show it on the map.
# The rules bot keeps it on the creature's token and moves them (rules-bot/behave.js).

const Reach := preload("res://reach.gd")
const Pathfind := preload("res://pathfind.gd")
const MOVES := [["stay", "Stays"], ["follow", "Follows"], ["wander", "Wanders"], ["patrol", "Patrols a route"]]
const START := {"move": "", "whom": "", "radius": 5.0, "points": [], "back": 0, "speed": 1.0, "pause": 3.0, "through": 0, "doors": 1,
	"flee": {"on": 0, "from": "players", "within": 5.0, "speed": 3.5, "seen": 0, "groups": [], "except": 0}}
const NOW := {"follow": "following", "alone": "waiting: whoever it follows isn't here", "cut off": "following, but there is no way to them", "wander": "wandering", "patrol": "on its route", "move": "walking where a script sent it", "flee": "running away",
	"cornered": "it wants to run away, but can't get any farther", "back": "going back to its place", "ready": "at its place, watching for whoever it runs from",
	"held": "stays here, as you moved or stopped it. Go on lets it carry on", "fight": "waits until the fight is over", "stuck": "can't walk: a status effect holds it",
	"played": "waits while somebody plays it", "dead": "dead"}
const GROUPS := [["Only these groups", "groups"], ["All but these groups", "groups but"]]
const ROUTE_COLOR := Color(0.45, 0.8, 1.0)
const FLEE_COLOR := Color(1.0, 0.6, 0.2)

var dm
var known := {}               # creature id -> {own, doing, script}, from the rules bot
var drawing := false          # a route is being clicked on the map
var clicks: Array = []        # its points so far (Vector3)
var starts := {}              # creature id -> where it stood when drawing began (Vector3)
var filling := false          # the controls are being set, not used

var move_pick: OptionButton
var whom_pick: OptionButton   # whom it follows
var spins := {}               # setting -> SpinBox
var rows := {}                # setting -> its row
var draw_button: Button
var route_label: Label
var back_check: CheckBox
var through_check: CheckBox
var doors_check: CheckBox
var flee_check: CheckBox
var flee_box: VBoxContainer
var from_pick: OptionButton
var groups_menu: MenuButton   # which groups it runs from, or doesn't
var seen_check: CheckBox
var state: Label
var stop_button: Button
var go_button: Button

var marks := Node3D.new()     # on the map
var area: MeshInstance3D
var near: MeshInstance3D
var line: MeshInstance3D
var tags := Node3D.new()
var drawn := ""               # which route the line shows
var picked: Array = []        # whom the controls show
var waiting := {}             # changes not sent yet: setting -> value
var timer := Timer.new()


func renamed(was: String, now: String) -> void:
	if str(waiting.get("scene", "")) == was:
		waiting["scene"] = now


func setup(dm_mode) -> void:
	dm = dm_mode
	add_theme_constant_override("separation", 5)
	add_child(HSeparator.new())
	var row := _row(self, "", "By itself")
	move_pick = _pick(row, "What the picked creatures do by themselves, in this scene. It is saved on them, stops in fights and goes on after them.\nThe scripts of triggers can do it too: WANDER, PATROL, FLEE.")
	for m in MOVES:
		move_pick.add_item(m[1])
		move_pick.set_item_metadata(-1, m[0])
	move_pick.item_selected.connect(_on_move)
	row = _row(self, "whom", "Whom")
	whom_pick = _pick(row, "Whom it follows. Its owner = the player it was given to (Give to player), in whichever character they play.\nCreatures that belong to a player follow them by themselves, until told otherwise.")
	whom_pick.get_popup().about_to_popup.connect(func(): _fill_names(whom_pick, [["Its owner", ""]], str(_own().get("whom", ""))))
	whom_pick.item_selected.connect(func(i: int): _change({"whom": whom_pick.get_item_metadata(i)}))
	_spin("radius", "Within", "squares", 0.5, 0.1, "It wanders up to this far from the middle of its area, in a straight line (the blue ring). The middle is where it stood when you chose Wanders; dragging the creature takes the area along.")
	row = HFlowContainer.new()
	add_child(row)
	rows["route"] = row
	draw_button = dm._button(row, "Draw route...", _on_draw)
	draw_button.tooltip_text = "Then click the points on the map, one after the other, on any level. The route starts where the creature stands. Right click takes the last point back, Enter or this button finishes."
	route_label = dm._label(row, "")
	back_check = _check(self, "back", "Back the same way", "On: at the end it turns round and walks the points backwards. Off: from the last point it goes straight to the first.")
	_spin("speed", "Speed", "squares a second", 0.25, 0.01, "How fast it walks. A player walks 4 squares a second.")
	_spin("pause", "Pause", "seconds", 0.5, 0.0, "How long it stands at each place it gets to. Wandering: about that long, now shorter, now longer.")
	through_check = _check(self, "through", "Goes through walls", "It goes straight through everything, like a ghost, instead of looking for a way.")
	doors_check = _check(self, "doors", "Opens doors", "On: it goes through every door that isn't locked. Off: a shut door is a wall to it, whoever sends it; open doors and doorways it still goes through.")
	flee_check = _check(self, "on", "Runs away", "It runs from whoever comes near, to a place it can get to away from them. When they are gone for two seconds it goes on with what it did, or back to its place.")
	flee_box = VBoxContainer.new()
	add_child(flee_box)
	row = _row(flee_box, "", "From")
	from_pick = _pick(row, "Whom it runs from. Anyone = players and all creatures but its own kind. Or only those with one name, only those in some groups, or everyone who isn't in them (groups: the button Groups... below).")
	from_pick.custom_minimum_size.x = 200
	from_pick.get_popup().about_to_popup.connect(func(): _fill_from(_from()))
	from_pick.item_selected.connect(func(i: int):
		var from: String = from_pick.get_item_metadata(i)
		if from.begins_with("groups"):
			_change({"flee": {"from": "groups", "except": 1 if from == GROUPS[1][1] else 0}})
		else:
			_set_flee("from", from))
	row = _row(flee_box, "groups", "Groups")
	groups_menu = MenuButton.new()
	groups_menu.flat = false
	groups_menu.focus_mode = Control.FOCUS_NONE
	groups_menu.tooltip_text = "Tick one or more. Nobody ticked: it runs from nobody.\nPut creatures and characters in groups with the button Groups... below."
	groups_menu.get_popup().hide_on_checkable_item_selection = false
	groups_menu.about_to_popup.connect(_fill_groups)
	groups_menu.get_popup().index_pressed.connect(_on_group)
	row.add_child(groups_menu)
	_spin("flee_within", "Nearer than", "squares", 0.5, 0.1, "It runs as soon as they are this near, in a straight line (the orange ring).", flee_box)
	_spin("flee_speed", "Speed", "squares a second", 0.25, 0.01, "How fast it runs. A player walks 4 squares a second.", flee_box)
	seen_check = _check(flee_box, "seen", "Only from those it can see", "On: whoever is behind a wall or a shut door doesn't scare it.")
	state = dm._label(self, "")
	state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row = HFlowContainer.new()
	add_child(row)
	stop_button = dm._button(row, "Stop here", func(): _go(false))
	stop_button.tooltip_text = "The picked creatures stay where they are now, until you press Go on."
	go_button = dm._button(row, "Go on", func(): _go(true))
	go_button.tooltip_text = "The picked creatures carry on with what they do by themselves."
	timer.one_shot = true
	timer.wait_time = 0.4
	timer.timeout.connect(_send_waiting)
	add_child(timer)

	dm.add_child(marks)
	for m in 2:
		var ring := Reach.make_ring()
		(ring.material_override as StandardMaterial3D).albedo_color = ROUTE_COLOR if m == 0 else FLEE_COLOR
		marks.add_child(ring)
		if m == 0:
			area = ring
		else:
			near = ring
	line = MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	line.material_override = mat
	marks.add_child(line)
	marks.add_child(tags)


# ---------------- Controls ----------------

func _row(box: Node, id: String, text: String) -> HFlowContainer:
	var row := HFlowContainer.new()
	box.add_child(row)
	dm._label(row, text)
	if id != "":
		rows[id] = row
	return row


func _pick(row: Node, tip: String) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size.x = 150
	o.tooltip_text = tip
	row.add_child(o)
	return o


func _spin(id: String, text: String, unit: String, step: float, least: float, tip: String, box: Node = self) -> void:
	var row := _row(box, id, text)
	var s := SpinBox.new()
	s.min_value = least
	s.max_value = 100
	s.allow_greater = true
	s.step = 0.01
	s.custom_arrow_step = step
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	s.value_changed.connect(func(v: float): _change({id: v}, true))
	row.add_child(s)
	dm._label(row, unit)
	spins[id] = s


func _check(box: Node, id: String, text: String, tip: String) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.focus_mode = Control.FOCUS_NONE
	c.tooltip_text = tip
	c.toggled.connect(func(on: bool):
		if id in ["on", "seen"]:
			_set_flee(id, 1 if on else 0)
		else:
			_change({id: 1 if on else 0}))
	box.add_child(c)
	return c


func _ids() -> Array:
	return dm.selection.filter(func(i): return dm.enemies.has(i))


# The settings that show: those of the creature that was picked first.
func _own() -> Dictionary:
	var o = known.get(dm.selected_id, {}).get("own")
	return o if o is Dictionary else START


func _set_flee(key: String, value) -> void:
	_change({"flee": {key: value}})


# later = a number that may still go on changing.
func _change(what: Dictionary, later := false) -> void:
	if filling:
		return
	var change := {}
	for k in what:
		if k.begins_with("flee_"):
			change["flee"] = {k.trim_prefix("flee_"): what[k]}
		else:
			change[k] = what[k]
	waiting["ids"] = _ids()
	waiting["scene"] = dm.loaded_scene
	waiting.get_or_add("change", {}).merge({"flee": waiting.get("change", {}).get("flee", {}).merged(change["flee"], true)} if change.has("flee") else change, true)
	# It shows at once, not only when the bot has answered.
	for id in waiting["ids"]:
		var own: Dictionary = (known.get(id, {}).get("own") if known.get(id, {}).get("own") is Dictionary else START).duplicate(true)
		if change.has("flee"):
			own["flee"].merge(change["flee"], true)
		else:
			own.merge(change, true)
		known.get_or_add(id, {"doing": "", "script": false})["own"] = own
	if later:
		timer.start()
	else:
		_send_waiting()
	refresh()


func _send_waiting() -> void:
	timer.stop()
	if waiting.is_empty():
		return
	var msg := {"type": "behave-set", "ids": waiting["ids"], "change": waiting["change"], "scene": waiting["scene"]}
	if waiting.has("starts"):
		msg["starts"] = waiting["starts"]
	waiting = {}
	if not msg["ids"].is_empty():
		dm.send.call(msg)


func _go(on: bool) -> void:
	_send_waiting()
	stop_drawing()
	dm._send_here({"type": "behave-go", "ids": _ids(), "on": on})


func _on_move(i: int) -> void:
	var move: String = move_pick.get_item_metadata(i)
	if move == "patrol" and (_own()["points"] as Array).is_empty():
		_on_draw()  # it can only walk a route it has
		return
	stop_drawing()
	_change({"move": move})


# What the list "From" says of the first one picked.
func _from() -> String:
	var flee: Dictionary = _own()["flee"]
	return GROUPS[1][1] if flee["from"] == "groups" and flee.get("except", 0) else str(flee["from"])


# The groups it runs from (or doesn't) that still exist.
func _its_groups() -> Array:
	return (_own()["flee"].get("groups", []) as Array).filter(func(g): return dm.group_name(str(g)) != "")


func _fill_groups() -> void:
	var pop := groups_menu.get_popup()
	pop.clear()
	for g in dm.groups:
		pop.add_check_item(str(g[1]))
		pop.set_item_metadata(-1, str(g[0]))
		pop.set_item_checked(-1, _its_groups().has(str(g[0])))
	pop.add_item("New group..." if dm.groups.is_empty() else "Groups...")


func _on_group(i: int) -> void:
	var pop := groups_menu.get_popup()
	var id = pop.get_item_metadata(i)
	if id == null:
		dm.open_groups()
		return
	var list := _its_groups()
	if list.has(id):
		list.erase(id)
	else:
		list.append(id)
	pop.set_item_checked(i, list.has(id))
	_set_flee("groups", list)


# Creatures and characters it can run from: one name, or all with that name and a number.
func _fill_from(want: String) -> void:
	_fill_names(from_pick, [["Players", "players"], ["Anyone", "anyone"]] + GROUPS, want)


func _fill_names(pick: OptionButton, first: Array, want: String) -> void:
	pick.clear()
	for o in first + names():
		pick.add_item(o[0])
		pick.set_item_metadata(-1, o[1])
		if str(o[1]).to_lower() == want.to_lower():
			pick.select(pick.item_count - 1)
	if str(pick.get_selected_metadata()).to_lower() != want.to_lower():
		pick.add_item(want)
		pick.set_item_metadata(-1, want)
		pick.select(pick.item_count - 1)


# [what the list says, the name], also for the lines of scripts.
func names() -> Array:
	var count := {}
	var single: Array = []
	for id in dm.enemies:
		var n := str(dm.enemies[id]["name"])
		if not single.has(n):
			single.append(n)
		var group := _group(n)
		count[group] = int(count.get(group, 0)) + 1
	var out: Array = []
	for g in count:
		if count[g] > 1 and not single.has(g):
			out.append(["All called " + g, g])
	single.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	for n in single:
		out.append([n, n])
	for id in dm.others:
		out.append([str(dm.others[id].get("name", "?")), str(dm.others[id].get("name", "?"))])
	return out


static func _group(n: String) -> String:
	var i := n.rfind(" ")
	return n.left(i) if i > 0 and n.substr(i + 1).is_valid_int() else n


# ---------------- From the rules bot, and on the screen ----------------

func on_message(msg: Dictionary) -> void:
	if bool(msg.get("first", false)):
		known = {}
	for o in msg.get("list", []):
		var id := str(o.get("id", ""))
		var was := str(known.get(id, {}).get("doing", ""))
		var next := {"own": o.get("own"), "doing": str(o.get("doing", "")), "script": bool(o.get("script", false)), "owned": bool(o.get("owned", false))}
		if next["doing"] == "held" and was not in ["", "held"] and dm.enemies.has(id):
			dm._gm_status("%s stays there now. Selection > Go on lets it carry on by itself." % dm.enemies[id]["name"])
		if not waiting.is_empty() and waiting["ids"].has(id) and known.has(id):
			next["own"] = known[id]["own"]  # (not over what was typed just now)
		known[id] = next
	refresh()


# Every time the selection or what is known changes.
func refresh() -> void:
	var ids := _ids()
	visible = not ids.is_empty()
	if not visible:
		return
	var own := _own()
	var flee: Dictionary = own["flee"]
	var move := str(own["move"])
	if move == "":  # nobody said: it follows if it is a player's
		move = "follow" if known.get(dm.selected_id, {}).get("owned", false) else "stay"
	filling = true
	for i in MOVES.size():
		if MOVES[i][0] == ("patrol" if drawing else move):
			move_pick.select(i)
	for id in ["radius", "speed", "pause"]:
		_show_number(id, float(own[id]))
	_show_number("flee_within", float(flee["within"]))
	_show_number("flee_speed", float(flee["speed"]))
	back_check.button_pressed = bool(own["back"])
	through_check.button_pressed = bool(own["through"])
	doors_check.button_pressed = bool(own.get("doors", 1))
	flee_check.button_pressed = bool(flee["on"])
	seen_check.button_pressed = bool(flee["seen"])
	_fill_from(_from())
	filling = false
	_fill_names(whom_pick, [["Its owner", ""]], str(own.get("whom", "")))
	rows["whom"].visible = move == "follow" and not drawing
	rows["radius"].visible = move == "wander" and not drawing
	rows["route"].visible = move == "patrol" or drawing
	back_check.visible = rows["route"].visible
	rows["speed"].visible = move in ["wander", "patrol"] or drawing
	rows["pause"].visible = rows["speed"].visible
	through_check.visible = rows["speed"].visible or move == "follow"
	doors_check.visible = not (through_check.visible and through_check.button_pressed)
	flee_box.visible = bool(flee["on"])
	rows["groups"].visible = flee["from"] == "groups"
	groups_menu.text = ", ".join(PackedStringArray(_its_groups().map(func(g): return dm.group_name(str(g))))) if not _its_groups().is_empty() else "Choose..."
	draw_button.text = "Finish route" if drawing else "Draw route..."
	route_label.text = "%d points" % (clicks.size() + 1 if drawing else (own["points"] as Array).size())
	var k: Dictionary = known.get(dm.selected_id, {})
	var doing := str(k.get("doing", ""))
	state.visible = NOW.has(doing)
	if state.visible:
		var who := "" if ids.size() == 1 or not dm.enemies.has(dm.selected_id) else str(dm.enemies[dm.selected_id]["name"]) + ": "
		state.text = "Now: " + who + NOW[doing] + (" (a script told it to)" if k.get("script", false) and doing not in ["move", "dead"] else "") + "."
	var busy := ids.filter(func(i): return str(known.get(i, {}).get("doing", "")) not in ["", "dead"])
	go_button.visible = busy.any(func(i): return known[i]["doing"] == "held")
	stop_button.visible = busy.any(func(i): return known[i]["doing"] != "held")


func _show_number(id: String, v: float) -> void:
	var s: SpinBox = spins[id]
	if not s.get_line_edit().has_focus() and absf(s.value - v) > 0.0001:
		s.set_value_no_signal(v)


# ---------------- A route, clicked on the map ----------------

func _on_draw() -> void:
	if drawing:
		finish_route()
		return
	if not dm._can_edit_enemies() or _ids().is_empty():
		refresh()
		return
	dm._use_gm_tool("select")
	drawing = true
	clicks = []
	starts = {}
	for id in _ids():
		starts[id] = (dm.enemies[id]["node"] as Node3D).position
	dm._gm_status("Click the points of the route. Right click takes the last one back, Enter finishes, %s cancels." % dm.InputActions.key_text("cancel"))
	refresh()


# Without keeping anything.
func stop_drawing() -> void:
	if drawing:
		drawing = false
		refresh()


func finish_route() -> void:
	drawing = false
	if clicks.is_empty():
		dm._gm_status("No route: no point was clicked.")
		refresh()
		return
	_send_waiting()
	waiting["starts"] = {}
	for id in starts:
		waiting["starts"][id] = _list(starts[id])
	var points := clicks.map(_list)
	dm._gm_status("The route has %d points." % (points.size() + 1))
	_change({"move": "patrol", "points": [_list(starts.get(dm.selected_id, clicks[0]))] + points})


static func _list(p: Vector3) -> Array:
	return [snappedf(p.x, 0.01), snappedf(p.z, 0.01), snappedf(maxf(p.y, 0.0), 0.01)]


# Mouse and keys while a route is drawn. Returns true if used.
func input(event: InputEvent) -> bool:
	if not drawing:
		return false
	if event is InputEventKey and event.pressed and not event.echo:
		if dm.InputActions.is_typing(dm):
			return false
		if event.is_action_pressed("cancel"):
			stop_drawing()
			dm._gm_status("No new route.")
			return true
		if event.keycode in [KEY_ENTER, KEY_KP_ENTER]:
			finish_route()
			return true
		return false
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			var p = dm._floor_point(event.position)
			if p != null:
				clicks.append(p)
				refresh()
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed and not clicks.is_empty():
			clicks.pop_back()
			refresh()
		return true
	return false


# ---------------- The marks on the map ----------------

# Every frame.
func update_marks() -> void:
	var id: String = dm.selected_id
	if picked != [id, dm.selection]:
		_send_waiting()
		picked = [id, dm.selection.duplicate()]
		refresh()
	marks.visible = not dm.edit_mode and dm.enemies.has(id) and dm.selection.has(id)
	if drawing and (not marks.visible or _ids() != starts.keys()):
		stop_drawing()  # others were picked
	if not marks.visible:
		return
	var own := _own()
	var at: Vector3 = (dm.enemies[id]["node"] as Node3D).position
	var c = own.get("centre")
	Reach.size_ring(area, Vector3(c[0], c[2], c[1]) if c is Array else at, float(own["radius"]) if own["move"] == "wander" and not drawing else 0.0)
	Reach.size_ring(near, at, float(own["flee"]["within"]) if own["flee"]["on"] else 0.0)
	var points: Array = []
	if drawing:
		points = [starts[id]] + clicks
	elif own["move"] == "patrol":
		points = (own["points"] as Array).map(func(p): return Vector3(p[0], p[2], p[1]))
	var closed: bool = not own["back"] and not drawing and points.size() > 2
	var key := str(points, closed, own["through"], own.get("doors", 1), dm.loaded_scene)
	if key != drawn:
		drawn = key
		_draw_route(points, closed, bool(own["through"]), key)


# The route as it is walked, round walls and up stairs; red where there is no way.
func _draw_route(points: Array, closed: bool, through: bool, key: String) -> void:
	for t in tags.get_children():
		t.queue_free()
	line.mesh = null
	if points.is_empty():
		return
	for i in points.size():
		var l: Label3D = dm._tag(str(i + 1), points[i] + Vector3(0, 0.35, 0), ROUTE_COLOR)
		l.pixel_size = 0.02
		tags.add_child(l)
	if points.size() < 2:
		return
	var pf := Pathfind.new(dm.view)
	pf.doors = bool(_own().get("doors", 1))
	if not through and not await pf.ready(get_tree(), not pf.doors):
		return
	if key != drawn:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in points.size() if closed else points.size() - 1:
		var from: Vector3 = points[i]
		var to: Vector3 = points[(i + 1) % points.size()]
		var way := {"points": [to], "reached": true} if through else pf.find(from, to)
		var color := ROUTE_COLOR
		var steps: Array = way["points"]
		if not way["reached"]:
			color = Color(1.0, 0.3, 0.2)
			steps = steps + [to]
			if drawing and i == points.size() - 2:
				dm._gm_status("Point %d: %s. It goes as near to it as it can." % [i + 2, pf.why(way).to_lower()])
		for s in steps:
			var side: Vector3 = Vector3(s.z - from.z, 0, from.x - s.x).normalized() * 0.05
			var up := Vector3(0, 0.06, 0)
			for v in [from - side, from + side, s + side, from - side, s + side, s - side]:
				st.set_color(color)
				st.add_vertex(v + up)
			from = s
	line.mesh = st.commit()
