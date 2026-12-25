extends RefCounted
# A scene file in the making: short words for what the five scenes of this campaign are made of.
# Lengths are in squares (1.5 m), like in the scene file; K = one section of the village kit (2 m).

const Models := preload("res://models.gd")
const Houses := preload("res://house_gen.gd")
const Gen := preload("res://dungeon_gen.gd")

const K := 4.0 / 3.0
const H := 2.1                  # one row of kit wall
const PROPS := "asset:bundled/clutter/fantasy-props-megakit/"
const KIT := "asset:bundled/clutter/medieval-village-megakit/"
const NATURE := "asset:bundled/clutter/stylized-nature-megakit/"
const RPG := "asset:bundled/clutter/ultimate-rpg-items-pack-aug-2019/"
const WEAPONS := "asset:bundled/clutter/medieval-weapons-pack/"
const OLD := "asset:bundled/clutter/ultimate-nature-pack-jun-2019/"
const TREES := "asset:bundled/clutter/textured-stylized-trees-may-2020/"
const FOOD := "asset:bundled/clutter/ultimate-food-pack-oct-2019/"

var s := {"format": 1, "textures": [], "rooms": [], "lines": [], "doors": [], "windows": [], "pieces": [], "ramps": [], "grounds": [],
		"props": [], "effects": [], "lights": [], "sounds": [], "stickers": []}
var logic := {"triggers": [], "checkpoints": []}
var creatures := []
var loot := []
var rng := RandomNumberGenerator.new()
var uid := 1
var ter = null                  # client/terrain.gd: hills, if the scene has any


func _init(seed_ := 1) -> void:
	rng.seed = seed_


# Hills: height(x, z) is asked for every point of the area.
func hills(area: Rect2, height: Callable, cell := 1.0) -> void:
	ter = load("res://terrain.gd").new()
	ter.setup(area, cell)
	for j in ter.h:
		for i in ter.w:
			if i > 0 and j > 0 and i < ter.w - 1 and j < ter.h - 1:
				ter.heights[j * ter.w + i] = snappedf(maxf(height.call(ter.origin.x + i * cell, ter.origin.y + j * cell), 0.0), 0.001)
	ter._changed()
	s["terrain"] = ter.to_data()


# How high the ground is there.
func land(x: float, z: float) -> float:
	return 0.0 if ter == null else snappedf(ter.height_at(x, z), 0.01)


# ---------------- Looks ----------------

# A texture's place in the palette. "Brick_11" = of the horror pack, "file:..." or a built-in name as they are.
func tex(id: String, scale := 1.0, tint := "ffffff") -> int:
	if RegEx.create_from_string("^[A-Z][a-z]+_\\d\\d$").search(id) != null:
		id = "file:sbs-horror-texture-pack-512x512/Horror_%s-512x512.png" % id
	var t := {"t": id, "s": scale, "r": 0, "c": tint}
	for i in s["textures"].size():
		if s["textures"][i] == t:
			return i
	s["textures"].append(t)
	return s["textures"].size() - 1


static func kit(o := {}) -> String:
	return Models.kit_code(o)


# ---------------- Walls and floors ----------------

static func box(x0: float, z0: float, x1: float, z1: float) -> Array:
	return [[r(x0), r(z0)], [r(x1), r(z0)], [r(x1), r(z1)], [r(x0), r(z1)]]


static func r(v: float) -> float:
	return snappedf(v, 0.01)


func room(p: Array, floor_: int, style: String, more := {}) -> Dictionary:
	var o := {"p": p, "cut": 0, "roof": 1, "f": floor_, "w": -1, "r": -1, "h": H, "b": [0, 1], "g": 0, "y": 0.0, "st": style}
	o.merge(more, true)
	s["rooms"].append(o)
	return o


func line(a: Array, b: Array, style: String, more := {}) -> void:
	var o := {"a": [r(a[0]), r(a[1])], "b": [r(b[0]), r(b[1])], "h": H, "w": -1, "bump": [0, 1], "g": 0, "y": 0.0, "st": style}
	o.merge(more, true)
	s["lines"].append(o)


# kind: 0 opening, 1 door, 2 hidden.
func door(x: float, z: float, kind := 1, name := "", locked := 0, y := 0.0) -> void:
	s["doors"].append([r(x), r(z), kind, locked, name, y])


func window(x: float, z: float, style := "thinround.none", y := 0.0) -> void:
	s["windows"].append([r(x), r(z), y, style])


func ground(p: Array, t: int, out := 1, holes := []) -> void:
	var g := {"p": p, "f": t, "y": 0.0, "u": out}
	if not holes.is_empty():
		g["h"] = holes
	s["grounds"].append(g)


# A band along a line of points: paths.
static func band(pts: Array, wide: float) -> Array:
	var l := PackedVector2Array(pts.map(func(q): return Vector2(q[0], q[1])))
	return Gen._arr(Gen._band(Gen._smooth(l), wide / 2.0, 200))


static func ring(x: float, z: float, rad: float, n := 24, rough := 0.0, seed_ := 1) -> Array:
	var g := RandomNumberGenerator.new()
	g.seed = seed_
	var out := []
	for i in n:
		var a := TAU * i / n
		var q := rad * (1.0 + g.randf_range(-rough, rough))
		out.append([r(x + cos(a) * q), r(z + sin(a) * q)])
	return out


# ---------------- Objects ----------------

# more: y (storey), up (above its floor), name, block 0/1, tx / tz (tilt), tall (stretch), i (texture), seed, far, g (1 = level, 2 = tilted, -1 = on the ground).
func prop(kind: String, x: float, z: float, turn := 0.0, size := 1.0, more := {}) -> Array:
	var p := [kind, snappedf(x, 0.001), snappedf(z, 0.001), snappedf(wrapf(turn, -PI, PI), 0.0001), size, more.get("i", -1), more.get("group", 0), more.get("seed", -1),
			more.get("y", 0.0 if ter == null else -1.0), more.get("name", ""), more.get("block", -1), snappedf(more.get("up", 0.0), 0.001), more.get("tx", 0.0), more.get("tz", 0.0)]
	if more.has("tall") or more.has("far") or more.has("g"):
		p.append_array([uid, 0, "", more.get("tall", 1), more.get("far", 0)])
		uid += 1
		if more.has("g"):
			p.append_array([0, 0, more["g"]])
	s["props"].append(p)
	return p


# How high a model is at size 1 (to put things on it).
static func top(kind: String, size := 1.0) -> float:
	return Models.height(kind) * size if Models.is_kind(kind) else 0.5 * size


# Something on something else.
func on(kind: String, under: Array, size := 1.0, turn := 0.0, dx := 0.0, dz := 0.0, more := {}) -> Array:
	var o := {"up": float(under[11]) + top(under[0], under[4]) , "y": under[8], "block": 0}
	o.merge(more, true)
	return prop(kind, under[1] + dx, under[2] + dz, turn, size, o)


# A piece of the kit placed by its own zero point (up in metres), as the Generator does.
func site(x := 0.0, z := 0.0, t := 0, base := 0.0) -> Houses.Site:
	var q := Houses.Site.new()
	q.scene = s
	q.o = {"roofs": true}
	q.c = Vector2(x, z)
	q.t = t
	q.base = base
	q.h = H
	q.k = 1.0
	q.rng = rng
	return q


# A tiled roof (w x l metres) with its gables, its lower edge `rows` rows up.
func roof(x: float, z: float, w: int, l: int, quarter := 0, rows := 1, base := 0.0) -> void:
	var q := site(x, z, quarter, base)
	Houses._gable(q, rows, w, l, Vector2.ZERO, 0.0, l * Models.UNIT / 2.0, -Houses.ROOF_SINK)


# Objects of these kinds strewn over a ring area: spots(x, z) says whether one may stand there.
func strew(kinds: Array, count: int, area: Rect2, apart: float, spot: Callable, sizes := [0.85, 1.2], more := {}) -> int:
	var had := []
	var n := 0
	for i in count * 30:
		if n >= count:
			break
		var q := Vector2(rng.randf_range(area.position.x, area.end.x), rng.randf_range(area.position.y, area.end.y))
		if not spot.call(q) or had.any(func(o): return o.distance_to(q) < apart):
			continue
		had.append(q)
		n += 1
		prop(kinds[rng.randi_range(0, kinds.size() - 1)], q.x, q.y, rng.randf_range(-PI, PI), snappedf(rng.randf_range(sizes[0], sizes[1]), 0.01), more)
	return n


func light(x: float, z: float, b: float, d: float, colour := "ffb060", y := 0.0, more := {}) -> void:
	var o := {"x": r(x), "z": r(z), "y": r(maxf(y, 0.0) + land(x, z)), "h": 1.5 + minf(y, 0.0), "b": b, "d": d, "c": colour}
	o.merge(more, true)
	s["lights"].append(o)


func sound(x: float, z: float, what: String, reach: float, vol := 0.6) -> void:
	s["sounds"].append({"x": r(x), "z": r(z), "y": land(x, z), "s": what, "r": reach, "v": vol})


# Lies on a floor; on a wall with n = the way the wall faces.
func sticker(t: String, p: Array, w: float, h: float, turn := 0.0, n := [0, 1, 0], more := {}) -> void:
	var i := tex(t)
	if n[1] == 1:
		p = [p[0], p[1] + land(p[0], p[2]), p[2]]
	var o := {"t": s["textures"][i]["t"], "p": p, "n": n, "r": turn, "w": w, "h": h}
	o.merge(more, true)
	s["stickers"].append(o)


# ---------------- Rules ----------------

static func cells(x0: int, z0: int, x1: int, z1: int) -> Array:
	var out := []
	for x in range(x0, x1 + 1):
		for z in range(z0, z1 + 1):
			out.append([x, z])
	return out


func trigger(name: String, area: Array, script: String) -> void:
	logic["triggers"].append({"id": "t%d" % (logic["triggers"].size() + 1), "name": name, "cells": area, "script": script.dedent().strip_edges()})


func checkpoint(name: String, x: float, z: float, y := 0.0) -> void:
	logic["checkpoints"].append({"name": name, "x": x, "z": z, "y": y + land(x, z)})


# who = the key of an actor in the campaign's actors.json
func creature(who: String, x: float, z: float, rot := 0.0, more := {}) -> void:
	var o := {"actor": who, "x": r(x), "z": r(z), "rot": snappedf(rot, 0.01), "y": land(x, z)}
	o.merge(more, true)
	creatures.append(o)


func item(what: String, x: float, z: float, look := "chest", more := {}) -> void:
	var o := {"item": what, "x": r(x), "z": r(z), "y": land(x, z), "look": look}
	o.merge(more, true)
	loot.append(o)


func file(name: String) -> Dictionary:
	for k in s.keys():
		if s[k] is Array and s[k].is_empty():
			s.erase(k)
	return {"name": name, "scene": s, "logic": logic, "creatures": creatures, "loot": loot}


# Hidden doors far away from everything: open or shut, they are what a puzzle remembers.
func flags(names: Array) -> void:
	for i in names.size():
		var x := -200.0 - 4.0 * i
		line([x, -200], [x + 3, -200], "plain")
		s["pieces"].append({"a": [x, -200], "b": [x + 3, -200], "t": "invisible", "f": [-1, -1, -1, -1, -1, -1], "y": 0.0})
		door(x + 1.5, -200, 2, names[i])


# A second row of kit walls over a room, without a floor between them.
func upper(x0: float, z0: float, x1: float, z1: float, style: String, more := {}, y := H) -> void:
	var o := {"y": y}
	o.merge(more)
	room(box(x0, z0, x1, z1), -1, style, o)
	var g := 0.06
	var hole := box(x0 + g, z0 + g, x1 - g, z1 - g)
	s["rooms"].append({"p": hole, "cut": 1, "roof": 0, "f": -1, "w": -1, "r": -1, "h": H, "b": [0, 1], "g": 0, "y": y})
	for i in 4:
		s["pieces"].append({"a": hole[i], "b": hole[(i + 1) % 4], "t": "none", "f": [-1, -1, -1, -1, -1, -1], "y": y})


# An open fire: stones, burnt logs, flames. On whole squares, like the flames.
func fire(x: int, z: int, big := 1.0, bright := 2.6) -> void:
	for k in 9:
		var a := TAU * k / 9.0
		prop(NATURE + "Pebble_Round_%d.gltf" % (1 + k % 3), x + cos(a) * 0.42 * big, z + sin(a) * 0.42 * big, a * 2.0, 1.5 * big, {"block": 1 if k % 3 == 0 else 0, "i": tex("Stone_02", 1.0, "8a8078")})
	for k in 4:
		var a := TAU * k / 4.0 + 0.4
		prop(OLD + "WoodLog.obj", x + cos(a) * 0.14 * big, z + sin(a) * 0.14 * big, -a, 0.24 * big, {"block": 0, "tz": 0.25, "i": tex("bark", 1.0, "4a3a30")})
	effect(x, z, "fire")
	light(x, z, bright, 6.5, "ff9c4c", 0.0, {"h": 0.9})


func effect(x: float, z: float, kind: String, turn := 0.0) -> void:
	s["effects"].append([roundi(x), roundi(z), kind, turn])


# Goes on from a scene of the Generator.
func take(scene: Dictionary) -> void:
	for k in s:
		if not scene.has(k):
			scene[k] = s[k]
	s = scene
	if s.has("terrain"):
		ter = load("res://terrain.gd").new()
		ter.load_dict(s["terrain"])


# Shapes the hills further: how(point, height) gives the new height.
func shape(area: Rect2, how: Callable) -> void:
	ter.cover(area)
	load("res://village_gen.gd")._shape(ter, area, how)
	ter._changed()
	s["terrain"] = ter.to_data()
