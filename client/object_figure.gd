extends RefCounted
# A character that looks like an object: any model of the asset library, one of the game's
# own objects, or a model somebody imported as it is. Look key "obj" = the object's kind
# (character_parts.gd); size, turn, tip and lift make it fit. A model with animations of
# its own plays those, the others move as a whole (whole_moves.gd).

const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const Eyes := preload("res://eyes.gd")
const UNIT := 0.45             # avatar.gd MODEL_SCALE: characters are built in these units
const SMALLEST := 0.6          # squares: smaller things start out this long, or nobody would see them
const LARGEST := 2.0           # squares: creature models come in any size; bigger ones start out this big
const FITS := "user://creature_fits.json"
const FIT_KEYS := ["size", "width", "turn", "tip", "lift", "walk", "whole"]

static var material_for: Callable  # set by main (scene_view.gd): the looks of the game's own objects
static var _fits = null        # kind -> how it was last made to fit, on this computer


static func is_object(kind) -> bool:
	return kind is String and (Models.is_kind(kind) or Models.is_import(kind) or Props.KINDS.has(kind))


static func label(kind: String) -> String:
	if Models.is_import(kind):
		var fit = _read().get(kind)
		return str(fit["file"]) if fit is Dictionary and fit.has("file") else "Imported model"
	if Models.Pic.is_pic(kind):
		return Models.Pic.label(kind)
	return kind.get_file().get_basename().replace("_", " ") if Models.is_kind(kind) else Props.label(kind)


# spec: a texture for all of it (scene_view.gd _build_prop does the same for objects), {} = its own look.
static func build(kind: String, spec := {}) -> Node3D:
	var root := Node3D.new()
	var inner: Node3D
	if Props.KINDS.has(kind):
		inner = Props.build(kind, spec, material_for) if material_for.is_valid() else Node3D.new()
	else:
		inner = Models.instance(kind)
		if not spec.is_empty() and material_for.is_valid():
			for mi: MeshInstance3D in inner.find_children("*", "MeshInstance3D", true, false):
				var own: Dictionary = spec.duplicate()  # the scale in the model's own units
				own["s"] = float(own.get("s", 1.0)) / maxf(Models._local_xf(mi, inner).basis.get_scale().x, 0.0001)
				mi.material_override = material_for.call(own, true)
	inner.scale /= UNIT
	inner.position /= UNIT
	root.add_child(inner)
	var box := Models._bounds(root)
	if box.size == Vector3.ZERO:
		box = AABB(Vector3(-0.5, 0, -0.5), Vector3(1, 1, 1))
	root.set_meta("box", box)
	root.set_meta("top", maxf(box.end.y, 0.05))
	root.set_meta("eye_key", "obj:" + kind)
	var y := box.position.y + box.size.y * 0.85
	Eyes.found("obj:" + kind, {"y": y, "at": Vector3(box.get_center().x, y, box.end.z * 0.8), "how": "head", "head_y": 0.0, "top": root.get_meta("top")})
	return root


# ---------------- How a kind was made to fit ----------------

static func _read() -> Dictionary:
	if _fits == null:
		var d = JSON.parse_string(FileAccess.get_file_as_string(FITS)) if FileAccess.file_exists(FITS) else null
		_fits = d if d is Dictionary else {}
	return _fits


# A look for a character of this kind: as it was made to fit the last time.
static func look_for(kind: String) -> Dictionary:
	var out := {"v": 1, "obj": kind, "size": 1.0, "width": 1.0}
	var fit = _read().get(kind)
	if fit is Dictionary:
		for k in FIT_KEYS:
			if fit.has(k) and not (k in ["turn", "tip", "lift"] and is_zero_approx(float(fit[k]))):  # (its kind may have those)
				out[k] = fit[k]
		return out
	var half: Array = Models.footprint(kind) if not Props.KINDS.has(kind) else [0.5, 0.5]
	var longest := maxf(maxf(float(half[0]), float(half[1])) * 2.0, Models.height(kind) if not Props.KINDS.has(kind) else 1.0)
	if longest < SMALLEST:
		out["size"] = snappedf(SMALLEST / maxf(longest, 0.001), 0.01)
	elif longest > LARGEST and Models.is_kind(kind):
		var model := Models.instance(kind)
		if not model.find_children("*", "AnimationPlayer", true, false).is_empty():  # (a tree stays a tree)
			out["size"] = snappedf(LARGEST / longest, 0.01)
		model.free()
	return out


# The models imported on this computer: kinds.
static func imports() -> Array:
	return _read().keys().filter(func(k): return Models.is_import(k) and FileAccess.file_exists(Models.file_path(k)))


# What a kind was called as a file, for the lists.
static func name_import(kind: String, file: String) -> void:
	var look := look_for(kind)
	_read()[kind] = {"file": file}
	remember(look)


static func remember(look: Dictionary) -> void:
	if not look.has("obj"):
		return
	var fit := {}
	var old = _read().get(look["obj"])
	if old is Dictionary and old.has("file"):
		fit["file"] = old["file"]
	for k in FIT_KEYS:
		if look.has(k):
			fit[k] = look[k]
	if old == fit:
		return
	_read()[look["obj"]] = fit
	var f := FileAccess.open(FITS, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_fits, "\t"))
