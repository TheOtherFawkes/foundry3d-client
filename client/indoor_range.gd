extends RefCounted
# Furniture inside houses is only drawn when the camera is near (scene_view.gd "indoor"): from afar
# it stands behind walls and roofs, and a town has hundreds of pieces of it. How near depends on
# its size. Not for objects that are "always visible", nor while the GM looks inside (roofs or
# upper levels hidden). Things under the open sky are never left out.

const NEAR := 14.0         # squares: how far off the smallest are drawn ...
const PER_SIZE := 12.0     # ... and this much farther for every square of size
const TALLEST := 3.0       # larger ones are always drawn
const QUIET := 0.6         # seconds without changes, before it is worked out anew
const BUDGET_US := 800     # a frame

var view
var _state := Vector3i(-1, -1, -1)
var _wait := 0
var _left: Array = []
var _on := true


func _init(of) -> void:
	view = of


func work() -> void:
	var now := Vector3i(view.props_moved, view._build_gen, view.props.size())
	var on: bool = view.roofs_visible and view.levels_shown == INF
	if now != _state or on != _on:
		_state = now
		_wait = Time.get_ticks_msec() + (int(QUIET * 1000.0) if on == _on else 0)
		_on = on
		_left = view.props.keys()
	if _left.is_empty() or Time.get_ticks_msec() < _wait:
		return
	var from := Time.get_ticks_usec()
	while not _left.is_empty() and Time.get_ticks_usec() - from < (BUDGET_US if _on else BUDGET_US * 20):
		var o = view.props.get(_left.pop_back())
		if o != null and is_instance_valid(o["node"]):
			_set_range(o["node"], _range(o) if _on else 0.0)


func _range(o: Dictionary) -> float:
	if o.get("far", false):
		return 0.0
	var kind: String = o["kind"]
	if not view.Models.is_kind(kind) or view.Models.is_roof(kind):
		return 0.0
	var half: Array = view.Models.footprint(kind)
	var size: float = maxf(maxf(half[0], half[1]) * 2.0, view.Models.height(kind)) * float(o["size"]) * maxf(1.0, float(o.get("v", 1.0)))
	if size > TALLEST or not _covered(Vector2(o["x"], o["z"]), float(o["y"])):
		return 0.0
	return NEAR + size * PER_SIZE


# In a room with a ceiling, or with a floor above.
func _covered(p: Vector2, y: float) -> bool:
	if not view.Rooms.inside(view.shapes_at(y), p):
		return false
	for e in view._roof_shapes:
		if float(e[1]["y"]) + float(e[1]["h"]) > y + 0.5 and view.Rooms.inside([e[0]], p):
			return true
	for s in view.shapes:
		if float(s["y"]) > y + 0.5 and view.Rooms.inside([s], p):
			return true
	return false


static func _set_range(n: Node, far: float) -> void:
	for g in [n] + n.find_children("*", "GeometryInstance3D", true, false):
		if g is GeometryInstance3D and g.visibility_range_end != far:
			g.visibility_range_end = far
