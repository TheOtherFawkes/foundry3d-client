extends RefCounted
# Soft edges for the GM (soft_edges.gd draws them), and the mask:
# - the Smooth edges tool: click or drag where two textures meet; the right button makes
#   those edges hard again;
# - "Soft edges" in Floor and Surfaces: what is laid or painted fades in at once. Off by default.
# - rules(): what a tool may change (paint_mask.gd) and how soft its edges are, while it works.

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const Models := preload("res://models.gd")
const SoftEdges := preload("res://soft_edges.gd")
const PaintMask := preload("res://paint_mask.gd")
const TOOLS := ["floor", "paint", "smooth"]   # the tools with a mask

var dm                         # dm_mode.gd
var view
var reach_list: OptionButton   # Smooth edges: brush, whole patch or wall, whole scene
var soft_check: CheckBox       # Floor, Surfaces
var width: SpinBox             # metres, all three
var width_row: Control
var mask: PaintMask


func setup(owner_dm) -> void:
	dm = owner_dm
	view = dm.view


func build_tool(part: Node) -> void:
	var row := HFlowContainer.new()
	part.add_child(row)
	dm._label(row, "One click smooths")
	reach_list = OptionButton.new()
	reach_list.focus_mode = Control.FOCUS_NONE
	for t in ["Brush", "Whole patch or wall", "Whole scene"]:
		reach_list.add_item(t)
	reach_list.tooltip_text = "Brush: the edges under the brush; drag along them.\nWhole patch or wall: all edges of the ground patch, room floor or wall you click.\nWhole scene: every edge between two textures on ground, floors and walls."
	row.add_child(reach_list)


func build_width(row: Node) -> void:
	width_row = row
	soft_check = CheckBox.new()
	soft_check.text = "Soft edges"
	soft_check.focus_mode = Control.FOCUS_NONE
	soft_check.tooltip_text = "On: what you lay or paint fades into the textures beside it, with a ragged edge.\nOff: its edges are sharp. Smooth edges changes them later."
	row.add_child(soft_check)
	dm._label(row, "Width (m)")
	width = dm.builder._spin(row, 0.01, 6.0, 0.25, 1.0)
	width.tooltip_text = "How wide the soft edge is, in metres."


func build_mask(part: Node) -> void:
	mask = PaintMask.new()
	part.add_child(mask)
	mask.setup(dm)


func show_parts(tool: String) -> void:
	if mask == null:
		return  # still being built
	width_row.visible = tool in TOOLS
	soft_check.visible = tool != "smooth"
	mask.visible = tool in TOOLS
	if not mask.visible:
		mask.stop_picking()


func state() -> Array:
	return [] if mask == null else [reach_list.selected, soft_check.button_pressed, width.value] + mask.state()


func brushes() -> bool:
	return reach_list == null or reach_list.selected == 0


# In squares.
func wide() -> float:
	return snappedf(float(width.value) / Models.SQUARE, 0.001)


# The tool's action, held to the mask and the Soft edges setting.
func rules(tool: String, action: Callable) -> void:
	if tool in TOOLS:
		view.paint_ok = mask.rule()
		if tool != "smooth":
			view.paint_soft = wide() if soft_check.button_pressed else 0.0
	action.call()
	view.paint_ok = Callable()
	view.paint_soft = -1.0


# Is what is under the mouse kept by the mask? Says so.
func kept(spec) -> bool:
	if not view.paint_ok.is_valid() or view.paint_ok.call(spec):
		return false
	dm._status("The mask protects %s." % mask.name_of(str(spec.get("t", ""))) if spec != null else "The mask lets this tool change chosen textures only.")
	return true


# ---------------- The Smooth edges tool ----------------

func click(screen: Vector2, hard: bool) -> void:
	var on = dm._surface_point(screen)
	if on == null:
		return
	var reach := reach_list.selected
	if reach > 0:
		if dm.effect_placed:
			return  # once per click
		dm.effect_placed = true
	var w := 0.0 if hard else wide()
	if reach == 2:
		_all(w)
		return
	var target: Dictionary = dm._paint_target(screen, on)
	match str(target.get("kind", "")):
		"area-floor":
			if reach == 0:
				dm.ground_tools.stroke(Vector2(on.x, on.z), null, view.edit_level)
			else:
				_patch(Vector2(on.x, on.z), w)
		"room-wall", "line-wall":
			dm.ground_tools.lift()
			var list := joints(target, reach == 0)
			if set_joints(list, w) == 0 and list.is_empty() and reach > 0:
				dm._status("No two textures meet on that side of the wall.")
		_:
			dm.ground_tools.lift()
			if not target.is_empty():
				dm._status("Objects have no edges to smooth: it works on ground, floors and walls.")


# One drag of the brush over the ground (dm_ground.gd _lay_stroke).
func stroke(area: Array, y: float, box: Rect2) -> void:
	var w := 0.0 if dm.painting == 2 else wide()
	_smooth(area, w, y)
	view.soft_changed(box.grow(SoftEdges.deep(w)))


# The edges inside the area.
func _smooth(area: Array, w: float, y: float) -> void:
	view.ground.smooth(Regions.grown(area, SoftEdges.deep(w) if view.paint_ok.is_valid() else SoftEdges.reach(w)) if w > 0.0 else area, w, y)


func _patch(p: Vector2, w: float) -> void:
	var y: float = view.edit_level
	var gi: int = view.ground_index_at(p, y)
	var area: Array
	var on: Array = view.ground._rooms_at(y, Rect2(p, Vector2.ZERO).grow(0.01)).filter(func(sh): return Rooms.inside([sh], p))
	if gi >= 0:
		area = SoftEdges.rim([view.grounds[gi]], maxf(w, 0.05), view.paint_ok.is_valid())
	elif not on.is_empty():
		area = [{"outer": on[0]["outer"], "holes": on[0]["holes"]}]
	else:
		dm._status("That is the world's own ground: click the patch that lies on it.")
		return
	view.ground.smooth(area, w, y)
	view.soft_changed(Regions.box(area))
	dm._status("Smoothed the edges of that patch." if w > 0.0 else "The edges of that patch are sharp.")


func _all(w: float) -> void:
	var levels := {0.0: true}
	var box = null
	for g in view.grounds + view.shapes + view.soft:
		levels[snappedf(float(g["y"]), 0.01)] = true
		var b := Areas.bbox(g["outer"])
		box = b if box == null else (box as Rect2).merge(b)
	if box != null:
		var r := (box as Rect2).grow(SoftEdges.reach(w) + 1.0)
		var area := [view.Regions.piece(Rooms.rect(r.position, r.end))]
		for y in levels:
			view.ground.smooth(area, w, y)
		view.soft_changed(r)
	set_joints(view.soft_fx.find_joints(), w)
	dm._status("Smoothed every edge between two textures." if w > 0.0 else "Every edge is sharp.")


# The edges on the clicked side of a wall: under the brush, or all of that stretch.
func joints(target: Dictionary, brush: bool) -> Array:
	var part: Dictionary = view.wall_parts[target["part"]]
	if target["face"] > 1:
		return []  # its top or an end
	var n: Vector2 = part["front"] if target["face"] == 0 else -(part["front"] as Vector2)
	var at: Vector3 = target["point"]
	var r := maxf(float(dm.brush_spin.value) / 2.0, 0.5)
	return view.soft_fx.find_joints().filter(func(j):
		if (j["n"] as Vector2).dot(n) < 0.9 or absf(float(j["y"]) - float(part["y"])) > 0.01:
			return false
		if not brush:
			return j["sides"].any(func(s): return view._same_edge(view.wall_parts[s["part"]]["edge"], part["edge"]))
		var d := Vector2(at.x, at.z) - (j["p"] as Vector2)
		return absf(d.dot(n)) < 0.6 and absf(d.dot(Vector2(-n.y, n.x))) <= r and at.y > j["y0"] - 0.2 and at.y < j["y1"] + 0.2)


# Where the edges in reach are, for the marker: [wall part, face, village wall part, from, to].
func strips(target: Dictionary) -> Array:
	var out: Array = []
	for j in joints(target, reach_list.selected == 0) if reach_list.selected < 2 else view.soft_fx.find_joints():
		var only := _side(j)
		for n in 2:
			var s: Dictionary = j["sides"][n]
			if only == -2 or (only >= 0 and only != n):
				continue  # the mask protects it
			var half := minf(wide() / (2.0 if only < 0 else 1.0), float(s["long"]))
			out.append([s["part"], s["face"], s["kit"]] + ([0.0, half] if s["end"] == 0 else [float(s["long"]) - half, float(s["long"])]))
	return out


# On which side of a joint the mask lets it fade: 0 or 1, -1 = both, -2 = neither.
func _side(j: Dictionary) -> int:
	var ok := mask.rule()
	var a: bool = not ok.is_valid() or ok.call(j["sides"][0]["spec"])
	var b: bool = not ok.is_valid() or ok.call(j["sides"][1]["spec"])
	return -1 if a and b else (0 if a else (1 if b else -2))


# How many changed.
func set_joints(list: Array, w: float) -> int:
	list = list.filter(func(j):
		var only := _side(j)
		if only == -2 or (absf(float(j["w"]) - w) < 0.001 and (w <= 0.0 or j["only"] == only)):
			return false
		j["only"] = only
		return true)
	if not list.is_empty():
		view.soft_fx.set_joints(list, w)
	return list.size()
