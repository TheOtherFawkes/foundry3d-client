extends RefCounted

const Models := preload("res://models.gd")

# How far something reaches and whether a target is within it. The distances and
# the words come from the game system's rules (rules-bot "range"): this only
# measures, compares and draws. The rules decide again when it is really used.
# They count in squares; what people read is in metres.
#   range: {bands: [{to: squares, label, ok?, dr?}], sight, tooFar, blocked}, or empty = no limit


# {ok, text} for a target at this distance (squares) with (los) or without a clear line.
# Distances count to a tenth of a square, and line() shows what counted.
static func judge(reach, dist: float, los: bool) -> Dictionary:
	var words := {"ok": true, "text": ""}
	if reach is Dictionary and not (reach as Dictionary).is_empty():
		if bool(reach.get("sight", false)) and not los:
			return {"ok": false, "text": str(reach.get("blocked", ""))}
		var bands: Array = reach.get("bands", [])
		if not bands.is_empty():
			words = {"ok": false, "text": str(reach.get("tooFar", ""))}
		for b in bands:
			if roundf(dist * 10.0) / 10.0 <= float(b.get("to", 0)):
				words = {"ok": bool(b.get("ok", true)), "text": str(b.get("label", ""))}
				break
	return words


# The farthest it can be used from, or 0 when there is no limit.
static func farthest(reach) -> float:
	var far := 0.0
	if reach is Dictionary:
		for b in reach.get("bands", []):
			if bool(b.get("ok", true)):
				far = maxf(far, float(b.get("to", 0)))
	return far


# "Goblin: 4.8 m. Too far (Sword)": dist is in squares, shown in metres at the scene's scale.
static func line(who: String, what: String, dist: float, verdict: Dictionary) -> String:
	return "%s: %s m" % [who, metres(roundf(dist * 10.0) / 10.0)] + ("" if verdict["text"] == "" else ". %s" % verdict["text"]) + ("" if what == "" else " (%s)" % what)


# Squares as metres, without needless zeros: "1.5", "1.65", "12.3".
static func metres(squares: float) -> String:
	var m := squares * Models.SQUARE
	return String.num(m, 2 if m < 9.995 else 1)


static func color(verdict: Dictionary) -> Color:
	return Color(0.6, 1.0, 0.6) if verdict["ok"] else Color(1.0, 0.6, 0.45)


# A thin ring on the ground, set to a size with size_ring().
static func make_ring() -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var mesh := TorusMesh.new()
	mesh.rings = 64
	mesh.ring_segments = 4
	ring.mesh = mesh
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(1.0, 0.3, 0.2, 0.9)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring.material_override = m
	ring.visible = false
	return ring


# Shows the ring around `at`, or hides it when there is no limit to show.
static func size_ring(ring: MeshInstance3D, at: Vector3, far: float, width := 0.05) -> void:
	ring.visible = far > 0.0
	if not ring.visible:
		return
	var mesh := ring.mesh as TorusMesh
	if absf(mesh.outer_radius - far) > 0.005:
		mesh.outer_radius = far
		mesh.inner_radius = maxf(far - width, 0.005)
	ring.position = at + Vector3(0, 0.05, 0)
