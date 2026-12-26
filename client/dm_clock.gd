extends VBoxContainer
# The world clock in the World window: its time, whether and how fast it goes, and the window with
# the curves of day and night. It is one clock for the whole Foundry world (rules-bot/clock.js).

const WorldClock := preload("res://world_clock.gd")
const DayCurve := preload("res://day_curve.gd")
const GameWindow := preload("res://game_window.gd")
const RUNS := ["", "speed", "real"]

var send: Callable                 # set by dm_builder.gd
var clock: WorldClock
var now := LineEdit.new()
var run := OptionButton.new()
var speed := SpinBox.new()
var steps := HFlowContainer.new()
var speed_row := HBoxContainer.new()
var curves_window: AcceptDialog
var _curves := {}                  # "sky" / "light" -> its DayCurve
var _shown := ""


func _ready() -> void:
	var row := _row("World clock")
	now.custom_minimum_size.x = 64
	now.max_length = 8
	now.alignment = HORIZONTAL_ALIGNMENT_CENTER
	now.tooltip_text = "The time of day in the whole Foundry world. Click it, type another time such as 18:30 and press Enter."
	now.text_submitted.connect(func(t: String):
		_set_time(t)
		now.release_focus())
	now.focus_exited.connect(show_time)
	row.add_child(now)
	run.focus_mode = Control.FOCUS_NONE
	run.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	run.clip_text = true
	run.fit_to_longest_item = false
	for t in ["Paused", "Running", "Real time"]:
		run.add_item(t)
	run.tooltip_text = "Paused: the time stands still until you change it.\nRunning: it goes on by itself, at the speed below.\nReal time: it keeps to the time of day on this computer."
	run.item_selected.connect(func(i): send.call({"type": "clock-set", "run": RUNS[i]}))
	row.add_child(run)
	add_child(steps)
	for s in [["- 1 h", -60, "One hour earlier."], ["- 10 min", -10, "Ten minutes earlier."], ["+ 10 min", 10, "Ten minutes later."],
			["+ 1 h", 60, "One hour later. Triggers for a time in between go off."], ["+ 8 h", 480, "Eight hours later, a night's rest. Triggers for a time in between go off."]]:
		var b := _button(steps, s[0], func(): send.call({"type": "clock-set", "add": s[1] * clock.secs}))
		b.tooltip_text = s[2]
	add_child(speed_row)
	_label(speed_row, "Speed (x real time)")
	speed.min_value = 0.01
	speed.max_value = 100.0
	speed.step = 0.01
	speed.custom_arrow_step = 1.0
	speed.allow_greater = true
	speed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speed.tooltip_text = "How fast the world's time goes. 1 = like ours, 60 = an hour of the world in a minute, 24 = a day in an hour."
	speed.value_changed.connect(func(v): send.call({"type": "clock-set", "speed": v}))
	speed_row.add_child(speed)
	_button(self, "Day and night curves...", open_curves).tooltip_text = "Opens the two curves that say how the sky and the light change in the course of a day, in all scenes that follow the world clock."
	sync()


func _row(text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	add_child(row)
	_label(row, text)
	return row


func _label(to: Node, text: String) -> void:
	var l := Label.new()
	l.text = text
	to.add_child(l)


func _button(to: Node, text: String, what: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(what)
	to.add_child(b)
	return b


func _set_time(t: String) -> void:
	var p := t.strip_edges().replace(".", ":").split(":")
	if p.is_empty() or not p[0].is_valid_int() or (p.size() > 1 and not p[1].is_valid_int()):
		return  # (the field shows the time again)
	var h := int(p[0])
	var m := int(p[1]) if p.size() > 1 else 0
	if h >= 0 and h < clock.hours and m >= 0 and m < clock.mins:
		send.call({"type": "clock-set", "sec": (h * clock.mins + m) * clock.secs})


# Shows what the bot says.
func sync() -> void:
	run.select(maxi(RUNS.find(clock.run), 0))
	if clock.run != "real" and not speed.get_line_edit().has_focus():
		speed.set_value_no_signal(clock.speed)
	speed_row.visible = clock.run == "speed"
	steps.visible = clock.run != "real"
	now.editable = clock.run != "real"
	show_time()
	for k in _curves:
		if _curves[k]._held < 0:
			_curves[k].points = clock.curves[k].duplicate(true)
			_curves[k].queue_redraw()


func show_time() -> void:
	_shown = clock.text() if clock.known else "--:--"
	now.text = _shown


func _process(_d: float) -> void:
	if is_visible_in_tree() and clock.known and not now.has_focus() and clock.text() != _shown:
		show_time()


# ---------------- The curves ----------------

func open_curves() -> void:
	if curves_window == null:
		_build_curves()
	sync()
	GameWindow.popup_kept(curves_window, "gm.day_curves", Vector2i(500, 480))


func _build_curves() -> void:
	curves_window = AcceptDialog.new()
	curves_window.title = "Day and night"
	curves_window.ok_button_text = "Close"
	curves_window.exclusive = false
	add_child(curves_window)
	var box := VBoxContainer.new()
	curves_window.add_child(box)
	var help := Label.new()
	help.text = "Drag a point to move it, click beside the line to add one, right click a point to remove it. The blue line is the time now. Changes count at once, in every scene that follows the world clock."
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	help.custom_minimum_size.x = 200
	box.add_child(help)
	for c in [["sky", "Sky", ["night", "dusk", "day"], "Which sky shows. Day = the scene's own sky; in between it fades over the sky at dusk to the one at night."],
			["light", "Light", ["0 %", "50 %", "100 %"], "How bright it is outside and in. 100 % = as the scene's own sky makes it by day, 0 % = black but for lamps."]]:
		var row := HBoxContainer.new()
		box.add_child(row)
		_label(row, c[1])
		var gap := Control.new()
		gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(gap)
		_button(row, "Usual " + c[1].to_lower(), func(): send.call({"type": "clock-set", c[0]: null})).tooltip_text = "Puts back the curve that came with the game."
		var e := DayCurve.new()
		e.clock = clock
		e.marks = c[2]
		e.tooltip_text = c[3]
		e.changed.connect(func(done: bool):
			clock.curves[c[0]] = e.points.duplicate(true)  # to be seen while dragging
			if done:
				send.call({"type": "clock-set", c[0]: e.points}))
		box.add_child(e)
		_curves[c[0]] = e
