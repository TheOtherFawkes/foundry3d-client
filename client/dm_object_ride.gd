extends VBoxContainer
# Selection, Scene mode: "Vehicle or mount" for picked objects. Objects are part of the scene file and can't move,
# be pulled or carry anything, so the rules bot makes a creature of each that looks, stands and is called the same
# (bot.js "object-ride"); the object goes, and the creature is picked, with its settings (vehicle_box.gd).

const Parts := preload("res://character_parts.gd")
const Props := preload("res://props.gd")

var dm
var tick: CheckBox
var wanted: Array = []         # creatures to pick as soon as they are here


func setup(d) -> void:
	dm = d
	process_priority = 1  # after dm_mode.gd has decided whom Selection is about
	tick = CheckBox.new()
	tick.text = "Vehicle or mount"
	tick.focus_mode = Control.FOCUS_NONE
	tick.tooltip_text = "It can be pulled or ridden and carries things, with seats, speed and all the rest, like a creature. It becomes one: it keeps its look, place and name, and moves with Select like other creatures. Undo makes it an object again."
	tick.toggled.connect(func(on: bool):
		if on:
			_make())
	add_child(tick)


func _objects() -> Array:
	return dm.builder._picked_objects().filter(func(id):
		var o: Dictionary = dm.view.props[id]
		return not o.has("laid") and Parts.ObjectFigure.is_object(o["kind"]) and not dm.Models.Pic.is_pic(o["kind"]) and not Props.is_stone(o["kind"]))


func _process(_delta: float) -> void:
	visible = dm.edit_mode and not _objects().is_empty()
	if not wanted.is_empty() and wanted.all(func(i): return dm.enemies.has(i)):
		dm.builder.clear_selection()
		dm._set_selection(wanted)
		wanted = []


# How a creature looks that looks like this object.
func look_of(o: Dictionary) -> Dictionary:
	var tall := float(o.get("v", 1.0))
	var look := {"v": 2, "obj": o["kind"], "size": float(o["size"]) * tall, "width": 1.0 / tall}
	if not (o["spec"] as Dictionary).is_empty():
		look["spec"] = o["spec"]
	return look


func _make() -> void:
	tick.set_pressed_no_signal(false)
	if dm.loaded_scene == "":
		dm._status("Save the scene first: animals and vehicles belong to a saved scene.")
		return
	var list := []
	for id in _objects():
		var o: Dictionary = dm.view.props[id]
		var at: Vector3 = (o["node"] as Node3D).position
		list.append({"u": int(o["u"]), "name": dm._inspect_title(id), "x": at.x, "y": at.y, "z": at.z, "rot": wrapf(float(o["rot"]) + PI, -PI, PI), "look": look_of(o)})
	dm._send_here({"type": "object-ride", "objects": list})


# They are creatures now: the objects go, as one step that Undo takes back.
func made(msg: Dictionary) -> void:
	if str(msg.get("scene", "")) != dm.loaded_scene:
		return
	await dm.standing()
	var ids: Array = msg.get("ids", [])
	dm.undo_mark("Make it a vehicle or mount")
	for u in msg.get("objects", []):
		var id: int = dm.view.prop_by_uid(int(u))
		if id >= 0:
			dm.view.remove_prop(id)
	dm.builder.clear_selection()
	dm.undo_commit()
	if not dm.undo_stack.is_empty():
		dm.undo_stack.back()["ride"] = ids
	wanted = ids
