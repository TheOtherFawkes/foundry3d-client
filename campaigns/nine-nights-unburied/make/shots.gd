extends Node
# Pictures of a scene file as the GM and as players see it:
#   xvfb-run godot --path client --rendering-driver opengl3 --audio-driver Dummy -s <this folder>/run_shots.gd -- <file.json> <out folder> [shot names...]
# The shots are in shots.json beside this file: {scene: {name: ["gm" | "player", [x,y,z] from, [x,y,z] to], ...}}

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	var dir: String = (get_script() as Script).resource_path.get_base_dir()
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(a[0]))
	var shots: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("shots.json"))).get(d["name"], {})
	var m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(960, 540)
	await _frames(20)
	m.set_process(false)
	m._show_only(null)
	var v = m.view
	await v.load_data(JSON.parse_string(JSON.stringify(d["scene"])))
	print("LOADED ", v.props.size(), " objects")
	var actors: Array = JSON.parse_string(FileAccess.get_file_as_string(a[0].get_base_dir().path_join("actors.json")))["actors"] if FileAccess.file_exists(a[0].get_base_dir().path_join("actors.json")) else []
	for c in d.get("creatures", []) as Array:
		var av = load("res://avatar.gd").new()
		m.add_child(av)
		var act: Dictionary = {"key": c["actor"]}
		for q in actors:
			if q["key"] == c["actor"]:
				act = q
		var look = c.get("look", act.get("look"))
		if look is Dictionary:
			av.setup_look(look, "")
			av.scale *= av.height_scale(c.get("height", act.get("height", 50)))
		else:
			av.setup(av.model_for_enemy(str(act["key"]), str(c.get("model", act.get("model", "")))), "")
			av.scale *= av.height_scale(c.get("height", act.get("height", 50)))
		var y: float = c.get("y", 0.0)
		av.position = Vector3(c["x"], y if c.has("up") else v.ground_at(Vector2(c["x"], c["z"]), y + 0.3), c["z"])
		av.rotation.y = c.get("rot", 0.0)
	await _frames(40)
	for k in shots:
		if a.size() > 2 and not k in a.slice(2):
			continue
		var s: Array = shots[k]
		var player: bool = s[0] == "player"
		v.fx.dm = not player
		v.fx.fog.from_above = func(): return not player
		v.show_roofs(player or k.begins_with("roof"))
		v.fx.apply_env()
		m.camera.near = 0.05
		m.camera.far = v.fx.sky.far_plane() if player else 4000.0
		m.camera.fov = 75
		var at := Vector3(s[1][0], s[1][1], s[1][2])
		if player and at.y < 1.6:  # (higher: as it is)
			at.y += v.ground_at(Vector2(at.x, at.z), at.y - 0.5)
		m.camera.look_at_from_position(at, Vector3(s[2][0], s[2][1], s[2][2]))
		await _frames(14)
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(a[1].path_join(d["name"] + "_" + k + ".png"))
	get_tree().quit()
