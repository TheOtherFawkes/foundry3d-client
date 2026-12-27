extends RefCounted
# What a scene has whose walls and floors aren't drawn with the building tools: carved caves (carved.gd,
# `rock`) and a 3D model that is the scene (scene_model.gd, `hull`). Whoever asks what lies under, over or
# in front of something asks here, so both count everywhere.
# -INF = no floor there, INF = nothing near.

var rock
var hull
var rev: int:
	get:
		return rock.rev + hull.rev


func _init(carved, model) -> void:
	rock = carved
	hull = model


func is_empty() -> bool:
	return rock.is_empty() and hull.is_empty()


func floor_at(p: Vector2, from_y: float) -> float:
	return maxf(rock.floor_at(p, from_y), hull.floor_at(p, from_y))


# The floor nearest to y, no further away than `far`.
func near(p: Vector2, y: float, far := 1.5) -> float:
	var a: float = rock.near(p, y, far)
	var b: float = hull.near(p, y, far)
	return a if absf(a - y) <= absf(b - y) else b


# The floor that something on level y stands on instead (carved.gd).
func stand(p: Vector2, y: float, down: float, up: float, strict: bool) -> float:
	var a: float = rock.stand(p, y, down, up, strict)
	return a if a > -INF else hull.near(p, y, up) if down == up else hull.stand(p, y, down, up)


func low(p: Vector2, y: float, room: bool) -> float:
	return stand(p, y, 0.6, rock.LOW, room)


func inside(p: Vector2, y: float) -> bool:
	return rock.inside(p, y) or hull.inside(p, y)


func gap(p: Vector3, radius: float) -> float:
	return minf(rock.gap(p, radius), hull.gap(p, radius))


func between(a: Vector3, b: Vector3) -> bool:
	return rock.between(a, b) or hull.between(a, b)


func over(p: Vector3) -> bool:
	return rock.over(p) or hull.over(p)


func top(p: Vector2) -> float:
	return maxf(rock.top(p), hull.top(p))


func ceiling(p: Vector2, y: float) -> float:
	var a: float = rock.ceiling(p, y)
	var b: float = hull.ceiling(p, y)
	return b if a == -INF else a if b == -INF else minf(a, b)


# One looks in from above, through what lies over it.
func through() -> bool:
	return rock._through or hull.is_cut()


func levels() -> Array:
	var out: Array = rock.levels().duplicate()
	for y in hull.levels():
		if not out.has(y):
			out.append(y)
	out.sort()
	return out


func cells(y: float) -> Array:
	return rock.cells(y) + hull.cells(y)


func ray(from: Vector3, dir: Vector3, far := 4000.0, floors := false) -> Dictionary:
	var a: Dictionary = rock.ray(from, dir, far, floors)
	var b: Dictionary = hull.ray(from, dir, far)
	return a if b.is_empty() or (not a.is_empty() and from.distance_squared_to(a["position"]) <= from.distance_squared_to(b["position"])) else b
