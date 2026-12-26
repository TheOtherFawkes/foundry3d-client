extends Node
# Items lying in the scene that move: the GM's "Animation" of an item (rules-bot/placing.js, key "act").
#   "float", "turn"     here
#   "talk", "dance" ... the looping moves of whole_moves.gd, which need no skeleton
#   "clip:<name>"       an animation of the item's own model
# The item's node stays where it lies (the gizmo and the rules know only that); what moves is a node inside it.

const Models := preload("res://models.gd")
const WholeMoves := preload("res://whole_moves.gd")
const OWN := {"float": "Floats", "turn": "Turns slowly"}
const SKIP := ["RESET"]
const PERSON := 1.2            # squares: whole_moves.gd counts for somebody this tall
const TURN_TIME := 8.0         # seconds for once around

var view                       # scene_view.gd
var _live := {}                # prop id -> {pivot, node, act, moves, box, k, t}


# What a kind of object can do: [[id, label], ...], the first is "no animation".
static func choices(kind: String) -> Array:
	var out: Array = [["", "None"]]
	for id in OWN:
		out.append([id, OWN[id]])
	for id in WholeMoves.MOVES:
		if WholeMoves.MOVES[id].has("loop"):
			out.append([id, WholeMoves.MOVES[id]["label"]])
	if Models.is_kind(kind):
		var model := Models.instance(kind)
		for p: AnimationPlayer in model.find_children("*", "AnimationPlayer", true, false):
			for n in p.get_animation_list():
				if not SKIP.has(n):
					out.append(["clip:" + n, "Its own: " + n.get_slice("|", n.get_slice_count("|") - 1).replace("_", " ")])
		model.free()
	return out


func start(id: int, act: String) -> void:
	if act == "" or not view.props.has(id):
		return
	var node: Node3D = view.props[id]["node"]
	if act.begins_with("clip:"):
		for p: AnimationPlayer in node.find_children("*", "AnimationPlayer", true, false):
			var n := act.substr(5)
			if p.has_animation(n):
				p.animation_finished.connect(func(_n): p.play(n))  # (the animation itself belongs to every model of its kind)
				p.play(n)
				p.seek(randf() * p.get_animation(n).length)
				return
		return
	if not OWN.has(act) and not (WholeMoves.MOVES.has(act) and WholeMoves.MOVES[act].has("loop")):
		return
	var pivot := Node3D.new()
	for c in node.get_children():
		node.remove_child(c)
		pivot.add_child(c)
	node.add_child(pivot)
	var box := AABB()
	var first := true
	for q: Vector3 in view.resting.hull(view.props[id]["kind"]):
		box = AABB(q, Vector3.ZERO) if first else box.expand(q)
		first = false
	var moves := WholeMoves.new()
	if not OWN.has(act):
		moves.keep(act)
	_live[id] = {"pivot": pivot, "node": node, "act": act, "moves": moves, "box": box, "t": randf() * TURN_TIME,
			"k": maxf(box.get_longest_axis_size() / PERSON, 0.05)}


func _process(delta: float) -> void:
	for id in _live.keys():
		var e: Dictionary = _live[id]
		if not is_instance_valid(e["pivot"]) or not view.props.has(id) or view.props[id]["node"] != e["node"]:
			_live.erase(id)
			continue
		if not (e["node"] as Node3D).is_visible_in_tree():
			continue
		e["t"] += delta
		var box: AABB = e["box"]
		var mid := box.get_center()
		match e["act"]:
			"float":
				(e["pivot"] as Node3D).position.y = box.size.y * 0.5 + 0.1 * e["k"] * (1.0 + sin(e["t"] * 2.0))
			"turn":
				var b := Basis(Vector3.UP, fmod(e["t"], TURN_TIME) / TURN_TIME * TAU)
				var foot := Vector3(mid.x, 0, mid.z)
				(e["pivot"] as Node3D).transform = Transform3D(b, foot - b * foot)
			_:
				# As somebody of that size would do it.
				var k: float = e["k"]
				e["moves"].step(delta, 0.0, false)
				var x: Transform3D = e["moves"].transform(AABB(box.position / k, box.size / k))
				(e["pivot"] as Node3D).transform = Transform3D(x.basis, x.origin * k)
