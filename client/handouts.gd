extends CanvasLayer
# Handouts: what stands in Foundry's journal and this user may read (rules-bot/journal.js).
# Players: the key "handouts" opens it, with everything they were ever shown on the left; what the
# GM shows opens by itself. The GM has the list in a window of their own (dm_handouts.gd) and
# reads here too. Nothing here knows a game system.

const InputActions := preload("res://input_actions.gd")
const TextBlocks := preload("res://text_blocks.gd")
const GameWindow := preload("res://game_window.gd")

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
var _page: TextBlocks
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
	_page = TextBlocks.new()
	_page.room = func(): return Vector2(panel.size.x - 60.0 - (_list.size.x + 12.0 if _list.visible else 0.0), maxf(panel.size.y - 90.0, 100.0))
	_page.picture_clicked.connect(func(t: Texture2D):
		_big_picture.texture = t
		_big.visible = true)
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
	panel.resized.connect(_page.size_pictures)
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
	_page.size_pictures()


func _fill() -> void:
	_list.clear()
	for e in entries:
		var i := _list.add_item(str(e.get("name", "")))
		_list.set_item_metadata(i, str(e.get("id", "")))
		_list.set_item_tooltip(i, str(e.get("name", "")))
		if open_id.get_slice(".", 0) == str(e.get("id", "")):
			_list.select(i)


func _say(text: String) -> void:
	_title.text = "Handouts"
	_page.say(text)
	_scroll.scroll_vertical = 0


func _build() -> void:
	_page.show_blocks(_blocks)
	_scroll.scroll_vertical = 0


# For the GM's windows (dm_handouts.gd, dm_splash.gd).
static func fetch(path: String, done: Callable) -> void:
	TextBlocks.fetch(path, done)
