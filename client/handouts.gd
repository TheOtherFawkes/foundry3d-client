extends CanvasLayer
# Handouts: what stands in Foundry's journal and this user may read (rules-bot/journal.js).
# Players: the key "handouts" opens it, with everything they were ever shown on the left; what the
# GM shows opens by itself. The GM has the list in a window of their own (dm_handouts.gd) and
# reads here too. Nothing here knows a game system.

const InputActions := preload("res://input_actions.gd")
const AssetCache := preload("res://asset_cache.gd")
const Flat := preload("res://flat_figure.gd")
const GameWindow := preload("res://game_window.gd")
const PICTURE := 4096          # longest side a picture is shown with

signal changed                 # the list came
signal edited(msg: Dictionary) # for dm_handouts.gd: handout-done, handout-saved, handout-edit

var send := Callable()         # set by main: sends a message to the rules bot
var is_gm := func(): return false
var panel: PanelContainer
var win                        # its size and place (game_window.gd)
var entries: Array = []        # [{id, name, folder, pages: [{id, name, read}], read, plain}]
var open_id := ""              # what is being read
var _new_entries: Array = []
var _asked := ""               # what we asked for: other answers are old ones
var _blocks: Array = []
var _title: Label
var _list: ItemList
var _scroll: ScrollContainer
var _page: VBoxContainer
var _big: ColorRect            # one picture over the whole screen
var _big_picture: TextureRect


func _ready() -> void:
	layer = 17
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.1, 0.1, 0.12, 0.97)
	bg.set_corner_radius_all(4)
	bg.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	_title = Label.new()
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.add_theme_font_size_override("font_size", 20)
	head.add_child(_title)
	var shut := Button.new()
	shut.focus_mode = Control.FOCUS_NONE
	InputActions.bind_text(shut, "text", "Close ({cancel})")
	shut.tooltip_text = "Closes the handouts."
	shut.pressed.connect(close)
	head.add_child(shut)
	var row := HBoxContainer.new()
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	_list = ItemList.new()
	_list.custom_minimum_size.x = 230
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_stretch_ratio = 0.3
	_list.focus_mode = Control.FOCUS_NONE
	_list.tooltip_text = "Everything the GM has shown you, and whatever else you may read in Foundry's journal."
	_list.item_selected.connect(func(i): read(str(_list.get_item_metadata(i))))
	row.add_child(_list)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_scroll)
	_page = VBoxContainer.new()
	_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page.add_theme_constant_override("separation", 10)
	_scroll.add_child(_page)
	_big = ColorRect.new()
	_big.color = Color(0, 0, 0, 0.93)
	_big.set_anchors_preset(Control.PRESET_FULL_RECT)
	_big.visible = false
	_big.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			_big.visible = false
			_big.accept_event())
	add_child(_big)
	_big_picture = TextureRect.new()
	_big_picture.set_anchors_preset(Control.PRESET_FULL_RECT)
	_big_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_big_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_big_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_big.add_child(_big_picture)
	win = GameWindow.keep(panel, "player.handouts", _title, [_list])
	panel.resized.connect(_size_pictures)
	get_viewport().size_changed.connect(_fit)
	panel.visible = false


func is_open() -> bool:
	return panel.visible


# The key: the list, and what was read last.
func toggle() -> void:
	if is_open():
		close()
		return
	send.call({"type": "handouts-get"})
	_show()
	if open_id == "":
		_say("Pick one on the left." if not entries.is_empty() else "Nothing has been shown to you yet.")


# One step: from the large picture back to the page, then out.
func close() -> void:
	if _big.visible:
		_big.visible = false
	else:
		panel.visible = false


# The GM's own Esc, before the map's. (Players: main.gd.)
func _input(event: InputEvent) -> void:
	if is_open() and is_gm.call() and event.is_action_pressed("cancel") and not InputActions.is_typing(self):
		close()
		get_viewport().set_input_as_handled()


# Another server, or we left.
func reset() -> void:
	entries = []
	open_id = ""
	_asked = ""
	_big.visible = false
	panel.visible = false
	changed.emit()


func read(id: String) -> void:
	_asked = id
	send.call({"type": "handout-get", "id": id})


func on_message(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"handouts":  # in parts
			if bool(msg.get("first", false)):
				_new_entries = []
			_new_entries.append_array(msg["list"] if msg.get("list") is Array else [])
			if bool(msg.get("last", false)):
				entries = _new_entries
				_fill()
				changed.emit()
		"handout-shown":
			read(str(msg.get("id", "")))
			send.call({"type": "handouts-get"})  # the list beside it
		"handout":  # in parts
			if str(msg.get("id", "")) != _asked:
				return
			if bool(msg.get("first", false)):
				_blocks = []
			_blocks.append_array(msg["list"] if msg.get("list") is Array else [])
			if bool(msg.get("last", false)):
				open_id = _asked
				_asked = ""
				_title.text = str(msg.get("name", ""))
				_build()
				_show()
		_:
			edited.emit(msg)


func _show() -> void:
	_list.visible = not is_gm.call()
	panel.visible = true
	_fit()
	_fill()


# Until it is sized by hand: as much of the screen as reading needs, with the game still to be seen around it.
func _fit() -> void:
	var room := get_viewport().get_visible_rect().size
	win.least = Vector2(minf(room.x * 0.85, 1000.0 if _list.visible else 760.0), room.y * 0.86).round()
	win.fit()
	_size_pictures()


func _size_pictures() -> void:
	for p in _page.get_children():
		if p is TextureRect:
			_size_picture(p)


func _fill() -> void:
	_list.clear()
	for e in entries:
		var i := _list.add_item(str(e.get("name", "")))
		_list.set_item_metadata(i, str(e.get("id", "")))
		_list.set_item_tooltip(i, str(e.get("name", "")))
		if open_id.get_slice(".", 0) == str(e.get("id", "")):
			_list.select(i)


func _clear() -> void:
	for c in _page.get_children():
		_page.remove_child(c)
		c.queue_free()
	_scroll.scroll_vertical = 0


func _say(text: String) -> void:
	_clear()
	_title.text = "Handouts"
	_text(text)


func _build() -> void:
	_clear()
	var words := ""
	for b in _blocks + [{}]:
		if b.has("t"):
			words += ("\n\n" if words != "" else "") + str(b["t"])
			continue
		if words != "":
			_text(words)
			words = ""
		if b.has("h"):
			_text("[b]%s[/b]" % str(b["h"]), 24 - 2 * clampi(int(b.get("n", 1)) - 1, 0, 3))
		elif b.has("img"):
			_picture(str(b["img"]))
			if str(b.get("cap", "")) != "":
				_text("[center][i]%s[/i][/center]" % str(b["cap"]).replace("[", "[lb]"))


func _text(bb: String, size := 16) -> void:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.selection_enabled = false
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	_page.add_child(l)
	# The skin's font has no bold and slanted ones of its own.
	var font := l.get_theme_font("normal_font")
	for s in [["bold_font", 0.9, 0.0], ["italics_font", 0.0, 0.2], ["bold_italics_font", 0.9, 0.2]]:
		var v := FontVariation.new()
		v.base_font = font
		v.variation_embolden = s[1]
		v.variation_transform = Transform2D(Vector2(1, s[2]), Vector2(0, 1), Vector2.ZERO)
		l.add_theme_font_override(s[0], v)
	l.add_theme_font_override("mono_font", font)
	for s in ["normal", "bold", "italics", "bold_italics", "mono"]:
		l.add_theme_font_size_override(s + "_font_size", size)
	if panel.theme != null:
		l.add_theme_color_override("default_color", panel.theme.get_color("font_color", "Label"))
	l.text = bb


# A picture, once it is here. A click shows it as large as the screen.
func _picture(path: String) -> void:
	var r := TextureRect.new()
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.tooltip_text = "Click to see it as large as the screen."
	r.gui_input.connect(func(e: InputEvent):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and r.texture != null:
			_big_picture.texture = r.texture
			_big.visible = true
			r.accept_event())
	_page.add_child(r)
	fetch(path, func(t: Texture2D):
		if not is_instance_valid(r):
			return
		if t == null:
			var l := Label.new()
			l.text = "(This picture can't be shown: %s)" % path.get_file()
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			r.add_sibling(l)
			r.queue_free()
			return
		r.texture = t
		_size_picture(r))


# As wide as the page, unless that is more than it has or than fits on the screen.
func _size_picture(r: TextureRect) -> void:
	if r.texture == null:
		return
	var has := r.texture.get_size()
	var wide := panel.size.x - 60.0 - (_list.size.x + 12.0 if _list.visible else 0.0)
	var k := minf(minf(1.0, wide / has.x), maxf(panel.size.y - 90.0, 100.0) / has.y)
	r.custom_minimum_size = Vector2(0, has.y * k)


# done(Texture2D, or null if it can't be shown). path: as Foundry has it.
static func fetch(path: String, done: Callable) -> void:
	var ac = AssetCache.instance
	var key := Flat.key(path)
	if ac == null or key == "":
		done.call(null)
		return
	var ready := func():
		var file: String = ac.local_path(key)
		if file == "" or not FileAccess.file_exists(file):
			done.call(null)
			return
		WorkerThreadPool.add_task(func():
			var img := Flat.read(FileAccess.get_file_as_bytes(file), PICTURE)
			_hand.call_deferred(img, done))
	if ac.missing([key]).is_empty() or not ac.ensure([key], ready):
		ready.call()


static func _hand(img: Image, done: Callable) -> void:
	done.call(ImageTexture.create_from_image(img) if img != null else null)
