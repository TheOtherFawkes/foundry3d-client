extends RefCounted
# Scatter in the Objects tool: a round brush that strews objects over the ground, up to a
# density (as in Unreal's foliage brush). What it strews: the object picked in the Library, or a
# mix of clutter lists (asset_roles.gd) and single objects, each with how often it comes up.
# Objects keep apart by their real width, whatever their size setting.

const AR := preload("res://asset_roles.gd")
const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const GroupList := preload("res://group_list.gd")
const ObjectFigure := preload("res://object_figure.gd")
const SceneWarm := preload("res://scene_warm.gd")
const PaintMask := preload("res://paint_mask.gd")

const TRIES := 12              # spots looked at for each object
const FLAT := 0.1              # squares: what is lower (a rug) is no obstacle

var dm                         # the GM layer
var mix: Array = []            # [[clutter list or "kind:<kind>", how often], ...]; [] = the Library's pick
var density: SpinBox
var mask: PaintMask            # on which ground it strews
var box: VBoxContainer
var _what: Button
var _list: GroupList
var _menu: PopupMenu
var _rng := RandomNumberGenerator.new()
var _warm: SceneWarm = null    # reads the models of the mix in the background; keeps their pictures
var _reading := false
# The stroke going on
var _last = null               # Vector2, where the brush was
var _owed := 0.0               # objects still to come for the ground covered
var _placed := 0
var _in_cave := false          # it began in a carved cave: it stays in there, else outside
var _why := {}                 # what kept objects away: reason -> how often


func build(owner_dm, part: VBoxContainer) -> void:
	dm = owner_dm
	box = dm._part(part)
	var row: HFlowContainer = dm.builder._row(box, "Objects")
	_what = dm._button(row, "", func(): pass)
	_what.set_meta("id", "")  # (its text changes: menu_check.gd goes by the tooltip)
	_what.pressed.connect(func(): _open() if not mix.is_empty() else _pick(_what))
	_what.clip_text = true
	_what.custom_minimum_size = Vector2(140, 28)
	var more: Button = dm._button(row, "+", func(): pass)
	more.tooltip_text = "Scatter: mix in one more clutter list, or the object that is picked in the Library."
	more.set_meta("id", "")
	more.pressed.connect(func(): _pick(more))
	density = dm.builder._spin(dm.builder._row(box, "Density per 10 x 10 m"), 0.01, 1000.0, 5.0, 20.0)
	density.tooltip_text = "How many scattered objects stand on 10 x 10 metres. Brushing over a spot again only fills it up to this."
	mask = PaintMask.new()
	box.add_child(mask)
	mask.setup(dm, ["Ground", ["Any", "Only chosen textures", "Never chosen textures"],
			"On which ground Scatter puts objects.\nOnly chosen textures: just there, such as trees only on grass.\nNever chosen textures: everywhere but there.\nA clutter list can have grounds of its own; they count as well."])
	show_mix()


func on() -> bool:
	return dm.scatter_check != null and dm.scatter_check.button_pressed


# ---------------- What is strewn ----------------

func show_mix() -> void:
	var names := mix.map(func(e): return _name(e[0]))
	_what.text = "The one picked" if mix.is_empty() else (names[0] if mix.size() == 1 else "%d mixed" % mix.size())
	_what.tooltip_text = "What Scatter strews: %s.\nClick to change it%s." % [
			"the object picked in the Library" if mix.is_empty() else ", ".join(PackedStringArray(names)),
			"" if mix.is_empty() else " and how often each comes up"]
	if dm.prop_block != null:
		dm.prop_block.visible = not on() or mix.is_empty()  # in a mix every kind does what it does anyway
	box.visible = on()
	if not on():
		mask.stop_picking()


func _name(id: String) -> String:
	return AR.label("roles", id) if AR.has_role(id) else ObjectFigure.label(id.trim_prefix("kind:"))


func _open() -> void:
	if _list == null:
		_list = GroupList.new()
		box.add_child(_list)
		_list.setup(dm)
		_list.key = "scatter"
		_list.changed.connect(func():
			show_mix()
			_fill())
		_list.add.connect(_pick)
	_list.show_group("Scatter: which, and how often", "Clutter list or object")
	_fill()


func _fill() -> void:
	_list.fill(mix, _name, func(_id): return null)


# A menu of what can be mixed in, under a button.
func _pick(from: Control) -> void:
	if _menu == null:
		_menu = PopupMenu.new()
		box.add_child(_menu)
		_menu.index_pressed.connect(func(i: int): add(str(_menu.get_item_metadata(i))))
	_menu.clear()
	if not mix.is_empty():
		_menu.add_item("Only the object picked in the Library")
		_menu.set_item_metadata(0, "")
	_menu.add_item("Mix in: " + ObjectFigure.label(dm.prop_kind))
	_menu.set_item_metadata(_menu.item_count - 1, "kind:" + dm.prop_kind)
	_menu.add_separator("Clutter lists")
	var ids: Array = AR.role_names()
	ids.sort_custom(func(a, b): return AR.label("roles", a).naturalnocasecmp_to(AR.label("roles", b)) < 0)
	for id in ids:
		_menu.add_item("%s  (%d)" % [AR.label("roles", id), AR.role_items(id).size()])
		_menu.set_item_metadata(_menu.item_count - 1, id)
	_menu.reset_size()
	_menu.popup(Rect2i(Vector2i(from.get_screen_position() + Vector2(0, from.size.y)), Vector2i.ZERO))


# "" = back to the object picked in the Library.
func add(id: String) -> void:
	if id == "":
		mix = []
	elif not mix.any(func(e): return e[0] == id):
		mix.append([id, 1.0])
	show_mix()
	if _list != null and _list.visible:
		_fill()
	_read()


# A clutter list can hold a hundred models: they are read in the background, and meanwhile
# those that are there already are strewn.
func _read() -> void:
	var new: Array = [] if mix.is_empty() else _kinds().keys().filter(func(k): return not _is_read(k))
	if new.is_empty() or _reading:
		return
	_reading = true
	_warm = SceneWarm.new(dm.view)
	await _warm.run({"props": new.map(func(k): return [k])})
	_reading = false
	var left: Array = _kinds().keys().filter(func(k): return not _is_read(k))
	if left.size() < new.size():
		_read()  # (more was mixed in meanwhile)


func _is_read(kind: String) -> bool:
	return not Models.is_kind(kind) or Models._cache.has(kind)


# [object, what of the mix it came from]. "" = there is none; with _reading: none yet.
func _kind() -> Array:
	if mix.is_empty():
		return [dm._prop_kind(), ""]
	for i in 40 if _reading else 1:
		var from := AR.pick_entry(mix, _rng)
		var k := AR.pick([[from, 1.0]], _rng) if from != "" else ""
		if not _reading or _is_read(k):
			return [k, from]
	return ["", ""]


# ---------------- Strewing ----------------

func reach() -> float:
	return maxf(dm.brush_spin.value / 2.0, 0.005)


# A mouse button went down: a new stroke.
func begin() -> void:
	_read()
	_last = null
	_owed = 0.0
	_placed = 0
	_why = {}


# The brush is at p: strews over the ground it came across since the last time.
func stroke(p: Vector2) -> void:
	var r := reach()
	var per := density.value * Models.SQUARE * Models.SQUARE / 100.0  # objects per square
	if _last == null:
		_rng.randomize()
		_owed = maxf(1.0, PI * r * r * per)
		_in_cave = dm.view.rock.inside(p, _floor_y(p))
		_strew(p, r, per)
		if _placed == 0:
			_tell()
	else:
		var from: Vector2 = _last
		var steps := maxi(1, ceili(from.distance_to(p) / r))
		for i in steps:
			_owed += minf(PI * r * r, 2.0 * r * from.distance_to(p) / steps) * per
			if _owed >= 1.0:
				_strew(from.lerp(p, float(i + 1) / steps), r, per)
	_last = p


# The button was let go.
func end() -> void:
	if _last != null:
		_tell()
	_last = null


func _tell() -> void:
	if _placed > 0:
		dm._status("Scattered %d object%s." % [_placed, "" if _placed == 1 else "s"])
		return
	var worst := ""
	for w in _why:
		if worst == "" or _why[w] > _why[worst]:
			worst = w
	if worst != "":
		dm._status("Nothing scattered: " + worst)


func _strew(at: Vector2, r: float, per: float) -> void:
	var view = dm.view
	var level: float = view.edit_level
	# What stands around here: [middle, half its width, foot, top, whether it is of the mix]
	var ours := _kinds()
	var near := []
	var here := 0  # (_one() rounds places to 0.05, so some lie a hair outside the circle: they count too)
	for o in view.props.values():
		var half := _half(o["kind"], view.solid_of(o)) * float(o["size"])
		var mid := Vector2(o["x"], o["z"])
		var far := mid.distance_to(at)
		if far > r + half + 20.0 * maxf(1.0, dm.prop_size.value):
			continue
		var tall: float = dm._kind_bounds(o["kind"]).size.y * float(o["size"]) * float(o.get("v", 1.0))
		var foot := float(o["y"]) + float(o.get("h", 0.0))
		if far <= r + 0.04 and ours.has(o["kind"]) and absf(float(o["y"]) - _floor_y(mid)) < 1.0:
			here += 1
		if tall >= FLAT:
			near.append([mid, half, foot, foot + tall])
	var most := maxi(1, ceili(PI * r * r * per))
	while _owed >= 1.0:
		_owed -= 1.0
		if here >= most:
			_blame("this spot already has as much as Density allows.")
			_owed = 0.0
			return
		var drawn := _kind()
		var kind: String = drawn[0]
		if kind == "":
			_blame("its objects are still being read. Try again in a moment." if _reading else "the clutter lists have no objects.")
			_owed = 0.0
			return
		if _one(kind, at, r, level, near, drawn[1]):
			here += 1


# Looks for a spot for one object and places it there.
func _one(kind: String, at: Vector2, r: float, level: float, near: Array, from := "") -> bool:
	var view = dm.view
	var size: float = dm.prop_size.value * _rng.randf_range(0.8, 1.25)
	var half := _half(kind, _solid(kind)) * size
	var why := {}
	for t in TRIES:
		var q := at + Vector2.from_angle(_rng.randf_range(-PI, PI)) * r * sqrt(_rng.randf())
		q = q.snappedf(0.05)  # where dm._scatter_spot() puts it: all tests are of that very spot
		if not view.has_floor(q, level):
			_count(why, "there is no floor at this height.")
			continue
		if mask.on() or AR.has_grounds(from):
			var look = view.floor_spec_at(q, level)
			var ground := str(look.get("t", "")) if look != null else ""
			if not PaintMask.allows(mask.mask(), ground) or not AR.fits(from, ground):
				_count(why, "Ground leaves out the textures here." if not PaintMask.allows(mask.mask(), ground) else "its clutter list isn't for the textures here.")
				continue
		if view.wall_clearance(q, level, maxf(2.0, half)) < half or not _clear_of_rock(q, half):
			_count(why, "the walls are too close for this size.")
			continue
		var pl: Dictionary = dm._scatter_spot(kind, q, size, _rng.randf_range(-PI, PI))
		if pl.is_empty():
			_count(why, "there is no ceiling here to hang it from.")
			continue
		var foot := (float(pl["y"]) if float(pl["y"]) > -INF else _floor_y(q)) + float(pl["h"])
		var top: float = foot + dm._kind_bounds(kind).size.y * size
		if near.any(func(n): return n[2] < top and n[3] > foot and n[0].distance_squared_to(q) < (n[1] + half) * (n[1] + half)):
			_count(why, "other objects are in the way. A smaller Size or a bigger Brush size helps.")
			continue
		var id: int = view.add_prop(kind, pl["x"], pl["z"], pl["rot"], size, dm._new_spec("object"), 0, _rng.randi() & 0x7fffffff, pl["y"],
				dm._block_choice() if mix.is_empty() else -1)
		if id < 0:
			_blame("this object can't be read.")
			return false
		dm._dress_prop(id, pl)
		near.append([q, half, foot, top])
		_placed += 1
		return true
	_why.merge(why)
	for w in why:
		_why[w] = maxi(_why[w], why[w])
	return false


# Its whole foot on one side of a carved cave's walls: the side where the brush began.
func _clear_of_rock(q: Vector2, half: float) -> bool:
	if dm.view.hull.gap(Vector3(q.x, _floor_y(q), q.y), maxf(half, 0.05)) < 0.0:
		return false
	var rock = dm.view.rock
	if rock.is_empty():
		return true
	for i in 9:
		var p := q + (Vector2.from_angle(TAU * i / 8.0) * half if i > 0 else Vector2.ZERO)
		if rock.inside(p, _floor_y(p), 0.0) != _in_cave:
			return false
	return true


func _count(why: Dictionary, text: String) -> void:
	why[text] = why.get(text, 0) + 1


func _blame(text: String) -> void:
	_why[text] = 1000


# Everything of the mix, to tell what was strewn from the rest.
func _kinds() -> Dictionary:
	var out := {}
	if mix.is_empty():
		out[dm._prop_kind()] = true
	for e in mix:
		for k in AR.resolve(e[0]):
			out[k] = true
	return out


func _floor_y(q: Vector2) -> float:
	var y: float = dm.view.terrain_y(q) if absf(dm.view.edit_level) < 0.01 else dm.view.edit_level
	var cave: float = dm.view.hollow.stand(q, y, 0.0, dm.view.hollow.rock.STOREY, false)  # (its floors slope)
	return maxf(y, cave)


func _solid(kind: String) -> Array:
	return Models.foot(kind) if Models.is_kind(kind) else Props.KINDS[kind]["solid"]


# How far from its middle an object keeps others away, at size 1: half as wide as what
# blocks walking; plants that don't block may stand closer.
func _half(kind: String, solid: Array) -> float:
	if solid.size() >= 2:
		return (solid[0] + solid[1]) / 2.0
	var b: Vector3 = dm._kind_bounds(kind).size
	return minf(b.x, b.z) * 0.25
