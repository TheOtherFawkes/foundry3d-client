extends RefCounted
# "New NPC..." (Play mode: Main and the Enemies panel). One dialog, the way VTTs
# and level editors do it (Foundry's Create Actor dialog, TaleSpire's pick-then-
# click placing): name, type, attitude and model, then "Create and place". The
# NPC is made in Foundry (folder "3D NPCs", the game system's own actor type),
# the next map click places it, and the character editor opens on it so the GM
# dresses it right away. Types come from the system (char-options); nothing here
# knows a game system.

const Avatar := preload("res://avatar.gd")

var send: Callable             # set by dm_mode
var scene_state: Callable      # set by dm_mode: () -> {"name", "shown"} of the edited scene
var show_scene: Callable       # set by dm_mode: saves and shows the edited scene
var panel: PanelContainer
var armed: Dictionary = {}     # after Create: {ref, model, name, dress}; the next map click places it

var _name: LineEdit
var _type: OptionButton
var _attitude: OptionButton
var _model: OptionButton
var _dress: CheckBox
var _create: Button
var _status: Label
var _types: Array = []         # [{id, label}]
var _default_type := ""
var _waiting := false


func build(parent: Node) -> void:
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.custom_minimum_size = Vector2(320, 0)
	margin.add_child(box)
	_label(box, "NEW NPC")
	_name = LineEdit.new()
	_name.placeholder_text = "Name (e.g. Bertha the baker)"
	_name.max_length = 60
	_name.text_submitted.connect(func(_t): _on_create())
	box.add_child(_name)
	_type = _option(box)
	_attitude = _option(box)
	_attitude.add_item("Attitude: Friendly")
	_attitude.add_item("Attitude: Neutral")
	_attitude.add_item("Attitude: Enemy")
	_model = _option(box)
	for id in Avatar.MODEL_CHOICES:
		_model.add_item("Model: " + str(Avatar.MODEL_CHOICES[id][0]))
	# Adventurers suit townsfolk better than skeletons: preselect the first one.
	var ids: Array = Avatar.MODEL_CHOICES.keys()
	for i in ids.size():
		if not str(ids[i]).begins_with("skeleton"):
			_model.select(i)
			break
	_dress = CheckBox.new()
	_dress.text = "Open the character editor after placing"
	_dress.button_pressed = true
	_dress.focus_mode = Control.FOCUS_NONE
	box.add_child(_dress)
	_status = _label(box, "")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(320, 0)
	var row := HBoxContainer.new()
	box.add_child(row)
	_create = _button(row, "Create and place", _on_create)
	_button(row, "Cancel", close)
	panel.visible = false


func open() -> void:
	panel.visible = true
	_waiting = false
	_status.text = ""
	if _types.is_empty():
		_status.text = "Asking Foundry for its character types..."
		send.call({"type": "char-options", "npc": true})
	_update_button()
	_name.grab_focus()


func close() -> void:
	panel.visible = false
	_waiting = false
	if _name.has_focus():
		_name.release_focus()


func is_open() -> bool:
	return panel.visible


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"char-options":
			if not bool(msg.get("npc", false)):
				return
			_types = []
			_type.clear()
			_default_type = str(msg.get("defaultType", ""))
			for t in msg.get("types", []):
				if t is Dictionary:
					_types.append(t)
					_type.add_item("Type: " + str(t.get("label", t.get("id", ""))))
					if str(t.get("id", "")) == _default_type:
						_type.select(_types.size() - 1)
			if panel.visible and not _waiting:
				_status.text = ""
				_update_button()
		"npc-created":
			var it = msg.get("item", {})
			if not (it is Dictionary) or not _waiting:
				return
			var ids: Array = Avatar.MODEL_CHOICES.keys()
			armed = {"ref": {"src": "world", "id": str(it.get("id", ""))}, "name": str(it.get("name", "")),
					"model": ids[clampi(_model.selected, 0, ids.size() - 1)], "dress": _dress.button_pressed}
			_name.text = ""
			close()


func on_error(text: String) -> void:
	if _waiting:
		_waiting = false
		_status.text = text


# The map click while armed: the enemy-place message for the new NPC.
func place_message(p: Vector3, rot: float, level: float) -> Dictionary:
	var a := armed
	armed = {}
	return {"type": "enemy-place", "npc": true, "enemies": [{"ref": a["ref"], "model": a["model"],
			"x": roundi(p.x), "z": roundi(p.z), "rot": rot, "y": level}]}


func _update_button() -> void:
	var st: Dictionary = scene_state.call() if scene_state.is_valid() else {}
	if bool(st.get("shown", false)):
		_create.text = "Create and place"
	else:
		_create.text = "Show scene, create and place"
		_status.text = "NPCs live in the scene the players see. Creating one also saves '%s' and shows it to the players." % str(st.get("name", "")) \
				if str(st.get("name", "")) != "" else "Name and save the scene first (top bar): NPCs live in the scene the players see."


func _on_create() -> void:
	if _waiting:
		return
	var n := _name.text.strip_edges()
	if n == "":
		_status.text = "Give the NPC a name."
		return
	if _type.selected < 0 or _type.selected >= _types.size():
		_status.text = "Waiting for Foundry's character types."
		send.call({"type": "char-options", "npc": true})
		return
	var st: Dictionary = scene_state.call() if scene_state.is_valid() else {}
	if not bool(st.get("shown", false)):
		if str(st.get("name", "")) == "":
			_status.text = "Save the scene first (File > Save as...)."
			return
		show_scene.call()  # the bot saves and shows it before it makes the NPC
	_waiting = true
	_status.text = "Making %s in Foundry..." % n
	send.call({"type": "npc-new", "name": n, "actorType": str(_types[_type.selected].get("id", "")),
			"attitude": ["friendly", "neutral", "enemy"][clampi(_attitude.selected, 0, 2)]})


func _option(parent: Node) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	parent.add_child(o)
	return o


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(cb)
	parent.add_child(b)
	return b
