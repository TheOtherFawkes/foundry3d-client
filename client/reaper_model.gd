extends RefCounted
# The grim reaper of the death screen (death_scene.gd): ready-made CC0 pieces put together
# and dyed black: KayKit's skeletons and Quaternius' scythe (models/CREDITS.md).

const Parts := preload("res://character_parts.gd")
const TALL := 1.9           # squares, with the hood
const CLOTH := "17151a"
const BONE := "b9b3a4"
const SHAPE := {"head": 0.75, "chest": 1.05, "arms": 1.2, "legs": 1.35, "hands": 1.2}
const LOOK := {"parts": {"head": "Skeleton_Rogue/head", "hat": "Skeleton_Rogue/Skeleton_Rogue_Hood", "back": "Skeleton_Rogue/Skeleton_Rogue_Cape",
		"body": "Skeleton_Mage/body", "arms": "Skeleton_Minion/arms", "legs": "Skeleton_Mage/legs"},
	"tint": {"head": BONE, "hat": CLOTH, "back": CLOTH, "body": CLOTH, "arms": BONE, "legs": CLOTH}}
const SCYTHE := "res://models/reaper/Scythe.obj"
const STRIKE := "2H_Melee_Attack_Chop"
const WATCHING := 0.2       # seconds into it: scythe in both hands, the face free


# The reaper, facing -Z, feet at 0, or null if its models aren't here. Meta "anim": its AnimationPlayer.
static func build() -> Node3D:
	var m := Parts.build(LOOK)
	if m == null:
		return null
	Parts.apply_shape(m, SHAPE)
	var players := m.find_children("*", "AnimationPlayer", true, false)
	var skels := m.find_children("*", "Skeleton3D", true, false)
	if players.is_empty() or skels.is_empty():
		m.free()
		return null
	var size := TALL / 2.6
	m.scale = Vector3.ONE * size
	m.position.y = Parts.leg_lift(m, SHAPE) * size
	m.rotation.y = PI
	var blade = load(SCYTHE)
	if blade is Mesh:
		var s := MeshInstance3D.new()
		s.mesh = blade
		s.scale = Vector3.ONE * 0.55
		s.position.y = 0.1
		Parts._attachment(skels[0], "handslot.r").add_child(s)
	# It glows a little by itself, so that it is seen in a dark place too, and casts no shadow
	# that would give away where it goes.
	for g in m.find_children("*", "MeshInstance3D", true, false):
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		for i in g.mesh.get_surface_count():
			var mat = g.get_active_material(i)
			if mat is StandardMaterial3D:
				mat = mat.duplicate()
				if mat.albedo_color.is_equal_approx(Color(CLOTH)):
					mat.albedo_texture = null  # its own picture is blue
					mat.roughness = 1.0
					mat.metallic_specular = 0.0  # nor does it shine blue under a sky
				mat.emission_enabled = true
				mat.emission = mat.albedo_color * 0.35
				mat.emission_texture = mat.albedo_texture
				if "Eyes" in g.name:
					mat.emission = Color(1.6, 1.3, 0.3)
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				g.set_surface_override_material(i, mat)
				g.material_override = null
	var root := Node3D.new()
	root.add_child(m)
	root.set_meta("anim", players[0])
	return root


# Freezes it at one moment of an animation.
static func pose(reaper: Node3D, anim_name: String, at: float) -> void:
	var a: AnimationPlayer = reaper.get_meta("anim")
	if a.has_animation(anim_name):
		a.play(anim_name, 0.0)
		a.seek(at, true)
		a.pause()


# It swings its scythe.
static func strike(reaper: Node3D) -> void:
	var a: AnimationPlayer = reaper.get_meta("anim")
	if a.has_animation(STRIKE):
		a.play(STRIKE, 0.0)
		a.seek(WATCHING, true)
