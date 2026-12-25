extends RefCounted
# What the map generator places, as data the GM edits (clutter_editor.gd).
#
# A role = a "clutter list" on screen: the objects one of which is placed. It is
# filled by tags (asset_tags.gd), by parts of file names, and by hand; objects
# taken out by hand stay out. A theme = a "clutter style" on screen: which lists
# (or single objects) go where and how often, with its textures and numbers.
#
# ROLES and THEMES below are only the starting data. Everything the GM changes
# lives in USER_FILE (one for all worlds), laid over them (same id replaces):
#   {"roles": {id: role}, "themes": {id: theme}, "lights": [light, ...],
#    "gone": {"roles": [ids], "themes": [ids]}}   (shipped ones the GM deleted)
#   role:  {"label": text, "tags": [tag ids], "any": [name parts], "none": [name parts],
#           "sources": [packs; empty = all], "kinds": [kinds added by hand],
#           "off": [kinds taken out by hand], "w": {kind: how often; 1 when missing},
#           "fallback": kind used when nothing else is in it, or ""}
#          Name parts match anywhere in the file name, case ignored.
#   theme: {"label": text, "textures": {floor, wall, ground, path},
#           <slot>: [[entry, how often], ...], "params": {name: number or [min, max]}}
#          entry: a role id, or "kind:<kind>" for one object ("asset:..." model or
#          props.gd object); in "walls" a wall style. A slot left out: see theme().
#   light: {"any": [...], "none": [...], "light": [bright, dim, "rrggbb"], "at": share of model height}
#   "glow": {kind: light}: which objects give light, set by hand (see light_of()).
# Without that, library models whose names match a light give it. What differs from
# the shipped lights goes into the scene ("propLights"), so players see it too.

const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const AssetTags := preload("res://asset_tags.gd")
const PaintMask := preload("res://paint_mask.gd")
const USER_FILE := "user://generator_themes.json"

# Where things go: in dungeon rooms, houses, the rooms of village houses by their use, cave
# chambers (all these: the same as another one until a theme has its own, FOLLOWS), scattered outside, by each house, around the
# square, in the square's middle, lights on houses, fence pieces round yards.
# drip: stalagmites, stalactites and columns in caves; what hangs by kind (props.gd
# mount "top") goes on the ceiling, a column from floor to ceiling, the rest on the floor.
# walls: wall styles for houses (kit codes "kit:..." from models.gd, or plain style names).
const SLOTS := ["inside", "house", "living", "bedroom", "storeroom", "cave", "outside", "yard", "plaza", "center", "lights", "fence", "walls", "drip",
		"woods", "undergrowth", "rocks", "shore"]  # (landscapes: land_gen.gd)
# Places that are the same as another one until a theme has its own.
const FOLLOWS := {"house": "inside", "cave": "inside", "living": "house", "bedroom": "house", "storeroom": "house"}
const TEXTURE_KEYS := ["floor", "wall", "ground", "path", "face", "base", "steep", "shore", "woods",
		"floor_mix", "ground_mix", "path_mix", "steep_mix", "shore_mix", "woods_mix"]  # an id, or a group (dungeon_gen.gd GROUPS)

const ROLES := {
	# Outside
	"tree": {"any": ["tree_", "birch_", "willow_"], "none": ["pine", "palm", "dead", "snow", "autumn", "stump"], "fallback": "tree_gen"},
	"pine": {"any": ["pine"], "none": ["snow", "autumn", "dead"], "fallback": "pine"},
	"green_tree": {"any": ["commontree_", "normaltree_", "willow_"], "none": ["dead", "snow", "autumn", "stump"], "fallback": "tree_gen"},
	"autumn_tree": {"any": ["birch", "maple", "twistedtree_"], "none": ["dead", "snow", "stump"], "fallback": "tree_gen"},
	"dead_tree": {"any": ["deadtree", "deadbirch", "tree_dead"], "none": ["snow"], "fallback": "dead_tree"},
	"bush": {"any": ["bush"], "none": ["snow"], "fallback": "bush_gen"},
	"flowers": {"any": ["flower"], "none": ["cactus", "bush"], "fallback": "flowers"},
	"grass": {"any": ["grass"], "none": ["snow"], "fallback": "grass"},
	"fern": {"any": ["fern", "plant_"], "none": [], "fallback": "fern"},
	"rock": {"any": ["rock_"], "none": ["snow", "rockpath"], "fallback": "rock"},
	"pebble": {"any": ["pebble"], "none": [], "fallback": "rock"},
	"boulder": {"any": [], "none": [], "fallback": "boulder"},
	"stump": {"any": ["stump", "woodlog"], "none": ["snow"], "fallback": "dead_tree"},
	"mushrooms": {"any": ["mushroom"], "none": ["sliced", "king"], "fallback": "mushrooms"},
	"fence": {"any": ["woodenfence"], "none": [], "fallback": "fence"},
	# By houses and on the square
	"barrel": {"any": ["barrel"], "none": ["holder"], "fallback": "barrel"},
	"crate": {"any": ["crate"], "none": [], "fallback": "crate"},
	"cart": {"any": ["wagon", "stall_cart"], "none": [], "fallback": ""},
	"stall": {"any": ["stall_"], "none": ["cart"], "fallback": "table"},
	"well": {"any": ["well"], "none": [], "fallback": "well"},
	"bucket": {"any": ["bucket"], "none": [], "fallback": "barrel"},
	# Lights
	"torch": {"any": ["torch"], "none": [], "fallback": "torch"},
	"lantern": {"any": ["lantern"], "none": ["wall"], "fallback": "lantern"},
	"wall_light": {"any": ["lantern_wall"], "none": [], "fallback": "lantern"},
	"candles": {"any": ["candle"], "none": [], "fallback": "candles"},
	"brazier": {"any": ["brazier"], "none": [], "fallback": "brazier"},
	# Furniture
	"table": {"any": ["table"], "none": ["fork", "knife", "spoon", "plate"], "fallback": "table"},
	"chair": {"any": ["chair"], "none": [], "fallback": "chair"},
	"stool": {"any": ["stool"], "none": [], "fallback": "stool"},
	"bench": {"any": ["bench"], "none": ["workbench"], "fallback": "bench"},
	"workbench": {"any": ["workbench"], "none": [], "fallback": "table"},
	"bed": {"any": ["bed_"], "none": [], "fallback": "bed"},
	"chest": {"any": ["chest"], "none": ["ingots"], "fallback": "chest"},
	"bookshelf": {"any": ["shelf", "bookcase"], "none": ["nightstand"], "fallback": "bookshelf"},
	"cupboard": {"any": ["cabinet"], "none": [], "fallback": "cupboard"},
	"nightstand": {"any": ["nightstand"], "none": [], "fallback": "cupboard"},
	"rug": {"any": ["rug"], "none": [], "fallback": "rug"},
	"cauldron": {"any": ["cauldron"], "none": [], "fallback": "brazier"},
	"sacks": {"any": ["bag", "farmcrate"], "none": ["bagel"], "fallback": "crate"},
	"bookcase": {"any": ["bookcase"], "none": [], "fallback": "bookshelf"},
	"rack": {"any": ["weaponstand", "anvil_log", "barrel_holder"], "none": [], "fallback": ""},
	# Crypts, ruins
	"coffin": {"any": ["coffin"], "none": [], "fallback": "coffin"},
	"gravestone": {"any": ["gravestone"], "none": [], "fallback": "gravestone"},
	"pillar": {"any": [], "none": [], "fallback": "pillar"},
	# Caves
	"stalagmite": {"any": ["stalagmite"], "none": [], "fallback": "stalagmite_gen"},
	"stalactite": {"any": ["stalactite"], "none": [], "fallback": "stalactite_gen"},
	"cave_column": {"any": [], "none": [], "fallback": "column_gen"},
	"altar": {"any": ["altar"], "none": [], "fallback": "altar"},
	"statue": {"any": ["statue"], "none": [], "fallback": "statue"},
}

# Starting data, copied from the props.gd objects these models look like.
const LIGHTS := [
	{"any": ["torch"], "none": [], "light": [2.0, 4.0, "ffa04a"], "at": 1.0},
	{"any": ["candle"], "none": [], "light": [1.0, 2.5, "ffc070"], "at": 1.0},
	{"any": ["lantern"], "none": [], "light": [2.0, 4.5, "ffd08a"], "at": 1.0},
	{"any": ["brazier"], "none": [], "light": [2.0, 5.0, "ffa04a"], "at": 1.0},
	{"any": ["campfire"], "none": [], "light": [3.0, 7.0, "ff9040"], "at": 1.0},
]

# Every number the generator uses for a theme; a theme's own params replace these.
const PARAMS := {
	"inside_density": 0.08,    # objects per square of floor, times clutter
	"inside_most": 10,         # per house or room
	"outside_density": 0.025,  # objects per square of map, times clutter
	"outside_most": 600,
	"yard_items": 3.0,         # by each house, times clutter
	"fence_chance": 0.3,       # per house, times clutter
	"fence_gap": 1.5,          # squares from the house wall to its fence
	"plaza_items": 3,          # around the square
	"house_lights": 1,         # per house
	"room_min": 2.5,           # squares: the smallest room side when a house is split
	"house_room": 3.5,         # squares: a town house gets a room per this side squared of floor
	"notch_chance": 0.6,       # per try: a corner of a house cut away (L, T, U, stepped shapes)
	"notch_most": 2,           # tries per house
	"notch_depth": [0.3, 0.5], # share of the house's side a cut takes
	"room_density": 0.06,      # dungeon rooms: objects per square, times clutter
	"room_most": 14,
	"room_size": [0.8, 1.2],
	"cave_density": 0.05,      # cave chambers: objects per square, times clutter
	"cave_most": 12,
	"cave_size": [0.7, 1.3],
	"drip_density": 0.8,       # stalagmites and the like in caves: per square, times clutter
	"drip_size": [0.4, 1.6],
	"drip_height": [0.8, 1.5], # stretched in height
	"inside_size": [0.85, 1.1],
	"outside_size": [0.7, 1.4],
	"yard_size": [0.85, 1.1],
	"plaza_size": [0.9, 1.1],
	"undergrowth_density": 0.25,  # landscapes: objects per square under trees, times clutter
	"rocks_density": 0.02,        # groups of rocks per square, times the Generator's Rocks
	"shore_density": 0.35,        # along the water: per square, times clutter
	"woods_size": [0.8, 1.35],
	"undergrowth_size": [0.7, 1.3],
	"rocks_size": [0.8, 1.2],
	"shore_size": [0.7, 1.2],
}
const TEXTURES := {"floor": "stone", "wall": "stone", "ground": "grass", "path": "dirt"}
# Slots a theme leaves out.
const DEFAULT_SLOTS := {
	"inside": [],
	"outside": [["tree", 2], ["pine", 1], ["bush", 3], ["flowers", 1], ["grass", 2], ["rock", 1], ["fern", 1]],
	"yard": [["barrel", 2], ["crate", 2], ["cart", 1], ["bucket", 1]],
	"plaza": [["stall", 1]],
	"center": [["well", 1]],
	"lights": [["torch", 1], ["candles", 1], ["lantern", 1]],
	"fence": [["fence", 1]],
	"walls": [],
	"drip": [["stalactite", 5], ["stalagmite", 4], ["cave_column", 1]],
	"woods": [["tree", 3], ["pine", 2]],
	"undergrowth": [["bush", 3], ["fern", 3], ["grass", 3], ["mushrooms", 1], ["stump", 1]],
	"rocks": [["rock", 4], ["pebble", 1]],
	"shore": [["grass", 3], ["fern", 2], ["pebble", 2]],
}

const THEMES := {
	"crypt": {"label": "Crypt (coffins, graves)", "textures": {"floor": "flagstones", "wall": "stone"},
		"inside": [["coffin", 2], ["gravestone", 1], ["pillar", 1], ["altar", 1], ["brazier", 1], ["rock", 1], ["statue", 1]]},
	"castle": {"label": "Castle (furniture)", "textures": {"floor": "tiles", "wall": "bricks"},
		"inside": [["table", 1], ["chair", 2], ["bench", 1], ["bookshelf", 1], ["barrel", 1], ["crate", 1], ["chest", 1],
			["rug", 1], ["brazier", 1], ["cupboard", 1], ["bed", 1], ["statue", 1], ["pillar", 1]]},
	"cave": {"label": "Cave (rocks, mushrooms)", "textures": {"floor": "dirt", "wall": "rock"},
		"inside": [["rock", 2], ["boulder", 2], ["mushrooms", 2], ["dead_tree", 1], ["brazier", 1]]},
	"ruin": {"label": "Ruin (pillars, rubble)", "textures": {},
		"inside": [["pillar", 2], ["statue", 1], ["rock", 1], ["boulder", 1], ["crate", 1], ["barrel", 1], ["altar", 1], ["mushrooms", 1]]},
	"storage": {"label": "Storage (barrels, crates)", "textures": {"floor": "planks", "wall": "plaster"},
		"inside": [["barrel", 2], ["crate", 2], ["chest", 1], ["cupboard", 1], ["table", 1]]},
	"village": {"label": "Village (homes)", "textures": {"floor": "planks", "wall": "plaster", "ground": "grass", "path": "dirt"},
		"walls": [["kit:plaster.stone.cross.on.flat.wood.1.wideflat.open.post.on", 2],
			["kit:plaster.brick.braces.on.round.wood.2.wideround.closed.post.on", 2],
			["kit:plaster.uneven.posts.on.inset.wood.4.thinround.mixed.widepost.on", 2],
			["kit:uneven.stone.posts.on.round.stone.1.wideround.none.stone.on", 1],
			["kit:brick.stone.none.on.flat.stone.2.wideflat.open.widestone.on", 1],
			["kit:redbrick.stone.none.on.round.wood.8.thinround.mixed.stone.on", 1]],
		"inside": [["table", 1], ["chair", 2], ["bed", 1], ["chest", 1], ["cupboard", 1], ["barrel", 1], ["crate", 1],
			["bookshelf", 1], ["rug", 1], ["candles", 1], ["stool", 1]],
		"living": [["table", 1], ["cupboard", 1], ["cauldron", 1], ["bookcase", 1], ["bench", 1], ["barrel", 1], ["rug", 1], ["chest", 1], ["stool", 1]],
		"bedroom": [["bed", 1], ["nightstand", 1], ["chest", 1], ["cupboard", 1], ["rug", 1], ["bookcase", 1], ["stool", 1]],
		"storeroom": [["barrel", 3], ["crate", 3], ["workbench", 1], ["sacks", 3], ["cupboard", 1], ["rack", 1]]},
	"wilds": {"label": "Wilderness (forest, rocks)", "textures": {"ground": [["grass", 3.0], ["moss", 1.0]], "path": "dirt"},
		"inside": [["rock", 1], ["mushrooms", 1], ["stump", 1]],
		"woods": [["green_tree", 3], ["pine", 2]],
		"outside": [["grass", 5], ["flowers", 3], ["bush", 2], ["green_tree", 1], ["rock", 1]]},
	"autumn": {"label": "Autumn woods", "textures": {"ground": [["grass", 3.0], ["leaves", 1.0]], "path": "dirt"},
		"inside": [["rock", 1], ["mushrooms", 1], ["stump", 1]],
		"woods": [["autumn_tree", 4], ["pine", 1]],
		"undergrowth": [["bush", 2], ["fern", 2], ["grass", 2], ["mushrooms", 2], ["stump", 1]],
		"outside": [["grass", 5], ["bush", 2], ["autumn_tree", 1], ["rock", 1]]},
	"blight": {"label": "Dead land (bare trees, stones)", "textures": {"ground": [["dirt", 2.0], ["moss", 1.0]], "path": "mud", "woods": "mud", "shore": "mud"},
		"inside": [["rock", 1], ["mushrooms", 1], ["stump", 1]],
		"woods": [["dead_tree", 1]],
		"undergrowth": [["stump", 3], ["mushrooms", 2], ["rock", 2], ["pebble", 1]],
		"shore": [["pebble", 2], ["stump", 1]],
		"outside": [["stump", 2], ["rock", 2], ["pebble", 2], ["dead_tree", 1]]},
}

static var _user = null        # the DM's file, cleaned: {roles, themes, lights}
static var _resolved := {}     # entry name -> {"k": [kinds], "w": [how often each], "even": all the same}
static var _items := {}        # role id -> everything in it
static var _here := {}         # kinds in the libraries on this computer
static var _listening := false # to changes of the tags
static var save_failed := false
static var _lit := {}          # model kind -> light ([] = none)


# Forget everything read and resolved.
static func reread() -> void:
	_user = null
	_here = {}
	_lit = {}
	forget_items()


# Forget only which objects are in which list (the tags changed).
static func forget_items() -> void:
	_resolved = {}
	_items = {}


# ---------------- Lookups ----------------

static func role(name: String) -> Dictionary:
	return entry("roles", name)


static func role_names() -> Array:
	return _ids("roles")


static func theme_names() -> Array:
	return _ids("themes")


static func has_role(name: String) -> bool:
	return not entry("roles", name).is_empty()


static func has_theme(name: String) -> bool:
	return not entry("themes", name).is_empty()


# The id of the theme with this id or label ("" = none).
static func find_theme(text: String) -> String:
	if has_theme(text):
		return text
	for id in theme_names():
		if label("themes", id).to_lower() == text.strip_edges().to_lower():
			return id
	return ""


# what: "roles" or "themes".
static func label(what: String, id: String) -> String:
	var t := str(entry(what, id).get("label", ""))
	return t if t != "" else id.capitalize()


static func is_shipped(what: String, id: String) -> bool:
	return _shipped(what).has(id)


# A shipped one the GM changed.
static func is_changed(what: String, id: String) -> bool:
	return is_shipped(what, id) and _user_data()[what].has(id)


# Shipped ones the GM deleted.
static func gone(what: String) -> Array:
	return (_user_data()["gone"][what] as Array).filter(func(id): return is_shipped(what, id))


static func _shipped(what: String) -> Dictionary:
	return ROLES if what == "roles" else THEMES


static func entry(what: String, id: String) -> Dictionary:
	var u: Dictionary = _user_data()[what]
	if u.has(id):
		return u[id]
	return {} if _user_data()["gone"][what].has(id) else _shipped(what).get(id, {})


static func _ids(what: String) -> Array:
	var out: Array = _shipped(what).keys()
	for n in _user_data()[what]:
		if not out.has(n):
			out.append(n)
	return out.filter(func(n): return not entry(what, n).is_empty())


# A theme with every slot, texture and number filled in (a copy). Slots it leaves
# out: "house" and "cave" are the same as "inside", the others DEFAULT_SLOTS.
# An unknown theme places nothing.
static func theme(name: String) -> Dictionary:
	var t := entry("themes", name)
	var out := t.duplicate(true)
	out["label"] = label("themes", name)
	for s in SLOTS:
		if not out.get(s) is Array:
			out[s] = [] if t.is_empty() else (out[FOLLOWS[s]] if FOLLOWS.has(s) else DEFAULT_SLOTS[s] as Array).duplicate(true)
	var tex := TEXTURES.duplicate()
	tex.merge(t.get("textures", {}), true)
	out["textures"] = tex
	var p := PARAMS.duplicate(true)
	p.merge(t.get("params", {}), true)
	out["params"] = p
	return out


# A theme's number (its own, else the built-in default, else 0).
static func num(th: Dictionary, key: String) -> float:
	var v = (th.get("params", {}) as Dictionary).get(key)
	if v is float or v is int:
		return float(v)
	v = PARAMS.get(key)
	return float(v) if v is float or v is int else 0.0


# A theme's [min, max] as a Vector2 (its own, else the built-in default, else 1-1).
static func span(th: Dictionary, key: String) -> Vector2:
	var v = (th.get("params", {}) as Dictionary).get(key)
	if not (v is Array and v.size() == 2 and _num(v[0]) and _num(v[1])):
		v = PARAMS.get(key)
	if v is Array and v.size() == 2:
		return Vector2(minf(v[0], v[1]), maxf(v[0], v[1]))
	return Vector2.ONE


# Every kind an entry can place; [] when there is none.
static func resolve(name: String) -> Array:
	return _choices(name)["k"]


static func _choices(name: String) -> Dictionary:
	if _resolved.has(name):
		return _resolved[name]
	var out := {"k": [], "w": [], "even": true}
	var kinds := []
	var weights := {}
	if name.begins_with("kind:"):
		kinds = [name.substr(5)]
	elif has_role(name):
		kinds = role_items(name)
		weights = role(name).get("w", {})
	elif not _user_data()["gone"]["roles"].has(name):
		kinds = [name]  # a kind as it is
	for k in kinds:
		var w := float(weights.get(k, 1.0))
		if w > 0.0 and is_here(k):
			out["k"].append(k)
			out["w"].append(w)
			if w != out["w"][0]:
				out["even"] = false
	_resolved[name] = out
	return out


# True when a kind can be placed: a props.gd object or a model on this computer.
static func is_here(kind: String) -> bool:
	if Props.KINDS.has(kind):
		return true
	if _here.is_empty():
		for m in Models.list():
			_here[m["kind"]] = true
	return _here.has(kind) or (Models.is_kind(kind) and FileAccess.file_exists(Models.file_path(kind)))


# Everything in a list, in library order, also what is never picked (how often 0)
# and what is not on this computer.
static func role_items(name: String) -> Array:
	if _items.has(name):
		return _items[name]
	var r := role(name)
	var out := _matched(r)
	for k in r.get("off", []):
		out.erase(k)
	for k in r.get("kinds", []):
		if not out.has(k):
			out.append(k)
	if out.is_empty() and str(r.get("fallback", "")) != "":
		out = [str(r["fallback"])]
	_items[name] = out
	return out


# What a role's name parts and tags bring in.
static func _matched(r: Dictionary) -> Array:
	var any: Array = r.get("any", [])
	var none: Array = r.get("none", [])
	var srcs: Array = r.get("sources", [])
	var tagged := {}
	for id in r.get("tags", []):
		if not _listening:
			_listening = true
			AssetTags.shared().changed.connect(forget_items)
		tagged.merge(AssetTags.shared().members(id))
	var out := []
	if any.is_empty() and tagged.is_empty():
		return out
	for m in Models.list():
		var hit := tagged.has("o:" + str(m["kind"]))
		if not hit and not any.is_empty() and (srcs.is_empty() or srcs.has(str(m["source"]))):
			var low := str(m["name"]).to_lower()
			hit = _hit(low, any) and not _hit(low, none)
		if hit:
			out.append(m["kind"])
	for k in Props.KINDS:
		if tagged.has("o:" + str(k)):
			out.append(k)
	return out


# One kind from weighted entries [[name, weight], ...], or "" when none can be
# made. Same rng state = same pick.
static func pick(entries: Array, rng: RandomNumberGenerator) -> String:
	var e := _pick_entry(entries, rng, func(x): return not resolve(str(x[0])).is_empty())
	if e == "":
		return ""
	var c := _choices(e)
	if c["even"]:
		return str(c["k"][rng.randi_range(0, c["k"].size() - 1)])
	return str(c["k"][rng.rand_weighted(PackedFloat32Array(c["w"]))])


# Every object a theme can place.
static func kinds_in(theme_id: String) -> Array:
	var out := {}
	var th := theme(theme_id)
	for slot in SLOTS:
		if slot != "walls":
			for e in th[slot]:
				for kind in resolve(str(e[0])):
					out[kind] = true
	return out.keys()


# The same for wall styles, which are used as they are.
static func pick_wall(entries: Array, rng: RandomNumberGenerator) -> String:
	var out := _pick_entry(entries, rng, func(_x): return true)
	if out != "":
		rng.randi_range(0, 0)  # (keeps every older layout number's map as it was)
	return out


# Which of the entries: a list's id or "kind:<object>", or "".
static func pick_entry(entries: Array, rng: RandomNumberGenerator) -> String:
	return _pick_entry(entries, rng, func(x): return not resolve(str(x[0])).is_empty())


# A list can be for some grounds only ("on", a mask as in paint_mask.gd).
static func has_grounds(id: String) -> bool:
	return has_role(id) and not (role(id).get("on", {}) as Dictionary).is_empty()


# May what is in this list (or a single object) stand on this texture?
static func fits(id: String, texture: String) -> bool:
	return not has_grounds(id) or PaintMask.allows(role(id)["on"], texture)


static func set_grounds(id: String, mask: Dictionary) -> void:
	_own("roles", id)["on"] = mask.duplicate(true)
	_touch()


static func _pick_entry(entries: Array, rng: RandomNumberGenerator, usable: Callable) -> String:
	var can := entries.filter(func(e): return _weight(e) > 0.0 and usable.call(e))
	var total := 0.0
	for e in can:
		total += _weight(e)
	if total <= 0.0:
		return ""
	var left := rng.randf() * total
	for e in can:
		left -= _weight(e)
		if left <= 0.0:
			return str(e[0])
	return str(can[-1][0])


# ---------------- Objects that give light ----------------
# A light: [bright radius, dim radius, "rrggbb", height at size 1, brightness in
# percent], or [] = the object gives none.

# What an object gives on the GM's computer: set by hand, else as it came.
static func light_of(kind: String) -> Array:
	var g: Dictionary = _user_data()["glow"]
	if g.has(kind):
		return g[kind]
	var l := _light_by_name(kind, _user["lights"])
	return l if not l.is_empty() else shipped_light(kind)


# Whether this computer's user set it (then it counts in every scene they open).
static func has_own_light(kind: String) -> bool:
	return _user_data()["glow"].has(kind) or not _light_by_name(kind, _user["lights"]).is_empty()


# The same on every computer: props.gd "light", or a model's name (LIGHTS).
static func shipped_light(kind: String) -> Array:
	if Props.KINDS.has(kind):
		return clean_glow(Props.KINDS[kind].get("light", []))
	if not _lit.has(kind):
		_lit[kind] = _light_by_name(kind, LIGHTS)
	return _lit[kind]


static func _light_by_name(kind: String, lights: Array) -> Array:
	if lights.is_empty() or not Models.is_kind(kind) or Models.Pic.is_pic(kind):
		return []
	var low := kind.get_file().get_basename().to_lower()
	for l in lights:
		if _hit(low, l["any"]) and not _hit(low, l["none"]):
			return clean_glow([l["light"][0], l["light"][1], l["light"][2], snappedf(Models.height(kind) * float(l.get("at", 1.0)), 0.01)])
	return []


# Every object that gives light.
static func lit_kinds() -> Array:
	var all := Props.KINDS.keys()
	all.append_array(Models.list().map(func(m): return m["kind"]))
	return all.filter(func(k): return not light_of(k).is_empty())


# lights: {kind: light, [] = none}.
static func set_lights(lights: Dictionary) -> void:
	for k in lights:
		_user_data()["glow"][k] = clean_glow(lights[k])
	_save()


# What players must be told, because it differs from what their game would do:
# [[kind, bright, dim, colour, height, brightness], ...], [kind] = no light.
# of: (kind) -> its light. Built-in objects always count: scripts may place them.
static func lights_to_data(kinds: Array, of: Callable) -> Array:
	var seen := {}
	for k in Props.KINDS.keys() + kinds:
		seen[k] = true
	var out := []
	for k in seen:
		var l: Array = of.call(k)
		if l != shipped_light(k):
			out.append([k] + l)
	return out


# {kind: light} from scene data.
static func lights_from_data(list) -> Dictionary:
	var out := {}
	for e in list if list is Array else []:
		if e is Array and not e.is_empty() and e[0] is String and (e.size() == 1 or not clean_glow(e.slice(1)).is_empty()):
			out[e[0]] = clean_glow(e.slice(1))
	return out


static func clean_glow(l) -> Array:
	if not l is Array or l.size() < 4 or not (_num(l[0]) and _num(l[1]) and l[2] is String and _num(l[3])):
		return []
	var b := maxf(float(l[0]), 0.0)
	return [b, maxf(float(l[1]), b), str(l[2]), float(l[3]), maxf(float(l[4]), 0.0) if l.size() > 4 and _num(l[4]) else 100.0]


# ---------------- Changes (saved at once) ----------------

# what: "roles" or "themes". Returns the new one's id.
static func create(what: String, name: String) -> String:
	var d := {"label": name}
	if what == "themes":
		for s in SLOTS:
			d[s] = []  # empty, not the default things
		return _add(what, clean_theme(d))
	return _add(what, clean_role(d))


static func copy(what: String, id: String) -> String:
	var d := _editable(what, id).duplicate(true)
	d["label"] = label(what, id) + " copy"
	return _add(what, d)


static func _add(what: String, d: Dictionary) -> String:
	var id := ""
	while id == "" or _user_data()[what].has(id):
		id = ("list-%08x" if what == "roles" else "style-%08x") % (randi() & 0xffffffff)
	_user[what][id] = d
	_touch()
	return id


# A shipped one can be brought back (restore); one of the GM's own is gone for good.
static func delete(what: String, id: String) -> void:
	_user_data()[what].erase(id)
	if is_shipped(what, id):
		if not _user["gone"][what].has(id):
			_user["gone"][what].append(id)
	elif what == "roles":
		for t in _user["themes"].values():
			for s in SLOTS:
				if t.get(s) is Array:
					t[s] = t[s].filter(func(e): return e[0] != id)
	_touch()


# A shipped one as it came: undoes the GM's changes and deleting it.
static func restore(what: String, id: String) -> void:
	_user_data()[what].erase(id)
	_user["gone"][what].erase(id)
	_touch()


static func rename(what: String, id: String, name: String) -> void:
	_own(what, id)["label"] = name
	_save()


# key: "tags", "any" or "none".
static func set_role(id: String, key: String, value: Array) -> void:
	_own("roles", id)[key] = value.duplicate()
	_touch()


static func add_items(id: String, kinds: Array) -> void:
	var r := _own("roles", id)
	var by_rule := _matched(r)
	for k in kinds:
		r["off"].erase(k)
		if not by_rule.has(k) and not r["kinds"].has(k):
			r["kinds"].append(k)
	_touch()


# Taken out by hand: they stay out, whatever the tags and name parts say.
static func remove_items(id: String, kinds: Array) -> void:
	var r := _own("roles", id)
	var by_rule := _matched(r)
	for k in kinds:
		r["kinds"].erase(k)
		r["w"].erase(k)
		if by_rule.has(k) and not r["off"].has(k):
			r["off"].append(k)
	_touch()


static func set_often(id: String, kinds: Array, w: float) -> void:
	var r := _own("roles", id)
	for k in kinds:
		if w == 1.0:
			r["w"].erase(k)
		else:
			r["w"][k] = maxf(w, 0.0)
	_touch()


# entries null: "house" and "cave" follow "inside" again.
static func set_slot(id: String, slot: String, entries) -> void:
	if entries is Array:
		_own("themes", id)[slot] = entries.duplicate(true)
	else:
		_own("themes", id).erase(slot)
	_touch()


static func set_param(id: String, key: String, value) -> void:
	_own("themes", id)["params"][key] = value
	_touch()


static func set_textures(id: String, tex: Dictionary) -> void:
	_own("themes", id)["textures"] = tex.duplicate(true)
	_touch()


# The GM's own version, made from the shipped one at the first change.
static func _own(what: String, id: String) -> Dictionary:
	if not _user_data()[what].has(id):
		_user[what][id] = _editable(what, id)
	elif what == "roles" and _user[what][id]["fallback"] != "":
		_user[what][id] = _editable(what, id)
	return _user[what][id]


# A full copy to change. A list's fallback becomes an ordinary object of it when
# it is in use, else it goes: an edited list holds exactly what it shows.
static func _editable(what: String, id: String) -> Dictionary:
	if what == "themes":
		return clean_theme(entry(what, id))
	var r := clean_role(entry(what, id))
	if r["fallback"] != "" and role_items(id) == [r["fallback"]]:
		r["kinds"] = [r["fallback"]]
	r["fallback"] = ""
	return r


static func _touch() -> void:
	forget_items()
	_save()


# Written beside the old file first, so a crash halfway never loses anything.
static func _save() -> void:
	var f := FileAccess.open(USER_FILE + ".new", FileAccess.WRITE)
	save_failed = true
	if f != null:
		f.store_string(JSON.stringify(_user, " "))
		var ok := f.get_error() == OK
		f.close()
		save_failed = not ok or DirAccess.rename_absolute(USER_FILE + ".new", USER_FILE) != OK
	if save_failed:
		push_warning("The clutter lists could not be saved to " + ProjectSettings.globalize_path(USER_FILE))


# ---------------- The GM's file ----------------

static func _user_data() -> Dictionary:
	if _user != null:
		return _user
	_user = {"roles": {}, "themes": {}, "lights": [], "glow": {}, "gone": {"roles": [], "themes": []}}
	if not FileAccess.file_exists(USER_FILE):
		return _user
	var d = JSON.parse_string(FileAccess.get_file_as_string(USER_FILE))
	if not d is Dictionary:
		# Unreadable: kept under another name, never overwritten.
		var aside := USER_FILE.get_basename() + "-unreadable-%d.json" % int(Time.get_unix_time_from_system())
		DirAccess.rename_absolute(USER_FILE, aside)
		push_warning("%s could not be read (kept as %s); the shipped clutter lists are used." % [USER_FILE, aside])
		return _user
	if d.get("roles") is Dictionary:
		for n in d["roles"]:
			if d["roles"][n] is Dictionary and str(n) != "":
				_user["roles"][str(n)] = clean_role(d["roles"][n])
	if d.get("themes") is Dictionary:
		for n in d["themes"]:
			if d["themes"][n] is Dictionary and str(n) != "":
				_user["themes"][str(n)] = clean_theme(d["themes"][n])
	if d.get("lights") is Array:
		for l in d["lights"]:
			var c := clean_light(l)
			if not c.is_empty():
				_user["lights"].append(c)
	if d.get("glow") is Dictionary:
		for k in d["glow"]:
			_user["glow"][str(k)] = clean_glow(d["glow"][k])
	if d.get("gone") is Dictionary:
		for what in _user["gone"]:
			_user["gone"][what] = _strs(d["gone"].get(what))
	return _user


static func clean_role(d: Dictionary) -> Dictionary:
	var w := {}
	if d.get("w") is Dictionary:
		for k in d["w"]:
			if _num(d["w"][k]) and float(d["w"][k]) >= 0.0:
				w[str(k)] = float(d["w"][k])
	return {"label": str(d.get("label", "")), "tags": _strs(d.get("tags")),
		"any": _strs(d.get("any")), "none": _strs(d.get("none")), "sources": _strs(d.get("sources")),
		"kinds": _strs(d.get("kinds")), "off": _strs(d.get("off")), "w": w, "on": _grounds(d.get("on")),
		"fallback": str(d["fallback"]) if d.get("fallback") is String else ""}


static func _grounds(v) -> Dictionary:
	if not v is Dictionary or not _num(v.get("m")) or not int(v["m"]) in [1, 2]:
		return {}
	return {"m": int(v["m"]), "t": _strs(v.get("t"))}


static func clean_theme(d: Dictionary) -> Dictionary:
	var out := {"label": str(d.get("label", ""))}
	var tex := {}
	if d.get("textures") is Dictionary:
		for k in TEXTURE_KEYS:
			var t = d["textures"].get(k)
			if t is Array or (t is String and (t != "" or k in ["face", "base", "steep", "shore", "woods"])):
				tex[k] = t
	out["textures"] = tex
	for s in SLOTS:
		if not d.get(s) is Array:
			continue
		var list := []
		for e in d[s]:
			if e is Array and e.size() >= 2 and e[0] is String and e[0] != "" and _num(e[1]) and float(e[1]) >= 0.0:
				list.append([e[0], float(e[1])])
		out[s] = list
	var p := {}
	if d.get("params") is Dictionary:
		for k in d["params"]:
			var v = d["params"][k]
			if _num(v):
				p[str(k)] = float(v)
			elif v is Array and v.size() == 2 and _num(v[0]) and _num(v[1]):
				p[str(k)] = [minf(v[0], v[1]), maxf(v[0], v[1])]
	out["params"] = p
	return out


static func clean_light(l) -> Dictionary:
	if not l is Dictionary or not l.get("light") is Array or l["light"].size() < 3:
		return {}
	var li: Array = l["light"]
	if not _num(li[0]) or not _num(li[1]) or not li[2] is String:
		return {}
	var any := _strs(l.get("any"))
	if any.is_empty():
		return {}
	return {"any": any, "none": _strs(l.get("none")), "light": [float(li[0]), float(li[1]), li[2]],
		"at": float(l["at"]) if _num(l.get("at")) else 1.0}


# ---------------- Helpers ----------------

static func _hit(low: String, parts: Array) -> bool:
	for p in parts:
		var s := str(p).to_lower()
		if s != "" and low.contains(s):
			return true
	return false


static func _weight(e) -> float:
	return float(e[1]) if e is Array and e.size() >= 2 and _num(e[1]) else 0.0


static func _num(v) -> bool:
	return v is float or v is int


static func _strs(v) -> Array:
	var out := []
	if v is Array:
		for s in v:
			if s is String and s != "":
				out.append(s)
	return out
