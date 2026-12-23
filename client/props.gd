extends RefCounted
# Low-poly objects the DM places in a scene: furniture, trees, rocks, plants.
# Each is a handful of boxes, cylinders and spheres (a table is five boxes);
# plants are crossed see-through pictures. Nothing to download.
#
# Every part uses one of two looks: "a" is the object's main texture (the DM can
# paint it), "b" is a fixed second texture (metal bands, cloth, leaves).
# Parts: [shape, size, position, slot, extra] where shape is
#   "box"    size = Vector3
#   "cyl"    size = Vector3(top radius, height, bottom radius)
#   "ball"   size = Vector3 (width, height, depth), few faces on purpose
#   "cross"  size = Vector2(width, height), extra = picture id
# and extra (optional, not for "cross") is a rotation in degrees (Vector3).
# solid = [half width, half depth] of the box that stops walking, or [] for none.
# Slot "glow" = a glowing flame (no texture). light = [bright radius, dim radius,
# colour, height]: with scene lighting on, the object gives light (scene_fx.gd).

const Tex := preload("res://textures.gd")
const Bumpy := preload("res://bumpy.gd")

const KINDS := {
	"table": {"label": "Table", "a": "wood", "b": "wood", "solid": [0.6, 0.4], "parts": [
		["box", Vector3(1.2, 0.08, 0.8), Vector3(0, 0.76, 0), "a"],
		["box", Vector3(0.08, 0.72, 0.08), Vector3(0.52, 0.36, 0.32), "a"],
		["box", Vector3(0.08, 0.72, 0.08), Vector3(-0.52, 0.36, 0.32), "a"],
		["box", Vector3(0.08, 0.72, 0.08), Vector3(0.52, 0.36, -0.32), "a"],
		["box", Vector3(0.08, 0.72, 0.08), Vector3(-0.52, 0.36, -0.32), "a"]]},
	"chair": {"label": "Chair", "a": "wood", "b": "wood", "solid": [], "parts": [
		["box", Vector3(0.45, 0.06, 0.45), Vector3(0, 0.45, 0), "a"],
		["box", Vector3(0.05, 0.45, 0.05), Vector3(0.19, 0.22, 0.19), "a"],
		["box", Vector3(0.05, 0.45, 0.05), Vector3(-0.19, 0.22, 0.19), "a"],
		["box", Vector3(0.05, 0.95, 0.05), Vector3(0.19, 0.47, -0.19), "a"],
		["box", Vector3(0.05, 0.95, 0.05), Vector3(-0.19, 0.47, -0.19), "a"],
		["box", Vector3(0.43, 0.3, 0.04), Vector3(0, 0.78, -0.19), "a"]]},
	"stool": {"label": "Stool", "a": "wood", "b": "wood", "solid": [], "parts": [
		["cyl", Vector3(0.2, 0.06, 0.2), Vector3(0, 0.5, 0), "a"],
		["box", Vector3(0.05, 0.48, 0.05), Vector3(0.1, 0.24, 0.1), "a"],
		["box", Vector3(0.05, 0.48, 0.05), Vector3(-0.1, 0.24, 0.1), "a"],
		["box", Vector3(0.05, 0.48, 0.05), Vector3(0.1, 0.24, -0.1), "a"],
		["box", Vector3(0.05, 0.48, 0.05), Vector3(-0.1, 0.24, -0.1), "a"]]},
	"bench": {"label": "Bench", "a": "wood", "b": "wood", "solid": [0.7, 0.18], "parts": [
		["box", Vector3(1.4, 0.07, 0.35), Vector3(0, 0.45, 0), "a"],
		["box", Vector3(0.08, 0.42, 0.3), Vector3(0.58, 0.21, 0), "a"],
		["box", Vector3(0.08, 0.42, 0.3), Vector3(-0.58, 0.21, 0), "a"]]},
	"bed": {"label": "Bed", "a": "wood", "b": "cloth", "solid": [0.5, 1.0], "parts": [
		["box", Vector3(1.0, 0.3, 2.0), Vector3(0, 0.2, 0), "a"],
		["box", Vector3(0.92, 0.14, 1.85), Vector3(0, 0.42, 0.04), "b"],
		["box", Vector3(0.6, 0.1, 0.3), Vector3(0, 0.53, -0.7), "b"],
		["box", Vector3(1.0, 0.7, 0.08), Vector3(0, 0.35, -0.98), "a"]]},
	"chest": {"label": "Chest", "a": "wood", "b": "metal", "solid": [0.4, 0.25], "parts": [
		["box", Vector3(0.8, 0.45, 0.5), Vector3(0, 0.225, 0), "a"],
		["cyl", Vector3(0.25, 0.8, 0.25), Vector3(0, 0.45, 0), "a", Vector3(0, 0, 90)],
		["box", Vector3(0.06, 0.5, 0.52), Vector3(0.25, 0.25, 0), "b"],
		["box", Vector3(0.06, 0.5, 0.52), Vector3(-0.25, 0.25, 0), "b"],
		["box", Vector3(0.1, 0.12, 0.04), Vector3(0, 0.42, 0.26), "b"]]},
	"barrel": {"label": "Barrel", "a": "wood", "b": "metal", "solid": [0.32, 0.32], "parts": [
		["cyl", Vector3(0.33, 0.4, 0.33), Vector3(0, 0.4, 0), "a"],
		["cyl", Vector3(0.28, 0.2, 0.33), Vector3(0, 0.7, 0), "a"],
		["cyl", Vector3(0.33, 0.2, 0.28), Vector3(0, 0.1, 0), "a"],
		["cyl", Vector3(0.335, 0.04, 0.335), Vector3(0, 0.25, 0), "b"],
		["cyl", Vector3(0.335, 0.04, 0.335), Vector3(0, 0.55, 0), "b"]]},
	"crate": {"label": "Crate", "a": "planks", "b": "wood", "solid": [0.35, 0.35], "parts": [
		["box", Vector3(0.7, 0.7, 0.7), Vector3(0, 0.35, 0), "a"],
		["box", Vector3(0.74, 0.08, 0.74), Vector3(0, 0.66, 0), "b"],
		["box", Vector3(0.74, 0.08, 0.74), Vector3(0, 0.04, 0), "b"]]},
	"bookshelf": {"label": "Bookshelf", "a": "wood", "b": "cloth", "solid": [0.6, 0.2], "parts": [
		["box", Vector3(1.2, 2.0, 0.04), Vector3(0, 1.0, -0.18), "a"],
		["box", Vector3(0.05, 2.0, 0.4), Vector3(0.58, 1.0, 0), "a"],
		["box", Vector3(0.05, 2.0, 0.4), Vector3(-0.58, 1.0, 0), "a"],
		["box", Vector3(1.2, 0.05, 0.4), Vector3(0, 0.03, 0), "a"],
		["box", Vector3(1.2, 0.05, 0.4), Vector3(0, 0.5, 0), "a"],
		["box", Vector3(1.2, 0.05, 0.4), Vector3(0, 1.0, 0), "a"],
		["box", Vector3(1.2, 0.05, 0.4), Vector3(0, 1.5, 0), "a"],
		["box", Vector3(1.2, 0.05, 0.4), Vector3(0, 1.98, 0), "a"],
		["box", Vector3(1.0, 0.32, 0.28), Vector3(-0.05, 0.22, 0), "b"],
		["box", Vector3(0.8, 0.3, 0.28), Vector3(0.1, 0.68, 0), "b"],
		["box", Vector3(1.05, 0.34, 0.28), Vector3(0, 1.2, 0), "b"],
		["box", Vector3(0.6, 0.3, 0.28), Vector3(-0.2, 1.68, 0), "b"]]},
	"cupboard": {"label": "Cupboard", "a": "wood", "b": "metal", "solid": [0.5, 0.25], "parts": [
		["box", Vector3(1.0, 1.6, 0.5), Vector3(0, 0.8, 0), "a"],
		["box", Vector3(0.02, 1.4, 0.02), Vector3(0, 0.85, 0.255), "b"],
		["box", Vector3(0.04, 0.12, 0.04), Vector3(0.06, 0.9, 0.27), "b"],
		["box", Vector3(0.04, 0.12, 0.04), Vector3(-0.06, 0.9, 0.27), "b"]]},
	"door": {"label": "Door (closed)", "a": "planks", "b": "wood", "solid": [0.55, 0.08], "parts": [
		["box", Vector3(0.1, 2.0, 0.16), Vector3(0.5, 1.0, 0), "b"],
		["box", Vector3(0.1, 2.0, 0.16), Vector3(-0.5, 1.0, 0), "b"],
		["box", Vector3(1.1, 0.1, 0.16), Vector3(0, 1.95, 0), "b"],
		["box", Vector3(0.9, 1.9, 0.06), Vector3(0, 0.95, 0), "a"]]},
	"doorway": {"label": "Doorway (open)", "a": "wood", "b": "wood", "solid": [], "parts": [
		["box", Vector3(0.1, 2.0, 0.16), Vector3(0.5, 1.0, 0), "a"],
		["box", Vector3(0.1, 2.0, 0.16), Vector3(-0.5, 1.0, 0), "a"],
		["box", Vector3(1.1, 0.1, 0.16), Vector3(0, 1.95, 0), "a"]]},
	"pillar": {"label": "Pillar", "a": "stone", "b": "stone", "solid": [0.3, 0.3], "parts": [
		["box", Vector3(0.6, 0.15, 0.6), Vector3(0, 0.075, 0), "a"],
		["cyl", Vector3(0.2, 1.7, 0.23), Vector3(0, 1.0, 0), "a"],
		["box", Vector3(0.6, 0.15, 0.6), Vector3(0, 1.925, 0), "a"]]},
	"statue": {"label": "Statue", "a": "marble", "b": "marble", "solid": [0.35, 0.35], "parts": [
		["box", Vector3(0.7, 0.6, 0.7), Vector3(0, 0.3, 0), "a"],
		["cyl", Vector3(0.13, 1.0, 0.3), Vector3(0, 1.1, 0), "a"],
		["ball", Vector3(0.24, 0.28, 0.24), Vector3(0, 1.74, 0), "a"],
		["cyl", Vector3(0.06, 0.5, 0.07), Vector3(0.2, 1.35, 0.05), "a", Vector3(0, 0, -20)],
		["cyl", Vector3(0.06, 0.5, 0.07), Vector3(-0.2, 1.35, 0.05), "a", Vector3(0, 0, 20)]]},
	"altar": {"label": "Altar", "a": "stone", "b": "cloth", "solid": [0.8, 0.4], "parts": [
		["box", Vector3(1.4, 0.85, 0.7), Vector3(0, 0.425, 0), "a"],
		["box", Vector3(1.6, 0.1, 0.8), Vector3(0, 0.9, 0), "a"],
		["box", Vector3(0.5, 0.02, 0.82), Vector3(0, 0.96, 0), "b"],
		["box", Vector3(0.5, 0.5, 0.02), Vector3(0, 0.7, 0.41), "b"]]},
	"coffin": {"label": "Coffin", "a": "wood", "b": "metal", "solid": [0.32, 0.95], "parts": [
		["box", Vector3(0.6, 0.4, 1.9), Vector3(0, 0.2, 0), "a"],
		["box", Vector3(0.66, 0.06, 1.96), Vector3(0, 0.43, 0), "a"],
		["box", Vector3(0.06, 0.02, 0.5), Vector3(0, 0.47, -0.2), "b"],
		["box", Vector3(0.3, 0.02, 0.06), Vector3(0, 0.47, -0.3), "b"]]},
	"gravestone": {"label": "Gravestone", "a": "stone", "b": "dirt", "solid": [0.25, 0.08], "parts": [
		["box", Vector3(0.5, 0.7, 0.12), Vector3(0, 0.35, 0), "a"],
		["cyl", Vector3(0.25, 0.118, 0.25), Vector3(0, 0.7, 0), "a", Vector3(90, 0, 0)],
		["box", Vector3(0.6, 0.06, 1.4), Vector3(0, 0.03, 0.8), "b"]]},
	"well": {"label": "Well", "a": "cobble", "b": "wood", "solid": [0.62, 0.62], "parts": [
		["cyl", Vector3(0.62, 0.7, 0.62), Vector3(0, 0.35, 0), "a"],
		["cyl", Vector3(0.5, 0.02, 0.5), Vector3(0, 0.7, 0), "b"],
		["box", Vector3(0.08, 1.6, 0.08), Vector3(0.58, 0.8, 0), "b"],
		["box", Vector3(0.08, 1.6, 0.08), Vector3(-0.58, 0.8, 0), "b"],
		["box", Vector3(1.3, 0.08, 0.08), Vector3(0, 1.55, 0), "b"],
		["cyl", Vector3(0.0, 0.5, 0.9), Vector3(0, 1.85, 0), "b"]]},
	"fence": {"label": "Fence", "a": "wood", "b": "wood", "solid": [0.5, 0.06], "parts": [
		["box", Vector3(0.08, 1.0, 0.08), Vector3(0.46, 0.5, 0), "a"],
		["box", Vector3(0.08, 1.0, 0.08), Vector3(-0.46, 0.5, 0), "a"],
		["box", Vector3(1.0, 0.08, 0.04), Vector3(0, 0.75, 0), "a"],
		["box", Vector3(1.0, 0.08, 0.04), Vector3(0, 0.35, 0), "a"]]},
	"brazier": {"label": "Brazier", "a": "metal", "b": "metal", "solid": [0.25, 0.25], "light": [2.0, 5.0, "ffa04a", 1.1], "parts": [
		["ball", Vector3(0.4, 0.3, 0.4), Vector3(0, 0.95, 0), "glow"],
		["cyl", Vector3(0.35, 0.22, 0.15), Vector3(0, 0.8, 0), "a"],
		["cyl", Vector3(0.04, 0.7, 0.04), Vector3(0, 0.35, 0), "a"],
		["cyl", Vector3(0.2, 0.05, 0.25), Vector3(0, 0.025, 0), "a"]]},
	"torch": {"label": "Standing torch", "a": "wood", "b": "metal", "solid": [], "light": [2.0, 4.0, "ffa04a", 1.6], "parts": [
		["cyl", Vector3(0.03, 1.4, 0.04), Vector3(0, 0.7, 0), "a"],
		["cyl", Vector3(0.07, 0.12, 0.04), Vector3(0, 1.43, 0), "b"],
		["ball", Vector3(0.14, 0.25, 0.14), Vector3(0, 1.58, 0), "glow"],
		["cyl", Vector3(0.15, 0.04, 0.2), Vector3(0, 0.02, 0), "b"]]},
	"candles": {"label": "Candles", "a": "plaster", "b": "metal", "solid": [], "light": [1.0, 2.5, "ffc070", 0.35], "parts": [
		["cyl", Vector3(0.03, 0.2, 0.03), Vector3(0, 0.1, 0), "a"],
		["cyl", Vector3(0.03, 0.14, 0.03), Vector3(0.08, 0.07, 0.03), "a"],
		["cyl", Vector3(0.03, 0.26, 0.03), Vector3(-0.06, 0.13, -0.05), "a"],
		["ball", Vector3(0.03, 0.06, 0.03), Vector3(0, 0.23, 0), "glow"],
		["ball", Vector3(0.03, 0.06, 0.03), Vector3(0.08, 0.17, 0.03), "glow"],
		["ball", Vector3(0.03, 0.06, 0.03), Vector3(-0.06, 0.29, -0.05), "glow"]]},
	"lantern": {"label": "Lantern", "a": "metal", "b": "metal", "solid": [], "light": [2.0, 4.5, "ffd08a", 0.3], "parts": [
		["box", Vector3(0.2, 0.03, 0.2), Vector3(0, 0.015, 0), "a"],
		["ball", Vector3(0.12, 0.18, 0.12), Vector3(0, 0.15, 0), "glow"],
		["box", Vector3(0.22, 0.03, 0.22), Vector3(0, 0.3, 0), "a"],
		["cyl", Vector3(0.02, 0.28, 0.02), Vector3(0.09, 0.15, 0.09), "a"],
		["cyl", Vector3(0.02, 0.28, 0.02), Vector3(-0.09, 0.15, -0.09), "a"],
		["cyl", Vector3(0.02, 0.28, 0.02), Vector3(0.09, 0.15, -0.09), "a"],
		["cyl", Vector3(0.02, 0.28, 0.02), Vector3(-0.09, 0.15, 0.09), "a"]]},
	"campfire": {"label": "Campfire", "a": "wood", "b": "rock", "solid": [0.35, 0.35], "light": [3.0, 7.0, "ff9040", 0.4], "parts": [
		["box", Vector3(0.7, 0.1, 0.1), Vector3(0, 0.08, 0), "a", Vector3(0, 30, 0)],
		["box", Vector3(0.7, 0.1, 0.1), Vector3(0, 0.12, 0), "a", Vector3(0, -40, 0)],
		["box", Vector3(0.7, 0.1, 0.1), Vector3(0, 0.16, 0), "a", Vector3(0, 95, 0)],
		["ball", Vector3(0.35, 0.45, 0.35), Vector3(0, 0.35, 0), "glow"],
		["ball", Vector3(0.18, 0.14, 0.16), Vector3(0.42, 0.06, 0), "b"],
		["ball", Vector3(0.18, 0.14, 0.16), Vector3(-0.42, 0.06, 0.1), "b"],
		["ball", Vector3(0.18, 0.14, 0.16), Vector3(0.1, 0.06, 0.42), "b"],
		["ball", Vector3(0.18, 0.14, 0.16), Vector3(-0.1, 0.06, -0.42), "b"]]},
	"rug": {"label": "Rug", "a": "cloth", "b": "cloth", "solid": [], "parts": [
		["box", Vector3(1.6, 0.02, 1.0), Vector3(0, 0.06, 0), "a"]]},
	"rock": {"label": "Rock", "a": "rock", "b": "rock", "solid": [0.3, 0.25], "parts": [
		["ball", Vector3(0.7, 0.45, 0.55), Vector3(0, 0.12, 0), "a"]]},
	"boulder": {"label": "Boulder", "a": "rock", "b": "moss", "solid": [0.7, 0.6], "parts": [
		["ball", Vector3(1.5, 1.2, 1.3), Vector3(0, 0.4, 0), "a"],
		["ball", Vector3(0.8, 0.7, 0.8), Vector3(0.6, 0.2, 0.3), "a"]]},
	"tree": {"label": "Tree", "a": "bark", "b": "leaves", "solid": [0.2, 0.2], "parts": [
		["cyl", Vector3(0.12, 1.8, 0.2), Vector3(0, 0.9, 0), "a"],
		["ball", Vector3(1.8, 1.5, 1.8), Vector3(0, 2.3, 0), "b"],
		["ball", Vector3(1.2, 1.1, 1.2), Vector3(0.5, 2.0, 0.4), "b"],
		["ball", Vector3(1.1, 1.0, 1.1), Vector3(-0.5, 2.6, -0.3), "b"]]},
	"pine": {"label": "Pine tree", "a": "bark", "b": "leaves", "solid": [0.2, 0.2], "parts": [
		["cyl", Vector3(0.1, 1.2, 0.17), Vector3(0, 0.6, 0), "a"],
		["cyl", Vector3(0.0, 1.4, 1.1), Vector3(0, 1.6, 0), "b"],
		["cyl", Vector3(0.0, 1.2, 0.85), Vector3(0, 2.4, 0), "b"],
		["cyl", Vector3(0.0, 1.0, 0.6), Vector3(0, 3.1, 0), "b"]]},
	"dead_tree": {"label": "Dead tree", "a": "bark", "b": "bark", "solid": [0.2, 0.2], "parts": [
		["cyl", Vector3(0.08, 2.6, 0.2), Vector3(0, 1.3, 0), "a"],
		["cyl", Vector3(0.03, 1.0, 0.07), Vector3(0.35, 1.9, 0), "a", Vector3(0, 0, -50)],
		["cyl", Vector3(0.03, 0.8, 0.06), Vector3(-0.28, 2.2, 0.1), "a", Vector3(10, 0, 45)],
		["cyl", Vector3(0.02, 0.7, 0.05), Vector3(0, 1.4, -0.28), "a", Vector3(-55, 0, 0)]]},
	# Generated plants (bumpy.gd): every one has its own shape.
	"tree_gen": {"label": "Tree (generated)", "a": "bark", "b": "leaves", "solid": [0.2, 0.2], "parts": []},
	"bush_gen": {"label": "Bush (generated)", "a": "leaves", "b": "leaves", "solid": [], "parts": []},
	# Dripstone (bumpy.gd stone()): every shape number its own; takes the texture of the wall beside it.
	"stalagmite_gen": {"label": "Stalagmite", "a": "rock", "b": "rock", "solid": [0.26, 0.26], "parts": []},
	"stalactite_gen": {"label": "Stalactite", "a": "rock", "b": "rock", "solid": [], "mount": "top", "parts": []},
	"column_gen": {"label": "Cave column", "a": "rock", "b": "rock", "solid": [0.36, 0.36], "parts": []},
	"bush": {"label": "Bush", "a": "leaves", "b": "leaves", "solid": [], "parts": [
		["ball", Vector3(0.9, 0.7, 0.9), Vector3(0, 0.3, 0), "a"],
		["ball", Vector3(0.6, 0.55, 0.6), Vector3(0.35, 0.25, 0.2), "a"],
		["ball", Vector3(0.6, 0.5, 0.6), Vector3(-0.3, 0.22, -0.2), "a"]]},
	"mushrooms": {"label": "Mushrooms", "a": "cloth", "b": "plaster", "solid": [], "parts": [
		["cyl", Vector3(0.03, 0.2, 0.04), Vector3(0, 0.1, 0), "b"],
		["cyl", Vector3(0.0, 0.1, 0.13), Vector3(0, 0.24, 0), "a"],
		["cyl", Vector3(0.02, 0.13, 0.03), Vector3(0.15, 0.065, 0.08), "b"],
		["cyl", Vector3(0.0, 0.07, 0.09), Vector3(0.15, 0.16, 0.08), "a"],
		["cyl", Vector3(0.02, 0.1, 0.03), Vector3(-0.12, 0.05, 0.1), "b"],
		["cyl", Vector3(0.0, 0.06, 0.07), Vector3(-0.12, 0.13, 0.1), "a"]]},
	"grass": {"label": "Grass tuft", "a": "_grass", "b": "_grass", "solid": [], "parts": [
		["cross", Vector2(0.9, 0.6), Vector3.ZERO, "a", "_grass"]]},
	"flowers": {"label": "Flowers", "a": "_flowers", "b": "_flowers", "solid": [], "parts": [
		["cross", Vector2(0.9, 0.6), Vector3.ZERO, "a", "_flowers"]]},
	"fern": {"label": "Fern", "a": "_fern", "b": "_fern", "solid": [], "parts": [
		["cross", Vector2(0.9, 0.8), Vector3.ZERO, "a", "_fern"]]},
}

static var _meshes := {}       # shape + size -> Mesh (shared by all objects)


# Which side of an object touches the surface it is placed on (Lock to surface):
# "base" (the default), "back" (wall fixtures) or "top" (hanging things). A KINDS
# entry may set "mount"; models from the asset library use "base".
static func mount(kind: String) -> String:
	return str(KINDS[kind].get("mount", "base")) if KINDS.has(kind) else "base"


# Stalagmites, stalactites and columns.
static func is_stone(kind: String) -> bool:
	return Bumpy.STONE.has(kind)


static func label(kind: String) -> String:
	return KINDS[kind]["label"] if KINDS.has(kind) else kind


# Builds an object. mat_for(slot_texture_spec) gives the material for a look;
# `spec` is the DM's texture for slot "a" ({} = the object's own default).
static func build(kind: String, spec: Dictionary, mat_for: Callable, seed := 0) -> Node3D:
	var root := Node3D.new()
	if not KINDS.has(kind):
		return root
	var info: Dictionary = KINDS[kind]
	if is_stone(kind):
		var mi := MeshInstance3D.new()
		mi.mesh = Bumpy.stone(kind, seed)["mesh"]
		# Placed like the walls' texture, not the objects': it runs on from wall to stone.
		mi.material_override = mat_for.call(spec if not spec.is_empty() else default_spec(kind, "a"), false)
		root.add_child(mi)
		return root
	var mat_a: Material = mat_for.call(spec if not spec.is_empty() else default_spec(kind, "a"), true)
	var mat_b: Material = mat_for.call(default_spec(kind, "b"), true)
	if kind.ends_with("_gen"):
		return Bumpy.plant(kind, seed, mat_a, mat_a if kind == "bush_gen" else mat_b)
	for part in info["parts"]:
		var shape: String = part[0]
		var mat: Material = mat_a if part[3] == "a" else (glow_material() if part[3] == "glow" else mat_b)
		if shape == "cross":
			_cross(root, part[1], mat)
			continue
		var mi := MeshInstance3D.new()
		mi.mesh = _mesh(shape, part[1])
		mi.material_override = mat
		mi.position = part[2]
		if part.size() > 4 and part[4] is Vector3:
			mi.rotation_degrees = part[4]
		root.add_child(mi)
	return root


static var _glow: StandardMaterial3D


# The flame look: unshaded, so it glows whatever the lighting.
static func glow_material() -> StandardMaterial3D:
	if _glow == null:
		_glow = StandardMaterial3D.new()
		_glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_glow.albedo_color = Color(1.0, 0.72, 0.3)
		_glow.emission_enabled = true
		_glow.emission = Color(1.0, 0.6, 0.2)
	return _glow


static func default_spec(kind: String, slot: String) -> Dictionary:
	return {"t": KINDS[kind][slot], "s": 0.5, "r": 0, "c": "ffffff"}


static func is_sprite_kind(kind: String) -> bool:
	return KINDS.has(kind) and Tex.SPRITES.has(KINDS[kind]["a"])


static func _mesh(shape: String, size: Vector3) -> Mesh:
	var key := shape + str(size)
	if _meshes.has(key):
		return _meshes[key]
	var m: Mesh
	if shape == "box":
		var b := BoxMesh.new()
		b.size = size
		m = b
	elif shape == "cyl":
		var c := CylinderMesh.new()
		c.top_radius = size.x
		c.height = size.y
		c.bottom_radius = size.z
		c.radial_segments = 8
		c.rings = 1
		m = c
	else:  # ball: a sphere with few faces, for the chunky look
		var s := SphereMesh.new()
		s.radius = 0.5
		s.height = 1.0
		s.radial_segments = 7
		s.rings = 4
		m = _scaled(s, size)
	_meshes[key] = m
	return m


# A copy of a sphere squashed to `size` (keeps one MeshInstance per part simple).
static func _scaled(src: PrimitiveMesh, size: Vector3) -> Mesh:
	var arrays := src.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for i in verts.size():
		verts[i] = verts[i] * size
		norms[i] = (norms[i] / size).normalized()
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out


# Three upright pictures crossed like a star, for plants.
static func _cross(root: Node3D, size: Vector2, mat: Material) -> void:
	var key := "cross" + str(size)
	if not _meshes.has(key):
		var q := QuadMesh.new()
		q.size = size
		q.center_offset = Vector3(0, size.y / 2.0, 0)
		_meshes[key] = q
	for i in 3:
		var mi := MeshInstance3D.new()
		mi.mesh = _meshes[key]
		mi.material_override = mat
		mi.rotation.y = i * PI / 3.0
		mi.set_meta("no_pick", true)  # plant cut-outs are not surfaces to place on
		root.add_child(mi)
