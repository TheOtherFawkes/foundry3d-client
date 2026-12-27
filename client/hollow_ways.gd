extends RefCounted
# The floors creatures walk on in carved caves (carved_ways.gd) and in a 3D model that is the scene
# (model_ways.gd), numbered one after the other, for pathfind.gd.

const CarvedWays := preload("res://carved_ways.gd")
const ModelWays := preload("res://model_ways.gd")

var rock
var caves: CarvedWays
var model: ModelWays
var sheets: Array = []
var outlines: Array = []
var links: Array = []
var _hull := false             # there is a model


func _init(hollow) -> void:
	rock = hollow.rock
	caves = CarvedWays.new(hollow.rock)
	model = ModelWays.new(hollow.hull)


func update(tree: SceneTree) -> void:
	await caves.update(tree)
	await model.update(tree)
	sheets = caves.sheets + model.sheets
	outlines = caves.outlines + model.outlines
	var n := caves.sheets.size()
	links = caves.links + model.links.map(func(l): return [l[0], l[1] + n, l[2], l[3] + n if l[3] >= 0 else -1, l[4]])


func mouths(door_between: Callable) -> Array:
	return caves.mouths(door_between)


# A sheet of the model: its outlines are in by a body's width already.
func is_model(i: int) -> bool:
	return i >= caves.sheets.size()


func sheet_at(p: Vector2, y: float) -> int:
	var m := model.sheet_at(p, y)
	return m + caves.sheets.size() if m >= 0 else caves.sheet_at(p, y)


func floor_of(i: int, p: Vector2) -> float:
	return model.floor_of(i - caves.sheets.size(), p) if is_model(i) else caves.floor_of(i, p)


func blocked(y: float) -> Array:
	return caves.blocked(y) + model.blocked(y)


func block(tree: SceneTree, levels: Array) -> void:
	await caves.block(tree, levels)
