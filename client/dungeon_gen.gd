extends RefCounted
# Dungeon generator: builds scene data (the same format the builder saves) from
# a few settings. Pure data in, data out; the DM panel (dm_generator.gd) calls
# generate() and loads the result. Same settings + seed = same dungeon.
#
# Layout per level: rectangles (rooms and hallways) grown out from a start
# room. Touching rectangles merge into one floor (rooms.gd), so where two of
# them meet the generator stands a line wall on the shared edge: with a door or
# doorway when they are linked, solid when they only happen to touch. Hallway
# length 0 = rooms placed straight against each other (a sprawl, no hallways).
# Levels stack upwards: the lower level's first room is a stair hall twice as
# tall: its walls reach the floor above, where the same room continues with a
# well around the stairs, its own walls and a roof. With more levels the flights
# run along one side of it and the other in turn.
#
# Kinds (key "kind"):
#   rooms - rooms and hallways (above).
#   cave  - organic chambers (noise-shaped blobs) joined by winding tunnels;
#           hallway length 0 = chambers melting into each other.
#   town  - houses of varying size spread over grass, joined by paths
#           (hallway length = space between houses, hallway width = paths).
#   building - one house of 1 or 2 rooms (rooms setting) for the DM to place
#           by hand into the scene being built (no ground, centred on 0,0).
#   land  - open country: hills, water, forests, rocks and paths (land_gen.gd).

const Rooms := preload("res://rooms.gd")
const Areas := preload("res://areas.gd")
const AR := preload("res://asset_roles.gd")
const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const Bumpy := preload("res://bumpy.gd")
const Terrain := preload("res://terrain.gd")
const GroundMix := preload("res://ground_mix.gd")
const Regions := preload("res://regions.gd")
const Houses := preload("res://house_gen.gd")
const LandGen := preload("res://land_gen.gd")

const PARAMS := {
	# key: [default, min, max, step]
	"rooms": [10, 1, 60, 1],
	"size": [6.0, 3.0, 20.0, 0.5],
	"vary": [0.3, 0.0, 1.0, 0.05],
	"height": [3.0, 1.5, 8.0, 0.05],
	"hall_len": [4.0, 0.0, 20.0, 0.5],
	"hall_w": [2.0, 1.0, 5.0, 0.5],
	"levels": [1, 1, 4, 1],
	"clutter": [0.4, 0.0, 1.0, 0.05],
	"round": [0.0, 0.0, 1.0, 0.05],
	"rough": [0.0, 0.0, 1.0, 0.05],
	"doors": [0.5, 0.0, 1.0, 0.05],
	"hills": [0.1, 0.0, 3.0, 0.05],       # town: metres from the lowest ground to the highest
	"hill_size": [20.0, 4.0, 200.0, 1.0], # town: metres across one hill
	"climb": [6.0, 0.0, 36.0, 0.5],       # carved caves: from the lowest floor to the highest (no levels there)
	"h_vary": [0.5, 0.0, 1.0, 0.05],      # carved caves: how much higher or lower than height chambers are (tunnels: than usual for their width)
	"w_vary": [0.3, 0.0, 1.0, 0.05],      # carved caves: how much wider or narrower than hall_w tunnels are
	"loops": [0.4, 0.0, 1.0, 0.05],       # carved caves: extra tunnels, as a share of the chambers
	"soft": [0.0, 0.0, 6.0, 0.25],        # town: metres in which paths fade into the grass (0 = sharp edges)
}
# Settings with no upper limit (the DM types any number; PARAMS max is only
# where the arrows stop). Shares stay 0-1.
const OPEN_MAX := ["rooms", "size", "height", "hall_len", "hall_w", "levels", "hills", "hill_size", "soft", "climb"]
# Kept in squares (as old settings have them) but shown and typed in metres: any length will do.
const IN_METRES := ["size", "height", "hall_len", "hall_w", "climb"]
const KINDS := ["rooms", "cave", "town", "building", "land"]
const STYLES := ["plain", "arch", "framed", "battlement", "pillars"]
# Settings that hold one thing (its id) or a group of them: [[id, how often], ...], and
# their defaults. Each house draws its own from a group. "" for face and base (the
# textures of kit walls) = the kit's own look, "theme" as a style = the theme's walls.
const GROUPS := {"floor": "stone", "wall": "stone", "face": "", "base": "", "style": "plain", "ground": "grass", "path": "dirt",
		"steep": "rock", "shore": "mud", "woods": "leaves"}
const CAN_BE_NONE := ["face", "base", "steep", "shore", "woods"]  # "" = the kit's own look; for the last three (land) the ground goes on
# What houses look like: "simple" = one storey with a flat roof, "village" = house_gen.gd. Settings
# that don't say are older ones: they go on making what they made.
const HOUSES := ["simple", "village"]
# What caves are made of: "built" = rooms with bumpy walls and level floors, "carved" = dug out of rock, sloping (carved_gen.gd).
const CAVES := ["built", "carved"]
# How several textures of one of them lie on the ground: [way, metres across a patch]. "even" = small
# patches all over, "clumped" = large ones; "rooms" (floors only) = one texture for each room.
const MIXES := {"floor": ["rooms", 3.0], "ground": ["clumped", 12.0], "path": ["clumped", 12.0],
		"steep": ["clumped", 6.0], "shore": ["clumped", 6.0], "woods": ["clumped", 6.0]}
const PATCH := {"rooms": 3.0, "even": 3.0, "clumped": 12.0}  # metres to start with
const PATCH_MIN := 0.5

# Themes (what goes inside, outside, by houses, on the square; textures and
# numbers) are data in asset_roles.gd, built-in plus the DM's own.

const PRESETS := {
	"Crypt": {"rooms": 10, "size": 5.0, "vary": 0.3, "height": 2.5, "hall_len": 5.0, "hall_w": 1.5, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.6, "roofs": true,
		"floor": "flagstones", "wall": "stone", "theme": "crypt", "style": "arch"},
	"Castle keep": {"rooms": 12, "size": 8.0, "vary": 0.4, "height": 4.0, "hall_len": 3.0, "hall_w": 2.5, "levels": 2,
		"clutter": 0.6, "round": 0.1, "rough": 0.0, "doors": 0.8, "roofs": true,
		"floor": "tiles", "wall": "bricks", "theme": "castle", "style": "arch"},
	"Cave": {"kind": "cave", "rooms": 14, "size": 8.0, "vary": 0.6, "height": 3.5, "hall_len": 5.0, "hall_w": 2.5, "levels": 1,
		"clutter": 0.4, "round": 1.0, "rough": 0.6, "doors": 0.0, "roofs": true,
		"floor": "dirt", "wall": "rock", "theme": "cave"},
	"Cavern (no tunnels)": {"kind": "cave", "rooms": 12, "size": 9.0, "vary": 0.7, "height": 4.0, "hall_len": 0.0, "hall_w": 2.5, "levels": 1,
		"clutter": 0.4, "round": 1.0, "rough": 0.7, "doors": 0.0, "roofs": true,
		"floor": "mud", "wall": "rock", "theme": "cave"},
	"Carved cave": {"kind": "cave", "caves": "carved", "rooms": 12, "size": 9.0, "vary": 0.6, "height": 4.5, "hall_len": 5.0, "hall_w": 3.0, "levels": 1, "climb": 8.0, "loops": 0.4, "h_vary": 0.6, "w_vary": 0.5,
		"clutter": 0.4, "round": 1.0, "rough": 0.8, "doors": 0.0, "roofs": true,
		"floor": "dirt", "wall": "rock", "theme": "cave"},
	"Town": {"kind": "town", "rooms": 12, "size": 6.0, "vary": 0.4, "height": 2.1, "hall_len": 2.0, "hall_w": 2.0, "levels": 1,
		"clutter": 0.6, "round": 0.0, "rough": 0.0, "doors": 0.9, "roofs": true, "hills": 3.0, "hill_size": 45.0, "soft": 0.25,
		"floor": "planks", "wall": "plaster", "theme": "village", "style": "theme", "ground": "grass", "path": "cobble", "houses": "village"},
	"Forest": {"kind": "land", "land": 90.0, "hills": 5.0, "hill_size": 60.0, "valleys": 0.35, "forest": 0.6, "wood_size": 40.0, "trees": 3.5, "rocks": 0.3,
		"lakes": 0, "rivers": 1, "river_w": 4.0, "deep": 0.5, "trails": 1, "clearings": 1, "clear_size": 14.0, "hall_w": 1.5, "clutter": 0.6, "soft": 1.0,
		"theme": "wilds", "ground": [["grass", 3.0], ["moss", 1.0]], "path": "dirt"},
	"Lake and hills": {"kind": "land", "land": 120.0, "hills": 12.0, "hill_size": 70.0, "valleys": 0.4, "forest": 0.35, "wood_size": 25.0, "trees": 4.0, "rocks": 0.5,
		"lakes": 1, "lake_size": 40.0, "rivers": 1, "river_w": 5.0, "deep": 0.6, "trails": 2, "clearings": 1, "clear_size": 14.0, "hall_w": 1.5, "clutter": 0.5, "soft": 1.0,
		"theme": "wilds", "ground": [["grass", 3.0], ["moss", 1.0]], "path": "dirt"},
	"Dead marsh": {"kind": "land", "land": 90.0, "hills": 2.5, "hill_size": 35.0, "valleys": 0.55, "forest": 0.4, "wood_size": 20.0, "trees": 5.0, "rocks": 0.35,
		"lakes": 5, "lake_size": 14.0, "rivers": 0, "deep": 0.4, "trails": 2, "clearings": 1, "clear_size": 14.0, "hall_w": 1.5, "clutter": 0.5, "soft": 1.0,
		"theme": "blight", "ground": [["dirt", 2.0], ["moss", 1.0]], "path": "mud", "woods": "mud", "steep": "rock", "shore": "mud"},
	"One building": {"kind": "building", "rooms": 2, "size": 6.0, "vary": 0.4, "height": 2.1, "hall_len": 5.0, "hall_w": 2.0, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.9, "roofs": true,
		"floor": "planks", "wall": "plaster", "theme": "village", "style": "theme", "houses": "village"},
	"Sprawl (no hallways)": {"rooms": 16, "size": 6.0, "vary": 0.5, "height": 3.0, "hall_len": 0.0, "hall_w": 2.0, "levels": 1,
		"clutter": 0.5, "round": 0.0, "rough": 0.0, "doors": 0.5, "roofs": true,
		"floor": "planks", "wall": "plaster", "theme": "storage"},
}

const DIRS := [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]
const EPS := 0.01
const TERRAIN_CELL := 1.0       # town hills: squares between height samples
const PLAZA_FALLOFF := 2.0      # squares over which the flattened square blends into the hills
const STAIR_RISE := 0.25        # squares per step, for how far stairs at a door reach out
const STAIR_RUN := 0.3          # squares of tread per step
const STAIR_MIN_M := 0.45       # metres: a door higher than this above the ground gets steps
const WALL_FACE := 0.06         # squares from a door's line to its wall's outer face


# Fills in missing or bad settings with defaults and clamps the rest.
static func clean(o: Dictionary) -> Dictionary:
	var out := {}
	for k in PARAMS:
		var d: Array = PARAMS[k]
		var v = o.get(k, d[0])
		v = float(v) if (v is float or v is int) else float(d[0])
		v = snappedf(v, 0.001 if k in IN_METRES else float(d[3]))
		v = maxf(v, d[1]) if k in OPEN_MAX else clampf(v, d[1], d[2])
		out[k] = int(v) if d[0] is int else v
	if not o.has("climb") and out["levels"] > 1:  # (settings from when carved caves had levels)
		out["climb"] = snappedf((out["levels"] - 1) * (out["height"] + 0.5), 0.001)
	for k in Houses.PARAMS:
		var d: Array = Houses.PARAMS[k]
		var v = o.get(k, d[0])
		v = snappedf(float(v) if v is float or v is int else float(d[0]), d[3])
		out[k] = maxi(int(v), d[1]) if d[0] is int else (clampf(v, d[1], d[2]) if d[2] == 1.0 else maxf(v, d[1]))
	for k in LandGen.PARAMS:
		var d: Array = LandGen.PARAMS[k]
		var v = o.get(k, d[0])
		v = maxf(snappedf(float(v) if v is float or v is int else float(d[0]), 0.001), d[1])
		out[k] = int(v) if d[0] is int else (minf(v, 1.0) if d[2] == 1.0 else v)
	out["houses"] = str(o.get("houses", "")) if str(o.get("houses", "")) in HOUSES else "simple"
	out["caves"] = str(o.get("caves", "")) if str(o.get("caves", "")) in CAVES else "built"
	out["roofs"] = bool(o.get("roofs", true)) or (out["caves"] == "carved" and str(o.get("kind", "")) == "cave")
	for k in GROUPS:
		out[k] = group(k, o.get(k))
	for k in MIXES:
		out[k + "_mix"] = mix_of(k, o.get(k + "_mix"))
	# By id or by name; one the GM deleted gives way to another, or to no clutter at all.
	var themes := AR.theme_names()
	out["theme"] = AR.find_theme(str(o.get("theme", "castle")))
	if out["theme"] == "" and not themes.is_empty():
		out["theme"] = "castle" if themes.has("castle") else themes[0]
	out["kind"] = str(o.get("kind", "rooms")) if str(o.get("kind", "")) in KINDS else "rooms"
	out["seed"] = int(o.get("seed", 1)) if (o.get("seed") is int or o.get("seed") is float) else 1
	return out


# A setting of GROUPS, checked: one id, or [[id, how often], ...] when there are several.
static func group(key: String, v) -> Variant:
	var fits := func(id) -> bool:
		if key == "style":
			return id in STYLES or id == "theme" or Models.is_kit(id)
		return id != "" or key in CAN_BE_NONE
	if v == null:
		return GROUPS[key]
	if not v is Array:
		return str(v) if key != "style" or fits.call(str(v)) else GROUPS[key]
	var out: Array = []
	for e in v:
		var pair: Array = e if e is Array else [e]
		if pair.is_empty() or not pair[0] is String or not fits.call(pair[0]):
			continue
		var often := maxf(float(pair[1]), 0.0) if pair.size() > 1 and (pair[1] is float or pair[1] is int) else 1.0
		var had := out.filter(func(x): return x[0] == pair[0])
		if had.is_empty():
			out.append([pair[0], often])
		else:
			had[0][1] += often
	return out if out.size() > 1 else (GROUPS[key] if out.is_empty() else out[0][0])


# How a setting of MIXES is spread, checked.
static func mix_of(key: String, v) -> Array:
	var way: String = str(v[0]) if v is Array and not v.is_empty() else str(MIXES[key][0])
	if not PATCH.has(way) or (way == "rooms" and key != "floor"):
		way = MIXES[key][0]
	var size: float = float(v[1]) if v is Array and v.size() > 1 and (v[1] is float or v[1] is int) else PATCH[way]
	return [way, maxf(size, PATCH_MIN)]


# Does a setting of MIXES lie in patches?
static func _in_patches(o: Dictionary, key: String) -> bool:
	return o[key] is Array and o[key + "_mix"][0] != "rooms" and o[key].filter(func(e): return e[1] > 0.0).size() > 1


# The texture of a setting that comes up most: patches of the others lie on it.
static func _main(o: Dictionary, key: String) -> String:
	if not o[key] is Array:
		return o[key]
	var some: Array = o[key].filter(func(e): return e[0] != "" and e[1] > 0.0)  # ("" = nothing is laid, see _less_bare)
	var best: Array = some[0] if not some.is_empty() else o[key][0]
	for e in some if not some.is_empty() else o[key]:
		if e[1] > best[1]:
			best = e
	return best[0]


# How much each texture of a setting in patches comes up, the main one first and "as the ground" last.
static func _shares(o: Dictionary, key: String) -> Array:
	var first := _main(o, key)
	var list: Array = [[first, 1.0]]
	for e in o[key]:
		if e[0] == first:
			list[0] = e
		elif e[0] != "":
			list.append(e)
	return list + o[key].filter(func(e): return e[0] == "" and first != "")


static func _patches(o: Dictionary, key: String, area: Array, num: int, fade := false) -> Array:
	return GroundMix.areas(Regions.box(area), _shares(o, key).map(func(e): return e[1]), o[key + "_mix"][0], o[key + "_mix"][1], Models.SQUARE, hash([o["seed"], key + "_mix", num]), fade)


# The area without the patches in which a setting leaves the ground as it is.
static func _less_bare(o: Dictionary, key: String, area: Array, num: int) -> Array:
	if not _in_patches(o, key) or area.is_empty():
		return area
	var last: Array = _shares(o, key)[-1]
	return Regions.less(area, _patches(o, key, area, num)[-1]) if last[0] == "" and last[1] > 0.0 else area


static func _index(scene: Dictionary, id: String) -> int:
	for i in scene["textures"].size():
		if scene["textures"][i]["t"] == id:
			return i
	scene["textures"].append({"t": id, "s": 1.0, "r": 0, "c": "ffffff"})
	return scene["textures"].size() - 1


# Lays the other textures of a setting over the area, in patches. fade: around the box as well.
# whole: the area the patches are worked out for, if `area` is what _less_bare left of it.
static func _patch(scene: Dictionary, o: Dictionary, key: String, area: Array, y: float, u: int, num: int, fade := false, whole := []) -> void:
	if not _in_patches(o, key) or area.is_empty():
		return
	var list := _shares(o, key)
	var lies := _patches(o, key, area if whole.is_empty() else whole, num, fade)
	if not scene.has("grounds"):
		scene["grounds"] = []
	for i in lies.size():
		if list[i + 1][1] <= 0.0 or list[i + 1][0] == "":
			continue
		for s in lies[i] if fade else Regions.common(area, lies[i]):
			if Rooms.area(s["outer"]) < 0.01:
				continue
			var g := {"p": _arr(s["outer"]), "f": _index(scene, list[i + 1][0]), "y": y, "u": u}
			if not s["holes"].is_empty():
				g["h"] = s["holes"].map(func(h): return _arr(h))
			scene["grounds"].append(g)


# The same on the floors of the rooms from number `first` on that are on level y.
static func _patch_floor(scene: Dictionary, o: Dictionary, first: int, y: float) -> void:
	if not _in_patches(o, "floor"):
		return
	var area: Array = []
	for cut in [0, 1]:
		for r in scene["rooms"].slice(first):
			if r["cut"] == cut and absf(float(r["y"]) - y) < 0.01:
				var p := [Regions.piece(PackedVector2Array(r["p"].map(func(q): return Vector2(q[0], q[1]))))]
				area = Regions.add(area, p) if cut == 0 else Regions.less(area, p)
	_patch(scene, o, "floor", area, y, 0, first)


# What house (or room) number `num` gets of a setting of GROUPS. It has random numbers of
# its own, so the layout stays the same whatever is in the group.
static func _draw(o: Dictionary, key: String, num: int) -> String:
	if not o[key] is Array:
		return o[key]
	if not o[key].any(func(e): return e[1] > 0.0):
		return o[key][0][0]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([o["seed"], key, num])
	return AR.pick_wall(o[key], rng)


# The same for a texture: its number in the scene's palette, -1 = the kit's own look.
static func _texture(scene: Dictionary, o: Dictionary, key: String, num: int) -> int:
	if key in ["floor", "wall"] and not o[key] is Array:
		return 0 if key == "floor" else 1
	var id := _main(o, key) if key == "floor" and _in_patches(o, key) else _draw(o, key, num)
	return -1 if id == "" else _index(scene, id)


# The wall style of house number `num`. The theme is asked when it is one of the styles, also
# for houses that get another one: adding a style to what is picked leaves the layout as it is.
static func _style_of(o: Dictionary, th: Dictionary, num: int, rng: RandomNumberGenerator) -> String:
	var st := _draw(o, "style", num)
	if not (o["style"].any(func(e): return e[0] == "theme") if o["style"] is Array else st == "theme"):
		return st
	var own := AR.pick_wall(th["walls"], rng)
	if st == "theme":
		st = own
	return st if st != "" else "plain"


# Gives a room or line wall its style, and kit walls the textures of house number `num`.
static func _dress(wall: Dictionary, scene: Dictionary, o: Dictionary, st: String, num: int) -> void:
	if st != "plain":
		wall["st"] = st
	if not Models.is_kit(st):
		return
	for k in [["kf", "face"], ["kb", "base"]]:
		var i := _texture(scene, o, k[1], num)
		if i >= 0:
			wall[k[0]] = i


static var stopped := false     # the GM has stopped the map that is being made (dm_generator.gd): the long loops end early


# Returns {"scene": scene data, "rooms": rooms made, "wanted": rooms asked for}.
static func generate(opts: Dictionary) -> Dictionary:
	var out := _generate(clean(opts))
	var glow := AR.lights_to_data(out["scene"]["props"].map(func(p): return p[0]), AR.light_of)
	if not glow.is_empty():
		out["scene"]["propLights"] = glow  # objects the GM gave another light
	return out


static func _generate(o: Dictionary) -> Dictionary:
	# "theme": houses pick their own walls from the theme; anything else uses one for all.
	if not (o["kind"] in ["town", "building"]):
		var wr := RandomNumberGenerator.new()
		wr.seed = o["seed"]
		o["style"] = _style_of(o, AR.theme(o["theme"]), 0, wr)
	if o["kind"] == "cave":
		return load("res://carved_gen.gd").make(o) if o["caves"] == "carved" else _gen_cave(o)
	if o["kind"] == "town":
		return load("res://village_gen.gd").make(o) if o["houses"] == "village" else _gen_town(o)
	if o["kind"] == "building":
		return _gen_building(o)
	if o["kind"] == "land":
		return LandGen.make(o)
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var h: float = o["height"]
	var gap := snappedf(h + 0.5, 0.05)  # level to level
	var ramp_len := ceilf(gap * 1.6)
	var ramp_w := minf(o["hall_w"], 1.5)
	var scene := _empty_scene(o)
	var made := 0
	var start := Rect2()
	var blocked: Array = []       # areas the next level must leave empty (unused now; the well is cut)
	var well := Rect2()           # the stair well cut into the next level's first room
	var levels: int = o["levels"]
	for lv in levels:
		var y := snappedf(lv * gap, 0.05)
		var per: int = maxi(1, int(round(float(o["rooms"]) / levels)))
		var stairs_up := lv < levels - 1
		var first: Rect2
		if lv == 0:
			var w := _side(o, rng)
			var d := _side(o, rng)
			if stairs_up:
				w = maxf(w, ramp_len + 4.0)
				d = maxf(d, 4.0 if levels == 2 else 6.0)  # room for flights on both sides
			first = Rect2(-floorf(w / 2.0), -floorf(d / 2.0), w, d)
		else:
			first = start
		var lay := _layout(o, rng, first, per, blocked, stairs_up, well if lv > 0 else Rect2())
		made += lay["count"]
		blocked = []
		# The stair hall (first room below a level) is tall enough to reach the
		# floor above; the room above it is the hall's upper half.
		lay["tall_first"] = gap if stairs_up else 0.0
		lay["well"] = well if lv > 0 else Rect2()
		# Flights change sides from level to level, or each would stand on the last one's well.
		lay["stairs_low_side"] = lv % 2 == 1
		var had: int = scene["props"].size()
		_emit_level(scene, o, rng, lay, y, h)
		if lv == 0:
			scene["spawn"] = _spawn_spot(lay["rects"][0], stairs_up)
		# In the first room: where one starts or comes up, where the stairs up begin, and what isn't floor.
		var stops: Array = [Vector2(scene["spawn"][0], scene["spawn"][1])] if lv == 0 else [Vector2(well.end.x + 1.3, well.get_center().y)]
		var holes: Array = [well] if lv > 0 else []
		if stairs_up:
			# Stairs in this level's first room, along x, climbing to the next level.
			var r: Rect2 = lay["rects"][0]["r"]
			var zr := r.position.y + (1.5 if lv % 2 == 1 else r.size.y - 1.5)
			var a := Vector2(r.position.x + 1.0, zr)
			var b := Vector2(a.x + ramp_len, zr)
			scene["ramps"].append({"a": [a.x, a.y], "b": [b.x, b.y], "w": ramp_w, "y0": y, "y1": snappedf(y + gap, 0.05), "k": "stairs", "s": _texture(scene, o, "wall", 0)})
			# The next level starts with the same room (the hall's upper half);
			# a well over the stairs stays open, all but the landing at the top.
			start = r
			stops.append(a - Vector2(0.5, 0.0))
			holes.append(Rect2(a.x, zr - ramp_w / 2.0, ramp_len, ramp_w))
			well = Rect2(a.x - 0.5, zr - ramp_w / 2.0 - 0.25, (b.x - 0.7) - (a.x - 0.5), ramp_w + 0.5)
		_open_level(scene, lay, had, stops, holes)
	return {"scene": scene, "rooms": made, "wanted": int(o["rooms"])}


# A room side: the size give or take the variation.
static func _side(o: Dictionary, rng: RandomNumberGenerator) -> float:
	var s: float = o["size"]
	var v: float = s * float(o["vary"])
	return maxf(roundf(s + rng.randf_range(-v, v)), 2.0)


# Places rooms (and hallways) on one level. Entries: {r: Rect2, round, hall}.
# links: [i, j] pairs that should open into each other. well: the stair well in the
# first room; no way out of that room starts right beside it.
static func _layout(o: Dictionary, rng: RandomNumberGenerator, first: Rect2, want: int, blocked: Array,
		keep_first_square: bool, well: Rect2) -> Dictionary:
	var rects: Array = [{"r": first, "round": false, "hall": false}]
	var links: Array = []
	var count := 1
	var tries := 0
	var hall_len: float = o["hall_len"]
	var hw: float = o["hall_w"]
	while count < want and tries < want * 60:
		tries += 1
		# Grow from a random room (not a hallway).
		var pi := rng.randi_range(0, rects.size() - 1)
		if rects[pi]["hall"]:
			continue
		var parent: Rect2 = rects[pi]["r"]
		var round_room: bool = rng.randf() < float(o["round"])
		var w := _side(o, rng)
		var d := w if round_room else _side(o, rng)
		var dir: Vector2 = DIRS[rng.randi_range(0, 3)]
		var room: Rect2
		var hall = null
		if hall_len > 0.0:
			var length := maxf(1.0, roundf(hall_len * rng.randf_range(0.7, 1.3)))
			hall = _hall_from(parent, dir, length, hw, rng, rects[pi]["round"])
			if hall == null:
				continue
			room = _room_at_end(hall, dir, w, d, rng, round_room)
		else:
			room = _room_beside(parent, dir, w, d, rng, round_room or rects[pi]["round"])
			if room.size.x <= 0.0:
				continue
		# Nothing may overlap, except a hallway reaching into a round room it links.
		var ok := true
		var new_list: Array = [room] if hall == null else [hall, room]
		for nr in new_list:
			for b in blocked:
				if _overlap(nr, b) > EPS:
					ok = false
			for i in rects.size():
				var other: Rect2 = rects[i]["r"]
				var linked := (i == pi)
				if hall != null and nr == room:
					linked = false
				var ov := _overlap(nr, other)
				if ov > EPS and not (linked and (rects[i]["round"] or round_room)):
					ok = false
				elif ov <= EPS and not linked and _corner_touch(nr, other):
					ok = false
			if not ok:
				break
		if hall == null and ok and (round_room or rects[pi]["round"]) and not _open_between(rects[pi], {"r": room, "round": round_room}):
			ok = false
		if hall != null and ok and _overlap(hall, room) > EPS and not round_room:
			ok = false
		if ok and pi == 0 and well.has_area():
			var seg := _shared_edge(first, new_list[0])
			var way: Vector2 = first.intersection(new_list[0]).get_center() if seg.is_empty() else (seg[0] + seg[1]) / 2.0
			if well.grow(1.0).has_point(way):
				ok = false
		if not ok:
			continue
		if hall != null:
			rects.append({"r": hall, "round": false, "hall": true})
			links.append([pi, rects.size() - 1])
			rects.append({"r": room, "round": round_room, "hall": false})
			links.append([rects.size() - 2, rects.size() - 1])
		else:
			rects.append({"r": room, "round": round_room, "hall": false})
			links.append([pi, rects.size() - 1])
		count += 1
	return {"rects": rects, "links": links, "count": count, "keep_first": keep_first_square}


# Whether two rooms laid over each other (one is round) meet widely enough to walk through.
static func _open_between(a: Dictionary, b: Dictionary) -> bool:
	for part in Geometry2D.intersect_polygons(_outline(a), _outline(b)):
		var box := Rect2(part[0], Vector2.ZERO)
		for q in part:
			box = box.expand(q)
		if maxf(box.size.x, box.size.y) >= 1.2:
			return true
	return false


static func _outline(e: Dictionary) -> PackedVector2Array:
	var r: Rect2 = e["r"]
	if e["round"]:
		return Rooms.circle(r.get_center(), r.get_center() + Vector2(minf(r.size.x, r.size.y) / 2.0, 0))
	return Rooms.rect(r.position, r.end)


# A hallway leaving `parent` through its side facing `dir`.
static func _hall_from(parent: Rect2, dir: Vector2, length: float, hw: float, rng: RandomNumberGenerator, parent_round: bool) -> Variant:
	var horizontal := dir.y == 0.0
	var side_len := parent.size.y if horizontal else parent.size.x
	if side_len < hw + 1.0:
		return null
	var lo := (parent.position.y if horizontal else parent.position.x) + 0.5
	var hi := lo + side_len - 1.0 - hw
	var off := snappedf(rng.randf_range(lo, hi), 0.5)
	if parent_round:
		off = (parent.get_center().y if horizontal else parent.get_center().x) - hw / 2.0
	# Into a round room the hallway starts at its centre, so they surely meet.
	var depth := 0.0
	if parent_round:
		depth = (parent.size.x if horizontal else parent.size.y) / 2.0
	if dir.x > 0:
		return Rect2(parent.end.x - depth, off, length + depth, hw)
	if dir.x < 0:
		return Rect2(parent.position.x - length, off, length + depth, hw)
	if dir.y > 0:
		return Rect2(off, parent.end.y - depth, hw, length + depth)
	return Rect2(off, parent.position.y - length, hw, length + depth)


# A room at the far end of a hallway, the hallway meeting it within its side.
static func _room_at_end(hall: Rect2, dir: Vector2, w: float, d: float, rng: RandomNumberGenerator, round_room: bool) -> Rect2:
	var horizontal := dir.y == 0.0
	var hw := hall.size.y if horizontal else hall.size.x
	var along := d if horizontal else w   # the room's side that the hallway meets
	var start := (hall.position.y if horizontal else hall.position.x)
	var slack := maxf(0.0, along - hw - 1.0)
	var off := start - 0.5 - (slack / 2.0 if round_room else snappedf(rng.randf_range(0.0, slack), 0.5))
	if round_room:
		off = start + hw / 2.0 - along / 2.0
	# A round room overlaps the hallway's end by a little so they join.
	var into := minf(w, d) * 0.25 if round_room else 0.0
	if dir.x > 0:
		return Rect2(hall.end.x - into, off, w, d)
	if dir.x < 0:
		return Rect2(hall.position.x - w + into, off, w, d)
	if dir.y > 0:
		return Rect2(off, hall.end.y - into, w, d)
	return Rect2(off, hall.position.y - d + into, w, d)


# A room right against `parent` (hallway length 0), sharing at least 2 squares of side.
static func _room_beside(parent: Rect2, dir: Vector2, w: float, d: float, rng: RandomNumberGenerator, any_round: bool) -> Rect2:
	var horizontal := dir.y == 0.0
	var p_lo := parent.position.y if horizontal else parent.position.x
	var p_len := parent.size.y if horizontal else parent.size.x
	var along := d if horizontal else w
	var share := 2.0
	if p_len < share or along < share:
		return Rect2()
	var off := snappedf(rng.randf_range(p_lo - along + share, p_lo + p_len - share), 0.5)
	var into := minf(w, d) * 0.2 if any_round else 0.0  # round ones overlap a little to join
	if dir.x > 0:
		return Rect2(parent.end.x - into, off, w, d)
	if dir.x < 0:
		return Rect2(parent.position.x - w + into, off, w, d)
	if dir.y > 0:
		return Rect2(off, parent.end.y - into, w, d)
	return Rect2(off, parent.position.y - d + into, w, d)


static func _overlap(a: Rect2, b: Rect2) -> float:
	var r := a.intersection(b)
	return r.get_area() if r.size.x > 0.0 and r.size.y > 0.0 else 0.0


# Touching at a corner only (or along less than a square): that would make
# odd floors, so it is refused.
static func _corner_touch(a: Rect2, b: Rect2) -> bool:
	var seg := _shared_edge(a, b)
	if seg.is_empty():
		# Touching at all? (grown a hair they would overlap)
		return _overlap(a.grow(EPS), b.grow(EPS)) > 0.0
	return (seg[0] as Vector2).distance_to(seg[1]) < 1.0


# The stretch of edge two touching rectangles share, or null.
static func _shared_edge(a: Rect2, b: Rect2) -> Array:
	if absf(a.end.x - b.position.x) < EPS or absf(b.end.x - a.position.x) < EPS:
		var x := a.end.x if absf(a.end.x - b.position.x) < EPS else a.position.x
		var lo := maxf(a.position.y, b.position.y)
		var hi := minf(a.end.y, b.end.y)
		if hi - lo > EPS:
			return [Vector2(x, lo), Vector2(x, hi)]
	if absf(a.end.y - b.position.y) < EPS or absf(b.end.y - a.position.y) < EPS:
		var z := a.end.y if absf(a.end.y - b.position.y) < EPS else a.position.y
		var lo := maxf(a.position.x, b.position.x)
		var hi := minf(a.end.x, b.end.x)
		if hi - lo > EPS:
			return [Vector2(lo, z), Vector2(hi, z)]
	return []


# Writes one level's rooms, dividing walls, doors and clutter into the scene.
static func _emit_level(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, lay: Dictionary, y: float, h: float) -> void:
	var rects: Array = lay["rects"]
	var bump := [snappedf(float(o["rough"]), 0.05), 1.5]
	var group := 0
	var first: int = scene["rooms"].size()
	var wall := _texture(scene, o, "wall", 0)
	var floors: Array = []
	for i in rects.size():
		var e: Dictionary = rects[i]
		var r: Rect2 = e["r"]
		var pts := _outline(e)
		var p := []
		for q in pts:
			p.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
		# The stair hall has no roof of its own: its walls reach the floor above,
		# where the same room goes on (with the well) and has the roof.
		var tall: float = float(lay.get("tall_first", 0.0))
		var stair_hall := i == 0 and tall > 0.0
		var roof: bool = o["roofs"] and not stair_hall
		var f := _texture(scene, o, "floor", scene["rooms"].size())
		if e["hall"]:  # one that reaches into a round room goes on with that room's floor
			for j in i:
				if rects[j]["round"] and _overlap(r, rects[j]["r"]) > EPS:
					f = floors[j]
		floors.append(f)
		var room := {"p": p, "cut": 0, "roof": 1 if roof else 0, "f": f, "w": wall, "r": wall,
			"h": tall if stair_hall else h, "b": bump, "g": group, "y": y}
		_dress(room, scene, o, o["style"], 0)
		scene["rooms"].append(room)
	var well: Rect2 = lay.get("well", Rect2())
	if well.has_area():
		scene["rooms"].append({"p": [[well.position.x, well.position.y], [well.end.x, well.position.y], [well.end.x, well.end.y], [well.position.x, well.end.y]],
			"cut": 1, "roof": 0, "f": -1, "w": -1, "r": -1, "h": h, "b": [0, 1], "g": 0, "y": y})
	# Shared edges between rectangles: a wall, with a door or doorway if linked.
	var linked := {}
	for l in lay["links"]:
		linked[Vector2i(mini(l[0], l[1]), maxi(l[0], l[1]))] = true
	var sprawl: bool = float(o["hall_len"]) <= 0.0
	var door_spots: Array = []
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if rects[i]["round"] or rects[j]["round"]:
				continue
			var seg := _shared_edge(rects[i]["r"], rects[j]["r"])
			if seg.is_empty():
				continue
			var a: Vector2 = seg[0]
			var b: Vector2 = seg[1]
			var is_link := linked.has(Vector2i(i, j))
			var door := rng.randf() < float(o["doors"])
			# Walls on the stair hall reach the floor above, like the hall's own.
			var hall_wall: bool = i == 0 and float(lay.get("tall_first", 0.0)) > 0.0
			if is_link and not sprawl and not door and not hall_wall:
				continue  # an open hallway mouth
			if is_link and a.distance_to(b) < 1.5 and not hall_wall:
				continue  # too narrow for a door: leave it open
			var line := {"a": [a.x, a.y], "b": [b.x, b.y], "h": float(lay["tall_first"]) if hall_wall else h, "w": wall, "bump": [0, 1], "g": 0, "y": y}
			_dress(line, scene, o, o["style"], 0)
			scene["lines"].append(line)
			if is_link:
				var m := ((a + b) / 2.0).snapped(Vector2(0.01, 0.01))
				scene["doors"].append([m.x, m.y, 1 if door else 0, 0, "", y])
				door_spots.append(m)
	_patch_floor(scene, o, first, y)
	# Clutter in rooms (not hallways), kept off doorways and the stairs.
	var th := AR.theme(o["theme"])
	var fill: Array = th["inside"]
	var rsz := AR.span(th, "room_size")
	for i in rects.size():
		var e: Dictionary = rects[i]
		if e["hall"]:
			continue
		var r: Rect2 = e["r"]
		var n := mini(int(AR.num(th, "room_most")), int(round(r.get_area() * float(o["clutter"]) * AR.num(th, "room_density"))))
		for k in n:
			var spot := Vector2(rng.randf_range(r.position.x + 1.0, r.end.x - 1.0), rng.randf_range(r.position.y + 1.0, r.end.y - 1.0))
			if r.size.x < 2.5 or r.size.y < 2.5:
				break
			if e["round"] and spot.distance_to(r.get_center()) > minf(r.size.x, r.size.y) / 2.0 - 1.0:
				continue
			if i == 0 and lay["keep_first"] and (spot.y < r.position.y + 3.0 if lay["stairs_low_side"] else spot.y > r.end.y - 3.0):
				continue  # the stairs run along this side
			if well.has_area() and well.grow(0.8).has_point(spot):
				continue  # the stair well above them
			var near_door := false
			for dsp in door_spots:
				if (dsp as Vector2).distance_to(spot) < 1.5:
					near_door = true
			if near_door:
				continue
			var can := _for_ground(scene, fill, spot, y)
			if can.is_empty() and not fill.is_empty():
				continue
			var kind := AR.pick(can, rng)
			if kind == "":
				break
			var rot := snappedf(rng.randi_range(0, 3) * PI / 2.0, 0.01)
			var size := snappedf(rng.randf_range(rsz.x, rsz.y), 0.05)
			var prop := [kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), rot, size, -1, 0, -1]
			if y > 0.0:
				prop.append(y)
			scene["props"].append(prop)


# Where players start: the first room, clear of the stairs if it has them.
# ---------------- Clutter only on some grounds ----------------

# Those of a place's entries that may stand here; all of them if none of the lists asks for a ground.
static func _for_ground(scene: Dictionary, entries: Array, p: Vector2, y: float) -> Array:
	if not entries.any(func(e): return AR.has_grounds(str(e[0]))):
		return entries
	var look := _look_under(scene, p, y)
	return entries.filter(func(e): return AR.fits(str(e[0]), look))


# The texture on the floor or ground at a point of the scene as far as it is made.
static func _look_under(scene: Dictionary, p: Vector2, y: float) -> String:
	var f := -1
	var room: bool = scene["rooms"].any(func(r): return r["cut"] == 0 and absf(float(r["y"]) - y) < 0.01 and _covers(r["p"], p))
	for g in scene.get("grounds", []):
		if room and int(g.get("u", 0)) == 1:
			continue  # (hidden under the room's floor)
		if absf(float(g["y"]) - y) < 0.01 and _covers(g["p"], p) and not (g.get("h", []) as Array).any(func(h): return _covers(h, p)):
			f = g["f"]
	if f < 0:
		for r in scene["rooms"]:
			if r["cut"] == 0 and absf(float(r["y"]) - y) < 0.01 and _covers(r["p"], p):
				f = r["f"]
	if f < 0:
		f = int(scene.get("base", -1))
	return str(scene["textures"][f]["t"]) if f >= 0 else ""


static func _covers(ring: Array, p: Vector2) -> bool:
	return Geometry2D.is_point_in_polygon(p, PackedVector2Array(ring.map(func(q): return Vector2(q[0], q[1]))))


# ---------------- Ways through the clutter ----------------

const WAY_CELL := 0.25       # squares between the points looked at
const WAY_ROOM := 0.32       # from the middle of a way to what stands beside it: a player and a little

# Takes away what stands between the ways in and out of the rooms of one level.
# had: the first of its props. stops, holes: places to reach in the first room, and what isn't floor there.
static func _open_level(scene: Dictionary, lay: Dictionary, had: int, stops: Array, holes: Array) -> void:
	var rects: Array = lay["rects"]
	for i in rects.size():
		var points: Array = stops.duplicate() if i == 0 else []
		var r: Rect2 = rects[i]["r"]
		for l in lay["links"]:
			if i in l:
				var other: Rect2 = rects[l[1] if l[0] == i else l[0]]["r"]
				var seg := _shared_edge(r, other)
				points.append(r.intersection(other).get_center() if seg.is_empty() else (seg[0] + seg[1]) / 2.0)
		_open_ways(scene, had, _outline(rects[i]), [], points, holes if i == 0 else [])


# Takes away the props (from number `had` on) that stand in the way between `points`
# inside an outline: as few as can be, those the shortest ways would lead through.
# walls: [[a, b, doorway]] inside it. Draws no random numbers.
static func _open_ways(scene: Dictionary, had: int, outline: PackedVector2Array, walls: Array, points: Array, holes := []) -> void:
	var box := Rect2(outline[0], Vector2.ZERO)
	for q in outline:
		box = box.expand(q)
	var stands: Array = []  # [prop, cells]
	for p in scene["props"].slice(had):
		if box.has_point(Vector2(p[1], p[2])) and not _solid(p).is_empty():
			stands.append([p, []])
	if stands.is_empty() or points.size() < 2:
		return
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(Vector2i.ZERO, Vector2i((box.size / WAY_CELL).ceil()) + Vector2i.ONE)
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	for x in grid.region.size.x:
		for z in grid.region.size.y:
			var c := Vector2i(x, z)
			var q := box.position + Vector2(c) * WAY_CELL
			if not Geometry2D.is_point_in_polygon(q, outline) or _edge_dist(q, outline) < WAY_ROOM \
					or holes.any(func(h): return h.grow(WAY_ROOM).has_point(q)) \
					or walls.any(func(w): return _by_wall(q, w)):
				grid.set_point_solid(c)
				continue
			for s in stands:
				if _prop_dist(s[0], q) < WAY_ROOM:
					s[1].append(c)
					grid.set_point_weight_scale(c, 100.0)
	var cells: Array = points.map(func(p): return _free_cell(grid, (p - box.position) / WAY_CELL))
	var gone: Array = []
	for i in range(1, cells.size()):
		if cells[0] == null or cells[i] == null:
			continue
		for c in grid.get_id_path(cells[0], cells[i]):
			for s in stands:
				if c in s[1] and not gone.any(func(g): return is_same(g, s[0])):
					gone.append(s[0])
	_take_away(scene, had, gone)


# Whether q is too close to a wall [a, b, doorway], and not in its doorway.
static func _by_wall(q: Vector2, w: Array) -> bool:
	return Geometry2D.get_closest_point_to_segment(q, w[0], w[1]).distance_to(q) < WAY_ROOM \
			and absf((q - w[2]).dot((w[1] - w[0]).normalized())) > 0.2


static func _free_cell(grid: AStarGrid2D, at: Vector2) -> Variant:
	var best = null
	for x in range(-4, 5):
		for z in range(-4, 5):
			var c := Vector2i(at.round()) + Vector2i(x, z)
			if grid.is_in_boundsv(c) and not grid.is_point_solid(c) and (best == null or Vector2(c).distance_to(at) < Vector2(best).distance_to(at)):
				best = c
	return best


# Takes away the props (from number `had` on) at height y that stand on lines people walk along.
static func _clear_lines(scene: Dictionary, had: int, lines: Array, y := 0.0) -> void:
	var gone: Array = []
	for p in scene["props"].slice(had):
		if absf(maxf(p[8] if p.size() > 8 else 0.0, 0.0) - y) > 0.01 or _solid(p).is_empty():
			continue
		var at := Vector2(p[1], p[2])
		var reach: float = Vector2(_solid(p)[0], _solid(p)[1]).length() * p[4] + 3.0 * WAY_ROOM
		for l in lines:
			for i in l.size() - 1:
				var near := Geometry2D.get_closest_point_to_segment(at, l[i], l[i + 1])
				if near.distance_to(at) > reach + 2.0 * p[4]:
					continue
				var n := ceili(l[i].distance_to(l[i + 1]) / 0.2)
				for k in n + 1:
					if _prop_dist(p, l[i].lerp(l[i + 1], float(k) / maxi(n, 1))) < WAY_ROOM:
						gone.append(p)
						break
	_take_away(scene, had, gone)


static func _take_away(scene: Dictionary, had: int, gone: Array) -> void:
	for i in range(scene["props"].size() - 1, had - 1, -1):
		if gone.any(func(p): return is_same(p, scene["props"][i])):
			scene["props"].remove_at(i)


# The box of a placed prop that stops walking, as SceneView.solid_of ([] = none).
static func _solid(p: Array) -> Array:
	if p.size() > 10 and p[10] == 0 or Props.mount(p[0]) == "top":
		return []
	return Models.foot(p[0]) if Models.is_kind(p[0]) else Props.KINDS[p[0]]["solid"]


# How far q is from that box.
static func _prop_dist(p: Array, q: Vector2) -> float:
	var s := _solid(p)
	var d := (q - Vector2(p[1], p[2])).rotated(p[3]) / float(p[4])
	if s.size() == 4:
		d -= Vector2(s[2], s[3])
	return (d.abs() - Vector2(s[0], s[1])).max(Vector2.ZERO).length() * float(p[4])


static func _spawn_spot(e: Dictionary, stairs: bool) -> Array:
	var r: Rect2 = e["r"]
	if stairs:
		return [snappedf(r.end.x - 1.5, 0.05), snappedf(r.position.y + 1.2, 0.05), 0.0]
	var c := r.get_center()
	return [snappedf(c.x, 0.05), snappedf(c.y, 0.05), 0.0]


# ---------------- Caves ----------------

# Organic caves: chambers are noise-shaped blobs, tunnels winding bands between
# them. Everything is ordinary rooms (which merge), so the builder can edit it.
static func _gen_cave(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var h: float = o["height"]
	var gap := snappedf(h + 0.5, 0.05)
	var ramp_len := ceilf(gap * 2.2)  # a natural slope, gentler than stairs
	var scene := _empty_scene(o)
	var levels: int = o["levels"]
	# With more than two levels the slopes run beside the middle, on one side and the
	# other in turn, or each would stand on the last one's well.
	var aside := 2.0 if levels > 2 else 0.0
	var made := 0
	var start_c := Vector2.ZERO
	var start_r := 0.0
	var start_pts := PackedVector2Array()
	var well := Rect2()
	var opened := 0            # stretches added where the way was too narrow
	for lv in levels:
		var y := snappedf(lv * gap, 0.05)
		var per: int = maxi(1, int(round(float(o["rooms"]) / levels)))
		var stairs_up := lv < levels - 1
		var chambers: Array = []   # [{c, r, pts}]
		var tunnels: Array = []    # [pts]
		var lanes: Array = []      # lines walked from chamber to chamber: kept clear
		var halls: Array = []      # [{path, w}] of the tunnels
		if lv == 0:
			var r0 := maxf(_side(o, rng) * 0.6, (Vector2(ramp_len / 2.0 + 2.0, aside * 1.6).length()) if stairs_up else 1.5)
			chambers.append({"c": Vector2.ZERO, "r": r0, "pts": _blob(Vector2.ZERO, r0, rng, stairs_up)})
		else:
			chambers.append({"c": start_c, "r": start_r, "pts": start_pts})
			lanes.append(PackedVector2Array([start_c, Vector2(well.end.x + 1.5, start_c.y), Vector2(well.end.x + 1.5, well.get_center().y)]))  # from the top of the slope
		var had: int = scene["props"].size()
		var tries := 0
		while chambers.size() < per and tries < per * 60:
			tries += 1
			var pi := rng.randi_range(0, chambers.size() - 1)
			var parent: Dictionary = chambers[pi]
			var r := maxf(_side(o, rng) * 0.6, 1.5)
			var ang := rng.randf() * TAU
			var dirv := Vector2(cos(ang), sin(ang))
			var hall_len: float = o["hall_len"]
			var dist: float
			if hall_len > 0.0:
				dist = parent["r"] + r + maxf(1.0, hall_len * rng.randf_range(0.7, 1.3))
			else:
				dist = (parent["r"] + r) * rng.randf_range(0.6, 0.8)  # chambers melt together
			var c: Vector2 = parent["c"] + dirv * dist
			var ok := true
			for k in chambers.size():
				var other: Dictionary = chambers[k]
				var need: float = (r + other["r"]) * 1.25 + 1.0
				if k == pi and hall_len <= 0.0:
					continue
				if c.distance_to(other["c"]) < need:
					ok = false
					break
			# A tunnel must not cut through a chamber other than its two ends.
			var path := PackedVector2Array()
			var w: float = float(o["hall_w"]) * rng.randf_range(0.8, 1.3)
			if ok and hall_len > 0.0:
				path = _winding(parent["c"], c, rng)
				for k in chambers.size():
					if k == pi:
						continue
					var other: Dictionary = chambers[k]
					for q in path:
						if q.distance_to(other["c"]) < other["r"] * 1.2 + w / 2.0 + 0.5:
							ok = false
							break
					if not ok:
						break
			if not ok:
				continue
			chambers.append({"c": c, "r": r, "pts": _blob(c, r, rng, false)})
			lanes.append(path if not path.is_empty() else PackedVector2Array([parent["c"], c]))
			if not path.is_empty():
				# (wide ones as ever; in narrow ones what is lost at the bends counts)
				var band := _band(path, w / 2.0) if w / 2.0 > WALK + 0.3 else _band(path, maxf(w / 2.0, WALK + 0.1), Rooms.MAX_POINTS, 10.0)
				if band.size() >= 3:
					tunnels.append(band)
					halls.append({"path": path, "w": w, "pts": band, "from": pi})
		made += chambers.size()
		var bump := [snappedf(maxf(float(o["rough"]), 0.0), 0.05), 1.5]
		var wall := _texture(scene, o, "wall", 0)
		var before: int = scene["rooms"].size()
		var first: int = before - opened  # (they don't change which floors come next)
		var caves: Array = []
		for i in chambers.size():
			var ch: Dictionary = chambers[i]
			var stair_hall := i == 0 and stairs_up
			caves.append({"p": _arr(ch["pts"]), "cut": 0, "roof": 1 if (o["roofs"] and not stair_hall) else 0,
				"f": _texture(scene, o, "floor", first + i), "w": wall, "r": wall, "h": gap if stair_hall else h, "b": bump, "g": 0, "y": y})
		var ways: Array = []
		for i in tunnels.size():
			ways.append({"p": _arr(tunnels[i]), "cut": 0, "roof": 1 if o["roofs"] else 0,
				"f": caves[0]["f"] if halls[i]["from"] == 0 else _texture(scene, o, "floor", first + chambers.size() + i),
				"w": wall, "r": wall, "h": h, "b": bump, "g": 0, "y": y})
		var walked := lanes.duplicate()  # and past the foot of the slope up
		if stairs_up:
			var foot: Vector2 = chambers[0]["c"] + Vector2(-ramp_len / 2.0 - 0.7, aside if lv % 2 == 0 else -aside)
			walked.append(PackedVector2Array([foot, Vector2(foot.x, chambers[0]["c"].y), chambers[0]["c"]]))
		for band in _wide_enough(caves + ways, walked):
			opened += 1
			ways.append({"p": _arr(band), "cut": 0, "roof": 1 if o["roofs"] else 0, "f": caves[0]["f"],
				"w": wall, "r": wall, "h": h, "b": bump, "g": 0, "y": y})
		if o["floor"] is Array:
			# A tunnel runs on into its chambers: their floors lie over its own. (The first
			# chamber stays the first room, which decides how high the walls are.)
			scene["rooms"].append_array(caves.slice(0, 1) + ways + caves.slice(1))
		else:
			scene["rooms"].append_array(caves + ways)
		if well.has_area() and lv > 0:
			scene["rooms"].append({"p": _arr(Rooms.rect(well.position, well.end)), "cut": 1, "roof": 0, "f": -1, "w": -1, "r": -1,
				"h": h, "b": [0, 1], "g": 0, "y": y})
		_patch_floor(scene, o, before, y)
		# Clutter inside chambers, away from their walls (and the slope).
		var th := AR.theme(o["theme"])
		var fill: Array = th["cave"]
		var csz := AR.span(th, "cave_size")
		for i in chambers.size():
			var ch: Dictionary = chambers[i]
			var n := mini(int(AR.num(th, "cave_most")), int(round(PI * ch["r"] * ch["r"] * float(o["clutter"]) * AR.num(th, "cave_density"))))
			for k in n:
				var spot: Vector2 = ch["c"] + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * ch["r"] * 0.8
				if not Geometry2D.is_point_in_polygon(spot, ch["pts"]) or _edge_dist(spot, ch["pts"]) < 1.0:
					continue
				if i == 0 and (stairs_up or (lv > 0 and well.has_area())) and absf(spot.y - ch["c"].y) < 2.0 + aside:
					continue  # the slopes run across the middle
				var can := _for_ground(scene, fill, spot, y)
				if can.is_empty() and not fill.is_empty():
					continue
				var kind := AR.pick(can, rng)
				if kind == "":
					break
				var prop := [kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01),
					snappedf(rng.randf() * TAU, 0.01), snappedf(rng.randf_range(csz.x, csz.y), 0.05), -1, 0, -1]
				if y > 0.0:
					prop.append(y)
				scene["props"].append(prop)
		_clear_lines(scene, had, lanes, y)
		if lv == 0:
			var sp: Vector2 = chambers[0]["c"] + (Vector2(0, -2.0) if stairs_up else Vector2.ZERO)
			scene["spawn"] = [snappedf(sp.x, 0.05), snappedf(sp.y, 0.05), 0.0]
			lanes.append(PackedVector2Array([chambers[0]["c"], sp]))
		# The slopes: the one up from here and the one that arrives here.
		var slope := Rect2()
		if stairs_up:
			slope = Rect2(chambers[0]["c"] + Vector2(0, aside if lv % 2 == 0 else -aside), Vector2.ZERO).grow_individual(ramp_len / 2.0 + 1.5, 2.2, ramp_len / 2.0 + 1.5, 2.2)
		_drip(o, scene, y, chambers, halls, lanes, [slope, well.grow_individual(1.0, 1.0, 2.8, 1.0) if well.has_area() and lv > 0 else Rect2()], stairs_up, lv)
		if stairs_up:
			var c0: Vector2 = chambers[0]["c"] + Vector2(0, aside if lv % 2 == 0 else -aside)
			var a := c0 + Vector2(-ramp_len / 2.0, 0)
			var b := c0 + Vector2(ramp_len / 2.0, 0)
			scene["ramps"].append({"a": [snappedf(a.x, 0.01), snappedf(a.y, 0.01)], "b": [snappedf(b.x, 0.01), snappedf(b.y, 0.01)],
				"w": 2.0, "y0": y, "y1": snappedf(y + gap, 0.05), "k": "ramp", "s": caves[0]["f"]})
			_clear_lines(scene, had, [PackedVector2Array([a - Vector2(0.7, 0.0), Vector2(a.x - 0.7, chambers[0]["c"].y), chambers[0]["c"]])], y)
			start_c = chambers[0]["c"]
			start_r = chambers[0]["r"]
			start_pts = chambers[0]["pts"]
			well = Rect2(a.x - 0.3, a.y - 1.25, (b.x - 0.8) - (a.x - 0.3), 2.5)
	return {"scene": scene, "rooms": made, "wanted": int(o["rooms"])}


const WALK := 0.45               # squares free on each side of the ways through a cave (a body needs 0.25)


# Outlines to add to these rooms so that one can walk along all these lines: chambers that
# only just touch, or a wall that comes close to the way.
static func _wide_enough(rooms: Array, lines: Array) -> Array:
	var each: Array = rooms.map(func(r): return PackedVector2Array(r["p"].map(func(q): return Vector2(q[0], q[1]))))
	var boxes: Array = each.map(func(p): return Areas.bbox(p))
	var shapes = null  # all of them merged, made when one alone isn't enough
	var out: Array = []
	for line in lines:
		var run := PackedVector2Array()  # the narrow stretch so far, from the last free spot on
		var last = null
		for i in line.size() - 1:
			var n := ceili(line[i].distance_to(line[i + 1]) / 0.2)
			for k in range(0 if i == 0 else 1, n + 1):
				var q: Vector2 = line[i].lerp(line[i + 1], float(k) / maxi(n, 1))
				var at := q + Vector2(0.0013, 0.0017)  # (Godot misjudges points level with a corner)
				var free := false
				for j in each.size():
					if boxes[j].has_point(at) and Geometry2D.is_point_in_polygon(at, each[j]) and _edge_dist(at, each[j]) >= WALK:
						free = true
						break
				if not free:
					if shapes == null:
						shapes = Rooms.merge(each.map(func(p): return {"pts": p}))
					for s in shapes:
						if Geometry2D.is_point_in_polygon(at, s["outer"]) and _edge_dist(at, s["outer"]) >= WALK \
								and not s["holes"].any(func(h): return Geometry2D.is_point_in_polygon(at, h) or _edge_dist(at, h) < WALK):
							free = true
							break
				if not free and run.is_empty() and last != null:
					run.append(last)
				if not free or not run.is_empty():
					run.append(q)
				if free and not run.is_empty():
					out.append(_band(run, WALK + 0.3, Rooms.MAX_POINTS, 10.0))
					run = PackedVector2Array()
				last = q
		if run.size() > 1:
			out.append(_band(run, WALK + 0.3, Rooms.MAX_POINTS, 10.0))
	# A small pillar of rock that reaches into such a stretch goes altogether, or splinters of it stay.
	for shape in shapes if shapes != null else []:
		for hole in shape["holes"]:
			if Rooms.area(hole) < 1.0 and out.any(func(p): return not Geometry2D.intersect_polygons(p, hole).is_empty()):
				for p in Geometry2D.offset_polygon(Rooms._ccw(hole), 0.1):
					out.append(Areas.simplify(p, 0.02))
	return out.filter(func(p): return p.size() >= 3)


const LANE := 0.7                # squares kept free of stone on each side of a lane


# Stalagmites, stalactites and columns in one level of a cave (the theme's "drip"
# place). In groups, big ones in the middle. Standing ones never narrow the lanes
# from chamber to chamber, the spawn point or the slopes. They use their own random
# numbers, so the rest of the map stays the same whatever is set here.
static func _drip(o: Dictionary, scene: Dictionary, y: float, chambers: Array, halls: Array, lanes: Array, keep: Array, open_first: bool, lv: int) -> void:
	var th := AR.theme(o["theme"])
	var fill: Array = th["drip"]
	var often := float(o["clutter"]) * AR.num(th, "drip_density")
	if fill.is_empty() or often <= 0.0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([o["seed"], "drip", lv])
	var h: float = o["height"]
	var amp := snappedf(maxf(float(o["rough"]), 0.0), 0.05)
	# (the merged ceiling takes its bumps from its first room)
	var roofed: Array = scene["rooms"].filter(func(r): return is_equal_approx(r["y"], y) and r["roof"] == 1)
	var bumps := Bumpy.seed_of(Vector2(roofed[0]["p"][0][0], roofed[0]["p"][0][1])) if not roofed.is_empty() else 0
	var taken: Array = []      # [spot, half width] of the clutter there is
	for p in scene["props"]:
		if absf((p[8] if p.size() > 8 else 0.0) - y) < 0.01:
			taken.append([Vector2(p[1], p[2]), _half(p[0]).length() * p[4]])
	var places: Array = []     # [outline, area, chamber or null, tunnel or null]
	for i in chambers.size():
		places.append([chambers[i]["pts"], Rooms.area(chambers[i]["pts"]), chambers[i], null, i == 0 and open_first])
	for t in halls:
		places.append([t["pts"], Rooms.area(t["pts"]), null, t, false])
	var size := AR.span(th, "drip_size")
	var high := AR.span(th, "drip_height")
	for pl in places:
		var left := int(round(float(pl[1]) * often))
		var tries := left * 4
		while left > 0 and tries > 0:
			# A group: round a spot, more of them near the walls.
			var mid := _drip_spot(pl, rng)
			if _edge_dist(mid, pl[0]) > 1.4 and rng.randf() < 0.55:
				mid = _drip_spot(pl, rng)
			var wide := rng.randf_range(0.5, 1.4)
			for k in rng.randi_range(2, 7):
				tries -= 1
				if left <= 0:
					break
				var off := Vector2.from_angle(rng.randf() * TAU) * wide * (sqrt(rng.randf()) if k > 0 else 0.0)
				var spot := (mid + off).snapped(Vector2(0.01, 0.01))
				var kind := AR.pick(fill, rng)
				if kind == "":
					return
				var s := maxf(0.01, snappedf(lerpf(size.x, size.y, clampf(1.0 - off.length() / wide * 0.7, 0.0, 1.0) * sqrt(rng.randf())), 0.01))
				var v := snappedf(rng.randf_range(high.x, high.y), 0.01)
				var seed := rng.randi_range(0, 39)  # few shapes, many of each: their meshes are shared
				var turn := snappedf(rng.randf_range(-PI, PI), 0.01)
				var lean := Vector2(rng.randfn(0.0, 0.05), rng.randfn(0.0, 0.05))
				if not Geometry2D.is_point_in_polygon(spot, pl[0]) or keep.any(func(r): return r.has_point(spot)):
					continue
				var hangs := Props.mount(kind) == "top"
				var column := kind == "column_gen"
				if (hangs or column) and (not o["roofs"] or pl[4]):
					continue  # no ceiling there
				var stone := Props.is_stone(kind)
				var half := Bumpy.stone(kind, seed)["half"] as Vector2 if stone else _half(kind)
				var tall: float = Bumpy.STONE[kind][0] * s * v if stone else 0.0
				var up := 0.0
				if hangs:
					var root := Bumpy.ROOT * s * v if stone else 0.0
					up = h - maxf(Bumpy.ceiling_drop(spot, amp, 1.5, bumps) - 0.05, root)
					# Not through the floor, and over the way with room for a head.
					var most := up - (1.5 if _lane_dist(spot, lanes) < LANE + half.length() * s else 0.1)
					if stone and tall > most:
						v = maxf(0.1, snappedf(v * most / tall, 0.01))
				else:
					if _lane_dist(spot, lanes) < LANE + half.length() * s:
						continue
					if taken.any(func(e): return e[0].distance_to(spot) < e[1] + half.length() * s):
						continue
					if column:
						v = snappedf(h / ((Bumpy.STONE[kind][0] + (Bumpy.FOOT if y > 0.0 else 0.0)) * s), 0.001)
						lean = Vector2.ZERO
					elif stone and tall > h:
						v = snappedf(v * h / tall, 0.01)
					if stone and y > 0.0:
						up = Bumpy.FOOT * s * v + 0.05  # its foot would show under this floor, from the level below
				scene["props"].append([kind, spot.x, spot.y, turn, s, -1, 0, seed, y if y > 0.0 or hangs else -1.0, "", -1, snappedf(up, 0.01),
						snappedf(lean.x, 0.001), snappedf(lean.y, 0.001), 0, 0, "", v])
				left -= 1


static func _drip_spot(pl: Array, rng: RandomNumberGenerator) -> Vector2:
	if pl[3] != null:
		var path: PackedVector2Array = pl[3]["path"]
		var i := rng.randi_range(0, path.size() - 2)
		var side := (path[i + 1] - path[i]).orthogonal().normalized()
		return path[i].lerp(path[i + 1], rng.randf()) + side * rng.randf_range(-0.5, 0.5) * float(pl[3]["w"])
	return pl[2]["c"] + Vector2.from_angle(rng.randf() * TAU) * float(pl[2]["r"]) * sqrt(rng.randf()) * 1.15


static func _lane_dist(p: Vector2, lanes: Array) -> float:
	var best := INF
	for l in lanes:
		for i in l.size() - 1:
			best = minf(best, Geometry2D.get_closest_point_to_segment(p, l[i], l[i + 1]).distance_to(p))
	return best


# A noise-shaped blob around c (about r across half), at most 40 points.
# round_core: keep it near-round (a chamber the slope runs through).
static func _blob(c: Vector2, r: float, rng: RandomNumberGenerator, round_core: bool) -> PackedVector2Array:
	var n := FastNoiseLite.new()
	n.seed = rng.randi()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.45
	n.fractal_octaves = 2
	var count := clampi(int(r * 5.0), 16, 40)
	var wob := 0.12 if round_core else 0.3
	var pts := PackedVector2Array()
	for i in count:
		var a := TAU * i / count
		var k := 1.0 + n.get_noise_2d(cos(a) * 1.6, sin(a) * 1.6) * wob * 2.0
		pts.append(Rooms.snap(c + Vector2(cos(a), sin(a)) * r * clampf(k, 0.6, 1.5)))
	return pts


# A wandering line from a to b (a bent middle and a little wiggle).
static func _winding(a: Vector2, b: Vector2, rng: RandomNumberGenerator) -> PackedVector2Array:
	var d := b - a
	var side := d.orthogonal().normalized()
	var bend := a + d * 0.5 + side * d.length() * rng.randf_range(-0.3, 0.3)
	var pts := PackedVector2Array()
	for i in 9:
		var t := i / 8.0
		var q := a.lerp(bend, t).lerp(bend.lerp(b, t), t)  # a soft curve through the bend
		if i > 0 and i < 8:
			q += side * rng.randf_range(-0.4, 0.4)
		pts.append(q)
	return pts


# A band (tunnel) of half width hw along a line, as one outline of 64 points at most.
# Godot cuts up to 0.25 off at round bends, whatever the width: worked out that many times
# as big (fine), that much less is lost.
static func _band(path: PackedVector2Array, hw: float, max_points := Rooms.MAX_POINTS, fine := 1.0) -> PackedVector2Array:
	var best := PackedVector2Array()
	for piece in Geometry2D.offset_polyline(Transform2D.IDENTITY.scaled(Vector2(fine, fine)) * path, hw * fine, Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND):
		if not Geometry2D.is_polygon_clockwise(piece) and Rooms.area(piece) > Rooms.area(best):
			best = piece
	best = Transform2D.IDENTITY.scaled(Vector2.ONE / fine) * best
	var tol := 0.05
	var out := Areas.simplify(best, tol)
	while out.size() > max_points and tol < 2.0:
		tol *= 1.6
		out = Areas.simplify(best, tol)
	var snapped := PackedVector2Array()
	for q in out:
		var sq := Rooms.snap(q)
		if snapped.is_empty() or snapped[snapped.size() - 1].distance_to(sq) > 0.02:
			snapped.append(sq)
	return snapped


static func _edge_dist(p: Vector2, ring: PackedVector2Array) -> float:
	var best := INF
	for i in ring.size():
		best = minf(best, Geometry2D.get_closest_point_to_segment(p, ring[i], ring[(i + 1) % ring.size()]).distance_to(p))
	return best


static func _arr(pts: PackedVector2Array) -> Array:
	var out := []
	for q in pts:
		out.append([snappedf(q.x, 0.01), snappedf(q.y, 0.01)])
	return out


static func _empty_scene(o: Dictionary) -> Dictionary:
	var ids := ["floor", "wall"].map(func(k): return o[k][0][0] if o[k] is Array else o[k])
	return {"format": 1, "floors": [], "walls": [], "effects": [], "props": [], "rooms": [], "lines": [],
		"doors": [], "roofs": [], "pieces": [], "ramps": [],
		"textures": ids.map(func(id): return {"t": id, "s": 1.0, "r": 0, "c": "ffffff"})}


# ---------------- Towns ----------------

# Houses of varying sizes spread over grass, each with a door, joined by paths
# to a square with a well. Grass and paths are ground areas (no walls).
static func _gen_town(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var scene := _empty_scene(o)
	scene["textures"].append({"t": _main(o, "ground"), "s": 1.0, "r": 0, "c": "ffffff"})  # 2
	scene["textures"].append({"t": _main(o, "path"), "s": 1.0, "r": 0, "c": "ffffff"})    # 3
	scene["sky"] = {"k": "day"}
	var want: int = o["rooms"]
	var spacing: float = maxf(2.0, float(o["hall_len"]))
	var pw: float = o["hall_w"]
	var plaza_r := 3.0 + pw
	# Houses: placed at random in a growing circle, clear of each other and the square.
	var houses: Array = []  # [{r: Rect2, door: Vector2, out: Vector2 (step outside the door)}]
	var radius := plaza_r + 6.0
	var tries := 0
	while houses.size() < want and tries < want * 80:
		tries += 1
		var w := maxf(_side(o, rng), 3.0)
		var d := maxf(_side(o, rng), 3.0)
		var ang := rng.randf() * TAU
		var dist := rng.randf_range(plaza_r + 2.0, radius)
		var c := (Vector2(cos(ang), sin(ang)) * dist).snapped(Vector2(0.5, 0.5))
		var r := Rect2(c - Vector2(w, d) / 2.0, Vector2(w, d))
		var ok := r.grow(1.0).position.length() > 0.0 and not _rect_hits_circle(r.grow(1.0), Vector2.ZERO, plaza_r)
		for hs in houses:
			if (hs["r"] as Rect2).grow(spacing / 2.0).intersects(r.grow(spacing / 2.0)):
				ok = false
				break
		if not ok:
			radius += 0.4  # crowded: let the town spread
			continue
		# The door on the side that faces the square.
		var to_c := -c
		var door: Vector2
		var outv: Vector2
		if absf(to_c.x) * r.size.y > absf(to_c.y) * r.size.x:
			var x := r.position.x if to_c.x < 0 else r.end.x
			door = Vector2(x, clampf(snappedf(c.y, 0.5), r.position.y + 1.0, r.end.y - 1.0))
			outv = Vector2(signf(to_c.x), 0)
		else:
			var z := r.position.y if to_c.y < 0 else r.end.y
			door = Vector2(clampf(snappedf(c.x, 0.5), r.position.x + 1.0, r.end.x - 1.0), z)
			outv = Vector2(0, signf(to_c.y))
		houses.append({"r": r, "door": door, "out": door + outv * 1.0})
	# The map: the world's own ground is grass, as far as one can see.
	var bounds := Rect2(-plaza_r, -plaza_r, plaza_r * 2.0, plaza_r * 2.0)
	for hs in houses:
		bounds = bounds.merge(hs["r"])
	bounds = bounds.grow(6.0)
	bounds.position = bounds.position.snapped(Vector2(1, 1))
	bounds.size = bounds.size.snapped(Vector2(1, 1))
	scene["base"] = 2
	scene["grounds"] = []
	# Hills (terrain.gd) under the grass: seeded from the layout number without
	# drawing from rng, so the same number keeps its houses and paths. Square flattened.
	var ter: Terrain = null
	var plaza_y := 0.0
	if float(o["hills"]) > 0.004:
		ter = Terrain.new()
		ter.setup(bounds, TERRAIN_CELL)
		ter.fill_noise(int(o["seed"]) * 7919 + 101, float(o["hills"]) / Models.SQUARE, float(o["hill_size"]) / Models.SQUARE)
		plaza_y = snappedf(ter.height_at(0.0, 0.0), 0.05)
		ter.flatten(Rect2(-plaza_r, -plaza_r, plaza_r * 2.0, plaza_r * 2.0), plaza_y, PLAZA_FALLOFF)
		ter.run_out()
		scene["terrain"] = ter.to_data()
	# Paths: from every door to the square, around the houses (grid search).
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(Vector2i(bounds.position), Vector2i(bounds.size) + Vector2i.ONE)
	grid.cell_size = Vector2.ONE
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_EUCLIDEAN
	grid.update()
	for hs in houses:
		var hr: Rect2 = (hs["r"] as Rect2).grow(0.6)
		for x in range(floori(hr.position.x), ceili(hr.end.x) + 1):
			for z in range(floori(hr.position.y), ceili(hr.end.y) + 1):
				var cell := Vector2i(x, z)
				if grid.is_in_boundsv(cell) and hr.has_point(Vector2(cell)):
					grid.set_point_solid(cell, true)
	var paths: Array = []
	var lines: Array = []  # the middles of the paths, from door to square
	# Nearest houses first; each path runs to the nearest bit of path already
	# laid (or the square), so the paths branch like a real village's.
	var network: Array = [Vector2i.ZERO]
	var order := houses.duplicate()
	order.sort_custom(func(x, y): return (x["out"] as Vector2).length() < (y["out"] as Vector2).length())
	for hs in order:
		var from := Vector2i(roundi(hs["out"].x), roundi(hs["out"].y))
		if not grid.is_in_boundsv(from):
			continue
		var goal: Vector2i = network[0]
		for nc in network:
			if Vector2(nc).distance_squared_to(Vector2(from)) < Vector2(goal).distance_squared_to(Vector2(from)):
				goal = nc
		var was := grid.is_point_solid(from)
		grid.set_point_solid(from, false)
		var cells := grid.get_id_path(from, goal, true)
		grid.set_point_solid(from, was)
		for k in range(0, cells.size(), 2):
			network.append(cells[k])
		if cells.size() < 2:
			continue
		var line := PackedVector2Array([hs["door"]])
		for cc in cells:
			line.append(Vector2(cc))
		var band := _band(_smooth(line), pw / 2.0, 400)
		if band.size() >= 3:
			paths.append(band)
			lines.append(line)
	_patch(scene, o, "ground", [Regions.piece(Rooms.rect(bounds.position, bounds.end))], 0.0, 1, 0, true)
	for band in paths:
		scene["grounds"].append({"p": _arr(band), "f": 3, "y": 0.0, "u": 0})
	scene["grounds"].append({"p": _arr(Rooms.circle(Vector2.ZERO, Vector2(plaza_r, 0))), "f": 3, "y": 0.0, "u": 0})
	if _in_patches(o, "path"):
		var ways: Array = [Regions.piece(Rooms.circle(Vector2.ZERO, Vector2(plaza_r, 0)))]
		for band in paths:
			ways = Regions.add(ways, [Regions.piece(band)])
		_patch(scene, o, "path", ways, 0.0, 0, 0)
	if float(o["soft"]) > 0.0:
		var all := bounds.grow(float(o["soft"]) + (GroundMix.FADE if _in_patches(o, "ground") else 0.0))
		scene["soft"] = [{"p": _arr(Rooms.rect(all.position, all.end)), "y": 0.0, "w": snappedf(float(o["soft"]) / Models.SQUARE, 0.001)}]
	# Houses: sized first, then split into as many rooms as fit; yards around them.
	var th := AR.theme(o["theme"])
	var rects: Array = []
	for hs in houses:
		rects.append(hs["r"])
	for hs in houses:
		var r: Rect2 = hs["r"]
		# On hills: the floor halfway between the lowest and highest ground under the
		# house (foundations below, the terrain cut away inside); stairs at a high door.
		var base := 0.0
		if ter != null:
			var span: Vector2 = ter.range_in(r)
			# Never below the ground in front of the door (rounded up, never down).
			var floor_y := maxf((span.x + span.y) / 2.0, _door_ground(ter, r, hs["door"]))
			base = snappedf(ceilf(floor_y / 0.05 - 0.001) * 0.05, 0.01)
			_door_stairs(scene, ter, r, hs["door"], base, _texture(scene, o, "wall", scene["rooms"].size()))
		_add_house(scene, o, rng, r, hs["door"], th, 0, base)  # 0: rooms from its floor area
		_house_outside(scene, o, rng, th, r, hs["door"], paths, rects, plaza_r)
	# The square: its middle piece (a well) and stalls around it, off the paths.
	var mid := AR.pick(th["center"], rng)
	if mid != "":
		scene["props"].append([mid, 0.0, 0.0, 0.0, 1.0, -1, 0, -1])
	var spawn := Vector2(0.0, snappedf(plaza_r - 1.0, 0.05))
	var psz := AR.span(th, "plaza_size")
	var stalls := int(AR.num(th, "plaza_items"))
	for k in stalls:
		for attempt in 8:
			var ang := TAU * (float(k) + rng.randf()) / float(stalls)
			var spot := Vector2(cos(ang), sin(ang)) * plaza_r * 0.7
			if spot.distance_to(spawn) < 1.5 or _on_path(spot, paths, 1.0):
				continue
			var kind := AR.pick(_for_ground(scene, th["plaza"], spot, 0.0), rng)
			if kind != "":
				scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(atan2(-spot.x, -spot.y), 0.01),
					snappedf(rng.randf_range(psz.x, psz.y), 0.05), -1, 0, rng.randi_range(0, 99999)])
			break
	# Plants and rocks on the grass (not on paths, in yards or by houses).
	var osz := AR.span(th, "outside_size")
	var keep := maxf(1.5, AR.num(th, "fence_gap"))
	var count := int(bounds.get_area() * float(o["clutter"]) * AR.num(th, "outside_density"))
	for k in mini(count, int(AR.num(th, "outside_most"))):
		var spot := Vector2(rng.randf_range(bounds.position.x + 1.0, bounds.end.x - 1.0), rng.randf_range(bounds.position.y + 1.0, bounds.end.y - 1.0))
		if spot.length() < plaza_r + 1.0:
			continue
		if _in_any(spot, rects, keep) or _on_path(spot, paths, 0.8):
			continue
		var can := _for_ground(scene, th["outside"], spot, 0.0)
		if can.is_empty() and not th["outside"].is_empty():
			continue
		var kind := AR.pick(can, rng)
		if kind == "":
			break
		scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(rng.randf() * TAU, 0.01),
			snappedf(rng.randf_range(osz.x, osz.y), 0.05), -1, 0, rng.randi_range(0, 99999)])
	for hs in houses:
		lines.append(PackedVector2Array([hs["door"], hs["door"] + (hs["out"] - hs["door"]) * maxf(1.2, AR.num(th, "fence_gap") + 0.5)]))
	_clear_lines(scene, 0, lines)
	scene["spawn"] = [0.0, snappedf(plaza_r - 1.0, 0.05), plaza_y]
	return {"scene": scene, "rooms": houses.size(), "wanted": want}


# One village house (house_gen.gd) with its middle at `at`, turned by t quarter turns.
static func _village_house(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, th: Dictionary, p: Dictionary, at: Vector2, t: int, base: float) -> int:
	var num: int = scene["rooms"].size()
	var looks := {"st": _style_of(o, th, num, rng), "w": _texture(scene, o, "wall", num), "stairs": _index(scene, "planks"),
			"f": func(): return _texture(scene, o, "floor", scene["rooms"].size()),
			"dress": func(wall: Dictionary, st: String): _dress(wall, scene, o, st, num)}
	var group := 1
	for q in scene["props"]:
		group = maxi(group, int(q[6]) + 1)
	return Houses.build(scene, o, p, at, t, base, looks, th, group)


# One house inside r: an outline with corners cut away (_house_shape), its door
# at dp, wings parted by walls with doorways, each wing split into rooms no
# narrower than the theme's room_min. want = rooms wanted (fewer when they don't
# fit; 0 = from the floor area). Then furniture. Returns the rooms made.
static func _add_house(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, r: Rect2, dp: Vector2,
		th: Dictionary, want: int, base := 0.0) -> int:
	var h: float = o["height"]
	# This house's walls and floor: its own picks, or the one thing chosen.
	var num: int = scene["rooms"].size()
	var st := _style_of(o, th, num, rng)
	var tex := _texture(scene, o, "wall", num)
	var shape := _house_shape(r, dp, th, rng)
	var room := {"p": _arr(shape["poly"]), "cut": 0, "roof": 1 if o["roofs"] else 0,
		"f": _texture(scene, o, "floor", num), "w": tex, "r": tex, "h": h, "b": [0, 1], "g": 0, "y": base}
	_dress(room, scene, o, st, num)
	scene["rooms"].append(room)
	var door_kind := 1 if rng.randf() < float(o["doors"]) else 0
	scene["doors"].append([dp.x, dp.y, door_kind, 0, "", base])
	var doors: Array = [dp]
	var wings: Array = shape["wings"]
	var area := 0.0
	for wg in wings:
		area += (wg as Rect2).get_area()
	if want < 1:
		var hr := maxf(0.5, AR.num(th, "house_room"))
		want = maxi(1, roundi(area / (hr * hr)))
	var walls: Array = []
	var pieces: Array = []
	if want >= wings.size():
		# A wall between neighbouring wings, with a doorway (left open if it would end at the front door).
		for i in range(1, wings.size()):
			var wa: Rect2 = wings[i - 1]
			var wb: Rect2 = wings[i]
			var a := Vector2(wb.position.x, maxf(wa.position.y, wb.position.y))
			var b := Vector2(wb.position.x, minf(wa.end.y, wb.end.y))
			if a.distance_to(dp) <= 1.2 or b.distance_to(dp) <= 1.2:
				continue
			var m := (a + b) / 2.0
			walls.append([a, b, m])
			doors.append(m)
		for wg in wings:
			var part := _split(wg, maxi(1, roundi(float(want) * (wg as Rect2).get_area() / area)), AR.num(th, "room_min"), doors, rng)
			walls.append_array(part["walls"])
			pieces.append_array(part["pieces"])
	else:
		pieces = wings.duplicate()  # fewer rooms wanted than wings: open plan
	for wall in walls:
		var a: Vector2 = wall[0]
		var b: Vector2 = wall[1]
		var m: Vector2 = wall[2]
		var line := {"a": [a.x, a.y], "b": [b.x, b.y], "h": h, "w": tex, "bump": [0, 1], "g": 0, "y": base}
		_dress(line, scene, o, st, num)
		scene["lines"].append(line)
		scene["doors"].append([m.x, m.y, 1 if rng.randf() < 0.5 else 0, 0, "", base])
	var had: int = scene["props"].size()
	_patch_floor(scene, o, num, base)
	# Furniture: inside a room (off the inner walls), away from doorways.
	var sz := AR.span(th, "inside_size")
	var n := mini(int(AR.num(th, "inside_most")), int(round(r.get_area() * float(o["clutter"]) * AR.num(th, "inside_density"))))
	for k in n:
		var spot := Vector2(rng.randf_range(r.position.x + 0.8, r.end.x - 0.8), rng.randf_range(r.position.y + 0.8, r.end.y - 0.8))
		if not _in_any(spot, pieces, -0.6) or spot.distance_to(dp) < 1.5:
			continue
		var near := false
		for i in range(1, doors.size()):
			if spot.distance_to(doors[i]) < 1.3:
				near = true
				break
		if near:
			continue
		var can := _for_ground(scene, th["house"], spot, base)
		if can.is_empty() and not th["house"].is_empty():
			continue
		var kind := AR.pick(can, rng)
		if kind == "":
			break
		scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01),
			snappedf(rng.randi_range(0, 3) * PI / 2.0, 0.01), snappedf(rng.randf_range(sz.x, sz.y), 0.05), -1, 0, -1])
	_open_ways(scene, had, shape["poly"], walls, doors)
	return pieces.size()


# A house's outline inside r: r with up to notch_most corners cut away (L, T, U,
# stepped), every arm at least room_min across, the door at dp never cut.
# {poly: the outline, wings: [Rect2] left to right (slabs between the cuts'
# edges, merged where their depth matches)}.
static func _house_shape(r: Rect2, dp: Vector2, th: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var room_min := AR.num(th, "room_min")
	var depth := AR.span(th, "notch_depth")
	var notches: Array = []  # {left, top, nx, nz, r}
	for k in int(AR.num(th, "notch_most")):
		if rng.randf() >= AR.num(th, "notch_chance"):
			continue
		var corner := rng.randi_range(0, 3)  # 0 (x0,z0), 1 (x1,z0), 2 (x1,z1), 3 (x0,z1)
		var left := corner == 0 or corner == 3
		var top := corner < 2
		var nx := snappedf(r.size.x * rng.randf_range(depth.x, depth.y), 0.5)
		var nz := snappedf(r.size.y * rng.randf_range(depth.x, depth.y), 0.5)
		var ok := r.size.x >= room_min * 2.0 and r.size.y - room_min >= 1.0
		for n in notches:
			if n["left"] == left:
				nx = n["nx"]  # same side: same width (a T or U, not a thin step)
		nx = clampf(nx, room_min, r.size.x - room_min)
		nz = clampf(nz, 1.0, r.size.y - room_min)
		var nr := Rect2(r.position.x if left else r.end.x - nx, r.position.y if top else r.end.y - nz, nx, nz)
		if nr.grow(1.0).has_point(dp):
			ok = false
		for n in notches:
			if n["left"] == left and n["top"] == top:
				ok = false
			elif n["left"] == left:
				if absf(float(n["nx"]) - nx) > EPS or float(n["nz"]) + nz > r.size.y - room_min:
					ok = false
			elif float(n["nx"]) + nx > r.size.x - room_min:
				ok = false
		if ok:
			notches.append({"left": left, "top": top, "nx": nx, "nz": nz, "r": nr})
	var poly := Rooms.rect(r.position, r.end)
	var kept: Array = []
	for n in notches:
		var nr: Rect2 = n["r"]
		var cut := Geometry2D.clip_polygons(poly, Rooms.rect(nr.position, nr.end))
		if cut.size() == 1:
			poly = cut[0]
			kept.append(n)
	var xs: Array = [r.position.x, r.end.x]
	for n in kept:
		xs.append(r.position.x + float(n["nx"]) if n["left"] else r.end.x - float(n["nx"]))
	xs.sort()
	var wings: Array = []
	for i in range(xs.size() - 1):
		var xa: float = xs[i]
		var xb: float = xs[i + 1]
		if xb - xa < EPS:
			continue
		var z0 := r.position.y
		var z1 := r.end.y
		var mid := (xa + xb) / 2.0
		for n in kept:
			var nr: Rect2 = n["r"]
			if mid > nr.position.x and mid < nr.end.x:
				if n["top"]:
					z0 = maxf(z0, nr.end.y)
				else:
					z1 = minf(z1, nr.position.y)
		var wg := Rect2(xa, z0, xb - xa, z1 - z0)
		var last: Rect2 = wings[-1] if not wings.is_empty() else Rect2()
		if not wings.is_empty() and absf(last.position.y - z0) < EPS and absf(last.end.y - z1) < EPS:
			wings[-1] = last.merge(wg)
		else:
			wings.append(wg)
	return {"poly": poly, "wings": wings}


# Splits r into up to `want` pieces, biggest first, across its long side; no
# piece narrower than room_min, no wall ending at a door (doors grows with the
# new doorways). {walls: [[a, b, doorway]], pieces: [Rect2]}.
static func _split(r: Rect2, want: int, room_min: float, doors: Array, rng: RandomNumberGenerator) -> Dictionary:
	var pieces: Array = [r]
	var walls: Array = []
	var tries := 0
	while pieces.size() < want and tries < want * 8:
		tries += 1
		var bi := -1
		for i in pieces.size():
			var pc: Rect2 = pieces[i]
			if maxf(pc.size.x, pc.size.y) >= room_min * 2.0 and (bi < 0 or pc.get_area() > (pieces[bi] as Rect2).get_area()):
				bi = i
		if bi < 0:
			break  # nothing left wide enough for two rooms
		var p: Rect2 = pieces[bi]
		var along_x := p.size.x >= p.size.y
		var start := p.position.x if along_x else p.position.y
		var long := p.size.x if along_x else p.size.y
		var cut := clampf(snappedf(start + long * rng.randf_range(0.35, 0.65), 0.5), start + room_min, start + long - room_min)
		var a := Vector2(cut, p.position.y) if along_x else Vector2(p.position.x, cut)
		var b := Vector2(cut, p.end.y) if along_x else Vector2(p.end.x, cut)
		var ok := true
		for dd in doors:
			if a.distance_to(dd) <= 1.2 or b.distance_to(dd) <= 1.2:
				ok = false
				break
		if not ok:
			continue
		var door := (a + b) / 2.0
		walls.append([a, b, door])
		doors.append(door)
		if along_x:
			pieces[bi] = Rect2(p.position, Vector2(cut - p.position.x, p.size.y))
			pieces.append(Rect2(Vector2(cut, p.position.y), Vector2(p.end.x - cut, p.size.y)))
		else:
			pieces[bi] = Rect2(p.position, Vector2(p.size.x, cut - p.position.y))
			pieces.append(Rect2(Vector2(p.position.x, cut), Vector2(p.size.x, p.end.y - cut)))
	return {"walls": walls, "pieces": pieces}


# Around one house: maybe a fence round its yard (open at the door), things by
# its walls, lights by its door. Kept off paths and other houses; plaza_r 0 =
# no square to keep clear.
static func _house_outside(scene: Dictionary, o: Dictionary, rng: RandomNumberGenerator, th: Dictionary, r: Rect2, dp: Vector2,
		paths: Array, others: Array, plaza_r: float) -> void:
	var out := _outward(r, dp)
	var gap := AR.num(th, "fence_gap")
	if rng.randf() < AR.num(th, "fence_chance") * float(o["clutter"]):
		_fence(scene, rng, th, r.grow(gap), dp + out * gap, paths, others, plaza_r)
	var ysz := AR.span(th, "yard_size")
	for k in roundi(AR.num(th, "yard_items") * float(o["clutter"])):
		var d := rng.randf_range(0.6, maxf(0.7, gap - 0.4))
		var t := rng.randf()
		var spot: Vector2
		match rng.randi_range(0, 3):
			0:
				spot = Vector2(lerpf(r.position.x, r.end.x, t), r.position.y - d)
			1:
				spot = Vector2(r.end.x + d, lerpf(r.position.y, r.end.y, t))
			2:
				spot = Vector2(lerpf(r.position.x, r.end.x, t), r.end.y + d)
			_:
				spot = Vector2(r.position.x - d, lerpf(r.position.y, r.end.y, t))
		if spot.distance_to(dp) < 1.6 or _on_path(spot, paths, 0.5) or _in_any(spot, others, 0.3):
			continue
		var can := _for_ground(scene, th["yard"], spot, 0.0)
		if can.is_empty() and not th["yard"].is_empty():
			continue
		var kind := AR.pick(can, rng)
		if kind == "":
			break
		scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), snappedf(rng.randi_range(0, 3) * PI / 2.0, 0.01),
			snappedf(rng.randf_range(ysz.x, ysz.y), 0.05), -1, 0, rng.randi_range(0, 99999)])
	# Lights by the door, alternating sides.
	var along := Vector2(-out.y, out.x)
	for k in int(AR.num(th, "house_lights")):
		var spot := dp + out * 0.5 + along * (1.2 + 0.7 * floorf(k / 2.0)) * (1.0 if k % 2 == 0 else -1.0)
		var kind := AR.pick(th["lights"], rng)
		if kind == "":
			break
		scene["props"].append([kind, snappedf(spot.x, 0.01), snappedf(spot.y, 0.01), 0.0, 1.0, -1, 0, -1])


# Fence pieces along the four sides of f, leaving a gap at `gate`.
static func _fence(scene: Dictionary, rng: RandomNumberGenerator, th: Dictionary, f: Rect2, gate: Vector2,
		paths: Array, others: Array, plaza_r: float) -> void:
	var kind := AR.pick(th["fence"], rng)
	if kind == "":
		return
	var half := _half(kind)
	var plen := maxf(maxf(half.x, half.y) * 2.0, 0.2)
	var turn := PI / 2.0 if half.y > half.x else 0.0  # the piece's length runs along z
	var corners := [f.position, Vector2(f.end.x, f.position.y), f.end, Vector2(f.position.x, f.end.y)]
	for s in 4:
		var a: Vector2 = corners[s]
		var b: Vector2 = corners[(s + 1) % 4]
		var n := maxi(1, ceili(a.distance_to(b) / plen))
		var rot := turn + (0.0 if absf(b.y - a.y) < EPS else PI / 2.0)
		for k in n:
			var c := a.lerp(b, (float(k) + 0.5) / float(n))
			if c.distance_to(gate) < 1.0 + plen / 2.0 or _on_path(c, paths, 0.5) or _in_any(c, others, 0.3):
				continue
			if plaza_r > 0.0 and c.length() < plaza_r + 0.5:
				continue
			scene["props"].append([kind, snappedf(c.x, 0.01), snappedf(c.y, 0.01), snappedf(rot, 0.01), 1.0, -1, 0, -1])


# Half width and depth of a kind on the ground at size 1.
static func _half(kind: String) -> Vector2:
	if Models.is_kind(kind):
		var h: Array = Models.footprint(kind)
		return Vector2(h[0], h[1])
	if Props.KINDS.has(kind) and (Props.KINDS[kind]["solid"] as Array).size() == 2:
		var s: Array = Props.KINDS[kind]["solid"]
		return Vector2(s[0], s[1])
	return Vector2(0.5, 0.1)


# The way out of r through its door at dp (on r's edge).
static func _outward(r: Rect2, dp: Vector2) -> Vector2:
	if absf(dp.x - r.position.x) < EPS:
		return Vector2(-1, 0)
	if absf(dp.x - r.end.x) < EPS:
		return Vector2(1, 0)
	if absf(dp.y - r.position.y) < EPS:
		return Vector2(0, -1)
	return Vector2(0, 1)


# The highest ground across a doorway, from just outside it to a square out.
static func _door_ground(ter: Terrain, r: Rect2, dp: Vector2) -> float:
	var out := _outward(r, dp)
	var along := Vector2(-out.y, out.x)
	var top := -INF
	for d in [0.1, 0.5, 1.0]:
		for k in 5:
			var q: Vector2 = dp + out * float(d) + along * Rooms.DOOR_WIDTH * (k / 4.0 - 0.5)
			top = maxf(top, ter.height_at(q.x, q.y))
	return top


static func _pt(p: Vector2) -> Array:
	return [snappedf(p.x, 0.01), snappedf(p.y, 0.01)]


# Steps up to a door whose floor stands more than STAIR_MIN_M above the ground
# outside: the kit's straight stairs facing out, scaled so their top meets the
# floor (at least door-wide, the rest sunk into the ground), not blocking, with
# an undrawn ramp over them that bodies walk on. Drawn stairs without the kit.
static func _door_stairs(scene: Dictionary, ter: Terrain, r: Rect2, dp: Vector2, base: float, tex := 1) -> void:
	var out := _outward(r, dp)
	var low := ter.height_at(dp.x + out.x * 0.5, dp.y + out.y * 0.5)
	if base - low <= STAIR_MIN_M / Models.SQUARE:
		return
	var kind: String = Models.KIT_DIR + "Stairs_Exterior_Straight.gltf"
	var mh := Models.height(kind)
	var half: Array = Models.footprint(kind)
	if mh <= 0.0:
		var run := maxf(1.0, ceilf((base - low) / STAIR_RISE) * STAIR_RUN)
		var foot := dp + out * run
		scene["ramps"].append({"a": _pt(foot), "b": _pt(dp + out * WALL_FACE), "w": Rooms.DOOR_WIDTH,
			"y0": snappedf(minf(low, ter.height_at(foot.x, foot.y)), 0.05), "y1": base, "k": "stairs", "s": tex})
		return
	# The model climbs towards its -z: turned so that faces the door.
	var want := maxf((base - low) / mh, Rooms.DOOR_WIDTH / (2.0 * float(half[0])))
	var y := maxf(0.0, floorf((base - mh * want) / 0.05) * 0.05)
	var s := clampf(snappedf((base - y) / mh, 0.01), 0.25, 4.0)
	var depth := 2.0 * float(half[1]) * s
	var c := dp + out * (WALL_FACE + depth / 2.0)
	scene["props"].append([kind, snappedf(c.x, 0.01), snappedf(c.y, 0.01), snappedf(atan2(out.x, out.y), 0.01), s, -1, 0, -1, y, "", 0])
	scene["ramps"].append({"a": _pt(dp + out * (WALL_FACE + depth)), "b": _pt(dp + out * WALL_FACE),
		"w": snappedf(2.0 * float(half[0]) * s, 0.05), "y0": y, "y1": base, "k": "ramp", "s": tex, "h": 1})


static func _on_path(p: Vector2, paths: Array, margin: float) -> bool:
	for band in paths:
		if Geometry2D.is_point_in_polygon(p, band) or _edge_dist(p, band) < margin:
			return true
	return false


static func _in_any(p: Vector2, rects: Array, margin: float) -> bool:
	for q in rects:
		if (q as Rect2).grow(margin).has_point(p):
			return true
	return false


# A single house centred on 0,0, door on the +z side: as many rooms (setting)
# as fit its size, with its yard and lights.
static func _gen_building(o: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = o["seed"]
	var scene := _empty_scene(o)
	var th := AR.theme(o["theme"])
	if o["houses"] == "village":
		var p := Houses.plan(o, rng)
		return {"scene": scene, "rooms": _village_house(scene, o, rng, th, p, Vector2.ZERO, 0, 0.0), "wanted": 1}
	var w := maxf(_side(o, rng), 3.0)
	var d := maxf(_side(o, rng), 3.0)
	w = snappedf(w, 1.0)
	d = snappedf(d, 1.0)
	var r := Rect2(-w / 2.0, -d / 2.0, w, d)
	var dp := Vector2(snappedf(rng.randf_range(r.position.x + 1.0, r.end.x - 1.0), 0.5), r.end.y)
	var made := _add_house(scene, o, rng, r, dp, th, int(o["rooms"]))
	_house_outside(scene, o, rng, th, r, dp, [], [r], 0.0)
	_clear_lines(scene, 0, [PackedVector2Array([dp, dp + Vector2(0.0, maxf(1.2, AR.num(th, "fence_gap") + 0.5))])])
	return {"scene": scene, "rooms": made, "wanted": int(o["rooms"])}


static func _rect_hits_circle(r: Rect2, c: Vector2, rad: float) -> bool:
	var q := Vector2(clampf(c.x, r.position.x, r.end.x), clampf(c.y, r.position.y, r.end.y))
	return q.distance_to(c) < rad


# Grid steps -> a softer line (every corner cut a little).
static func _smooth(line: PackedVector2Array) -> PackedVector2Array:
	if line.size() < 3:
		return line
	var out := PackedVector2Array([line[0]])
	for i in range(1, line.size() - 1):
		out.append(line[i - 1].lerp(line[i], 0.75))
		out.append(line[i].lerp(line[i + 1], 0.25))
	out.append(line[line.size() - 1])
	return out
