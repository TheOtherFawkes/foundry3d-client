extends RefCounted
# Patches of several textures over an area, for the Generator (dungeon_gen.gd): which texture lies
# where, as pieces of ground. "even" = small patches all over, so that every stretch has the same
# mix; "clumped" = large patches with room between them. Each texture gets exactly its share.
# Pure data; the same seed gives the same patches.

const Regions := preload("res://regions.gd")

const FADE := 12.0             # squares over which patches get fewer outside of the box


# box: where; often: how often each of the textures comes up, the main one first; size: metres
# across a patch, square: metres per square; fade: they go on beyond the box, fewer and fewer.
# Returns an area ([{outer, holes}]) for every texture but the main one, to be laid over it in
# this order (each also lies under those after it, so nothing shows between them).
static func areas(box: Rect2, often: Array, mode: String, size: float, square: float, seed_: int, fade := false) -> Array:
	var wave := size / square * 2.0  # from the middle of one patch to the next
	var step := minf(wave / 6.0, 1.0)
	var all := box.grow(FADE) if fade else box.grow(step)
	var nx := maxi(ceili(all.size.x / step), 1)
	var nz := maxi(ceili(all.size.y / step), 1)
	var label := PackedInt32Array()
	label.resize(nx * nz)
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0 / wave
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM if mode == "clumped" else FastNoiseLite.FRACTAL_NONE
	noise.fractal_octaves = 3
	var left := 0.0
	for w in often:
		left += w
	var free := PackedInt32Array(range(nx * nz))
	for k in range(often.size() - 1, 0, -1):
		if often[k] <= 0.0 or left <= 0.0:
			continue
		noise.seed = hash([seed_, k])
		var v := PackedFloat32Array()
		var inner := PackedFloat32Array()
		for i in free:
			var p := all.position + Vector2(i % nx + 0.5, i / nx + 0.5) * step
			var h := noise.get_noise_2d(p.x, p.y)
			var out := maxf(maxf(box.position.x - p.x, p.x - box.end.x), maxf(box.position.y - p.y, p.y - box.end.y))
			if out <= 0.0:
				inner.append(h)
			elif fade:
				h -= out / FADE * 1.5
			v.append(h)
		if inner.is_empty():
			break
		inner.sort()
		# As much of what is left as its share asks for: the highest spots of its own noise.
		var least: float = inner[clampi(floori(inner.size() * (1.0 - often[k] / left)), 0, inner.size() - 1)]
		var rest := PackedInt32Array()
		for i in free.size():
			if v[i] >= least:
				label[free[i]] = k
			else:
				rest.append(free[i])
		free = rest
		left -= often[k]
	var out := []
	for k in range(1, often.size()):
		out.append(Regions._pieces(_rings(label, nx, nz, k, all.position, step, seed_)))
	return out


# The outlines of the cells with at least label k: outer ones counter-clockwise, holes the other way.
# Each point is the middle of a cell's side, moved a little: the same for every k.
static func _rings(label: PackedInt32Array, nx: int, nz: int, k: int, at: Vector2, step: float, seed_: int) -> Array:
	var next := {}  # corner -> [corners a side leads to]
	for z in nz:
		for x in nx:
			var i := z * nx + x
			if label[i] < k:
				continue
			if z == 0 or label[i - nx] < k:
				_side(next, Vector2i(x, z), Vector2i(x + 1, z))
			if x == nx - 1 or label[i + 1] < k:
				_side(next, Vector2i(x + 1, z), Vector2i(x + 1, z + 1))
			if z == nz - 1 or label[i + nx] < k:
				_side(next, Vector2i(x + 1, z + 1), Vector2i(x, z + 1))
			if x == 0 or label[i - 1] < k:
				_side(next, Vector2i(x, z + 1), Vector2i(x, z))
	var out := []
	for start: Vector2i in next.keys():
		while not next[start].is_empty():
			var ring := PackedVector2Array()
			var from := start
			var to: Vector2i = next[start].pop_back()
			while true:
				var mid := Vector2(from + to) / 2.0
				var h := hash([seed_, from + to])
				mid += Vector2((h & 255) / 255.0 - 0.5, ((h >> 8) & 255) / 255.0 - 0.5) * 0.4
				ring.append((at + mid * step).snapped(Vector2(0.01, 0.01)))
				if to == start:
					break
				var ways: Array = next[to]
				# Where two cells only touch at a corner, they stay apart.
				var best := 0
				for i in ways.size():
					if (to - from).x * (ways[i] - to).y - (to - from).y * (ways[i] - to).x > 0:
						best = i
				var on: Vector2i = ways[best]
				ways.remove_at(best)
				from = to
				to = on
			out.append(ring)
	return out


static func _side(next: Dictionary, a: Vector2i, b: Vector2i) -> void:
	if next.has(a):
		next[a].append(b)
	else:
		next[a] = [b]
