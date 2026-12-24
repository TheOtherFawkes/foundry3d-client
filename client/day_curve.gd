extends Control
# A curve over the 24 hours of a day (world_clock.gd): drag its points, click the line's field to
# add one, right click a point to take it away. (Godot's own curve editor is part of its editor.)

signal changed(done: bool)         # done: the mouse button was let go

const WorldClock := preload("res://world_clock.gd")
const GRAB := 9.0
const PAD := Vector2(42, 8)
const BELOW := 18.0

var points: Array = []             # [[hour, 0-1], ...]
var clock: WorldClock              # for the line that shows the time now
var marks := ["0 %", "100 %"]      # what the bottom and the top mean
var _held := -1
var _over := -1


func _init() -> void:
	custom_minimum_size = Vector2(240, 90)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_exited.connect(func():
		_over = -1
		queue_redraw())


func _area() -> Rect2:
	return Rect2(PAD, size - PAD - Vector2(8, BELOW))


func _place(p: Array) -> Vector2:
	var r := _area()
	return r.position + Vector2(float(p[0]) / 24.0, 1.0 - float(p[1])) * r.size


func _at(pos: Vector2) -> int:
	var best := -1
	var near := GRAB
	for i in points.size():
		var d := _place(points[i]).distance_to(pos)
		if d <= near:
			near = d
			best = i
	return best


func _value(pos: Vector2) -> Array:
	var r := _area()
	var v := (pos - r.position) / r.size
	return [snappedf(clampf(v.x, 0.0, 1.0) * 24.0, 1.0 / 12.0), snappedf(clampf(1.0 - v.y, 0.0, 1.0), 0.01)]


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed:
			_held = _at(e.position)
			if _held < 0 and _area().grow(4).has_point(e.position):
				var p := _value(e.position)
				_held = 0
				while _held < points.size() and points[_held][0] <= p[0]:
					_held += 1
				points.insert(_held, p)
				_move(e.position)
		elif _held >= 0:
			_held = -1
			changed.emit(true)
		accept_event()
	elif e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_RIGHT and e.pressed:
		var i := _at(e.position)
		if i >= 0 and points.size() > 1 and _held < 0:
			points.remove_at(i)
			_over = -1
			queue_redraw()
			changed.emit(true)
		accept_event()
	elif e is InputEventMouseMotion:
		if _held >= 0:
			_move(e.position)
		else:
			_over = _at(e.position)
			queue_redraw()


# The held point goes there, no further than its neighbours.
func _move(pos: Vector2) -> void:
	var p := _value(pos)
	var least: float = points[_held - 1][0] + 0.05 if _held > 0 else 0.0
	var most: float = points[_held + 1][0] - 0.05 if _held < points.size() - 1 else 24.0
	p[0] = clampf(p[0], least, maxf(least, most))
	points[_held] = p
	_over = _held
	queue_redraw()
	changed.emit(false)


func _process(_d: float) -> void:
	if is_visible_in_tree() and clock != null and clock.run != "":
		queue_redraw()


func _draw() -> void:
	var r := _area()
	var font := get_theme_default_font()
	var dim := Color(1, 1, 1, 0.6)
	draw_rect(r, Color(0, 0, 0, 0.35))
	for h in range(0, 25, 3):
		var x := r.position.x + r.size.x * h / 24.0
		draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), Color(1, 1, 1, 0.12))
		draw_string(font, Vector2(x - 20, size.y - 3), "%d" % h, HORIZONTAL_ALIGNMENT_CENTER, 40, 12, dim)
	for i in marks.size():
		var y: float = r.end.y - r.size.y * i / maxf(1.0, marks.size() - 1)
		draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), Color(1, 1, 1, 0.12))
		draw_string(font, Vector2(0, clampf(y + 4, 12, r.end.y)), marks[i], HORIZONTAL_ALIGNMENT_RIGHT, PAD.x - 4, 11, dim)
	if points.is_empty():
		return
	var line := PackedVector2Array()
	for i in int(r.size.x / 2.0) + 1:
		var h := minf(i * 2.0 / r.size.x * 24.0, 24.0)
		line.append(_place([h, WorldClock.sample(points, h)]))
	draw_polyline(line, Color(1.0, 0.8, 0.35), 2.0, true)
	if clock != null and clock.known:
		var x := _place([clock.hour(), 0.0]).x
		draw_line(Vector2(x, r.position.y), Vector2(x, r.end.y), Color(0.5, 0.8, 1.0, 0.8), 1.0)
	for i in points.size():
		draw_circle(_place(points[i]), 6.0 if i == _over else 4.5, Color.WHITE)
	if _over >= 0 and _over < points.size():
		var p: Array = points[_over]
		var m := roundi(p[0] * 60.0)
		var at := _place(p) + Vector2(-60, -10 if p[1] < 0.8 else 22)
		at.x = clampf(at.x, r.position.x, r.end.x - 120)
		draw_string(font, at, "%d:%02d, %d %%" % [m / 60, m % 60, roundi(p[1] * 100.0)], HORIZONTAL_ALIGNMENT_CENTER, 120, 13)
