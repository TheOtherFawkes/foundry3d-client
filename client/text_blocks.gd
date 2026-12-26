extends VBoxContainer
# Formatted text of Foundry on the screen: headings, words and pictures, as rules-bot/journal.js f3dBlocks
# gives them. Handouts, the description of an item and the character's story are shown with this.

const Flat := preload("res://flat_figure.gd")
const AssetCache := preload("res://asset_cache.gd")
const PICTURE := 4096          # longest side a picture is shown with

signal picture_clicked(picture: Texture2D)

var room := Callable()         # -> Vector2: how big a picture may be. Without it: as wide as this, half the screen high


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 10)
	resized.connect(size_pictures)


func clear() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()


# Plain words of our own.
func say(text: String) -> void:
	clear()
	_text(text.replace("[", "[lb]"))


func show_blocks(blocks: Array) -> void:
	clear()
	var words := ""
	for b in blocks.filter(func(e): return e is Dictionary) + [{}]:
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


func _text(bb: String, font_size := 16) -> void:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.selection_enabled = false
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(l)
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
		l.add_theme_font_size_override(s + "_font_size", font_size)
	l.add_theme_color_override("default_color", get_theme_color("font_color", "Label"))
	l.text = bb


# A picture, once it is here.
func _picture(path: String) -> void:
	var r := TextureRect.new()
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if not picture_clicked.get_connections().is_empty():
		r.tooltip_text = "Click to see it as large as the screen."
		r.gui_input.connect(func(e: InputEvent):
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and r.texture != null:
				picture_clicked.emit(r.texture)
				r.accept_event())
	else:
		r.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(r)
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


func size_pictures() -> void:
	for p in get_children():
		if p is TextureRect:
			_size_picture(p)


# As wide as the page, unless that is more than it has or than fits on the screen.
func _size_picture(r: TextureRect) -> void:
	if r.texture == null:
		return
	var has := r.texture.get_size()
	var most: Vector2 = room.call() if room.is_valid() else Vector2(size.x, get_viewport_rect().size.y / 2.0)
	r.custom_minimum_size = Vector2(0, has.y * minf(minf(1.0, maxf(most.x, 1.0) / has.x), most.y / has.y))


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
