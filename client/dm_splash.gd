extends AcceptDialog
# File > Log-in picture...: the picture players see behind the log-in screens (splash.gd).
# A choice counts at once, for the whole Foundry world.

const Pictures := preload("res://pictures.gd")
const PicturePicker := preload("res://picture_picker.gd")
const AssetCache := preload("res://asset_cache.gd")
const GameWindow := preload("res://game_window.gd")
const Flat := preload("res://flat_figure.gd")

var send: Callable             # set by dm_mode.gd
var handouts                   # its fetch()
var choose: Button
var preview: TextureRect
var note: Label
var _picture := ""             # the GM's own, "" = none
var _picker: PicturePicker


func _ready() -> void:
	title = "Log-in picture"
	ok_button_text = "Close"
	exclusive = false
	var box := VBoxContainer.new()
	add_child(box)
	preview = TextureRect.new()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	preview.custom_minimum_size = Vector2(240, 135)
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(preview)
	var row := HBoxContainer.new()
	box.add_child(row)
	choose = Button.new()
	choose.tooltip_text = "Opens the pictures to choose from: uploaded ones, Foundry's files and actors, the Library."
	choose.clip_text = true
	choose.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choose.pressed.connect(func(): _picker.open(choose, _picture, "", _use))
	row.add_child(choose)
	var own := Button.new()
	own.text = "From my computer..."
	own.tooltip_text = "Sends a picture (png, jpg, webp) to Foundry and uses it. 1920 x 1080 or larger looks best."
	own.pressed.connect(func(): Pictures.instance.upload(_use, "", "splash"))
	row.add_child(own)
	note = Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size.x = 200
	box.add_child(note)
	_picker = PicturePicker.new()
	_picker.none = "The usual one"
	add_child(_picker)
	Pictures.instance.uploader.status.connect(func(t: String):
		if visible and Pictures.instance.uploader.kind() == "splash":
			note.text = t)


func open() -> void:
	note.text = ""
	send.call({"type": "splash-get"})
	GameWindow.popup_kept(self, "gm.login_picture", Vector2i(500, 400))


func _use(path: String) -> void:
	if path.begins_with(AssetCache.FOLDER + "/"):
		AssetCache.instance.push([Flat.key(path)])  # a picture of the Library: Foundry needs it too
	note.text = "Saving ..."
	send.call({"type": "splash-set", "picture": path})


# picture = the GM's own, usual = what shows without one ("" = the game's).
func on_message(msg: Dictionary) -> void:
	_picture = str(msg.get("picture", ""))
	choose.text = "Picture: " + (Pictures.label(_picture) if _picture != "" else "the usual one")
	if msg.get("saved", false):
		note.text = "Saved. Everybody sees it the next time they log in."
	var path := _picture if _picture != "" else str(msg.get("usual", ""))
	preview.texture = load("res://splash/default.jpg") if path == "" else null
	if path != "":
		handouts.fetch(path, func(t: Texture2D):
			if t != null:
				preview.texture = t
			elif visible:
				note.text = "That picture can't be shown.")


func on_error(text: String) -> void:
	if visible:
		note.text = text
