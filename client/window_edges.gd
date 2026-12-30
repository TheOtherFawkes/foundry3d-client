extends Control
# The edges of a window, to size it with the mouse: a line lights up where one can be
# grabbed, a double click asks for the usual size. A child of the control it belongs to;
# what a drag does is the owner's (ui_panels.gd: the GM's windows; game_window.gd: all others).

signal dragged(rect: Rect2, side: Vector2i)  # what the owner's place and size should be now
signal dropped                 # the drag is over: save it
signal reset                   # double click

const PART := 0.05             # how much of the window's shorter side counts as its edge, beside the window
const OUTSIDE := 6.0           # px beside the window that count at least
const INSIDE := 3.0            # and in it (few: a scroll bar may be there)
const CORNER := 7.0            # px along an edge, from the corner, at least: both edges at once
const LEAST := Vector2(180, 90)
const LIT := Color(0.35, 0.65, 1.0, 0.75)

var of: Control                # whose edges these are
var sides: Array = ["left", "right", "top", "bottom"]
var beyond := OUTSIDE          # px beside it, see beside(); 0 in a popup, which gets no mouse outside itself
var whole: Popup               # that popup: its edges, not those of the control in it
var least := LEAST
var _least_now := LEAST        # what the edge being dragged can't go under
var _over := Vector2i.ZERO     # the edge under the mouse: x -1 left, 1 right; y -1 top, 1 bottom
var _side := Vector2i.ZERO     # the edge being dragged
var _from := Rect2()
var _grab := Vector2.ZERO
var _moved := false


# How many px beside a window of this size count as its edge: the same for every window of the game.
static func beside(of_size: Vector2) -> float:
	return maxf(OUTSIDE, roundf(minf(of_size.x, of_size.y) * PART))


static func add_to(c: Control, which: Array = ["left", "right", "top", "bottom"], outside := OUTSIDE) -> Control:
	var e = load("res://window_edges.gd").new()
	e.of = c
	e.sides = which
	e.beyond = outside
	c.add_child(e, false, Node.INTERNAL_MODE_BACK)
	return e


func _init() -> void:
	top_level = true  # not laid out with the window's contents, and over them
	focus_mode = Control.FOCUS_NONE
	mouse_exited.connect(func():
		_over = Vector2i.ZERO
		queue_redraw())


func _process(_delta: float) -> void:
	if of.is_visible_in_tree():
		if whole == null:
			beyond = beside(of.size)
		var r := of.get_global_rect().grow(beyond) if whole == null else Rect2(Vector2.ZERO, whole.size)
		if r != Rect2(global_position, size):
			position = r.position
			size = r.size


func busy() -> bool:
	return _side != Vector2i.ZERO


# Which edge is at p (in our own coordinates); zero = none.
func _edge_at(p: Vector2) -> Vector2i:
	var w := beyond + INSIDE + (7.0 if beyond == 0.0 else 0.0)  # (a popup's own margin is 10)
	var corner := w + maxf(CORNER, beside(size))
	if not Rect2(Vector2.ZERO, size).has_point(p) or Rect2(Vector2.ZERO, size).grow(-w).has_point(p):
		return Vector2i.ZERO
	var x := -1 if p.x < w else (1 if p.x >= size.x - w else 0)
	var y := -1 if p.y < w else (1 if p.y >= size.y - w else 0)
	if x == 0:
		x = -1 if p.x < corner else (1 if p.x >= size.x - corner else 0)
	if y == 0:
		y = -1 if p.y < corner else (1 if p.y >= size.y - corner else 0)
	if not ("left" if x < 0 else "right") in sides:
		x = 0
	if not ("top" if y < 0 else "bottom") in sides:
		y = 0
	# (where only one of a corner's two edges can be dragged, the other one's line is no edge)
	if (x == 0 or (x < 0 and p.x >= w) or (x > 0 and p.x < size.x - w)) and (y == 0 or (y < 0 and p.y >= w) or (y > 0 and p.y < size.y - w)):
		return Vector2i.ZERO
	return Vector2i(x, y)


# Everything but the edges lets the mouse through; Godot asks this before it takes the cursor.
func _has_point(p: Vector2) -> bool:
	if busy():
		return true
	var at := _edge_at(p)
	if at != Vector2i.ZERO:
		mouse_default_cursor_shape = CURSOR_VSIZE if at.x == 0 else (CURSOR_HSIZE if at.y == 0 else (CURSOR_FDIAGSIZE if at.x == at.y else CURSOR_BDIAGSIZE))
	return at != Vector2i.ZERO


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed and e.double_click:
			_side = Vector2i.ZERO
			reset.emit()
		elif e.pressed:
			_side = _edge_at(e.position)
			_from = of.get_global_rect()
			if whole != null:
				_from = Rect2(whole.position, whole.size)
				least = whole.get_contents_minimum_size()
			_grab = _mouse(e)
			_least_now = least.min(_from.size)  # (one that is smaller already must not jump bigger)
			_moved = false
		elif busy():
			_side = Vector2i.ZERO
			if _moved:
				dropped.emit()
		queue_redraw()
	elif e is InputEventMouseMotion:
		if busy():
			var d := _mouse(e) - _grab
			if d == Vector2.ZERO and not _moved:
				return
			_moved = true
			var r := _from
			if _side.x > 0:
				r.size.x = maxf(r.size.x + d.x, _least_now.x)
			elif _side.x < 0:
				r.size.x = maxf(r.size.x - d.x, _least_now.x)
				r.position.x = _from.end.x - r.size.x
			if _side.y > 0:
				r.size.y = maxf(r.size.y + d.y, _least_now.y)
			elif _side.y < 0:
				r.size.y = maxf(r.size.y - d.y, _least_now.y)
				r.position.y = _from.end.y - r.size.y
			dragged.emit(r, _side)
		elif _edge_at(e.position) != _over:
			_over = _edge_at(e.position)
			queue_redraw()
	accept_event()


# On the screen, also in a popup that moves while its left edge is dragged.
func _mouse(e: InputEventMouse) -> Vector2:
	return e.global_position + (Vector2(whole.position) if whole != null else Vector2.ZERO)


func _draw() -> void:
	var s := _side if busy() else _over
	var r := Rect2(Vector2.ZERO, size).grow(-beyond)
	if s.x != 0:
		draw_rect(Rect2(r.position.x - 1.0 if s.x < 0 else r.end.x - 2.0, r.position.y, 3.0, r.size.y), LIT)
	if s.y != 0:
		draw_rect(Rect2(r.position.x, r.position.y - 1.0 if s.y < 0 else r.end.y - 2.0, r.size.x, 3.0), LIT)
