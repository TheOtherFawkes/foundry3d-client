extends RefCounted
# Visual effects, all built in code (no image files) and kept light for low-end
# PCs: few particles, unshaded materials, no lights or shadows.
#
#  - Projectiles for ranged attacks: arrow, bullet, sling stone.
#  - Bursts when an attack lands: blood on a hit, dust on a miss or block.
#  - Scene effects the DM places: fire, smoke, waterfall, sparkles.

const SCENE_EFFECTS := ["fire", "smoke", "waterfall", "sparkles"]
const IN_WIND := "in_wind"       # group: particles the wind carries along (scene_weather.gd)
const PROJECTILE_SPEED := 18.0   # grid squares per second

const WATER_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;
uniform vec4 tint : source_color = vec4(0.55, 0.75, 0.95, 0.75);
float stripe(vec2 uv, float speed, float freq) {
	float x = uv.x * freq;
	float wobble = sin(x * 1.7) * 0.3 + sin(x * 0.6 + 2.0) * 0.4;
	return 0.5 + 0.5 * sin((uv.y + TIME * speed) * 14.0 + wobble * 6.0 + floor(x) * 1.3);
}
void fragment() {
	float s = stripe(UV, 1.6, 9.0) * 0.6 + stripe(UV + vec2(0.37, 0.0), 2.3, 13.0) * 0.4;
	float edge = smoothstep(0.0, 0.08, UV.x) * smoothstep(1.0, 0.92, UV.x);
	ALBEDO = mix(tint.rgb, vec3(0.95, 0.98, 1.0), smoothstep(0.65, 0.95, s));
	ALPHA = tint.a * edge * (0.75 + 0.25 * s);
}
"""

static var _dot_tex: Texture2D
static var _water_mat: ShaderMaterial


# A soft round dot, used for every particle.
static func _dot() -> Texture2D:
	if _dot_tex == null:
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		var t := GradientTexture2D.new()
		t.gradient = g
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(0.5, 0.0)
		t.width = 32
		t.height = 32
		_dot_tex = t
	return _dot_tex


static func _particle_material(additive: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = _dot()
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.no_depth_test = false
	return m


static func _particles(amount: int, lifetime: float, size: float, additive: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = lifetime
	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = _particle_material(additive)
	p.mesh = quad
	return p


static func _ramp(colors: Array) -> Gradient:
	# Set both arrays whole: a new Gradient already has a black and a white point.
	var offsets := PackedFloat32Array()
	var cols := PackedColorArray()
	for i in colors.size():
		offsets.append(float(i) / maxf(colors.size() - 1, 1))
		cols.append(colors[i])
	var g := Gradient.new()
	g.offsets = offsets
	g.colors = cols
	return g


# ---------------- Scene effects (placed by the DM) ----------------

static func make_scene_effect(kind: String) -> Node3D:
	var root := Node3D.new()
	_build_scene_effect(root, kind)
	# Start fully running: particles not yet born would otherwise show as a
	# dark dot on the Compatibility renderer.
	for c in root.get_children():
		if c is CPUParticles3D:
			c.preprocess = c.lifetime
			if kind in ["fire", "smoke"]:
				c.set_meta("gravity", c.gravity)
				c.add_to_group(IN_WIND)
	return root


# The small flame of a torch that stands or hangs somewhere (scene_view.gd _set_shine).
static func flame() -> CPUParticles3D:
	var p := _particles(12, 0.5, 0.16, true)
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.03
	p.direction = Vector3.UP
	p.spread = 8.0
	p.gravity = Vector3(0, 0.7, 0)
	p.initial_velocity_min = 0.15
	p.initial_velocity_max = 0.35
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.2
	p.scale_amount_curve = _shrink_curve()
	p.color_ramp = _ramp([Color(1, 0.85, 0.3, 0.9), Color(1, 0.45, 0.1, 0.8), Color(0.6, 0.1, 0.05, 0.0)])
	return p


static func _build_scene_effect(root: Node3D, kind: String) -> void:
	match kind:
		"fire":
			var p := _particles(28, 0.9, 0.35, true)
			p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = 0.18
			p.direction = Vector3.UP
			p.spread = 12.0
			p.gravity = Vector3(0, 1.2, 0)
			p.initial_velocity_min = 0.3
			p.initial_velocity_max = 0.7
			p.scale_amount_min = 0.6
			p.scale_amount_max = 1.2
			p.scale_amount_curve = _shrink_curve()
			p.color_ramp = _ramp([Color(1, 0.85, 0.3, 0.9), Color(1, 0.45, 0.1, 0.8), Color(0.6, 0.1, 0.05, 0.0)])
			p.position.y = 0.15
			root.add_child(p)
			# Logs under the flames.
			for i in 3:
				var wood := MeshInstance3D.new()
				var cyl := CylinderMesh.new()
				cyl.top_radius = 0.05
				cyl.bottom_radius = 0.05
				cyl.height = 0.5
				cyl.radial_segments = 6
				wood.mesh = cyl
				var lm := StandardMaterial3D.new()
				lm.albedo_color = Color(0.25, 0.15, 0.08)
				wood.material_override = lm
				wood.position.y = 0.06
				wood.rotation = Vector3(PI / 2.0, i * PI / 3.0, 0)
				root.add_child(wood)
		"smoke":
			var p := _particles(14, 3.5, 0.7, false)
			p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = 0.25
			p.direction = Vector3.UP
			p.spread = 20.0
			p.gravity = Vector3(0.1, 0.35, 0)
			p.initial_velocity_min = 0.15
			p.initial_velocity_max = 0.35
			p.scale_amount_min = 0.8
			p.scale_amount_max = 1.6
			p.color_ramp = _ramp([Color(0.5, 0.5, 0.5, 0.0), Color(0.45, 0.45, 0.45, 0.5), Color(0.35, 0.35, 0.35, 0.0)])
			p.position.y = 0.2
			root.add_child(p)
		"waterfall":
			# A sheet of falling water 2 squares high (wall height), a pool and spray.
			var sheet := MeshInstance3D.new()
			var quad := QuadMesh.new()
			quad.size = Vector2(0.9, 2.0)
			sheet.mesh = quad
			sheet.material_override = _water()
			sheet.position = Vector3(0, 1.0, -0.4)
			root.add_child(sheet)
			var pool := MeshInstance3D.new()
			var plane := PlaneMesh.new()
			plane.size = Vector2(1.0, 0.9)
			pool.mesh = plane
			var pm := StandardMaterial3D.new()
			pm.albedo_color = Color(0.25, 0.45, 0.65, 0.8)
			pm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			pool.material_override = pm
			pool.position = Vector3(0, 0.07, 0.0)
			root.add_child(pool)
			var spray := _particles(16, 0.5, 0.25, false)
			spray.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
			spray.emission_box_extents = Vector3(0.4, 0.02, 0.05)
			spray.direction = Vector3(0, 1, 1)
			spray.spread = 35.0
			spray.gravity = Vector3(0, -3.0, 0)
			spray.initial_velocity_min = 0.6
			spray.initial_velocity_max = 1.1
			spray.color_ramp = _ramp([Color(0.9, 0.95, 1, 0.7), Color(0.9, 0.95, 1, 0.0)])
			spray.position = Vector3(0, 0.1, -0.35)
			root.add_child(spray)
		"sparkles":
			var p := _particles(20, 1.6, 0.12, true)
			p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = 0.4
			p.direction = Vector3.UP
			p.spread = 180.0
			p.gravity = Vector3(0, 0.25, 0)
			p.initial_velocity_min = 0.05
			p.initial_velocity_max = 0.2
			p.orbit_velocity_min = 0.2
			p.orbit_velocity_max = 0.4
			p.color_ramp = _ramp([Color(0.6, 0.8, 1, 0.0), Color(0.75, 0.9, 1, 1), Color(0.8, 0.6, 1, 0.0)])
			p.position.y = 0.6
			root.add_child(p)


static func _shrink_curve() -> Curve:
	var c := Curve.new()
	c.add_point(Vector2(0, 1))
	c.add_point(Vector2(1, 0.2))
	return c


static func _water() -> ShaderMaterial:
	if _water_mat == null:
		var sh := Shader.new()
		sh.code = WATER_SHADER
		_water_mat = ShaderMaterial.new()
		_water_mat.shader = sh
	return _water_mat


# ---------------- Attack effects ----------------

# Which projectile a ranged weapon fires, guessed from its name.
static func projectile_for(weapon_name: String) -> String:
	var n := weapon_name.to_lower()
	for w in ["gun", "pistol", "musket", "arquebus", "handgonne", "firearm", "blunderbuss", "rifle"]:
		if n.contains(w):
			return "bullet"
	if n.contains("sling"):
		return "stone"
	return "arrow"


static func _projectile_mesh(kind: String) -> Node3D:
	var root := Node3D.new()
	var mat := StandardMaterial3D.new()
	match kind:
		"arrow":
			# Points along -Z (look_at's forward).
			mat.albedo_color = Color(0.45, 0.3, 0.15)
			var shaft := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.012
			cyl.bottom_radius = 0.012
			cyl.height = 0.6
			cyl.radial_segments = 5
			shaft.mesh = cyl
			shaft.material_override = mat
			shaft.rotation.x = PI / 2.0
			root.add_child(shaft)
			var head := MeshInstance3D.new()
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 0.03
			cone.height = 0.08
			cone.radial_segments = 4
			head.mesh = cone
			var hm := StandardMaterial3D.new()
			hm.albedo_color = Color(0.6, 0.6, 0.65)
			head.material_override = hm
			head.rotation.x = -PI / 2.0
			head.position.z = -0.33
			root.add_child(head)
			var fletch := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(0.07, 0.005, 0.1)
			fletch.mesh = box
			var fm := StandardMaterial3D.new()
			fm.albedo_color = Color(0.85, 0.85, 0.8)
			fletch.material_override = fm
			fletch.position.z = 0.25
			root.add_child(fletch)
		"stone":
			mat.albedo_color = Color(0.45, 0.43, 0.4)
			var s := MeshInstance3D.new()
			var sph := SphereMesh.new()
			sph.radius = 0.04
			sph.height = 0.08
			sph.radial_segments = 6
			sph.rings = 3
			s.mesh = sph
			s.material_override = mat
			root.add_child(s)
		_:
			# Bullet: a bright streak.
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_color = Color(1, 0.9, 0.5)
			var b := MeshInstance3D.new()
			var cap := CapsuleMesh.new()
			cap.radius = 0.015
			cap.height = 0.35
			cap.radial_segments = 4
			cap.rings = 1
			b.mesh = cap
			b.material_override = mat
			b.rotation.x = PI / 2.0
			root.add_child(b)
	return root


# Fly a projectile from `from` to `to`; a miss flies on past the target.
# `on_arrive` runs when it reaches the target (hit or miss).
static func shoot(parent: Node, from: Vector3, to: Vector3, kind: String, hit: bool, on_arrive: Callable) -> void:
	var node := _projectile_mesh(kind)
	parent.add_child(node)
	node.position = from
	var end := to
	if not hit:
		# Off to one side, and on beyond the target.
		var dir := (to - from).normalized()
		var side := dir.cross(Vector3.UP).normalized() * (0.6 if randf() < 0.5 else -0.6)
		end = to + side + dir * 3.0 + Vector3(0, 0.3, 0)
	var dist := from.distance_to(end)
	var time := maxf(dist / PROJECTILE_SPEED, 0.05)
	# Arrows and stones arc a little; bullets fly straight.
	var arc := 0.0 if kind == "bullet" else minf(dist * 0.06, 0.6)
	if not from.is_equal_approx(end):
		node.look_at_from_position(from, end, Vector3.UP)
	# A miss "arrives" (the target dodges) as it passes the target.
	var arrive_t := 1.0 if hit else from.distance_to(to) / dist
	var arrived := [false]
	var tw := node.create_tween()
	tw.tween_method(func(t: float):
		var p := from.lerp(end, t) + Vector3(0, sin(t * PI) * arc, 0)
		if p.distance_to(node.position) > 0.0001:
			node.look_at(p + (p - node.position), Vector3.UP)
		node.position = p
		if not hit and not arrived[0] and t >= arrive_t:
			arrived[0] = true
			on_arrive.call()
		, 0.0, 1.0, time)
	tw.tween_callback(func():
		if not arrived[0]:
			arrived[0] = true
			on_arrive.call()
		node.queue_free())


# A short burst: "blood" (hit), "dust" (miss or block).
static func burst(parent: Node, pos: Vector3, kind: String) -> void:
	var p := _particles(14 if kind == "blood" else 10, 0.6, 0.12, false)
	p.one_shot = true
	p.explosiveness = 1.0
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.08
	p.direction = Vector3.UP
	p.spread = 70.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 1.8
	p.gravity = Vector3(0, -6.0, 0)
	if kind == "blood":
		p.color_ramp = _ramp([Color(0.6, 0.02, 0.02, 1), Color(0.35, 0.0, 0.0, 0.0)])
	else:
		p.color_ramp = _ramp([Color(0.7, 0.68, 0.62, 0.8), Color(0.6, 0.58, 0.55, 0.0)])
	p.position = pos
	parent.add_child(p)
	p.emitting = true
	p.finished.connect(p.queue_free)
