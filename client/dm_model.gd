extends Node
# A 3D model as the whole scene (scene_model.gd): File > New from 3D model..., and its part of the World
# window in Scene mode: which file, how big, how it is turned, how high it lies. Every change is one undo step.

const CustomModels := preload("res://custom_models.gd")
const SceneModel := preload("res://scene_model.gd")
const Models := preload("res://models.gd")
const FORMATS := ["glb", "gltf", "vrm", "fbx", "obj", "stl"]
const NEAR_GROUND := 1.0       # metres: a model that reaches this far below its own zero has cellar walls or a foundation there

var dm                         # the GM layer
var _pick: Button
var _more: VBoxContainer
var _size: SpinBox
var _turn: SpinBox
var _up: SpinBox
var _text: Label
var _dialog: FileDialog
var _then: Callable            # what is done with the file that is picked
var _task := -1
var _got: Array = []
var _syncing := false
var _axis: OptionButton
var _ask: FileDialog            # an .obj without its picture: which one?
var _look := false              # a new one: the camera goes there once it is built


func build(owner_dm, box: VBoxContainer) -> void:
	dm = owner_dm
	name = "model_ui"
	box.add_child(self)
	_pick = dm._button(dm.builder._row(box, "3D model"), "", func(): _choose(_use))
	_pick.clip_text = true
	_pick.custom_minimum_size = Vector2(150, 28)
	_pick.tooltip_text = "A 3D model from this computer that is the scene, or part of it (.glb is best). Its real shape counts: one walks on its floors, stairs and slopes, and its walls stop bodies, sight and light.\nA newer version of the same model takes the old one's place, size and doors."
	_more = dm._part(box)
	_size = _number("Size (%)", 5.0, 100.0, "100 = as big as it was made, if it was made in metres. Made in feet: 30.48, in inches: 2.54, in centimetres: 1.")
	_size.min_value = 0.01
	_turn = _number("Turn (°)", 15.0, 0.0, "Turns the whole model on the ground.")
	_axis = dm.builder._options(dm.builder._row(_more, "Up axis"), SceneModel.UPS)
	_axis.tooltip_text = "Which way is up in the file. Y is usual (.glb), Z for many .stl and some .obj files. For a model that lies on its side or stands on its head."
	_axis.item_selected.connect(_stand_up)
	_up = _number("Height (m)", 0.1, 0.0, "How far above the ground the model's own ground lies.")
	for s in [_turn, _up]:
		s.allow_lesser = true
	_text = Label.new()
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size.x = 200
	_more.add_child(_text)
	var row: HFlowContainer = dm.builder._row(_more, "")
	dm._button(row, "Find its doors", _find_doors).tooltip_text = "Makes real doors again of all parts of the model that are named \"door\". With one picked, Selection has its lock, name and kind."
	dm._button(row, "Remove model", func():
		dm._inspect_edit("3D model", "world:model gone", func(): view().set_hull({}))
		sync()).tooltip_text = "Takes the model out of the scene. What you built or placed yourself stays."
	view().hull.finished.connect(_shape_done)
	sync()


func view():
	return dm.view


# The model is there, or changed.
func _shape_done() -> void:
	sync()
	if _look and not view().hull.busy():
		_look = false
		dm.look_at_built()


func _number(text: String, arrow: float, usual: float, tip: String) -> SpinBox:
	var s: SpinBox = dm.builder._spin(dm.builder._row(_more, text), 0.0, 1000.0, arrow, usual)
	s.tooltip_text = tip
	s.value_changed.connect(func(_v): _change())
	return s


func sync() -> void:
	if _more == null:
		return
	var hull: SceneModel = view().hull
	var spec: Dictionary = hull.spec
	_pick.text = "Choose a file..." if spec.is_empty() else str(spec["n"]) if str(spec["n"]) != "" else "3D model"
	_more.visible = not spec.is_empty()
	if spec.is_empty():
		return
	var here := hull.is_read()
	_syncing = true
	for s in [_size, _turn, _up]:
		s.editable = here
	_size.value = float(spec["s"]) * 100.0
	_turn.value = float(spec["r"])
	_axis.select(int(spec.get("u", 0)))
	_axis.disabled = not here
	if here:
		_up.value = snappedf((SceneModel.place_of(spec) * _foot(hull.file_box())).y - SceneModel.LIFT, 0.001) * Models.SQUARE
	_syncing = false
	var b := hull.box().size * Models.SQUARE
	_text.text = hull.problem + "." if hull.problem != "" else "Loading ..." if hull.busy() or not here \
			else "%.1f x %.1f m, %.1f m high." % [b.x, b.z, b.y]


# The point it is placed by, in the file's own space: its middle, on its own ground.
static func _foot(b: AABB) -> Vector3:
	var low := b.position.y
	return Vector3(b.get_center().x, 0.0 if low <= 0.05 and low >= -NEAR_GROUND and b.end.y > 0.0 else low, b.get_center().z)


# As big and turned like that, with that point at `at` (squares).
static func _placed(spec: Dictionary, box: AABB, at: Vector3) -> Dictionary:
	var out := spec.merged({"x": 0.0, "y": 0.0, "z": 0.0}, true)
	var p := at - SceneModel.place_of(out) * _foot(box) + Vector3(0, SceneModel.LIFT, 0)
	return out.merged({"x": snappedf(p.x, 0.0001), "y": snappedf(p.y, 0.0001), "z": snappedf(p.z, 0.0001)}, true)


func _change() -> void:
	var hull: SceneModel = view().hull
	if _syncing or not hull.is_read():
		return
	var at := SceneModel.place_of(hull.spec) * _foot(hull.file_box())
	at.y = _up.value / Models.SQUARE
	var now := _placed(hull.spec.merged({"s": _size.value / 100.0, "r": _turn.value}, true), hull.file_box(), at)
	dm._inspect_edit("3D model", "world:model", func(): view().set_hull(now))


# It is read anew that way up, and stands where it stood.
func _stand_up(up: int) -> void:
	var spec: Dictionary = view().hull.spec
	if _task >= 0 or spec.is_empty():
		sync()
		return
	var path := CustomModels.CACHE_DIR.path_join(str(spec["id"]) + ".glb")
	var got := {"id": spec["id"], "name": spec["n"], "u": up}
	_then = _use
	_got = []
	_task = WorkerThreadPool.add_task(func():
		var file := SceneModel._read(path, up)
		_got.append(file if file.has("error") else got.merged({"file": file})))
	set_process(true)


func _find_doors() -> void:
	var n := 0
	dm.undo_mark("Find doors")
	n = view().add_hull_doors()
	dm.undo_commit()
	view().request_rebuild()
	dm._status("%d door%s found in the model." % [n, "" if n == 1 else "s"] if n > 0 else "No more doors: every part of the model that is named \"door\" is one already.")


# ---------------- A file ----------------

# File > New from 3D model...
func new_scene() -> void:
	dm.ask_save(func(): _choose(_begin))


func _begin(got: Dictionary) -> void:
	dm._new_scene()
	_use(got)
	dm._on_save_as()
	dm.save_edit.text = dm._file_name(str(got["name"]))


func _choose(then: Callable) -> void:
	if _task >= 0:
		dm._status("Still reading the last model ...")
		return
	_then = then
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.use_native_dialog = true
		_dialog.title = "Choose a 3D model for the scene"
		_dialog.filters = PackedStringArray(["%s ; 3D models" % ", ".join(FORMATS.map(func(f): return "*." + f)), "* ; All files"])
		_dialog.file_selected.connect(read)
		add_child(_dialog)
	_dialog.popup_centered_ratio(0.6)


func read(path: String, then := Callable(), picture := "") -> void:
	if then.is_valid():
		_then = then
	if not path.get_extension().to_lower() in FORMATS:
		dm._fail_text("3D model", "The game can't open .%s files. Export the model as .glb (glTF Binary) from the program it was made with; .fbx, .obj and .stl work too." % path.get_extension())
		return
	dm._status("Reading %s ... (big files take a while)" % path.get_file())
	_got = []
	_task = WorkerThreadPool.add_task(func(): _got.append(_read(path, picture)))
	set_process(true)


# In the background: keeps the file (custom_models.gd) and reads it.
static func _read(path: String, picture := "") -> Dictionary:
	var kept := CustomModels.keep(path, picture)
	if kept.has("error"):
		return kept
	kept["path"] = path
	kept["name"] = path.get_file().get_basename()
	kept["u"] = 1 if path.get_extension().to_lower() == "stl" else 0  # (as printers and CAD programs have it)
	kept["file"] = SceneModel._read(CustomModels.CACHE_DIR.path_join(kept["id"] + ".glb"), kept["u"])
	if kept["file"].has("error"):
		var wants: Array = CustomModels.wants(CustomModels.CACHE_DIR.path_join(kept["id"] + ".glb"))
		return {"error": "It can't be read." if wants.is_empty() else "It can't be read. It needs %s: export it again without compression." % ", ".join(wants)}
	return kept


func _process(_delta: float) -> void:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	set_process(false)
	var got: Dictionary = _got.pop_back()
	if got.has("error"):
		dm._fail_text("3D model", str(got["error"]))
		return
	if got.get("bare", false):
		_ask_picture(got)
	else:
		_then.call(got)


# Its .mtl file, which says what picture it wears, didn't come along.
func _ask_picture(got: Dictionary) -> void:
	if _ask != null:
		_ask.queue_free()
	_ask = FileDialog.new()
	_ask.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_ask.access = FileDialog.ACCESS_FILESYSTEM
	_ask.use_native_dialog = true
	_ask.title = "%s names no picture that is here. Which one does it wear? (Cancel = none)" % got["name"]
	_ask.current_dir = str(got["path"]).get_base_dir()
	_ask.filters = PackedStringArray(["%s ; Pictures" % ", ".join(CustomModels.PICTURES.map(func(f): return "*." + f))])
	_ask.file_selected.connect(func(p):
		(got["file"]["root"] as Node).free()
		read(got["path"], Callable(), p))
	_ask.canceled.connect(func(): _then.call(got))
	add_child(_ask)
	_ask.popup_centered_ratio(0.6)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


# This file is the scene's model now. In place of another one: where that was, with the doors
# that are called the same.
func _use(got: Dictionary) -> void:
	var hull: SceneModel = view().hull
	var box := SceneModel.box_of(got["file"])
	var spec := {"id": got["id"], "n": got["name"], "s": 1.0, "r": 0.0}
	if got.get("u", 0) > 0:
		spec["u"] = got["u"]
	var at := Vector3.ZERO
	if hull.is_read():
		spec.merge({"s": hull.spec["s"], "r": hull.spec["r"]}, true)
		at = SceneModel.place_of(hull.spec) * _foot(hull.file_box()) - Vector3(0, SceneModel.LIFT, 0)
	spec = _placed(spec, box, at)
	var had := {}
	for info in view().door_info:
		if info.has("m"):
			had[info["m"]] = info
	var old := SceneModel.key_of(hull.spec)
	dm._inspect_edit("3D model", "world:model " + SceneModel.key_of(spec), func():
		view().set_hull(spec)
		hull.give(got["file"])
		if old == SceneModel.key_of(spec):
			return
		view().add_hull_doors()
		for info in view().door_info:
			if had.has(info.get("m")):
				info.merge({"k": had[info["m"]]["k"], "lock": had[info["m"]]["lock"], "name": had[info["m"]]["name"]}, true))
	sync()
	_look = true
	_shape_done()
	var n: int = got["file"]["doors"].size()
	var b := box.size * float(spec["s"])
	dm._status("%s: %.1f x %.1f m, %.1f m high, %s. Size, turn and height: World window." % [got["name"], b.x, b.z, b.y,
			"no part named \"door\"" if n == 0 else "%d door%s" % [n, "" if n == 1 else "s"]])
