extends Node
# Checks the sky, the players' draw distance and the landscape on the horizon (scene_sky.gd):
#   godot --headless --path client res://tests/sky_check.tscn
#   SHOTS=<folder> xvfb-run godot --path client res://tests/sky_check.tscn     also takes pictures

const SceneSky := preload("res://scene_sky.gd")

var m
var bad := 0


func _check(what: String, ok: bool) -> void:
	print(("ok       " if ok else "PROBLEM  ") + what)
	bad += 0 if ok else 1


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _settled() -> void:
	await _frames(3)
	var until := Time.get_ticks_msec() + 20000
	while not m.view.fx.sky._asked.is_empty() and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	await _frames(5)


# Looks from `at` towards `to`, as a player or as the GM from above.
func _look(player: bool, at: Vector3, to: Vector3) -> void:
	m.view.fx.dm = not player
	m.view.fx.fog.from_above = func(): return not player
	m.view.fx.apply_env()
	await _frames(3)
	m.camera.near = 0.05
	m.camera.far = m.view.fx.sky.far_plane() if player else 4000.0
	m.camera.look_at_from_position(at, to)
	await _frames(3)


func _shot(title: String) -> void:
	var dir := OS.get_environment("SHOTS")
	if dir != "":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(dir.path_join(title + ".png"))


# Always visible objects with a fixed amount of fog on them.
func _far_objects(env: Environment) -> void:
	var v = m.view
	v.set_fog({"on": 1, "dd": 0.1, "st": 5, "md": 0})
	var ids := []
	for row in [[-6.0, 1.0], [-200.0, 20.0]]:
		for i in 5:
			for k in [["pillar", 0.0], ["bush", 0.5]]:
				var id: int = v.add_prop(k[0], (i - 2 + k[1]) * 2.2 * row[1], row[0], 0.0, row[1] * (0.8 if k[1] == 0.0 else 0.5), {}, 0, 3, 40.0)
				v.set_prop_far(id, true, i * 0.25)
				ids.append(id)
	await _look(true, Vector3(0, 41.2, 1), Vector3(0, 41.8, -10))
	await _shot("fog_on_objects")
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.to_data()))
	var saved: Array = data["props"].filter(func(p): return p.size() > 18 and p[8] == 40.0)
	_check("fog on objects is saved", saved.size() == 20 and saved.filter(func(p): return p.size() == 19).size() == 4 and saved.any(func(p): return p.size() == 20 and p[19] == 0.75))
	v.set_prop_far(ids[2], true, 1.0)
	v.apply_data(JSON.parse_string(JSON.stringify(v.to_data())), data, true)
	_check("undo puts it back", v.props[ids[2]]["fa"] == 0.25 and JSON.parse_string(JSON.stringify(v.to_data()["props"])) == data["props"])
	v.set_fog({"on": 1, "dd": 0.1, "st": 5, "md": 0, "c": "ff2020"})
	await _look(true, Vector3(0, 41.2, 1), Vector3(0, 41.8, -10))
	_check("it has the colour of the fog", not v._fogged.is_empty() and v._far_colour == env.fog_light_color)
	await _shot("fog_on_objects_red")
	v.set_prop_far(ids[2], false)
	_check("off: nothing is left of it", v.props[ids[2]]["fa"] == 0.0 and v.to_data()["props"].any(func(p): return p.size() < 19 and p.size() > 8 and p[8] == 40.0))
	for id in ids:
		v.remove_prop(id)


func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1280, 720)
	await _frames(20)
	m.set_process(false)
	m._show_only(null)
	var v = m.view
	var sky = v.fx.sky
	var env: Environment = v.env
	var eye := Vector3(0, 0.85, 45)
	var ahead := Vector3(0, 6.0, 0)

	# Scenes from before.
	var room := {"p": [[0, 0], [4, 0], [4, 4], [0, 4]]}
	_check("an old scene with open land that says dark gets the sky", SceneSky.sky_of({"sky": {"k": "dark"}}).get("k") == "day")
	_check("an old scene of rooms only stays dark", SceneSky.sky_of({"sky": {"k": "dark"}, "rooms": [room]}).get("k") == "dark")
	_check("an old scene with its own lighting stays dark", SceneSky.sky_of({"sky": {"k": "dark"}, "lighting": {"on": 1}}).get("k") == "dark")
	_check("a chosen dark sky stays", SceneSky.sky_of({"sky": {"k": "dark"}, "distance": {}}).get("k") == "dark")
	_check("odd values are put right", SceneSky.clean({"d": "x", "on": 0, "size": -5, "trees": 7}) == {"on": 0, "d": 150.0, "trees": 1, "hills": 1, "mountains": 1, "clouds": 1, "size": 0.0})

	var Gen = load("res://dungeon_gen.gd")
	var o: Dictionary = Gen.clean({"kind": "town", "rooms": 14, "theme": "village", "style": "theme"})
	o["seed"] = 4
	var town: Dictionary = JSON.parse_string(JSON.stringify(Gen.generate(o)["scene"]))
	town["props"] = town.get("props", []) + [["pillar", -30, -200, 0, 12, -1, 0, -1, 0, "", -1, 0, 0, 0, 0, 0, "", 1, 1]]
	await v.load_data(town)
	await _settled()
	var again: Dictionary = v.to_data()
	_check("sky, distance and 'always visible' are saved", again["sky"] == {"k": "image", "t": SceneSky.NAMED["day"]} and again["distance"] == SceneSky.DEFAULTS \
			and again["props"].any(func(p): return p.size() == 19 and p[18] == 1))
	_check("the pictures load", sky._failed.is_empty() and sky._held.size() == 5)
	await _look(true, eye, ahead)
	_check("players: distance fades at 150 m", env.fog_enabled and env.fog_mode == Environment.FOG_MODE_DEPTH and is_equal_approx(env.fog_depth_end, 150.0))
	_check("an object that is always visible is drawn beyond it", sky.far_plane() == 4000.0)
	await _shot("day")
	await _look(false, Vector3(0, 60, 70), Vector3(0, 0, -20))
	_check("the GM: nothing fades", not env.fog_enabled)
	await _shot("gm")
	for id in v.props.keys():
		if v.props[id].get("far", false):
			v.set_prop_far(id, false)
	await get_tree().create_timer(0.6).timeout
	await _look(true, eye, ahead)
	_check("without it nothing beyond is drawn", sky.far_plane() < 160.0)
	for q in 3:
		v.fx.quality = q
		await _look(true, eye, ahead)
		await _shot("quality%d" % q)
	v.set_distance({"d": 30.0})
	await _look(true, eye, ahead)
	_check("draw distance 30 m", is_equal_approx(env.fog_depth_end, 30.0))
	await _shot("near")
	v.set_distance({"on": 0, "trees": 0, "hills": 0, "mountains": 0, "clouds": 0})
	await _settled()
	await _look(true, eye, ahead)
	_check("draw distance off, nothing on the horizon", not env.fog_enabled and not sky._veil.visible and sky.far_plane() == 4000.0 and sky._held.size() == 1)
	await _shot("off")
	v.set_distance({"size": 200.0})
	await _settled()
	await _look(true, eye, ahead)
	await _shot("tall")
	v.set_distance({})
	v.set_fog({"on": 1, "dd": 0.01, "st": 0})
	await _look(true, eye, ahead)
	_check("thin fog and draw distance together", env.fog_mode == Environment.FOG_MODE_DEPTH and env.fog_depth_begin == 0.0)
	var half: float = pow(0.5, env.fog_depth_curve)
	_check("as thick halfway as both together", absf(half - (1.0 - exp(-0.75) * (1.0 - smoothstep(60.0, 150.0, 75.0)))) < 0.001)
	await _shot("fog_thin")
	v.set_fog({"on": 1, "dd": 0.1, "st": 0})
	await _look(true, eye, ahead)
	_check("thick fog hides more than the draw distance", env.fog_mode == Environment.FOG_MODE_EXPONENTIAL)
	await _shot("fog_thick")
	_check("fog starts at a distance unless told otherwise", v.SceneFog.clean({"on": 1})["st"] == 30.0)
	for f in [[0.03, 30.0], [0.03, 60.0], [0.2, 30.0], [0.2, 5.0], [0.005, 100.0], [0.03, 500.0]]:
		v.set_fog({"on": 1, "dd": f[0], "st": f[1], "md": 0})
		await _look(true, eye, ahead)
		_check("fog %s from %s m: clear up to there" % f, env.fog_mode == Environment.FOG_MODE_DEPTH and is_equal_approx(env.fog_depth_begin, minf(f[1], 60.0)) \
				and env.fog_depth_end > env.fog_depth_begin and env.fog_depth_end <= 150.0 and is_finite(env.fog_depth_curve) and env.fog_depth_curve >= 0.6)
		_check("... for the sky and the mist too", v.fx.fog.haze() == sky._veil_mats[1].get_shader_parameter("haze"))
		await _shot("fog_%s_from_%s" % f)
	v.set_distance({"on": 0})
	await _look(true, eye, ahead)
	_check("without draw distance the fog alone", env.fog_depth_begin == 500.0 and env.fog_depth_end > 500.0)
	v.set_distance({})
	await _far_objects(env)
	v.set_fog({})
	var lib: Dictionary = v.Textures.library()
	for id in lib.keys().filter(func(i): return lib[i]["category"] == "sky"):
		v.set_sky({"k": "image", "t": id})
		await _settled()
		await _look(true, eye, ahead)
		_check("sky %s" % id, sky._held.has(id) and not sky._failed.has(id))
		await _shot("sky " + str(id).get_file().get_basename())
	for h in [0.0, 6.0, 7.5, 12.0, 18.0, 21.0]:
		v.set_sky({"k": "day", "h": h})
		await _settled()
		await _look(true, eye, ahead)
		await _shot("hour%04.1f" % h)
	v.set_sky({"k": "image", "t": "file:not there.png"})
	await _settled()
	_check("a missing picture leaves a plain sky", env.background_mode == Environment.BG_SKY)
	await _look(true, eye, ahead)
	await _shot("missing")
	v.set_sky({"k": "dark"})
	await _look(true, eye, ahead)
	_check("dark: no sky and no landscape", env.background_mode == Environment.BG_COLOR and not sky._veil.visible)
	await _shot("dark")
	# The scene's lighting dims sky and landscape.
	v.set_sky({})
	await _settled()
	v.lighting = {"on": 1, "amb": 40.0}
	await _look(true, eye, ahead)
	await _shot("dim")
	print("SKY CHECK: %s" % ("all well" if bad == 0 else "%d problems" % bad))
	get_tree().quit(1 if bad else 0)
