extends Node
# The hotkey slots. Any button of the sheet and any macro can be dragged onto a
# slot; a click on an empty slot lists everything that fits. Keys 1-0 press the
# first ten, the others get their keys in Settings > Controls. Drag a slot onto
# another to swap them, right-click it to empty it.
#
# There is one list of slots per character, saved on this computer. The HUD
# (hud.gd) says how many are shown and in which bars: show_bars(). A filled slot
# is never left out: the last bar grows when there are more of them.
# Until the player changes something, the slots hold what the game system's
# rules suggest (rules-bot/systems/README.md, "hud", hotkeys).

const InputActions := preload("res://input_actions.gd")
const SLOT := Vector2(80, 54)

var run_action: Callable       # set by main: does an action {kind, ...}
var choices: Callable          # set by main: everything that can go on a slot, [{label, action}]
var save_path := ""            # where this character's slots are kept
var slots: Array = []          # each null or {"action": {...}, "label": "..."}
var own := false               # the player has set them; else they follow the suggestions
var skin                       # hud_skin.gd
var bars: Array = []           # from the HUD: [{box, count, vertical}]
var buttons: Array = []
var pop: PopupMenu
var pop_list: Array = []
var pop_slot := 0


func _ready() -> void:
	pop = PopupMenu.new()
	pop.max_size = Vector2i(420, 460)
	pop.index_pressed.connect(func(i: int): set_slot(pop_slot, pop_list[i].duplicate(true)))
	add_child(pop)
	InputActions.on_changed(refresh)


func start(path: String) -> void:
	save_path = path
	slots.clear()
	own = false
	var f := FileAccess.open(path, FileAccess.READ)
	var saved = JSON.parse_string(f.get_as_text()) if f != null else null
	if saved is Array:
		own = true
		for e in saved:
			slots.append({"action": e["action"], "label": str(e.get("label", ""))} if e is Dictionary and e.get("action") is Dictionary else null)
	refresh()


func suggest(list) -> void:
	if own or not list is Array:
		return
	slots.clear()
	for e in list:
		if e is Dictionary and e.get("action") is Dictionary:
			slots.append({"action": e["action"], "label": str(e.get("label", ""))})
	refresh()


func show_bars(list: Array) -> void:
	bars = list
	refresh()


func _asked() -> int:
	return bars.reduce(func(sum, b): return sum + int(b["count"]), 0)


# How many slots there are: what the bars ask for, and every filled one the player set.
func _total() -> int:
	var n := _asked()
	if own:
		for i in range(n, slots.size()):
			if slots[i] != null:
				n = i + 1
	return n


# A bar got a slot more (+1) or less (-1) at its end: the bars after it keep what they have.
func resize_bar(at: int, by: int) -> void:
	if not own:
		return
	var end := 0
	for i in at + 1:
		end += int(bars[i]["count"])
	if by > 0:
		if end < slots.size():
			slots.insert(end, null)
	elif end <= slots.size() and end > 0:
		slots.remove_at(end - 1)
	_save()


func refresh() -> void:
	if skin == null:
		return
	var total := _total()
	InputActions.ensure_hotbar(total)
	buttons.clear()
	var n := 0
	for i in bars.size():
		var box: GridContainer = bars[i]["box"]
		for c in box.get_children():
			box.remove_child(c)
			c.queue_free()
		var count: int = total - n if i == bars.size() - 1 else int(bars[i]["count"])
		box.columns = 1 if bool(bars[i]["vertical"]) else maxi(count, 1)
		for k in count:
			box.add_child(_make_slot(n))
			n += 1


func _make_slot(i: int) -> Button:
	var e = slots[i] if i < slots.size() else null
	var key := InputActions.key_text(InputActions.hotbar_id(i))
	var b := Button.new()
	b.custom_minimum_size = SLOT
	b.focus_mode = Control.FOCUS_NONE
	skin.style_button(b, "slot" if e != null else "slot_empty")
	b.tooltip_text = "Click to choose what goes here, or drag a button of the character sheet or a macro onto it." if e == null \
			else "%s\nRight click: empty this slot. Drag it onto another slot to swap them.%s" % [e["label"], "" if key != "(none)" else "\nIts key: Settings > Controls."]
	b.pressed.connect(func(): press(i))
	b.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			set_slot(i, null))
	b.set_drag_forwarding(_drag_from.bind(i, b), func(_at: Vector2, d) -> bool: return d is Dictionary and d.has("f3d_action"), _drop_on.bind(i))
	var labels := []
	if e != null:
		var l := Label.new()
		l.text = e["label"]
		l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 5)
		l.offset_top = 13
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.max_lines_visible = 2
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.clip_text = true
		skin.style(l, 12)
		l.add_theme_constant_override("line_spacing", -2)
		b.add_child(l)
		labels.append(l)
	var k := Label.new()
	k.text = "" if key == "(none)" else key
	k.position = Vector2(7, 1)
	skin.style(k, 12, "accent" if e != null else "dim")
	b.add_child(k)
	labels.append(k)
	for l in labels:
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# On the light plate under the mouse the writing turns dark.
	b.mouse_entered.connect(func():
		if skin.skin_name != "":
			for l in labels:
				l.modulate = Color(0, 0, 0)
				l.add_theme_constant_override("outline_size", 0))
	b.mouse_exited.connect(func():
		for l in labels:
			l.modulate = Color.WHITE
			l.add_theme_constant_override("outline_size", 6))
	buttons.append(b)
	return b


func _drag_from(_at: Vector2, i: int, b: Button):
	if i >= slots.size() or slots[i] == null:
		return null
	var p := Label.new()
	p.text = str(slots[i]["label"])
	b.set_drag_preview(p)
	return {"f3d_action": slots[i]["action"], "label": slots[i]["label"], "from_slot": i}


func _drop_on(_at: Vector2, d, i: int) -> void:
	var from := int(d.get("from_slot", -1))
	var entry := {"action": d["f3d_action"], "label": str(d.get("label", ""))}
	if from == i:
		return
	if from >= 0:
		_put(from, slots[i] if i < slots.size() else null)  # swap
	set_slot(i, entry)


func press(i: int) -> void:
	if i < slots.size() and slots[i] != null:
		run_action.call(slots[i]["action"])
	elif i < buttons.size() and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		_choose(i)


func _choose(i: int) -> void:
	pop_slot = i
	pop_list = choices.call()
	pop.clear()
	for c in pop_list:
		if c.has("action"):
			pop.add_item(str(c["label"]))
		else:
			pop.add_separator(str(c["label"]))
	if pop_list.is_empty():
		return
	pop.reset_size()
	var at: Vector2 = (buttons[i] as Button).global_position
	pop.popup(Rect2i(Vector2i(int(at.x), int(at.y) - mini(pop.size.y, 460)), Vector2i.ZERO))


func _put(i: int, entry) -> void:
	while slots.size() <= i:
		slots.append(null)
	slots[i] = entry


func set_slot(i: int, entry) -> void:
	_put(i, entry)
	_save()
	refresh.call_deferred()  # (called from a slot that goes)


func _save() -> void:
	if not own and slots.size() > _asked():
		slots.resize(_asked())  # further suggestions that were never on the screen
	own = true
	if save_path == "":
		return
	DirAccess.make_dir_recursive_absolute(save_path.get_base_dir())
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(slots))


# True if the event was a slot's key.
func handle_event(event: InputEvent) -> bool:
	for exact in [true, false]:  # Shift+1 may be a slot of its own; else it is 1
		for i in _total():
			if event.is_action_pressed(InputActions.hotbar_id(i), false, exact):
				press(i)
				return true
	return false
