extends Node3D
# The GM's blue marker (Scene mode): exactly what a click or drag at the mouse changes,
# at the brush's own size and shape. It is laid over whatever is really there (hills,
# lumps, walls) by looking up what the camera sees at each pixel, so it always follows
# the surface; over empty ground it lies on the flat build level.
# area() asks the same functions as the tools themselves (dm_mode.gd _apply, _paint).

const SceneView := preload("res://scene_view.gd")
const Models := preload("res://models.gd")
const Areas := preload("res://areas.gd")
const Rooms := preload("res://rooms.gd")
const COLOR := Color(0.3, 0.8, 1.0, 0.4)
const Regions := preload("res://regions.gd")
const NEAR := 0.3              # floors: this far above or below the ground still counts as it
const HEIGHTS := 40            # the ground's height is sampled at most this often per side

const COMMON := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, fog_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec4 color : source_color;
varying flat mat4 to_local;
varying flat vec3 span;
varying flat float only_front;
varying flat vec3 facing;
vec3 seen(vec2 uv, mat4 inv_projection, mat4 inv_view) {
	vec4 v = inv_projection * vec4(vec3(uv, textureLod(depth_tex, uv, 0.0).r) * 2.0 - 1.0, 1.0);
	return (inv_view * vec4(v.xyz / v.w, 1.0)).xyz;
}
vec3 normal_at(vec3 p, vec3 eye) {
	vec3 n = normalize(cross(dFdx(p), dFdy(p)));
	return dot(n, eye - p) < 0.0 ? -n : n;
}
"""

const FLOOR_SHADER := COMMON + """
uniform vec4 rect;             // x, z, width, depth in the world
uniform vec2 cells;            // size of the mask in cells
uniform sampler2D mask : filter_nearest, repeat_disable;
uniform sampler2D heights : filter_linear, repeat_disable;
uniform float level;
uniform bool hills;
uniform int look;              // 0 area, 1 round, 2 round and fading out (terrain)
uniform float near;
void vertex() {
	to_local = inverse(MODEL_MATRIX);
	span = vec3(1.0);
	only_front = 0.0;
	facing = vec3(0.0, 1.0, 0.0);
}
bool inside(vec2 q) {
	vec2 uv = (q - rect.xy) / rect.zw;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) {
		return false;
	}
	return look != 0 ? length(uv - 0.5) < 0.5 : textureLod(mask, uv, 0.0).r > 0.5;
}
float ground(vec2 q) {
	return hills ? textureLod(heights, (q - rect.xy) / rect.zw, 0.0).r : level;
}
void fragment() {
	vec3 eye = CAMERA_POSITION_WORLD;
	vec3 p = seen(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	vec3 n = normal_at(p, eye);
	vec3 dir = normalize(p - eye);
	bool ok = inside(p.xz) && abs(p.y - ground(p.xz)) < near && (eye.y < level ? -n.y : n.y) > 0.25;  // (a ceiling is seen from below)
	if (!ok && abs(dir.y) > 0.0001) {
		// Nothing there yet: the flat build level.
		float t = (level - eye.y) / dir.y;
		vec3 q = eye + dir * t;
		if (t > 0.0 && t < distance(p, eye) - 0.02 && inside(q.xz) && abs(ground(q.xz) - level) < 0.02) {
			ok = true;
			p = q;
		}
	}
	if (!ok) {
		discard;
	}
	float e = clamp(distance(p, eye) * 0.003, 0.02, 0.12);  // the edge line, about as thick at any zoom
	bool edge = !inside(p.xz + vec2(e, 0.0)) || !inside(p.xz - vec2(e, 0.0)) || !inside(p.xz + vec2(0.0, e)) || !inside(p.xz - vec2(0.0, e));
	float a = color.a;
	if (look == 2) {
		float f = 1.0 - length((p.xz - rect.xy) / rect.zw - 0.5) * 2.0;
		a = 0.6 * f * f * (3.0 - 2.0 * f);
	}
	ALBEDO = color.rgb;
	ALPHA = edge ? 0.95 : a;
}
"""

const WALL_SHADER := COMMON + """
void vertex() {
	to_local = inverse(MODEL_MATRIX);
	span = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	only_front = INSTANCE_CUSTOM.x;
	facing = normalize(MODEL_MATRIX[2].xyz);
}
void fragment() {
	vec3 eye = CAMERA_POSITION_WORLD;
	vec3 p = seen(SCREEN_UV, INV_PROJECTION_MATRIX, INV_VIEW_MATRIX);
	vec3 q = (to_local * vec4(p, 1.0)).xyz;
	if (any(greaterThan(abs(q), vec3(0.5)))) {
		discard;
	}
	if (only_front > 0.5 && dot(facing, normal_at(p, eye)) < 0.1) {
		discard;
	}
	float e = clamp(distance(p, eye) * 0.003, 0.02, 0.12);
	vec3 left = (0.5 - abs(q)) * span;
	bool edge = left.x < e || left.y < e;
	ALBEDO = color.rgb;
	ALPHA = edge ? 0.95 : color.a;
}
"""

var dm                         # dm_mode.gd
var view
var _floors: Array = []        # MeshInstance3D per level marked
var _walls: MultiMeshInstance3D
var _laid := {}                # what each of them shows: [as from area(), the terrain then]
var _walls_drawn: Array = []
var _prop: Node3D = null       # the object marked
var _overlay: StandardMaterial3D
var _key: Array = []
var _known := {}               # what was worked out for whole walls, rooms and scenes, until something changes
var _known_of: Array = []


func setup(owner_dm) -> void:
	dm = owner_dm
	view = dm.view
	var sh := Shader.new()
	sh.code = WALL_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("color", COLOR)
	m.render_priority = 127
	_walls = MultiMeshInstance3D.new()
	_walls.multimesh = MultiMesh.new()
	_walls.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_walls.multimesh.use_custom_data = true
	_walls.multimesh.mesh = BoxMesh.new()
	_walls.material_override = m
	_walls.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_walls.visible = false
	add_child(_walls)
	_overlay = StandardMaterial3D.new()
	_overlay.albedo_color = COLOR
	_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


func _process(_delta: float) -> void:
	if dm == null:
		return
	var mouse := get_viewport().get_mouse_position()
	if not dm.active or not dm.edit_mode or dm.stamp != null or dm.orbit_button != 0 \
			or get_viewport().gui_get_hovered_control() != null:
		_key = []
		_hide()
		return
	var b = dm.builder
	var key := [mouse, dm.camera.global_transform, dm.tool, dm.brush_spin.value, dm._scope(), dm._floor_mode(), dm.scatter_check.button_pressed,
			dm.ground_tools.state(), dm.smoother.state(), b.roof_mode.selected, view.edit_level, _gen(), view.terrain_rev]
	if key == _key and not (dm.tool == "terrain" and dm.painting != 0):
		return
	_key = key
	if dm.picking_mask() != null:
		_hide()  # the clicks choose textures now
		return
	var what := {}
	dm.smoother.rules(dm.tool, func(): what.merge(area(mouse)))
	_show(what)


# Changes whenever something is built or taken away.
func _gen() -> Array:
	return [view._build_gen, view.rooms.size(), view.ground_gen, view.roofs.size(), view.props.size(), view.walls.size()]


# What a click at this spot of the screen changes:
# {"floors": [{"rect": Rect2, "y": level, and one of
#              "rows": [[row, first, last cell], ...] and "box" (cells) with "g": size, "shapes": [{outer, holes}] with "g", "look": 1 or 2 (round)}],
#  "walls": [[Transform3D of a box whose z faces out, whether only that side counts]], "prop": id, "stairs": which}. {} = nothing.
func area(screen: Vector2) -> Dictionary:
	var y: float = view.edit_level
	if dm.tool == "terrain":
		var p = dm._terrain_point(screen)
		if p == null or y > 0.01:
			return {}
		var at := Vector2(p.x, p.z)
		var mark: Dictionary = dm.ground_tools.terrain_mark(at)
		if mark.has("rect"):
			return {"floors": [{"rect": mark["rect"], "y": 0.0}]} if mark["rect"].has_area() else {}
		if mark.is_empty():
			return {}
		var fades: bool = dm.ground_tools.terrain_list.selected in [dm.ground_tools.RAISE, dm.ground_tools.EQUALIZE]
		return _spot(at, maxf(mark["r"], view.terrain.cell * 0.5), 0.0, 2 if fades else 1)
	if dm.tool == "paint":
		var on = dm._surface_point(screen)
		return _paint_area(screen, on)
	if dm.tool == "smooth":
		var on = dm._surface_point(screen)
		return _smooth_area(screen, on) if on != null else {}
	if dm.tool == "objects":
		if not dm.scatter_check.button_pressed:
			return {}
		var cave = dm._cave_point(screen)
		var on = cave if cave != null else dm._surface_point(screen)
		return _spot(Vector2(on.x, on.z), dm.scatter.reach(), cave.y if cave != null else y, 1) if on != null else {}
	var p = dm._place_point(screen) if dm.tool in ["trigger", "checkpoint", "spawn"] else dm._cave_point(screen) if dm.tool == "hard" else null
	if p != null:
		y = p.y
	else:
		p = dm._surface_point(screen) if dm.tool in ["floor", "hard"] else dm._ground_point(screen)
	if p == null:
		return {}
	var at := Vector2(p.x, p.z)
	match dm.tool:
		"floor":
			if dm._floor_mode() == 1:
				var res := _walled(at, y, false)
				return {} if res["open"] or res["cells"].is_empty() else _cells_or_masked(res, y)
			if dm._floor_mode() == 2:
				if dm.box_from == null:
					return {}
				var r: Rect2 = dm.ground_tools.box_of(Vector2(dm.box_from.x, dm.box_from.z), at)
				if r.has_area() and view.paint_ok.is_valid():
					return _masked([Regions.piece(Rooms.rect(r.position, r.end))], y)
				return {"floors": [{"rect": r, "y": y}]} if r.has_area() else {}
			return _ground_brush(at, y, false)
		"trigger", "hard":
			return _brush(dm._cell_of(p), y)
		"checkpoint":
			return _cells_rect(dm._cell_of(p), 0, 1, y)
		"spawn":
			return _spot(at.snappedf(0.05), 0.4, y, 1)
		"roof":
			if dm.builder.roof_mode.selected == 1:
				return _brush(dm._cell_of(p), 0.0)
			var i: int = view.room_at(at)
			return {} if i < 0 else {"floors": [{"shapes": [{"outer": view.rooms[i]["pts"], "holes": []}], "g": 0.25, "y": y}]}
	return {}


func _brush(c: Vector2i, y: float) -> Dictionary:
	var n: int = maxi(1, roundi(dm.brush_spin.value))
	return _cells_rect(c, -(n - 1) / 2, n, y)  # dm_mode.gd _brush_cells


# The ground brush (dm_ground.gd); on upper levels Paint only paints floors that are there.
func _ground_brush(at: Vector2, y: float, only_floors: bool) -> Dictionary:
	var g = dm.ground_tools
	var part: Array = g.spot(at)
	var box: Rect2 = Regions.box(part)
	if only_floors and y > 0.01:
		var on: Array = []
		for s in view.floor_shapes_at(y):
			if Areas.bbox(s["outer"]).intersects(box):
				on = Regions.add(on, [{"outer": s["outer"], "holes": s["holes"]}])
		part = Regions.common(part, on)
	if view.paint_ok.is_valid() and dm.tool != "smooth":
		return _masked(part, y)
	if only_floors and y > 0.01:
		pass
	elif g.shape_list.selected == 1:
		return {"floors": [{"rect": box, "y": y}]}
	elif not g.on_grid():
		return _spot(at, box.size.x / 2.0, y, 1)
	return {} if part.is_empty() else {"floors": [{"shapes": part, "g": 0.5 if g.on_grid() and y < 0.01 else clampf(box.size.x / 100.0, 0.005, 0.25), "y": y}]}


func _cells_rect(c: Vector2i, lo: int, n: int, y: float) -> Dictionary:
	return {"floors": [{"rect": Rect2(Vector2(c) + Vector2(lo - 0.5, lo - 0.5), Vector2(n, n)), "y": y}]}


func _spot(at: Vector2, r: float, y: float, look: int) -> Dictionary:
	return {"floors": [{"rect": Rect2(at - Vector2(r, r), Vector2(r, r) * 2.0), "y": y, "look": look}]}


# What make() gives, worked out once and not again at every step of the mouse. (_show knows
# by the same object that it is drawn already.)
func _once(key: Array, make: Callable):
	var state: Array = [_gen(), view.terrain_rev, view.edit_level, view.levels_shown, dm.smoother.mask.state() if view.paint_ok.is_valid() else []]
	if state != _known_of:
		_known_of = state
		_known = {}
	if not _known.has(key):
		_known[key] = make.call()
	return _known[key]


# The walled area around p.
func _walled(p: Vector2, y: float, on_floor: bool) -> Dictionary:
	var list: Array = _once(["walled", y, on_floor], func(): return [])
	for res in list:
		if res["cells"].has(Vector2i(floori(p.x / res["g"]), floori(p.y / res["g"]))):
			return res
	var res: Dictionary = view.fill_cells(p, y, on_floor)
	if not res["cells"].is_empty():
		list.append(res)
	return res


# What the mask leaves of an area.
func _masked(part: Array, y: float) -> Dictionary:
	part = view.ground.allowed(part, y)
	if part.is_empty():
		return {}
	var size: Vector2 = Regions.box(part).size
	return {"floors": [{"shapes": part, "g": clampf(maxf(size.x, size.y) / 200.0, 0.005, 0.25), "y": y}]}


func _cells_or_masked(res: Dictionary, y: float) -> Dictionary:
	return _once(["cells", res["box"], res["rows"][0], y], func():
		if not view.paint_ok.is_valid():
			return {"floors": [{"rows": res["rows"], "box": res["box"], "g": res["g"], "y": y}]}
		return _masked(Areas.trace(res["cells"], res["g"]).map(func(s): return Regions.piece(s["outer"], s["holes"])), y))


# Smooth edges: dm_smooth.gd click.
func _smooth_area(screen: Vector2, ground: Vector3) -> Dictionary:
	var target: Dictionary = dm._paint_target(screen, ground, false)
	var reach: int = dm.smoother.reach_list.selected
	var y: float = view.edit_level
	if target.is_empty():
		return {}
	var flight: int = dm.smoother.stairs_at(screen) if reach < 2 else -1
	if flight >= 0:
		return {"stairs": flight}
	if reach < 2 and target["kind"] == "prop":
		return {"prop": target["id"]} if dm.smoother.edges("prop") else {}
	if reach < 2 and target["kind"] == "area-floor":
		var g := Vector2(ground.x, ground.z)
		if reach == 0:
			return _ground_brush(g, y, false)
		var gi: int = view.ground_index_at(g, y)
		if gi >= 0:
			return {"floors": [{"shapes": [view.grounds[gi]], "g": 0.25, "y": y}]}
		for sh in view.ground._rooms_at(y, Rect2(g, Vector2.ZERO).grow(0.01)):
			if Rooms.inside([sh], g):
				return {"floors": [{"shapes": [sh], "g": 0.25, "y": y}]}
		return {}
	var out: Dictionary = _once(["floors"], _all_floors).duplicate() if reach == 2 else {}
	if reach < 2:
		out["walls"] = dm.smoother.wall_edges(target, screen).map(_edge)
		if target["kind"] == "wall":
			return out
	if reach < 2 or view.pieces.size() > 0:
		out["walls"] = out.get("walls", []) + dm.smoother.strips(target).map(func(s):
			if s[2] < 0:
				return _face(s[0], s[1], s[3], s[4])
			var wp: Dictionary = view.wall_parts[s[0]]
			var dir: Vector2 = ((wp["b"] - wp["a"]) as Vector2).normalized()
			return _kit_face(s[0], s[2], wp["a"] + dir * s[3], wp["a"] + dir * s[4])).filter(func(w): return not w.is_empty())
	return out


# An edge along a wall (soft_joins.gd edges_of) as a box.
func _edge(e: Dictionary) -> Array:
	var along: Vector2 = (e["b"] as Vector2) - (e["a"] as Vector2)
	var n: Vector2 = e["n"]
	var deep: float = 0.15 if e["k"] == "corner" else 0.15 + dm.smoother.wide() / 2.0
	var mid: Vector2 = ((e["a"] as Vector2) + (e["b"] as Vector2)) / 2.0 + n * deep / 2.0
	var size := Vector3(along.length(), maxf(e["high"] - e["low"], 0.02), deep)
	return [Transform3D(Basis(Vector3.UP, -along.angle()).scaled_local(size + Vector3.ONE * 0.04), Vector3(mid.x, (e["low"] + e["high"]) / 2.0, mid.y)), false]


# Paint > Surfaces: the same choices as dm_mode.gd _paint.
func _paint_area(screen: Vector2, ground) -> Dictionary:
	var target: Dictionary = dm._paint_target(screen, ground)
	if target.is_empty():
		return {}
	var scope: int = dm._scope()
	var y: float = view.edit_level
	if target["kind"] != "area-floor" and (scope == 0 or target["kind"] in ["prop", "wall"]) and not view.may_paint(target["spec"]):
		return {}  # the mask protects it
	match target["kind"]:
		"prop":
			return {"prop": target["id"]}
		"roof":
			if scope == 3:
				return _once(["roofs"], func(): return {"floors": view._roof_shapes.filter(func(e): return view.may_paint(e[1]["r"]) and view._shown(float(e[1]["y"]))).map(func(e): return _roof(e[0], e[1]))
						+ (view.roofs.values().filter(func(r): return view.may_paint(r["spec"])).map(_roof_square))})
			if not view.may_paint(target["spec"]):
				return {}
			var hit: Dictionary = target["hit"]
			return {"floors": [_roof_square(view.roofs[hit["key"]]) if hit.has("key") else _once(["roof", hit["shape"]], func(): return _roof(hit["shape"], hit["rooms"][0]))]}
		"wall":
			var long: float = 1.0 + SceneView.WALL_THICK
			var basis := Basis(Vector3.UP, 0.0 if target["axis"] == "x" else PI / 2.0)
			return {"walls": [[Transform3D(basis.scaled_local(Vector3(long, SceneView.WALL_HEIGHT, SceneView.WALL_THICK) + Vector3.ONE * 0.06),
					Vector3(target["x"], SceneView.WALL_HEIGHT / 2.0, target["z"])), false]]}
		"area-floor":
			if scope == 3:
				return _once(["floors"], _all_floors)
			var g := Vector2(ground.x, ground.z)
			if scope == 0:
				return _ground_brush(g, y, true)
			var res := _walled(g, y, true)
			if not res["open"] and not res["cells"].is_empty():
				return _cells_or_masked(res, y)
			if not view.may_paint(target["spec"]):
				return {}
			var gi: int = view.ground_index_at(g, y)
			if gi >= 0:
				return {"floors": [{"shapes": [view.grounds[gi]], "g": 0.25, "y": y}]}
			var ri: int = view.room_at(g)
			return {} if ri < 0 else {"floors": [{"shapes": [{"outer": view.rooms[ri]["pts"], "holes": []}], "g": 0.25, "y": y}]}
	var part: int = target["part"]
	var face: int = target["face"]
	var kit: int = target["kit"]
	var out: Array = []
	match scope:
		0 when kit >= 0:
			var s: Array = view.kit_section(part, Vector2(target["point"].x, target["point"].z))
			out.append(_kit_face(part, kit, s[0], s[1]))
		0:
			var t: Vector2 = dm._wall_stretch(target)
			out.append(_face(part, face, t.x, t.y))
		1:
			return _once(["edge", target["edge"], face, kit], func():
				for i in view.wall_parts.size():
					if _same_edge(view.wall_parts[i]["edge"], target["edge"]):
						out.append(_face(i, face) if kit < 0 else _kit_face(i, kit))
				return _faces(out))
		2:
			var side: Vector2 = dm._wall_side(target, screen)
			var res := _walled(Vector2(target["point"].x, target["point"].z) + side * 0.4, y, false)
			if res["open"] or res["cells"].is_empty():
				var owner: Array = view.wall_parts[part]["owner"]
				return _once(["owner", owner, kit == 2], func():
					for i in view.wall_parts.size():
						if view.wall_parts[i]["owner"] == owner:
							out.append_array(_all_faces(i, kit))
					return _faces(out))
			return _once(["around", res["box"], res["rows"][0], kit == 2], func():
				for j in view.walls_around(res["cells"], res["g"], y):
					if view.wall_parts[j[0]].has("run"):
						if kit < 2 or j[1] == 1:
							out.append(_kit_face(j[0], 2 if kit == 2 else j[1]))
					elif kit < 2:
						out.append(_face(j[0], j[1]))
				return _faces(out))
		3:
			return _once(["walls", kit == 2], func():
				for i in view.wall_parts.size():
					out.append_array(_all_faces(i, kit))
				return _faces(out))
	return _faces(out)


func _roof(shape: Dictionary, room: Dictionary) -> Dictionary:
	return {"shapes": [shape], "g": 0.25, "y": float(room["y"]) + float(room["h"])}


func _roof_square(r: Dictionary) -> Dictionary:
	return {"rect": Rect2(r["x"] - 0.5, r["z"] - 0.5, 1.0, 1.0), "y": SceneView.WALL_HEIGHT + SceneView.FLOOR_THICK / 2.0}


static func _faces(list: Array) -> Dictionary:
	return {"walls": list.filter(func(f): return not f.is_empty())}


# All of a wall part; kit 2 = only its base, when it is a village wall.
func _all_faces(i: int, kit: int) -> Array:
	if view.wall_parts[i].has("run"):
		return [_kit_face(i, 2)] if kit == 2 else [_kit_face(i, 0), _kit_face(i, 1)]
	return [] if kit == 2 else [0, 1, 2, 4, 5].map(func(f): return _face(i, f))


# One part (scene_view.gd KIT_PARTS) of a village wall, from a to b (none = all of wall part i).
func _kit_face(i: int, kit: int, a = null, b = null) -> Array:
	var wp: Dictionary = view.wall_parts[i]
	var top: float = view.kit_base_top(i)
	var low := maxf(float(wp["y"]) + float(wp.get("y0", 0.0)), top if kit == 1 else 0.0)
	var high := top if kit == 2 else float(wp["y"]) + float(wp["h"])
	if not view._shown(float(wp["y"])) or high - low < 0.01:
		return []
	var from: Vector2 = wp["a"] if a == null else a
	var to: Vector2 = wp["b"] if b == null else b
	var out: Vector2 = wp["front"] if kit == 0 else -wp["front"]
	var mid := (from + to) / 2.0
	var x := Vector3(to.x - from.x, 0, to.y - from.y)
	var z := Vector3(out.x, 0, out.y)
	# From just under the surface out over the timber.
	return [Transform3D(Basis(x, Vector3.UP * (high - low), z * 0.18), Vector3(mid.x, (low + high) / 2.0, mid.y) + z * 0.13), true]


static func _same_edge(x: Array, y: Array) -> bool:
	return absf(float(x[2]) - float(y[2])) < 0.01 and (((x[0] as Vector2).distance_to(y[0]) < 0.03 and (x[1] as Vector2).distance_to(y[1]) < 0.03) \
			or ((x[0] as Vector2).distance_to(y[1]) < 0.03 and (x[1] as Vector2).distance_to(y[0]) < 0.03))


func _all_floors() -> Dictionary:
	var levels := {}
	for r in view.rooms + view.grounds:
		levels[snappedf(float(r["y"]), 0.01)] = true
	var out: Array = []
	for y in levels:
		if view._shown(y):
			out.append({"shapes": view.floor_shapes_at(y), "g": 0.25, "y": y})
	return {"floors": out}


# A wall part's face (SceneView.FACES) from t0 to t1 along it, as a box.
func _face(i: int, face: int, t0 := 0.0, t1 := INF) -> Array:
	var wp: Dictionary = view.wall_parts[i]
	if wp["t"] == "none" or not view._shown(float(wp["y"])):
		return []
	var a: Vector2 = wp["a"]
	var b: Vector2 = wp["b"]
	var dir := (b - a).normalized()
	b = a + dir * minf(t1, a.distance_to(b))
	a += dir * t0
	var out := Vector2(-dir.y, dir.x)
	if out.dot(wp["front"]) < 0.0:
		out = -out
	if face == 1:
		out = -out
	var low := float(wp["y"]) + float(wp.get("y0", 0.0))
	var high := float(wp["y"]) + float(wp["h"])
	var half: float = SceneView.WALL_THICK / 2.0
	var amp := float(wp.get("amp", 0.0))
	if amp > 0.0:
		# Bumps push a corner outwards, past the wall's own end.
		if t0 <= 0.0 and view._corner_at(wp["a"], dir):
			a -= dir * amp * 1.5
		if t1 >= (wp["a"] as Vector2).distance_to(wp["b"]) and view._corner_at(wp["b"], -dir):
			b += dir * amp * 1.5
	var mid := (a + b) / 2.0
	var centre := Vector3(mid.x, (low + high) / 2.0, mid.y)
	var long := a.distance_to(b)
	var x := Vector3(dir.x, 0, dir.y)
	var z := Vector3(out.x, 0, out.y)
	match face:
		0, 1:
			# From just under the surface out over beams; lumps as in bumpy.gd wall.
			var from := half - 0.06
			var to := half + 0.15
			if amp > 0.0 and wp["owner"][0] == "room":
				from += -amp if face == 0 else amp * 0.6  # near a corner they go sideways too
				to += 0.0 if face == 0 else amp * 1.5
			elif amp > 0.0:
				to += amp * 0.4
			return [Transform3D(Basis(x * long, Vector3.UP * (high - low), z * (to - from)), centre + z * (from + to) / 2.0), true]
		2, 3:
			var up := Vector3.UP if face == 2 else Vector3.DOWN
			return [Transform3D(Basis(x * long, z * (half + amp) * 2.0, up * 0.2), Vector3(mid.x, high if face == 2 else low, mid.y)), true]
		4, 5:
			var along := -x if face == 4 else x
			var end := a if face == 4 else b
			return [Transform3D(Basis(z * (half + amp) * 2.0, Vector3.UP * (high - low), along * 0.2), Vector3(end.x, centre.y, end.y) + along * half), true]
	return []


# ---------------- Drawing ----------------

func _hide() -> void:
	_show({})


func _show(what: Dictionary) -> void:
	var floors: Array = what.get("floors", [])
	for i in maxi(floors.size(), _floors.size()):
		if i >= floors.size():
			_floors[i].visible = false
			continue
		if i >= _floors.size():
			_floors.append(_new_floor())
		var had = _laid.get(i)
		if not _floors[i].visible or had == null or not is_same(had[0], floors[i]) or had[1] != view.terrain_rev:
			_lay(_floors[i], floors[i])
			_laid[i] = [floors[i], view.terrain_rev]
	var walls: Array = what.get("walls", [])
	_walls.visible = not walls.is_empty()
	if not walls.is_empty() and not is_same(walls, _walls_drawn):
		_walls_drawn = walls
		_walls.multimesh.instance_count = walls.size()
		for i in walls.size():
			_walls.multimesh.set_instance_transform(i, walls[i][0])
			_walls.multimesh.set_instance_custom_data(i, Color(1.0 if walls[i][1] else 0.0, 0, 0))
	var node: Node3D = view.props[what["prop"]]["node"] if what.has("prop") else null
	if what.has("stairs") and what["stairs"] < view.built._ramps.size():
		node = view.built._ramps[what["stairs"]][1]
	if not is_instance_valid(_prop):
		_prop = null
	if node != _prop:
		_cover(_prop, null)
		_prop = node
		_cover(_prop, _overlay)


func _cover(node: Node3D, m: Material) -> void:
	if node == null:
		return
	for mi in [node] + node.find_children("*", "MeshInstance3D", true, false):
		if mi is MeshInstance3D and not mi.has_meta("sticker"):
			mi.material_overlay = m


func _new_floor() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sh := Shader.new()
	sh.code = FLOOR_SHADER
	var m := ShaderMaterial.new()
	m.shader = sh
	m.render_priority = 127
	m.set_shader_parameter("color", COLOR)
	mi.material_override = m
	add_child(mi)
	return mi


func _lay(mi: MeshInstance3D, f: Dictionary) -> void:
	var m: ShaderMaterial = mi.material_override
	var y: float = f["y"]
	var rect: Rect2
	if f.has("rect"):
		rect = f["rect"]
		m.set_shader_parameter("mask", null)
	else:
		var g: float = f["g"]
		var bb := Rect2()
		var first := true
		if f.has("rows"):
			bb = Rect2(f["box"])
			first = false
		else:
			for s in f["shapes"]:
				var r: Rect2 = Areas.bbox(s["outer"])
				bb = r if first else bb.merge(r)
				first = false
			while maxf(bb.size.x, bb.size.y) / g > 2000.0:
				g *= 2.0
			bb = Rect2((bb.position / g).floor(), Vector2.ZERO).expand((bb.end / g).ceil())
		if first or bb.size.x < 1.0 or bb.size.y < 1.0:
			mi.visible = false
			return
		var im := Image.create_empty(int(bb.size.x), int(bb.size.y), false, Image.FORMAT_R8)
		var from := Vector2i(bb.position)
		if f.has("rows"):
			for r in f["rows"]:
				im.fill_rect(Rect2i(r[1] - from.x, r[0] - from.y, r[2] - r[1] + 1, 1), Color.WHITE)
		else:
			for s in f["shapes"]:
				_fill(im, s, g, from)
		m.set_shader_parameter("mask", ImageTexture.create_from_image(im))
		rect = Rect2(bb.position * g, bb.size * g)
	m.set_shader_parameter("rect", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))
	m.set_shader_parameter("level", y)
	m.set_shader_parameter("look", int(f.get("look", 0)))
	var low := y
	var high := y
	var hills: bool = y < 0.01 and not (view.terrain.top == 0.0 and view.terrain.bottom == 0.0 and view._terrain_shapes().all(func(sh): return absf(float(sh["y"])) < 0.01))
	m.set_shader_parameter("hills", hills)
	if hills:
		var nx := clampi(ceili(rect.size.x / 0.25) + 1, 2, HEIGHTS)
		var nz := clampi(ceili(rect.size.y / 0.25) + 1, 2, HEIGHTS)
		var im := Image.create_empty(nx, nz, false, Image.FORMAT_RH)
		var houses: Array = view._terrain_shapes().filter(func(sh): return view._shape_box(sh).intersects(rect))
		for j in nz:
			for i in nx:
				# Texel middles: the shader reads between them.
				var at := rect.position + rect.size * Vector2((i + 0.5) / nx, (j + 0.5) / nz)
				var h: float = view.terrain_y(at, houses) if not houses.is_empty() else view.terrain.height_at(at.x, at.y)
				low = minf(low, h)
				high = maxf(high, h)
				im.set_pixel(i, j, Color(h, 0, 0))
		m.set_shader_parameter("heights", ImageTexture.create_from_image(im))
	# Steep or far-sampled ground differs more from its samples.
	var slack := NEAR + (high - low) * maxf(rect.size.x, rect.size.y) / HEIGHTS
	m.set_shader_parameter("near", slack)
	mi.scale = Vector3(rect.size.x, high - low + 2.0 * slack + 0.5, rect.size.y)
	mi.position = Vector3(rect.get_center().x, (low + high) / 2.0, rect.get_center().y)
	mi.visible = true


# Row by row, like areas.gd shape_mask, but straight into the picture.
static func _fill(im: Image, s: Dictionary, g: float, from: Vector2i) -> void:
	var bb: Rect2 = Areas.bbox(s["outer"])
	var rings: Array = [s["outer"]]
	rings.append_array(s.get("holes", s.get("h", [])))
	for j in range(maxi(0, floori(bb.position.y / g) - from.y), mini(im.get_height(), ceili(bb.end.y / g) - from.y)):
		var zc := (j + from.y + 0.5) * g
		var xs: Array = []
		for ring in rings:
			var n: int = ring.size()
			for k in n:
				var a: Vector2 = ring[k]
				var b: Vector2 = ring[(k + 1) % n]
				if (a.y <= zc) != (b.y <= zc):
					xs.append(a.x + (zc - a.y) / (b.y - a.y) * (b.x - a.x))
		xs.sort()
		for k in range(0, xs.size() - 1, 2):
			var i0 := ceili(xs[k] / g - 0.5) - from.x
			var i1 := floori(xs[k + 1] / g - 0.5) - from.x
			if i1 >= i0:
				im.fill_rect(Rect2i(i0, j, i1 - i0 + 1, 1), Color.WHITE)
