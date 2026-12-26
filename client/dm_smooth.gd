extends RefCounted
# Soft edges for the GM (soft_edges.gd draws them), and the mask:
# - the Smooth edges tool: click or drag where two textures or surfaces meet; the right button
#   makes those edges hard again;
# - "Soft edges" in Floor and Surfaces, Room, Walls, Roof and Stairs: what is laid, painted or
#   built has soft edges at once. Off by default.
# - rules(): what a tool may change (paint_mask.gd) and how soft its edges are, while it works.

const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const Regions := preload("res://regions.gd")
const Models := preload("res://models.gd")
const SoftEdges := preload("res://soft_edges.gd")
const PaintMask := preload("res://paint_mask.gd")
const SoftMoves := preload("res://soft_moves.gd")
# Which edges Smooth edges works on: [name, kind (soft_joins.gd; "" = two textures side by side)].
const EDGES := [["All edges", "all"], ["Between two textures", ""], ["Floor to outside ground", "floor"], ["Walls to floor", "foot"],
		["Wall corners", "corner"], ["Walls to roof, inside", "roof"], ["Walls to roof, outside", "eave"], ["Around stairs", "stairs"], ["Around objects", "prop"]]
const TOOLS := ["floor", "paint", "smooth"]   # the tools with a mask
const DRAWS := ["room", "walls", "roof", "stairs"]  # those that build with soft edges

var dm                         # dm_mode.gd
var view
var reach_list: OptionButton   # Smooth edges: brush, whole patch or wall, whole scene
var edge_list: OptionButton    # Smooth edges: which edges (EDGES)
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
	reach_list.tooltip_text = "Brush: the edges under the brush; drag along them.\nWhole patch or wall: all edges of the ground patch, room floor or side of a wall you click.\nWhole scene: every edge of the scene."
	row.add_child(reach_list)
	row = HFlowContainer.new()
	part.add_child(row)
	dm._label(row, "Which edges")
	edge_list = OptionButton.new()
	edge_list.focus_mode = Control.FOCUS_NONE
	for e in EDGES:
		edge_list.add_item(e[0])
	edge_list.tooltip_text = "Which edges a click smooths, or makes sharp with the right button.\nWalls to roof: the ceiling seen from inside, or the roof's rim from outside.\nAround stairs, Around objects: what they stand on climbs up a little on the ones you click."
	row.add_child(edge_list)


func build_width(row: Node) -> void:
	width_row = row
	soft_check = CheckBox.new()
	soft_check.text = "Soft edges"
	soft_check.focus_mode = Control.FOCUS_NONE
	soft_check.tooltip_text = "On: what you lay, paint or build fades into the textures beside it, with a ragged edge.\nOff: its edges are sharp. Smooth edges changes them later."
	soft_check.toggled.connect(func(_on): show_parts(dm.tool))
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
	width_row.visible = tool in TOOLS or tool in DRAWS
	soft_check.visible = tool != "smooth"
	for k in width_row.get_children():
		if k != soft_check:
			k.visible = not tool in DRAWS or soft_check.button_pressed  # (Stairs have another width as well)
	mask.visible = tool in TOOLS
	if not mask.visible:
		mask.stop_picking()


func state() -> Array:
	return [] if mask == null else [reach_list.selected, edge_list.selected, soft_check.button_pressed, width.value] + mask.state()


func edges(kind: String) -> bool:
	return edge_list == null or EDGES[edge_list.selected][1] in ["all", kind]


# The kinds of EDGES that lie along floors and ground.
func _ground_kinds() -> Array:
	return ["floor", "foot"].filter(edges)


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
	var flight := stairs_at(screen)
	if flight >= 0:
		dm.ground_tools.lift()
		view.set_ramp_soft(flight, w)
		return
	var target: Dictionary = dm._paint_target(screen, on, false)
	match str(target.get("kind", "")):
		"area-floor":
			if reach == 0:
				dm.ground_tools.stroke(Vector2(on.x, on.z), null, view.edit_level)
			else:
				_patch(Vector2(on.x, on.z), w)
		"room-wall", "line-wall":
			dm.ground_tools.lift()
			var list := joints(target, reach == 0)
			set_joints(list, w)
			var more := wall_edges(target, screen)
			view.soft_fx.joins.put(more, w, _mask())
			if list.is_empty() and more.is_empty() and reach > 0:
				dm._status("That side of the wall has no such edges.")
		"wall":
			dm.ground_tools.lift()
			view.soft_fx.joins.put(wall_edges(target, screen), w, _mask())
		"prop":
			dm.ground_tools.lift()
			if edges("prop"):
				view.set_prop_soft(target["id"], w)
		_:
			dm.ground_tools.lift()


# One drag of the brush over the ground (dm_ground.gd _lay_stroke).
func stroke(area: Array, y: float, box: Rect2) -> void:
	var w := 0.0 if dm.painting == 2 else wide()
	if edges(""):
		_smooth(area, w, y)
	view.ground.smooth(area, w, y, _ground_kinds())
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
	if edges(""):
		view.ground.smooth(area, w, y)
	view.ground.smooth(Regions.grown([view.grounds[gi]] if gi >= 0 else area, 0.06), w, y, _ground_kinds())
	view.soft_changed(Regions.box(area))
	dm._status("Smoothed the edges of that patch." if w > 0.0 else "The edges of that patch are sharp.")


func _all(w: float) -> void:
	var levels := {0.0: true}
	var box = null
	for g in view.grounds + view.shapes + view.soft + view.wall_parts:
		levels[snappedf(float(g["y"]), 0.01)] = true
		var b := Areas.bbox(g["outer"]) if g.has("outer") else Rect2(g["a"], Vector2.ZERO).expand(g["b"])
		box = b if box == null else (box as Rect2).merge(b)
	for g in view.walls.values():
		var b := Rect2(g["x"], g["z"], 0.0, 0.0).grow(1.0)
		box = b if box == null else (box as Rect2).merge(b)
	if box != null:
		var r := (box as Rect2).grow(SoftEdges.reach(w) + 1.0)
		var area := [view.Regions.piece(Rooms.rect(r.position, r.end))]
		for y in levels:
			view.ground.smooth(area, w, y, EDGES.slice(1, -2).map(func(e): return e[1]).filter(edges))
		view.soft_changed(r)
	if edges(""):
		set_joints(view.soft_fx.find_joints(), w)
	if edges("stairs"):
		for i in view.ramps.size():
			view.set_ramp_soft(i, w)
	if edges("prop"):
		for id in view.props:
			view.set_prop_soft(id, w)
	dm._status("%s in the whole scene: %s." % [EDGES[edge_list.selected][0], "soft" if w > 0.0 else "sharp"])


# The stairs under the mouse, if the tool is for them; -1 = none.
func stairs_at(screen: Vector2) -> int:
	if view.ramps.is_empty() or not edges("stairs"):
		return -1
	var hit: Dictionary = view.surface_hit(dm.camera.project_ray_origin(screen), dm.camera.project_ray_normal(screen))
	return -1 if hit.is_empty() else int((hit["node"] as Node).get_meta("ramp", -1))


# ---------------- Soft edges while building ----------------
# Something was just built: with Soft edges on, its edges are soft at once.

func room_drawn(room: Dictionary) -> void:
	if not soft_check.button_pressed:
		return
	var on := [Regions.piece(room["pts"])]
	var y: float = room["y"]
	_along(on, y, ["floor", "foot", "corner"] + (["roof", "eave"] if room["roof"] else []))
	view.soft_fx.put(Regions.common(SoftEdges.rim(on, wide()), on), y, wide())


func roof_laid(on: Array, y: float) -> void:
	if soft_check.button_pressed:
		_along(on, y, ["roof", "eave"])


# The walls along the outline of an area.
func _along(on: Array, y: float, kinds: Array) -> void:
	var far: float = SoftMoves.BESIDE
	_put(Regions.less(Regions.grown(on, far), Regions.grown(on, -far)), y, kinds)


func wall_drawn(line: Dictionary) -> void:
	if soft_check.button_pressed:
		var far: float = SoftMoves.BESIDE
		_put([SoftMoves._strip(line["a"], line["b"], -far, far, far)], line["y"], ["foot", "corner", "roof"])


func stairs_drawn() -> void:
	if soft_check.button_pressed:
		view.ramps[-1]["se"] = wide()


func _put(area: Array, y: float, kinds: Array) -> void:
	for k in kinds:
		view.soft_fx.put(area, y, wide(), {}, k)
		if y > SoftEdges.SAME and k in ["foot", "floor"] and view._on_terrain(y):
			view.soft_fx.put(area, 0.0, wide(), {}, k)
	view.soft_changed(Regions.box(area).grow(0.5))


func _mask() -> Dictionary:
	return view.gm_mask.duplicate(true) if view.paint_ok.is_valid() else {}


# Where the clicked side of a wall meets floors, ceilings and other walls (soft_joins.gd edges_of):
# under the brush, or all along that wall.
func wall_edges(target: Dictionary, screen: Vector2) -> Array:
	var a: Vector2
	var b: Vector2
	var n: Vector2
	var y := 0.0
	var at := Vector3.ZERO
	if target["kind"] == "wall":  # an old grid wall
		var half := Vector2(0.5, 0.0) if target["axis"] == "x" else Vector2(0.0, 0.5)
		a = Vector2(target["x"], target["z"]) - half
		b = Vector2(target["x"], target["z"]) + half
		var from: Vector3 = dm.camera.project_ray_origin(screen)
		var dir: Vector3 = dm.camera.project_ray_normal(screen)
		n = half.orthogonal() * 2.0
		if n.dot(Vector2(dir.x, dir.z)) > 0.0:
			n = -n
		var hit = Plane(Vector3(n.x, 0.0, n.y), Vector3(a.x, 0.0, a.y)).intersects_ray(from, dir)
		at = hit if hit != null else Vector3(target["x"], 0.0, target["z"])
	else:
		if target["face"] > 1:
			return []  # its top or an end
		var part: Dictionary = view.wall_parts[target["part"]]
		n = part["front"] if target["face"] == 0 else -(part["front"] as Vector2)
		a = part["edge"][0]
		b = part["edge"][1]
		y = part["y"]
		at = target["point"]
	var r := maxf(float(dm.brush_spin.value) / 2.0, 0.5) if brushes() else 0.0
	return view.soft_fx.joins.edges_of(a, b, y, n, maxf(wide(), 0.05), at, r).filter(func(e): return edges(e["k"]))


# Surfaces with a reach over a whole room or scene: what was painted (walls, else floors) is soft all
# around, or sharp. area: null = the whole scene.
func painted(walls: bool, spec: Dictionary, area = null, y := 0.0) -> void:
	var w: float = view.paint_soft
	if w < 0.0 or (w == 0.0 and view.soft.is_empty()):
		return
	var kinds := ["foot", "corner", "roof", "eave"] if walls else ["floor", "foot", "roof", "eave"]
	var of: Dictionary = view.ground.mask_for(spec) if w > 0.0 else {}
	var levels := {snappedf(y, 0.01): true}
	if area == null:
		var box := Rect2()
		for p in view.wall_parts:
			levels[snappedf(float(p["y"]), 0.01)] = true
			box = box.expand(p["a"]).expand(p["b"])
		for g in view.shapes:
			levels[snappedf(float(g["y"]), 0.01)] = true
			box = box.merge(Areas.bbox(g["outer"]))
		for g in view.walls.values():
			box = box.expand(Vector2(g["x"], g["z"]))
		box = box.grow(1.0)
		area = [Regions.piece(Rooms.rect(box.position, box.end))]
	for l in levels:
		for k in kinds:
			view.soft_fx.put(area, l, w, of, k)
	view.soft_changed(Regions.box(area).grow(0.5))


# The edges on the clicked side of a wall: under the brush, or all of that stretch.
func joints(target: Dictionary, brush: bool) -> Array:
	if not edges(""):
		return []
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
	if not edges(""):
		return out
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
