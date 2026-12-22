extends Node
# The GM's Stickers tool (Paint panel, Scene mode): the settings of the next sticker,
# its preview under the mouse, placing and removing; and what the other GM files need
# for placed stickers: moving them over surfaces, copying, Selection fields.
# stickers.gd cuts and draws them; scene_view.gd keeps them in the scene data.

const Textures := preload("res://textures.gd")
const Stickers := preload("res://stickers.gd")
const Rooms := preload("res://rooms.gd")
const REACH := 1.5             # how far behind a moved sticker its surface may be

var dm                         # dm_mode.gd
var view
var fx                         # stickers.gd
var picture := ""              # texture id of the next sticker
var icon: TextureRect
var name_label: Label
var width: SpinBox
var height: SpinBox
var keep_shape: CheckBox
var turn: SpinBox
var tint: ColorPickerButton
var solid: SpinBox
var over: CheckBox
var _syncing := false
var _ghost := {}               # the sticker under the mouse
var _ghost_key: Array = []
var _next_ms := 0              # a slow cut isn't repeated every frame
var _drag: Array = []          # [[sticker, its place on the screen from the mouse]]


func setup(owner_dm) -> void:
	dm = owner_dm
	view = dm.view
	fx = view.sticker_fx
	view.tex.texture_loaded.connect(func(id: String):
		if id == picture:
			_shape())


# ---------------- Paint panel ----------------

func build(box: VBoxContainer) -> void:
	var head := HBoxContainer.new()
	box.add_child(head)
	icon = TextureRect.new()
	icon.custom_minimum_size = Vector2(48, 48)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	head.add_child(icon)
	name_label = dm._label(head, "Click a picture in the list above.")
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := HFlowContainer.new()
	box.add_child(row)
	dm._button(row, "From my computer...", dm._upload_for.bind("sticker"))
	dm._button(row, "Use for picked stickers", dm._paint_selection).tooltip_text = "Stickers picked with Select get this picture."
	row = HFlowContainer.new()
	box.add_child(row)
	width = _spin(row, "Width", 1.0, 0.25, "In squares. Shift+wheel over the map resizes the next sticker.")
	height = _spin(row, "Height", 1.0, 0.25, "In squares. A height that isn't the picture's own stretches it.")
	keep_shape = CheckBox.new()
	keep_shape.text = "Keep shape"
	keep_shape.tooltip_text = "On: width and height change together, in the picture's own proportions. Off: stretch it freely."
	keep_shape.button_pressed = true
	keep_shape.focus_mode = Control.FOCUS_NONE
	keep_shape.toggled.connect(func(on: bool):
		if on:
			_shape())
	row.add_child(keep_shape)
	width.value_changed.connect(func(v: float):
		if keep_shape.button_pressed and not _syncing:
			_set_size(v, v / _aspect()))
	height.value_changed.connect(func(v: float):
		if keep_shape.button_pressed and not _syncing:
			_set_size(v * _aspect(), v))
	row = HFlowContainer.new()
	box.add_child(row)
	turn = _spin(row, "Turn", 0.0, 15.0, "In degrees, clockwise.")
	turn.min_value = -360
	turn.max_value = 360
	turn.value = 0
	solid = _spin(row, "Opacity", 100.0, 10.0, "In percent. 100 = as solid as the picture is; less lets the surface show through.")
	solid.min_value = 0
	solid.max_value = 100
	solid.allow_greater = false
	tint = ColorPickerButton.new()
	tint.color = Color.WHITE
	tint.edit_alpha = false
	tint.custom_minimum_size = Vector2(40, 0)
	tint.tooltip_text = "Colours the picture. White = unchanged."
	row.add_child(tint)
	over = CheckBox.new()
	over.text = "Also over objects it touches"
	over.tooltip_text = "Off: it stays on the floor, wall or object you click. On: it runs on over the objects standing there too."
	over.focus_mode = Control.FOCUS_NONE
	box.add_child(over)


func _spin(parent: Node, title: String, v: float, arrow: float, tip: String) -> SpinBox:
	dm._label(parent, title)
	var s := SpinBox.new()
	s.min_value = 0.01
	s.step = 0.01
	s.allow_greater = true
	s.custom_arrow_step = arrow
	s.value = v
	s.tooltip_text = tip
	s.get_line_edit().focus_mode = Control.FOCUS_CLICK
	parent.add_child(s)
	return s


func _set_size(w: float, h: float) -> void:
	_syncing = true
	width.value = w
	height.value = h
	_syncing = false


# Width divided by height of the picture itself.
func _aspect(id := picture) -> float:
	var t: Texture2D = view.tex.get_texture(id) if id != "" else null
	return float(t.get_width()) / maxf(t.get_height(), 1.0) if t != null else 1.0


func _shape() -> void:
	if width != null and keep_shape.button_pressed:
		_set_size(width.value, width.value / _aspect())


# A picture was clicked in the list, or came from this computer: it is the next sticker.
func use(id: String) -> void:
	picture = id
	name_label.text = Textures.label(id)
	icon.texture = dm._tex_icon(id)
	_shape()
	if dm.tool == "select" and dm.builder.sel.any(func(r): return r["t"] == "sticker"):
		dm._status("\"Use for picked stickers\" gives them this picture, Stickers places a new one.")
	elif dm.edit_mode and dm.tool != "stickers":
		dm._set_tool("stickers")


func icon_ready(id: String) -> void:
	if id == picture and icon != null:
		icon.texture = dm._tex_icon(id)


func _next() -> Dictionary:
	return {"t": picture, "w": width.value, "h": height.value, "r": deg_to_rad(-turn.value), "a": solid.value / 100.0,
			"c": tint.color.to_html(false), "o": over.button_pressed}


# ---------------- The tool ----------------

func _process(_delta: float) -> void:
	if fx == null:
		return
	fx.hold = _held if dm.active else Callable()
	var g: bool = dm.active and dm.edit_mode
	if g != fx.ghosts:
		fx.ghosts = g
		for s in view.stickers:
			fx.repaint(s)
	_preview()


static func _held() -> bool:
	return Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)


func _preview() -> void:
	var mouse := get_viewport().get_mouse_position()
	if not dm.active or not dm.edit_mode or dm.tool != "stickers" or picture == "" or dm.stamp != null or dm.orbit_button != 0 \
			or get_viewport().gui_get_hovered_control() != null:
		_hide()
		return
	var d := _next()
	var key := [mouse, dm.camera.global_transform, view._build_gen, d]
	if key == _ghost_key or Time.get_ticks_msec() < _next_ms:
		return
	_ghost_key = key
	var hit := surface(mouse)
	if hit.is_empty():
		_hide()
		_ghost_key = key
		return
	var s := Stickers.make(d)
	fx.put(s, hit)
	var t0 := Time.get_ticks_msec()
	fx._drop(_ghost)
	_ghost = s
	fx.show_loose(s)
	_next_ms = Time.get_ticks_msec() + (Time.get_ticks_msec() - t0) * 2


func _hide() -> void:
	_ghost_key = []
	if not _ghost.is_empty():
		fx._drop(_ghost)
		_ghost = {}


# The visible surface at a screen point, or {}: its side towards the camera only.
func surface(screen: Vector2) -> Dictionary:
	var from: Vector3 = dm.camera.project_ray_origin(screen)
	var dir: Vector3 = dm.camera.project_ray_normal(screen)
	var hit: Dictionary = view.surface_hit(from, dir)
	return {} if hit.is_empty() or (hit["normal"] as Vector3).dot(dir) >= 0.0 else hit


func click(screen: Vector2, remove: bool) -> void:
	if remove:
		var i: int = dm.picker.sticker_at(screen)
		if i >= 0:
			keep_picked(func(): fx.remove(i))
			dm._status("Sticker removed.")
		return
	if picture == "":
		dm._status("Pick a picture in the Paint panel's list first.")
		return
	var hit := surface(screen)
	if hit.is_empty():
		dm._status("Nothing to stick it on there.")
		return
	var s := Stickers.make(_next())
	fx.put(s, hit)
	_hide()
	fx.add(s)
	fx.build(s)
	dm._status("Sticker placed. Select picks it: move, turn, resize, copy or delete it there.")


# R, Ctrl+wheel (dir 1 = clockwise, as objects turn) and Shift+wheel for the next sticker.
func turn_next(degrees: float) -> void:
	turn.value = wrapf(turn.value + degrees, -180.0, 180.0)


func size_next(k: float) -> void:
	_set_size(width.value * k, height.value * k)


# Paint > "Apply to what's picked": the next sticker's picture and colours.
func paint_picked(i: int) -> bool:
	if picture == "":
		return false
	var s: Dictionary = view.stickers[i]
	s["t"] = picture
	s["c"] = tint.color.to_html(false)
	s["a"] = solid.value / 100.0
	fx.repaint(s)
	return true


# ---------------- Placed stickers ----------------

# Runs `change`, which may add, take away or reorder stickers; those picked with Select stay picked.
func keep_picked(change: Callable) -> void:
	var sel: Array = dm.builder.sel
	var picked: Array = sel.map(func(r): return view.stickers[r["i"]] if r["t"] == "sticker" and r["i"] < view.stickers.size() else null)
	change.call()
	for k in range(sel.size() - 1, -1, -1):
		if sel[k]["t"] != "sticker":
			continue
		var at := index_of(picked[k])
		if at < 0:
			sel.remove_at(k)
		else:
			sel[k] = {"t": "sticker", "i": at}
	dm.builder._show_marks()


func index_of(s) -> int:
	for i in view.stickers.size():
		if is_same(view.stickers[i], s):
			return i
	return -1


# Takes away the stickers whose surface is gone (dm_mode.gd, before the scene is compared or stored).
func prune() -> void:
	if not fx.surfaces_changed or view.scene_loading or _held():
		return
	if view.stickers.is_empty():
		fx.surfaces_changed = false
		return
	if view._rebuild_queued:
		view.rebuild_rooms()
	keep_picked(func():
		var n: int = fx.prune()
		if n > 0:
			dm._status("%d sticker%s went with the surface under %s." % [n, "" if n == 1 else "s", "it" if n == 1 else "them"]))


# The stickers that lie on a room, wall or stairs the selection moves or copies:
# entry r as in dm_builder.gd, wall edges as [from, to].
func on_built(r: Dictionary) -> Array:
	var edges: Array = []
	var area: Array = []
	var y := 0.0
	var top := 0.0
	match r["t"]:
		"room", "edge":
			var rm: Dictionary = view.rooms[r["i"]]
			var pts: PackedVector2Array = rm["pts"]
			for e in pts.size():
				if r["t"] == "room" or e == int(r["e"]):
					edges.append([pts[e], pts[(e + 1) % pts.size()]])
			if r["t"] == "room":
				area = [pts]
			y = float(rm["y"])
			top = y + float(rm["h"])
		"line":
			var ln: Dictionary = view.lines[r["i"]]
			edges = [[ln["a"], ln["b"]]]
			y = float(ln["y"])
			top = y + float(ln["h"])
		"ramp":
			var m: Dictionary = view.ramps[r["i"]]
			var a: Vector2 = m["a"]
			var b: Vector2 = m["b"]
			if m["k"] == "spiral":
				area = [Rooms.circle(a, b)]
			else:
				var side: Vector2 = (b - a).normalized().orthogonal() * float(m["w"]) / 2.0
				area = [PackedVector2Array([a + side, b + side, b - side, a - side])]
			y = minf(float(m["y0"]), float(m["y1"]))
			top = maxf(float(m["y0"]), float(m["y1"]))
	var out: Array = []
	for s in view.stickers:
		var p: Vector3 = s["p"]
		if int(s["u"]) > 0 or p.y < y - 0.1 or p.y > top + 0.4 or (r["t"] == "ramp" and absf(p.y - y) < 0.02):
			continue
		var g := Vector2(p.x, p.z)
		if area.any(func(a): return Geometry2D.is_point_in_polygon(g, a)) \
				or edges.any(func(e): return Geometry2D.get_closest_point_to_segment(g, e[0], e[1]).distance_to(g) < 0.35):
			out.append(s)
	return out


# A drag with only stickers picked: they slide over whatever is under the mouse.
func drag_begin(list: Array) -> void:
	_drag = []
	var mouse := get_viewport().get_mouse_position()
	for s in list:
		_drag.append([s, dm.camera.unproject_position(fx.world(s).origin) - mouse])


func drag_to(mouse: Vector2) -> void:
	for d in _drag:
		var hit := surface(mouse + d[1])
		if not hit.is_empty():
			fx.put(d[0], hit)
			fx.redo(d[0])


# Puts it at `to` (a world transform without scale; z = off the surface) on the
# surface behind it. False when there is none near.
func stick(s: Dictionary, to: Transform3D) -> bool:
	var out := to.basis.z.normalized()
	var from := to.origin + out * 0.5
	var hit: Dictionary = view.surface_hit(from, -out)
	if hit.is_empty() or from.distance_to(hit["position"]) > 0.5 + REACH or (hit["normal"] as Vector3).dot(out) <= 0.0:
		return false
	fx.lay(s, hit, to.basis.x)
	fx.redo(s)
	return true


# Copies of stickers that don't hang on something copied with them go on the
# surface under the mouse, spread as they were on the screen. Their entries.
func paste(list: Array, at: Vector2) -> Array:
	var mid := Vector2.ZERO
	for x in list:
		mid += dm.camera.unproject_position(x[1]) / list.size()
	var out: Array = []
	for x in list:
		var hit := surface(at + dm.camera.unproject_position(x[1]) - mid)
		if hit.is_empty():
			continue
		var s := Stickers.make(x[0])
		s["w"] = float(s["w"]) * x[2]  # x[2]: how much the object it was on enlarged it
		s["h"] = float(s["h"]) * x[2]
		s["u"] = 0
		fx.put(s, hit)
		out.append({"t": "sticker", "i": fx.add(s)})
	return out


# ---------------- Selection window ----------------

func fields(add: Callable, i: int) -> void:
	var it := func() -> Dictionary: return view.stickers[i] if i < view.stickers.size() else {}
	var get_v := func(k: String, none) -> Callable: return func(): return it.call().get(k, none)
	var set_v := func(v, k: String, cut: bool) -> void:
		view.stickers[i][k] = v
		if cut:
			fx.redo(view.stickers[i])
		else:
			fx.repaint(view.stickers[i])
	var put_v := func(k: String, cut: bool) -> Callable: return set_v.bind(k, cut)
	var ids: Array = Textures.BUILT_IN.keys()
	ids.append_array(Textures.library_ids())
	for f in dm.tex_files:
		if f is String and Textures.is_valid_file(f):
			ids.append("file:" + f)
	if not it.call()["t"] in ids:
		ids.append(it.call()["t"])
	add.call("Name", TYPE_STRING, get_v.call("name", ""), func(v): put_v.call("name", false).call(str(v).replace("\"", "").strip_edges()),
			"Trigger scripts show and hide it by this name: SHOW \"name\", HIDE \"name\". Several may share one.")
	add.call("Shown at start", TYPE_BOOL, get_v.call("on", true), put_v.call("on", false), "Off: players see it only once a trigger script shows it. You see it faintly.")
	add.call("Picture", TYPE_INT, func(): return maxi(0, ids.find(it.call().get("t", ""))), func(v): put_v.call("t", false).call(ids[clampi(int(v), 0, ids.size() - 1)]),
			"Your own pictures: Paint panel > From my computer.", PROPERTY_HINT_ENUM, dm._inspect_enum(ids.map(func(id): return Textures.label(id))))
	for k in ["w", "h"]:
		add.call("Width" if k == "w" else "Height", TYPE_FLOAT, func(): return snappedf(float(it.call().get(k, 1.0)) * fx.grown(it.call()), 0.001),
				func(v): put_v.call(k, true).call(maxf(0.01, v) / fx.grown(it.call())), "In squares. Shift+wheel resizes both.")
	add.call("Rotation", TYPE_FLOAT, func(): return snappedf(rad_to_deg(-float(it.call().get("r", 0.0))), 0.01),
			func(v): put_v.call("r", true).call(wrapf(deg_to_rad(-v), -PI, PI)), "In degrees, clockwise.")
	add.call("Tint", TYPE_COLOR, func(): return Color.html(str(it.call().get("c", "ffffff"))), func(v): put_v.call("c", false).call((v as Color).to_html(false)),
			"Colours the picture. White = unchanged.", PROPERTY_HINT_COLOR_NO_ALPHA)
	add.call("Opacity %", TYPE_FLOAT, func(): return snappedf(float(it.call().get("a", 1.0)) * 100.0, 0.1), func(v): put_v.call("a", false).call(clampf(v / 100.0, 0.0, 1.0)),
			"100 = as solid as the picture is.")
	add.call("Also over objects", TYPE_BOOL, get_v.call("o", false), put_v.call("o", true), "It runs on over the objects it touches too.")
	var where := func() -> Vector3:
		var s: Dictionary = it.call()
		return (fx.world(s).origin as Vector3).snapped(Vector3.ONE * 0.01) if not s.is_empty() else Vector3.ZERO
	var go := func(v: Vector3) -> void:
		var t: Transform3D = fx.world(view.stickers[i])
		if not stick(view.stickers[i], Transform3D(t.basis.orthonormalized(), v)):
			dm._status("No surface there to stick it on.")
	add.call("Position", TYPE_VECTOR3, where, go, "In squares; Y is the height. It stays on the surface nearest to that spot.")


# Buttons under the fields: which of several overlapping stickers is on top.
func order_buttons(box: Node, i: int) -> void:
	dm._label(box, "Order, where stickers overlap")
	var row := HFlowContainer.new()
	box.add_child(row)
	for b in [["To front", 2, "On top of all other stickers."], ["Forward", 1, "Over the next one it overlaps."],
			["Backward", -1, "Under the next one it overlaps."], ["To back", -2, "Under all other stickers."]]:
		dm._button(row, b[0], func():
			dm._inspect_edit("sticker order", "", func(): keep_picked(func(): fx.reorder(i, b[1])))).tooltip_text = b[2]
