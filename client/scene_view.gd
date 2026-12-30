extends Node3D
# The 3D scene everyone sees: floor tiles and walls on the grid.
# The DM layer edits it; players get it from the rules bot (scene delivery).
#
# Grid squares are centred on whole Godot units, so a wall sits on the edge between
# two squares. The world is ground everywhere (terrain.gd, terrain_sheet.gd).
# Scene file: {"format":1, "walls":[[x,z,"x"|"z"],...],
#              "effects":[[x,z,kind,facing,group,height],...]}  (height: missing = on the ground)
# where axis "x" means the wall runs along X. Effects (fire, smoke, waterfall,
# sparkles) sit on a square; facing turns them (a waterfall's back is at -Z).
# Textures and objects (step 9) add, all optional so older files still load:
#   "textures": [{"t":id, "s":scale, "r":turns, "c":"rrggbb"}, ...]  (a palette)
#   a wall [x,z,axis,i] uses palette entry i (none = plain);
#   "props": [[kind, x, z, facing, size, i], ...]  objects from props.gd,
#   anywhere (not on the grid), i = palette entry or -1 for their own look.
#   "water": [{"p", "h", "y", "c"}, ...]  sheets of water in hollows of the terrain, see water.gd.
#   "rock": {"blocks", "w", "f", "open"}  caves dug out of solid rock, see carved.gd.
#   "stickers": [{t, p, n, r, w, h, ...}]  pictures on any surface, see stickers.gd.
# Shape rooms, roofs and sky (step 7), also optional:
#   "rooms": [{"p": [[x,z],...], "cut": 0|1, "roof": 0|1, "f": i, "w": i, "r": i,
#              "h": wall height, "b": [bumpiness 0-1, bump size], "g": group}, ...]
#            drawn in order; overlapping rooms merge and only the merged
#            outline gets walls (rooms.gd). cut = takes floor away. f/w/r =
#            floor, wall and roof textures (palette entries, -1 = plain).
#   "lines": [{"a": [x,z], "b": [x,z], "h": height, "w": i, "bump": [..], "g": group}, ...]
#            straight walls at any angle
#            rooms and lines with a kit wall style ("st": "kit:..."): kf / kb = the GM's own
#            texture on its face (both sides) and base, missing = the kit's own; a piece's
#            k [inside, outside, base] does the same for that stretch (-1 = as the wall, -2 = the kit's own)
#   "doors": [[x,z], ...]   gaps in room and line walls; [x,z,kind,locked,"name"]
#                           kind 0 = open doorway, 1 = door, 2 = hidden door
#   props gain [.., i, group, seed]: locked groups, and the shape of generated plants
#   props kind "asset:<library>/<path>": a model from the asset library (models.gd)
#   props [.., y, name, block]: block 1 / 0 = stops walking or not (missing = the kind's own)
#   "roofs": [[x,z,i], ...] roof squares
#   "grounds": [{"p": outline, "h": holes, "f": i, "y": level, "u": 0|1}, ...] ground.gd
#   "base":  what the world's ground is where nothing else lies (palette entry, -1 = plain);
#            missing = grass
#   "terrain": the ground's heights (terrain.gd); missing = flat
#   "soft":  [{"p": outline, "h": holes, "y": level, "w": width, "mask": as below, "k": of which edges}, ...] soft_edges.gd
#   "mask":  {"m": 0 off | 1 only | 2 never, "t": [texture ids]} the GM's mask (paint_mask.gd)
#   (older files: "floors": [[x,z,i],...] squares of ground, read as "grounds")
#   "sky", "distance": the sky, draw distance and landscape on the horizon, see scene_sky.gd
#   "propLights": [[kind, bright, dim, "rrggbb", height, brightness %], ...] objects that give
#           another light than usual; [kind] = none (asset_roles.gd)
#   "fog":   distance fog and drifting mist (scene_fog.gd); missing = never had any
#   "weather": rain or snow (scene_weather.gd); missing = never had any
#   "travel": the road of a travel scene ("path" = palette entry), see road.gd; missing = none

const SceneFx := preload("res://scene_fx.gd")
const SceneFog := preload("res://scene_fog.gd")
const SceneSky := preload("res://scene_sky.gd")
const SceneWeather := preload("res://scene_weather.gd")
const Road := preload("res://road.gd")
const WorldClock := preload("res://world_clock.gd")
const Stickers := preload("res://stickers.gd")
const HardGround := preload("res://hard_ground.gd")
const WALL_HEIGHT := 2.0
const WALL_THICK := 0.1
const FLOOR_THICK := 0.05
const SCENE_FORMAT := 1
const Effects := preload("res://effects.gd")
const Textures := preload("res://textures.gd")
const Props := preload("res://props.gd")
const AR := preload("res://asset_roles.gd")
const SceneWarm := preload("res://scene_warm.gd")
const Models := preload("res://models.gd")
const Rooms := preload("res://rooms.gd")
const RoomBuild := preload("res://room_build.gd")
const Bumpy := preload("res://bumpy.gd")
const Footing := preload("res://footing.gd")
const Resting := preload("res://resting.gd")
const Areas := preload("res://areas.gd")
const Terrain := preload("res://terrain.gd")
const TerrainSheet := preload("res://terrain_sheet.gd")
const Regions := preload("res://regions.gd")
const Ground := preload("res://ground.gd")
const IndoorRange := preload("res://indoor_range.gd")
const KitBatch := preload("res://kit_batch.gd")
const Water := preload("res://water.gd")
const SceneModel := preload("res://scene_model.gd")
const Hollow := preload("res://hollow.gd")
const Carved := preload("res://carved.gd")
const SoftEdges := preload("res://soft_edges.gd")
const Stairs := preload("res://stairs.gd")
const MAX_LINES := 1000000000  # these counts have no limit
const MAX_ROOMS := 1000000000
const MAX_DOORS := 1000000000
const MAX_PROPS := 1000000000
const MAX_PALETTE := 1000000000  # different textures (with scale, turn and tint) in one scene
# Wall styles (rooms and line walls, key "st"): extra shapes on plain walls.
const WALL_STYLES := {"plain": "No kit (plain walls)", "arch": "Arched doorways", "framed": "Timber frame",
		"battlement": "Battlements", "pillars": "Pillars", "kit_plaster": "Village plaster kit",
		"kit_plaster_arch": "Village plaster kit (arched)", "kit_brick": "Village brick kit",
		"kit_brick_arch": "Village brick kit (arched)"}

var walls := {}                # "x,z,axis" -> {node, x, z, axis, spec}
var props := {}                # id -> {node, kind, x, z, rot, size, spec}
var next_prop := 1
var prop_ids: Array = []       # the ids of the scene data's objects, in its order (-1 = not built): apply_data
var tex: Textures              # textures (main sets its server and cookie)
var _mats := {}                # spec key (+ "|local") -> material
var _waiting := {}             # file texture id -> [[material, turns]] until it downloads
var effects := {}              # effect_key() -> {node, x, z, kind, rot, g, y (0 = on the ground storey's ground)}
var rooms: Array = []          # [{pts: PackedVector2Array, cut, roof, f, w, r}] (specs)
var doors: Array = []          # [Vector2] gaps in room and line walls
var door_info: Array = []      # per door: {k: "gap"|"door"|"hidden", lock: bool, name: String}
var door_open := {}            # door key -> true while open (runtime, from the rules bot)
var door_locks := {}           # door key -> locked or not, where a script changed it (runtime, from the rules bot)
var _door_nodes := {}          # door key -> hinge Node3D (turns when the door opens)
var _seg_door: Array = []      # per collision segment: the door key it belongs to, or ""
const DOOR_KINDS := {"gap": "Open doorway", "door": "Door", "hidden": "Hidden door (looks like wall)"}
var lines: Array = []          # [{a, b: Vector2, h, w: spec, b2: bump, g}] straight walls
var roofs := {}                # "x,z" -> {node, x, z, spec}: roof squares over the grid
var clock := WorldClock.new()      # the world's time, for scenes that follow it (sky "c")
var sky := {"k": "dark"}
var distance: Dictionary = SceneSky.DEFAULTS.duplicate()  # draw distance, landscape on the horizon
var lighting := {"on": 0, "amb": 0}  # scene lighting (scene_fx.gd); off = evenly lit
var lights: Array = []         # [{x, z, y, b, d, c, neg, on}] light and darkness sources
var sounds: Array = []         # [{x, z, y, s, r, v, on}] sound sources
var water: Water              # water.gd: the sheets of water
var rock: Carved              # carved.gd: caves dug out of solid rock
var hull: SceneModel           # a 3D model that is the scene
var hollow: Hollow             # both of them together: ask this one
var stickers: Array = []       # pictures lying on surfaces, later ones on top (stickers.gd)
var sticker_fx                 # stickers.gd: cuts and draws them
var hard: HardGround           # difficult ground: areas that use up more movement
var fog := {}                  # the scene's fog (scene_fog.gd DEFAULTS); {} = never set
var weather := {}              # the scene's own weather (scene_weather.gd DEFAULTS); {} = never set
var weather_over = null        # what a script or the GM made of it during play, null = nothing
signal vol_changed
# How loud music, ambience (rain and placed sounds too) and effects are in this scene, 0 to 1, on
# top of all other volumes (settings.gd): {"music", "ambience", "effects"}, missing = 1.
var vol := {}:
	set(v):
		vol = v
		vol_changed.emit()
var mix = null                 # the scene's own music and ambience: [{id, s, n, l, v, loop} or {p, n, l} for a whole playlist] (sound_mixer.gd), null = none
var combat = null              # the scene's own combat music: {mode, list: [{id, s, n, v}]} (sound_mixer.gd), null = the world's
var fx                         # scene_fx.gd: draws lights and plays sounds
var spawn = null               # Vector3 where players start (DM Spawn point tool), or null
# Ground areas: floor without walls (grass, paths, painted patches), laid with ground.gd.
# [{outer: PackedVector2Array, holes: [..], f: spec, y: level, u: under}]
# u = true: the ground outside, hidden where a room has its floor. u = false:
# painted on rooms' floors (in older scenes also outside). Later ones cover earlier ones.
var grounds: Array = []
const WORLD_GROUND := {"t": "grass", "s": 1.0, "r": 0, "c": "ffffff"}
var base := WORLD_GROUND       # what the world is made of where nothing else lies; {} = plain
var travel := {}                # the road of a travel scene (road.gd), {} = none
var road: Road
var ground: Ground             # lays and erases ground areas
var soft: Array = []           # where the edges between two textures fade: [{outer, holes, y, w, mask, k}] (soft_edges.gd)
var soft_props := {}           # ids of objects the ground climbs up on (set_prop_soft)
var soft_fx: SoftEdges         # draws those, on the ground, floors and walls
var gm_mask := {}              # which textures the GM's tools may change: {m: 0 off, 1 only, 2 never, t: ids} (paint_mask.gd), {} = none
signal gm_mask_loaded             # another scene, or an undone step: it may be another one
# While a GM's tool paints, lays or erases (dm_ground.gd): which textures it may change
# (func(spec) -> bool; none = all), and how soft the edges it makes are (0 = hard, -1 = leaves them as they are).
var paint_ok := Callable()
var paint_soft := -1.0
var terrain: Terrain           # the heights of the ground storey (terrain.gd); flat at 0 in the beginning
var sheet: TerrainSheet        # draws the ground storey's ground
var _ground_root: Node3D       # its meshes; they stay when rooms are built anew
var _cutting := {}             # index in shapes -> true: buildings standing on the terrain (it is cut away there)
var shapes_known := 0         # changes when an object's picture came, so its size is known now
var terrain_rev := 0           # changes with every change of the heights
var cutting_gen := 0           # changes when _cutting does while shaping
var _upper_grounds: Array = [] # meshes of the ground areas on upper levels
var _upper_list: Array = []    # those areas
var ground_gen := 0            # changes with the ground areas (_build_gen too, when one on an upper level did)
var _filled_ramps := {}        # index in ramps -> its mesh (reaches down to the ground)
var _door_gaps: Array = []     # [[a, b, y]] doorway openings (the Fill tool treats them as closed)
var moving_rooms := false      # rooms or walls are being dragged (dm_builder.gd)
var resting: Resting            # how things lie on floors, walls and ceilings, as the GM set it
var footing: Footing            # the ground as it is seen: feet, cameras and objects on it
var built: RoomBuild          # which part of it stands, so that a change makes only what it touches anew
var _unit: RoomBuild.Unit     # the wall being built: what is put in the scene belongs to it
var _corner_dirs := {}         # "x,z@y" -> [directions of walls ending there] (box walls stretch only into corners)
var _door_claimed := {}        # door index -> true once a wall edge built it (two walls on one spot share it)
var _kit_door_ends: Array = [] # [[point, level, the way the wall goes on]] at door gaps (a kit door piece reaches past them)
var _kit_posts := {}           # corner key -> true: kit corner posts built this rebuild
var shapes: Array = []         # merged rooms (rooms.gd), rebuilt on every change
var segments: Array = []       # solid room walls (they stop walking) as [[Vector2, Vector2], ...]
var windows: Array = []        # kit windows: [{p: Vector2, y: level, ws: "window.shutters"}], one per kit wall section
var pieces: Array = []         # wall pieces: [{a, b, t: type, f: [6 specs]}] (whole edges of rooms or line walls)
var wall_parts: Array = []     # every wall drawn (or marked for the DM): {a, b, y, h, owner, edge, piece, t, front}
var marks_visible := false     # the DM's marks on removed, phantom, invisible, glass walls
# Levels (height): rooms, line walls, doors, pieces and objects stand at a height
# "y" (metres; one grid square = one metre). Ramps and stairs join levels.
var edit_level := 0.0          # the DM builds on this level (new things get this y)
var levels_shown := INF        # the DM hides levels above this one to look inside
var ramps: Array = []          # [{a, b: Vector2, w: width, y0, y1, k: "ramp"|"stairs"|"spiral", s: spec, fill: solid down to the floor, else floating (stairs.gd)}]
const RAMP_KINDS := ["ramp", "stairs", "spiral"]  # spiral: a = centre, |b - a| = radius, one full turn from b's side
var _seg_y: Array = []         # per collision segment: its base height
var _build_y := 0.0            # the level being built (rebuild_rooms)
var _cur_root: Node3D          # where the level being built puts its meshes
const STEP_UP := 0.45          # how high a step a body climbs without a ramp
const BODY_HEIGHT := 1.7
const HEAD_ROOM := 1.3         # a body walks under floating stairs where they are this high above its feet
const MAX_RAMPS := 1000000000
const MAX_LEVEL := 1000000000.0  # no limit
const WALL_TYPES := {"wall": "Wall", "none": "Opening (no wall)", "window": "Window", "glass": "Glass",
		"force": "Force field", "phantom": "Phantom (walk through)", "invisible": "Invisible (blocks)"}
const FACES := ["Front", "Back", "Top", "Bottom", "Start", "End"]  # front = the floor side
# What can be painted on a kit wall (models.gd kit_piece): each side of its face, and the strip at its foot.
const KIT_PARTS := ["Inside", "Outside", "Base"]
const KIT_OWN := {"own": 1}      # in a piece's "k": the kit's own look, whatever the wall has
const MAX_PIECES := 1000000000
const MAX_WINDOWS := 1000000000
var _seg_boxes: Array = []     # per segment: [centre, half length, dir] for collision
var _seg_height: Array = []    # per segment: wall height
var _seg_room: Array = []      # per segment: ["room", i] (merged shape's first room) or ["line", i]
var batch: KitBatch           # draws the pieces of kit walls together
var indoor: IndoorRange       # furniture in houses is drawn only from near
var _room_root: Node3D         # floors, walls and roofs of the rooms
var roofs_visible := true      # the DM hides roofs to see inside
var eye_y := INF               # how high the GM's camera is: ceilings above it show all the same (look_from)
var env: Environment           # set by main: for the sky
var sun: DirectionalLight3D    # set by main
var roof_mesh: BoxMesh

var wall_mesh_x: BoxMesh       # runs along X (sits on a north/south edge)
var wall_mesh_z: BoxMesh       # runs along Z (sits on an east/west edge)
var floor_mat: StandardMaterial3D
var wall_mat: StandardMaterial3D


func _init() -> void:
	wall_mesh_x = BoxMesh.new()
	wall_mesh_x.size = Vector3(1 + WALL_THICK, WALL_HEIGHT, WALL_THICK)
	wall_mesh_z = BoxMesh.new()
	wall_mesh_z.size = Vector3(WALL_THICK, WALL_HEIGHT, 1 + WALL_THICK)
	floor_mat = StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.45, 0.38, 0.3)
	wall_mat = StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.62, 0.6, 0.56)
	roof_mesh = BoxMesh.new()
	roof_mesh.size = Vector3(1, FLOOR_THICK, 1)
	built = RoomBuild.new(self)
	footing = Footing.new(self)
	resting = Resting.new(self)
	item_moves = preload("res://item_moves.gd").new()
	item_moves.view = self
	add_child(item_moves)
	_room_root = Node3D.new()
	add_child(_room_root)
	_ground_root = Node3D.new()
	_room_root.add_child(_ground_root)
	ground = Ground.new()
	ground.view = self
	soft_fx = SoftEdges.new(self)
	batch = KitBatch.new(self)
	indoor = IndoorRange.new(self)
	soft_fx.ground.parent = _ground_root
	terrain = Terrain.new()
	terrain.setup(Rect2(), 1.0)
	_cur_root = _room_root
	tex = Textures.new()
	add_child(tex)
	Models.Pic.tex = tex
	tex.texture_loaded.connect(_on_texture_loaded)
	fx = SceneFx.new()
	fx.view = self
	add_child(fx)
	road = Road.new()
	road.view = self
	add_child(road)
	water = Water.new()
	water.setup(self)
	add_child(water)
	rock = Carved.new()
	rock.setup(self)
	add_child(rock)
	hull = SceneModel.new()
	hull.setup(self)
	hull.finished.connect(_on_hull)
	add_child(hull)
	hollow = Hollow.new(rock, hull)
	sticker_fx = Stickers.new()
	sticker_fx.view = self
	add_child(sticker_fx)
	hard = HardGround.new()
	add_child(hard)


func _ready() -> void:
	rebuild_rooms()  # the ground is there from the start


func clear() -> void:
	_load_gen += 1
	_end_load()
	if _warm != null:
		_warm.stop()
		_warm = null
	sticker_fx.clear()
	water.clear()
	rock.clear()
	hull.clear()
	spawn = null
	lighting = {"on": 0, "amb": 0}
	lights = []
	sounds = []
	vol = {}
	mix = null
	combat = null
	if fx != null:
		fx.dirty = true
	for w in walls.values():
		(w["node"] as Node).queue_free()
	for e in effects.values():
		(e["node"] as Node).queue_free()
	for o in props.values():
		(o["node"] as Node).queue_free()
	for r in roofs.values():
		(r["node"] as Node).queue_free()
	roofs.clear()
	rooms.clear()
	grounds.clear()
	soft = []
	soft_props = {}
	soft_fx.clear()
	_load_mask({})
	base = WORLD_GROUND
	travel = {}
	road.clear()
	_replace_terrain(null)
	doors.clear()
	door_info.clear()
	lines.clear()
	pieces.clear()
	windows.clear()
	ramps.clear()
	# A new scene builds its own materials: the old ones (and the textures only
	# they used) are let go.
	_mats.clear()
	_fogged.clear()
	_waiting.clear()
	walls.clear()
	effects.clear()
	props.clear()
	_stones.clear()
	_stone_todo = []
	rebuild_rooms()
	distance = SceneSky.DEFAULTS.duplicate()
	set_sky({"k": "dark"})
	set_fog({})
	set_weather({})
	if fx != null:
		fx.weather.forget()


func to_data() -> Dictionary:
	var palette := []
	var index := {}  # spec key -> palette index
	var pal := func(spec: Dictionary) -> int:
		if spec.is_empty():
			return -1
		var k := Textures.spec_key(spec)
		if not index.has(k):
			if palette.size() >= MAX_PALETTE:
				return -1
			index[k] = palette.size()
			palette.append(spec.duplicate())
		return index[k]
	var w := []
	for v in walls.values():
		var i: int = pal.call(v["spec"])
		w.append([v["x"], v["z"], v["axis"]] if i < 0 else [v["x"], v["z"], v["axis"], i])
	var e := []
	for v in effects.values():
		e.append([v["x"], v["z"], v["kind"], snappedf(v["rot"], 0.00001)])
		if int(v.get("g", 0)) > 0 or v["y"] != 0.0:
			e[-1].append(int(v.get("g", 0)))
		if v["y"] != 0.0:
			e[-1].append(v["y"])
	var parents := {}  # persistent ids that something is attached to
	for v in props.values():
		if int(v.get("p", 0)) != 0:
			parents[int(v["p"])] = true
	for s in stickers:
		parents[int(s["u"])] = true  # the object a sticker is on keeps its number
	var o := []
	for v in props.values():
		if v.has("world"):
			continue  # placed by a script or laid loot while the scene is shown: not part of the scene
		var oa := [v["kind"], snappedf(v["x"], 0.01), snappedf(v["z"], 0.01), snappedf(v["rot"], 0.00001),
				snappedf(v["size"], 0.01), pal.call(v["spec"]), v["g"], v["seed"], -1.0 if v.get("t", false) else saved_level(v["y"])]
		var blk := int(v.get("b", -1))
		var hh := snappedf(float(v.get("h", 0.0)), 0.01)  # above its floor
		var tx := snappedf(float(v.get("rx", 0.0)), 0.00001)  # tilt (on walls, ceilings)
		var tz := snappedf(float(v.get("rz", 0.0)), 0.00001)
		var tilt := tx != 0.0 or tz != 0.0
		var pu := int(v.get("p", 0))
		var link := pu != 0 or parents.has(int(v.get("u", 0)))  # attached, or something is attached to it
		var mnt := str(v.get("m", ""))  # an overridden mount side ("" = the kind's own, not saved)
		var tall := snappedf(float(v.get("v", 1.0)), 0.001)  # stretched in height
		var far := 1 if v.get("far", false) else 0  # always visible: no draw distance
		var se := snappedf(float(v.get("se", 0.0)), 0.001)  # how far the ground climbs up on it (soft_joins.gd)
		var sit := int(v.get("sit", 0))  # how it stands on uneven ground (footing.gd)
		var like := int(v.get("as", 0))  # floor, wall or ceiling for what is put on it (resting.gd)
		var plain: bool = v.get("ns", false)  # casts no shadow
		var last := like != 0 or plain
		var more := link or mnt != "" or tall != 1.0 or far == 1 or se > 0.0 or sit != 0 or last
		if str(v.get("name", "")) != "" or blk >= 0 or hh != 0.0 or tilt or more:
			oa.append(str(v.get("name", "")))
		if blk >= 0 or hh != 0.0 or tilt or more:
			oa.append(blk)
		if hh != 0.0 or tilt or more:
			oa.append(hh)
		if tilt or more:
			oa.append(tx)
			oa.append(tz)
		if more:
			oa.append(int(v["u"]) if link else 0)
			oa.append(pu)
		if mnt != "" or tall != 1.0 or far == 1 or se > 0.0 or sit != 0 or last:
			oa.append(mnt)
		if tall != 1.0 or far == 1 or se > 0.0 or sit != 0 or last:
			oa.append(tall)
		if far == 1 or se > 0.0 or sit != 0 or last:
			oa.append(far)
			if v.get("fa", 0.0) > 0.0 or se > 0.0 or sit != 0 or last:
				oa.append(v.get("fa", 0.0))
		if se > 0.0 or sit != 0 or last:
			oa.append(se)
		if sit != 0 or last:
			oa.append(sit)
		if last:
			oa.append(like)
		if plain:
			oa.append(1)
		o.append(oa)
	var rm := []
	for r in rooms:
		var pts := []
		for q in r["pts"]:
			pts.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		rm.append({"p": pts, "cut": 1 if r["cut"] else 0, "roof": 1 if r["roof"] else 0,
				"f": pal.call(r["f"]), "w": pal.call(r["w"]), "r": pal.call(r["r"]),
				"h": snappedf(r["h"], 0.01), "b": [snappedf(r["b"][0], 0.01), snappedf(r["b"][1], 0.01)], "g": r["g"],
				"y": snappedf(r["y"], 0.01)})
		if str(r.get("st", "plain")) != "plain":
			rm[-1]["st"] = r["st"]
		for k in ["kf", "kb"]:
			if not r.get(k, {}).is_empty():
				rm[-1][k] = pal.call(r[k])
		if r.has("sd"):
			rm[-1]["sd"] = [snappedf(r["sd"].x, 0.01), snappedf(r["sd"].y, 0.01)]
	var ln := []
	for l in lines:
		ln.append({"a": [snappedf(l["a"].x, 0.01), snappedf(l["a"].y, 0.01)], "b": [snappedf(l["b"].x, 0.01), snappedf(l["b"].y, 0.01)],
				"h": snappedf(l["h"], 0.01), "w": pal.call(l["w"]), "bump": [snappedf(l["b2"][0], 0.01), snappedf(l["b2"][1], 0.01)], "g": l["g"],
				"y": snappedf(l["y"], 0.01)})
		if str(l.get("st", "plain")) != "plain":
			ln[-1]["st"] = l["st"]
		for k in ["kf", "kb"]:
			if not l.get(k, {}).is_empty():
				ln[-1][k] = pal.call(l[k])
	var d := []
	for i in doors.size():
		var q: Vector2 = doors[i]
		var di: Dictionary = door_info[i]
		if di["k"] == "gap" and not di.has("m") and not di["lock"] and di["name"] == "" and di["y"] == 0.0 and str(di.get("kd", "")) == "":
			d.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		else:
			d.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01), ["gap", "door", "hidden"].find(di["k"]), 1 if di["lock"] else 0, di["name"],
					snappedf(di["y"], 0.01)])
			if str(di.get("kd", "")) != "" or di.has("m"):
				d[-1].append(str(di.get("kd", "")))
			if di.has("m"):
				d[-1].append(di["m"])
	var pc := []
	for v in pieces:
		var faces := []
		for fs in v["f"]:
			faces.append(pal.call(fs))
		pc.append({"a": [snappedf(v["a"].x, 0.01), snappedf(v["a"].y, 0.01)], "b": [snappedf(v["b"].x, 0.01), snappedf(v["b"].y, 0.01)],
				"t": v["t"], "f": faces, "y": snappedf(v["y"], 0.01)})
		for k in ["lb", "sb", "vb"]:
			if v.has(k):
				pc[-1][k] = v[k]
		if str(v.get("ws", "")) != "":
			pc[-1]["ws"] = v["ws"]
		if v.has("s"):
			pc[-1]["s"] = v["s"].map(func(x): return snappedf(x, 0.01))
		if v.has("e"):
			pc[-1]["e"] = v["e"].duplicate()
		if v.has("k"):
			pc[-1]["k"] = v["k"].map(func(s): return -2 if s == KIT_OWN else pal.call(s))
	var rp := []
	for v in ramps:
		rp.append({"a": [snappedf(v["a"].x, 0.01), snappedf(v["a"].y, 0.01)], "b": [snappedf(v["b"].x, 0.01), snappedf(v["b"].y, 0.01)],
				"w": snappedf(v["w"], 0.01), "y0": snappedf(v["y0"], 0.01), "y1": snappedf(v["y1"], 0.01), "k": v["k"], "s": pal.call(v["s"]),
				"fill": 1 if v["fill"] else 0})
		if v.get("h", false):
			rp[-1]["h"] = 1  # walkable only (a model shows the steps)
		if int(v.get("g", 0)) > 0:
			rp[-1]["g"] = int(v["g"])
		if float(v.get("se", 0.0)) > 0.0:
			rp[-1]["se"] = snappedf(v["se"], 0.001)  # how far the floor climbs up on them (soft_joins.gd)
	var rf := []
	for v in roofs.values():
		var i: int = pal.call(v["spec"])
		rf.append([v["x"], v["z"]] if i < 0 else [v["x"], v["z"], i])
	var out := {"format": SCENE_FORMAT, "walls": w, "effects": e, "props": o, "textures": palette,
			"rooms": rm, "lines": ln, "doors": d, "roofs": rf, "sky": sky.duplicate(), "distance": distance.duplicate(), "pieces": pc, "ramps": rp}
	if not windows.is_empty():
		var wn := []
		for v in windows:
			wn.append([snappedf(v["p"].x, 0.01), snappedf(v["p"].y, 0.01), snappedf(v["y"], 0.01), v["ws"]])
		out["windows"] = wn
	var gr := []
	for v in grounds:
		if _is_sliver(v):
			continue
		var holes := []
		for h in v["holes"]:
			holes.append(_pts_out(h, 0.001))
		var ge := {"p": _pts_out(v["outer"], 0.001), "f": pal.call(v["f"]), "y": snappedf(v["y"], 0.01), "u": 1 if v["u"] else 0}
		if not holes.is_empty():
			ge["h"] = holes
		gr.append(ge)
	if not gr.is_empty():
		out["grounds"] = gr
	if not soft.is_empty():
		out["soft"] = soft.map(func(z):
			var ze := {"p": _pts_out(z["outer"], 0.001), "y": snappedf(z["y"], 0.01), "w": snappedf(z["w"], 0.001)}
			if not z["holes"].is_empty():
				ze["h"] = z["holes"].map(func(h): return _pts_out(h, 0.001))
			if z["k"] != "":
				ze["k"] = z["k"]
			if not z["mask"].is_empty():
				ze["mask"] = z["mask"].duplicate(true)
			return ze)
	if not gm_mask.is_empty():
		out["mask"] = gm_mask.duplicate(true)
	var hills := terrain.to_data()
	if not hills.is_empty():
		out["terrain"] = hills
	out["lighting"] = lighting.duplicate()
	out["lights"] = lights.duplicate(true)
	out["sounds"] = sounds.duplicate(true)
	var glow := AR.lights_to_data(props.values().filter(func(v): return not v.has("world")).map(func(v): return v["kind"]), light_of)
	if not glow.is_empty():
		out["propLights"] = glow
	if not water.list.is_empty():
		out["water"] = water.list.map(Water.to_data)
	if not stickers.is_empty():
		out["stickers"] = stickers.map(Stickers.to_data)
	if not fog.is_empty():
		out["fog"] = fog.duplicate()
	if not weather.is_empty():
		out["weather"] = weather.duplicate()
	if not vol.is_empty():
		out["vol"] = vol.duplicate()
	if mix != null:
		out["mix"] = mix.duplicate(true)
	if combat != null:
		out["combat"] = combat.duplicate(true)
	if spawn != null:
		out["spawn"] = [snappedf(spawn.x, 0.01), snappedf(spawn.z, 0.01), snappedf(spawn.y, 0.01)]
	if not travel.is_empty():
		out["travel"] = travel.duplicate(true)
		out["travel"]["path"] = pal.call(travel["path"])
	if not rock.is_empty():
		out["rock"] = rock.to_data(pal)
	if not hull.spec.is_empty():
		out["model"] = hull.to_data()
	if base != WORLD_GROUND:
		out["base"] = pal.call(base)  # (last: the other texture numbers stay as they are)
	return out


static func _pts_out(p: PackedVector2Array, step := 0.01) -> Array:
	var out := []
	for q in p:
		out.append([snappedf(q.x, step), snappedf(q.y, step)])
	return out


func _pts_in(list) -> PackedVector2Array:
	var pts := PackedVector2Array()
	if list is Array:
		for q in list:
			if q is Array and q.size() >= 2 and _is_num(q[0]) and _is_num(q[1]):
				pts.append(Vector2(q[0], q[1]))
	return pts


static func _style(v) -> String:
	return str(v) if WALL_STYLES.has(str(v)) or Models.is_kit(str(v)) else "plain"


# Replaces the scene with `data`, skipping anything malformed.
func load_data(data: Dictionary) -> bool:
	clear()
	vol = clean_vol(data.get("vol"))  # music plays on while it loads
	_load_mask(data)
	data = Ground.modern(data)
	prop_ids = []
	_reserve_uids(data)
	var lg := _load_gen
	scene_loading = true
	_slice_start = Time.get_ticks_usec()
	_load_done = 0
	_load_total = 1
	for k in ["walls", "props", "roofs", "effects"]:
		if data.get(k) is Array:
			_load_total += data[k].size()
	var warm := SceneWarm.new(self)  # holds what it read until the scene is built
	_warm = warm
	await warm.run(data)
	if lg != _load_gen:
		return false
	_slice_start = Time.get_ticks_usec()
	var spec_at := _spec_reader(data)
	var w_list = data.get("walls", [])
	if w_list is Array:
		for w in w_list:
			if w is Array and w.size() >= 3 and _is_num(w[0]) and _is_num(w[1]) \
					and (str(w[2]) == "x" or str(w[2]) == "z"):
				add_wall(snappedf(float(w[0]), 0.5), snappedf(float(w[1]), 0.5), str(w[2]), spec_at.call(w, 3))
			await _slice()
			if lg != _load_gen:
				return false
	var r_list = data.get("roofs", [])
	if r_list is Array:
		for r in r_list:
			if r is Array and r.size() >= 2 and _is_num(r[0]) and _is_num(r[1]):
				add_roof(roundi(float(r[0])), roundi(float(r[1])), spec_at.call(r, 2))
			await _slice()
			if lg != _load_gen:
				return false
	return await _load_rest(lg, data, spec_at)


# Reads a texture number of this scene data as its spec ({} = plain).
func _spec_reader(data: Dictionary) -> Callable:
	var palette := []
	var p_list = data.get("textures", [])
	if p_list is Array:
		for spec in p_list.slice(0, MAX_PALETTE):
			palette.append(Textures.clean_spec(spec))
	return func(list: Array, i: int) -> Dictionary:
		if list.size() > i and _is_num(list[i]) and roundi(list[i]) >= 0 and roundi(list[i]) < palette.size():
			return palette[roundi(list[i])]
		return {}


# A piece's "k": its texture numbers as specs.
static func _kit_specs(list: Array, spec_at: Callable) -> Array:
	return range(list.size()).map(func(i): return KIT_OWN if (list[i] is float or list[i] is int) and int(list[i]) == -2 else spec_at.call(list, i))


# Everything rebuild_rooms builds: rooms, lines, doors, windows, pieces, grounds, ramps, terrain.
# (ground false: without the grounds and the terrain.)
func _load_shapes(data: Dictionary, spec_at: Callable, sliced := false, ground := true) -> void:
	var lg := _load_gen
	var rm_list = data.get("rooms", [])
	if rm_list is Array:
		for r in rm_list.slice(0, MAX_ROOMS):
			if not r is Dictionary or not r.get("p") is Array:
				continue
			var pts := PackedVector2Array()
			for q in r["p"]:
				if q is Array and q.size() >= 2 and _is_num(q[0]) and _is_num(q[1]):
					pts.append(Vector2(q[0], q[1]))
			if pts.size() < 3 or Geometry2D.triangulate_polygon(pts).is_empty():
				continue
			rooms.append({"pts": pts, "cut": _flag(r.get("cut")), "roof": _flag(r.get("roof")),
					"f": spec_at.call([r.get("f", -1)], 0), "w": spec_at.call([r.get("w", -1)], 0),
					"r": spec_at.call([r.get("r", -1)], 0),
					"h": maxf(float(r["h"]), 0.01) if _is_num(r.get("h")) else WALL_HEIGHT,
					"b": _clean_bump(r.get("b")), "g": maxi(0, int(r["g"])) if _is_num(r.get("g")) else 0,
					"y": _level(r.get("y")), "st": _style(r.get("st")),
					"kf": spec_at.call([r.get("kf", -1)], 0), "kb": spec_at.call([r.get("kb", -1)], 0)})
			if _pt_ok(r.get("sd")):
				rooms[-1]["sd"] = Vector2(r["sd"][0], r["sd"][1])
			if sliced:
				await _breathe()
				if lg != _load_gen:
					return
	var l_list = data.get("lines", [])
	if l_list is Array:
		for l in l_list.slice(0, MAX_LINES):
			if not l is Dictionary or not _pt_ok(l.get("a")) or not _pt_ok(l.get("b")):
				continue
			var a := Vector2(l["a"][0], l["a"][1])
			var b := Vector2(l["b"][0], l["b"][1])
			if a.distance_to(b) < 0.05:
				continue
			lines.append({"a": a, "b": b, "h": maxf(float(l["h"]), 0.01) if _is_num(l.get("h")) else WALL_HEIGHT,
					"w": spec_at.call([l.get("w", -1)], 0), "b2": _clean_bump(l.get("bump")),
					"g": maxi(0, int(l["g"])) if _is_num(l.get("g")) else 0, "y": _level(l.get("y")), "st": _style(l.get("st")),
					"kf": spec_at.call([l.get("kf", -1)], 0), "kb": spec_at.call([l.get("kb", -1)], 0)})
	var d_list = data.get("doors", [])
	if d_list is Array:
		for q in d_list.slice(0, MAX_DOORS):
			if q is Array and q.size() >= 2 and _is_num(q[0]) and _is_num(q[1]):
				doors.append(Vector2(q[0], q[1]))
				var k: String = ["gap", "door", "hidden"][clampi(int(q[2]), 0, 2)] if q.size() >= 3 and _is_num(q[2]) else "gap"
				var nm := str(q[4]).strip_edges() if q.size() >= 5 and q[4] is String else ""
				door_info.append({"k": k, "lock": q.size() >= 4 and _flag(q[3]), "name": nm,
						"y": _level(q[5]) if q.size() >= 6 else 0.0,
						"kd": str(q[6]) if q.size() >= 7 and q[6] is String and str(q[6]).length() <= 40 else ""})
				if q.size() >= 8 and q[7] is String and q[7] != "":
					door_info[-1]["m"] = q[7]  # a door of the scene's 3D model (scene_model.gd)
	var win_list = data.get("windows", [])
	if win_list is Array:
		for v in win_list.slice(0, MAX_WINDOWS):
			if v is Array and v.size() >= 4 and _is_num(v[0]) and _is_num(v[1]) and v[3] is String and str(v[3]).length() <= 40:
				windows.append({"p": Vector2(v[0], v[1]), "y": _level(v[2]), "ws": str(v[3])})
	var pc_list = data.get("pieces", [])
	if pc_list is Array:
		for v in pc_list.slice(0, MAX_PIECES):
			if not v is Dictionary or not _pt_ok(v.get("a")) or not _pt_ok(v.get("b")) or not WALL_TYPES.has(str(v.get("t"))):
				continue
			var faces := []
			var fl = v.get("f", [])
			for i in 6:
				faces.append(spec_at.call(fl, i) if fl is Array else {})
			pieces.append({"a": Vector2(v["a"][0], v["a"][1]), "b": Vector2(v["b"][0], v["b"][1]), "t": str(v["t"]), "f": faces,
					"y": _level(v.get("y"))})
			for k in ["lb", "sb", "vb"]:
				if _is_num(v.get(k)):
					pieces[-1][k] = 1 if int(v[k]) == 1 else 0
			if v.get("ws") is String and str(v["ws"]).length() <= 40 and pieces[-1]["t"] == "window":
				pieces[-1]["ws"] = str(v["ws"])
			if v.get("s") is Array and v["s"].size() == 4 and v["s"].all(_is_num):
				pieces[-1]["s"] = v["s"].map(func(x): return maxf(0.0, float(x)))
				if v.get("e") is Array and v["e"].size() == 4 and v["e"].all(func(x): return _is_num(x) and int(x) in [0, 1, 2]):
					pieces[-1]["e"] = v["e"].map(func(x): return int(x))
			if v.get("k") is Array and v["k"].size() == 3:
				pieces[-1]["k"] = _kit_specs(v["k"], spec_at)
	if ground:
		_load_grounds(data, spec_at)
		water.load_list(data)
		rock.load_data(data.get("rock"), spec_at)
		hull.load_data(data.get("model"))
	var rp_list = data.get("ramps", [])
	if rp_list is Array:
		for v in rp_list.slice(0, MAX_RAMPS):
			if not v is Dictionary or not _pt_ok(v.get("a")) or not _pt_ok(v.get("b")):
				continue
			var before := ramps.size()
			if add_ramp(Vector2(v["a"][0], v["a"][1]), Vector2(v["b"][0], v["b"][1]),
					float(v["w"]) if _is_num(v.get("w")) else 1.5, _level(v.get("y0")), _level(v.get("y1")),
					str(v.get("k")) if str(v.get("k")) in RAMP_KINDS else "ramp", spec_at.call([v.get("s", -1)], 0), false,
					_flag(v["fill"]) if v.has("fill") else str(v.get("k")) != "spiral") \
					and ((v.get("h") is bool and v["h"]) or (_is_num(v.get("h")) and int(v["h"]) == 1)):
				ramps[-1]["h"] = true
			if ramps.size() > before and _is_num(v.get("g")) and int(v["g"]) > 0:
				ramps[-1]["g"] = int(v["g"])
			if ramps.size() > before and _is_num(v.get("se")) and float(v["se"]) > 0.0:
				ramps[-1]["se"] = float(v["se"])
	if ground:
		_replace_terrain(_read_terrain(data.get("terrain")))


func _load_grounds(data: Dictionary, spec_at: Callable) -> void:
	grounds = []
	base = _world_ground(data, spec_at)
	for v in data["grounds"] if data.get("grounds") is Array else []:
		if not v is Dictionary:
			continue
		var outer := _pts_in(v.get("p"))
		var holes := []
		if v.get("h") is Array:
			for h in v["h"]:
				var hp := _pts_in(h)
				if hp.size() >= 3:
					holes.append(hp)
		if outer.size() < 3 or _is_sliver({"outer": outer}):
			continue
		if Geometry2D.is_polygon_clockwise(outer):
			outer.reverse()
		grounds.append({"outer": outer, "holes": holes, "f": spec_at.call([v.get("f", -1)], 0), "y": _level(v.get("y")),
				"u": _flag(v.get("u"))})
	_load_soft(data)
	travel = _read_travel(data, spec_at)
	road.changed()


static func _read_travel(data: Dictionary, spec_at: Callable) -> Dictionary:
	var t := Road.clean(data.get("travel"))
	if not t.is_empty():
		t["path"] = spec_at.call([data["travel"].get("path")], 0)
	return t


# Turns a road on or off, or changes it (road.gd NUMBERS and the like).
func set_travel(t: Dictionary) -> void:
	travel = t
	road.changed()
	set_base(base)


func _load_soft(data: Dictionary) -> void:
	soft = []
	for v in data["soft"] if data.get("soft") is Array else []:
		if v is Dictionary and _is_num(v.get("w")) and float(v["w"]) > 0.0:
			var outer := _pts_in(v.get("p"))
			var holes: Array = (v["h"].map(_pts_in) if v.get("h") is Array else []).filter(func(h): return h.size() >= 3)
			if outer.size() >= 3:
				var kept := _mask_in(v.get("mask"))
				soft.append({"outer": outer, "holes": holes, "y": _level(v.get("y")), "w": float(v["w"]), "mask": kept if kept.get("m", 0) > 0 else {},
						"k": v["k"] if v.get("k") in SoftEdges.SoftJoins.KINDS else ""})


func _load_mask(data: Dictionary) -> void:
	gm_mask = _mask_in(data.get("mask"))
	gm_mask_loaded.emit()


# A mask as it is saved ({} = none).
func _mask_in(v) -> Dictionary:
	if not v is Dictionary or not _is_num(v.get("m")) or not int(v["m"]) in [0, 1, 2] or not v.get("t") is Array:
		return {}
	return {"m": int(v["m"]), "t": v["t"].filter(func(id): return id is String)}


static func _world_ground(data: Dictionary, spec_at: Callable) -> Dictionary:
	return spec_at.call([data["base"]], 0) if data.get("base") is float or data.get("base") is int else WORLD_GROUND


# The terrain of scene data, or null when it has none (flat).
static func _read_terrain(d) -> Terrain:
	var t := Terrain.new()
	return t if d is Dictionary and t.load_dict(d) else null


# Sky, spawn point, lighting, lights and sounds.
func _load_fx(data: Dictionary) -> void:
	prop_lights = AR.lights_from_data(data.get("propLights"))
	distance = SceneSky.clean(data.get("distance"))
	set_sky(SceneSky.sky_of(data))
	set_fog(data.get("fog"))
	set_weather(data.get("weather"))
	_load_mix(data)
	_load_spawn(data)
	_load_lighting(data)
	_load_lights(data)


func _load_spawn(data: Dictionary) -> void:
	spawn = null
	var sp = data.get("spawn")
	if sp is Array and sp.size() >= 2 and _is_num(sp[0]) and _is_num(sp[1]):
		spawn = Vector3(float(sp[0]), clampf(float(sp[2]), -MAX_LEVEL, MAX_LEVEL) if sp.size() >= 3 and _is_num(sp[2]) else 0.0, float(sp[1]))


func _load_lighting(data: Dictionary) -> void:
	lighting = {"on": 0, "amb": 0}
	var li = data.get("lighting")
	if li is Dictionary:
		lighting = {"on": 1 if li.get("on") else 0, "amb": roundi(SceneFx.base_light(li.get("amb")) * 100.0)}


# Lights and sounds (only these are made anew, not the sky and the mist).
func _load_lights(data: Dictionary) -> void:
	var all: bool = fx != null and fx.dirty
	lights = []
	sounds = []
	var lt_list = data.get("lights", [])
	if lt_list is Array:
		for l in lt_list:
			if l is Dictionary and _is_num(l.get("x")) and _is_num(l.get("z")):
				var light_idx := add_light(Vector3(float(l["x"]), _level(l.get("y")), float(l["z"])), float(l.get("b", 2.0)) if _is_num(l.get("b")) else 2.0,
						float(l.get("d", 4.0)) if _is_num(l.get("d")) else 4.0, str(l.get("c", "ffcc88")), int(l["neg"]) if _is_num(l.get("neg")) else (1 if l.get("neg") else 0), str(l.get("on", "")))
				if light_idx >= 0 and _is_num(l.get("h")):
					lights[light_idx]["h"] = float(l["h"])  # its own height above its level
				if light_idx >= 0 and _is_num(l.get("e")):
					lights[light_idx]["e"] = maxf(0.0, float(l["e"]))  # brightness in percent (missing = 100)
				if light_idx >= 0 and _is_num(l.get("sh")) and int(l["sh"]) == 0:
					lights[light_idx]["sh"] = 0  # objects cast no shadow in it
				if light_idx >= 0 and _flag(l.get("off")):
					lights[light_idx]["off"] = 1  # switched off
				if light_idx >= 0 and _is_num(l.get("g")) and int(l["g"]) > 0:
					lights[light_idx]["g"] = int(l["g"])
	var s_list = data.get("sounds", [])
	if s_list is Array:
		for v in s_list:
			if v is Dictionary and _is_num(v.get("x")) and _is_num(v.get("z")) and v.get("s") is String:
				var sound_idx := add_sound(Vector3(float(v["x"]), _level(v.get("y")), float(v["z"])), str(v["s"]),
						float(v["r"]) if _is_num(v.get("r")) else 8.0, float(v["v"]) if _is_num(v.get("v")) else 0.8, str(v.get("on", "")))
				if sound_idx >= 0 and _is_num(v.get("h")):
					sounds[sound_idx]["h"] = clampf(float(v["h"]), -MAX_LEVEL, MAX_LEVEL)  # its own height above its level
				if sound_idx >= 0 and _is_num(v.get("g")) and int(v["g"]) > 0:
					sounds[sound_idx]["g"] = int(v["g"])
	if fx != null:
		fx.dirty = all
		fx.moved = true


# How loud one kind is here (the Music window).
func set_vol(kind: String, v: float) -> void:
	vol = clean_vol(vol.merged({kind: v}, true))


static func clean_vol(d) -> Dictionary:
	var out := {}
	for k in ["music", "ambience", "effects"]:
		var v = d.get(k) if d is Dictionary else null
		if (v is int or v is float) and is_finite(float(v)) and float(v) != 1.0:
			out[k] = snappedf(clampf(float(v), 0.0, 1.0), 0.0001)
	return out


func _load_mix(data: Dictionary) -> void:
	vol = clean_vol(data.get("vol"))
	mix = null
	combat = clean_combat(data["combat"]) if data.get("combat") is Dictionary else null
	if data.get("mix") is Array:
		mix = []
		for m in data["mix"]:
			if m is Dictionary and str(m.get("p", "")) != "":  # a whole playlist
				mix.append({"p": str(m["p"]), "n": str(m.get("n", "")), "l": "music" if str(m.get("l", "")) == "music" else "ambience"})
			elif m is Dictionary and str(m.get("s", "")) != "":
				mix.append({"id": str(m.get("id", "")), "s": str(m["s"]), "n": str(m.get("n", "")), "l": "music" if str(m.get("l", "")) == "music" else "ambience",
					"v": maxf(0.0, float(m["v"])) if _is_num(m.get("v")) else 0.35, "loop": 0 if m.has("loop") and not _flag(m["loop"]) else 1})


# Combat music as a scene or the rules bot has it (rules-bot/music.js cleanCombat).
static func clean_combat(c: Dictionary) -> Dictionary:
	var out := {"mode": str(c.get("mode", "shuffle")), "list": []}
	for m in c["list"] if c.get("list") is Array else []:
		if m is Dictionary and str(m.get("s", "")) != "":
			out["list"].append({"id": str(m.get("id", "")), "s": str(m["s"]), "n": str(m.get("n", "")),
				"v": maxf(0.0, float(m["v"])) if m.get("v") is float or m.get("v") is int else 0.35})
	return out


func _load_rest(lg: int, data: Dictionary, spec_at: Callable) -> bool:
	await _load_shapes(data, spec_at, true)
	if lg != _load_gen:
		return false
	_hull_waits = true
	while not rock.work() or not hull.work():
		await get_tree().process_frame
		if lg != _load_gen:
			return false
	_hull_waits = false
	await rebuild_rooms(true)
	if lg != _load_gen:
		return false
	_load_fx(data)
	var o_list = data.get("props", [])
	if o_list is Array:
		for o in o_list:
			prop_ids.append(_load_prop(o, spec_at))
			await _slice()
			if lg != _load_gen:
				return false
	relink_props()  # attached objects find their parents
	await _settle_props(null, null, true)
	if lg != _load_gen:
		return false
	for id in prop_ids:
		if id >= 0:
			footing.forget(id)
			if props[id].has("sit"):
				footing.put_new(id)
				await _slice()
				if lg != _load_gen:
					return false
	show_levels(levels_shown)
	if fx != null:
		fx.dirty = true
	var e_list = data.get("effects", [])
	if e_list is Array:
		for e in e_list:
			if e is Array and e.size() >= 3 and _is_num(e[0]) and _is_num(e[1]) \
					and Effects.SCENE_EFFECTS.has(str(e[2])):
				var rot := float(e[3]) if e.size() >= 4 and _is_num(e[3]) else 0.0
				add_effect(roundi(float(e[0])), roundi(float(e[1])), str(e[2]), rot, int(e[4]) if e.size() >= 5 and _is_num(e[4]) else 0, _effect_height(e))
			await _slice()
			if lg != _load_gen:
				return false
	while soft_fx.joins.waiting():
		soft_fx.joins.work(12.0)
		await _slice()
		if lg != _load_gen:
			return false
	_load_stickers(data)
	await get_tree().process_frame  # everything stands in its place
	if lg != _load_gen:
		return false
	while not sticker_fx.work():
		await get_tree().process_frame
		if lg != _load_gen:
			return false
	sticker_fx.surfaces_changed = false
	_release_unused_models()
	_warm = null
	_end_load()
	return true


func _load_stickers(data: Dictionary) -> void:
	for d in data["stickers"] if data.get("stickers") is Array else []:
		var s := Stickers.from_data(d)
		if not s.is_empty():
			sticker_fx.add(s)


# Builds one object of the scene data; its id, or -1.
func _load_prop(o, spec_at: Callable) -> int:
	if not (o is Array and o.size() >= 3 and (Props.KINDS.has(str(o[0])) or Models.is_kind(str(o[0]))) and _is_num(o[1]) and _is_num(o[2])):
		return -1
	var rot := float(o[3]) if o.size() >= 4 and _is_num(o[3]) else 0.0
	var size := float(o[4]) if o.size() >= 5 and _is_num(o[4]) else 1.0
	var group := maxi(0, int(o[6])) if o.size() >= 7 and _is_num(o[6]) else 0
	var seed := clampi(int(o[7]), 0, 0x7fffffff) if o.size() >= 8 and _is_num(o[7]) and o[7] >= 0 else -1
	# No height (or -1): it sits on the ground (the terrain, or a building's floor there).
	var follow: bool = o.size() < 9 or (_is_num(o[8]) and float(o[8]) == -1.0)
	var oy := 0.0 if follow else _level(o[8])
	var blk := int(o[10]) if o.size() >= 11 and _is_num(o[10]) and int(o[10]) in [0, 1] else -1
	var pid := add_prop(str(o[0]), float(o[1]), float(o[2]), rot, size, spec_at.call(o, 5), group, seed, oy, blk)
	if pid >= 0 and follow:
		# Its height at once: what is attached to it is saved where it really is.
		props[pid]["t"] = true
		props[pid]["y"] = terrain_y(Vector2(props[pid]["x"], props[pid]["z"]))
		(props[pid]["node"] as Node3D).position.y = props[pid]["y"]
	if pid >= 0 and Models.is_kind(str(o[0])) and not spec_at.call(o, 5).is_empty():
		paint_prop(pid, spec_at.call(o, 5))  # add_prop() leaves models their own look
	if pid >= 0 and o.size() >= 12 and _is_num(o[11]):
		set_prop_h(pid, float(o[11]))
	if pid >= 0 and o.size() >= 14 and _is_num(o[12]) and _is_num(o[13]):
		set_prop_tilt(pid, float(o[12]), float(o[13]))
	if pid >= 0 and o.size() >= 16 and _is_num(o[14]) and int(o[14]) > 0:
		var u := int(o[14])
		var on := int(o[15]) if _is_num(o[15]) else 0
		if _links_ok and not _by_uid.has(u):  # (known at once: working them all out for each object takes long)
			_by_uid.erase(props[pid]["u"])
			_by_uid[u] = pid
			if on > 0:
				(_kids.get_or_add(on, []) as Array).append(pid)
		else:
			_links_ok = false
		props[pid]["u"] = u
		next_uid = maxi(next_uid, u + 1)
		if on > 0:
			props[pid]["p"] = on
	if pid >= 0 and o.size() >= 17 and Resting.is_side(o[16]):
		props[pid]["m"] = str(o[16])  # an overridden mount side
	if pid >= 0 and o.size() >= 18 and _is_num(o[17]) and float(o[17]) > 0.0:
		stretch_prop(pid, float(o[17]))
	if pid >= 0 and o.size() >= 19 and _flag(o[18]):
		set_prop_far(pid, true, _far_fog(o))
	if pid >= 0 and o.size() >= 21 and _is_num(o[20]):
		set_prop_soft(pid, float(o[20]))
	if pid >= 0:
		_read_sit(props[pid], o)
		set_prop_shadow(pid, not _no_shadow(o))
	if pid >= 0 and o.size() >= 10 and o[9] is String:
		props[pid]["name"] = str(o[9]).strip_edges()
	return pid


# How it stands on uneven ground (footing.gd); missing = by itself.
func _read_sit(p: Dictionary, o: Array) -> void:
	if o.size() >= 22 and _is_num(o[21]) and int(o[21]) in [Footing.NOT_YET, Footing.LEVEL, Footing.TILTED]:
		p["sit"] = int(o[21])
	if o.size() >= 23 and _is_num(o[22]) and int(o[22]) in [1, 2, 3]:
		p["as"] = int(o[22])  # what it counts as for what is put on it (resting.gd)


# Casts no shadow: entry 23 of an object in the scene data.
func _no_shadow(o: Array) -> bool:
	return o.size() > 23 and _flag(o[23])


func set_prop_shadow(id: int, on: bool) -> void:
	if props.has(id) and props[id].get("ns", false) == on:
		props[id]["ns"] = not on
		_build_prop(props[id])


const SHAPE_PARTS := ["rooms", "lines", "doors", "windows", "pieces", "ramps"]
const TEX_KEYS := {"rooms": ["f", "w", "r", "kf", "kb"], "lines": ["w", "kf", "kb"], "pieces": ["f", "k"], "grounds": ["f"], "ramps": ["s"]}


# Numbers objects get from here on are none of those the scene data names (attached objects).
func _reserve_uids(data: Dictionary) -> void:
	for o in data["props"] if data.get("props") is Array else []:
		if o is Array and o.size() >= 15 and _is_num(o[14]):
			next_uid = maxi(next_uid, int(o[14]) + 1)


# The GM changed the scene that is shown: builds only what differs between the data
# it was built from and the new data. Doors stay open, and objects that didn't change
# stay where scripts moved them.
# undo: the GM's own scene goes back (or on) to `data`, a snapshot from to_data(), and
# `old` is what to_data() gives now. to_data() gives exactly `data` afterwards. What
# only changed keeps its number, so it stays picked.
func apply_data(old: Dictionary, data: Dictionary, undo := false) -> void:
	applying = true
	_apply_data(old, data, undo)
	applying = false


var applying := false          # apply_data is at work
var settled_at := 0            # when _settle_props began (microseconds)


func _apply_data(old: Dictionary, data: Dictionary, undo: bool) -> void:
	old = Ground.modern(old)
	data = Ground.modern(data)
	var was := _spec_reader(old)
	var now := _spec_reader(data)
	if old.get("mask") != data.get("mask"):
		_load_mask(data)
	_apply_squares(old, data, was, now)
	if old.get("terrain") != data.get("terrain"):
		set_terrain(data.get("terrain"))
	_apply_shapes(old, data, was, now)
	apply_grounds(old, data)
	water.apply(old, data)
	if old.get("model") != data.get("model"):
		hull.load_data(data.get("model"))
		if hull.is_empty():  # (else when it is built: _on_hull)
			_on_hull()
	if rock.differs(old, data):
		rock.load_data(data.get("rock"), now)
		rock_changed(EVERYWHERE)
	if old.get("sky") != data.get("sky") or old.get("distance") != data.get("distance"):
		distance = SceneSky.clean(data.get("distance"))
		set_sky(SceneSky.sky_of(data))
		if fx != null:
			fx.dirty = true
	if old.get("spawn") != data.get("spawn"):
		_load_spawn(data)
	if old.get("lighting") != data.get("lighting"):
		_load_lighting(data)
		if fx != null:
			fx.dirty = true
	if ["lights", "sounds", "propLights"].any(func(k): return old.get(k) != data.get(k)):
		prop_lights = AR.lights_from_data(data.get("propLights"))
		_load_lights(data)
	if ["mix", "combat", "vol"].any(func(k): return old.get(k) != data.get(k)):
		_load_mix(data)
	if old.get("fog") != data.get("fog"):
		set_fog(data.get("fog"))
	if old.get("weather") != data.get("weather"):
		set_weather(data.get("weather"), 0.0 if undo else 2.0)
	if undo:
		# These lists are saved as they are: exactly those again.
		lighting = data["lighting"].duplicate()
		sky = data["sky"].duplicate()
		distance = data["distance"].duplicate()
		fog = data["fog"].duplicate() if data.has("fog") else {}
		weather = data["weather"].duplicate() if data.has("weather") else {}
		lights = data["lights"].duplicate(true)
		sounds = data["sounds"].duplicate(true)
		mix = data["mix"].duplicate(true) if data.has("mix") else null
		combat = data["combat"].duplicate(true) if data.has("combat") else null
		prop_ids = scene_props()
	_apply_props(old, data, was, now, undo)
	apply_stickers(old, data)


# The numbers of the scene's own objects, in the order they are saved.
func scene_props() -> Array:
	return props.keys().filter(func(id): return not props[id].has("world"))


# Rooms, straight walls, doors, windows, wall sections and stairs. Those that are the same
# stay what they are, so rebuild_rooms() finds only the others changed.
func _apply_shapes(old: Dictionary, data: Dictionary, was: Callable, now: Callable) -> void:
	if SHAPE_PARTS.all(func(part): return _is_same(old, data, part)):
		return
	var a := {}
	var b := {}
	for part in SHAPE_PARTS:
		a[part] = part_texts(old, part, was)
		b[part] = part_texts(data, part, now)
	if a == b:
		return
	var had := {"rooms": rooms, "lines": lines, "doors": doors, "windows": windows, "pieces": pieces, "ramps": ramps}
	for part in had:
		had[part] = had[part].duplicate()
	var had_info := door_info.duplicate()
	for list in [rooms, lines, doors, door_info, windows, pieces, ramps]:
		list.clear()
	_load_shapes(data, now, false, false)
	var have := {"rooms": rooms, "lines": lines, "doors": doors, "windows": windows, "pieces": pieces, "ramps": ramps}
	for part in have:
		if had[part].size() != a[part].size() or have[part].size() != b[part].size():
			continue  # something in the data couldn't be built: no telling which is which
		var by_text := {}
		for i in a[part].size():
			by_text.get_or_add(a[part][i], []).append(i)
		for i in b[part].size():
			var same: Array = by_text.get(b[part][i], [])
			if not same.is_empty():
				var k: int = same.pop_front()
				have[part][i] = had[part][k]
				if part == "doors":
					door_info[i] = had_info[k]
	rebuild_rooms()


# The ground areas and the world's own ground: draws only where they differ.
func apply_grounds(old: Dictionary, data: Dictionary) -> void:
	var was := _spec_reader(old)
	var now := _spec_reader(data)
	if not _is_same(old, data, "grounds") and part_texts(old, "grounds", was) != part_texts(data, "grounds", now):
		var have := {}  # what they are -> the grounds there were
		for g in grounds:
			have.get_or_add(_ground_text(g), []).append(g)
		var old_base := base
		var old_travel := travel
		_load_grounds(data, now)
		base = old_base
		travel = old_travel
		var changed: Array = []
		for i in grounds.size():
			var same: Array = have.get(_ground_text(grounds[i]), [])
			if same.is_empty():
				changed.append(grounds[i])
			else:
				grounds[i] = same.pop_front()
		for list in have.values():
			changed.append_array(list)
		var box := Rect2(-1.0e6, -1.0e6, 2.0e6, 2.0e6)  # (only their order changed)
		for i in changed.size():
			box = Ground.box_of(changed[i]) if i == 0 else box.merge(Ground.box_of(changed[i]))
		ground_changed(box)
	if JSON.stringify(old.get("soft")) != JSON.stringify(data.get("soft")):
		var had := soft
		_load_soft(data)
		var text := func(z): return [z["outer"], z["holes"], z["y"], z["w"], z["mask"], z["k"]]
		var a := had.map(text)
		var b := soft.map(text)
		var other: Array = had.filter(func(z): return not text.call(z) in b) + soft.filter(func(z): return not text.call(z) in a)
		if not other.is_empty():
			soft_changed(other.map(SoftEdges.box_of).reduce(func(x, y): return x.merge(y)))
	if JSON.stringify(old.get("mask")) != JSON.stringify(data.get("mask")):
		_load_mask(data)
	var road_now := _read_travel(data, now)
	if road_now != travel:
		travel = road_now
		road.changed()
	set_base(_world_ground(data, now))


# Too thin to be ground once its corners are rounded as they are saved: not saved, nor loaded.
static func _is_sliver(g: Dictionary) -> bool:
	var pts := PackedVector2Array()
	for p in g["outer"]:
		pts.append(p.snapped(Vector2(0.001, 0.001)))
	return Rooms.area(pts) < 0.001


static func _ground_text(g: Dictionary) -> Array:
	return [g["outer"], g["holes"], Textures.spec_key(g["f"]), g["y"], g["u"]]


func _process(_delta: float) -> void:
	if not scene_loading:
		batch.work()
		indoor.work()
	if _warm == null:  # (a load does them itself: rebuild_rooms)
		soft_fx.work()
		soft_fx.joins.work(4.0)
	_skin_stones()
	if not scene_loading and not (_tri_want.is_empty() and _tri_jobs.is_empty()):
		_tris_ahead()
	if not scene_loading and fx != null and fx.dm:
		footing.learn()
	if moving_rooms and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		moving_rooms = false
		request_rebuild()
	var cam := get_viewport().get_camera_3d()
	if cam != null and sheet != null:
		sheet.follow(cam.global_position)


# Where edges are soft changed inside r: only the bands there are made anew.
func soft_changed(r: Rect2) -> void:
	if scene_loading or _rebuild_queued or sheet == null:
		request_rebuild()
		return
	soft_fx.joins.changed(r)
	soft_fx.lay(soft_fx.ground, r)
	for s in soft_fx.floors:
		soft_fx.lay(s, r)


func apply_stickers(old: Dictionary, data: Dictionary) -> void:
	if JSON.stringify(old.get("stickers")) != JSON.stringify(data.get("stickers")):
		# Those that stay keep their meshes.
		var have := {}
		for s in stickers:
			have.get_or_add(JSON.stringify(Stickers.to_data(s)), []).append(s)
		stickers = []
		for d in data["stickers"] if data.get("stickers") is Array else []:
			var s := Stickers.from_data(d)
			if s.is_empty():
				continue
			var same: Array = have.get(JSON.stringify(Stickers.to_data(s)), [])
			if same.is_empty():
				sticker_fx.add(s)
			else:
				stickers.append(same.pop_front())
		for list in have.values():
			for s in list:
				sticker_fx._drop(s)
		sticker_fx._ranks_ok = false
	sticker_fx.check_hosts()


# Whether two scenes' data say the same for this part (false: perhaps not).
static func _is_same(a: Dictionary, b: Dictionary, part: String) -> bool:
	return a.get(part) == b.get(part) and a.get("textures") == b.get("textures")


# How many entries two lists share at the start, and after what differs at the end.
static func middle(x: Array, y: Array) -> Array:
	var least := mini(x.size(), y.size())
	var from := 0
	while from < least and x[from] == y[from]:
		from += 1
	var end := 0
	while end < least - from and x[x.size() - 1 - end] == y[y.size() - 1 - end]:
		end += 1
	return [from, end]


# One part of the scene data, each entry as text, its texture numbers replaced by the
# textures (without the first `from` and the last `end` entries).
func part_texts(data: Dictionary, part: String, spec_at: Callable, from := 0, end := 0) -> Array:
	var out := []
	for v in data[part].slice(from, data[part].size() - end) if data.get(part) is Array else []:
		if v is Dictionary and TEX_KEYS.has(part):
			v = v.duplicate()
			for k in TEX_KEYS[part]:
				if v.get(k) is Array:
					v[k] = _kit_specs(v[k], spec_at)
				elif v.has(k):
					v[k] = spec_at.call([v[k]], 0)
		elif part == "props" and v is Array and v.size() > 5:
			v = v.duplicate()
			v[5] = spec_at.call(v, 5)
		out.append(JSON.stringify(v))
	return out


# Walls, roofs and effects on the grid.
func _apply_squares(old: Dictionary, data: Dictionary, was: Callable, now: Callable) -> void:
	for part in ["walls", "roofs", "effects"]:
		var built: Dictionary = {"walls": walls, "roofs": roofs, "effects": effects}[part]
		var a := _squares(old, part, was)
		var b := _squares(data, part, now)
		for key in a:
			if not b.has(key) or b[key]["look"] != a[key]["look"]:
				_remove(built, key)
		for key in b:
			if a.has(key) and a[key]["look"] == b[key]["look"]:
				continue
			var v: Array = b[key]["v"]
			match part:
				"walls":
					add_wall(float(v[0]), float(v[1]), str(v[2]), now.call(v, 3))
				"roofs":
					add_roof(int(v[0]), int(v[1]), now.call(v, 2))
				"effects":
					if Effects.SCENE_EFFECTS.has(str(v[2])):
						add_effect(int(v[0]), int(v[1]), str(v[2]), float(v[3]) if v.size() >= 4 and _is_num(v[3]) else 0.0, int(v[4]) if v.size() >= 5 and _is_num(v[4]) else 0, _effect_height(v))
		_in_order(built, b.keys())


# Puts the entries of a list in this order (it is saved in it, and Erase takes the last one).
func _in_order(list: Dictionary, keys: Array) -> void:
	var all := list.duplicate()
	var want := keys.filter(func(k): return all.has(k))
	if all.keys().slice(0, want.size()) == want:
		return
	list.clear()
	for k in want + all.keys():
		list[k] = all[k]


# key as in walls / roofs / effects -> {v: the entry, look: what it looks like}.
func _squares(data: Dictionary, part: String, spec_at: Callable) -> Dictionary:
	var out := {}
	var list = data.get(part)
	if not list is Array:
		return out
	for v in list:
		if not (v is Array and v.size() >= 2 and _is_num(v[0]) and _is_num(v[1])):
			continue
		if part == "walls" and v.size() >= 3:
			out[wall_key(float(v[0]), float(v[1]), str(v[2]))] = {"v": v, "look": Textures.spec_key(spec_at.call(v, 3))}
		elif part == "effects" and v.size() >= 3:
			out[effect_key(int(v[0]), int(v[1]), str(v[2]), _effect_height(v))] = {"v": v, "look": str(v.slice(3))}
		elif part == "roofs":
			out[floor_key(int(v[0]), int(v[1]))] = {"v": v, "look": Textures.spec_key(spec_at.call(v, 2))}
	return out


func _apply_props(old: Dictionary, data: Dictionary, was: Callable, now: Callable, undo: bool) -> void:
	if _is_same(old, data, "props"):
		return
	# Only the stretch of the list that differs has to be looked at.
	var from := 0
	var end := 0
	if old.get("textures") == data.get("textures") and old.get("props") is Array and data.get("props") is Array and prop_ids.size() == old["props"].size():
		var two := middle(old["props"], data["props"])
		from = two[0]
		end = two[1]
	var a := part_texts(old, "props", was, from, end)
	var b := part_texts(data, "props", now, from, end)
	if a == b:
		return
	_reserve_uids(data)
	var have := {}  # what an object is -> ids that show it already
	for i in mini(a.size(), prop_ids.size() - from):
		have.get_or_add(a[i], []).append(prop_ids[from + i])
	var ids := []
	for text in b:
		var same: Array = have.get(text, [])
		ids.append(same.pop_front() if not same.is_empty() else null)
	# Of the others, the same object in another place, size or colour is changed, not made anew.
	var others := {}  # kind and shape -> ids
	for text in have:
		for id in have[text]:
			if props.has(id):
				others.get_or_add("%s %d" % [props[id]["kind"], props[id]["seed"]], []).append(id)
	var left: Array = range(ids.size()).filter(func(i): return ids[i] == null)
	for i in left:
		var o = data["props"][from + i]
		var like: Array = others.get("%s %d" % [o[0], int(o[7])], []) if o is Array and o.size() >= 8 and _is_num(o[7]) else []
		if not like.is_empty():
			ids[i] = like.pop_front()
			_change_prop(ids[i], o, now)
	left = left.filter(func(i): return ids[i] == null)
	var gone := []
	for list in others.values():
		gone.append_array(list)
	gone.sort()
	var swap := gone.size() == left.size()  # each became another object: it keeps its number
	for id in gone:
		if gives_light(id) and fx != null:
			fx.moved = true
		_remove(props, id)
	for i in left:
		ids[i] = _load_prop(data["props"][from + i], now)
		if swap and ids[i] >= 0:
			_number_prop(ids[i], gone[left.find(i)])
			ids[i] = gone[left.find(i)]
	for id in ids:
		if id >= 0:
			footing.put_new(id)
	prop_ids = prop_ids.slice(0, from) + ids + prop_ids.slice(prop_ids.size() - end)
	ids = prop_ids
	_in_order(props, ids)
	if not undo:
		# Only ids that came with the scene count; the ones we made up ourselves could be another object's.
		var own := {}
		for i in ids.size():
			var o: Array = data["props"][i] if data["props"][i] is Array else []
			if o.size() >= 15 and _is_num(o[14]) and int(o[14]) > 0:
				own[ids[i]] = true
		for id in props:
			if not own.has(id):
				props[id]["u"] = -1
	props_moved += 1
	relink_props()


# Object `id` gets the number `to` (free).
func _number_prop(id: int, to: int) -> void:
	props[to] = props[id]
	props.erase(id)
	if _stones.has(id):
		_stones[to] = _stones[id]
		_stones.erase(id)
	_links_ok = false
	sticker_fx.object_moved(to)
	if fx != null:
		fx.weather.object_changed(to)


# Makes object `id` what the entry o of the scene data says; its kind and seed are the same.
func _change_prop(id: int, o: Array, spec_at: Callable) -> void:
	var p: Dictionary = props[id]
	var num := func(i: int, other: float) -> float: return float(o[i]) if o.size() > i and _is_num(o[i]) else other
	if p.has("tween"):
		if is_instance_valid(p["tween"]):
			(p["tween"] as Tween).kill()  # a script moved it
		p.erase("tween")
	p["x"] = num.call(1, 0.0)
	p["z"] = num.call(2, 0.0)
	p["rot"] = wrapf(num.call(3, 0.0), -PI, PI)
	p["size"] = maxf(num.call(4, 1.0), 0.01)
	p["g"] = maxi(0, int(num.call(6, 0.0)))
	if num.call(8, -1.0) == -1.0:
		p["t"] = true
		p["y"] = terrain_y(Vector2(p["x"], p["z"]))
	else:
		p.erase("t")
		p["y"] = _level(o[8])
	p["name"] = str(o[9]).strip_edges() if o.size() > 9 and o[9] is String else ""
	p["b"] = int(num.call(10, -1.0)) if int(num.call(10, -1.0)) in [0, 1] else -1
	p["h"] = num.call(11, 0.0)
	p["rx"] = num.call(12, 0.0)
	p["rz"] = num.call(13, 0.0)
	if num.call(14, 0.0) > 0.0:
		p["u"] = int(o[14])
	p.erase("p")
	if num.call(15, 0.0) > 0.0:
		p["p"] = int(o[15])
	p.erase("m")
	if o.size() > 16 and Resting.is_side(o[16]):
		p["m"] = str(o[16])  # an overridden mount side
	p["v"] = num.call(17, 1.0) if num.call(17, 1.0) > 0.0 else 1.0
	set_prop_soft(id, num.call(20, 0.0))
	p.erase("sit")
	p.erase("as")
	_read_sit(p, o)
	footing.forget(id)
	_links_ok = false
	var spec: Dictionary = spec_at.call(o, 5)
	var far := o.size() > 18 and _flag(o[18])
	var other: bool = far != p.get("far", false) or _far_fog(o) != p.get("fa", 0.0) or _no_shadow(o) != p.get("ns", false)
	p["ns"] = _no_shadow(o)
	p["far"] = far
	p["fa"] = _far_fog(o)
	if other or (Textures.spec_key(spec) != Textures.spec_key(p["spec"]) and not Props.is_sprite_kind(p["kind"])):
		if not Props.is_sprite_kind(p["kind"]):
			p["spec"] = spec
		_build_prop(p)
	else:
		var n: Node3D = p["node"]
		n.position = Vector3(p["x"], float(p["y"]) + float(p["h"]), p["z"])
		n.rotation = Vector3(p["rx"], p["rot"], p["rz"])
		n.scale = prop_scale(p)
		n.visible = _prop_shown(p)
	if _stones.has(id):
		_stone_moved[id] = true
	sticker_fx.object_moved(id)
	if fx != null:
		fx.weather.object_changed(id)
		if gives_light(id):
			fx.moved = true


# A scene was loaded: cached models it doesn't use are freed (models.gd), and
# with them the shared textures nothing else uses.
func _release_unused_models() -> void:
	var keep := {}
	for o in props.values():
		if Models.is_kind(str(o["kind"])):
			keep[str(o["kind"])] = true
	for k in Road.all_kinds(travel):
		keep[k] = true
	var kits := false
	for list in [rooms, lines]:
		for r in list:
			if Models.is_kit(str(r.get("st", ""))):
				kits = true
	Models.release_unused(keep, kits)


func _level(v) -> float:
	return clampf(snappedf(float(v), 0.01), -MAX_LEVEL, MAX_LEVEL) if _is_num(v) else 0.0


# How an object's height is written into the scene data: there -1 means "sits on the ground", so one that really is at -1 gets a hair less.
static func saved_level(y: float) -> float:
	y = snappedf(y, 0.01)
	return -1.001 if is_equal_approx(y, -1.0) else y


func _is_num(v) -> bool:
	return v is float or v is int


func _pt_ok(q) -> bool:
	return q is Array and q.size() >= 2 and _is_num(q[0]) and _is_num(q[1]) \
		and absf(q[0]) <= 2000 and absf(q[1]) <= 2000


func _flag(v) -> bool:
	return (v is bool and v) or (_is_num(v) and v != 0)


static func floor_key(x: int, z: int) -> String:
	return "%d,%d" % [x, z]


static func wall_key(x: float, z: float, axis: String) -> String:
	return "%.1f,%.1f,%s" % [x, z, axis]


func add_wall(x: float, z: float, axis: String, spec := {}) -> void:
	var key := wall_key(x, z, axis)
	if walls.has(key):
		return
	var n := MeshInstance3D.new()
	n.mesh = wall_mesh_x if axis == "x" else wall_mesh_z
	n.material_override = material_for(spec) if not spec.is_empty() else wall_mat
	n.position = Vector3(x, WALL_HEIGHT / 2.0, z)
	add_child(n)
	walls[key] = {"node": n, "x": x, "z": z, "axis": axis, "spec": spec}
	sticker_fx.surfaces_moved()


# Paints a wall ({} = plain). Returns false if nothing is there.
func paint_wall(x: float, z: float, axis: String, spec: Dictionary) -> bool:
	var w = walls.get(wall_key(x, z, axis))
	if w == null:
		return false
	w["spec"] = spec
	soft_fx.joins.changed(Rect2(x, z, 0.0, 0.0).grow(1.0))
	(w["node"] as MeshInstance3D).material_override = material_for(spec) if not spec.is_empty() else wall_mat
	return true


# ---------------- Shape rooms, doors, roofs ----------------

func add_room(pts: PackedVector2Array, cut: bool, roof: bool, f := {}, w := {}, r := {},
		h := WALL_HEIGHT, bump := [0.0, 1.0], st := "plain", kf := {}, kb := {}) -> bool:
	var clean := PackedVector2Array()
	for q in pts:
		clean.append(Rooms.snap(q))
	pts = clean
	if rooms.size() >= MAX_ROOMS or pts.size() < 3 or Rooms.area(pts) < 0.05 \
			or Geometry2D.triangulate_polygon(pts).is_empty():
		return false  # too small, too many, or its edges cross
	rooms.append({"pts": pts, "cut": cut, "roof": roof, "f": f, "w": w, "r": r,
			"h": maxf(h, 0.01), "b": _clean_bump(bump), "g": 0, "y": edit_level, "st": _style(st), "kf": kf, "kb": kb})
	rebuild_rooms()
	return true


# The top room (latest drawn) whose shape holds the point, or -1.
static func _clean_bump(v) -> Array:
	if v is Array and v.size() >= 2 and (v[0] is float or v[0] is int) and (v[1] is float or v[1] is int):
		return [maxf(float(v[0]), 0.0), maxf(float(v[1]), 0.01)]
	return [0.0, 1.0]


func add_line(a: Vector2, b: Vector2, h := WALL_HEIGHT, w := {}, bump := [0.0, 1.0], st := "plain", kf := {}, kb := {}) -> bool:
	a = Rooms.snap(a)
	b = Rooms.snap(b)
	if lines.size() >= MAX_LINES or a.distance_to(b) < 0.05:
		return false
	lines.append({"a": a, "b": b, "h": maxf(h, 0.01), "w": w, "b2": _clean_bump(bump), "g": 0, "y": edit_level, "st": _style(st), "kf": kf, "kb": kb})
	rebuild_rooms()
	return true


# The line wall nearest to p within reach, or -1.
func line_at(p: Vector2, reach := 0.3) -> int:
	var best := -1
	var best_d := reach
	for i in lines.size():
		if absf(float(lines[i]["y"]) - edit_level) > 0.01:
			continue  # another level
		var d := Geometry2D.get_closest_point_to_segment(p, lines[i]["a"], lines[i]["b"]).distance_to(p)
		if d < best_d:
			best_d = d
			best = i
	return best


func remove_line(i: int) -> bool:
	if i < 0 or i >= lines.size():
		return false
	lines.remove_at(i)
	rebuild_rooms()
	return true


# ---------------- Wall pieces ----------------

# The piece covering exactly this edge, or -1.
func piece_for(edge: Array) -> int:
	var ey: float = edge[2] if edge.size() > 2 else edit_level
	for i in pieces.size():
		var pc: Dictionary = pieces[i]
		if absf(float(pc["y"]) - ey) > 0.01:
			continue
		if (pc["a"].distance_to(edge[0]) < 0.03 and pc["b"].distance_to(edge[1]) < 0.03) \
				or (pc["a"].distance_to(edge[1]) < 0.03 and pc["b"].distance_to(edge[0]) < 0.03):
			return i
	return -1


# The piece for an edge, made if needed (a plain wall until changed).
func ensure_piece(edge: Array) -> int:
	var i := piece_for(edge)
	if i >= 0 or pieces.size() >= MAX_PIECES:
		return i
	pieces.append({"a": edge[0], "b": edge[1], "t": "wall", "f": [{}, {}, {}, {}, {}, {}],
			"y": edge[2] if edge.size() > 2 else edit_level})
	return pieces.size() - 1


# Sets a piece's type ("wall", "none", "window", ...) on edges; rebuilds once.
func set_piece_type(edges: Array, t: String) -> void:
	if not WALL_TYPES.has(t):
		return
	for e in edges:
		var i := ensure_piece(e)
		if i >= 0:
			pieces[i]["t"] = t
			if t != "window":
				pieces[i].erase("ws")
	_drop_plain_pieces()
	request_rebuild()


# A window in the kit wall section at p (on the edit level), replacing one
# already in that section. False if there's no kit wall there.
func add_window(p: Vector2, ws: String) -> bool:
	var i := part_at(p, 0.6)
	if i < 0 or windows.size() >= MAX_WINDOWS:
		return false
	var wp: Dictionary = wall_parts[i]
	if not Models.is_kit(_owner_style(wp["owner"])):
		return false
	var run: Array = wp.get("run", [wp["a"], wp["b"]])
	var a: Vector2 = run[0]
	var b: Vector2 = run[1]
	var q := Geometry2D.get_closest_point_to_segment(p, a, b)
	# Snap to the middle of the kit section it falls in, so one section holds one window.
	var c := _kit_section_mid(a, b, q)
	remove_window(c, Models.KIT_W_M * 0.45)
	windows.append({"p": c, "y": edit_level, "ws": ws.left(40)})
	request_rebuild()
	return true


func remove_window(p: Vector2, reach := 0.8) -> bool:
	for i in windows.size():
		if absf(float(windows[i]["y"]) - edit_level) < 0.01 and (windows[i]["p"] as Vector2).distance_to(p) < reach:
			windows.remove_at(i)
			request_rebuild()
			return true
	return false


# The middle of the kit wall section of a..b that q lies in (as _kit_run lays them out).
func _kit_section_mid(a: Vector2, b: Vector2, q: Vector2, y := edit_level) -> Vector2:
	var length := a.distance_to(b)
	if length < 0.02:
		return q
	var dir := (b - a) / length
	var over := Rooms.DOOR_WIDTH * (Models.KIT_W_M / Models.KIT_OPENING - 1.0) / 2.0
	var t0 := over if _kit_door_end(a, dir, y) else 0.0
	var t1 := length - (over if _kit_door_end(b, -dir, y) else 0.0)
	if t1 - t0 < 0.02:
		return q
	var count := Models.fit_count(t1 - t0, Models.KIT_W)
	var w := (t1 - t0) / count
	var i := clampi(int(floor(((q - a).dot(dir) - t0) / w)), 0, count - 1)
	return a + dir * (t0 + (i + 0.5) * w)


# Makes edges windows with their own kit window style ("window.shutters"); rebuilds once.
func set_piece_window(edges: Array, ws: String) -> void:
	for e in edges:
		var i := ensure_piece(e)
		if i >= 0:
			pieces[i]["t"] = "window"
			pieces[i]["ws"] = ws.left(40)
	request_rebuild()


# Sets one face's texture (FACES index, or -1 = all six) on edges.
func set_piece_face(edges: Array, face: int, spec: Dictionary) -> void:
	for e in edges:
		var i := ensure_piece(e)
		if i < 0:
			continue
		for f in 6:
			if face < 0 or f == face:
				pieces[i]["f"][f] = spec
		if paint_soft >= 0.0:
			soft_fx.piece_painted(i, face, paint_soft)
	_drop_plain_pieces()
	request_rebuild()


func reset_pieces(edges: Array) -> void:
	for e in edges:
		var i := piece_for(e)
		if i >= 0:
			pieces.remove_at(i)
		for pc in pieces:
			if _piece_along(pc, e[0], e[1], e[2]):
				pc.erase("k")
	_drop_plain_pieces()
	request_rebuild()


# ---------------- Textures on kit walls ----------------
# A kit wall has three parts to paint (KIT_PARTS); the room or line gives them its kf
# and kb, a piece's "k" says otherwise for its stretch.

# True when the piece lies along a..b on level y.
func _piece_along(pc: Dictionary, a: Vector2, b: Vector2, y: float) -> bool:
	if absf(float(pc["y"]) - y) > 0.01:
		return false
	return [pc["a"], pc["b"]].all(func(q): return Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q) < 0.03)


# The piece that decides at p on level y (the last one there), or -1.
func _piece_over(p: Vector2, y: float) -> int:
	for i in range(pieces.size() - 1, -1, -1):
		if absf(float(pieces[i]["y"]) - y) < 0.01 \
				and Geometry2D.get_closest_point_to_segment(p, pieces[i]["a"], pieces[i]["b"]).distance_to(p) < 0.03:
			return i
	return -1


# What the wall itself says for a part ({} = the kit's own).
func _kit_wall_spec(owner: Array, part: int) -> Dictionary:
	var list: Array = rooms if owner[0] == "room" else lines
	return list[owner[1]].get("kb" if part == 2 else "kf", {}) if owner[1] >= 0 and owner[1] < list.size() else {}


# The textures of the three parts where piece pi decides (-1 = none); {} = the kit's own.
func _kit_looks(owner: Array, pi: int) -> Array:
	var k: Array = pieces[pi].get("k", []) if pi >= 0 else []
	return range(3).map(func(i):
		if k.is_empty() or k[i].is_empty():
			return _kit_wall_spec(owner, i)
		return {} if k[i] == KIT_OWN else k[i])


# Those as models.gd kit_piece wants them. up: a row above the first, whose foot
# has no base but goes on like the rest of the face.
# plaster: brick walls have no base, their face goes down to the floor.
func _kit_paint(looks: Array, up: bool, plaster: bool) -> Dictionary:
	var out := {}
	for i in 3:
		if not looks[i].is_empty():
			out[["in", "out", "base"][i]] = _kit_mat(looks[i])
	if not plaster:
		out.erase("base")
		if out.has("out"):
			out["base"] = out["out"]
	elif up and not out.is_empty():
		out["base"] = out["out"] if out.has("out") else Models.kit_material("MI_Plaster")
		if not out.has("in") and not out.has("out"):
			return {}
	return out


# Placed in the world like the texture of any other wall, so sections and walls join up.
func _kit_mat(spec: Dictionary) -> Material:
	var key := Textures.spec_key(spec) + "|kit"
	if not _mats.has(key):
		var m := material_for(spec, false, key) as StandardMaterial3D
		m.cull_mode = BaseMaterial3D.CULL_DISABLED  # like the kit's own: its walls are thin sheets
		var depth := Textures.normal_map(str(spec["t"]), int(spec.get("r", 0)))
		if depth != null:
			m.normal_enabled = true
			m.normal_texture = depth
	return _mats[key]


# Which part of kit wall part i a point on its face is: 0 inside, 1 outside, 2 base. -1 = no kit wall.
func kit_part_at(i: int, face: int, y: float) -> int:
	var wp: Dictionary = wall_parts[i]
	if not wp.has("run"):
		return -1
	return 0 if face == 0 else (2 if y < kit_base_top(i) else 1)


# Where the base of kit wall part i ends (its foot, when it has none).
func kit_base_top(i: int) -> float:
	var wp: Dictionary = wall_parts[i]
	if Models.kit_values(_owner_style(wp["owner"])).get("face", "") != "plaster":
		return float(wp["y"])
	return float(wp["y"]) + Models.KIT_BASE_H / Models.KIT_H * Models.UNIT * float(wp["h"]) / Models.fit_count(float(wp["h"]), Models.KIT_H)


# The stretch one click paints around q: the kit's own section, the door, or a whole window wall.
func kit_section(i: int, q: Vector2) -> Array:
	var wp: Dictionary = wall_parts[i]
	if wp.get("lintel", false) or wp["t"] == "window":
		return [wp["a"], wp["b"]]
	var a: Vector2 = wp["run"][0]
	var b: Vector2 = wp["run"][1]
	var length := a.distance_to(b)
	var dir := (b - a) / length
	var over := Rooms.DOOR_WIDTH * (Models.KIT_W_M / Models.KIT_OPENING - 1.0) / 2.0
	var t := (q - a).dot(dir)
	# The door piece reaches past its gap.
	if _kit_door_end(a, dir, wp["y"]) and t < minf(over, length / 2.0):
		return [a - dir * Rooms.DOOR_WIDTH, a]
	if _kit_door_end(b, -dir, wp["y"]) and t > length - minf(over, length / 2.0):
		return [b, b + dir * Rooms.DOOR_WIDTH]
	var mid := _kit_section_mid(a, b, q, wp["y"])
	var first := over if _kit_door_end(a, dir, wp["y"]) else 0.0
	var width := length - first - (over if _kit_door_end(b, -dir, wp["y"]) else 0.0)
	var half := width / Models.fit_count(width, Models.KIT_W) / 2.0
	return [mid - dir * half, mid + dir * half]


# What shows on a part at q ({} = the kit's own).
func kit_look_at(i: int, part: int, q: Vector2) -> Dictionary:
	return kit_looks_at(i, q)[part]


func kit_looks_at(i: int, q: Vector2) -> Array:
	var s := kit_section(i, q)
	return _kit_looks(wall_parts[i]["owner"], _piece_over((s[0] + s[1]) / 2.0, wall_parts[i]["y"]))


# Paints parts of one stretch of kit wall part i. KIT_OWN = the kit's own look, {} = as the wall.
func paint_kit_stretch(i: int, stretch: Array, parts: Array, spec: Dictionary) -> void:
	var wp: Dictionary = wall_parts[i]
	var y: float = wp["y"]
	var pi := piece_for([stretch[0], stretch[1], y])
	if pi < 0:
		var was := _piece_over((stretch[0] + stretch[1]) / 2.0, y)
		var np: Dictionary = pieces[was].duplicate(true) if was >= 0 else {"f": [{}, {}, {}, {}, {}, {}], "y": y}
		np.erase("s")  # (soft ends were the bigger one's)
		np.erase("e")
		np["a"] = stretch[0]
		np["b"] = stretch[1]
		np["t"] = wp["t"]
		pieces.append(np)
		pi = pieces.size() - 1
	_set_kit(pi, wp["owner"], parts, spec)
	_drop_plain_pieces()
	request_rebuild()


# Paints parts of whole wall sections (edges), their doors too.
func paint_kit_edges(edges: Array, parts: Array, spec: Dictionary) -> void:
	for e in edges:
		var on := range(wall_parts.size()).filter(func(i): return wall_parts[i].has("run") and _same_edge(wall_parts[i]["edge"], e))
		if on.is_empty():
			continue
		var owner: Array = wall_parts[on[0]]["owner"]
		if not pieces.any(func(pc): return _piece_along(pc, e[0], e[1], e[2])):
			_set_kit(ensure_piece(e), owner, parts, spec)
			continue
		for i in on:
			var wp: Dictionary = wall_parts[i]
			var mid: Vector2 = (wp["a"] + wp["b"]) / 2.0
			var pi := _piece_over(mid, e[2])
			if pi < 0:
				pieces.append({"a": wp["a"], "b": wp["b"], "t": wp["t"], "f": [{}, {}, {}, {}, {}, {}], "y": e[2]})
				pi = pieces.size() - 1
			_set_kit(pi, owner, parts, spec)
	_drop_plain_pieces()
	request_rebuild()


func _set_kit(pi: int, owner: Array, parts: Array, spec: Dictionary) -> void:
	var pc: Dictionary = pieces[pi]
	var k: Array = pc.get("k", [{}, {}, {}]).duplicate()
	var mid: Vector2 = (pc["a"] + pc["b"]) / 2.0
	for p in parts:
		k[p] = spec
		# Nothing it would hide: no need to say so.
		if spec == KIT_OWN and _kit_wall_spec(owner, p).is_empty() and not range(pieces.size()).any(func(i): return i != pi \
				and pieces[i].has("k") and _piece_along({"a": mid, "b": mid, "y": pc["y"]}, pieces[i]["a"], pieces[i]["b"], pieces[i]["y"])):
			k[p] = {}
	if k.all(func(s): return s.is_empty()):
		pc.erase("k")
	else:
		pc["k"] = k
	if paint_soft >= 0.0:
		for p in parts:
			soft_fx.piece_painted(pi, mini(p, 1), paint_soft)


# What a wall section says itself for a part, read at its first stretch ({} = as the wall).
func kit_edge_spec(edge: Array, part: int) -> Dictionary:
	for wp in wall_parts:
		if wp.has("run") and _same_edge(wp["edge"], edge):
			var pi := _piece_over((wp["a"] + wp["b"]) / 2.0, wp["y"])
			return pieces[pi].get("k", [{}, {}, {}])[part] if pi >= 0 else {}
	return {}


static func _same_edge(x: Array, y: Array) -> bool:
	return absf(float(x[2]) - float(y[2])) < 0.01 and ((x[0].distance_to(y[0]) < 0.03 and x[1].distance_to(y[1]) < 0.03) \
			or (x[0].distance_to(y[1]) < 0.03 and x[1].distance_to(y[0]) < 0.03))


# Pieces that change nothing are forgotten (keeps scene files small).
func _drop_plain_pieces() -> void:
	pieces = pieces.filter(func(pc): return pc["t"] != "wall" or pc.has("lb") or pc.has("sb") or pc.has("vb") or pc.has("k") or pc.has("s") or pc["f"].any(func(f): return not f.is_empty()))


# Light ("lb"), sound ("sb") or sight ("vb") on edges: -1 = as the wall type says, 0 = passes, 1 = blocked.
func set_piece_pass(edges: Array, key: String, v: int) -> void:
	var many := pieces.size()
	for e in edges:
		var i := ensure_piece(e) if v >= 0 else piece_for(e)
		if i < 0:
			continue
		if v < 0:
			pieces[i].erase(key)
		else:
			pieces[i][key] = 1 if v == 1 else 0
	_drop_plain_pieces()
	if pieces.size() != many or v < 0:
		request_rebuild()  # the walls have to know which piece is theirs now
	if fx != null:
		fx.dirty = true


# The drawn wall part nearest to p (within reach) on the map, or -1.
func part_at(p: Vector2, reach := 0.35) -> int:
	var best := -1
	var best_d := reach
	for i in wall_parts.size():
		var wp: Dictionary = wall_parts[i]
		if absf(float(wp["y"]) - edit_level) > 0.01:
			continue
		var d := Geometry2D.get_closest_point_to_segment(p, wp["a"], wp["b"]).distance_to(p)
		if d < best_d:
			best_d = d
			best = i
	return best


func room_at(p: Vector2) -> int:
	for i in range(rooms.size() - 1, -1, -1):
		if absf(float(rooms[i]["y"]) - edit_level) < 0.01 and Geometry2D.is_point_in_polygon(p, rooms[i]["pts"]):
			return i
	return -1


func remove_room(i: int) -> bool:
	if i < 0 or i >= rooms.size():
		return false
	rooms.remove_at(i)
	rebuild_rooms()
	return true


func set_room(i: int, key: String, value) -> void:
	if i >= 0 and i < rooms.size():
		rooms[i][key] = value
		rebuild_rooms()


# A door on the room wall nearest to p (within reach). Returns false if none.
# kind: "gap" (open doorway), "door" or "hidden" (looks like the wall).
func add_door(p: Vector2, kind := "gap", locked := false, door_name := "", door_kit := "") -> bool:
	if doors.size() >= MAX_DOORS:
		return false
	var q = Rooms.nearest_edge_point(shapes_at(edit_level), p, 0.8)
	var li := line_at(p, 0.8)
	if li >= 0:
		var lq := Geometry2D.get_closest_point_to_segment(p, lines[li]["a"], lines[li]["b"])
		if q == null or lq.distance_to(p) < (q as Vector2).distance_to(p):
			q = lq
	if q == null:
		return false
	# Snap to the grid's half squares when that point is still on the wall,
	# so doorways line up with squares (and pathfinding uses them).
	var sq := Vector2(snappedf(q.x, 0.5), snappedf(q.y, 0.5))
	if sq.distance_to(q) < 0.3:
		q = sq
	q = Rooms.snap(q)
	if kind != "gap":
		q = _door_spot(q, edit_level)
		if q == null:
			return false  # the wall is too short for a door leaf
	for i in doors.size():
		if doors[i].distance_to(q) < 0.5 and absf(float(door_info[i]["y"]) - edit_level) < 0.01:
			return false
	doors.append(q)
	door_info.append({"k": kind if DOOR_KINDS.has(kind) else "gap", "lock": locked, "name": door_name.strip_edges(),
			"y": edit_level, "kd": door_kit})
	rebuild_rooms()
	return true


# "x,z,level" with two decimals; + 0.0 turns -0 into 0, as the bot writes it.
static func door_key_of(q: Vector2, y := 0.0) -> String:
	return "%.2f,%.2f,%.2f" % [q.x + 0.0, q.y + 0.0, y + 0.0]


func door_key(i: int) -> String:
	return door_key_of(doors[i], float(door_info[i]["y"]))


# A real door's leaf needs its whole width on one straight edge: a point near a
# corner moves along its edge to fit, or null when the edge is too short.
func _door_spot(q: Vector2, y: float):
	var edges: Array = []
	for sh in shapes_at(y):
		var rings: Array = [sh["outer"]]
		rings.append_array(sh["holes"])
		for ring in rings:
			for i in ring.size():
				edges.append([ring[i], ring[(i + 1) % ring.size()]])
	for l in lines:
		if absf(float(l["y"]) - y) < 0.01:
			edges.append([l["a"], l["b"]])
	var best = null
	var best_d := 0.36
	for e in edges:
		var a: Vector2 = e[0]
		var b: Vector2 = e[1]
		var length := a.distance_to(b)
		if length < 0.01:
			continue
		var dir := (b - a) / length
		var t := (q - a).dot(dir)
		var off := absf((q - a).cross(dir))
		if off >= best_d or t < -0.01 or t > length + 0.01:
			continue
		if length < Rooms.DOOR_WIDTH + 0.02:
			continue
		var half := Rooms.DOOR_WIDTH / 2.0 + 0.01
		best = a + dir * clampf(t, half, length - half)
		best_d = off
	return best


# The door within reach of p, or -1.
func door_at(p: Vector2, reach := 0.8) -> int:
	var best := -1
	var best_d := reach
	for i in doors.size():
		if absf(float(door_info[i]["y"]) - edit_level) > 0.01:
			continue
		var d: float = (doors[i] as Vector2).distance_to(p)
		if d < best_d:
			best_d = d
			best = i
	return best


# The door with this name (any case), or -1.
func door_named(door_name: String) -> int:
	for i in doors.size():
		if str(door_info[i]["name"]).to_lower() == door_name.to_lower():
			return i
	return -1


func set_door(i: int, key: String, value) -> void:
	if i < 0 or i >= doors.size():
		return
	if key == "k" and value != "gap" and not door_info[i].has("m"):
		var q = _door_spot(doors[i], float(door_info[i]["y"]))
		if q == null:
			return  # too short a wall for a door leaf: it stays a doorway
		doors[i] = q
	door_info[i][key] = value
	request_rebuild()


# Opens or closes a door (everyone's copy, from the rules bot). Turns the
# door on its hinge; open doors stop blocking.
func set_door_open(key: String, open: bool, animate := true) -> void:
	if open:
		door_open[key] = true
	else:
		door_open.erase(key)
	var hinge = _door_nodes.get(key)
	if hinge == null or not is_instance_valid(hinge):
		return
	if hinge.has_meta("slide"):  # a sliding door of the scene's 3D model
		var to: Vector3 = hinge.get_meta("shut") + (hinge.get_meta("slide") if open else Vector3.ZERO)
		if animate and is_inside_tree():
			create_tween().tween_property(hinge, "position", to, 0.8).set_trans(Tween.TRANS_SINE)
		else:
			hinge.position = to
		return
	var target: float = hinge.get_meta("closed") + (hinge.get_meta("swing") if open else 0.0)
	if animate and is_inside_tree():
		var tw := create_tween()
		tw.tween_property(hinge, "rotation:y", target, 0.6).set_trans(Tween.TRANS_SINE)
	else:
		hinge.rotation.y = target


# Doors no longer on any wall (after rooms move or go) are dropped.
func prune_doors() -> void:
	var keep: Array = []
	var keep_info: Array = []
	for i in doors.size():
		var d: Vector2 = doors[i]
		var dy: float = door_info[i]["y"]
		var near = Rooms.nearest_edge_point(shapes_at(dy), d, 0.4)
		if near == null and not door_info[i].has("m") and not lines.any(func(l): return absf(float(l["y"]) - dy) < 0.01 \
				and Geometry2D.get_closest_point_to_segment(d, l["a"], l["b"]).distance_to(d) < 0.4):
			continue
		keep.append(d)
		keep_info.append(door_info[i])
	var kept_pieces := pieces.filter(_piece_on_a_wall)
	if keep.size() != doors.size() or kept_pieces.size() != pieces.size():
		doors = keep
		door_info = keep_info
		pieces = kept_pieces  # pieces whose wall moved away or went would restyle a later wall there
		rebuild_rooms()


# True when some room edge or line wall on the piece's level runs along it.
func _piece_on_a_wall(pc: Dictionary) -> bool:
	var y: float = pc["y"]
	var edges: Array = []
	for sh in shapes_at(y):
		var rings: Array = [sh["outer"]]
		rings.append_array(sh["holes"])
		for ring in rings:
			for i in ring.size():
				edges.append([ring[i], ring[(i + 1) % ring.size()]])
	for l in lines:
		if absf(float(l["y"]) - y) < 0.01:
			edges.append([l["a"], l["b"]])
	var pa: Vector2 = pc["a"]
	var pb: Vector2 = pc["b"]
	for e in edges:
		var a: Vector2 = e[0]
		var length := a.distance_to(e[1])
		if length < 0.02:
			continue
		var dir: Vector2 = (e[1] - a) / length
		if absf((pa - a).cross(dir)) > 0.03 or absf((pb - a).cross(dir)) > 0.03:
			continue
		var t0 := clampf(minf((pa - a).dot(dir), (pb - a).dot(dir)), 0.0, length)
		var t1 := clampf(maxf((pa - a).dot(dir), (pb - a).dot(dir)), 0.0, length)
		if t1 - t0 > 0.02:
			return true
	return false


func remove_door(p: Vector2) -> bool:
	for i in doors.size():
		if doors[i].distance_to(p) < 0.8 and absf(float(door_info[i]["y"]) - edit_level) < 0.01:
			doors.remove_at(i)
			door_info.remove_at(i)
			rebuild_rooms()
			return true
	return false


func add_roof(x: int, z: int, spec := {}) -> void:
	var key := floor_key(x, z)
	if roofs.has(key):
		return
	var n := MeshInstance3D.new()
	n.mesh = roof_mesh
	n.material_override = material_for(spec) if not spec.is_empty() else wall_mat
	n.position = Vector3(x, WALL_HEIGHT + FLOOR_THICK / 2.0, z)
	n.visible = sees_roof(WALL_HEIGHT)
	add_child(n)
	roofs[key] = {"node": n, "x": x, "z": z, "spec": spec}
	sticker_fx.surfaces_moved()


func remove_roof(x: int, z: int) -> bool:
	return _remove(roofs, floor_key(x, z))


func show_roofs(on: bool) -> void:
	roofs_visible = on
	_show_ceilings()
	rock.see_through(not on)
	_cut_hull()
	_show_hanging()


func _show_ceilings() -> void:
	for r in roofs.values():
		(r["node"] as Node3D).visible = sees_roof(WALL_HEIGHT)
	for n in _room_root.find_children("*", "MeshInstance3D", true, false):
		if n.has_meta("roof"):
			n.visible = sees_roof(n.get_meta("roof"))
	sticker_fx.levels_changed()


# Does a roof whose underside is at height y show? Hidden ones are only in the way from above.
func sees_roof(y: float) -> bool:
	return roofs_visible or eye_y < y - 0.02


# The GM's camera is at height y now.
func look_from(y: float) -> void:
	var was := eye_y
	eye_y = y
	if roofs_visible or is_equal_approx(was, y):
		return
	var low := minf(was, y)
	var high := maxf(was, y)
	var tops: Array = [WALL_HEIGHT] if not roofs.is_empty() else []
	for e in _roof_shapes:
		tops.append(float(e[1]["y"]) + float(e[1]["h"]))
	if tops.any(func(t): return t - 0.02 > low and t - 0.02 <= high):
		_show_ceilings()


# The ceiling or roof that shows where the ray meets it first: {"point", "spec", "shape", "rooms"
# (all under it), "y" (its level)}, a roof square {"point", "spec", "key"}, or {}.
func ceiling_hit(from: Vector3, dir: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	if absf(dir.y) < 0.0001:
		return best
	for e in _roof_shapes:
		var room: Dictionary = e[1]
		var y := float(room["y"])
		var top := y + float(room["h"])
		var d := (top - from.y) / dir.y
		if d <= 0.0 or not sees_roof(top) or not _shown(y):
			continue
		var q := from + dir * d
		if dir.y > 0.0 and float(room["b"][0]) > 0.0:
			# The bumps of a rough ceiling hang down towards the one below it.
			d = (top - Bumpy.ceiling_drop(Vector2(q.x, q.z), float(room["b"][0]), float(room["b"][1]), Bumpy.seed_of(seed_point(room))) - from.y) / dir.y
			q = from + dir * d
		if d > 0.0 and d < best_d and Rooms.inside([e[0]], Vector2(q.x, q.z)):
			best_d = d
			best = {"point": q, "spec": room["r"], "shape": e[0], "y": y}
	if not roofs.is_empty() and sees_roof(WALL_HEIGHT):
		var d := ((WALL_HEIGHT if dir.y > 0.0 else WALL_HEIGHT + FLOOR_THICK) - from.y) / dir.y
		var q := from + dir * d
		var key := floor_key(roundi(q.x), roundi(q.z))
		if d > 0.0 and d < best_d and roofs.has(key):
			return {"point": q, "spec": roofs[key]["spec"], "key": key}
	if not best.is_empty():
		best["rooms"] = rooms.filter(func(r): return not r["cut"] and r["roof"] and absf(float(r["y"]) - best["y"]) < 0.01 \
				and not Geometry2D.intersect_polygons(r["pts"], best["shape"]["outer"]).is_empty())
	return best


func paint_roof_square(key: String, spec: Dictionary) -> void:
	roofs[key]["spec"] = spec
	(roofs[key]["node"] as MeshInstance3D).material_override = material_for(spec) if not spec.is_empty() else wall_mat


# Every roof and ceiling gets one look, as far as the GM's mask lets it.
func paint_all_roofs(spec: Dictionary) -> void:
	for r in rooms:
		if r["roof"] and may_paint(r["r"]):
			r["r"] = spec
	for k in roofs:
		if may_paint(roofs[k]["spec"]):
			paint_roof_square(k, spec)
	request_rebuild()


# True when there is a floor at p on level y. The ground storey is ground everywhere.
func has_floor(p: Vector2, y := 0.0) -> bool:
	return absf(y) <= 0.01 or _on_terrain(y) or Rooms.inside(shapes_at(y), p) or ground_index_at(p, y) >= 0 or hollow.near(p, y, 1.0) > -INF


# True when a body can stand at p (x, ground height, z): a floor under it and
# no wall through it. Used to check where a rejoining player lands.
func can_stand(p: Vector3, radius: float) -> bool:
	var q := Vector2(p.x, p.z)
	return has_floor(q, p.y) and wall_clearance(q, p.y) >= radius * 0.9 and hollow.gap(p, radius * 0.9) >= 0.0 \
			and (hollow.is_empty() or absf(ground_at(q, p.y) - p.y) < 0.6)  # (not somewhere inside the rock)


# True where a body fits on the floor of level y, and on the same side of a cave's walls as `like` (if given).
func is_free(p: Vector2, y: float, like = null) -> bool:
	if not has_floor(p, y) or wall_clearance(p, y) <= 0.3:
		return false
	if hollow.is_empty():
		return true
	var q := Vector3(p.x, ground_at(p, y), p.y)
	return hollow.gap(q, 0.3) >= 0.0 and (like == null or rock.inside(p, q.y) == rock.inside(Vector2(like.x, like.z), like.y))


# A floor all the way straight from a to b, for feet at height y at a: no gap one falls into, no step too high.
func floor_between(a: Vector2, b: Vector2, y: float) -> bool:
	var n := maxi(ceili(a.distance_to(b) / 0.07), 1)
	for i in n + 1:
		var g := ground_at(a.lerp(b, float(i) / n), y)
		if absf(g - y) > STEP_UP + 0.01:
			return false
		y = g
	return true


# Distance from p to the nearest room wall (INF if there are none).
# (Only walls within about `far` squares count; further ones give INF.)
func wall_clearance(p: Vector2, y := 0.0, far := 2.0) -> float:
	var best := INF
	for i in _segs_near(Rect2(p - Vector2(far, far), Vector2(far, far) * 2.0)):
		if _seg_open(i) or not _seg_meets(i, y):
			continue
		var sg: Array = segments[i]
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, sg[0], sg[1]).distance_to(p))
	return best


const HASH_CELL := 2.0
var _seg_hash := {}            # Vector2i cell -> [segment indices], made when first asked for
var _seg_hash_ok := false


func _hash_segment(i: int) -> void:
	var a: Vector2 = segments[i][0]
	var b: Vector2 = segments[i][1]
	var lo := Vector2i(floori(minf(a.x, b.x) / HASH_CELL), floori(minf(a.y, b.y) / HASH_CELL))
	var hi := Vector2i(floori(maxf(a.x, b.x) / HASH_CELL), floori(maxf(a.y, b.y) / HASH_CELL))
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			var c := Vector2i(x, y)
			if not _seg_hash.has(c):
				_seg_hash[c] = []
			_seg_hash[c].append(i)


# Segment indices whose cells touch the rectangle (each once).
func _segs_near(r: Rect2) -> Array:
	if not _seg_hash_ok:
		_seg_hash_ok = true
		_seg_hash = {}
		for i in segments.size():
			_hash_segment(i)
	var lo := Vector2i(floori(r.position.x / HASH_CELL), floori(r.position.y / HASH_CELL))
	var hi := Vector2i(floori(r.end.x / HASH_CELL), floori(r.end.y / HASH_CELL))
	if (hi.x - lo.x + 1) * (hi.y - lo.y + 1) > 400:
		return range(segments.size())
	var seen := {}
	for y in range(lo.y, hi.y + 1):
		for x in range(lo.x, hi.x + 1):
			for i in _seg_hash.get(Vector2i(x, y), []):
				seen[i] = true
	return seen.keys()


# The room wall a ray meets first: {point, room} (room = the shape's first
# room, whose wall texture it uses), or {}.
# part = index in wall_parts; face = FACES index of the side that was hit.
func room_wall_hit(from: Vector3, dir: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	if not is_same(_wall_boxes_of, wall_parts) or _wall_boxes.size() != wall_parts.size():
		_wall_boxes_of = wall_parts
		_wall_boxes = []
		for wp in wall_parts:
			var wide := Rect2(wp["a"], Vector2.ZERO).expand(wp["b"]).grow(WALL_THICK + float(wp.get("amp", 0.0)) * 1.6)
			_wall_boxes.append(AABB(Vector3(wide.position.x, float(wp["y"]) - 0.01, wide.position.y), Vector3(wide.size.x, float(wp["h"]) + 0.02, wide.size.y)))
	for i in wall_parts.size():
		if _wall_boxes[i].intersects_ray(from, dir) == null:
			continue
		var wp: Dictionary = wall_parts[i]
		if wp["t"] == "none" or not _shown(float(wp["y"])):
			continue  # removed, or on a level the DM has hidden
		var a: Vector2 = wp["a"]
		var b: Vector2 = wp["b"]
		var length := a.distance_to(b)
		var d2 := (b - a) / length
		var mid := (a + b) / 2.0
		var y0: float = float(wp.get("y0", 0.0))
		var h: float = float(wp["h"]) - y0
		var cy: float = float(wp["y"]) + y0 + h / 2.0
		# The wall as a box turned along its segment: test in its own frame
		# (a bumpy wall's box covers its bumps, bumpy.gd wall: away from the floor
		# for a room's wall, both ways for a free-standing one).
		var amp: float = wp.get("amp", 0.0)
		var z_front := 1.0 if (wp["front"] as Vector2).dot(Vector2(-d2.y, d2.x)) > 0.0 else -1.0  # local +z is the left of a->b
		var one_way: bool = amp > 0.0 and wp["owner"][0] == "room"
		var basis := Basis(Vector3.UP, -atan2(d2.y, d2.x))
		var local_from := basis.inverse() * (from - Vector3(mid.x, cy, mid.y))
		var local_dir := basis.inverse() * dir
		var half := Vector3(length / 2.0 + WALL_THICK / 2.0, h / 2.0, WALL_THICK / 2.0 + amp * (0.75 if one_way else 0.4))
		var shift := Vector3(0, 0, -z_front * amp * 0.75 if one_way else 0.0)
		local_from -= shift
		var hit = AABB(-half, half * 2.0).intersects_ray(local_from, local_dir)
		if hit != null:
			var world: Vector3 = basis * (hit + shift) + Vector3(mid.x, cy, mid.y)
			var d := from.distance_to(world)
			if d < best_d:
				var lh: Vector3 = hit
				var face := 0
				var ex := absf(absf(lh.x) - half.x)
				var ey := absf(absf(lh.y) - half.y)
				var ez := absf(absf(lh.z) - half.z)
				if ez <= ex and ez <= ey:
					face = 0 if lh.z * z_front > 0.0 else 1
				elif ey <= ex:
					face = 2 if lh.y > 0.0 else 3
				else:
					face = 4 if lh.x < 0.0 else 5
				if amp > 0.0 and face == 2:
					# A bumpy wall has no top: the line meets a side just below it, or passes over.
					var depth := half.z - lh.z * z_front  # from the front of the box
					if local_dir.z * z_front < 0.0 and depth < amp * (1.0 if one_way else 0.4):
						face = 0
					elif local_dir.z * z_front > 0.0 and half.z * 2.0 - depth < amp * (0.5 if one_way else 0.4):
						face = 1
					else:
						continue
				best_d = d
				best = {"point": world, "owner": wp["owner"], "part": i, "face": face}
	return best


var _wall_boxes: Array[AABB] = []  # around each of wall_parts, bumps included
var _wall_boxes_of: Array = []


# Rebuild once at the end of this frame (drags call this many times).
var _rebuild_queued := false
const EVERYWHERE := Rect2(-1e7, -1e7, 2e7, 2e7)
const BUILD_BUDGET_MS := 4       # a scene load builds this long per frame, then waits a frame
var scene_loading := false       # true while a scene load is still building (main stops walking meanwhile)
var _warm: SceneWarm = null      # does the slow work of the load that is running
var _load_gen := 0               # every load_data / clear() gets a new number: an older load stops
var _build_gen := 0              # every rebuild_rooms gets a new number: an older sliced one stops
var _slice_start := 0            # usec when this frame's share of building began
var _load_total := 1             # items the load builds (for the percent)
var _load_done := 0
var _load_label: CanvasLayer = null
var _load_box: VBoxContainer = null   # in it: the text and the Stop button
var load_stop := Callable()      # the GM's way out of what is being built (dm_mode.gd build): with it there is a Stop button
var quiet_load := false          # main.gd shows its own loading screen: no text here


# One item of a scene load is built: once BUILD_BUDGET_MS is used up, wait a frame.
func _slice() -> void:
	_load_done += 1
	await _breathe()


# The same inside a long item.
func _breathe() -> void:
	if Time.get_ticks_usec() - _slice_start < BUILD_BUDGET_MS * 1000:
		return
	_show_load_progress()
	await get_tree().process_frame
	_slice_start = Time.get_ticks_usec()


func _show_load_progress() -> void:
	if quiet_load or not scene_loading:
		return
	show_work("Loading scene ... %d%%" % mini(99, int(100.0 * _load_done / maxi(_load_total, 1))))


# A text in the middle of the picture, and below it a Stop button while load_stop is there.
func show_work(text: String) -> void:
	if _load_label == null:
		_load_label = CanvasLayer.new()
		_load_label.layer = 100
		var middle := CenterContainer.new()
		middle.set_anchors_preset(Control.PRESET_FULL_RECT)
		middle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_load_box = VBoxContainer.new()
		_load_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new()
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.add_theme_constant_override("outline_size", 6)
		var b := Button.new()
		b.text = "Stop (%s)" % preload("res://input_actions.gd").key_text("cancel")
		b.tooltip_text = "Stops building. The scene is again what it was before."
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		b.pressed.connect(func():
			if load_stop.is_valid():
				load_stop.call())
		_load_box.add_child(l)
		_load_box.add_child(b)
		middle.add_child(_load_box)
		_load_label.add_child(middle)
		add_child(_load_label)
	(_load_box.get_child(0) as Label).text = text
	(_load_box.get_child(1) as Button).visible = load_stop.is_valid()


func hide_work() -> void:
	if _load_label != null:
		_load_label.queue_free()
		_load_label = null


func _end_load() -> void:
	scene_loading = false
	hide_work()


# What was asked for, now: the objects on changed floors belong to the same undo step.
func build_now() -> void:
	_queued_rebuild()


func request_rebuild() -> void:
	if not _rebuild_queued:
		_rebuild_queued = true
		call_deferred("_queued_rebuild")


func _queued_rebuild() -> void:
	if not _rebuild_queued:
		return
	_rebuild_queued = false
	rebuild_rooms()


# The point a room's bumps come from: its first corner, or where that was before the
# room was moved, so that they don't all change with every step.
static func seed_point(room: Dictionary) -> Vector2:
	return room.get("sd", room["pts"][0])


# The seed of a room's bumps; 0 for a smooth one, so that nothing depends on where it is.
static func bump_seed(room: Dictionary) -> int:
	return Bumpy.seed_of(seed_point(room)) if float(room["b"][0]) > 0.0 else 0


# Before a rough room is moved: all rooms of its merged shape remember where their bumps
# come from now.
func keep_bumps(room: Dictionary) -> void:
	if room.has("sd") or room["cut"] or float(room["b"][0]) <= 0.0:
		return
	for s in shapes:
		if absf(float(s["y"]) - float(room["y"])) > 0.01 or Geometry2D.intersect_polygons(s["outer"], room["pts"]).is_empty():
			continue
		var from := seed_point(rooms[s["room"]])
		for r in rooms:
			if not r["cut"] and absf(float(s["y"]) - float(r["y"])) < 0.01 and not Geometry2D.intersect_polygons(s["outer"], r["pts"]).is_empty():
				r["sd"] = from


# The floors the rooms make: each level (height) merges its own rooms.
func merged_rooms() -> Array:
	if built.up_to_date():
		return shapes.duplicate()
	var out: Array = []
	var ys := {}
	for r in rooms:
		ys[float(r["y"])] = true
	var level_list := ys.keys()
	level_list.sort()
	for y in level_list:
		var sub: Array = []
		var index: Array = []
		for i in rooms.size():
			if absf(float(rooms[i]["y"]) - y) < 0.01:
				sub.append(rooms[i])
				index.append(i)
		for sh in Rooms.merge(sub):
			sh["room"] = index[sh["room"]]
			sh["y"] = y
			out.append(sh)
	return out


# Builds the walls, floors, roofs, doors and stairs anew where they changed (room_build.gd);
# sliced: all of them, a few milliseconds per frame. Each level (height) merges its own
# rooms; its meshes go under their own node, so the DM can hide levels.
func rebuild_rooms(sliced := false) -> void:
	_build_gen += 1
	var gen := _build_gen
	if _warm != null:
		_warm.stop()
	sliced = sliced and _warm != null
	_fit_terrain()
	var moved := terrain.take_dirty()
	if sliced or not built.whole:
		_forget_built()
	var some := built.whole  # only what changed
	built.changes()
	if some and moved.has_area():
		for y in _level_roots:
			built.mark(terrain.area_of(moved).grow(0.01), float(y))
	_span_edges = {}
	_ground_levels = {}
	if sliced:
		shapes = []
		var merged = await _warm.off(built.merged)
		if gen != _build_gen:
			return
		shapes = merged
	else:
		shapes = built.merged()
	built.edges(shapes)
	# Real doors (also from older files) sit wholly on one edge, clear of corners.
	for di in doors.size():
		if door_info[di]["k"] != "gap" and not door_info[di].has("m") and (not some or built.is_marked(doors[di], float(door_info[di]["y"]))):
			var q = _door_spot(doors[di], float(door_info[di]["y"]))
			if q != null:
				doors[di] = q
			if sliced:
				await _breathe()
				if gen != _build_gen:
					return
	built.door_changes()
	var had_levels := _level_roots.keys().map(func(y): return [y, _level_roots[y].visible]) if some else []
	if some:
		built.find_stale()
	else:
		_collect_corners()
	_door_claimed = {}
	_kit_door_ends = []
	_kit_posts = {}
	built.take_over(shapes)
	built.forget_gone(shapes)
	if sliced:
		_load_total += shapes.size() + lines.size() + ramps.size()
	for s in shapes:
		for k in ["up", "under"] if not some or built.touched(s, true) else []:
			s.erase(k)
	for s in shapes:
		_build_y = s["y"]
		_cur_root = _level_root(_build_y)
		var room: Dictionary = rooms[s["room"]]
		if not s.has("found") or built.touched(s, true) or s["found_look"] != room["w"]:
			await _build_foundation(s, sliced and _is_big(s, room["b"]))
			if gen != _build_gen:
				return
		var keys: Array = s["edges"].keys()
		for i in keys.size():
			var k: Vector4 = keys[i]
			if s["units"][k] != null:
				continue
			var corner_normals := _corner_normals(s, keys, i) if float(room["b"][0]) > 0.0 else {}
			var ea := Vector2(k.x, k.y)
			var eb := Vector2(k.z, k.w)
			var u := RoomBuild.Unit.new()
			u.owner = ["room", s["room"]]
			u.look = s["look"]
			u.hole = s["edges"][k]
			built.begin(u)
			_build_edge(ea, eb, room["w"], float(room["h"]), u.owner, room["b"], Bumpy.seed_of(seed_point(room)), corner_normals, s)
			built.finish(u, ea, eb, _build_y)
			s["units"][k] = u
			if sliced:
				await _breathe()
				if gen != _build_gen:
					return
		if sliced:
			await _slice()
			if gen != _build_gen:
				return
	# Straight walls drawn on their own. Where one runs along a room's wall or
	# an earlier line wall, only one wall is built there (two in one spot flicker).
	for li in lines.size():
		if built.lines[li] != null:
			continue
		var ln: Dictionary = lines[li]
		_build_y = ln["y"]
		_cur_root = _level_root(_build_y)
		var u := RoomBuild.Unit.new()
		u.owner = ["line", li]
		built.begin(u)
		var keep := _line_spans(li)
		if not keep.is_empty():
			_build_edge(ln["a"], ln["b"], ln["w"], float(ln["h"]), u.owner, ln["b2"], Bumpy.seed_of(ln["a"]), {}, {}, keep)
		built.finish(u, ln["a"], ln["b"], _build_y)
		built.lines[li] = u
		if sliced:
			await _slice()
			if gen != _build_gen:
				return
	await built.make_walls(_warm if sliced else null)
	if gen != _build_gen:
		return
	_door_builds = []
	for u in built.standing(shapes):
		_door_builds.append_array(u.builds)
	if sliced:
		_load_total += _door_builds.size()
	for db in _door_builds.duplicate():
		if db.has("unit"):
			continue
		db["unit"] = RoomBuild.Unit.new()
		built.begin(db["unit"])
		_build_door(db)
		_unit = null
		if sliced:
			await _slice()
			if gen != _build_gen:
				return
	built.gather(shapes)
	_build_hull_doors()
	built.empty_pool()
	# Floors, and the ground around them.
	var near = built.marked_box if some else null
	for s in shapes:
		if not s.has("floor_nodes") or built.touched(s) or s["floor_look"] != _floor_look(s):
			await _build_shape_floor(s, near, sliced)
			if sliced:
				await _slice()
			if gen != _build_gen:
				return
	await _rough_floors(_warm if sliced else null)
	if gen != _build_gen:
		return
	if not some or not _upper_list.is_empty() or grounds.any(func(g): return absf(float(g["y"])) > 0.01):
		for n in _upper_grounds:
			_drop_node(n)
		_upper_grounds = []
		_build_upper_grounds(EVERYWHERE if sliced else near)
	var spots := _lay_sheet()
	if sliced:
		_load_total += spots.size()
		await _warm.many(spots, sheet.plan, func(_at, c):
			sheet.place(c)
			_load_done += 1)
		if gen != _build_gen:
			return
	else:
		sheet.build_chunks(spots, near)
	if not some or not built.marked.is_empty():
		soft_fx.lay(soft_fx.ground, null if scene_loading and not sliced else (near if some else EVERYWHERE))
	if sliced:
		_load_total += soft_fx.waiting()
	while sliced and soft_fx.waiting() > 0:
		soft_fx.work(0.0)
		await _slice()
		if gen != _build_gen:
			return
	# Roofs cover the rooms marked "roof" (merged per level, cuts included).
	_roof_shapes = []
	var rough := {}
	var tops
	if sliced:
		tops = await _warm.off(built.roofed.bind(shapes))
		if gen != _build_gen:
			return
	else:
		tops = built.roofed(shapes)
	for x in tops:
		_roof_shapes.append([x[0], x[1]])
		_build_y = x[2]
		_cur_root = _level_root(_build_y)
		if float(x[1]["b"][0]) > 0.0:
			rough.get_or_add(_build_y, []).append(x)
		await _build_roof(x[0], x[1], sliced)
		if sliced:
			await _slice()
		if gen != _build_gen:
			return
	built.roofs_built(_roof_shapes)
	await _rough_roofs(rough, _warm if sliced else null)
	if gen != _build_gen:
		return
	for ri in ramps.size():
		_build_ramp(ri)
	built.ramps_built()
	_build_y = 0.0
	_cur_root = _room_root
	_add_marks()
	for y in _level_roots.keys():
		if _level_roots[y].get_child_count() == 0:
			_drop_node(_level_roots[y])
			_level_roots.erase(y)
	if some:
		if not built.marked.is_empty():
			_settle_props(null, built.marked_flat())
			sticker_fx.surfaces_moved(false, near)
	else:
		_settle_props()
		sticker_fx.surfaces_moved()
	await soft_fx.lay_walls(sliced)
	if gen != _build_gen:
		return
	built.whole = true
	if not some or had_levels.any(func(x): return x[1] != _shown(float(x[0]))) or levels_shown < INF:
		show_levels(levels_shown)


# Everything that was built goes, but the ground.
func _forget_built() -> void:
	batch.clear()
	for n in _room_root.get_children():
		if n != _ground_root:
			_room_root.remove_child(n)
			n.queue_free()
	built.start_over()
	_level_roots = {}
	_roof_shapes = []
	_filled_ramps = {}
	_upper_grounds = []
	_door_nodes = {}
	_mark_nodes = []
	soft_fx.forget()


# Worth working out in the background: it takes longer than waiting a frame for it.
static func _is_big(s: Dictionary, bump: Array) -> bool:
	return float(bump[0]) > 0.0 or s["outer"].size() + s["holes"].size() * 8 > 40


var _level_roots := {}         # level y -> Node3D holding that level's meshes


func _level_root(y: float) -> Node3D:
	var key := snappedf(y, 0.05)
	if not _level_roots.has(key):
		var n := Node3D.new()
		n.set_meta("lvl", key)
		_room_root.add_child(n)
		_level_roots[key] = n
	return _level_roots[key]


# The DM looks inside: levels above `top` (and objects on them) are hidden.
func show_levels(top: float) -> void:
	levels_shown = top
	_ground_root.visible = _shown(minf(terrain.bottom, 0.0))  # on a level lower than all the ground one looks below it
	_cut_hull()
	for y in _level_roots:
		(_level_roots[y] as Node3D).visible = _shown(float(y))
	for o in props.values():
		(o["node"] as Node3D).visible = _prop_shown(o)
	sticker_fx.levels_changed()


# Shown under the DM's "hide above": levels up to the one shown, and everything
# standing on the terrain (ground-storey houses on hills sit above level 0).
func _shown(y: float) -> bool:
	return y <= levels_shown + 0.01 or (levels_shown >= -0.01 and _on_terrain(y) and _ground_level(y))


# The same for one thing at p, whose level is y: carved caves are never hidden, so what is in them shows too.
func shown_at(p: Vector3, y := p.y) -> bool:
	return _shown(y) or not rock.is_empty() and (rock.at(p + Vector3(0, 0.45, 0)) > -0.05 or rock.at(p - Vector3(0, 0.45, 0)) > -0.05)


var _ground_levels := {}       # level y -> false when all its rooms are upper storeys


func _ground_level(y: float) -> bool:
	if not _ground_levels.has(y):
		var here := shapes_at(y)
		_ground_levels[y] = here.is_empty() or here.any(func(sh): return not _upstairs(sh))
	return _ground_levels[y]


# Merged shapes on one level.
func shapes_at(y: float) -> Array:
	return shapes.filter(func(sh): return absf(float(sh["y"]) - y) < 0.01)


# ---------------- Ramps and stairs ----------------

# A ramp (or stairs) from a (at height y0) to b (at y1), w wide.
func add_ramp(a: Vector2, b: Vector2, w: float, y0: float, y1: float, kind := "ramp", spec := {}, rebuild := true, fill := true) -> bool:
	a = Rooms.snap(a)
	b = Rooms.snap(b)
	if ramps.size() >= MAX_RAMPS or a.distance_to(b) < 0.05:
		return false
	ramps.append({"a": a, "b": b, "w": maxf(w, 0.01), "y0": clampf(y0, -MAX_LEVEL, MAX_LEVEL),
			"y1": clampf(y1, -MAX_LEVEL, MAX_LEVEL), "k": kind if kind in RAMP_KINDS else "ramp", "s": spec, "fill": fill})
	if rebuild:
		request_rebuild()
	return true


# The ramp whose footprint holds p, nearest to p (map), or -1.
func ramp_at(p: Vector2) -> int:
	for i in range(ramps.size() - 1, -1, -1):
		if _ramp_t(ramps[i], p) >= 0.0:
			return i
	return -1


func remove_ramp(i: int) -> bool:
	if i < 0 or i >= ramps.size():
		return false
	ramps.remove_at(i)
	request_rebuild()
	return true


# How far along ramp r the point p is (0 at a, 1 at b), or -1 if it isn't on it.
static func _ramp_t(r: Dictionary, p: Vector2) -> float:
	var a: Vector2 = r["a"]
	var b: Vector2 = r["b"]
	if r["k"] == "spiral":
		# Around the centre a, counter-clockwise (seen from above) from b's side.
		if p.distance_to(a) > a.distance_to(b) or p.distance_to(a) < 0.001:
			return -1.0
		return fposmod((p - a).angle() - (b - a).angle(), TAU) / TAU
	var length := a.distance_to(b)
	var dir := (b - a) / length
	var t := (p - a).dot(dir) / length
	var off := absf((p - a).cross(dir))
	if t < 0.0 or t > 1.0 or off > float(r["w"]) / 2.0:
		return -1.0
	return t


# The surface height of ramp r at p (stairs: the step there).
static func _ramp_height(r: Dictionary, t: float) -> float:
	var y0: float = r["y0"]
	var y1: float = r["y1"]
	if r["k"] == "stairs" or r["k"] == "spiral":
		var steps := _ramp_steps(r)
		var k := clampi(floori(t * steps), 0, steps - 1)
		# Going up, each tread is a step above the last; going down, the first is the top.
		return y0 + (y1 - y0) * (float(k + 1) if y1 > y0 else float(k)) / steps
	return lerpf(y0, y1, t)


# How high the underside of ramp r is there: a filled one has none (-INF).
static func _ramp_under(r: Dictionary, t: float) -> float:
	return -INF if r["fill"] else _ramp_height(r, t) - Stairs.UNDER


static func _ramp_steps(r: Dictionary) -> int:
	var run: float = (r["a"] as Vector2).distance_to(r["b"])
	return Stairs.steps(absf(float(r["y1"]) - float(r["y0"])), run * TAU * 0.6 if r["k"] == "spiral" else run)


func _build_ramp(i: int) -> void:
	var r: Dictionary = ramps[i]
	if built.ramp_stands(i) or r.get("h", false):
		return  # (the last one: walkable only, a model shows the steps)
	var base := minf(r["y0"], r["y1"])
	var below := _ramp_below(r)
	var n := MeshInstance3D.new()
	n.mesh = Stairs.mesh(r, _ramp_steps(r), below)
	n.transform = Stairs.place(r)
	n.material_override = _stair_mat(r["s"])
	n.set_meta("ramp", i)
	_level_root(base).add_child(n)
	built.ramp_nodes[i] = n
	if r["fill"]:
		n.set_meta("below", below)
		n.set_meta("terrain", true)
		_filled_ramps[i] = n


# On uneven ground a filled one goes down to the lowest ground under it: how far.
func _ramp_below(r: Dictionary) -> float:
	var base := minf(r["y0"], r["y1"])
	if not r["fill"] or not _on_terrain(base) or Rooms.inside(shapes_at(base), r["a"] if r["y0"] <= r["y1"] else r["b"]):
		return 0.0
	var box := Rect2(r["a"], Vector2.ZERO).expand(r["b"]).grow(float(r["w"]) / 2.0)
	if r["k"] == "spiral":
		box = Rect2(r["a"], Vector2.ZERO).grow((r["a"] as Vector2).distance_to(r["b"]))
	return maxf(0.0, base - terrain.range_in(box).x + 0.1)


# Stairs bring their own texture places (stairs.gd) and shades.
func _stair_mat(spec: Dictionary) -> Material:
	var key := "stairs|" + (Textures.spec_key(spec) if not spec.is_empty() else "")
	if _mats.has(key):
		return _mats[key]
	var m: StandardMaterial3D
	if spec.is_empty():
		m = wall_mat.duplicate()
		_mats[key] = m
	else:
		m = material_for(spec, true, key)
		m.uv1_triplanar = false
	m.vertex_color_use_as_albedo = true
	return m


# ---------------- Height under a body ----------------


# The highest floor or stairs at p from `best` up to `reach` (on_floor and on_ramp say which), or `best` itself.
# sunk: only floors below 0 and stairs that lead below 0.
func _highest_at(p: Vector2, best: float, reach: float, sunk := false) -> float:
	for sh in shapes:
		var y: float = sh["y"]
		if sunk and y > -0.01:
			continue
		if y >= best and y <= reach and _shape_box(sh).has_point(p) and Rooms.inside([sh], p):
			best = y
			on_floor = sh
	for g in grounds:
		var y: float = g["y"]
		if absf(y) < 0.01 or (sunk and y > 0.0):
			continue  # storey-0 ground lies on the terrain (counted above)
		if y > best and y <= reach and Rooms.inside([g], p):
			best = y
			on_floor = g
	for r in ramps:
		if sunk and minf(r["y0"], r["y1"]) > -0.01:
			continue
		var t := _ramp_t(r, p)
		if t >= 0.0:
			var h := _ramp_height(r, t) if _post_depth(r, p) <= 0.0 else maxf(r["y0"], r["y1"])
			if h > best and h <= reach:
				best = h
				on_ramp = true
	return best


# The ground height at p for a body whose feet are at from_y: the highest floor,
# ramp or stair at or below from_y + STEP_UP (so bodies climb ramps and small
# steps, and fall off edges).
var on_floor = null            # what it found: the merged room or ground there; null = the terrain
var on_ramp := false           # ... or stairs


func ground_at(p: Vector2, from_y: float) -> float:
	on_floor = null
	on_ramp = false
	var best := 0.0
	var reach := from_y + STEP_UP
	# The terrain is solid ground: always under the feet however steep the climb,
	# except inside buildings standing on it (cut away there).
	var cave := rock.floor_at(p, from_y)
	if cave > -INF:
		best = cave
		on_floor = {"rock": true, "y": cave}
	elif not Rooms.inside(_terrain_shapes(), p):
		var ground: float = terrain.height_at(p.x, p.y)
		# Under the ground: one gets there by stairs that lead down, and is there with one's feet below 0.
		var under := from_y < -0.01 and from_y < ground - 0.01
		best = _highest_at(p, -INF, reach, true)
		if best == -INF or best > ground - 0.01 or not (under or on_ramp) or (best < from_y - STEP_UP and not (under and reach < ground)):
			best = ground
			on_floor = null
			on_ramp = false
	else:
		best = minf(best, _bare_y(p, null))  # a building's own floor, in ground dug out below 0
	var built_in := hull.floor_at(p, from_y)  # the scene's own 3D model
	if built_in > best:
		best = built_in
		on_floor = {"rock": true, "y": built_in}
	return _highest_at(p, best, reach)


# The one rule for the floor under whoever or whatever is at p on height y: put there, walking,
# lying, loaded. The same as ground_at(), but nothing falls through a carved cave's rock to the
# bottom of the world: just in its wall, the cave's own floor beside it counts. far: put there with
# only a rough idea of the height, so any floor of the cave there will do, the nearest first.
func floor_under(p: Vector2, y: float, far := false) -> float:
	var g := ground_at(p, y)
	if hollow.is_empty() or on_ramp or (on_floor != null and on_floor.has("rock")) or (g > y - 0.6 and not far):
		return g
	var got := -INF
	for r in [0.0, 0.25, 0.5, 1.0]:
		for i in (8 if r > 0.0 else 1):
			got = maxf(got, hollow.near(p + Vector2.from_angle(i * TAU / 8.0) * r, y, 1.5))
		if got > g and g <= y - 0.6:
			return got
	if far and on_floor == null and not rock.is_empty():
		var d := 1.5
		while d < 2000.0:
			got = rock.near(p, y, d)
			if got > g:
				return got
			d *= 1.5
	return g


# Where one comes to stand who goes from `from` towards `to`, on the floors there. Only from a carved
# cave's floor do its walls stop them; elsewhere it is just the floor at `to`.
func spot_towards(from: Vector3, to: Vector2) -> Vector3:
	if hollow.near(Vector2(from.x, from.z), from.y, 0.6) == -INF or not hollow.inside(Vector2(from.x, from.z), from.y):
		return Vector3(to.x, floor_under(to, from.y), to.y)
	var at := from
	var n := ceili(Vector2(from.x, from.z).distance_to(to) / 0.2)
	for i in n:
		var next := slide_move(at, (Vector3(to.x, at.y, to.y) - at) / float(n - i), 0.25)
		next.y = floor_under(Vector2(next.x, next.z), at.y)
		if absf(next.y - at.y) > 1.0:
			break  # (over the edge of a ledge)
		at = next
	return at


# ---------------- Terrain (terrain.gd) ----------------

# True when level y is the ground storey standing on the terrain.
func _on_terrain(y: float) -> bool:
	return y >= minf(terrain.bottom, 0.0) - 0.01 and y <= terrain.top + 0.01


const ON_CELL := 8.0
var _on_cells := {}            # the same by squares of 8 x 8 (terrain_y)
var _on_shapes: Array = []     # what _terrain_shapes() found last, and for which state
var _on_state := Vector4.INF


# Merged shapes standing on the terrain (it is cut away inside them). Asked for every
# point on the ground, so looked up anew only when rooms or the ground's range changed.
func _terrain_shapes() -> Array:
	var state := Vector4(_build_gen, shapes.size(), terrain.top, terrain.bottom)
	if state != _on_state:
		_on_state = state
		_on_shapes = shapes.filter(func(sh): return _on_terrain(float(sh["y"])) and not _upstairs(sh))
		_on_cells = {}
		for sh in _on_shapes:
			var box := _shape_box(sh)
			for x in range(floori(box.position.x / ON_CELL), floori(box.end.x / ON_CELL) + 1):
				for z in range(floori(box.position.y / ON_CELL), floori(box.end.y / ON_CELL) + 1):
					(_on_cells.get_or_add(Vector2i(x, z), []) as Array).append(sh)
	return _on_shapes


func _shape_box(sh: Dictionary) -> Rect2:
	if not sh.has("bb"):
		sh["bb"] = Areas.bbox(sh["outer"])
	return sh["bb"]


# How high the ground is around a merged room, on average.
func _ground_round(sh: Dictionary) -> float:
	var ring: PackedVector2Array = sh["outer"]
	var ground := 0.0
	for i in ring.size():
		var q := (ring[i] + ring[(i + 1) % ring.size()]) / 2.0
		ground += terrain.height_at(q.x, q.y) / ring.size()
	return ground


# True for a room over another room, when the ground around it is nearer to the lower one's
# floor: an upper storey. It gets no foundation and doesn't cut the terrain, however high the
# hills are elsewhere. (A hall on a hill with a cellar below stands on the ground itself.)
func _upstairs(sh: Dictionary) -> bool:
	if sh.has("up"):
		return sh["up"]
	var y: float = sh["y"]
	if not sh.has("under"):
		sh["under"] = -INF  # the highest floor below it
		var bb := Areas.bbox(sh["outer"])
		for lo in shapes:
			var ly: float = lo["y"]
			if ly < y - 0.01 and ly > float(sh["under"]) and Areas.bbox(lo["outer"]).intersects(bb) and _overlap(sh, lo):
				sh["under"] = ly
	sh["up"] = false
	if _buried(sh):
		sh["up"] = true
		return true
	if float(sh["under"]) > -INF:
		var ground := _ground_round(sh)
		sh["up"] = y - ground > ground - float(sh["under"])
	return sh["up"]


# A cellar: its floor is below 0, and the ground around it nearer to its ceiling than to its floor. It leaves the ground above it whole.
func _buried(sh: Dictionary) -> bool:
	var y: float = sh["y"]
	return y < -0.01 and _ground_round(sh) - y > float(rooms[sh["room"]]["h"]) / 2.0


# True when two merged rooms share floor space (a shared wall doesn't count).
func _overlap(a: Dictionary, b: Dictionary) -> bool:
	var parts := Geometry2D.intersect_polygons(a["outer"], b["outer"])
	for h in a["holes"] + b["holes"]:
		var left: Array[PackedVector2Array] = []
		for q in parts:
			left.append_array(Geometry2D.clip_polygons(q, h))
		parts = left
	return parts.any(func(q): return Rooms.area(q) > 0.05)


# Where something on storey 0 stands at p: a building's floor there, else the terrain.
func terrain_y(p: Vector2, near = null) -> float:  # near: the only ones of _terrain_shapes() to look at
	if hollow.is_empty():
		return _bare_y(p, near)
	var y := _bare_y(p, near)
	var cave := hollow.low(p, y, _in_house)
	return cave if cave > -INF else y


var _in_house := false         # what _bare_y() found: a building's floor


func _bare_y(p: Vector2, near) -> float:
	_in_house = false
	if near == null:
		_terrain_shapes()
		near = _on_cells.get(Vector2i(floori(p.x / ON_CELL), floori(p.y / ON_CELL)), [])
	for sh in near:
		if _shape_box(sh).has_point(p) and Rooms.inside([sh], p):
			_in_house = true
			return float(sh["y"])
	return terrain.height_at(p.x, p.y)


# The terrain reaches under everything built and laid.
func _fit_terrain() -> void:
	var boxes: Array = rooms.map(func(r): return Areas.bbox(r["pts"]))
	for g in grounds:
		if absf(float(g["y"])) < 0.01:
			boxes.append(Ground.box_of(g))
	if not boxes.is_empty():
		terrain.cover(boxes.reduce(func(a, b): return a.merge(b)).grow(1.0))


# What lies on the ground storey, for its sheet. Returns the chunks to make anew
# (r: only what is there changed).
func _lay_sheet(r = null) -> Array:
	if sheet == null:
		sheet = TerrainSheet.new()
		sheet.root = _ground_root
	sheet.terrain = terrain
	sheet.set_base(_base_material())
	var list: Array = []
	for u in [true, false]:
		for g in grounds:
			if g["u"] == u and absf(float(g["y"])) < 0.01:
				var key := "=" + Textures.spec_key(g["f"])
				sheet.over[key] = ground_material(g["f"])
				soft_fx.specs[key] = g["f"]
				list.append({"area": [g], "bb": Ground.box_of(g), "key": key})
	_cutting = {}
	for i in shapes.size():
		if _on_terrain(float(shapes[i]["y"])) and not _upstairs(shapes[i]):
			_cutting[i] = true
			list.append({"area": [shapes[i]], "bb": _shape_box(shapes[i]), "key": null})
	sheet.build_beyond()
	return sheet.set_layers(list, r)


func _base_material() -> Material:
	if travel.get("on"):
		return road.material()
	return material_for(base) if not base.is_empty() else floor_mat


# What an area on other ground of the same height is drawn with: a few steps of the depth
# picture nearer to the eye, so it never flickers with what goes on under its edges.
# (Those steps get coarse far away: any more, and ground is drawn over walls.)
func ground_material(spec: Dictionary) -> Material:
	var key := Textures.spec_key(spec) + "|ground"
	if _mats.has(key):
		return _mats[key]
	var m: StandardMaterial3D
	if spec.is_empty():
		m = floor_mat.duplicate()
		_mats[key] = m
	else:
		m = material_for(spec, false, key)
	m.use_z_clip_scale = true
	m.z_clip_scale = 0.999998
	return m


func set_base(spec: Dictionary) -> void:
	base = spec
	if sheet != null:
		sheet.set_base(_base_material())
		if not soft.is_empty() and not scene_loading and not _rebuild_queued:
			soft_fx.base_changed()
			soft_fx.joins.changed(EVERYWHERE)


# Ground areas changed inside r: draws the ground there anew, on every level.
func ground_changed(r: Rect2) -> void:
	if scene_loading or _rebuild_queued or sheet == null:
		request_rebuild()
		return
	grounds = grounds.filter(func(g): return not _is_sliver(g))
	ground_gen += 1
	_fit_terrain()
	for at in _lay_sheet(r):
		sheet.build_chunk(at, r)
	soft_fx.lay(soft_fx.ground, r)
	built.marked = {}
	built.grounds_changed()
	for s in shapes:
		if _shape_box(s).intersects(r):
			built.mark(r, s["y"])
			_build_shape_floor(s, r)
	_rough_floors()
	var upper := grounds.filter(func(g): return absf(float(g["y"])) > 0.01)
	if upper.size() != _upper_list.size() or range(upper.size()).any(func(i): return not is_same(upper[i], _upper_list[i])):
		_build_gen += 1
		_ground_levels = {}
		for n in _upper_grounds:
			_drop_node(n)
		_upper_grounds = []
		_build_upper_grounds(r)
	sticker_fx.surfaces_moved(true, r)
	if levels_shown < INF:
		show_levels(levels_shown)


# A building on the terrain: its outline carried down below the lowest ground under it.
func _build_foundation(s: Dictionary, sliced := false) -> void:
	if s.get("found") != null:
		_drop_node(s["found"])
	s["found"] = null
	var y: float = s["y"]
	var room: Dictionary = rooms[s["room"]]
	s["found_look"] = room["w"]
	if not _on_terrain(y) or _upstairs(s):
		return
	var span: Vector2 = terrain.range_in(_shape_box(s))
	var bottom := minf(span.x, y) - 0.2
	var mi := MeshInstance3D.new()
	var make := Terrain.skirt.bind(s["outer"], WALL_THICK / 2.0, y + FLOOR_THICK / 2.0, bottom)
	if sliced:
		var gen := _build_gen
		var got = await _warm.off(make)
		if gen != _build_gen:
			mi.free()
			return
		mi.mesh = got
	else:
		mi.mesh = make.call()
	mi.material_override = material_for(room["w"]) if not room["w"].is_empty() else wall_mat
	mi.set_meta("terrain", true)
	_level_root(y).add_child(mi)
	s["found"] = mi


func _drop_node(n: Node) -> void:
	n.get_parent().remove_child(n)
	n.queue_free()


# ---------------- The scene's own 3D model (scene_model.gd) ----------------

var _hull_waits := false       # a load waits for it


# It is there, or changed, or went.
func _on_hull() -> void:
	if _hull_waits:
		return
	request_rebuild()
	_cut_hull()
	rock_changed(EVERYWHERE)
	sticker_fx.surfaces_moved()


# From above (Roofs off, or Hide above) one looks into it, a little above the build level.
func _cut_hull() -> void:
	hull.cut_at(INF if roofs_visible and levels_shown == INF else minf(levels_shown, edit_level) + SceneModel.CUT)


# Its doors open and shut like all others; what is a door is decided in `doors` (its last entry).
func _build_hull_doors() -> void:
	hull.set_process(true)  # (a door that came or went changes its walls)
	for key in _door_nodes.keys():
		if not is_instance_valid(_door_nodes[key]) or hull.is_ancestor_of(_door_nodes[key]):
			_door_nodes.erase(key)
	for i in doors.size():
		var leaf: Dictionary = hull.leaves.get(door_info[i].get("m", ""), {})
		if leaf.is_empty():
			continue
		var node: Node3D = leaf["node"]
		node.visible = door_info[i]["k"] != "gap"
		if not node.visible:
			continue
		var key := door_key(i)
		_build_y = leaf["y"]
		_add_collision(leaf["a"], leaf["b"], leaf["h"], ["model", i], key)
		_seg_hash_ok = false
		_door_nodes[key] = node
		set_door_open(key, door_open.has(key), false)
	_build_y = 0.0


# All doors that were found in it become doors of the scene. How many are new.
func add_hull_doors() -> int:
	var had := {}
	for info in door_info:
		had[info.get("m", "")] = true
	var n := 0
	for name in hull.found_doors():
		if not had.has(name):
			var at: Vector3 = hull.door_middle(name)
			doors.append(Vector2(snappedf(at.x, 0.01), snappedf(at.z, 0.01)))
			door_info.append({"k": "door", "lock": false, "name": "", "y": _level(at.y), "kd": "", "m": name})
			n += 1
	if n > 0:
		hull.set_process(true)
	return n


# Another place, size or turn for it; its doors go along. {} = none.
func set_hull(d: Dictionary) -> void:
	var was: Dictionary = hull.spec
	var now := SceneModel.clean(d)
	if was == now:
		return
	for i in range(doors.size() - 1, -1, -1):
		if not door_info[i].has("m"):
			continue
		if SceneModel.key_of(now) != SceneModel.key_of(was):
			doors.remove_at(i)
			door_info.remove_at(i)
			continue
		var at := SceneModel.place_of(now) * SceneModel.place_of(was).affine_inverse() * Vector3(doors[i].x, door_info[i]["y"], doors[i].y)
		doors[i] = Vector2(snappedf(at.x, 0.01), snappedf(at.z, 0.01))
		door_info[i]["y"] = _level(at.y)
	hull.load_data(now)
	if hull.is_empty():
		_on_hull()


# A carved cave was changed there: what stands on its floors comes along.
func rock_changed(area: Rect2) -> void:
	_settle_props(area)
	fx.weather.ground_changed(area)


# Objects without their own height sit on the ground again (rooms or terrain changed).
# area: only the ground there changed; cells (room_build.gd marked_flat): only the rooms there.
func _settle_props(area = null, cells = null, sliced := false) -> void:
	var lg := _load_gen
	for e in effects.values():  # effects stand on the ground too
		(e["node"] as Node3D).position.y = _effect_y(e)
	if cells != null:
		var c := RoomBuild.CELL
		var near := built.marked_box.grow(c)
		settled_at = Time.get_ticks_usec()
		for id in props:
			var o: Dictionary = props[id]
			if o.has("seat") and near.has_point(Vector2(o["x"], o["z"])) and cells.has(Vector2i(floori(o["x"] / c), floori(o["z"] / c))):
				if o.get("t", false):
					o["y"] = terrain_y(Vector2(o["x"], o["z"]))
				(o["node"] as Node3D).position.y = float(o["y"]) + float(o.get("h", 0.0))
				_follow(id)
				footing.floor_built(id)
			elif near.has_point(Vector2(o["x"], o["z"])) and o.get("t", false) and cells.has(Vector2i(floori(o["x"] / c), floori(o["z"] / c))) and o["node"] != null:
				var y := terrain_y(Vector2(o["x"], o["z"]))
				if y != float(o["y"]):
					o["y"] = y
					(o["node"] as Node3D).position.y = y + float(o.get("h", 0.0))
					_follow(id)
		if not _stones.is_empty():
			var waiting := {}  # those of the change before may still wait: they stay
			for o in _stone_todo:
				waiting[o["node"]] = true
			if not pieces.is_empty():  # the nearest wall may have a look of its own
				cells = built.marked_flat(STONE_CELL * 2.0)
				near = near.grow(STONE_CELL * 2.0)
			for o in _stones.values():
				if not near.has_point(Vector2(o["x"], o["z"])):
					continue
				if cells.has(Vector2i(floori(o["x"] / c), floori(o["z"] / c))) and not waiting.has(o["node"]):
					_stone_todo.append(o)
		return
	if area != null:
		var moved: Array = []
		for id in props:
			var o: Dictionary = props[id]
			if o.get("t", false) and (area as Rect2).has_point(Vector2(o["x"], o["z"])) and o["node"] != null:
				var y := terrain_y(Vector2(o["x"], o["z"]))
				if y != float(o["y"]):
					o["y"] = y
					(o["node"] as Node3D).position.y = y + float(o.get("h", 0.0))
					moved.append(id)
		for id in moved:
			_follow(id)  # (only once all have their height)
			if _stones.has(id):
				_skin_stone(props[id])
		return
	for o in props.values():
		if o.get("t", false) and o["node"] != null:
			o["y"] = terrain_y(Vector2(o["x"], o["z"]))
			(o["node"] as Node3D).position.y = float(o["y"]) + float(o.get("h", 0.0))
	for id in props:
		if props[id].get("t", false) and props[id]["node"] != null:
			_follow(id)  # what stands on them rises and falls with the ground
	for o in _stones.values():
		_skin_stone(o)
		if sliced:
			await _breathe()
			if lg != _load_gen:
				return


# Other heights (scene data, or null for flat): undo, and the GM's changes at the players.
func set_terrain(d) -> void:
	var t := _read_terrain(d)
	if t == null:
		terrain.clear()
	elif not terrain.take(t):
		_replace_terrain(t)
		rebuild_rooms()
		return
	rebuild_terrain()


# Another terrain in place of this one (null = flat); rebuild_rooms has to follow.
func _replace_terrain(t: Terrain) -> void:
	built.whole = false
	if t == null:
		t = Terrain.new()
		t.setup(Rect2(), 1.0)
	terrain = t
	if sheet != null:
		sheet.free_nodes()
		soft_fx.forget_ground()


# Redraws what follows the terrain where its heights changed since the last time: the
# ground under the brush, foundations, filled stairs and objects there. What it costs
# depends on the size of the change, not of the scene, so it runs every frame while the
# DM shapes the ground.
func rebuild_terrain() -> void:
	var d := terrain.take_dirty()
	if not d.has_area():
		return
	var area := terrain.area_of(d).grow(0.01)
	water.ground_moved(area)
	if sheet == null:
		return
	terrain_rev += 1
	_ground_levels = {}
	for sh in shapes:
		if _shape_box(sh).grow(0.01).intersects(area):
			sh.erase("up")  # the ground around it may have changed
	_on_state = Vector4.INF
	# Buildings that now stand on the ground, or no longer do (hills reached their floor).
	var now := {}
	var turned := false
	for i in shapes.size():
		if _on_terrain(float(shapes[i]["y"])) and not _upstairs(shapes[i]):
			now[i] = true
		if now.has(i) != _cutting.has(i):
			turned = true
			area = area.merge(_shape_box(shapes[i]))
		if now.has(i) != _cutting.has(i) or (now.has(i) and _shape_box(shapes[i]).intersects(area)):
			_build_foundation(shapes[i])
	_cutting = now
	sheet.refresh(d)
	soft_fx.ground_moved(area)
	if turned or terrain.box() != sheet.reach():
		for at in _lay_sheet():
			sheet.build_chunk(at)
		soft_fx.lay(soft_fx.ground)
	if turned:
		cutting_gen += 1
	for i in _filled_ramps.keys():
		if _ramp_below(ramps[i]) != float(_filled_ramps[i].get_meta("below")):
			built.drop_ramp(i)
			_build_ramp(i)
	_settle_props(area)
	sticker_fx.surfaces_moved(true, area)
	if fx != null:
		fx.weather.ground_changed(area)
		fx.fog.ground_changed(area)
	if levels_shown < INF:
		show_levels(levels_shown)


# How deep a body at p with its feet at from_y would be in a ramp or stair (more than
# it can step up; under a floating one: the head room it lacks). 0 = nothing in the way.
func _ramp_depth(p: Vector2, from_y: float) -> float:
	var deep := 0.0
	for r in ramps:
		var t := _ramp_t(r, p)
		if t < 0.0 or minf(r["y0"], r["y1"]) >= from_y + BODY_HEIGHT:
			continue
		var h := _ramp_height(r, t)
		if h > from_y + STEP_UP:
			deep = maxf(deep, h - from_y if r["fill"] else from_y + HEAD_ROOM - _ramp_under(r, t))
		if maxf(r["y0"], r["y1"]) > from_y + STEP_UP:
			deep = maxf(deep, _post_depth(r, p))
	return deep


# How deep p is in the post of floating spiral stairs, 0 = not at all.
static func _post_depth(r: Dictionary, p: Vector2) -> float:
	if r["k"] != "spiral" or r["fill"]:
		return 0.0
	return maxf(0.0, Stairs.post((r["a"] as Vector2).distance_to(r["b"])) - p.distance_to(r["a"]))


# owner = ["room", index] or ["line", index]; bump = [amount, size].
static func _pt_key(p: Vector2) -> String:
	return "%.2f,%.2f" % [p.x, p.y]


# For every corner of a shape's outline and holes: the average of the two
# walls' facings there (bumpy walls push along it).
func _corner_normals(s: Dictionary, keys: Array, i: int) -> Dictionary:
	var k: Vector4 = keys[i]
	var before := i - 1
	var after := i + 1
	# (The first and last edge of an outline: look for the one beside it.)
	if i == 0 or not _meet(keys[before], k):
		before = i
		while before < keys.size() - 1 and _meet(keys[before], keys[before + 1]) and not _meet(keys[before], k):
			before += 1
	if after == keys.size() or not _meet(k, keys[after]):
		after = i
		while after > 0 and _meet(keys[after - 1], keys[after]) and not _meet(k, keys[after]):
			after -= 1
	var out := {}
	for pair in [[keys[before], k], [k, keys[after]]]:
		var p: Vector4 = pair[0]
		var q: Vector4 = pair[1]
		var d1 := Vector2(p.z - p.x, p.w - p.y).normalized()
		var d2 := Vector2(q.z - q.x, q.w - q.y).normalized()
		out[_pt_key(Vector2(q.x, q.y))] = (Vector2(-d1.y, d1.x) + Vector2(-d2.y, d2.x)).normalized()
	return out


static func _meet(a: Vector4, b: Vector4) -> bool:
	return a.z == b.x and a.w == b.y


# One edge of a room outline or a line wall: cut by doorways, split where wall
# pieces change it, then built part by part.
func _build_edge(ea: Vector2, eb: Vector2, spec: Dictionary, height: float, owner: Array, bump: Array, seed: int,
		corner_normals: Dictionary, shape: Dictionary, keep := []) -> void:
	var cut: Array = []
	var level_doors: Array = []
	for di in doors.size():
		if absf(float(door_info[di]["y"]) - _build_y) < 0.01:
			level_doors.append(doors[di])
	Rooms._door_cut(ea, eb, level_doors, cut)
	if owner[0] == "room" and not ramps.is_empty():
		cut = _open_at_stairs(cut, shape.get("holes", []), ea)
	var length := ea.distance_to(eb)
	if not keep.is_empty() and length > 0.01:
		# Only the stretches no other wall covers (keep = [[t0, t1], ...] along ea->eb).
		var d0 := (eb - ea) / length
		var clipped: Array = []
		for seg in cut:
			var s0: float = ((seg[0] as Vector2) - ea).dot(d0)
			var s1: float = ((seg[1] as Vector2) - ea).dot(d0)
			for k in keep:
				var t0 := maxf(s0, float(k[0]))
				var t1 := minf(s1, float(k[1]))
				if t1 - t0 > 0.02:
					clipped.append([ea + d0 * t0, ea + d0 * t1])
		cut = clipped
	if length > 0.01:
		var dir := (eb - ea) / length
		var side := Vector2(-dir.y, dir.x)
		var front := side
		if owner[0] == "room" and _unit.hole:
			front = -side
		if Models.is_kit(_owner_style(owner)):
			_kit_post(ea, height, _owner_style(owner), dir, -front)
			if owner[0] == "line":
				_kit_post(eb, height, _owner_style(owner), -dir, -front)
		for di in doors.size():
			if absf(float(door_info[di]["y"]) - _build_y) > 0.01:
				continue
			var dv: Vector2 = doors[di]
			var t := (dv - ea).dot(dir)
			if absf((dv - ea).cross(dir)) < 0.35 and t > 0.0 and t < length:
				if door_info[di]["k"] != "hidden":
					for k in [-1.0, 1.0]:
						_unit.ends.append([ea + dir * (t + Rooms.DOOR_WIDTH * k / 2.0), _build_y, dir * k])
						_kit_door_ends.append(_unit.ends[-1])
				if _door_claimed.has(di):
					continue  # another wall in the same spot built it already
				_door_claimed[di] = true
				_door_gaps.append([ea + dir * clampf(t - Rooms.DOOR_WIDTH / 2.0, 0.0, length),
						ea + dir * clampf(t + Rooms.DOOR_WIDTH / 2.0, 0.0, length), _build_y])
				var pi := piece_for([ea, eb, _build_y])
				var fspec: Dictionary = spec
				if pi >= 0 and not pieces[pi]["f"][0].is_empty():
					fspec = pieces[pi]["f"][0]
				_door_builds.append({"i": di, "a": ea + dir * clampf(t - Rooms.DOOR_WIDTH / 2.0, 0.0, length),
						"b": ea + dir * clampf(t + Rooms.DOOR_WIDTH / 2.0, 0.0, length), "h": height,
						"front": front, "spec": fspec, "owner": owner, "y": _build_y, "edge": [ea, eb, _build_y],
						"st": _owner_style(owner),
						"look": _piece_over(dv, _build_y) if Models.is_kit(_owner_style(owner)) else -1})
	for seg in cut:
		var parts := _split_by_pieces(seg[0], seg[1])
		# Kit walls: the sections are laid out over all parts of one type in a row, so a
		# stretch with its own texture doesn't shift the others.
		var rows: Array = []
		var was := ""
		for part in parts:
			var type: String = pieces[part[2]]["t"] if part[2] >= 0 else "wall"
			if type == was and type in ["wall", "phantom"]:
				rows[-1].append(part)
			else:
				rows.append([part])
			was = type
		for row in rows:
			for part in row:
				_add_segment(part[0], part[1], spec, height, owner, bump, seed,
						corner_normals.get(_pt_key(part[0]), Vector2.ZERO), corner_normals.get(_pt_key(part[1]), Vector2.ZERO),
						[ea, eb, _build_y], part[2], row)


# The walls round a stair well leave the way free where the stairs come up into this
# level. walls = [[a, b], ...] on the edge from ea, which is one of a well if ea is
# a corner of one of the holes.
func _open_at_stairs(walls_in: Array, holes: Array, ea: Vector2) -> Array:
	if not holes.any(func(h): return (h as PackedVector2Array).has(ea)):
		return walls_in
	var out := walls_in
	for r in ramps:
		var up := float(r["y1"]) > float(r["y0"])
		if r["k"] == "spiral" or absf(maxf(r["y0"], r["y1"]) - _build_y) > STEP_UP:
			continue
		var foot: Vector2 = r["a"] if up else r["b"]
		var top: Vector2 = r["b"] if up else r["a"]
		var side := (top - foot).orthogonal().normalized() * float(r["w"]) / 2.0
		top += (top - foot).normalized() * 0.3  # also where they end right at the edge
		var way := PackedVector2Array([foot.lerp(top, 0.5) - side, top - side, top + side, foot.lerp(top, 0.5) + side])
		var next: Array = []
		for sg in out:
			if Geometry2D.segment_intersects_segment(sg[0], sg[1], foot, top) == null:
				next.append(sg)
				continue
			for part in Geometry2D.clip_polyline_with_polygon(PackedVector2Array([sg[0], sg[1]]), way):
				next.append([part[0], part[-1]])
		out = next
	return out


# [[a, b, piece index or -1], ...] along a..b; a later piece wins where two overlap.
func _split_by_pieces(a: Vector2, b: Vector2) -> Array:
	var length := a.distance_to(b)
	if pieces.is_empty() or length < 0.02:
		return [[a, b, -1]]
	var dir := (b - a) / length
	var spans: Array = []  # [t0, t1, index]
	for i in pieces.size():
		var pc: Dictionary = pieces[i]
		if absf(float(pc["y"]) - _build_y) > 0.01:
			continue
		var pa: Vector2 = pc["a"]
		var pb: Vector2 = pc["b"]
		if absf((pa - a).cross(dir)) > 0.03 or absf((pb - a).cross(dir)) > 0.03:
			continue
		var t0 := clampf(minf((pa - a).dot(dir), (pb - a).dot(dir)), 0.0, length)
		var t1 := clampf(maxf((pa - a).dot(dir), (pb - a).dot(dir)), 0.0, length)
		if t1 - t0 > 0.02:
			spans.append([t0, t1, i])
	if spans.is_empty():
		return [[a, b, -1]]
	var cuts := [0.0, length]
	for sp in spans:
		cuts.append(sp[0])
		cuts.append(sp[1])
	cuts.sort()
	var out: Array = []
	for k in cuts.size() - 1:
		var t0: float = cuts[k]
		var t1: float = cuts[k + 1]
		if t1 - t0 < 0.02:
			continue
		var tm := (t0 + t1) / 2.0
		var idx := -1
		for sp in spans:
			if tm > sp[0] and tm < sp[1]:
				idx = sp[2]
		if not out.is_empty() and out[-1][2] == idx and (out[-1][1] as Vector2).distance_to(a + dir * t0) < 0.001:
			out[-1][1] = a + dir * t1
		else:
			out.append([a + dir * t0, a + dir * t1, idx])
	return out


func _add_segment(a: Vector2, b: Vector2, spec: Dictionary, height: float, owner: Array, bump: Array, seed: int,
		na := Vector2.ZERO, nb := Vector2.ZERO, edge := [], piece := -1, row := []) -> void:
	var length := a.distance_to(b)
	if length < 0.02:
		return
	var t: String = pieces[piece]["t"] if piece >= 0 else "wall"
	var dir := (b - a) / length
	var side := Vector2(-dir.y, dir.x)
	# Front = the floor side for room walls, the left (of a -> b) for line walls.
	var front := side
	# (Outlines run counter-clockwise, holes too.)
	if owner[0] == "room" and _unit.hole:
		front = -side
	var bumpy: bool = float(bump[0]) > 0.0 and t != "glass" and t != "force" and t != "window"
	wall_parts.append({"a": a, "b": b, "y": _build_y, "h": height, "owner": owner,
			"edge": edge if not edge.is_empty() else [a, b, _build_y], "piece": piece, "t": t, "front": front,
			"y0": 0.0, "amp": float(bump[0]) if bumpy else 0.0})
	if t == "none":
		return
	if t != "phantom":
		_add_collision(a, b, height, owner, "")
	if t == "invisible":
		return
	var kit_style := _owner_style(owner)
	if t == "window" and piece >= 0 and str(pieces[piece].get("ws", "")) != "":
		kit_style = Models.window_style(kit_style, str(pieces[piece]["ws"]))  # the window's own style
	if Models.is_kit(kit_style) and t in ["wall", "phantom", "window"] and Models.kit_ready(kit_style):
		if row.is_empty():
			row = [[a, b, piece]]
		wall_parts[-1]["amp"] = 0.0  # kit walls are flat, however rough the floor is
		wall_parts[-1]["run"] = [row[0][0], row[-1][1]]
		if a == row[0][0]:  # the first one builds the whole row
			_kit_run(row, height, kit_style, t == "window", front, owner)
		return
	var faces: Array = []
	for f in 6:
		var fs: Dictionary = pieces[piece]["f"][f] if piece >= 0 else {}
		faces.append(fs if not fs.is_empty() else spec)
	var mats: Array = []
	if t == "glass" or t == "force":
		var m := _special_mat(t, faces[0])
		mats = [m, m, m, m, m, m]
	else:
		for fs in faces:
			mats.append(material_for(fs) if not fs.is_empty() else wall_mat)
	var plus_front := front.dot(side) > 0.0
	# Box walls stretch half a thickness past an end only where another wall
	# meets it at an angle (filling the corner); where a wall carries straight
	# on, or at a doorway, they stop flush, so no two faces overlap and flicker.
	var ext0 := _corner_at(a, dir)
	var ext1 := _corner_at(b, -dir)
	if t == "window":
		# A sill, a lintel and two thin posts around the opening.
		var sill := minf(0.9, height)
		var top := minf(1.9, height)
		_box_part(a, dir, 0.0, length, 0.0, sill, mats, plus_front, ext0, ext1)
		if height - top > 0.02:
			_box_part(a, dir, 0.0, length, top, height, mats, plus_front, ext0, ext1)
		var post := minf(0.12, length / 3.0)
		_box_part(a, dir, 0.0, post, sill, top, mats, plus_front, ext0, false)
		_box_part(a, dir, length - post, length, sill, top, mats, plus_front, false, ext1)
		return
	if float(bump[0]) > 0.0 and t != "glass" and t != "force":
		var n := MeshInstance3D.new()
		# Bumps grow away from the floor (the back); free-standing walls both ways.
		var free_standing: bool = owner[0] == "line"
		var away := side if free_standing else -front
		if na == Vector2.ZERO or na.dot(away) < 0.0:
			na = -na if na != Vector2.ZERO else away
		if nb == Vector2.ZERO or nb.dot(away) < 0.0:
			nb = -nb if nb != Vector2.ZERO else away
		n.position.y = _build_y
		# Surface 0 is pushed along `away`, surface 1 the other way.
		var s0_front := away.dot(front) > 0.0
		built.rough_wall(n, [a, b, height, WALL_THICK, float(bump[0]), float(bump[1]), seed, na, nb, free_standing],
				mats[0] if s0_front else mats[1], mats[1] if s0_front else mats[0])
		_put(n)
		return
	_box_part(a, dir, 0.0, length, 0.0, height, mats, plus_front, ext0, ext1)
	if t == "wall":
		_decorate(a, dir, length, height, _owner_style(owner), plus_front)


# A wall that stops walking.
func _add_collision(a: Vector2, b: Vector2, height: float, owner: Array, door_key: String) -> void:
	var length := a.distance_to(b)
	if length < 0.02:
		return
	segments.append([a, b])
	_seg_door.append(door_key)
	_seg_y.append(_build_y)
	_seg_height.append(height)
	_seg_room.append(owner)
	_seg_boxes.append([(a + b) / 2.0, length / 2.0, (b - a) / length])


# ---------------- Kit walls (models.gd KITS) ----------------

# Kit wall pieces along a row of parts [[a, b, wall piece or -1], ...]: as many as fit with the least stretch, stacked in
# rows to the wall's height. An end at a door gap is left to the door piece,
# which reaches past the gap.
func _kit_run(row: Array, height: float, style: String, window: bool, front: Vector2, owner: Array) -> void:
	var a: Vector2 = row[0][0]
	var b: Vector2 = row[-1][1]
	var length := a.distance_to(b)
	var dir := (b - a) / length
	var over := Rooms.DOOR_WIDTH * (Models.KIT_W_M / Models.KIT_OPENING - 1.0) / 2.0
	# Only the wall's own doors: those of its neighbours may not be built yet.
	var t0 := over if _kit_door_end(a, dir, _build_y, _unit.ends) else 0.0
	var t1 := length - (over if _kit_door_end(b, -dir, _build_y, _unit.ends) else 0.0)
	if t1 - t0 < 0.02:
		return  # all of it is under the door pieces
	var kit := Models.kit_spec(style)
	var count := Models.fit_count(t1 - t0, Models.KIT_W)
	var sx := (t1 - t0) / (count * Models.KIT_W)
	var rows := Models.fit_count(height, Models.KIT_H)
	var sy := height / (rows * Models.KIT_H)
	var middle := int(count / 2.0)  # a window wall has one window, in its middle piece
	var lumber: String = kit["lumber"]
	var side := Vector2(-dir.y, dir.x)
	var placed := {}  # section -> its window's kit spec (windows placed with the Doors / Windows tool)
	for wv in windows:
		if absf(float(wv["y"]) - _build_y) > 0.01:
			continue
		var rel: Vector2 = (wv["p"] as Vector2) - a
		var t := rel.dot(dir)
		if absf(rel.dot(side)) > 0.3 or t < t0 or t >= t1:
			continue
		var ws := Models.window_style(style, str(wv["ws"]))
		if Models.kit_ready(ws):
			placed[clampi(int(floor((t - t0) / (Models.KIT_W * sx))), 0, count - 1)] = Models.kit_spec(ws)
	var part := 0  # of the row, the one section i is in
	var paints: Array = []  # its textures: [first row, rows above]
	for i in count:
		var c := a + dir * (t0 + (i + 0.5) * Models.KIT_W * sx)
		while part < row.size() - 1 and (c - (row[part][1] as Vector2)).dot(dir) > 0.0:
			part += 1
			paints = []
		if paints.is_empty():
			var looks := _kit_looks(owner, row[part][2])
			paints = [_kit_paint(looks, false, not kit["sill"]), _kit_paint(looks, true, not kit["sill"])]
		var wk: Dictionary = placed.get(i, kit)
		for r in rows:
			var y0 := r * Models.KIT_H * sy
			var lower := r == 0 and ((window and i == middle) or placed.has(i))
			var up := r > 0  # rows above the first: no base strip
			_kit_add(wk["window"] if lower else kit["wall"], c, dir, -front, y0, sx, sy, true,
					kit["upper_swap"] if up else kit["swap"], kit["upper_hide"] if up else kit["hide"], paints[1 if up else 0])
			if r > 0 and kit["joint"]:
				_kit_add("Wall_BottomCover", c, dir, -front, y0, sx, 1.0)
			if lower:
				if wk["win"] != "":
					_kit_add(wk["win"], c, dir, -front, 0.0, sx, sy)
				var shutter := _kit_shutter(wk, c)
				if shutter != "":
					_kit_add(shutter, c, dir, -front, 0.0, sx, sy)
			else:
				# Support lumber: St Andrew's crosses (both diagonals), or braces turning each piece.
				if lumber == "cross" or (lumber == "braces" and i % 2 == 0):
					_kit_place(_kit_lumber("diag_l"), c, dir, -front, y0, sx, sy)
				if lumber == "cross" or (lumber == "braces" and i % 2 == 1):
					_kit_place(_kit_lumber("diag_r"), c, dir, -front, y0, sx, sy)
				# Brick faces have no sill beam of their own: the posts rest on this one.
				if lumber != "none" and kit.get("sill", false):
					_kit_place(_kit_lumber("sill"), c, dir, -front, y0, sx, sy)
			if lumber != "none":
				# Posts between the pieces, and at both ends of the run.
				_kit_place(_kit_lumber("post"), a + dir * (t0 + i * Models.KIT_W * sx), dir, -front, y0, 1.0, sy)
				if i == count - 1:
					_kit_place(_kit_lumber("post"), a + dir * t1, dir, -front, y0, 1.0, sy)


# The shutter piece for a window at c ("" = none); "mixed" opens about half of them.
func _kit_shutter(kit: Dictionary, c: Vector2) -> String:
	match str(kit["shutters"]):
		"open":
			return kit["shut_open"]
		"closed":
			return kit["shut_closed"]
		"mixed":
			return kit["shut_open"] if posmod(roundi(c.x * 3.0) + roundi(c.y * 7.0), 2) == 0 else kit["shut_closed"]
	return ""


# Does the wall that starts at p and goes the way `dir` start at a door?
func _kit_door_end(p: Vector2, dir: Vector2, y: float, ends := _kit_door_ends) -> bool:
	for e in ends:
		if absf(float(e[1]) - y) < 0.01 and (e[0] as Vector2).distance_to(p) < 0.02 and (e[2] as Vector2).dot(dir) > 0.99:
			return true
	return false


# One kit piece: its middle at c on the wall line, its outside (+z) towards `out`,
# y0 above the level, stretched sx along the wall and sy up. core: shift it so
# the wall's middle (not its outside face) is on the line.
func _kit_add(piece: String, c: Vector2, dir: Vector2, out: Vector2, y0: float, sx: float, sy: float, core := true, swap := {}, hide := [], paint := {}) -> bool:
	var key := [piece, swap, hide, paint]
	var n := built.pooled(key)
	if n == null:
		n = Models.kit_piece(piece, swap, hide, paint)
		if n != null:
			n.set_meta("kit", key)
	return _kit_place(n, c, dir, out, y0, sx, sy, core)


func _kit_lumber(which: String) -> Node3D:
	var n := built.pooled([which])
	if n == null:
		n = Models.lumber(which)
		if n != null:
			n.set_meta("kit", [which])
	return n


# Puts a mesh in the scene, on the level being built.
func _put(n: Node3D) -> void:
	if n.get_parent() != _cur_root:
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		_cur_root.add_child(n)
	if _unit != null:
		_unit.nodes.append(n)


# Puts a kit piece (or a part cut from one) in place, as _kit_add says. False for null.
func _kit_place(n: Node3D, c: Vector2, dir: Vector2, out: Vector2, y0: float, sx: float, sy: float, core := true) -> bool:
	if n == null:
		return false
	var xa := dir if Vector2(-dir.y, dir.x).dot(out) > 0.0 else -dir  # x cross up = out: never a mirror image
	var k := Models.UNIT
	var o3 := Vector3(out.x, 0, out.y)
	n.transform = Transform3D(Basis(Vector3(xa.x, 0, xa.y) * k * sx, Vector3.UP * k * sy, o3 * k),
			Vector3(c.x, _build_y + y0, c.y) + (o3 * Models.KIT_CORE * k if core else Vector3.ZERO))
	_put(n)
	batch.put(n)
	return true


# The kit's corner piece where kit walls meet at an angle (one per spot). leave:
# the way the wall leaves p, out: its outside. The piece is turned so its -x,+z
# quarter is the notch between the two walls' outsides.
func _kit_post(p: Vector2, height: float, style: String, leave: Vector2, out: Vector2) -> void:
	var piece: String = Models.kit_spec(style).get("corner", "")
	var key := _corner_key(p, _build_y)
	if piece == "" or _kit_posts.has(key) or not _corner_at(p, leave):
		return
	_kit_posts[key] = true
	_unit.posts.append(key)
	var z := out if leave.dot(Vector2(out.y, -out.x)) > 0.0 else -leave
	var x := Vector2(z.y, -z.x)
	var rows := Models.fit_count(height, Models.KIT_H)
	var sy := height / (rows * Models.KIT_H)
	for r in rows:
		_kit_add(piece, p, x, z, r * Models.KIT_H * sy, 1.0, sy, false)


# A door in a kit wall: the door piece (stretched so its opening is the gap) and
# its frame, rows of wall above; a door's leaf hangs on the hinge, and a hidden
# door is a stretch of kit wall that swings. False if the kit isn't here.
func _kit_door(db: Dictionary, info: Dictionary, a: Vector2, b: Vector2, dir: Vector2, width: float, h: float) -> bool:
	var style := Models.door_style(str(db["st"]), str(info.get("kd", "")))  # the wall's kit, the door's own door
	if not Models.kit_ready(style):
		return false
	var kit := Models.kit_spec(style)
	var out: Vector2 = -(db["front"] as Vector2)
	var rows := Models.fit_count(h, Models.KIT_H)
	var sy := h / (rows * Models.KIT_H)
	var k := Models.UNIT
	var looks := _kit_looks(db["owner"], db["look"])
	var low := _kit_paint(looks, false, not kit["sill"])
	var up := _kit_paint(looks, true, not kit["sill"])
	# The door's own part of the wall, to be picked and painted (a hidden door: all of it).
	_lintel_part(db, 0.0 if info["k"] == "hidden" else minf(Models.KIT_DOOR_TOP * k * sy, h - 0.05))
	wall_parts[-1]["run"] = [a, b]
	wall_parts[-1]["leaf"] = info["k"] == "hidden"
	if info["k"] != "hidden":
		var mid := (a + b) / 2.0
		var dx := width / (Models.KIT_OPENING * k)
		_kit_add(kit["door"], mid, dir, out, 0.0, dx, sy, true, kit["swap"], kit["hide"], low)
		if kit["frame"] != "":
			_kit_add(kit["frame"], mid, dir, out, 0.0, dx, sy)
		for r in range(1, rows):
			_kit_add(kit["wall"], mid, dir, out, r * Models.KIT_H * sy, dx, sy, true, kit["upper_swap"], kit["upper_hide"], up)
			if kit["joint"]:
				_kit_add("Wall_BottomCover", mid, dir, out, r * Models.KIT_H * sy, dx, 1.0)
		if info["k"] == "gap":
			return true
	var key := door_key(db["i"])
	var leaf_h := h if info["k"] == "hidden" else minf(2.0, h)
	_add_collision(a, b, leaf_h, db["owner"], key)
	var hinge := Node3D.new()
	hinge.position = Vector3(a.x, _build_y, a.y)
	var closed := -atan2(dir.y, dir.x)
	hinge.rotation.y = closed
	var side := Vector2(-dir.y, dir.x)
	hinge.set_meta("closed", closed)
	hinge.set_meta("swing", -PI / 2.0 if (db["front"] as Vector2).dot(side) > 0.0 else PI / 2.0)
	hinge.set_meta("leaf", {"a": a, "b": b, "y": _build_y, "h": leaf_h, "front": db["front"], "spec": {}, "hidden": info["k"] == "hidden"})  # (soft_joins.gd)
	if info["k"] == "hidden":
		var sgn := 1.0 if out.dot(side) > 0.0 else -1.0  # the hinge's +z is `side`
		var hx := width / Models.KIT_W
		for r in rows:
			var piece := Models.kit_piece(kit["wall"], kit["upper_swap"] if r > 0 else kit["swap"], kit["upper_hide"] if r > 0 else kit["hide"], up if r > 0 else low)
			piece.transform = Transform3D(Basis(Vector3(sgn, 0, 0) * k * hx, Vector3.UP * k * sy, Vector3(0, 0, sgn) * k),
					Vector3(width / 2.0, r * Models.KIT_H * sy, sgn * Models.KIT_CORE * k))
			hinge.add_child(piece)
	else:
		var lx := width / (Models.KIT_OPENING * k)
		var leaf := Models.kit_piece(kit["leaf"])
		leaf.transform = Transform3D(Basis(Vector3.RIGHT * k * lx, Vector3.UP * k * sy, Vector3.BACK * k),
				Vector3((width - Models.KIT_LEAF_W * k * lx) / 2.0 + Models.KIT_LEAF_X * k * lx, 0.0, 0.0))
		hinge.add_child(leaf)
	_put(hinge)
	_door_nodes[key] = hinge
	_unit.door = key
	if door_open.has(key):
		hinge.rotation.y = closed + float(hinge.get_meta("swing"))
	return true


# True when segment i stands in the way of a body whose feet are at height y.
func _seg_meets(i: int, y: float) -> bool:
	var base: float = _seg_y[i]
	return y < base + float(_seg_height[i]) - 0.05 and y + BODY_HEIGHT > base + 0.05


# True when segment i is a door that stands open.
func _seg_open(i: int) -> bool:
	return _seg_door[i] != "" and door_open.has(_seg_door[i])


var _door_builds: Array = []   # doors found while building walls: {i, a, b, h, front, spec, owner}


# A door in its gap: a lintel above a normal door or doorway, a leaf on a hinge
# (doors and hidden doors), and a collision segment while it is shut.
func _build_door(db: Dictionary) -> void:
	_build_y = db["y"]
	_cur_root = _level_root(_build_y)
	var di: int = db["i"]
	var info: Dictionary = door_info[di]
	var a: Vector2 = db["a"]
	var b: Vector2 = db["b"]
	var width := a.distance_to(b)
	if width < 0.05:
		return
	var dir := (b - a) / width
	var h: float = db["h"]
	if Models.is_kit(str(db.get("st", ""))) and _kit_door(db, info, a, b, dir, width, h):
		return
	var wall_m: Material = material_for(db["spec"]) if not db["spec"].is_empty() else wall_mat
	var leaf_h := h if info["k"] == "hidden" else minf(2.0, h)
	var arch: bool = str(db.get("st", "plain")) == "arch" and info["k"] != "hidden"
	if arch:
		# Arched doorways: a round top. A door keeps its square leaf below it.
		var rx := width / 2.0
		var spring := leaf_h if info["k"] == "door" else maxf(minf(h, 2.4) - rx, 0.0)
		var ry := minf(rx, h - spring)
		if ry > 0.08 and spring > 0.5:
			_arch_part(a, dir, width, spring, h, rx, ry, wall_m)
			_lintel_part(db, spring)
		elif info["k"] == "door" and h > leaf_h + 0.05:
			arch = false
	if not arch and info["k"] == "door" and h > leaf_h + 0.05:
		var lm := [wall_m, wall_m, wall_m, wall_m, wall_m, wall_m]
		_box_part(a, dir, 0.0, width, leaf_h, h, lm, true, false, false)
		_lintel_part(db, leaf_h)
	if info["k"] == "gap":
		return
	var key := door_key(di)
	_add_collision(a, b, leaf_h, db["owner"], key)
	var hinge := Node3D.new()
	hinge.position = Vector3(a.x, _build_y, a.y)
	var closed := -atan2(dir.y, dir.x)
	hinge.rotation.y = closed
	var side := Vector2(-dir.y, dir.x)
	# Swings into the room (towards the front): local +z is `side`.
	hinge.set_meta("closed", closed)
	hinge.set_meta("swing", -PI / 2.0 if (db["front"] as Vector2).dot(side) > 0.0 else PI / 2.0)
	hinge.set_meta("leaf", {"a": a, "b": b, "y": _build_y, "h": leaf_h, "front": db["front"], "spec": db["spec"], "hidden": info["k"] == "hidden"})
	var leaf := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(width - 0.04, leaf_h - 0.02, WALL_THICK * (1.0 if info["k"] == "hidden" else 0.6))
	leaf.mesh = box
	leaf.position = Vector3(width / 2.0, leaf_h / 2.0, 0.0)
	leaf.material_override = wall_m if info["k"] == "hidden" else _door_mat()
	hinge.add_child(leaf)
	_put(hinge)
	_door_nodes[key] = hinge
	_unit.door = key
	if door_open.has(key):
		hinge.rotation.y = closed + float(hinge.get_meta("swing"))


func _door_mat() -> Material:
	if not _mats.has("special|door"):
		var m := material_for({"t": "planks", "s": 0.5, "r": 1, "c": "b08860"}, true)
		_mats["special|door"] = m
	return _mats["special|door"]


# The door (index) nearest to p within reach that can be opened, or -1.
func usable_door_near(p: Vector2, reach := 1.6, y := 0.0) -> int:
	var all := usable_doors_near(p, reach, y)
	return all[0] if not all.is_empty() else -1


# ... all of them, the nearest first.
func usable_doors_near(p: Vector2, reach := 1.6, y := 0.0) -> Array:
	var list: Array = []
	for i in doors.size():
		if door_info[i]["k"] == "gap" or absf(float(door_info[i]["y"]) - y) > 1.0:
			continue
		var d: float = (doors[i] as Vector2).distance_to(p)
		if d < reach:
			list.append([d, i])
	list.sort()
	return list.map(func(e): return e[1])


# What turns when that door opens, or null.
func door_leaf(key: String) -> Node3D:
	var hinge = _door_nodes.get(key)
	return hinge if is_instance_valid(hinge) else null


# A wall box from t0 to t1 along a->dir, y0 to y1 high, one material per face
# (FACES order). Ends reach half a wall thickness further so corners close.
func _box_part(a: Vector2, dir: Vector2, t0: float, t1: float, y0: float, y1: float, mats: Array, plus_front: bool,
		ext0 := true, ext1 := true) -> void:
	t0 -= WALL_THICK / 2.0 if ext0 else 0.0
	t1 += WALL_THICK / 2.0 if ext1 else 0.0
	var length := t1 - t0
	var h := y1 - y0
	if length < 0.01 or h < 0.01:
		return
	var n := MeshInstance3D.new()
	var lx := length / 2.0
	var hy := h / 2.0
	var hz := WALL_THICK / 2.0
	var same := mats.all(func(m): return m == mats[0])
	if same:
		var box := BoxMesh.new()
		box.size = Vector3(lx * 2.0, h, hz * 2.0)
		n.mesh = box
		n.material_override = mats[0]
	else:
		var mesh := ArrayMesh.new()
		# [normal, face index]: +z is the left of a->b.
		var sides := [[Vector3(0, 0, 1), 0 if plus_front else 1], [Vector3(0, 0, -1), 1 if plus_front else 0],
				[Vector3.UP, 2], [Vector3.DOWN, 3], [Vector3(-1, 0, 0), 4], [Vector3(1, 0, 0), 5]]
		for sd in sides:
			var nv: Vector3 = sd[0]
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			st.set_normal(nv)
			var ext := Vector3(lx, hy, hz)
			# Two axes across the face, ordered so the face is clockwise from outside.
			var u: Vector3
			var v: Vector3
			if absf(nv.x) > 0.5:
				u = Vector3(0, 0, 1)
				v = Vector3(0, 1, 0)
			elif absf(nv.y) > 0.5:
				u = Vector3(1, 0, 0)
				v = Vector3(0, 0, 1)
			else:
				u = Vector3(1, 0, 0)
				v = Vector3(0, 1, 0)
			if u.cross(v).dot(nv) > 0.0:
				var tmp := u
				u = v
				v = tmp
			var c := nv * ext
			var du := u * ext
			var dv := v * ext
			var q := [c - du - dv, c + du - dv, c + du + dv, c - du + dv]
			for idx in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(q[idx])
			st.commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mats[sd[1]])
		n.mesh = mesh
	var centre := a + dir * ((t0 + t1) / 2.0)
	n.position = Vector3(centre.x, _build_y + y0 + hy, centre.y)
	n.rotation.y = -atan2(dir.y, dir.x)
	_put(n)


func _special_mat(t: String, tint_spec: Dictionary) -> Material:
	var key := "special|" + t + "|" + str(tint_spec.get("c", ""))
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var tint := Color.html(str(tint_spec.get("c", "ffffff"))) if tint_spec.has("c") else Color.WHITE
	if t == "glass":
		m.albedo_color = Color(0.7, 0.85, 0.95, 0.22) * Color(tint.r, tint.g, tint.b, 1.0)
		m.roughness = 0.05
		m.metallic = 0.4
	else:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.albedo_color = Color(0.35, 0.85, 1.0, 0.33) * Color(tint.r, tint.g, tint.b, 1.0)
		m.emission_enabled = true
		m.emission = Color(0.3, 0.8, 1.0)
	_mats[key] = m
	return m


var _mark_nodes: Array = []


# The DM's marks: removed walls red, phantom purple, invisible white, windows
# yellow, glass and force fields cyan (players never see them).
func _add_marks() -> void:
	for n in _mark_nodes:
		_drop_node(n)
	_mark_nodes = []
	var colors := {"none": Color(1, 0.25, 0.2), "phantom": Color(0.75, 0.4, 1), "invisible": Color(1, 1, 1),
			"window": Color(1, 0.85, 0.3), "glass": Color(0.4, 0.9, 1), "force": Color(0.4, 0.9, 1)}
	var by_level := {}  # level -> [[color, a, b, y], ...]; each level's marks hide with it
	for db in _door_builds:
		var info: Dictionary = door_info[db["i"]]
		if info["k"] == "gap" and not info["lock"]:
			continue
		var c := Color(1, 0.2, 0.2) if info["lock"] else Color(1, 0.4, 0.9)
		var ly: float = db["y"]
		for y in [0.1, 0.5, 1.0, 1.5]:
			by_level.get_or_add(snappedf(ly, 0.05), []).append([c, db["a"], db["b"], ly + y])
	for wp in wall_parts:
		if not colors.has(wp["t"]):
			continue
		var ly: float = wp["y"]
		for y in [ly + 0.06, ly + float(wp["h"]) + 0.03]:
			by_level.get_or_add(snappedf(ly, 0.05), []).append([colors[wp["t"]], wp["a"], wp["b"], y])
	for lv in by_level:
		var im := ImmediateMesh.new()
		im.surface_begin(Mesh.PRIMITIVE_LINES)
		for v in by_level[lv]:
			im.surface_set_color(v[0])
			im.surface_add_vertex(Vector3(v[1].x, v[3], v[1].y))
			im.surface_add_vertex(Vector3(v[2].x, v[3], v[2].y))
		im.surface_end()
		var n := MeshInstance3D.new()
		n.mesh = im
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.vertex_color_use_as_albedo = true
		m.no_depth_test = true
		n.material_override = m
		n.set_meta("dm_mark", true)
		n.visible = marks_visible
		_level_root(lv).add_child(n)
		_mark_nodes.append(n)


func show_marks(on: bool) -> void:
	marks_visible = on
	for n in _mark_nodes:
		n.visible = on


# A flat mesh from triangles at height y; up = faces up; both = both sides.
func _flat_mesh(tris: PackedVector2Array, y: float, up: bool, both: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in ([true, false] if both else [up]):
		st.set_normal(Vector3.UP if side else Vector3.DOWN)
		for t in range(0, tris.size() - 2, 3):
			var a := tris[t]
			var b := tris[t + 1]
			var c := tris[t + 2]
			# Counter-clockwise on the x/z map faces down in 3D (z points south).
			var face_up := (b - a).cross(c - a) < 0.0
			var order := [a, c, b] if face_up == side else [a, b, c]  # Godot: clockwise = front
			for q in order:
				st.set_uv(q)
				st.add_vertex(Vector3(q.x, y, q.y))
	return st.commit()


# ---------------- Sky ----------------

# A scene that doesn't say has the open sky.
func set_sky(data: Dictionary) -> void:
	if fx != null:
		fx.sky.forget_failures()
	var k := str(data.get("k", "day"))
	var t: String = SceneSky.NAMED.get(k, str(data.get("t", "")))
	sky = {"k": "image", "t": t} if k != "dark" and t.begins_with("file:") else {"k": "dark"}
	var h = data.get("h")
	if (h is float or h is int) and h >= 0.0 and h <= 24.0:
		sky["h"] = snappedf(float(h), 0.25)
	if data.get("c"):  # follows the world clock
		sky["c"] = 1
		sky.erase("h")
	for time in ["dusk", "night"]:  # its own pictures for those, else the usual ones
		if sky["k"] != "dark" and str(data.get(time, "")).begins_with("file:"):
			sky[time] = str(data[time])
	apply_sky()


# The players' draw distance and what stands on the horizon (scene_sky.gd).
func set_distance(data) -> void:
	distance = SceneSky.clean(data)
	apply_sky()


# True when an object is to be seen however far away it is.
func sees_always() -> bool:
	return props.values().any(func(o): return o.get("far", false))


func set_fog(data) -> void:
	fog = SceneFog.clean(data)
	if fx != null:
		fx.fog.refresh()


func set_weather(data, seconds := 0.0) -> void:
	weather = SceneWeather.clean(data)
	if fx != null:
		fx.weather.change(seconds)


# What the weather is made to be during play (null = the scene's own again).
func set_weather_over(data, seconds := 0.0) -> void:
	weather_over = SceneWeather.clean(data) if data is Dictionary and not data.is_empty() else null
	if fx != null:
		fx.weather.change(seconds)


# The scene's time of day, -1 = none: the sky keeps its own fixed light.
func sky_hour() -> float:
	return clock.sky_hour() if sky.has("c") else float(sky.get("h", -1.0))


func apply_sky() -> void:
	if fx != null and env != null:
		fx.sky.apply()
		fx.adjust_env()


var _sky_waiting := ""


# ---------------- Objects ----------------


func add_prop(kind: String, x: float, z: float, rot: float, size: float, spec := {}, group := 0, seed := -1, y := -INF, block := -1) -> int:
	if not (Props.KINDS.has(kind) or Models.is_kind(kind)) or props.size() >= MAX_PROPS:
		return -1
	if Props.is_sprite_kind(kind) or Models.is_kind(kind):
		spec = {}  # plants and models keep their own look
	var id := next_prop
	next_prop += 1
	var o := {"node": null, "kind": kind, "x": x, "z": z, "rot": wrapf(rot, -PI, PI),
			"size": maxf(size, 0.01), "spec": spec, "g": maxi(group, 0),
			"seed": seed if seed >= 0 else Bumpy.seed_of(Vector2(x, z)) & 0x7fffffff,
			"y": clampf(y, -MAX_LEVEL, MAX_LEVEL) if y > -INF else edit_level, "b": block if block == 0 or block == 1 else -1}
	if y == -INF and absf(edit_level) < 0.01:
		o["t"] = true  # no height given on the ground storey: sits on the ground
		o["y"] = terrain_y(Vector2(x, z))
	o["u"] = next_uid  # a persistent id (attached objects name their parent by it)
	next_uid += 1
	props[id] = o
	if _links_ok:  # (nothing is attached to a new number)
		_by_uid[o["u"]] = id
		links_gen += 1
	if Props.is_stone(kind):
		_stones[id] = o
	_build_prop(o)
	if not scene_loading:
		footing.forget(id)
	if fx != null and not light_of(kind).is_empty():
		fx.moved = true
	return id


# Objects that trigger scripts placed (PLACE): [kind, x, z, facing, size, -1, 0, -1, y].
# They replace the previous set and are never saved with the scene.
func set_world_props(list: Array) -> void:
	for id in props.keys():
		if props[id].get("world", "") == "script":
			remove_prop(id)
	for v in list:
		add_world_prop(v)


# Items the DM laid in the shown scene: [{id, name, count, x, z, y, look}], drawn
# small with the object they look like (a chest by default). Never saved with the scene.
var laid := {}                 # item id -> its object

# The models they are shown with; the game's own shapes stand in while one isn't here.
# (Our library has no coffin and no altar.)
const LAID_MODELS := {
	"chest": ["asset:bundled/characters/fantasy-props-megakit/Chest_Wood.gltf", 0.5],
	"crate": ["asset:bundled/clutter/fantasy-props-megakit/Crate_Wooden.gltf", 0.6],
	"barrel": ["asset:bundled/clutter/fantasy-props-megakit/Barrel.gltf", 0.6],
	"table": ["asset:bundled/clutter/fantasy-props-megakit/Table_Large.gltf", 0.5],
	"rock": ["asset:bundled/clutter/stylized-nature-megakit/Rock_Medium_1.gltf", 0.3],
}


# The models a list of laid items needs (for asset_cache.gd).
static func laid_models(list: Array) -> Array:
	return list.map(func(l): return _laid_model(str(l.get("look", "chest")))[0]).filter(func(k): return k != "")


# The object an item that looks like this is shown as: [kind, size].
func laid_model(look: String) -> Array:
	var model := _laid_model(look)
	if model[0] == "" or Models._load(model[0]).is_empty():
		model = [look if Props.KINDS.has(look) else "chest", 0.6]
	return model


# [model, size]: of the short names above, or an object of the Library in its own size.
static func _laid_model(look: String) -> Array:
	return [look, 1.0] if look.begins_with("asset:") else LAID_MODELS.get(look, ["", 0.6])


# The height a laid item lies at: on the floor under the place it was given, or on the ground
# if that place is inside a hill. Items laid before the GM's click found the floor are there.
func laid_y(l: Dictionary) -> float:
	return minf(floor_under(Vector2(l["x"], l["z"]), float(l.get("y", 0.0))), MAX_LEVEL)


# r = how it is turned [rx, y, rz], h = how high over the floor (missing: it lies on it), s = its size
# (1 = as usual), m = the side it lies on (props "m").
var item_moves = null          # item_moves.gd: laid items with an animation
var held := {}                 # laid items (id -> true) that are being moved on this screen: they stay as they are


var flying := {}               # laid id -> true: thrown, and not there yet (throwing.gd)
func set_loot(list: Array) -> void:
	list = list.filter(func(v): return not (v is Dictionary and flying.has(str(v.get("id", "")))))
	var was := {}
	for id in props.keys():
		if props[id].get("world", "") == "loot":
			was[props[id]["laid"]] = id
	laid = {}
	for v in list:
		var old: int = was.get(str(v.get("id", "")), -1) if v is Dictionary else -1
		if old >= 0 and (props[old].get("told") == v and not props[old].get("moved", false) and _is_current(props[old], str(v.get("look", "chest"))) or held.has(props[old]["laid"])):
			laid[props[old]["laid"]] = old  # nothing about it is new (the GM may be moving it just now)
			was.erase(props[old]["laid"])
	for id in was.values():
		remove_prop(id)
	for v in list:
		if not (v is Dictionary) or not (v.get("x") is float or v.get("x") is int) or not (v.get("z") is float or v.get("z") is int):
			continue
		if laid.has(str(v.get("id", ""))):
			continue
		var look := str(v.get("look", "chest"))
		var model := laid_model(look)
		var id := add_prop(model[0], float(v["x"]), float(v["z"]), 0.0, model[1], {}, 0, -1, laid_y(v))
		if id >= 0:
			props[id]["y"] = laid_y(v)  # (below 0 in dug-out ground)
			move_prop(id, float(v["x"]), float(v["z"]))
			props[id]["world"] = "loot"
			props[id]["laid"] = str(v.get("id", ""))
			laid[props[id]["laid"]] = id
			props[id]["told"] = v
			props[id]["reading"] = Models.reading(model[0])
			lay_loot(id, v)


# False: its model, or a picture of it, is here only now, so what stands there goes.
func _is_current(o: Dictionary, look: String) -> bool:
	return o["kind"] == laid_model(look)[0] and o.get("reading", 0) == Models.reading(o["kind"])


func lay_loot(id: int, v: Dictionary) -> void:
	var o: Dictionary = props[id]
	if float(v.get("s", 1.0)) != 1.0:
		size_prop(id, float(o["size"]) * float(v["s"]))
	if Resting.is_side(v.get("m")):
		o["m"] = v["m"]
	_set_shine(id, v)
	item_moves.start(id, str(v.get("act", "")))
	var r = v.get("r")
	if r is Array and r.size() == 3:
		turn_prop(id, r[1])
		set_prop_tilt(id, r[0], r[2])
	if v.has("h"):
		set_prop_h(id, float(v["h"]))
	elif r is Array:
		footing.lie(id)
	else:
		footing.lay(id)


# The light of a laid item: lt = [bright, dim, colour] in squares, what it gives; lit = 1 or 0 as somebody
# set it. Without "lit" it shines like any object that looks like that.
func _set_shine(id: int, v: Dictionary) -> void:
	if not v.has("lit"):
		return
	var o: Dictionary = props[id]
	var lt = v.get("lt")
	var on: bool = int(v["lit"]) == 1 and lt is Array and lt.size() >= 3
	var tip := shine_tip(o["kind"])
	o["shine"] = [float(lt[0]), float(lt[1]), str(lt[2]), tip] if on else []
	for mi: MeshInstance3D in (o["node"] as Node).find_children("*", "MeshInstance3D", true, false):
		if mi.material_override == Props.glow_material() or (mi.mesh != null and mi.mesh.get_surface_count() > 0 and mi.mesh.surface_get_material(0) == Props.glow_material()):
			mi.visible = on
	if on and has_flame(o["kind"]):
		var f := Effects.flame()
		f.position = tip
		(o["node"] as Node3D).add_child(f)
	if fx != null:
		fx.moved = true


# A model of a torch has no flame of its own.
static func has_flame(kind: String) -> bool:
	return Models.is_kind(kind) and "torch" in kind.get_file().to_lower()


# Where in an object its light sits: at the top, in the middle of what is up there.
func shine_tip(kind: String) -> Vector3:
	var own := AR.shipped_light(kind)
	if Props.KINDS.has(kind) and not own.is_empty():
		return Vector3(0, own[3], 0)
	var pts := resting.hull(kind)
	var box := AABB(pts[0], Vector3.ZERO) if not pts.is_empty() else AABB()
	for p in pts:
		box = box.expand(p)
	var up := AABB()
	for p in pts:
		if p.y > box.end.y - box.size.y * 0.2:
			up = up.expand(p) if up.has_surface() or up.position != Vector3.ZERO else AABB(p, Vector3.ZERO)
	return Vector3(up.get_center().x, box.end.y, up.get_center().z)


# How a laid item lies now, as the rules bot keeps it (bot.js lies): {x, y (the floor under it), z, r, h, s, m},
# the last four only if it isn't as usual.
func lie_of(id: int) -> Dictionary:
	var o: Dictionary = props[id]
	var out := {}
	var s := snappedf(float(o["size"]) / float(laid_model(str(o.get("told", {}).get("look", "chest")))[1]), 0.001)
	if s != 1.0:
		out["s"] = s
	var r := [snappedf(float(o.get("rx", 0.0)), 0.00001), snappedf(float(o["rot"]), 0.00001), snappedf(float(o.get("rz", 0.0)), 0.00001)]
	var y := float(o["y"])
	if footing.rests(id):
		if not footing.lies_flat(o):
			r = [0.0, r[1], 0.0]  # (only the ground tilts it)
	else:  # over the floor that is under it now
		var top := y + float(o.get("h", 0.0))
		y = laid_y({"x": o["x"], "z": o["z"], "y": top + 0.05})
		out["h"] = snappedf(top - y, 0.001)
	if r != [0.0, 0.0, 0.0]:
		out["r"] = r
	if str(o.get("m", "")) != "":
		out["m"] = o["m"]
	return out.merged({"x": snappedf(o["x"], 0.01), "y": snappedf(y, 0.01), "z": snappedf(o["z"], 0.01)})


# Somebody is moving laid items just now (message loot-at): they glide there. list: as in set_loot, only their places.
func shift_loot(list: Array) -> void:
	for v in list:
		var id: int = laid.get(str(v["id"]), -1)
		if not props.has(id) or held.has(str(v["id"])):
			continue
		var o: Dictionary = props[id]
		var node: Node3D = o["node"]
		var was := node.transform
		var told: Dictionary = o.get("told", {}).duplicate()
		for k in ["r", "h", "s", "m"]:
			told.erase(k)
		told.merge(v, true)
		for k in ["m", "h", "rx", "rz", "t", "seat"]:
			o.erase(k)
		o["y"] = laid_y(told)
		o["size"] = laid_model(str(told.get("look", "chest")))[1] * float(told.get("s", 1.0))
		node.scale = prop_scale(o)
		turn_prop(id, 0.0)
		set_prop_tilt(id, 0.0, 0.0)
		move_prop(id, told["x"], told["z"])
		var plain := told.duplicate()
		plain.erase("s")
		plain.erase("lit")
		lay_loot(id, plain)
		o["told"] = told
		var to := node.transform
		if o.has("glide"):
			(o["glide"] as Tween).kill()
		node.transform = was
		var tw := node.create_tween()
		tw.tween_property(node, "transform", to, 0.2)
		o["glide"] = tw


func add_world_prop(v) -> void:
	if not (v is Array) or v.size() < 5 or not (v[0] is String):
		return
	for i in [1, 2, 3, 4]:
		if not (v[i] is float or v[i] is int):
			return
	if v.size() > 8 and not (v[8] is float or v[8] is int):
		return
	var id := add_prop(v[0], float(v[1]), float(v[2]), float(v[3]), float(v[4]), {}, 0, -1,
			float(v[8]) if v.size() > 8 else 0.0)
	if id >= 0:
		props[id]["world"] = "script"
		footing.lay(id)


func _build_prop(o: Dictionary) -> void:
	props_moved += 1
	if o["node"] != null:
		(o["node"] as Node).queue_free()
	var stone := Props.is_stone(o["kind"])
	var n := Models.instance(o["kind"]) if Models.is_kind(o["kind"]) else Props.build(o["kind"], stone_spec(o) if stone else o["spec"], material_for, int(o["seed"]))
	if Models.is_kind(o["kind"]) and not o["spec"].is_empty():
		for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
			var spec: Dictionary = o["spec"].duplicate()  # the scale in the model's own units
			spec["s"] = float(spec["s"]) / maxf(Models._local_xf(mi, n).basis.get_scale().x, 0.0001)
			mi.material_override = material_for(spec, true)
	n.position = Vector3(o["x"], float(o["y"]) + float(o.get("h", 0.0)), o["z"])
	n.visible = _prop_shown(o)
	n.rotation = Vector3(float(o.get("rx", 0.0)), o["rot"], float(o.get("rz", 0.0)))
	n.scale = prop_scale(o)
	if o.get("far", false):
		_never_fade(n, o.get("fa", 0.0))
		if Models.Pic.is_pic(o["kind"]):
			_far_picture(n)
	if o.get("ns", false):
		for g: GeometryInstance3D in n.find_children("*", "GeometryInstance3D", true, false) + ([n] if n is GeometryInstance3D else []):
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(n)
	o["node"] = n
	if fx != null and fx.dm:
		_tri_want.append(n)
	sticker_fx.object_rebuilt(o)
	sticker_fx.object_moved(props.find_key(o) if not stickers.is_empty() else -1)
	if fx != null and fx.weather.watching():
		var key = props.find_key(o)
		if key != null:
			fx.weather.object_changed(key)


# The picture of these objects has come: they are built, and what was measured without it is forgotten.
func _shape_known(kind: String) -> void:
	footing._bounds.erase(kind)
	shapes_known += 1
	for id in props:
		if props[id]["kind"] == kind:
			_build_prop(props[id])
			footing.forget(id)


# Another look for a picture that stands in the scene (picture_piece.gd parse()).
func set_picture(id: int, d: Dictionary) -> void:
	if props.has(id) and props[id]["kind"] != Models.Pic.code(d):
		props[id]["kind"] = Models.Pic.code(d)
		_build_prop(props[id])
		footing.forget(id)


func move_prop(id: int, x: float, z: float) -> void:
	if props.has(id):
		props[id]["x"] = x
		props[id]["z"] = z
		if props[id].get("t", false):
			var y := terrain_y(Vector2(x, z))
			if y < float(props[id]["y"]) - 0.6 and not hollow.is_empty():
				# Up a cave's slope: from here on it is higher than the ground storey reaches.
				var on := hollow.near(Vector2(x, z), props[id]["y"])
				if on > y and hollow.inside(Vector2(x, z), on):
					y = on
					props[id].erase("t")
			props[id]["y"] = y
		(props[id]["node"] as Node3D).position = Vector3(x, float(props[id]["y"]) + float(props[id].get("h", 0.0)), z)
		if _stones.has(id):
			_stone_moved[id] = true
		_rel_update(id)
		_follow(id)


# Always visible: neither the players' draw distance nor fog hides it. Instead it has as much
# fog on it as the GM says (0-1), the same from near and far.
func set_prop_far(id: int, on: bool, fog_on := 0.0) -> void:
	fog_on = clampf(snappedf(fog_on, 0.001), 0.0, 1.0) if on else 0.0
	if props.has(id) and (props[id].get("far", false) != on or props[id].get("fa", 0.0) != fog_on):
		props[id]["far"] = on
		props[id]["fa"] = fog_on
		_build_prop(props[id])


# How wide (squares) the ground it stands on fades up on it; 0 = a sharp edge.
func set_prop_soft(id: int, w: float) -> void:
	if props.has(id) and float(props[id].get("se", 0.0)) != maxf(w, 0.0):
		props[id]["se"] = maxf(w, 0.0)
		props_moved += 1
		if w > 0.0:
			soft_props[id] = true
		else:
			soft_props.erase(id)


# The same for stairs and ramps.
func set_ramp_soft(i: int, w: float) -> void:
	if float(ramps[i].get("se", 0.0)) != maxf(w, 0.0):
		ramps[i].erase("se")
		if w > 0.0:
			ramps[i]["se"] = w
		request_rebuild()


# The same from an object's entry in the scene data.
func _far_fog(o: Array) -> float:
	return clampf(snappedf(float(o[19]), 0.001), 0.0, 1.0) if o.size() > 19 and _flag(o[18]) and _is_num(o[19]) else 0.0


# Drawn after the veil that hides what is far (scene_sky.gd), with materials of its own.
func _never_fade(n: Node3D, fog_on: float) -> void:
	for mi: GeometryInstance3D in n.find_children("*", "GeometryInstance3D", true, false):
		if mi.material_override != null:
			mi.material_override = _unfaded(mi.material_override, fog_on)
		elif mi is MeshInstance3D and mi.mesh != null:
			for i in mi.mesh.get_surface_count():
				mi.set_surface_override_material(i, _unfaded(mi.get_active_material(i), fog_on))


# A far picture throws no shadow into the scene, and its empty parts hide nothing.
func _far_picture(n: Node3D) -> void:
	for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for i in mi.mesh.get_surface_count():
			(mi.get_active_material(i) as BaseMaterial3D).depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED


func _unfaded(m: Material, fog_on: float) -> Material:
	if not m is BaseMaterial3D and m != null:
		return m
	var own: BaseMaterial3D = StandardMaterial3D.new() if m == null else m.duplicate()
	own.disable_fog = true
	own.render_priority = -30  # behind the mist
	if own.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED or own.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		if own.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
			own.alpha_scissor_threshold = 0.0
		own.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	own.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	for id in _waiting:
		for pair in _waiting[id].duplicate():
			if pair[0] == m:
				_waiting[id].append([own, pair[1]])
	if fog_on > 0.0:
		_fog_on(own, fog_on)
	return own


# The fog on always visible objects is part of their own look: that much less light comes back
# from them, and as much of the colour of the distance from them instead.
var _fogged: Array = []           # [weakref of the material, amount, its own light or colour (linear)]
var _far_colour := Color.BLACK


func _fog_on(m: BaseMaterial3D, amount: float) -> void:
	var left := 1.0 - amount
	var c := m.albedo_color.srgb_to_linear() * left
	c.a = m.albedo_color.a
	var own := c
	if m.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED:
		m.albedo_color = c.linear_to_srgb()
		m.metallic_specular *= left
		m.emission_energy_multiplier = m.emission_energy_multiplier * left if m.emission_enabled else 1.0
		own = m.emission.srgb_to_linear() if m.emission_enabled else Color.BLACK
		if m.emission_energy_multiplier <= 0.0:
			m.emission_energy_multiplier = 1.0
			m.emission_texture = null
			own = Color.BLACK
		m.emission_operator = BaseMaterial3D.EMISSION_OP_ADD
		m.emission_enabled = true
	var entry := [weakref(m), amount, own]
	_fogged.append(entry)
	_fog_colour(entry)


func _fog_colour(entry: Array) -> void:
	var m: BaseMaterial3D = entry[0].get_ref()
	var add := _far_colour.srgb_to_linear() * float(entry[1])
	if m.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		m.albedo_color = Color(entry[2].r + add.r, entry[2].g + add.g, entry[2].b + add.b, entry[2].a).linear_to_srgb()
	else:
		add /= m.emission_energy_multiplier
		m.emission = Color(entry[2].r + add.r, entry[2].g + add.g, entry[2].b + add.b).linear_to_srgb()


# The fog or the light changed (scene_fog.gd).
func tint_far(c: Color) -> void:
	if c != _far_colour:
		_far_colour = c
		_fogged = _fogged.filter(func(e): return e[0].get_ref() != null)
		_fogged.map(_fog_colour)


# The object's height above its floor (0 = on it): Free place, or Lock to surface
# on a wall, ceiling or object. Its level ("y") stays.
func set_prop_h(id: int, h: float) -> void:
	if props.has(id):
		props[id]["h"] = h
		(props[id]["node"] as Node3D).position.y = float(props[id]["y"]) + float(props[id]["h"])
		_rel_update(id)
		_follow(id)


# The object's tilt (radians about X and Z; "rot" stays its turn): set when it is
# placed against a wall or ceiling.
func set_prop_tilt(id: int, rx: float, rz: float) -> void:
	if props.has(id):
		props[id]["rx"] = rx
		props[id]["rz"] = rz
		(props[id]["node"] as Node3D).rotation = Vector3(rx, float(props[id]["rot"]), rz)
		_rel_update(id)
		_follow(id)


var next_uid := 1              # props: the next persistent id ("u")
var _has_links := false        # some object is attached to another ("p")


var _by_uid := {}              # persistent id -> number, the first one that has it
var _kids := {}                # persistent id -> numbers of what is attached to it
var _links_ok := false         # both are up to date
var links_gen := 0             # counts up whenever they were worked out anew
var props_moved := 0           # counts up whenever an object is moved, turned, resized or built anew


func _know_links() -> void:
	if _links_ok:
		return
	_links_ok = true
	links_gen += 1
	_by_uid = {}
	_kids = {}
	for id in props:
		var u := int(props[id].get("u", 0))
		if not _by_uid.has(u):
			_by_uid[u] = id
		var p := int(props[id].get("p", 0))
		if p > 0:
			(_kids.get_or_add(p, []) as Array).append(id)


# The object with persistent id u, or -1.
func prop_by_uid(u: int) -> int:
	if u <= 0:
		return -1
	_know_links()
	return _by_uid.get(u, -1)


# The objects attached directly to object id.
func children_of(id: int) -> Array:
	if not _has_links or not props.has(id):
		return []
	var u := int(props[id].get("u", 0))
	if u <= 0:
		return []
	_know_links()
	return (_kids.get(u, []) as Array).duplicate()


# The object whose model holds node n (a mesh deep inside it), or -1.
func prop_of_node(n) -> int:
	var map := {}
	for id in props:
		if props[id]["node"] != null:
			map[props[id]["node"]] = id
	while n != null:
		if map.has(n):
			return map[n]
		n = n.get_parent()
	return -1


# Attaches object id to object `to`, where it is now. False when it would hang
# on itself (a loop) or either is missing.
func attach_prop(id: int, to: int) -> bool:
	if not props.has(id) or not props.has(to) or id == to:
		return false
	var a := to
	while a >= 0:
		if a == id:
			return false
		a = prop_by_uid(int(props[a].get("p", 0)))
	props[id]["p"] = int(props[to]["u"])
	_links_ok = false
	props[id].erase("t")  # it follows its parent now, not the ground
	_has_links = true
	_rel_update(id)
	return true


func detach_prop(id: int) -> void:
	if props.has(id):
		props[id].erase("p")
		_links_ok = false
		props[id].erase("rel")


# After a load or an undo: where every attached object sits on its parent.
func relink_props() -> void:
	_links_ok = false
	for id in props:
		if int(props[id].get("p", 0)) != 0:
			_has_links = true
	for id in props:
		_rel_update(id)


# Object id's place on its parent, kept while the parent moves.
func _rel_update(id: int) -> void:
	var o: Dictionary = props[id]
	if int(o.get("p", 0)) == 0:
		o.erase("rel")
		return
	var pid := prop_by_uid(int(o["p"]))
	if pid < 0 or o["node"] == null or props[pid]["node"] == null:
		o.erase("rel")
		return
	o["rel"] = (props[pid]["node"] as Node3D).transform.affine_inverse() * (o["node"] as Node3D).transform


# Moves, turns and resizes what is attached to object id along with it (and
# what is attached to that, and so on).
func _follow(id: int) -> void:
	props_moved += 1
	if _stones.has(id):
		_stone_moved[id] = true  # (perhaps next to another wall now)
	sticker_fx.object_moved(id)
	if fx != null:
		fx.weather.object_changed(id)
	if not _has_links or not props.has(id) or props[id]["node"] == null:
		return
	var xf := (props[id]["node"] as Node3D).transform
	for c in children_of(id):
		var o: Dictionary = props[c]
		if not o.has("rel") or o["node"] == null:
			continue
		var t: Transform3D = xf * (o["rel"] as Transform3D)
		var e := t.basis.orthonormalized().get_euler()
		o["x"] = t.origin.x
		o["z"] = t.origin.z
		o["h"] = t.origin.y - float(o["y"])
		o["rot"] = e.y
		o["rx"] = e.x
		o["rz"] = e.z
		o["size"] = t.basis.get_scale().x
		(o["node"] as Node3D).transform = Transform3D(Basis.from_euler(e).scaled_local(prop_scale(o)), t.origin)
		_follow(c)


var _tri_cache := {}           # mesh instance id -> [WeakRef(mesh), TriangleMesh] (surface_hit)


# The nearest visible surface the ray from `from` along `dir` meets, as
# {position, normal} in world space, or {}. Every drawn mesh counts (floors,
# walls, roofs and their undersides, stairs, terrain, objects) except hidden ones,
# DM marks and plant cut-outs. Used to place objects (Lock to surface).
func surface_hit(from: Vector3, dir: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	# The engine's culling finds the few meshes along the ray.
	for id in RenderingServer.instances_cull_ray(from, from + dir * maxf(4000.0, from.length() * 8.0), get_world_3d().scenario):
		var mi := instance_from_id(id) as MeshInstance3D
		if mi == null or not is_ancestor_of(mi) or mi.mesh == null or not mi.is_visible_in_tree() or mi.has_meta("dm_mark") or mi.has_meta("no_pick") or mi.has_meta("rock"):
			continue
		var xf := Models.Pic.place(mi, get_viewport().get_camera_3d())
		if (xf * mi.get_aabb()).intersects_ray(from, dir) == null:
			continue
		var tm := _tri_mesh(mi.mesh)
		if tm == null:
			continue
		var inv := xf.affine_inverse()
		var r := tm.intersect_ray(inv * from, inv.basis * dir)
		if r.is_empty():
			continue
		var pos: Vector3 = xf * (r["position"] as Vector3)
		var d := from.distance_to(pos)
		if d < best_d:
			best_d = d
			best = {"position": pos, "normal": (xf.basis.inverse().transposed() * (r["normal"] as Vector3)).normalized(), "node": mi}
	var cave := hollow.ray(from, dir, best_d)
	return best if cave.is_empty() or from.distance_to(cave["position"]) > best_d else cave


# A mesh's triangles for ray tests, built once per mesh and kept.
func _tri_mesh(m: Mesh) -> TriangleMesh:
	var id := m.get_instance_id()
	var c = _tri_cache.get(id)
	if c != null and (c[0] as WeakRef).get_ref() == m:
		return c[1]
	if _tri_jobs.has(id):
		_take_tri(id)
		return _tri_mesh(m)
	var tm := m.generate_triangle_mesh()
	if tm == null:
		return null
	if _tri_cache.size() > _tri_most:
		for k in _tri_cache.keys():
			if (_tri_cache[k][0] as WeakRef).get_ref() == null:
				_tri_cache.erase(k)  # its mesh is gone
		_tri_most = maxi(4000, _tri_cache.size() * 2)
	_tri_cache[id] = [weakref(m), tm]
	return tm


var _tri_most := 4000          # how many are kept before the gone ones are cleared out
const TRI_MANY := 60000        # corners from which a mesh is worked out ahead
var _tri_want: Array = []      # new objects to look at for that
var _tri_jobs := {}            # mesh instance id -> [task, WeakRef(mesh), where the result goes]


# Very detailed models are made ready for the mouse in the background as soon as they are in the
# scene, or it would stop the first time it is over one.
func _tris_ahead() -> void:
	for id in _tri_jobs.keys():
		if WorkerThreadPool.is_task_completed(_tri_jobs[id][0]):
			_take_tri(id)
	var t := Time.get_ticks_usec()
	while not _tri_want.is_empty() and Time.get_ticks_usec() - t < 1000:
		var n = _tri_want.pop_back()
		if not is_instance_valid(n):
			continue
		var list: Array = (n as Node).find_children("*", "MeshInstance3D", true, false)
		if n is MeshInstance3D:
			list.append(n)
		for mi: MeshInstance3D in list:
			_tri_ahead(mi.mesh)


func _tri_ahead(mesh: Mesh) -> void:
	if not mesh is ArrayMesh or _tri_cache.has(mesh.get_instance_id()) or _tri_jobs.has(mesh.get_instance_id()):
		return
	var m := mesh as ArrayMesh
	var corners := 0
	for i in m.get_surface_count():
		if m.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
			return
		var indexed := m.surface_get_array_index_len(i)
		corners += indexed if indexed > 0 else m.surface_get_array_len(i)
	if corners < TRI_MANY:
		return
	var parts: Array = []
	for i in m.get_surface_count():
		var arrays := m.surface_get_arrays(i)
		parts.append([arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_INDEX]])
	var out: Array = []
	_tri_jobs[m.get_instance_id()] = [WorkerThreadPool.add_task(_tri_make.bind(parts, out)), weakref(m), out]


# (In the background.)
static func _tri_make(parts: Array, out: Array) -> void:
	var faces := PackedVector3Array()
	for p in parts:
		var pts: PackedVector3Array = p[0]
		if p[1] == null or (p[1] as PackedInt32Array).is_empty():
			faces.append_array(pts)
			continue
		var order: PackedInt32Array = p[1]
		var at := faces.size()
		faces.resize(at + order.size())
		for k in order.size():
			faces[at + k] = pts[order[k]]
	var tm := TriangleMesh.new()
	if tm.create_from_faces(faces):
		out.append(tm)


# Waits for it if it isn't done yet.
func _take_tri(id: int) -> void:
	var job: Array = _tri_jobs[id]
	_tri_jobs.erase(id)
	WorkerThreadPool.wait_for_task_completion(job[0])
	if (job[1] as WeakRef).get_ref() != null and not (job[2] as Array).is_empty():
		_tri_cache[id] = [job[1], job[2][0]]


func _exit_tree() -> void:
	for id in _tri_jobs.keys():
		_take_tri(id)


func turn_prop(id: int, rot: float) -> void:
	if props.has(id):
		props[id]["rot"] = wrapf(rot, -PI, PI)
		(props[id]["node"] as Node3D).rotation.y = props[id]["rot"]
		_rel_update(id)
		_follow(id)


func size_prop(id: int, size: float) -> void:
	if props.has(id):
		props[id]["size"] = maxf(size, 0.01)
		(props[id]["node"] as Node3D).scale = prop_scale(props[id])
		_rel_update(id)
		_follow(id)


# Taller or flatter than its own shape (1 = as it is), whatever its size.
func stretch_prop(id: int, v: float) -> void:
	if props.has(id):
		props[id]["v"] = maxf(v, 0.001)
		size_prop(id, float(props[id]["size"]))


func prop_scale(o: Dictionary) -> Vector3:
	var s := float(o["size"])
	return Vector3(s, s * float(o.get("v", 1.0)), s)


func paint_prop(id: int, spec: Dictionary) -> void:
	if props.has(id) and Models.Pic.is_pic(props[id]["kind"]):
		if spec.get("t", "") != "":  # another picture
			set_picture(id, Models.Pic.parse(props[id]["kind"]).merged({"t": spec["t"], "c": spec.get("c", "ffffff")}, true))
	elif props.has(id) and not Props.is_sprite_kind(props[id]["kind"]):
		props[id]["spec"] = spec
		_build_prop(props[id])


func remove_prop(id: int) -> bool:
	for c in children_of(id):
		remove_prop(c)  # what is attached goes with it
	if props.has(id):
		var on_it: Array = sticker_fx.on_object(int(props[id].get("u", 0)))
		on_it.reverse()
		for i in on_it:
			sticker_fx.remove(i)
	if fx != null and props.has(id) and gives_light(id):
		fx.moved = true
	return _remove(props, id)


# The object with this name (case ignored), or -1.
func prop_by_name(n: String) -> int:
	var low := n.to_lower()
	if low == "":
		return -1
	for id in props:
		if str(props[id].get("name", "")).to_lower() == low:
			return id
	return -1


# Scripted movement: the named object glides to (x, z) in dur seconds.
func glide_prop(n: String, x: float, z: float, rot: float, dur: float) -> void:
	var id := prop_by_name(n)
	if id < 0:
		return
	var o: Dictionary = props[id]
	var from := Vector2(o["x"], o["z"])
	var node: Node3D = o["node"]
	if o.has("tween") and is_instance_valid(o["tween"]):
		(o["tween"] as Tween).kill()
	var tw := create_tween()
	o["tween"] = tw
	var stood := footing.rests(id)
	turn_prop(id, rot + PI)  # objects face -Z; turn the front along the way
	tw.tween_method(func(t: float):
		if props.has(id):
			var q := from.lerp(Vector2(x, z), t)
			move_prop(id, q.x, q.y)
			if stood:
				footing.put(id), 0.0, 1.0, maxf(0.05, dur))
	if node == null:
		tw.kill()


# ---------------- Light and sound sources ----------------

# Which objects give light, where the scene says so ("propLights"): kind -> light.
var prop_lights := {}


# The light an object gives (asset_roles.gd), [] = none. The GM's own setting
# counts for them in every scene; it reaches players through the scene.
func light_of(kind: String) -> Array:
	if fx != null and fx.dm and AR.has_own_light(kind):
		return AR.light_of(kind)
	return prop_lights[kind] if prop_lights.has(kind) else AR.shipped_light(kind)


# ... this very object. "shine" = the light of a laid item: [bright, dim, colour, where in it], [] = it is out.
func gives_light(id: int) -> bool:
	return not props[id]["shine"].is_empty() if props[id].has("shine") else not light_of(props[id]["kind"]).is_empty()


# Which wall types let light / sound / sight (targeting and attacks) through, unless a piece says otherwise (lb / sb / vb).
const LIGHT_PASS := {"wall": false, "none": true, "window": true, "glass": true, "force": true, "phantom": false, "invisible": true}
const SOUND_PASS := {"wall": false, "none": true, "window": true, "glass": false, "force": true, "phantom": true, "invisible": true}
const SIGHT_PASS := {"wall": false, "none": true, "window": true, "glass": false, "force": false, "phantom": true, "invisible": true}


func add_light(at: Vector3, b: float, d: float, c: String, neg: int, on := "") -> int:
	b = maxf(b, 0.0)
	var l := {"x": snappedf(at.x, 0.01), "z": snappedf(at.z, 0.01), "y": snappedf(at.y, 0.05), "b": snappedf(b, 0.01),
		"d": snappedf(maxf(d, b), 0.01), "c": c.to_lower() if c.is_valid_html_color() and c.length() == 6 else "ffcc88", "neg": clampi(neg, 0, 2)}
	if on.strip_edges() != "":
		l["on"] = on.strip_edges()
	lights.append(l)
	if fx != null:
		fx.dirty = true
	return lights.size() - 1


func add_sound(at: Vector3, s: String, r: float, v: float, on := "") -> int:
	if s == "":
		return -1
	var e := {"x": snappedf(at.x, 0.01), "z": snappedf(at.z, 0.01), "y": snappedf(at.y, 0.05), "s": s,
		"r": maxf(snappedf(r, 0.01), 0.05), "v": maxf(snappedf(v, 0.01), 0.0)}
	if on.strip_edges() != "":
		e["on"] = on.strip_edges()
	sounds.append(e)
	if fx != null:
		fx.dirty = true
	return sounds.size() - 1


# Removes the light or sound nearest p (within 1.5 squares, on this level). True if one went.
func remove_fx_near(p: Vector3, list_name: String) -> bool:
	var list: Array = lights if list_name == "lights" else sounds
	var best := -1
	var best_d := 1.5
	for i in list.size():
		var e: Dictionary = list[i]
		if absf(float(e["y"]) - p.y) > 1.0:
			continue
		var d := Vector2(e["x"], e["z"]).distance_to(Vector2(p.x, p.z))
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return false
	list.remove_at(best)
	if fx != null:
		fx.dirty = true
	return true


func _wall_passes(wp: Dictionary, pass_table: Dictionary, key: String) -> bool:
	if wp.get("leaf", false):
		return true  # a hidden door: it stops things as a door, while it is shut
	var pi: int = wp["piece"]
	if pi >= 0 and pi < pieces.size() and pieces[pi].has(key):
		return int(pieces[pi][key]) == 0
	return pass_table.get(wp["t"], false)


# Every wall and shut door that stops light and stands at all heights from y0 to y1: [[a, b], ...].
func light_walls(y0: float, y1: float, smoke := false) -> Array:
	var out: Array = []
	for wp in wall_parts:
		var y: float = wp["y"]
		if y + float(wp.get("y0", 0.0)) <= y0 and y + float(wp["h"]) >= y1 and not _wall_passes(wp, SOUND_PASS if smoke else LIGHT_PASS, "" if smoke else "lb"):
			out.append([wp["a"], wp["b"]])
	for i in segments.size():
		if _seg_door[i] != "" and not _seg_open(i) and _seg_y[i] <= y0 and _seg_y[i] + _seg_height[i] >= y1:
			out.append([segments[i][0], segments[i][1]])
	if y0 >= 0.0 and y1 <= WALL_HEIGHT:
		for w in walls.values():
			var half := Vector2(0.5, 0) if w["axis"] == "x" else Vector2(0, 0.5)
			var mid := Vector2(w["x"], w["z"])
			out.append([mid - half, mid + half])
	return out


# True when a wall that stops light (kind "l") or sound ("s") stands between a
# and b: room and line walls by their wall type (or the piece's own setting),
# shut doors, old grid walls.
func light_blocked(a: Vector3, b: Vector3, kind: String) -> bool:
	var a2 := Vector2(a.x, a.z)
	var b2 := Vector2(b.x, b.z)
	var hy := minf(a.y, b.y) + 0.1
	var pass_table: Dictionary = LIGHT_PASS if kind == "l" else SOUND_PASS
	var key := "lb" if kind == "l" else "sb"
	for wp in wall_parts:
		var y0: float = wp["y"]
		if hy < y0 + float(wp.get("y0", 0.0)) or hy > y0 + float(wp["h"]) or _wall_passes(wp, pass_table, key):
			continue
		if Geometry2D.segment_intersects_segment(a2, b2, wp["a"], wp["b"]) != null:
			return true
	for i in segments.size():
		if _seg_door[i] != "" and not _seg_open(i) and _seg_meets(i, hy - 0.05) \
				and Geometry2D.segment_intersects_segment(a2, b2, segments[i][0], segments[i][1]) != null:
			return true
	if kind == "l" and _floor_between(a2, a.y, b2, b.y):
		return true
	if kind == "l" and not _stones.is_empty() and _stone_between(a, b):
		return true
	if hollow.between(a, b):
		return true
	if not walls.is_empty() and hy < WALL_HEIGHT and blocks_line(Vector3(a.x, 0.0, a.z), Vector3(b.x, 0.0, b.z), false):
		return true
	return false


# The object under a ground point (the closest one whose footprint holds it), or -1.
func prop_at(p: Vector3) -> int:
	var best := -1
	var best_d := INF
	for id in props:
		var o: Dictionary = props[id]
		if absf((0.0 if o.get("t", false) else float(o["y"])) - edit_level) > 0.01 or o.has("world"):
			continue  # another level, or not part of the scene (script objects, laid items)
		var local := Vector3(p.x - o["x"], 0, p.z - o["z"]).rotated(Vector3.UP, -float(o["rot"]))
		var half := _footprint(o)
		if absf(local.x) <= half.x and absf(local.z) <= half.y:
			var d := Vector2(local.x, local.z).length()
			if d < best_d:
				best_d = d
				best = id
	return best


# Half width and depth of an object on the ground (at least a small square).
func _footprint(o: Dictionary) -> Vector2:
	var solid: Array = Models.footprint(o["kind"]) if Models.is_kind(o["kind"]) else _own_solid(o)
	var h := Vector2(solid[0], solid[1]) if not solid.is_empty() else Vector2(0.3, 0.3)
	return Vector2(maxf(h.x, 0.2), maxf(h.y, 0.2)) * float(o["size"])


# An object's own box [half width, half depth] ([] = none): props.gd, or a model's size;
# a tree's foot has its middle's x and z as well (Models.foot).
func _own_solid(o: Dictionary) -> Array:
	if Props.is_stone(o["kind"]):
		# Hanging ones and those low enough to step over stop nobody.
		return [] if Props.mount(o["kind"]) == "top" or stone_height(o) < STEP_UP else _stone_box(o)
	if Models.Pic.is_pic(o["kind"]):
		return []  # one walks through a picture, unless the GM says no
	if Models.is_kind(o["kind"]):
		return Models.foot(o["kind"])
	return Props.KINDS[o["kind"]]["solid"]


# The box that stops walking, or []: the object's own unless the DM set it ("b": 1 / 0).
func solid_of(o: Dictionary) -> Array:
	var b := int(o.get("b", -1))
	if b == 0:
		return []
	var s := _own_solid(o)
	if b == 1 and Models.Pic.is_pic(o["kind"]):
		return Models.footprint(o["kind"])
	return s if not s.is_empty() or b != 1 else (_stone_box(o) if Props.is_stone(o["kind"]) else [0.3, 0.3])


# Where on the map the middle of that box is.
static func solid_middle(o: Dictionary, solid: Array) -> Vector2:
	var at := Vector2(float(o["x"]), float(o["z"]))
	if solid.size() < 4:
		return at
	return at + Vector2(solid[2], solid[3]).rotated(-float(o["rot"])) * float(o["size"])


# Whether a kind stops walking when the DM hasn't said: models do, props.gd as listed.
func default_block(kind: String) -> bool:
	return (Models.is_kind(kind) and not Models.Pic.is_pic(kind)) or (Props.KINDS.has(kind) and (Props.KINDS[kind]["solid"] as Array).size() == 2)


func blocks(id: int) -> bool:
	return props.has(id) and not solid_of(props[id]).is_empty()


func set_prop_block(id: int, on: bool) -> void:
	if props.has(id):
		props[id]["b"] = -1 if on == (not _own_solid(props[id]).is_empty()) else int(on)


# ---------------- Stalagmites, stalactites, columns ----------------

var _stones := {}              # id -> its entry in props, for the ones made of dripstone
var _stone_walls := {}         # cell -> wall parts with a texture of their own near it
var _stone_walls_gen := -1     # _build_gen they were collected for
var hide_hanging := false      # the GM in Play mode with roofs off: stalactites go with the roofs (tiled ones always do)
const STONE_CELL := 4.0
const STONE_SIGHT := 0.2       # half a width (squares) from which one hides what is behind it


func stone_height(o: Dictionary) -> float:
	return float(Bumpy.STONE[o["kind"]][0]) * float(o["size"]) * float(o.get("v", 1.0))


func _stone_box(o: Dictionary) -> Array:
	var h: Vector2 = Bumpy.stone(o["kind"], int(o["seed"]))["half"]
	return [h.x, h.y]


func _prop_shown(o: Dictionary) -> bool:
	return shown_at(Vector3(o["x"], float(o["y"]) + float(o.get("h", 0.0)), o["z"]), float(o["y"])) and (roofs_visible or not (Models.is_roof(o["kind"]) or hide_hanging and o["kind"] == "stalactite_gen"))


func _show_hanging() -> void:
	for o in props.values():
		if Models.is_roof(o["kind"]) or o["kind"] == "stalactite_gen":
			(o["node"] as Node3D).visible = _prop_shown(o)


# The look of a dripstone nobody gave one: that of the cave wall it belongs to, the
# nearest wall's own if it was painted, else its room's. {} = plain walls.
func stone_spec(o: Dictionary) -> Dictionary:
	if not (o["spec"] as Dictionary).is_empty():
		return o["spec"]
	var p := Vector2(o["x"], o["z"])
	var y := float(o["y"])
	if not rock.w.is_empty() and rock.near(p, y + (float(o.get("h", 0.0)) - 2.0 if Props.mount(o["kind"]) == "top" else 0.0), 2.5) > -INF:
		return rock.w
	for sh in shapes:
		if absf(float(sh["y"]) - y) < 0.3 and Rooms.inside([sh], p):
			var own := _painted_wall(p, y)
			if not own.is_empty():
				return own
			var w: Dictionary = rooms[sh["room"]]["w"]
			return w if not w.is_empty() else Props.default_spec(o["kind"], "a")
	return Props.default_spec(o["kind"], "a")


func _painted_wall(p: Vector2, y: float) -> Dictionary:
	if pieces.is_empty():
		return {}
	if _stone_walls_gen != _build_gen:
		_stone_walls_gen = _build_gen
		_stone_walls = {}
		for wp in wall_parts:
			var box := Rect2(wp["a"], Vector2.ZERO).expand(wp["b"]).grow(STONE_CELL)
			for j in range(floori(box.position.y / STONE_CELL), floori(box.end.y / STONE_CELL) + 1):
				for i in range(floori(box.position.x / STONE_CELL), floori(box.end.x / STONE_CELL) + 1):
					_stone_walls.get_or_add(Vector2i(i, j), []).append(wp)
	var best := INF
	var wall := {}
	for wp in _stone_walls.get(Vector2i(floori(p.x / STONE_CELL), floori(p.y / STONE_CELL)), []):
		var d := Geometry2D.get_closest_point_to_segment(p, wp["a"], wp["b"]).distance_to(p)
		if d < best - 0.001 and absf(float(wp["y"]) - y) < 0.3 and wp["t"] != "none":  # (at a corner always the same one)
			best = d
			wall = wp
	if wall.is_empty() or int(wall["piece"]) < 0 or int(wall["piece"]) >= pieces.size():
		return {}
	var face := 0 if (p - (wall["a"] as Vector2)).dot(wall["front"]) > 0.0 else 1
	return pieces[wall["piece"]]["f"][face]


# The walls (or where it stands) changed: a dripstone without a look of its own follows.
var _stone_todo: Array = []    # those next to a change, a few per frame
var _stone_moved := {}         # numbers of those that were moved, before the others


func _skin_stones(least_ms := 1.0) -> void:
	var t := Time.get_ticks_usec()
	for id in _stone_moved.keys():
		if Time.get_ticks_usec() - t >= least_ms * 1000.0:
			return
		_stone_moved.erase(id)
		if _stones.has(id):
			_skin_stone(_stones[id])
	while not _stone_todo.is_empty() and Time.get_ticks_usec() - t < least_ms * 1000.0:
		_skin_stone(_stone_todo.pop_back())


# The rock got another texture: those in its caves have it too.
func skin_stones() -> void:
	for id in _stones:
		_stone_moved[id] = true


func _skin_stone(o: Dictionary) -> void:
	if (o["spec"] as Dictionary).is_empty() and is_instance_valid(o["node"]):
		var m := material_for(stone_spec(o))
		((o["node"] as Node).get_child(0) as MeshInstance3D).material_override = _unfaded(m, o.get("fa", 0.0)) if o.get("far", false) else m


var _roof_shapes: Array = []   # [[merged outline, its room], ...] of every ceiling built


# The ceiling over p on level y: [its height, how far its bumps hang down there], or [] without one.
func ceiling_over(p: Vector2, y: float) -> Array:
	for e in _roof_shapes:
		var room: Dictionary = e[1]
		if absf(float(room["y"]) - y) < 0.01 and Rooms.inside([e[0]], p):
			return [y + float(room["h"]), Bumpy.ceiling_drop(p, float(room["b"][0]), float(room["b"][1]), Bumpy.seed_of(seed_point(room)))]
	return []


# True when a dripstone that is thick enough where the line passes it stands between a and b.
# How wide a stone is to each side at this height, 0 where it doesn't block sight (as below, upright).
func stone_half(o: Dictionary, y: float) -> float:
	var q := (o["node"] as Node3D).transform.affine_inverse() * Vector3(o["x"], y, o["z"])
	var info := Bumpy.stone(o["kind"], int(o["seed"]))
	var t := absf(q.y) / float(info["tall"])
	if t > 1.0 or (q.y > 0.0) == (Props.mount(o["kind"]) == "top"):
		return 0.0
	var r: PackedFloat32Array = info["r"]
	var wide := r[int(t * (r.size() - 1))] * float(o["size"])
	return wide if wide >= STONE_SIGHT else 0.0


func _stone_between(a: Vector3, b: Vector3) -> bool:
	var a2 := Vector2(a.x, a.z)
	var b2 := Vector2(b.x, b.z)
	for o in _stones.values():
		var size := float(o["size"])
		var tall := stone_height(o)
		var at := Vector2(o["x"], o["z"])
		if Geometry2D.get_closest_point_to_segment(at, a2, b2).distance_to(at) > size + tall * (absf(float(o.get("rx", 0.0))) + absf(float(o.get("rz", 0.0)))):
			continue
		# Along its own axis: how wide is it where the line comes closest?
		var inv := (o["node"] as Node3D).transform.affine_inverse()
		var la := inv * a
		var lb := inv * b
		var flat := Vector2(lb.x - la.x, lb.z - la.z)
		var k := clampf(-Vector2(la.x, la.z).dot(flat) / maxf(flat.length_squared(), 1e-9), 0.0, 1.0)
		var q := la.lerp(lb, k)
		var info := Bumpy.stone(o["kind"], int(o["seed"]))
		var t := absf(q.y) / float(info["tall"])
		if t > 1.0 or (q.y > 0.0) == (Props.mount(o["kind"]) == "top"):
			continue
		var r: PackedFloat32Array = info["r"]
		var f := t * (r.size() - 1)
		var wide := lerpf(r[int(f)], r[mini(int(f) + 1, r.size() - 1)], f - int(f))
		if wide * size >= STONE_SIGHT and Vector2(q.x, q.z).length() < wide:
			return true
	return false


# ---------------- Materials ----------------

# The material for a texture spec. Floors and walls use world-placed textures,
# so neighbouring squares join up; objects (local) carry theirs as they move.
# kept_as: another name to keep it under, for one that is changed afterwards.
func material_for(spec: Dictionary, local := false, kept_as := "") -> Material:
	var key := kept_as if kept_as != "" else Textures.spec_key(spec) + ("|local" if local else "")
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.roughness = 0.92
	m.albedo_color = Color.html(spec.get("c", "ffffff"))
	var id: String = spec.get("t", "")
	var turns := int(spec.get("r", 0))
	if Textures.SPRITES.has(id):
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		m.alpha_scissor_threshold = 0.5
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	else:
		var s := maxf(float(spec.get("s", 1.0)), 0.0001)
		m.uv1_triplanar = true
		m.uv1_world_triplanar = not local
		m.uv1_scale = Vector3.ONE / s
	var t := tex.get_texture(id, turns) if id != "" else null
	if t != null:
		m.albedo_texture = t
	elif id.begins_with("file:"):
		if not _waiting.has(id):
			_waiting[id] = []
		_waiting[id].append([m, turns])
	_mats[key] = m
	return m


func _on_texture_loaded(id: String) -> void:
	for pair in _waiting.get(id, []):
		(pair[0] as StandardMaterial3D).albedo_texture = tex.get_texture(id, pair[1])
	_waiting.erase(id)
	for key in props:
		var o: Dictionary = props[key]
		if Models.Pic.is_pic(o["kind"]) and Models.Pic.parse(o["kind"])["t"] == id and not Models._cache.has(o["kind"]):
			_shape_known(o["kind"])
	soft_fx.texture_loaded()
	road.texture_loaded()


static func effect_key(x: int, z: int, kind: String, y := 0.0) -> String:
	return "%d,%d,%s" % [x, z, kind] + (",%.2f" % y if y != 0.0 else "")


# The height saved with an effect (0 = none).
func _effect_height(e: Array) -> float:
	return snappedf(float(e[5]), 0.01) if e.size() >= 6 and _is_num(e[5]) else 0.0


# How high it stands: on its cave floor, or on the ground storey's ground.
func _effect_y(e: Dictionary) -> float:
	var p := Vector2(e["x"], e["z"])
	if e["y"] == 0.0:
		return terrain_y(p)
	var cave := hollow.near(p, e["y"], 1.0)
	return cave if cave > -INF else e["y"]


# Different effects stack on a square; placing the same kind again replaces it.
# y: the height of the cave floor it stands on, 0 = on the ground.
func add_effect(x: int, z: int, kind: String, rot: float, g := 0, y := 0.0) -> void:
	y = snappedf(y, 0.01)
	remove_effect(x, z, kind, y)
	var n := Effects.make_scene_effect(kind)
	n.rotation.y = rot
	add_child(n)
	var e := {"node": n, "x": x, "z": z, "kind": kind, "rot": rot, "g": g, "y": y}
	n.position = Vector3(x, _effect_y(e), z)
	effects[effect_key(x, z, kind, y)] = e


# Removes that kind from the square, or every effect there if kind is "".
func remove_effect(x: int, z: int, kind := "", y := 0.0) -> bool:
	if kind != "":
		return _remove(effects, effect_key(x, z, kind, y))
	var any := false
	for key in effects_at(x, z):
		any = _remove(effects, key) or any
	return any


# Keys of the effects on a square, in the order they were placed.
func effects_at(x: int, z: int) -> Array:
	var out := []
	for key in effects:
		if effects[key]["x"] == x and effects[key]["z"] == z:
			out.append(key)
	return out


func remove_wall(x: float, z: float, axis: String) -> bool:
	return _remove(walls, wall_key(x, z, axis))


func _remove(dict: Dictionary, key) -> bool:
	if not dict.has(key):
		return false
	(dict[key]["node"] as Node).queue_free()
	dict.erase(key)
	if is_same(dict, props):
		_links_ok = _links_ok and not _has_links
		_stones.erase(key)
		sticker_fx.object_moved(key)
		if fx != null:
			fx.weather.object_changed(key)
	elif not is_same(dict, effects):
		sticker_fx.surfaces_moved()
	return true


# ---------------- Collision ----------------

# Moves a body of the given radius by `motion` on the ground, stopping at walls
# and sliding along them. Steps are short so a slow frame can't skip through a
# thin wall. A body already touching a wall (say, a scene loaded on top of it)
# may still move, as long as it doesn't go deeper.
func slide_move(pos: Vector3, motion: Vector3, radius: float) -> Vector3:
	if walls.is_empty() and props.is_empty() and _seg_boxes.is_empty() and ramps.is_empty() and hollow.is_empty():
		return pos + motion
	var steps := maxi(1, ceili(motion.length() / 0.1))
	var step := motion / steps
	var p := pos
	for i in steps:
		var try_x := p + Vector3(step.x, 0, 0)
		if _can_stand(p, try_x, radius):
			p = try_x
		var try_z := p + Vector3(0, 0, step.z)
		if _can_stand(p, try_z, radius):
			p = try_z
	return p


func _can_stand(from: Vector3, to: Vector3, radius: float) -> bool:
	if not ramps.is_empty():
		var deep := _ramp_depth(Vector2(to.x, to.z), from.y)
		if deep > 0.0:
			# (one that is in it already may move, but not deeper)
			var was := _ramp_depth(Vector2(from.x, from.z), from.y)
			if was <= 0.0 or deep > was + 0.001:
				return false
	var gap := _wall_gap(to, radius)
	return gap >= 0.0 or gap > _wall_gap(from, radius)


# Distance from the body's edge to the nearest wall; negative means overlapping.
func _wall_gap(p: Vector3, radius: float) -> float:
	var best := hollow.gap(p, radius)
	var half_long := (1.0 + WALL_THICK) / 2.0
	var half_thin := WALL_THICK / 2.0
	for w in walls.values():
		if p.y >= WALL_HEIGHT - 0.05 or p.y + BODY_HEIGHT <= 0.05:
			break  # grid walls stand on the ground level only
		var hx := half_long if w["axis"] == "x" else half_thin
		var hz := half_thin if w["axis"] == "x" else half_long
		var ox := absf(p.x - float(w["x"])) - hx   # > 0: outside on this axis
		var oz := absf(p.z - float(w["z"])) - hz
		if ox > radius + 1.0 or oz > radius + 1.0:
			continue
		var dx := maxf(ox, 0.0)
		var dz := maxf(oz, 0.0)
		# Signed distance to the wall box: negative (how deep) when inside it.
		var d := sqrt(dx * dx + dz * dz) + minf(maxf(ox, oz), 0.0)
		best = minf(best, d - radius)
	# Room walls: boxes along their segment.
	for si in _segs_near(Rect2(Vector2(p.x, p.z) - Vector2.ONE * (radius + 1.5), Vector2.ONE * (radius + 1.5) * 2.0)):
		if _seg_open(si) or not _seg_meets(si, p.y):
			continue
		var sb: Array = _seg_boxes[si]
		var rel := Vector2(p.x, p.z) - (sb[0] as Vector2)
		var dir: Vector2 = sb[2]
		var ox := absf(rel.dot(dir)) - (float(sb[1]) + half_thin)
		var oz := absf(rel.cross(dir)) - half_thin
		if ox > radius + 1.0 or oz > radius + 1.0:
			continue
		var sdx := maxf(ox, 0.0)
		var sdz := maxf(oz, 0.0)
		var gap := sqrt(sdx * sdx + sdz * sdz) + minf(maxf(ox, oz), 0.0) - radius
		if gap < minf(best, 0.0) and _up_over(p, float(_seg_y[si]) + float(_seg_height[si])):
			continue
		best = minf(best, gap)
	# Solid objects (tables, barrels, trees) are boxes turned with the object.
	for o in _props_near(p):
		var solid: Array = solid_of(o)
		if solid.is_empty() or absf(float(o["y"]) - p.y) > 1.2:
			continue
		var mid := solid_middle(o, solid)
		var ddx := p.x - mid.x
		var ddz := p.z - mid.y
		var reach := Vector2(solid[0], solid[1]).length() * float(o["size"]) + radius
		if absf(ddx) > reach or absf(ddz) > reach:
			continue
		var local := Vector3(ddx, 0, ddz).rotated(Vector3.UP, -float(o["rot"]))
		var ox := absf(local.x) - float(solid[0]) * float(o["size"])
		var oz := absf(local.z) - float(solid[1]) * float(o["size"])
		var dx := maxf(ox, 0.0)
		var dz := maxf(oz, 0.0)
		best = minf(best, sqrt(dx * dx + dz * dz) + minf(maxf(ox, oz), 0.0) - radius)
	return best


# True when a body at p is on the last steps up to the storey that begins where a wall of the one below
# ends (top): then that wall is only the edge of the floor it steps onto.
func _up_over(p: Vector3, top: float) -> bool:
	if ramps.is_empty() or top - p.y > STEP_UP:
		return false
	var at := Vector2(p.x, p.z)
	if ramps.any(func(r): return absf(maxf(r["y0"], r["y1"]) - top) < 0.1 and _ramp_t(r, at) >= 0.0):
		return true
	return shapes.any(func(sh): return absf(float(sh["y"]) - top) < 0.1 and _shape_box(sh).has_point(at) and Rooms.inside([sh], at))


var _near_frame := -1
var _near_at := Vector3.INF
var _near_props: Array = []


# The solid objects within a square or so of p. Looked up anew every few frames and
# after half a square: a step asks for them many times, and a cave has hundreds.
func _props_near(p: Vector3) -> Array:
	var now := Engine.get_process_frames()
	if _near_frame >= 0 and now - _near_frame < 8 and _near_at.distance_squared_to(p) < 0.25:
		return _near_props
	_near_frame = now
	_near_at = p
	_near_props = []
	for o in props.values():
		if absf(p.x - o["x"]) > 6.0 and o["size"] <= 1.0 and not Models.is_kind(o["kind"]):
			continue  # nothing built in is this wide
		var solid: Array = solid_of(o)
		if not solid.is_empty() and Vector2(p.x, p.z).distance_to(solid_middle(o, solid)) < Vector2(solid[0], solid[1]).length() * float(o["size"]) + 2.0:
			_near_props.append(o)
	return _near_props


const EYE := 0.9  # sight goes from here above the feet of one to the same height on the other

# True when a wall, a shut door, a thick stalagmite or a storey's floor stands between two characters
# (a and b = where their feet are). Walls by their type or the piece's own setting; lower ones than the line don't.
func blocks_line(a: Vector3, b: Vector3, stones := true) -> bool:
	var a2 := Vector2(a.x, a.z)
	var b2 := Vector2(b.x, b.z)
	var ya := a.y + EYE
	var yb := b.y + EYE
	var far := a2.distance_to(b2)
	for wp in wall_parts:
		var hit = Geometry2D.segment_intersects_segment(a2, b2, wp["a"], wp["b"])
		if hit == null or wp.get("lintel", false) or _wall_passes(wp, SIGHT_PASS, "vb"):
			continue
		var y := lerpf(ya, yb, a2.distance_to(hit) / far if far > 0.0 else 0.0)
		if y > float(wp["y"]) and y < float(wp["y"]) + float(wp["h"]):
			return true
	for i in segments.size():
		if _seg_door[i] == "" or _seg_open(i):
			continue
		var hit = Geometry2D.segment_intersects_segment(a2, b2, segments[i][0], segments[i][1])
		if hit == null:
			continue
		var y := lerpf(ya, yb, a2.distance_to(hit) / far if far > 0.0 else 0.0)
		if y > float(_seg_y[i]) and y < float(_seg_y[i]) + float(_seg_height[i]):
			return true
	if _floor_between(a2, ya, b2, yb):
		return true
	if stones and not _stones.is_empty() and _stone_between(Vector3(a.x, ya, a.z), Vector3(b.x, yb, b.z)):
		return true
	if hollow.between(Vector3(a.x, ya, a.z), Vector3(b.x, yb, b.z)):
		return true
	var half_long := (1.0 + WALL_THICK) / 2.0
	var half_thin := WALL_THICK / 2.0
	var steps := maxi(1, ceili(far / 0.04))
	for w in walls.values():
		var hx := half_long if w["axis"] == "x" else half_thin
		var hz := half_thin if w["axis"] == "x" else half_long
		var wx := float(w["x"])
		var wz := float(w["z"])
		# Skip walls nowhere near the line's bounding box.
		if wx + hx < minf(a.x, b.x) or wx - hx > maxf(a.x, b.x) \
				or wz + hz < minf(a.z, b.z) or wz - hz > maxf(a.z, b.z):
			continue
		for i in range(1, steps):
			var p := a.lerp(b, float(i) / steps)
			if absf(p.x - wx) <= hx and absf(p.z - wz) <= hz and p.y + EYE < WALL_HEIGHT:
				return true
	return false


# A floor between two storeys, except where it has an opening.
func _floor_between(a: Vector2, ya: float, b: Vector2, yb: float) -> bool:
	for list in [shapes, grounds]:
		for sh in list:
			var fy := float(sh["y"])
			if fy > minf(ya, yb) and fy < maxf(ya, yb) and Rooms.inside([sh], a.lerp(b, (fy - ya) / (yb - ya))):
				return true
	return false


# ---------------- Floors, grounds, wall ends, wall styles ----------------

# Every room edge and line wall end, per level: which way the walls leave it
# (box walls only stretch into a corner where another wall leaves at an angle).
func _collect_corners() -> void:
	_corner_dirs = {}
	for sh in shapes:
		var rings: Array = [sh["outer"]]
		rings.append_array(sh["holes"])
		for ring in rings:
			for i in ring.size():
				_corner_edge(ring[i], ring[(i + 1) % ring.size()], sh["y"])
	for l in lines:
		_corner_edge(l["a"], l["b"], l["y"])


func _corner_edge(a: Vector2, b: Vector2, y: float, gone := false) -> void:
	if a.distance_to(b) < 0.02:
		return
	var d := (b - a).normalized()
	if gone:
		(_corner_dirs.get(_corner_key(a, y), []) as Array).erase(d)
		(_corner_dirs.get(_corner_key(b, y), []) as Array).erase(-d)
		return
	_corner_dirs.get_or_add(_corner_key(a, y), []).append(d)
	_corner_dirs.get_or_add(_corner_key(b, y), []).append(-d)


static func _corner_key(p: Vector2, y: float) -> String:
	return "%.1f,%.1f@%.2f" % [p.x, p.y, y]


# True when some wall leaves point p at an angle to `out` (the direction this
# wall leaves p in).
func _corner_at(p: Vector2, out: Vector2) -> bool:
	var same := 0
	for k in [_corner_key(p, _build_y)]:
		for d in _corner_dirs.get(k, []):
			var dv: Vector2 = d
			if absf(dv.cross(out)) > 0.2:
				return true  # a wall at an angle
			if dv.dot(out) > 0.9:
				same += 1  # this wall itself, or a second one the same way
	if same >= 2:
		return true
	# Points close to a rounding edge: look at the neighbours too.
	for k in [_corner_key(p + Vector2(0.04, 0.04), _build_y), _corner_key(p - Vector2(0.04, 0.04), _build_y)]:
		for d in _corner_dirs.get(k, []):
			var dv: Vector2 = d
			if absf(dv.cross(out)) > 0.2:
				return true
	return false


func _owner_style(owner: Array) -> String:
	var list: Array = rooms if owner[0] == "room" else lines
	if owner[1] < 0 or owner[1] >= list.size():
		return "plain"
	return str(list[owner[1]].get("st", "plain"))


# Stretches of line wall li that no room wall or earlier line wall covers:
# [[t0, t1], ...] along a->b (all of it if nothing covers it; [] if all covered).
var _span_edges := {}          # level -> room edges [a, b, box], reset each rebuild


func _line_spans(li: int) -> Array:
	var ln: Dictionary = lines[li]
	var a: Vector2 = ln["a"]
	var b: Vector2 = ln["b"]
	var length := a.distance_to(b)
	var dir := (b - a) / maxf(length, 0.001)
	var covered: Array = []
	# Room edges on this level, listed once per rebuild (big scenes have many).
	var key := "%.2f" % float(ln["y"])
	if not _span_edges.has(key):
		var list: Array = []
		for sh in shapes_at(ln["y"]):
			var rings: Array = [sh["outer"]]
			rings.append_array(sh["holes"])
			for ring in rings:
				for i in ring.size():
					var e0: Vector2 = ring[i]
					var e1: Vector2 = ring[(i + 1) % ring.size()]
					list.append([e0, e1, Rect2(e0, Vector2.ZERO).expand(e1).grow(0.05)])
		_span_edges[key] = list
	var edges: Array = (_span_edges[key] as Array).duplicate()
	for lj in li:
		if absf(float(lines[lj]["y"]) - float(ln["y"])) < 0.01:
			var e0: Vector2 = lines[lj]["a"]
			var e1: Vector2 = lines[lj]["b"]
			edges.append([e0, e1, Rect2(e0, Vector2.ZERO).expand(e1).grow(0.05)])
	var box := Rect2(a, Vector2.ZERO).expand(b)
	for e in edges:
		if not (e[2] as Rect2).intersects(box, true):
			continue
		var p: Vector2 = e[0]
		var q: Vector2 = e[1]
		if absf((p - a).cross(dir)) > 0.03 or absf((q - a).cross(dir)) > 0.03:
			continue
		var t0 := clampf(minf((p - a).dot(dir), (q - a).dot(dir)), 0.0, length)
		var t1 := clampf(maxf((p - a).dot(dir), (q - a).dot(dir)), 0.0, length)
		if t1 - t0 > 0.02:
			covered.append([t0, t1])
	if covered.is_empty():
		return [[0.0, length]]
	covered.sort_custom(func(x, y): return x[0] < y[0])
	var keep: Array = []
	var at := 0.0
	for c in covered:
		if c[0] > at + 0.05:
			keep.append([at, c[0]])
		at = maxf(at, c[1])
	if at < length - 0.05:
		keep.append([at, length])
	return keep


# A shape grown outwards by e (its holes shrunk): bumpy walls bulge away
# from the floor, so the floor under them and the roof over them reach out.
func _grown(s: Dictionary, e: float) -> Dictionary:
	var outer: PackedVector2Array = s["outer"]
	var best := PackedVector2Array()
	for piece in Geometry2D.offset_polygon(outer, e, Geometry2D.JOIN_ROUND):
		if not Geometry2D.is_polygon_clockwise(piece) and Rooms.area(piece) > Rooms.area(best):
			best = piece
	if best.size() < 3:
		best = outer
	var holes: Array = []
	for h in s["holes"]:
		var hc: PackedVector2Array = Rooms._ccw(h)
		for piece in Geometry2D.offset_polygon(hc, -e, Geometry2D.JOIN_ROUND):
			if not Geometry2D.is_polygon_clockwise(piece) and Rooms.area(piece) > 0.01:
				holes.append(piece)
	return {"outer": best, "holes": holes}


func _floor_look(s: Dictionary) -> int:
	var room: Dictionary = rooms[s["room"]]
	return hash([room["f"], room["b"], bump_seed(room), Bumpy.step_for(s["size"]) if float(room["b"][0]) > 0.0 else 0.0])


# What lies on a merged shape's floor, the lowest first: rooms drawn later over earlier
# ones show their own texture there, and so does ground laid on it (grounds with u = false).
# {layers: [{area, key}], specs: key -> look, mixed: more than the room's own}
func _floor_layers(s: Dictionary, bb: Rect2) -> Dictionary:
	var y: float = s["y"]
	var out := {"layers": [], "specs": {}, "mixed": false}
	var boxes: Array = built.boxes("rooms")
	for i in rooms.size():
		var r: Dictionary = rooms[i]
		if r["cut"] or absf(float(r["y"]) - y) > 0.01 or not (boxes[i] as Rect2).intersects(bb):
			continue
		var k := "=" + Textures.spec_key(r["f"])
		out["specs"][k] = r["f"]
		out["layers"].append({"area": [Regions.piece(r["pts"])], "key": k})
	out["mixed"] = out["specs"].size() > 1
	for g in grounds:
		if g["u"] or absf(float(g["y"]) - y) > 0.01 or not Ground.box_of(g).intersects(bb):
			continue
		var k := "=" + Textures.spec_key(g["f"])
		out["specs"][k] = g["f"]
		out["mixed"] = true
		out["layers"].append({"area": [g], "key": k})
	return out


func _floor_layers_key(frame: Rect2, s: Dictionary) -> int:
	var on := _floor_layers(s, frame)
	return hash(on["layers"].map(func(l): return [l["key"], l["area"][0]["outer"], l["area"][0]["holes"]])) if on["mixed"] else 0


# Texture -> area; "" = the room's own.
static func _floor_shares(area: Array, on: Dictionary, own: String) -> Dictionary:
	var shares := TerrainSheet.shares(area, on["layers"])
	if shares.has(own):
		shares[""] = shares.get("", []) + shares[own]
		shares.erase(own)
	return shares


# One merged shape's floor, or for a rough one what _rough_floors needs. near: only what
# is there changed.
func _build_shape_floor(s: Dictionary, near = null, sliced := false) -> void:
	var room: Dictionary = rooms[s["room"]]
	var y: float = s["y"]
	var amp := float(room["b"][0])
	var own := "=" + Textures.spec_key(room["f"])
	s["floor_look"] = _floor_look(s)
	for n in s.get("floor_nodes", []):
		_drop_node(n)
	s["floor_nodes"] = []
	_cur_root = _level_root(y)
	var gen := _build_gen
	var big := _is_big(s, room["b"])
	var on := _floor_layers(s, _shape_box(s))
	if on["mixed"]:
		on["specs"][own] = room["f"]
		var whole := [{"outer": s["outer"], "holes": s["holes"]}]
		var bumps := [Bumpy.noise(Bumpy.seed_of(seed_point(room)) + 101, float(room["b"][1])), amp * 0.3] if amp > 0.0 else []
		var shares := TerrainSheet.shares.bind(whole, on["layers"], own)
		if sliced and big and not soft.is_empty():
			var got = await _warm.off(shares)
			if gen != _build_gen:
				return
			shares = func(): return got
		_soft_floor(s, shares, on["specs"], y, bumps, EVERYWHERE if sliced else near)
	elif s.has("soft"):
		soft_fx.drop_floor(s["soft"])
		s.erase("soft")
	if amp > 0.0:
		return
	var make := _floor_meshes.bind(s, on, own)
	var meshes = await _warm.off(make) if sliced and big else make.call()
	if gen != _build_gen:
		return
	for k in meshes:
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[k]
		mi.material_override = _own_mat(room["f"], floor_mat) if k == "" else ground_material(on["specs"][k])
		mi.position.y = y
		_cur_root.add_child(mi)
		s["floor_nodes"].append(mi)


# Texture -> its part of a level floor.
func _floor_meshes(s: Dictionary, on: Dictionary, own: String) -> Dictionary:
	var parts := {}
	if on["mixed"]:
		var shares := TerrainSheet.with_seams(_floor_shares([s], on, own))
		for k in shares:
			parts[k] = Regions.triangles(shares[k])
	else:
		parts[""] = Rooms.triangulate(s)
	var out := {}
	for k in parts:
		if not parts[k].is_empty():
			out[k] = _flat_mesh(parts[k], FLOOR_THICK / 2.0, true, float(s["y"]) > 0.01)  # (an upper floor is a ceiling seen from below)
	return out


func _own_mat(spec: Dictionary, plain: Material) -> Material:
	return material_for(spec) if not spec.is_empty() else plain


# The floors of rough rooms, where they changed.
func _rough_floors(warm = null) -> void:
	var by := {}
	for y in built.tile_levels("floor"):
		by[y] = []
	for s in shapes:
		var amp := float(rooms[s["room"]]["b"][0])
		if amp > 0.0:
			by.get_or_add(float(s["y"]), []).append([s, s["floor_look"], amp + WALL_THICK, _floor_tile.bind(s), _floor_tile_node.bind(s), _floor_layers_key.bind(s)])
	for y in by:
		await built.tiles("floor", y, by[y], warm)


# A tile of a rough floor. piece: the floor there and a little around it; frame: the tile.
# Returns [[surface, look or null (= the room's own)], ...]; runs on other threads.
func _floor_tile(piece: Dictionary, frame: Rect2, s: Dictionary) -> Array:
	var room: Dictionary = rooms[s["room"]]
	var amp := float(room["b"][0])
	var inside := [Regions.piece(Rooms.rect(frame.position, frame.end))]
	var tile := Bumpy.Patch.new(Bumpy.seed_of(seed_point(room)), amp * 0.3, float(room["b"][1]), Bumpy.step_for(s["size"]))
	# A flat floor just below fills hairline cracks between bumps and
	# reaches out to the far side of the bumpy walls.
	tile.flat(Regions.triangles(Regions.common([_grown(piece, amp + WALL_THICK / 2.0)], inside)), FLOOR_THICK / 2.0 - 0.01, float(s["y"]) > 0.01)
	var area := Regions.common([piece], inside)
	var on := _floor_layers(s, frame)
	var shares := {"": area}
	if on["mixed"]:
		shares = _floor_shares(area, on, "=" + Textures.spec_key(room["f"]))
	tile.bumpy(Regions.triangles(shares.get("", [])), FLOOR_THICK / 2.0, false, false)
	var out := [[tile.surface(), null]]
	for k in shares:
		if k != "":
			tile.bumpy(Regions.triangles(shares[k]), FLOOR_THICK / 2.0, false, false)
			out.append([tile.surface(), on["specs"][k]])
	return out


func _floor_tile_node(surfaces: Array, s: Dictionary) -> Array:
	return _tile_node(surfaces, _own_mat(rooms[s["room"]]["f"], floor_mat), s["y"])


func _tile_node(surfaces: Array, own: Material, y: float) -> Array:
	var mesh := ArrayMesh.new()
	for x in surfaces:
		if not x[0].is_empty():
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, x[0])
			mesh.surface_set_material(mesh.get_surface_count() - 1, own if x[1] == null else ground_material(x[1]))
	if mesh.get_surface_count() == 0:
		return []
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position.y = y
	_level_root(y).add_child(mi)
	return [mi]


# The ceiling and roof over a merged shape (_rough_roofs makes those of rough ones).
func _build_roof(s: Dictionary, room: Dictionary, sliced := false) -> void:
	var rough := float(room["b"][0]) > 0.0
	var look := hash([room["r"], room["h"], room["b"], bump_seed(room), Bumpy.step_for(s["size"]) if rough else 0.0])
	if s.has("roof") and s["roof_look"] == look:
		return
	built.drop_roof(s)
	s["roof"] = []
	s["roof_look"] = look
	if not rough:
		var make := func(): return _flat_mesh(Rooms.triangulate(s), float(room["h"]), true, true)
		var gen := _build_gen
		var mesh = await _warm.off(make) if sliced and _is_big(s, room["b"]) else make.call()
		if gen != _build_gen:
			return
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = _own_mat(room["r"], wall_mat)
		mi.set_meta("roof", _build_y + float(room["h"]))
		mi.visible = sees_roof(mi.get_meta("roof"))
		mi.position.y = _build_y
		_cur_root.add_child(mi)
		s["roof"] = [mi]


# by: level -> [[shape, room, level], ...]
func _rough_roofs(by: Dictionary, warm = null) -> void:
	for y in built.tile_levels("roof"):
		by.get_or_add(y, [])
	for y in by:
		await built.tiles("roof", y, by[y].map(func(x): return [x[0], x[0]["roof_look"], float(x[1]["b"][0]) + WALL_THICK, _roof_tile.bind(x[0], x[1]), _roof_tile_node.bind(x[1], y), func(_frame): return 0]), warm)


func _roof_tile(piece: Dictionary, frame: Rect2, s: Dictionary, room: Dictionary) -> Array:
	var amp := float(room["b"][0])
	var top := float(room["h"])
	var inside := [Regions.piece(Rooms.rect(frame.position, frame.end))]
	var tile := Bumpy.Patch.new(Bumpy.seed_of(seed_point(room)), amp, float(room["b"][1]), Bumpy.step_for(s["size"]))
	tile.bumpy(Regions.triangles(Regions.common([piece], inside)), top, true, true)
	# Bumpy walls bulge outwards: the flat roof reaches over them.
	tile.flat(Regions.triangles(Regions.common([_grown(piece, amp + WALL_THICK)], inside)), top + 0.01, true)
	return [[tile.surface(), null]]


func _roof_tile_node(surfaces: Array, room: Dictionary, y: float) -> Array:
	var out := _tile_node(surfaces, _own_mat(room["r"], wall_mat), y)
	for n in out:
		n.set_meta("roof", y + float(room["h"]))
		n.visible = sees_roof(n.get_meta("roof"))
	return out


# The soft edges on a room's floor (soft_edges.gd). r: only what is there changed.
# parts gives texture key -> area.
func _soft_floor(s: Dictionary, parts: Callable, specs: Dictionary, y: float, bumps: Array, r) -> void:
	if s.has("soft"):
		s["soft"].work_out = parts
		soft_fx.specs.merge(specs, true)
	else:
		s["soft"] = soft_fx.add_floor(parts, specs, y, _cur_root, y + FLOOR_THICK / 2.0 + (0.01 if not bumps.is_empty() else 0.0), bumps)
		r = EVERYWHERE if r != null else null  # (it has no bands at all yet)
	soft_fx.lay(s["soft"], r)


# Ground areas on upper levels (the ground storey's are in its sheet): each where no
# room floor and no later ground of its kind covers it.
func _build_upper_grounds(r = null) -> void:
	_upper_list = grounds.filter(func(g): return absf(float(g["y"])) > 0.01)
	var on := {}     # level -> {texture key -> area}, for the soft edges
	var specs := {}
	for gi in grounds.size():
		var g: Dictionary = grounds[gi]
		var y: float = g["y"]
		if absf(y) < 0.01:
			continue
		var left: Array = [g]
		for sh in shapes_at(y):
			if _shape_box(sh).intersects(Ground.box_of(g)):
				left = Regions.less(left, [sh])
		for gj in range(gi + 1, grounds.size()):
			var o: Dictionary = grounds[gj]
			if o["u"] == g["u"] and absf(float(o["y"]) - y) <= 0.01 and Ground.box_of(o).intersects(Ground.box_of(g)):
				left = Regions.less(left, [o])
		var tris := Regions.triangles(left)
		if tris.is_empty():
			continue
		var key := SoftEdges.key_of(g["f"])
		specs[key] = g["f"]
		(on.get_or_add(snappedf(y, 0.01), {}).get_or_add(key, []) as Array).append_array(left)
		var mi := MeshInstance3D.new()
		mi.mesh = _flat_mesh(tris, 0.004 if g["u"] else 0.012, true, true)
		mi.material_override = material_for(g["f"]) if not g["f"].is_empty() else floor_mat
		mi.position.y = y
		_level_root(y).add_child(mi)
		_upper_grounds.append(mi)
	for y in on:
		var area: Dictionary = on[y]
		var parts := func(): return area
		var had: Array = soft_fx.floors.filter(func(f): return f.has_meta("upper") and f.y == y)
		if had.is_empty():
			soft_fx.add_floor(parts, specs, y, _level_root(y), y + 0.013).set_meta("upper", true)
		else:
			had[0].work_out = parts
			soft_fx.specs.merge(specs, true)
	for f in soft_fx.floors.duplicate():
		if f.has_meta("upper"):
			if not on.has(f.y):
				soft_fx.drop_floor(f)
			else:
				soft_fx.lay(f, r if r == null or not f.tiles.is_empty() else EVERYWHERE)


# The top ground area holding p on level y, or -1.
func ground_index_at(p: Vector2, y: float) -> int:
	for u in [false, true]:  # (those on rooms' floors lie over the ground outside)
		for i in range(grounds.size() - 1, -1, -1):
			var g: Dictionary = grounds[i]
			if g["u"] == u and absf(float(g["y"]) - y) < 0.01 and Ground.box_of(g).has_point(p) and Rooms.inside([g], p):
				return i
	return -1


# Lays a texture over areas ([{outer, holes}]) on level y, in place of what was there.
func lay_ground(area: Array, spec: Dictionary, y: float, keep_rooms := false) -> void:
	if not area.is_empty():
		ground_changed(ground.lay(area, spec, y, keep_rooms))


func erase_ground(area: Array, y: float, keep_rooms := false) -> void:
	if not area.is_empty():
		ground_changed(ground.erase(area, y, keep_rooms))


# Walls, doorways and old grid walls on a level, as [[a, b], ...]: what the Fill
# tool can't cross. Openings made with Wall style "Opening" let it through.
func barriers_at(y: float) -> Array:
	var out: Array = []
	for wp in wall_parts:
		if wp["t"] != "none" and absf(float(wp["y"]) - y) < 0.01 and float(wp.get("y0", 0.0)) < 0.01:
			out.append([wp["a"], wp["b"]])
	for dg in _door_gaps:
		if absf(float(dg[2]) - y) < 0.01:
			out.append([dg[0], dg[1]])
	if absf(y) < 0.01:
		for w in walls.values():
			var c := Vector2(w["x"], w["z"])
			var half := Vector2(0.5, 0) if w["axis"] == "x" else Vector2(0, 0.5)
			out.append([c - half, c + half])
	return out


# Floors on a level as shapes (rooms, ground areas).
func floor_shapes_at(y: float) -> Array:
	var out: Array = shapes_at(y).duplicate()
	for g in grounds:
		if absf(float(g["y"]) - y) < 0.01:
			out.append(g)
	return out


# The cells (0.25 squares) of the area around p closed in by walls:
# {cells, rows, box, g, open} (areas.gd flood). on_floor: only where there is floor already.
func fill_cells(p: Vector2, y: float, on_floor: bool) -> Dictionary:
	var g := 0.25
	var barriers := barriers_at(y)
	if _barred == null or _barred_of != hash(barriers):
		_barred = Areas.Walls.new(barriers, g)
		_barred_of = hash(barriers)
	var floors: Array = []
	var box := Rect2i()
	if on_floor and absf(y) > 0.01:  # (the ground storey is ground everywhere)
		floors = floor_shapes_at(y)
		for s in floors:
			var bb := Areas.bbox(s["outer"])
			var from := Vector2i((bb.position / g).floor()) - Vector2i.ONE
			var here := Rect2i(from, Vector2i((bb.end / g).ceil()) + Vector2i.ONE - from)
			box = here if not box.has_area() else box.merge(here)
	var res: Dictionary = Areas.flood(p, _barred, floors, box)
	res["g"] = g
	return res


var _barred: Areas.Walls = null  # what keeps fill_cells in, as long as no wall changes
var _barred_of := 0


# The texture showing on the floor at p (top laid-over area, else the room's).
func floor_spec_at(p: Vector2, y: float):
	for i in range(grounds.size() - 1, -1, -1):
		var gr: Dictionary = grounds[i]
		if not gr["u"] and absf(float(gr["y"]) - y) < 0.01 and Rooms.inside([gr], p):
			return gr["f"]
	for i in range(rooms.size() - 1, -1, -1):
		var r: Dictionary = rooms[i]
		if not r["cut"] and absf(float(r["y"]) - y) < 0.01 and Geometry2D.is_point_in_polygon(p, r["pts"]):
			return r["f"] if Rooms.inside(shapes_at(y), p) else null
	var gi := ground_index_at(p, y)
	return grounds[gi]["f"] if gi >= 0 else (base if absf(y) < 0.01 else null)


# Paints one face of a drawn wall part (FACES index), keeping the rest of what
# a wall piece there says (its type, other faces, light and sound).
func paint_part_face(part: int, face: int, spec: Dictionary, t0 := -1.0, t1 := -1.0) -> void:
	if part < 0 or part >= wall_parts.size():
		return
	var wp: Dictionary = wall_parts[part]
	var a: Vector2 = wp["a"]
	var b: Vector2 = wp["b"]
	if t0 >= 0.0:
		var dir := (b - a).normalized()
		var p0 := a + dir * t0
		var p1 := a + dir * t1
		a = p0
		b = p1
	var y: float = wp["y"]
	var i := piece_for([a, b, y])
	if i < 0:
		if pieces.size() >= MAX_PIECES:
			return
		var base: int = wp["piece"]
		var np := {"a": a, "b": b, "t": wp["t"], "f": [{}, {}, {}, {}, {}, {}], "y": y}
		if base >= 0 and base < pieces.size():
			np["f"] = (pieces[base]["f"] as Array).duplicate()
			for k in ["lb", "sb", "vb"]:
				if pieces[base].has(k):
					np[k] = pieces[base][k]
		elif wp.get("lintel", false):
			return  # a door top: paint its wall instead
		pieces.append(np)
		i = pieces.size() - 1
	for f in 6:
		if face < 0 or f == face:
			pieces[i]["f"][f] = spec
	if paint_soft >= 0.0:
		soft_fx.piece_painted(i, face, paint_soft)
	_drop_plain_pieces()
	request_rebuild()


# Paints the face of every wall around an area of cells (fill_cells) that
# faces into it. base: kit walls get it on their base, where that faces in; other walls stay.
func paint_walls_around(cells: Dictionary, g: float, y: float, spec: Dictionary, base := false) -> int:
	var jobs := walls_around(cells, g, y).filter(func(j): return may_paint(soft_fx.look(j[0], j[1], 2 if base else -1)))
	for j in jobs:
		var wp: Dictionary = wall_parts[j[0]]
		if wp.has("run"):
			if not base or j[1] == 1:
				paint_kit_stretch(j[0], [wp["a"], wp["b"]], [2 if base else j[1]], spec if not spec.is_empty() else KIT_OWN)
			continue
		if base:
			continue
		paint_part_face(j[0], j[1], spec)
	return jobs.size()


# Those faces: [[wall part, face], ...].
func walls_around(cells: Dictionary, g: float, y: float) -> Array:
	var jobs: Array = []
	var box := Rect2()
	for c: Vector2i in cells:
		box = Rect2(c, Vector2.ONE) if not box.has_area() else box.merge(Rect2(c, Vector2.ONE))
	box = Rect2(box.position * g, box.size * g).grow(0.3)
	for i in wall_parts.size():
		var wp: Dictionary = wall_parts[i]
		if not Rect2(wp["a"], Vector2.ZERO).expand(wp["b"]).intersects(box, true):
			continue
		if absf(float(wp["y"]) - y) > 0.01 or wp["t"] == "none" or (wp.get("lintel", false) and not wp.has("run")):
			continue
		var a: Vector2 = wp["a"]
		var b: Vector2 = wp["b"]
		var length := a.distance_to(b)
		var dir := (b - a) / maxf(length, 0.001)
		var side := Vector2(-dir.y, dir.x)
		for sgn in [1.0, -1.0]:
			var hits := false
			var t := 0.12
			while t < length and not hits:
				var q: Vector2 = a + dir * t + side * sgn * 0.2
				hits = cells.has(Vector2i(floori(q.x / g), floori(q.y / g)))
				t += 0.25
			if hits:
				var face := 0 if (side * sgn).dot(wp["front"]) > 0.0 else 1
				jobs.append([i, face])
	return jobs


# Every floor (rooms, ground areas, the world's ground) or every wall gets one look.
func paint_all_floors(spec: Dictionary) -> void:
	for r in rooms:
		if may_paint(r["f"]):
			r["f"] = spec
	if may_paint(base):
		if not paint_ok.is_valid():
			grounds = grounds.filter(func(g): return absf(float(g["y"])) > 0.01)
		set_base(spec)
	grounds = grounds.map(func(g): return ground._like(g, g, spec) if may_paint(g["f"]) else g)
	request_rebuild()


# Does the GM's mask let this look be changed?
func may_paint(spec) -> bool:
	return not paint_ok.is_valid() or paint_ok.call(spec)


# The same with a mask: every look a wall or a section of it says for itself is changed or stays.
func _paint_walls_masked(spec: Dictionary, base: bool) -> void:
	for w in rooms + lines:
		for k in ["kb" if base else "kf"] if Models.is_kit(str(w.get("st", ""))) else ([] if base else ["w"]):
			if may_paint(w.get(k, {})):
				w[k] = spec
	for pc in pieces:
		if pc.has("k"):
			for i in [2] if base else [0, 1]:
				if not pc["k"][i].is_empty() and may_paint({} if pc["k"][i] == KIT_OWN else pc["k"][i]):
					pc["k"][i] = spec if not spec.is_empty() else KIT_OWN
		if not base:
			pc["f"] = pc["f"].map(func(f): return spec if not f.is_empty() and may_paint(f) else f)
	for k in walls.keys() if not base else []:
		if may_paint(walls[k]["spec"]):
			paint_wall(walls[k]["x"], walls[k]["z"], walls[k]["axis"], spec)
	_drop_plain_pieces()
	request_rebuild()


func paint_all_walls(spec: Dictionary, base := false) -> void:
	if paint_ok.is_valid():
		_paint_walls_masked(spec, base)
		return
	for list in [rooms, lines]:
		for w in list:
			if Models.is_kit(str(w.get("st", ""))):
				w["kb" if base else "kf"] = spec
	for pc in pieces:
		if pc.has("k"):
			for i in [2] if base else [0, 1]:
				pc["k"][i] = {}
			if pc["k"].all(func(s): return s.is_empty()):
				pc.erase("k")
	if base:  # only kit walls have one
		_drop_plain_pieces()
		request_rebuild()
		return
	for r in rooms:
		r["w"] = spec
	for l in lines:
		l["w"] = spec
	for pc in pieces:
		pc["f"] = [{}, {}, {}, {}, {}, {}]
	_drop_plain_pieces()
	for k in walls.keys():
		paint_wall(walls[k]["x"], walls[k]["z"], walls[k]["axis"], spec)
	request_rebuild()


# The area around p closed in by walls (doorways count as closed), as shapes.
# on_floor: only where there is floor already (painting). Returns
# {shapes: [{outer, holes}], open: true if it isn't closed in}.
func fill_area(p: Vector2, y: float, on_floor: bool) -> Dictionary:
	var res := fill_cells(p, y, on_floor)
	if res["open"] or res["cells"].is_empty():
		return {"shapes": [], "open": res["open"]}
	return {"shapes": Areas.trace(res["cells"], res["g"]), "open": false}


# Door- and arch-tops count as wall when clicked (Paint, Wall style).
func _lintel_part(db: Dictionary, y0: float) -> void:
	var a: Vector2 = db["a"]
	var b: Vector2 = db["b"]
	wall_parts.append({"a": a, "b": b, "y": db["y"], "h": db["h"], "owner": db["owner"],
			"edge": db.get("edge", [a, b, db["y"]]), "piece": -1, "t": "wall", "front": db["front"],
			"y0": y0, "amp": 0.0, "lintel": true})


# A wall's top over an arched doorway: from `spring` up to the wall top, with
# a half-round (rx wide, ry tall) cut out underneath.
func _arch_part(a: Vector2, dir: Vector2, width: float, spring: float, h: float, rx: float, ry: float, m: Material) -> void:
	var side := Vector2(-dir.y, dir.x)
	var half := WALL_THICK / 2.0
	var steps := 12
	var prof := PackedVector2Array()  # (t along the door, height)
	for k in steps + 1:
		var th := PI - PI * k / steps
		prof.append(Vector2(width / 2.0 + rx * cos(th), spring + ry * sin(th)))
	prof.append(Vector2(width, h))
	prof.append(Vector2(0.0, h))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w3 := func(q: Vector2, off: float) -> Vector3:
		var g: Vector2 = a + dir * q.x + side * off
		return Vector3(g.x, _build_y + q.y, g.y)
	var idx := Geometry2D.triangulate_polygon(prof)
	for sgn: float in [1.0, -1.0]:
		var n := Vector3(side.x, 0, side.y) * sgn
		for i in range(0, idx.size() - 2, 3):
			_st_tri(st, w3.call(prof[idx[i]], half * sgn), w3.call(prof[idx[i + 1]], half * sgn), w3.call(prof[idx[i + 2]], half * sgn), n)
	# The underside of the arch and the top.
	for k in steps:
		var p0: Vector2 = prof[k]
		var p1: Vector2 = prof[k + 1]
		var mid := (p0 + p1) / 2.0
		var c := Vector2(width / 2.0, spring)
		var inward := (c - mid).normalized()
		var n := Vector3(dir.x * inward.x, inward.y, dir.y * inward.x)
		_st_quad(st, w3.call(p0, half), w3.call(p1, half), w3.call(p1, -half), w3.call(p0, -half), n)
	_st_quad(st, w3.call(Vector2(0, h), half), w3.call(Vector2(width, h), half), w3.call(Vector2(width, h), -half),
			w3.call(Vector2(0, h), -half), Vector3.UP)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = m
	_put(mi)


# One triangle facing n (Godot draws clockwise faces: the order is fixed here).
static func _st_tri(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, n: Vector3) -> void:
	if (p1 - p0).cross(p2 - p0).dot(n) > 0.0:
		var t := p1
		p1 = p2
		p2 = t
	st.set_normal(n)
	for v in [p0, p1, p2]:
		st.set_uv(Vector2(v.x + v.z, v.y))
		st.add_vertex(v)


static func _st_quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3) -> void:
	_st_tri(st, p0, p1, p2, n)
	_st_tri(st, p0, p2, p3, n)


# A box (centre, half sizes along dir / up / side) into a SurfaceTool.
static func _st_box(st: SurfaceTool, c: Vector3, hx: float, hy: float, hz: float, dir: Vector2) -> void:
	var ux := Vector3(dir.x, 0, dir.y) * hx
	var uy := Vector3(0, hy, 0)
	var uz := Vector3(-dir.y, 0, dir.x) * hz
	var faces := [[ux, uy, uz], [-ux, uy, uz], [uy, ux, uz], [-uy, ux, uz], [uz, ux, uy], [-uz, ux, uy]]
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var o: Vector3 = c + n
		_st_quad(st, o - u - v, o + u - v, o + u + v, o - u + v, n.normalized())


var _wood_spec := {"t": "wood", "s": 0.5, "r": 1, "c": "6e4a2c"}


# Extra shapes on a plain wall, by its style.
func _decorate(a: Vector2, dir: Vector2, length: float, height: float, style: String, plus_front: bool) -> void:
	if style == "plain" or style == "arch" or length < 0.3:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := Vector2(-dir.y, dir.x) * (1.0 if plus_front else -1.0)  # towards the front (floor side)
	var at := func(t: float, y: float, out: float) -> Vector3:
		var g: Vector2 = a + dir * t + side * out
		return Vector3(g.x, _build_y + y, g.y)
	var mat: Material = wall_mat
	match style:
		"framed":
			# Timber posts and beams standing a little proud of both faces.
			mat = material_for(_wood_spec, false)
			var n := maxi(1, roundi(length / 1.6))
			var hz := WALL_THICK / 2.0 + 0.03
			for k in n + 1:
				var t := clampf(length * k / n, 0.07, length - 0.07)
				_st_box(st, at.call(t, height / 2.0, 0.0), 0.07, height / 2.0, hz, dir)
			for yb in [0.08, height - 0.08] + ([1.2] if height > 2.2 else []):
				_st_box(st, at.call(length / 2.0, yb, 0.0), length / 2.0, 0.08, hz - 0.005, dir)
		"battlement":
			# Merlons along the top.
			var n := maxi(1, floori(length / 1.0))
			var step := length / n
			for k in n:
				_st_box(st, at.call(step * (k + 0.5), height + 0.2, 0.0), minf(0.25, step / 2.0 - 0.02), 0.2, WALL_THICK / 2.0 + 0.02, dir)
		"pillars":
			# Pilasters on the front every few metres, and a plinth along the foot.
			var n := maxi(1, roundi(length / 3.0))
			for k in n + 1:
				var t := clampf(length * k / n, 0.15, length - 0.15)
				_st_box(st, at.call(t, height / 2.0, WALL_THICK / 2.0 + 0.05), 0.15, height / 2.0, 0.05, dir)
			_st_box(st, at.call(length / 2.0, 0.12, 0.0), length / 2.0, 0.12, WALL_THICK / 2.0 + 0.03, dir)
		_:
			return
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	_put(mi)
