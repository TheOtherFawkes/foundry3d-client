extends VBoxContainer
# What something in the world is, for whoever clicked it: a picture of it as it stands there, a few facts,
# and what Foundry says about it. The same card in the GM's Selection window (dm_mode.gd) and in the players'
# window (thing_window.gd). Things are entries as picker.gd gives them.
# Only the GM reads what the scene keeps to itself: names for scripts, locks, hidden doors.

const SceneView := preload("res://scene_view.gd")
const Models := preload("res://models.gd")
const Props := preload("res://props.gd")
const Textures := preload("res://textures.gd")
const TextBlocks := preload("res://text_blocks.gd")
const PIC := Vector2i(400, 240)
const MARKS := 1 << 19         # the layer of what is only drawn over the map (outlines, gizmo): not in the picture
const SELF := 1 << 18          # ... and of our own body, which we stand in: neither
const SQUARE := Models.SQUARE

var send: Callable             # set by the owner: sends a message to the rules bot
var gm := false
var picture := TextureRect.new()
var facts := Label.new()
var text := TextBlocks.new()
var _port := SubViewport.new()
var _cam := Camera3D.new()
var _key := ""                 # what it shows
var _asked := ""               # what the bot was asked about, "" = nothing
var _parts: Array = []         # of an answer in several messages


func _init() -> void:
	add_theme_constant_override("separation", 5)
	_port.size = PIC
	_port.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_port.handle_input_locally = false
	_port.gui_disable_input = true
	_port.add_child(_cam)
	_cam.fov = 40.0
	add_child(_port)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.custom_minimum_size.y = 150
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(picture)
	facts.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	facts.custom_minimum_size.x = 130
	add_child(facts)
	add_child(text)
	visible = false


func _ready() -> void:
	picture.texture = _port.get_texture()
	if gm:  # what lies in the dark is seen here all the same
		var e := Environment.new()
		e.background_mode = Environment.BG_COLOR
		e.background_color = Color(0.16, 0.17, 0.2)
		e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		e.ambient_light_color = Color.WHITE
		e.ambient_light_energy = 0.7
		_cam.environment = e


func forget() -> void:
	_key = ""
	_asked = ""
	visible = false


# key: changes when the picture has to be made anew. box: where it is in the world. eye: whoever looks at it.
# about: what the rules bot is asked for its text: {id}, {userId}, {laid} (and scene), {} = nothing.
func show_thing(key: String, view: SceneView, box: AABB, eye: Camera3D, front, lines: Array, about: Dictionary) -> void:
	var words := "\n".join(PackedStringArray(lines))
	if facts.text != words:
		facts.text = words
	facts.visible = words != ""
	picture.visible = true
	visible = true
	var ask := str(about) if not about.is_empty() else ""
	if ask != _asked:
		_asked = ask
		text.clear()
		text.visible = false
		if ask != "" and send.is_valid():
			send.call({"type": "about-get", "who": about, "key": ask})
	if key == _key:
		return
	_key = key
	_take(view, box, eye, front)


# Without a picture and a text: what can't be seen from here.
func show_words(lines: Array) -> void:
	forget()
	facts.text = "\n".join(PackedStringArray(lines))
	picture.visible = false
	text.visible = false
	visible = true


func on_message(msg: Dictionary) -> void:
	if str(msg.get("key", "")) != _asked or _asked == "":
		return
	if bool(msg.get("first", false)):
		_parts = []
	_parts.append_array(msg["list"] if msg.get("list") is Array else [])
	if bool(msg.get("last", false)):
		text.visible = not _parts.is_empty()
		text.show_blocks(_parts)


# ---------------- The picture ----------------

func _take(view: SceneView, box: AABB, eye: Camera3D, front) -> void:
	if front != null:  # (big heads and hats stand out over the body's line)
		box.size.y += maxf(box.size.y, 0.4) * 0.35
	var mid := box.get_center()
	var far := maxf(box.size.length() / 2.0, 0.15) / sin(deg_to_rad(_cam.fov / 2.0)) * (1.25 if front != null else 1.02)  # (a hat, a raised arm)
	var to := eye.global_position - mid
	var turn := atan2(to.x, to.z)
	if front != null:
		turn = atan2(front.x, front.z) + 0.4
	# Flat on the ground, or a whole room: more from above.
	var tilt := 0.35 if box.size.y > maxf(box.size.x, box.size.z) * 0.35 else 0.9
	var best := to.normalized() if to.length() > 0.01 else Vector3.BACK
	for by in [0.0, 0.7, -0.7, 1.4, -1.4, 2.4, PI]:
		var dir := Vector3(sin(turn + by) * cos(tilt), sin(tilt), cos(turn + by) * cos(tilt))
		var hit := view.surface_hit(mid + dir * far, -dir)
		if hit.is_empty() or (mid + dir * far).distance_to(hit["position"]) > far - box.size.length() * 0.55 - 0.05:
			best = dir
			break
	_cam.global_position = mid + best * far
	_cam.look_at(mid, Vector3.UP if absf(best.y) < 0.99 else Vector3.FORWARD)
	_cam.near = maxf(far * 0.02, 0.01)
	_cam.far = far * 6.0 + 20.0
	_cam.cull_mask = eye.cull_mask & ~(MARKS | SELF)
	_port.render_target_update_mode = SubViewport.UPDATE_ONCE


# ---------------- The words ----------------

static func metres(squares: float) -> String:
	return "%.1f m" % (squares * SQUARE)


# What kind of thing an object is, and the pack it comes from.
static func kind_label(k: String) -> String:
	if Props.KINDS.has(k):
		return str(Props.KINDS[k].get("label", k))
	return Models.Pic.label(k) if Models.Pic.is_pic(k) else k.get_file().get_basename().replace("_", " ").capitalize()


# {name, type} of one that isn't a character or a laid item, as players may know it: nothing of what only the scene knows.
static func for_players(view: SceneView, r: Dictionary) -> Dictionary:
	match r["t"]:
		"prop":
			return {"name": kind_label(str(view.props[r["i"]]["kind"])), "type": "Picture" if Models.Pic.is_pic(str(view.props[r["i"]]["kind"])) else "Object"}
		"door":
			return {"name": "Doorway" if view.door_info[r["i"]]["k"] == "gap" else "Door", "type": ""}
		"window":
			return {"name": "Window", "type": ""}
		"effect":
			return {"name": str(view.effects[r["i"]]["kind"]).capitalize(), "type": ""}
		"sticker":
			return {"name": Textures.label(view.stickers[r["i"]]["t"]), "type": "Picture"}
	return {"name": str(r["t"]).capitalize(), "type": ""}


# Facts about it, one per line.
static func facts_of(view: SceneView, r: Dictionary, for_gm: bool) -> Array:
	var out: Array = []
	match r["t"]:
		"prop":
			var o: Dictionary = view.props[r["i"]]
			var kind := str(o["kind"])
			if view.gives_light(r["i"]):
				out.append("Gives light.")
			if o.get("node") != null and not Models.Pic.is_pic(kind):
				var b: Vector3 = view.footing.bounds(kind).size * float(o["size"])
				out.append("%s wide, %s deep, %s high" % [metres(b.x), metres(b.z), metres(b.y * float(o.get("v", 1.0)))])
			if kind.begins_with("asset:") and for_gm:
				var path := kind.trim_prefix("asset:").split("/")
				if path.size() > 2:
					out.append("From: " + path[path.size() - 2].replace("-", " ").capitalize())
		"door":
			var d: Dictionary = view.door_info[r["i"]]
			if d["k"] == "gap":
				out.append("Nothing closes it.")
			else:
				out.append("Open" if view.door_open.has(view.door_key(r["i"])) else "Shut")
				if for_gm:
					var key := view.door_key(r["i"])
					if bool(view.door_locks.get(key, d.get("lock", false))):
						out[0] += ", locked"
					if d["k"] == "hidden":
						out.append("Players see a wall until it is opened.")
		"window":
			out.append("Lets light and sight through.")
		"seg":
			var pi := view.piece_for(r["edge"])
			var t := str(view.pieces[pi]["t"]) if pi >= 0 else "wall"
			var piece: Dictionary = view.pieces[pi] if pi >= 0 else {}
			for e in [["light", "lb", SceneView.LIGHT_PASS], ["sound", "sb", SceneView.SOUND_PASS], ["sight", "vb", SceneView.SIGHT_PASS]]:
				var through: bool = e[2].get(t, false)
				if piece.has(e[1]) and int(piece[e[1]]) >= 0:
					through = int(piece[e[1]]) == 0
				out.append("%s %s" % [e[0], "goes through" if through else "is stopped"])
			out = [", ".join(PackedStringArray(out)).capitalize().substr(0, 1) + ", ".join(PackedStringArray(out)).substr(1) + "."]
			out.append("Length: " + metres((r["edge"][0] as Vector2).distance_to(r["edge"][1])))
		"room":
			var pts: PackedVector2Array = view.rooms[r["i"]]["pts"]
			var b := Rect2(pts[0], Vector2.ZERO)
			for q in pts:
				b = b.expand(q)
			out.append("%s x %s, %s high" % [metres(b.size.x), metres(b.size.y), metres(float(view.rooms[r["i"]]["h"]))])
		"light":
			var l: Dictionary = view.lights[r["i"]]
			out.append("Bright to %s, dim to %s" % [metres(float(l["b"])), metres(float(l["d"]))])
		"sound":
			out.append("Heard to " + metres(float(view.sounds[r["i"]]["r"])))
	return out
