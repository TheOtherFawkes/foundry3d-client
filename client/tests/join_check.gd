extends "res://tests/soft_check.gd"
# Checks soft edges where floors, walls, ceilings and objects meet (soft_joins.gd): the tool, the
# setting, the mask, undo, saving and what players get:
#   godot --headless --path client res://tests/join_check.tscn
# SHOTS=<folder> (in a window or under xvfb-run) takes pictures.

const SCENE := {"format": 1, "sky": {"k": "day"}, "textures": [
		{"t": "planks", "s": 1, "r": 0, "c": "ffffff"}, {"t": "bricks", "s": 1, "r": 0, "c": "ffffff"},
		{"t": "plaster", "s": 1, "r": 0, "c": "ffffff"}, {"t": "rock", "s": 1, "r": 0, "c": "ffffff"}, {"t": "dirt", "s": 1, "r": 0, "c": "ffffff"}],
	"rooms": [
		{"p": [[-3, -3], [3, -3], [3, 3], [-3, 3]], "cut": 0, "roof": 1, "f": 0, "w": 1, "r": 2, "h": 2, "b": [0, 1], "g": 0, "y": 0},
		{"p": [[8, -3], [14, -3], [14, 3], [8, 3]], "cut": 0, "roof": 0, "f": 4, "w": 3, "r": 3, "h": 2, "b": [0.3, 1], "g": 0, "y": 0, "st": "plain"},
		{"p": [[-3, -14], [3, -14], [3, -8], [-3, -8]], "cut": 0, "roof": 0, "f": 0, "w": 1, "r": 2, "h": 2, "b": [0, 1], "g": 0, "y": 0, "st": "kit:plaster.brick.frame.on.flat.wood.1.wideflat.none.post.on"}],
	"lines": [{"a": [0, -3], "b": [0, 0], "h": 2, "w": 2, "bump": [0, 1], "g": 0, "y": 0}],
	"pieces": [{"a": [-3, 3], "b": [3, 3], "t": "none", "f": [-1, -1, -1, -1, -1, -1], "y": 0}],
	"walls": [[0, 8, "x", 1]],
	"props": [["crate", -1.5, 1, 0.4, 1, -1], ["rock", -8, 0, 0, 1.5, -1]]}

var v


# The bands of one kind of surface: "wall", "up", "down", "prop".
func bands(on: String) -> Array:
	var out: Array = []
	for r in v.soft_fx.joins._recs.values():
		out.append_array(r["nodes"].filter(func(n): return n.get_meta("join") == on and n.is_inside_tree()))
	return out


# Does a band lie over this spot (its middle triangles)?
func over(on: String, p: Vector3, r := 0.3) -> bool:
	for n in bands(on):
		var pts: PackedVector3Array = n.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for i in range(0, pts.size(), 3):
			var c: Vector3 = n.global_transform * ((pts[i] + pts[i + 1] + pts[i + 2]) / 3.0)
			if c.distance_to(p) < r or Geometry3D.segment_intersects_triangle(p - Vector3.ONE * 0.1, p + Vector3.ONE * 0.1, n.global_transform * pts[i], n.global_transform * pts[i + 1], n.global_transform * pts[i + 2]) != null:
				return true
	return false


func settle() -> void:
	for i in 400:
		await _wait(1)
		if not v.soft_fx.joins.waiting() and v._warm == null:
			return
	ok("the bands get done", false)


func use(kinds: Array, w := 0.5, on := "all") -> void:
	dm.smoother.width.value = w * 1.5
	dm.smoother.edge_list.select(dm.smoother.EDGES.find_custom(func(e): return e[1] == on))
	dm.smoother.reach_list.select(2)
	dm.smoother.rules("smooth", dm.smoother._all.bind(w))
	dm.smoother.rules("smooth", func(): pass)
	await settle()


func look(name: String, at: Vector3, yaw: float, pitch: float, zoom: float) -> void:
	if OS.get_environment("SHOTS") == "":
		return
	dm.focus = at
	dm.cam_yaw = yaw
	dm.cam_pitch = pitch
	dm.zoom = zoom
	dm._update_camera()
	dm.marker.visible = false
	dm.get_children().filter(func(c): return c.get_script() == dm.BuildGrid).map(func(c): c.visible = false)
	await _wait(8)
	dm.marker.visible = false
	dm.get_children().filter(func(c): return c.get_script() == dm.BuildGrid).map(func(c): c.visible = false)
	await _wait(1)
	get_viewport().get_texture().get_image().save_png(OS.get_environment("SHOTS") + "/" + name + ".png")


func _check() -> void:
	v = dm.view
	await _tool("smooth")
	await v.load_data(JSON.parse_string(JSON.stringify(SCENE)))
	await settle()
	var plain := JSON.stringify(v.to_data())
	ok("nothing is soft by itself", v.soft.is_empty() and v.soft_fx.joins._recs.is_empty())
	await use([], 0.5, "foot")
	ok("walls to floor: floor on wall, wall on floor", over("wall", Vector3(-2.95, 0.1, -1)) and over("up", Vector3(-2.8, 0.03, -1)) and bands("down").is_empty(), [bands("wall").size(), bands("up").size()])
	ok("outside too", over("wall", Vector3(-3.05, 0.1, -1)) and over("up", Vector3(-3.2, 0, -1)))
	ok("the rough room", over("wall", Vector3(8.1, 0.1, 0), 0.5) and over("up", Vector3(8.2, 0.05, 0), 0.5))
	ok("the old grid wall", over("wall", Vector3(0, 0.1, 7.95)))
	await use([], 0.5, "corner")
	ok("corners", over("wall", Vector3(-0.05, 1.2, -2.9)) and over("wall", Vector3(-0.1, 1.2, -2.95)))
	ok("same bricks in the corner: nothing", not over("wall", Vector3(-2.95, 1.2, -2.9), 0.1))
	await use([], 0.5, "roof")
	ok("walls to roof", over("down", Vector3(-2.8, 2, -1)) and over("wall", Vector3(-2.95, 1.9, -1)))
	await use([], 0.5, "floor")
	ok("floor to ground", over("up", Vector3(0, 0.03, 2.9)) and over("up", Vector3(0, 0, 3.1)))
	await use([], 0.3, "prop")
	ok("objects", over("prop", Vector3(-8, 0.1, 0), 1.2) and bands("prop").size() == 2, bands("prop").size())
	await look("in", Vector3(0, 0.6, -2), 0.5, 0.45, 2.5)
	await look("out", Vector3(-3, 0.3, 3), -0.6, 0.6, 2.5)
	await look("cave", Vector3(9, 0.3, -2), 0.8, 0.7, 3)
	await look("rock", Vector3(-8, 0.3, 0), 0.4, 0.4, 2)
	v.show_roofs(true)
	await look("roof", Vector3(-1.5, 1.7, -2), 0.6, -0.35, 1.5)
	v.show_roofs(false)
	await look("kit", Vector3(-3, 0.4, -8), -0.6, 0.5, 3)
	await look("kit_in", Vector3(-2, 0.4, -13), 0.6, 0.5, 3)
	await look("grid", Vector3(0, 0.4, 8), 0.5, 0.5, 2)
	# Saved, loaded, players.
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	var count: int = v.soft_fx.joins._recs.size()
	await v.load_data(data)
	await settle()
	ok("saved and loaded", _same(v.to_data(), data) and v.soft_fx.joins._recs.size() == count, [count, v.soft_fx.joins._recs.size()])
	v.apply_data(data, JSON.parse_string(plain))
	await settle()
	ok("a player's change: all sharp again", v.soft_fx.joins._recs.is_empty() and _same(v.to_data(), JSON.parse_string(plain)), v.soft_fx.joins._recs.keys())
	v.apply_data(JSON.parse_string(plain), data)
	await settle()
	ok("and soft", v.soft_fx.joins._recs.size() == count, [count, v.soft_fx.joins._recs.size()])
	# An edit makes only what is near it anew.
	var far = v.soft_fx.joins._recs.keys().filter(func(k): return k is String and k.begins_with("8.00"))[0]
	var was: Array = v.soft_fx.joins._recs[far]["nodes"].duplicate()
	v.paint_part_face(_wall_at(Vector2(-3, 0)), 0, _spec("rock"))
	await settle()
	ok("far bands stay", v.soft_fx.joins._recs.has(far) and v.soft_fx.joins._recs[far]["nodes"] == was)
	# The mask: planks stay whole, the wall takes the whole fade.
	await use([], 0.0)
	v.gm_mask = {"m": 2, "t": ["planks"]}
	v.gm_mask_loaded.emit()
	await use([], 0.5, "foot")
	ok("a protected floor stays whole", not over("up", Vector3(-2.8, 0.03, -1), 0.15) and over("wall", Vector3(-2.95, 0.3, -1)) and over("up", Vector3(-3.2, 0, -1)))
	v.gm_mask = {"m": 0, "t": []}
	v.gm_mask_loaded.emit()
	await use([], 0.0)
	ok("all sharp again", v.soft.is_empty() and v.soft_fx.joins._recs.is_empty(), v.soft)
	# Clicks: a wall's foot with the brush, then the whole wall; an object.
	var s = dm.smoother
	s.width.value = 0.6
	dm.brush_spin.value = 1.5
	s.reach_list.select(0)
	var hit := {"kind": "room-wall", "part": _wall_at(Vector2(3, 0)), "face": 0, "point": Vector3(2.95, 0.1, 0), "edge": []}
	var got: Array = s.wall_edges(hit, Vector2.ZERO)
	ok("brush at the foot of a wall", got.map(func(e): return e["k"]) == ["foot"] and absf(got[0]["a"].distance_to(got[0]["b"]) - 1.5) < 0.01, got)
	s.reach_list.select(1)
	got = s.wall_edges(hit, Vector2.ZERO)
	ok("the whole wall", got.map(func(e): return e["k"]).has("roof") and got.map(func(e): return e["k"]).has("corner"), got)
	dm.cam_pitch = 0.9
	dm.focus = Vector3(-8, 0, 0)
	dm.zoom = 12
	dm._update_camera()
	s.edge_list.select(0)
	# The setting.
	await _tool("paint")
	s.soft_check.button_pressed = true
	dm.scope_list.select(1)
	s.rules("paint", func(): v.set_piece_face([v.wall_parts[_wall_at(Vector2(3, 0))]["edge"]], 0, _spec("rock")))
	await settle()
	ok("Soft edges while painting a wall", over("wall", Vector3(2.95, 0.1, 0)) and over("wall", Vector3(2.95, 1, -2.9)) and not over("wall", Vector3(-2.95, 0.1, 0), 0.2), v.soft)
	s.rules("paint", func(): v.ground.lay([v.Regions.piece(Rooms.rect(Vector2(-3, -3), Vector2(0, 0)))], _spec("sand"), 0.0); v.ground_changed(Rect2(-3, -3, 3, 3)))
	await settle()
	ok("Soft edges while laying a floor", over("wall", Vector3(-2.95, 0.1, -1.5)) and not over("wall", Vector3(-2.95, 0.1, 1.5), 0.2))
