extends RefCounted
# The GM's tools for the ground: the brush that lays and erases it (the Floor tool, and
# Paint on the ground), Fill and boxes, and shaping the terrain. What is laid lies in one
# layer (ground.gd): the last thing laid is what shows. Heights are terrain.gd's.

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const Models := preload("res://models.gd")
const Water := preload("res://water.gd")
# Terrain tools, in the order of the list.
const RAISE := 0
const LEVEL := 1
const EQUALIZE := 2
const LOWER_TO := 3
const RAISE_TO := 4
const WATER := 5

var dm                         # dm_mode.gd
var view
var does_list: OptionButton    # Floor: lay or erase
var shape_list: OptionButton   # the brush: square, round
var snap_check: CheckBox       # whole squares only
var terrain_list: OptionButton
var area_list: OptionButton
var area_row: Control
var radius: SpinBox
var strength: SpinBox
var soft: SpinBox
var depth: SpinBox             # of the water a click fills in
var tint: ColorPickerButton
var _boxed := [false, false, false, true, true, false]  # terrain tool -> its area is a dragged box
# The stroke
var _had: Array = []           # the grounds there were when it began
var _had_soft: Array = []      # ... and where edges were soft
var _area: Array = []          # what it has covered
var _cells := {}               # ... in whole squares
var _last = null               # where the brush was (Vector2)
var _on: Array = []            # upper levels, Paint: the floors there are
# Shaping
var _begun := false
var _height := 0.0             # what the ground is brought to
var _from = null               # where a box began (Vector2)
var _to := Vector2.ZERO
var _held := 0.0               # seconds since the last change
var _rest := 0.0               # until the next one: a very large brush leaves time for the rest


func setup(owner_dm) -> void:
	dm = owner_dm
	view = dm.view


# ---------------- Controls ----------------

func build_floor(part: Node) -> void:
	var b = dm.builder
	does_list = b._options(b._row(part, "Does"), ["Lay ground", "Erase ground"])
	does_list.tooltip_text = "Lay ground: what you lay takes the place of the ground that was there.\nErase ground: takes laid ground away again, whatever laid it; the world's own ground or the room's own floor shows.\nDragging with the right button always erases."
	does_list.item_selected.connect(func(_i): dm._set_tool("floor"))
	dm.floor_mode_list = b._options(b._row(part, "A click"), ["Brush", "Fill a walled area", "Fill a box (drag)"])
	dm.floor_mode_list.tooltip_text = "Brush: drag to lay ground under the brush.\nFill a walled area: click inside walls for all of it.\nFill a box: drag a box. Rooms in it keep their own floors; a box drawn inside one room lies on that room's floor."
	dm.floor_mode_list.item_selected.connect(func(_i): dm._set_tool("floor"))


# The brush's own settings; Brush size follows below them (dm_mode.gd _build_brush_row).
func build_brush(row: Node) -> void:
	dm._label(row, "Brush")
	shape_list = OptionButton.new()
	shape_list.focus_mode = Control.FOCUS_NONE
	shape_list.add_item("Round")
	shape_list.add_item("Square")
	shape_list.tooltip_text = "The shape of the brush on the ground. Round makes paths with smooth edges."
	row.add_child(shape_list)


func build_snap(row: Node) -> void:
	snap_check = CheckBox.new()
	snap_check.text = "Snap to grid"
	snap_check.focus_mode = Control.FOCUS_NONE
	snap_check.tooltip_text = "On: ground goes on whole squares of the grid, like tiles (boxes: half squares).\nOff: it goes exactly where the mouse is, and Brush size can have decimals."
	row.add_child(snap_check)


func build_terrain(part: Node) -> void:
	var b = dm.builder
	terrain_list = b._options(b._row(part, "Does"), ["Raise / lower", "Level", "Equalize", "Lower to level", "Raise to level", "Water"])
	terrain_list.tooltip_text = "Raise / lower: hold left to raise, right to lower.\nLevel: everything gets the height of the spot where you press.\nEqualize: smooths out differences in height.\nLower to level: lowers the area to its lowest point.\nRaise to level: raises the area to its highest point.\nWater: click a hollow to fill it with water, right click takes the water away."
	area_row = b._row(part, "Area")
	area_list = b._options(area_row, ["Brush", "Box (drag)"])
	area_list.tooltip_text = "Brush: what the round brush passes over. Lower to level and Raise to level take the lowest or highest point under the brush where you press.\nBox: drag a box; it changes when you let go."
	area_list.item_selected.connect(func(i):
		_boxed[terrain_list.selected] = i == 1
		dm._set_tool("terrain"))
	terrain_list.item_selected.connect(func(i):
		area_list.select(int(_boxed[i]))
		dm._set_tool("terrain"))
	radius = b._spin(b._row(part, "Radius (m)"), 0.01, 30.0, 0.5, 3.0)
	radius.tooltip_text = "How far the Terrain brush reaches from the mouse, in metres."
	strength = b._spin(b._row(part, "Strength"), 0.01, 5.0, 0.05, 0.5)
	strength.tooltip_text = "How fast the ground changes while you hold the button.\nRaise / lower: metres per second in the brush's middle. Equalize: higher smooths faster."
	soft = b._spin(b._row(part, "Soft edge (m)"), 0.0, 10.0, 0.5, 1.0)
	soft.tooltip_text = "How wide the slope from the changed area to the ground around it is, in metres. 0: a sharp step."
	depth = b._spin(b._row(part, "Water depth (m)"), 0.01, 20.0, 0.1, 0.6)
	depth.tooltip_text = "How deep the water is at the spot you click. It spreads over all ground in that hollow that is lower than its surface.\nEverybody can wade through it, however deep."
	tint = ColorPickerButton.new()
	tint.color = Color(Water.COLOR)
	tint.edit_alpha = false
	tint.focus_mode = Control.FOCUS_NONE
	tint.custom_minimum_size = Vector2(60, 28)
	tint.tooltip_text = "Colour of the water you fill in: green for ponds, brown for swamps, blue for the sea."
	var trow: Node = b._row(part, "Water colour")
	trow.add_child(tint)


# Shows the settings the chosen tool uses (dm_builder.gd _show_parts).
func show_parts(tool: String, scope: int) -> void:
	var brush: bool = (tool == "floor" and dm._floor_mode() == 0) or (tool == "paint" and scope == 0) \
			or (tool == "smooth" and dm.smoother.brushes())
	shape_list.get_parent().visible = brush
	snap_check.get_parent().visible = brush or (tool == "floor" and dm._floor_mode() == 2)
	var t := terrain_list.selected
	area_row.visible = not t in [RAISE, WATER]
	depth.get_parent().visible = t == WATER
	tint.get_parent().visible = t == WATER
	radius.get_parent().visible = not boxed() and t != WATER
	strength.get_parent().visible = t == RAISE or (t == EQUALIZE and not boxed())
	soft.get_parent().visible = not t in [RAISE, WATER] and (t != EQUALIZE or boxed())


func state() -> Array:
	return [shape_list.selected, snap_check.button_pressed, does_list.selected, terrain_list.selected, area_list.selected, radius.value, soft.value]


func erases(right: bool) -> bool:
	return right or does_list.selected == 1


# ---------------- The brush on the ground ----------------

func on_grid() -> bool:
	return snap_check.button_pressed


func _size() -> float:
	return maxf(1.0, roundf(dm.brush_spin.value)) if on_grid() else float(dm.brush_spin.value)


# The ground under the brush at p, as an area (regions.gd).
func spot(p: Vector2) -> Array:
	if on_grid():
		return _of_cells(_squares(p))
	return [Regions.piece(_outline(p))]


func _outline(p: Vector2) -> PackedVector2Array:
	var r := _size() / 2.0
	if shape_list.selected == 1:
		return Rooms.rect(p - Vector2(r, r), p + Vector2(r, r))
	var n := clampi(ceili(sqrt(r) * 24.0), 16, 96)
	var out := PackedVector2Array()
	for i in n:
		out.append(p + Vector2(r, 0).rotated(TAU * i / n))
	return out


# The whole squares the brush covers at p.
func _squares(p: Vector2) -> Dictionary:
	var n := int(_size())
	var out := {}
	var centre: Vector2 = Vector2.ZERO
	var all: Array = dm._brush_cells(Vector2i(roundi(p.x), roundi(p.y)))
	for c: Vector2i in all:
		centre += Vector2(c) / all.size()
	for c: Vector2i in all:
		if shape_list.selected == 1 or Vector2(c).distance_to(centre) <= n / 2.0 - 0.15:
			out[c] = true
	return out


# Squares are centred on whole numbers.
static func _of_cells(cells: Dictionary) -> Array:
	var by := Transform2D(0.0, Vector2(-0.5, -0.5))
	return Areas.trace(cells, 1.0).map(func(s): return Regions.piece(by * (s["outer"] as PackedVector2Array),
			(s["holes"] as Array).map(func(h): return by * (h as PackedVector2Array))))


# A mouse button went down on the map.
func press() -> void:
	_had = view.grounds.duplicate()
	_had_soft = view.soft.duplicate()
	_area = []
	_cells = {}
	_last = null
	_on = []
	_begun = false
	_from = null
	_held = 0.0
	_rest = 0.0


# The brush leaves the ground (it is over a wall or an object): it doesn't draw a line across.
func lift() -> void:
	_last = null


# The brush is at p: lays `spec` (null = erases) from where it was up to there. only_floors:
# on upper levels only where there is a floor (Paint).
func stroke(p: Vector2, spec, y: float, only_floors := false) -> void:
	if _last != null and p.distance_to(_last) < 0.02:
		return
	if _last == null and _area.is_empty() and dm.tool != "smooth":
		dm.smoother.kept(view.floor_spec_at(p, y))  # (just says so)
	var fresh: Array = []
	if on_grid():
		var from: Vector2 = p if _last == null else _last
		var steps := maxi(1, ceili(from.distance_to(p) / 0.5))
		var now := {}
		for i in steps + 1:
			for c in _squares(from.lerp(p, float(i) / steps)):
				if not _cells.has(c):
					now[c] = true
		if not now.is_empty():
			_cells.merge(now)
			fresh = _of_cells(now)
	else:
		var pts := _outline(p)
		if _last != null:
			pts.append_array(_outline(_last))
			pts = Geometry2D.convex_hull(pts)
			pts.remove_at(pts.size() - 1)  # (the first point once more)
		fresh = [Regions.piece(pts)]
	_last = p
	if only_floors and absf(y) > 0.01:
		fresh = Regions.common(fresh, floors_of(y))
	if fresh.is_empty():
		return
	_area = Regions.add(_area, fresh)
	_lay_stroke(spec, y, Regions.box(fresh))


# The floors of an upper level as one area, as they were when the stroke began.
func floors_of(y: float) -> Array:
	if _on.is_empty():
		for s in view.floor_shapes_at(y):
			_on = Regions.add(_on, [{"outer": s["outer"], "holes": s["holes"]}])
	return _on


# The whole stroke anew on what was there before it, so it stays one piece; only the new part is drawn.
func _lay_stroke(spec, y: float, box: Rect2) -> void:
	view.soft = _had_soft.duplicate()
	if dm.tool == "smooth":
		dm.smoother.stroke(_area, y, box)
		return
	view.grounds = _had.duplicate()
	view.ground.lay(_area, spec, y)
	view.ground_changed(box.grow(0.05))


func stroke_end(spec, y: float) -> void:
	if not _area.is_empty() and not on_grid():
		var less := Regions.simple(_area, 0.004)  # fewer points, the same to the eye
		if not less.is_empty():
			_area = less
			_lay_stroke(spec, y, Regions.box(_area))
	elif not _area.is_empty() and not view.soft.is_empty():
		view.soft_changed(Regions.box(_area))
	_area = []
	_last = null


# ---------------- Whole areas ----------------

# A dragged box, from corner to corner.
func box_of(a: Vector2, b: Vector2) -> Rect2:
	if on_grid():
		a = a.snappedf(0.5)
		b = b.snappedf(0.5)
	return Rect2(a, Vector2.ZERO).expand(b)


func lay_box(r: Rect2, spec, y: float) -> void:
	if r.size.x < 0.05 or r.size.y < 0.05:
		return
	var area := [Regions.piece(Rooms.rect(r.position, r.end))]
	var in_room: bool = view.ground._rooms_at(y, r).any(func(sh): return Regions.less(area, [sh]).is_empty())
	if spec == null:
		view.erase_ground(area, y, not in_room)
		dm._status("Erased the ground in that box.")
	else:
		view.lay_ground(area, spec, y, not in_room)
		dm._status("Laid ground on that room's floor." if in_room else "Laid ground in that box. Rooms keep their own floors.")


# Everything inside the walls around p; [] when it isn't walled in.
func walled(p: Vector2, y: float, on_floor: bool) -> Array:
	var res: Dictionary = view.fill_area(p, y, on_floor)
	if res["open"] or res["shapes"].is_empty():
		return []
	var area: Array = res["shapes"].map(func(s): return Regions.piece(s["outer"], s["holes"]))
	var rooms: Array = view.ground._rooms_at(y, Regions.box(area))
	if rooms.any(func(sh): return Rooms.inside([sh], p)):
		var floor_area: Array = []  # not out under the walls to the other side
		for sh in rooms:
			floor_area = Regions.add(floor_area, [{"outer": sh["outer"], "holes": sh["holes"]}])
		area = Regions.common(area, floor_area)
	return area


func fill(p: Vector2, spec, y: float) -> void:
	var area := walled(p, y, false)
	if area.is_empty():
		dm._status("That spot isn't closed in by walls. Nothing filled.")
	elif spec == null:
		view.erase_ground(area, y)
		dm._status("Erased the ground in that walled area.")
	else:
		view.lay_ground(area, spec, y)
		dm._status("Filled the walled area.")


# Paint, Whole room.
func paint_area(p: Vector2, spec: Dictionary, y: float) -> void:
	var area := walled(p, y, true)
	if not area.is_empty():
		view.lay_ground(area, spec, y)
		dm._status("Painted the floor of that room.")
		return
	# Not walled in (a path, an open cave): what lies there as one.
	var gi: int = view.ground_index_at(p, y)
	var ri: int = view.room_at(p)
	if dm.smoother.kept(view.floor_spec_at(p, y)):
		return
	if gi >= 0:
		view.ground.soften([view.grounds[gi]], y, {}, spec)
		view.grounds[gi] = view.ground._like(view.grounds[gi], view.grounds[gi], spec)
		view.ground_changed(view.ground.box_of(view.grounds[gi]))
		dm._status("Not walled in: painted that whole ground area.")
	elif ri >= 0:
		var at: float = view.rooms[ri]["y"]
		for sh in view.shapes_at(at):
			if Rooms.inside([sh], p):
				view.ground.soften([Regions.piece(view.rooms[ri]["pts"])], at, sh, spec)
		view.set_room(ri, "f", spec)
		dm._status("Not walled in: painted that whole drawn room.")
	elif absf(y) < 0.01:
		view.set_base(spec)
		dm.sync_world_look()
		dm._status("Painted the world's own ground, everywhere nothing else lies.")


# ---------------- Shaping the terrain ----------------

func boxed() -> bool:
	return not terrain_list.selected in [RAISE, WATER] and area_list.selected == 1


# What the terrain tool changes with the mouse at p, as terrain.gd's areas; {} = nothing yet.
func terrain_mark(p: Vector2) -> Dictionary:
	if boxed():
		return {} if _from == null else {"rect": Rect2(_from, Vector2.ZERO).expand(p)}
	return {"c": p, "r": radius.value / Models.SQUARE if terrain_list.selected != WATER else 0.3}


# Every frame while a button is held, with the mouse on the ground at p.
func shape(p: Vector2, right: bool, delta: float) -> void:
	var t = view.terrain
	var does := terrain_list.selected
	if does == WATER:
		if not _begun:
			_begun = true
			_water(p, right)
		return
	if right and does != RAISE:
		return
	if not _begun:
		_begun = true
		t.begin()
		if boxed():
			_from = p
		elif does == LEVEL:
			_height = t.height_at(p.x, p.y)
		elif does != RAISE:
			var span: Vector2 = t.span_of(terrain_mark(p))
			_height = span.x if does == LOWER_TO else span.y
		_last = p
	_to = p
	if boxed():
		return  # when the button is let go
	_held = minf(_held + delta, 0.25)
	_rest -= delta
	if _rest > 0.0:
		return
	var start := Time.get_ticks_usec()
	var r := radius.value / Models.SQUARE
	var changed := false
	view.footing.note(Rect2(p, Vector2.ZERO).expand(_last).grow(r + 1.0))
	match does:
		RAISE:
			changed = t.brush(p, r, strength.value / Models.SQUARE * _held * (-1.0 if right else 1.0))
		EQUALIZE:
			changed = t.equalize({"c": p, "r": r}, 1.0 - exp(-strength.value * 8.0 * _held), 0.0)
		_:
			var steps := clampi(ceili((_last as Vector2).distance_to(p) / maxf(r * 0.5, 0.05)), 1, 64)
			for i in steps:
				var at: Vector2 = (_last as Vector2).lerp(p, float(i + 1) / steps)
				changed = t.level({"c": at, "r": r}, _height, soft.value / Models.SQUARE, _way()) or changed
	_last = p
	_held = 0.0
	if changed:
		view.rebuild_terrain()
	var took := (Time.get_ticks_usec() - start) / 1000000.0
	_rest = took if took > 0.01 else 0.0


func _water(p: Vector2, away: bool) -> void:
	if away:
		dm._status("Took the water away." if view.water.take(p) else "There is no water at that spot.")
		return
	var y: float = view.terrain.drawn_at(p) + depth.value / Models.SQUARE
	if view.water.fill(p, y, tint.color.to_html(false)):
		dm._status("Filled that hollow with water.")
	else:
		dm._status("That spot isn't in a hollow that deep: the water would run off over the open land. Dig it deeper with Raise / lower (right button), or take less Water depth.")


# Level goes both ways, the other two only down or only up.
func _way() -> int:
	return {LOWER_TO: -1, RAISE_TO: 1}.get(terrain_list.selected, 0)


# The button was let go: a box is changed now.
func shape_end() -> void:
	if _begun and _from != null:
		var r := Rect2(_from, Vector2.ZERO).expand(_to)
		if r.size.x >= 0.05 and r.size.y >= 0.05:
			var t = view.terrain
			var area := {"rect": r}
			var edge := soft.value / Models.SQUARE
			var changed: bool
			view.footing.note(r.grow(edge + 1.0))
			if terrain_list.selected == EQUALIZE:
				changed = t.equalize(area, 1.0, edge)
			else:
				var span: Vector2 = t.span_of(area)
				var y: float = {LEVEL: t.height_at(_from.x, _from.y), LOWER_TO: span.x, RAISE_TO: span.y}[terrain_list.selected]
				changed = t.level(area, y, edge, _way())
			if changed:
				view.rebuild_terrain()
	view.footing.shaped()
	_begun = false
	_from = null
