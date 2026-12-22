extends RefCounted
# What the map generator places, as data.
#
# A role ("tree", "barrel", ...) is every library model whose file name matches
# its patterns, found at runtime in Models.list() (bundled and external alike,
# so the DM's own imported assets count), plus its fixed kinds; when nothing
# matches, its fallback (a props.gd kind). An unknown name is used as a kind
# as it is ("asset:..." model or props.gd object).
# A theme says which roles go where, with weights, and carries its textures
# and numbers. Lights: library models whose names match give light.
#
# The DM's own roles, themes and lights live in USER_FILE, laid over the
# built-in ones (same name replaces):
#   {"roles": {name: role}, "themes": {name: theme}, "lights": [light, ...]}
#   role:  {"any": [name parts], "none": [name parts], "sources": [packs; empty = all],
#           "kinds": [kinds always in], "fallback": props kind or ""}
#          Name parts match anywhere in the file name, case ignored.
#   theme: {"label": text, "textures": {floor, wall, ground, path},
#           <slot>: [[entry, weight], ...], "params": {name: number or [min, max]}}
#   light: {"any": [...], "none": [...], "light": [bright, dim, "rrggbb"], "at": share of model height}

const Models := preload("res://models.gd")
const USER_FILE := "user://generator_themes.json"

# Where things go: inside rooms, scattered outside, by each house, around the
# square, in the square's middle, lights on houses, fence pieces round yards.
# walls: wall styles for houses (kit codes "kit:..." from models.gd, or plain style names).
const SLOTS := ["inside", "outside", "yard", "plaza", "center", "lights", "fence", "walls"]
const TEXTURE_KEYS := ["floor", "wall", "ground", "path"]

const ROLES := {
	# Outside
	"tree": {"any": ["tree_", "birch_", "willow_"], "none": ["pine", "palm", "dead", "snow", "autumn", "stump"], "fallback": "tree_gen"},
	"pine": {"any": ["pine"], "none": ["snow", "autumn", "dead"], "fallback": "pine"},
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
	# Crypts, ruins
	"coffin": {"any": ["coffin"], "none": [], "fallback": "coffin"},
	"gravestone": {"any": ["gravestone"], "none": [], "fallback": "gravestone"},
	"pillar": {"any": [], "none": [], "fallback": "pillar"},
	"altar": {"any": ["altar"], "none": [], "fallback": "altar"},
	"statue": {"any": ["statue"], "none": [], "fallback": "statue"},
}

# Copied from the props.gd objects these models look like.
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
	"inside_size": [0.85, 1.1],
	"outside_size": [0.7, 1.4],
	"yard_size": [0.85, 1.1],
	"plaza_size": [0.9, 1.1],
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
			["bookshelf", 1], ["rug", 1], ["candles", 1], ["stool", 1]]},
}

static var _user = null        # the DM's file, cleaned: {roles, themes, lights}
static var _resolved := {}     # entry name -> [kinds]
static var _lit := {}          # model kind -> light ([] = none)


# Forget everything read and resolved (after the DM edits themes or imports models).
static func reload() -> void:
	_user = null
	_resolved = {}
	_lit = {}


# ---------------- Lookups ----------------

static func role(name: String) -> Dictionary:
	var u: Dictionary = _user_data()["roles"]
	if u.has(name):
		return u[name]
	return ROLES.get(name, {})


static func role_names() -> Array:
	var out: Array = ROLES.keys()
	for n in _user_data()["roles"]:
		if not out.has(n):
			out.append(n)
	return out


static func theme_names() -> Array:
	var out: Array = THEMES.keys()
	for n in _user_data()["themes"]:
		if not out.has(n):
			out.append(n)
	return out


static func has_theme(name: String) -> bool:
	return THEMES.has(name) or _user_data()["themes"].has(name)


# A theme with every slot, texture and number filled in (a copy).
static func theme(name: String) -> Dictionary:
	var u: Dictionary = _user_data()["themes"]
	var t: Dictionary = u[name] if u.has(name) else THEMES.get(name, {})
	var out := t.duplicate(true)
	out["label"] = str(t.get("label", "")) if str(t.get("label", "")) != "" else name
	for s in SLOTS:
		if not out.get(s) is Array:
			out[s] = (DEFAULT_SLOTS[s] as Array).duplicate(true)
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


# Every kind an entry stands for (role, "asset:..." kind or props kind), in
# library order; [] when a role has no match and no fallback.
static func resolve(name: String) -> Array:
	if _resolved.has(name):
		return _resolved[name]
	var out := []
	var r := role(name)
	if Models.is_kind(name) or r.is_empty():
		out = [name]
	else:
		var any: Array = r.get("any", [])
		var none: Array = r.get("none", [])
		var srcs: Array = r.get("sources", [])
		if not any.is_empty():
			for m in Models.list():
				if not srcs.is_empty() and not srcs.has(str(m["source"])):
					continue
				var low := str(m["name"]).to_lower()
				if _hit(low, any) and not _hit(low, none):
					out.append(m["kind"])
		for k in r.get("kinds", []):
			if not out.has(k):
				out.append(k)
		if out.is_empty() and str(r.get("fallback", "")) != "":
			out = [str(r["fallback"])]
	_resolved[name] = out
	return out


# One kind from weighted entries [[name, weight], ...], or "" when none can be
# made. Same rng state = same pick.
static func pick(entries: Array, rng: RandomNumberGenerator) -> String:
	var total := 0.0
	for e in entries:
		if _weight(e) > 0.0 and not resolve(str(e[0])).is_empty():
			total += _weight(e)
	if total <= 0.0:
		return ""
	var left := rng.randf() * total
	var chosen: Array = []
	for e in entries:
		if _weight(e) <= 0.0 or resolve(str(e[0])).is_empty():
			continue
		chosen = resolve(str(e[0]))
		left -= _weight(e)
		if left <= 0.0:
			break
	return str(chosen[rng.randi_range(0, chosen.size() - 1)])


# [bright, dim, colour, height] for a library model whose name matches a
# light, else []. Height is where the light sits, at size 1.
static func light_for(kind: String) -> Array:
	if _lit.has(kind):
		return _lit[kind]
	var out := []
	if Models.is_kind(kind):
		var low := kind.get_file().get_basename().to_lower()
		for l in lights():
			if _hit(low, l["any"]) and not _hit(low, l["none"]):
				out = [float(l["light"][0]), float(l["light"][1]), str(l["light"][2]),
					Models.height(kind) * float(l.get("at", 1.0))]
				break
	_lit[kind] = out
	return out


# The DM's lights first (they win), then the built-in ones.
static func lights() -> Array:
	var out: Array = (_user_data()["lights"] as Array).duplicate()
	out.append_array(LIGHTS)
	return out


# ---------------- The DM's file ----------------

static func _user_data() -> Dictionary:
	if _user != null:
		return _user
	_user = {"roles": {}, "themes": {}, "lights": []}
	if not FileAccess.file_exists(USER_FILE):
		return _user
	var d = JSON.parse_string(FileAccess.get_file_as_string(USER_FILE))
	if not d is Dictionary:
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
	return _user


static func clean_role(d: Dictionary) -> Dictionary:
	return {"any": _strs(d.get("any")), "none": _strs(d.get("none")), "sources": _strs(d.get("sources")),
		"kinds": _strs(d.get("kinds")), "fallback": str(d["fallback"]) if d.get("fallback") is String else ""}


static func clean_theme(d: Dictionary) -> Dictionary:
	var out := {"label": str(d.get("label", "")).left(60)}
	var tex := {}
	if d.get("textures") is Dictionary:
		for k in TEXTURE_KEYS:
			if d["textures"].get(k) is String and d["textures"][k] != "":
				tex[k] = d["textures"][k]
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
