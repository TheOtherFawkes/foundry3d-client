extends CanvasLayer
# The character editor (V opens it). Pick a ready-made character, then change
# any part: head/face, body/clothes, arms, legs, hat, cape and what each hand
# holds, the colour of each part, the size and the build. Main shows a preview
# of the character while this is open and saves the look through the rules bot,
# so every player sees it. The look format is in character_parts.gd.
#
# What the hands hold here is only how the character looks; the weapon used in
# attacks still comes from the character sheet.

const Parts := preload("res://character_parts.gd")
const Modular := preload("res://modular_chars.gd")
const AssetUpload := preload("res://asset_upload.gd")
const Face := preload("res://face_builder.gd")
const HeadShape := Parts.HeadShape
const AutoRigRef := preload("res://auto_rig.gd")
const EyePicker := preload("res://eye_picker.gd")
const Eyes := preload("res://eyes.gd")
const ObjectFigure := preload("res://object_figure.gd")
const CustomModels := preload("res://custom_models.gd")
const LookKind := preload("res://look_kind.gd")
const Moves := preload("res://whole_moves.gd")
const CharacterTabs := preload("res://character_tabs.gd")
const InputActions := preload("res://input_actions.gd")
const OWN_WIDTH := 600.0

const SQUARE := preload("res://models.gd").SQUARE
signal changed(look: Dictionary)   # live preview
signal saved(look: Dictionary)
signal saved_default(look: Dictionary, placed: bool)  # the same for new creatures of its kind; placed: also for those already there
signal cancelled                     # closed without saving
signal reset_view
signal seat_changed(at: Array)      # how they sit on what they ride (riding.gd own_seat), while trying it out
signal eye_picked(key: String, y)   # an eye height was clicked (null = automatic again): saved at once, for the model

var panels                         # set by main: the UI panel manager, may be null
var panel: PanelContainer
var character_tabs := CharacterTabs.new()  # the title row; its tabs only for one's own character (own)
var own := false                   # the Look tab of the Character window
var right_edge := Callable()       # set by main: -> Vector2, the top right corner of that window
var win
var look: Dictionary = {}
var part_lists := {}               # slot -> OptionButton (item metadata = part id)
var kinds: LookKind                 # 3D model, flat picture or object: decides what else shows
var base_list: OptionButton        # Classic (KayKit) or a modular base (item metadata = base id)
var share_check: CheckBox          # the GM: players can choose this model
var flat_note: Label
var _body_fit := {}                # size, turn ... of the body, while an object with its own shows
var stand := {}                    # what whoever is dressed has from its kind (open)
var fit_boxes := {}                # "turn", "tip", "lift" -> their slider
var walk_list: OptionButton
var own_moves: CheckBox
var turn_rows: Array = []          # rows a flat picture has no use for
var import_note: Label
var import_fix: HBoxContainer      # Up, Turn, Base: only for figures
var random_button: Button
var art := ""                      # the Foundry avatar of whom we dress ("" = not known yet)
var preset_grid: GridContainer      # "Start from" buttons for the chosen kind
var slot_box: VBoxContainer         # the part rows (rebuilt when the kind changes)
var extras_box: VBoxContainer       # modular add-ons, one tick box each
var extra_checks := {}              # part id -> CheckBox
var _rows_for := "-"                # the base the rows were built for
var hold_boxes := {}               # hand -> what unfolds under its row: how the item sits in it (Parts.HOLD)
var hold_sliders := {}             # "right:x" ... -> HSlider
var hold_buttons := {}             # hand -> the button that unfolds it
var color_buttons := {}            # slot -> ColorPickerButton
var size_slider: HSlider
var width_slider: HSlider
var height_slider: HSlider
var shape_sliders := {}            # body proportion -> HSlider
var face_controls := {}            # face key -> OptionButton, HSlider or ColorPickerButton
var head_choice := {}              # "own" / "made" -> Button: which head the Face tab is about
var head_choice_row: Control
var own_box: VBoxContainer         # the model's own head: sliders and its colours (head_shape.gd)
var made_box: VBoxContainer        # the head made in code (face_builder.gd)
var head_sliders := {}             # HeadShape.NUMBERS key -> HSlider
var head_colors: VBoxContainer
var _shown: WeakRef                # the character in the preview
var _own_colors := []              # the colours that head has as made
var _own_head := ""                # the head to go back to from the one made in code
var tabs: TabContainer
var face_view := false             # the Face tab is open: look_camera.gd moves closer
var saved_look := {}               # the look as opened (Reset goes back to its body sliders)
var leave := Callable()        # set by main.gd: (then) closes this, asks first if something isn't saved
var _ask: ConfirmationDialog
var _answer := Callable()
var touched := {}                  # what was changed since: with several creatures picked only that goes to the others (over)
var default_button: Button         # only for creatures
var placed_check: CheckBox
var seat_sliders: Array = []        # height, forward, right, turn
var eye_label: Label
var eye_picker: EyePicker         # click the eyes on a front view
var _eye_asked := {}               # models whose picker already opened by itself
var status: Label
var _updating := false             # filling the controls: don't report changes
var models                         # set by main: custom_models.gd (imports, uploads)
var is_gm := func() -> bool: return false  # set by main
var send: Callable                 # set by main: a message to the rules bot
var import_dialog: FileDialog
var import_info: Label
var import_up: OptionButton
var import_turn: OptionButton
var import_base: OptionButton
var import_redo: Button
var import_clear: Button
var _import_path := ""

const GameWindow := preload("res://game_window.gd")
const HANDS := "Hands here are just looks; attacks use your sheet's weapon."
const UP_CHOICES := ["auto", "y", "z"]
const TURN_CHOICES := ["auto", 0, 90, 180, 270]
const BASE_CHOICES := [-1.0, 0.0, 0.02, 0.04, 0.06, 0.08, 0.1, 0.12]


func _ready() -> void:
	layer = 10  # over the GM's windows and tool strip, which would take its clicks
	panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.17, 0.17, 0.2)
	bg.set_corner_radius_all(4)
	panel.add_theme_stylebox_override("panel", bg)
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	box.add_child(character_tabs)
	_label(box, "Drag: turn and tilt.  Right-drag: move.  Wheel: zoom.")
	kinds = LookKind.new()
	kinds.changed.connect(_on_kind)
	box.add_child(kinds)
	share_check = CheckBox.new()
	share_check.text = "Players can choose this model"
	share_check.focus_mode = Control.FOCUS_NONE
	share_check.visible = false
	share_check.tooltip_text = "Off: it is not in the players' lists. Whoever already looks like this keeps it."
	box.add_child(share_check)
	share_check.toggled.connect(func(on: bool):
		if not _updating:
			send.call({"type": "shared-model-set", "id": _shared_now().get("id", ""), "hidden": not on})
	)
	flat_note = _label(box, "You can also drop a picture on this window. The avatar in Foundry stays as it is.")
	flat_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	flat_note.custom_minimum_size = Vector2(380, 0)
	var outer := box
	tabs = TabContainer.new()
	tabs.custom_minimum_size = Vector2(420, 495)
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.tab_changed.connect(_on_tab_changed)
	outer.add_child(tabs)
	box = _tab_page("Parts")

	var kind_row := HBoxContainer.new()
	box.add_child(kind_row)
	_label(kind_row, "Figure").custom_minimum_size = Vector2(110, 0)
	base_list = OptionButton.new()
	base_list.focus_mode = Control.FOCUS_NONE
	base_list.custom_minimum_size = Vector2(250, 0)
	base_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	base_list.fit_to_longest_item = false
	base_list.tooltip_text = "Classic = the small KayKit figures. The others come from the character packs in the asset library."
	refill_figures()
	base_list.item_selected.connect(func(i: int): _use_base(str(base_list.get_item_metadata(i))))
	kind_row.add_child(base_list)
	box.add_child(HSeparator.new())
	_label(box, "Start from")
	preset_grid = GridContainer.new()
	preset_grid.columns = 3
	box.add_child(preset_grid)

	box.add_child(HSeparator.new())
	slot_box = VBoxContainer.new()
	slot_box.add_theme_constant_override("separation", 5)
	box.add_child(slot_box)
	extras_box = VBoxContainer.new()
	box.add_child(extras_box)

	_build_face_tab(_tab_page("Face"))

	box = _tab_page("Size & shape")
	size_slider = _slider(box, "Size", Parts.MIN_SIZE, Parts.MAX_SIZE, func(v: float): _set_num("size", v))
	width_slider = _slider(box, "Build (slim - stocky)", Parts.MIN_WIDTH, Parts.MAX_WIDTH, func(v: float): _set_num("width", v))
	height_slider = _slider(box, "Height (50 = normal)", 1, 100, func(v: float):
		if not _updating:
			look["height"] = int(v)
			touched["height"] = true
			changed.emit(look.duplicate(true)))
	height_slider.step = 1
	height_slider.tooltip_text = "1 = half size, 50 = normal, 100 = double size. Everyone sees it."
	for f in [["turn", "Turn (degrees)", -180, 180, 5, "It faces the wrong way? Turn it until it looks at you here."],
			["tip", "Tip over (degrees)", -180, 180, 5, "It lies on its face or stands on its tail? 90 or -90 usually puts it right. A flat picture turns like a wheel."],
			["lift", "Above the ground", 0, 3, 0.05, "In squares: for whatever flies or hovers."]]:
		var key: String = f[0]
		var s := _slider(box, f[1], f[2], f[3], func(v: float): _set_num(key, v))
		s.step = f[4]
		s.tooltip_text = f[5]
		fit_boxes[key] = s
		if key == "turn":
			turn_rows.append(s.get_parent())
	var walk_row := HBoxContainer.new()
	box.add_child(walk_row)
	_label(walk_row, "Gets along").custom_minimum_size = Vector2(160, 0)
	walk_list = OptionButton.new()
	walk_list.focus_mode = Control.FOCUS_NONE
	walk_list.tooltip_text = "How it moves when it has no walk of its own."
	for g in Moves.GAITS:
		walk_list.add_item(Moves.GAITS[g]["label"])
	walk_list.item_selected.connect(func(i: int):
		look["walk"] = Moves.GAITS.keys()[i]
		touched["walk"] = true
		changed.emit(look.duplicate(true)))
	walk_row.add_child(walk_list)
	own_moves = CheckBox.new()
	own_moves.text = "Its own animations"
	own_moves.tooltip_text = "Off: it moves only as a whole (hops, leans, tips over), even if its model has animations."
	own_moves.focus_mode = Control.FOCUS_NONE
	own_moves.toggled.connect(func(on: bool):
		if _updating:
			return
		touched["whole"] = true
		if on:
			look.erase("whole")
		else:
			look["whole"] = 1
		changed.emit(look.duplicate(true)))
	walk_row.add_child(own_moves)
	var eye_row := HBoxContainer.new()
	box.add_child(eye_row)
	_label(eye_row, "Eye height").custom_minimum_size = Vector2(160, 0)
	_button(eye_row, "Set eye height...", func(): eye_picker.open(look)).tooltip_text = "Click the eyes on a front view. Saved with the model, for everyone who uses it."
	eye_label = _label(eye_row, "")
	for k in Parts.SHAPES:
		var key: String = k
		shape_sliders[k] = _slider(box, Parts.SHAPES[k][0], Parts.SHAPES[k][1], Parts.SHAPES[k][2],
			func(v: float): _set_shape(key, v))
	var body_row := HBoxContainer.new()
	box.add_child(body_row)
	_confirm_button(body_row, "Reset", "Click again: back to saved", func():
		_body_from(saved_look)
		for k in BODY_KEYS + ["whole"]:
			touched.erase(k)).tooltip_text = "Everything on this tab back to the saved look."
	_confirm_button(body_row, "Default", "Click again: all to normal", func(): _body_from(_plain())).tooltip_text = "Everything on this tab back to normal."

	_build_import(_tab_page("Your own 3D file"))
	_build_seat(_tab_page("Seat"))
	box = outer
	var row := HBoxContainer.new()
	box.add_child(row)
	random_button = _button(row, "Random", _randomize)
	random_button.tooltip_text = "Any mix of parts, colours and sizes."
	_button(row, "Save", save).tooltip_text = "Keeps this look, for everyone."
	default_button = _button(row, "Save as default for this kind", func():
		if _ready_to_save():
			saved_default.emit(look.duplicate(true), placed_check.button_pressed))
	default_button.tooltip_text = "Saves it, and every new creature of this kind then looks the same: picture or model, size, height and shape.\nHas the kind several looks (Looks of its kind...), it changes the one this creature has."
	_button(row, "Cancel", func(): leave.call(Callable())).tooltip_text = "Closes this without saving. It asks first if something was changed."
	_button(row, "Reset view", func(): reset_view.emit()).tooltip_text = "The camera back to the front, with the whole character in view."
	placed_check = CheckBox.new()
	placed_check.text = "As default: also change the ones already placed"
	placed_check.tooltip_text = "With Save as default for this kind: all creatures of the kind that are already there change too, in every scene. Has the kind several looks, only those with the changed one do."
	placed_check.focus_mode = Control.FOCUS_NONE
	row = HBoxContainer.new()
	box.add_child(row)
	row.add_child(placed_check)
	status = _label(box, HANDS)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.custom_minimum_size = Vector2(360, 0)
	_ask = ConfirmationDialog.new()
	_ask.title = "The look isn't saved"
	_ask.dialog_autowrap = true
	_ask.min_size = Vector2i(460, 0)
	_ask.ok_button_text = "Save"
	_ask.cancel_button_text = "Keep editing"
	_ask.add_button("Don't save", true, "lose")
	_ask.confirmed.connect(func(): _answer.call(true))
	_ask.custom_action.connect(func(_a):
		_ask.hide()
		_answer.call(false))
	add_child(_ask)
	eye_picker = EyePicker.new()
	eye_picker.position = Vector2(480, 12)
	add_child(eye_picker)
	eye_picker.picked.connect(func(k: String, y):
		eye_picked.emit(k, y)
		eye_label.text = "clicked" if y != null else "automatic")
	panel.visible = false
	win = GameWindow.keep(panel, "player.look", character_tabs.title, [tabs])  # (on a low screen the tabs give way: Save stays in sight)
	_place()


# One's own: where the Character window is, at its right side, so that the figure stands on the left as
# on the other tabs. Creatures: clear of the GM's bars.
func _place() -> void:
	InputActions.bind_text(character_tabs.title, "text", "LOOK" if own else "LOOK   ({cancel} closes)")
	if own:
		win.use("player.character_look", Vector2(OWN_WIDTH, 0), func() -> Vector2:
			var corner: Vector2 = right_edge.call()
			return Vector2(maxf(corner.x - maxf(panel.size.x, OWN_WIDTH), 8.0), corner.y))
		eye_picker.position = Vector2(12, 12)
	else:
		win.use("player.look", Vector2.ZERO, func() -> Vector2:
			return Vector2(12, 12) if panels == null else Vector2(maxf(12.0, panels.margins["left"] + 6), maxf(12.0, panels.margins["top"] + 6)))
		eye_picker.position = Vector2(480, 12)


# What was changed and not saved yet, to go on with later; {} = nothing.
func draft() -> Dictionary:
	return {} if touched.is_empty() and look == saved_look else {"look": look.duplicate(true), "touched": touched.duplicate()}


func save() -> bool:
	if not _ready_to_save():
		return false
	saved.emit(look.duplicate(true))
	return true


# Something was changed: keep it? answer(true) = save it, answer(false) = lose it; nothing = go on here.
func ask(answer: Callable) -> void:
	_answer = answer
	_ask.dialog_text = "Save it, and everyone sees the new look. Don't save, and your changes are lost."
	_ask.theme = panel.theme  # (a window doesn't get it from what it is in)
	_ask.popup_centered()


func go_on(with: Dictionary) -> void:
	look = with["look"].duplicate(true)
	touched = with["touched"].duplicate()
	_fill()
	changed.emit(look.duplicate(true))
	status.text = "Not saved yet."


func is_open() -> bool:
	return panel.visible


func refill_figures() -> void:
	base_list.clear()
	base_list.add_item("Classic (KayKit)")
	base_list.set_item_metadata(0, "")
	for id in Modular.base_list():
		var b: Dictionary = Modular.bases[id]
		base_list.add_item(str(b["label"]) + (" (local pack)" if b["external"] else ""))
		base_list.set_item_metadata(base_list.item_count - 1, id)
	for m in CustomModels.shared:
		if not m["whole"]:
			base_list.add_item(m["name"])
			base_list.set_item_metadata(base_list.item_count - 1, "model:" + m["id"])
	_select_figure()


func _select_figure() -> void:
	var want = "model:" + look["model"] if look.get("model", "") != "" else look.get("base", "")
	base_list.select(0)
	for i in base_list.item_count:
		if str(base_list.get_item_metadata(i)) == want:
			base_list.select(i)
	_show_share()


func _shared_now() -> Dictionary:
	var id = look["obj"].substr(6) if look.has("obj") else look.get("model", "")
	for m in CustomModels.shared:
		if m["id"] == id:
			return m
	return {}


func _show_share() -> void:
	share_check.visible = is_gm.call() and not _shared_now().is_empty()
	share_check.set_pressed_no_signal(not _shared_now().get("hidden", false))


# creature: with "Save as default for this kind".
# of_kind: height, turn, tip and lift the creature has from its kind (looks_window.gd).
# mine: the tabs of the Character window, [] for a creature.
func open(current: Dictionary, picture := "", creature := false, of_kind := {}, mine := []) -> void:
	own = not mine.is_empty()
	character_tabs.set_tabs(mine)
	character_tabs.show_current(CharacterTabs.LOOK)
	_place()
	stand = of_kind
	default_button.visible = creature
	placed_check.visible = creature
	placed_check.button_pressed = false
	touched = {}
	art = picture
	kinds.avatar = art
	look = Parts.clean(current)
	saved_look = look.duplicate(true)
	_body_fit = {}
	kinds.show_choice(LookKind.MODEL, "")
	tabs.current_tab = 0
	status.text = HANDS
	refill_figures()
	_fill()
	show_seat([])
	panel.visible = true


# Off (Selection > Breathes and walks): how it gets along counts for nothing.
func set_lively(on: bool) -> void:
	walk_list.disabled = not on
	walk_list.tooltip_text = "How it moves when it has no walk of its own." if on else "It glides: Breathes and walks is off for it (the GM's Selection window)."


func close() -> void:
	panel.visible = false
	_ask.hide()
	eye_picker.close()


# The Foundry avatar of whom we dress became known, or changed.
func set_art(path: String) -> void:
	art = path
	kinds.avatar = path
	if look.has("flat") and not look.has("pic") and str(look.get("art", "")) != path:
		look["art"] = path
		changed.emit(look.duplicate(true))


# The character as shown now: where its eye height comes from. Eyes that can't be
# found ask for a click, once per model.
func show_eyes(model: Node3D) -> void:
	_shown = weakref(model) if model != null else null
	_find_colors()
	var key := Eyes.key_of(model)
	if model == null or key == "":
		eye_label.text = ""
		return
	var missing: bool = Eyes.of(model)["how"] == "none" and not Eyes.saved.has(key)
	eye_label.text = "clicked" if Eyes.saved.has(key) else "not found: click them" if missing else "automatic"
	if eye_picker.visible and eye_picker.key != key:
		eye_picker.open(look)
	elif missing and not _eye_asked.has(key):
		_eye_asked[key] = true
		eye_picker.open(look)


# Only once the Face tab shows them: on a big model it takes a moment.
func _find_colors() -> void:
	if not head_colors.is_visible_in_tree():
		return
	var model = _shown.get_ref() if _shown != null else null
	var colors := HeadShape.colors_of(model) if model != null else []
	if colors != _own_colors:   # (not while one of them is being picked)
		_own_colors = colors
		_show_head_colors()


func set_status(text: String) -> void:
	status.text = text


func _ready_to_save() -> bool:
	if kinds.missing():
		status.text = "Choose an object first."
		return false
	status.text = "Saving ..."
	return true


# The look `own` with only what was changed here: how the other picked creatures get it, so that
# each keeps its own picture, outfit and so on.
func over(own: Dictionary) -> Dictionary:
	var out := own.duplicate(true)
	if touched.has("kind"):
		var was_object := out.has("obj")
		for k in ["flat", "pic", "art", "obj"]:
			out.erase(k)
			if look.has(k) and k != "art":
				out[k] = look[k]
		if look.has("obj") or was_object:  # (what makes one object fit doesn't fit anything else)
			for k in ObjectFigure.FIT_KEYS:
				out.erase(k)
				if look.has(k):
					out[k] = look[k]
	if touched.has("figure"):
		for k in ["base", "parts", "tint", "extras", "face", "head", "colors", "hold", "model"]:
			out.erase(k)
			if look.has(k):
				out[k] = look[k].duplicate(true) if look[k] is Dictionary or look[k] is Array else look[k]
	for k in BODY_KEYS + ["whole"]:
		if touched.has(k):
			out.erase(k)
			if look.has(k):
				out[k] = look[k].duplicate(true) if look[k] is Dictionary else look[k]
	# Parts only fit the body they are made for; what the hands hold fits all.
	var same_body := str(out.get("base", "")) == str(look.get("base", ""))
	for key in touched:
		var group := str(key).get_slice(":", 0)
		var k := str(key).substr(group.length() + 1)
		if k == "":
			continue
		if group == "extras":
			if same_body and out.has("extras"):
				(out["extras"] as Array).erase(k)
				if (look.get("extras", []) as Array).has(k):
					out["extras"].append(k)
			continue
		if group == "parts" and not same_body and not k in Modular.HAND_SLOTS:
			continue
		if not out.has(group):
			out[group] = {}
		if (look[group] as Dictionary).has(k):
			out[group][k] = look[group][k]
		else:
			(out[group] as Dictionary).erase(k)
	return Parts.clean(out)


# Another figure altogether, instead of a picture or an object.
func _touch_figure() -> void:
	for k in touched.keys():
		if str(k).get_slice(":", 0) in ["parts", "tint", "extras", "face", "head", "colors"]:
			touched.erase(k)
	touched["figure"] = true
	touched["kind"] = true


# The head's shape and colours and what was fitted into the hands were made for the figure before.
func _forget_head() -> void:
	for k in ["head", "colors", "hold"]:
		look[k] = {}


func _use_preset(model: String) -> void:
	look = _keep_body(Parts.preset(model))   # (an imported model is dropped too)
	_touch_figure()
	_fill()
	changed.emit(look.duplicate(true))


# A modular outfit (preset id, "" = the body as it comes) on the chosen body.
func _use_outfit(preset_id: String) -> void:
	look = _keep_body(Parts.clean(Modular.base_look(str(look.get("base", "")), preset_id)))
	_touch_figure()
	_fill()
	changed.emit(look.duplicate(true))


# Another figure: classic ("") or a modular base, in the first of its outfits.
func _use_base(base_id: String) -> void:
	if base_id.begins_with("model:"):
		_use_shared(base_id.substr(6))
		return
	if _updating or (base_id == str(look.get("base", "")) and str(look["parts"].get("body", "")) != "" and str(look.get("model", "")) == ""):
		return
	_touch_figure()
	if base_id == "":
		look = _keep_body(Parts.preset(""))
	else:
		var outfits := Modular.presets_for(base_id)
		look = _keep_body(Parts.clean(Modular.base_look(base_id, outfits[0] if not outfits.is_empty() else "")))
	_fill()
	changed.emit(look.duplicate(true))


func _use_shared(id: String) -> void:
	if _updating or str(look.get("model", "")) == id:
		return
	_leave_object()
	_forget_head()
	look["model"] = id
	_touch_figure()
	look.erase("flat")
	look.erase("art")
	if look.has("base"):
		look = _keep_body(Parts.clean(_classic_with(look)))
	_fill()
	changed.emit(look.duplicate(true))


# The buttons at the top. The parts stay in the look while something else shows, for when it
# is a 3D model again.
func _on_kind() -> void:
	match kinds.kind:
		LookKind.OBJECT:
			if kinds.object == "":
				_show_kind()  # nothing changes until one is chosen
			else:
				_use_object(kinds.object)
			return
		LookKind.FLAT:
			_leave_object()
			touched["kind"] = true
			look["flat"] = 1
			look["art"] = art
			look.erase("pic")
			if kinds.picture != "":
				look["pic"] = kinds.picture
				look["art"] = kinds.picture
		LookKind.MODEL:
			_leave_object()
			touched["kind"] = true
			look.erase("flat")
			look.erase("art")
			if str(look["parts"].get("body", "")) == "" and str(look.get("model", "")) == "" and not look.has("base"):
				look = _keep_body(Parts.preset(""))
	_fill()
	changed.emit(look.duplicate(true))


# The body's own size, turn and so on again, in place of what made the object fit.
func _leave_object() -> void:
	if not look.has("obj"):
		return
	look.erase("obj")
	look.erase("whole")
	var plain := _plain()
	for k in ObjectFigure.FIT_KEYS:
		if _body_fit.has(k) or plain.has(k):
			look[k] = _body_fit.get(k, plain.get(k))


# An object instead of a body, as it was made to fit the last time.
func _use_object(kind: String) -> void:
	if not look.has("obj"):
		_body_fit = {}
		for k in ObjectFigure.FIT_KEYS:
			if look.has(k):
				_body_fit[k] = look[k]
	look.erase("flat")
	look.erase("art")
	look.erase("whole")
	look["obj"] = kind
	touched["kind"] = true
	for k in ["turn", "tip", "lift"]:
		look[k] = float(stand.get(k, 0.0))
	look.merge(ObjectFigure.look_for(kind), true)
	look = Parts.clean(look)
	_fill()
	changed.emit(look.duplicate(true))


# Only what the chosen kind can use shows.
func _show_kind() -> void:
	var figure: bool = kinds.kind == LookKind.MODEL
	var flat: bool = kinds.kind == LookKind.FLAT
	flat_note.visible = flat
	var now := tabs.current_tab
	tabs.set_tab_hidden(0, not figure)
	tabs.set_tab_hidden(1, not figure)
	tabs.set_tab_hidden(3, flat)
	if tabs.is_tab_hidden(now):
		now = 0 if figure else 2
	tabs.current_tab = now
	for row in turn_rows:
		row.visible = not flat
	own_moves.visible = not flat
	for k in shape_sliders:
		(shape_sliders[k].get_parent() as Control).visible = figure  # the others have no arms to lengthen
	random_button.visible = figure
	if status.text == HANDS or status.text == "":
		status.text = HANDS if figure else ""
	import_note.text = "A person in a T-pose or A-pose gets the game's animations. (An animal or a thing? Choose Object at the top.)" if figure \
			else "Used as it is: an animal, a thing, or a model with its own animations. Without any it moves as a whole."
	import_fix.visible = figure
	import_clear.visible = figure


# Size, build, height and proportions stay when the parts change.
func _keep_body(new_look: Dictionary) -> Dictionary:
	for k in ["size", "width", "height", "shape"]:
		if look.has(k):
			new_look[k] = look[k]
	for k in ["turn", "tip", "lift"]:
		if stand.has(k):
			new_look[k] = stand[k]
	return new_look


# A look nobody changed yet, as its kind stands.
func _plain() -> Dictionary:
	return Parts.clean({}).merged(stand, true)


# Without what is only its kind's: what else is to look like that, of any kind (object_figure.gd remember).
func without_kind(l: Dictionary) -> Dictionary:
	var out := l.duplicate()
	for k in stand:
		if out.has(k) and float(out[k]) == float(stand[k]):
			out.erase(k)
	return out


# The part rows, extras and outfit buttons for the current body.
func _build_rows() -> void:
	var base_id := str(look.get("base", ""))
	if base_id == _rows_for:
		return
	_rows_for = base_id
	for c in slot_box.get_children() + extras_box.get_children() + preset_grid.get_children():
		c.get_parent().remove_child(c)
		c.queue_free()
	part_lists.clear()
	color_buttons.clear()
	hold_sliders.clear()
	hold_boxes.clear()
	hold_buttons.clear()
	extra_checks.clear()
	var modular := base_id != ""
	if modular:
		_button(preset_grid, "Body only", func(): _use_outfit(""))
		for pid in Modular.presets_for(base_id):
			var id: String = pid
			_button(preset_grid, str(Modular.presets[id]["label"]), func(): _use_outfit(id))
	else:
		for model in Parts.preset_order_loaded():
			var m: String = model
			_button(preset_grid, m.replace("_", " "), func(): _use_preset(m))
	var slots: Array = Modular.SLOTS if modular else Parts.SLOTS
	if modular:
		_slot_row("skin", "Skin", [])
	for slot in slots:
		var ids: Array
		if slot in Modular.HAND_SLOTS or not modular:
			ids = Parts.parts_for(slot)
		else:
			ids = Modular.parts_for(base_id, slot)
		if modular and ids.is_empty():
			continue  # this body's packs have nothing for it
		_slot_row(slot, Modular.SLOT_NAMES[slot] if modular else Parts.SLOT_NAMES[slot], ids)
	if modular:
		var extras := Modular.parts_for(base_id, "extra")
		if not extras.is_empty():
			extras_box.add_child(HSeparator.new())
			_label(extras_box, "Extras (add-ons: belts, bracers, packs ...)")
			for id in extras:
				var pid: String = id
				var cb := CheckBox.new()
				cb.text = str(Modular.parts[pid]["label"])
				cb.focus_mode = Control.FOCUS_NONE
				cb.toggled.connect(func(on: bool): _set_extra(pid, on))
				extras_box.add_child(cb)
				extra_checks[pid] = cb


# One part row: label, part list (none for "skin"), colour, reset.
func _slot_row(slot: String, title: String, ids: Array) -> void:
	var row := HBoxContainer.new()
	slot_box.add_child(row)
	var l := _label(row, title)
	l.custom_minimum_size = Vector2(110, 0)
	if slot != "skin":
		var list := OptionButton.new()
		list.focus_mode = Control.FOCUS_NONE
		list.custom_minimum_size = Vector2(210, 0)
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.fit_to_longest_item = false
		list.add_item("(none)")
		list.set_item_metadata(0, "")
		var modular := look.has("base") and not slot in Modular.HAND_SLOTS
		for id in ids:
			list.add_item(str(Modular.parts[id]["label"]) if modular else str(Parts.parts[id]["label"]))
			list.set_item_metadata(list.item_count - 1, id)
		list.item_selected.connect(func(i: int): _set_part(slot, str(list.get_item_metadata(i))))
		row.add_child(list)
		part_lists[slot] = list
	var cb := ColorPickerButton.new()
	cb.custom_minimum_size = Vector2(36, 0)
	cb.focus_mode = Control.FOCUS_NONE
	cb.edit_alpha = false
	cb.tooltip_text = "Colour (white = as made)"
	cb.color_changed.connect(func(c: Color): _set_tint(slot, c))
	row.add_child(cb)
	color_buttons[slot] = cb
	var reset := _button(row, "x", func(): _set_tint(slot, Color.WHITE, true))
	reset.tooltip_text = "Original colours"
	if slot in Modular.HAND_SLOTS:
		_hold_rows(row, slot)
	if slot == "left":
		_button(slot_box, "Swap hands", _swap_hands).tooltip_text = "What the right hand holds goes in the left one, and the other way round."


# How the item sits in this hand: unfolds under its row.
func _hold_rows(row: Control, hand: String) -> void:
	var box := VBoxContainer.new()
	box.visible = false
	var b := _button(row, "Fit...", func(): box.visible = not box.visible)
	b.tooltip_text = "It doesn't sit right in the hand? Move, turn and size it here. Kept with the look, for everyone."
	slot_box.add_child(box)
	for k in Parts.HOLD:
		var key: String = k
		var h: Array = Parts.HOLD[k]
		var s := _slider(box, "   " + h[0], h[1], h[2], func(v: float): _set_hold(hand, key, v))
		s.step = 0.05 if key == "s" else 0.5 if key in ["x", "y", "z"] else 1.0
		s.tooltip_text = h[4]
		(s.get_parent().get_child(0) as Label).custom_minimum_size = Vector2(200, 0)
		hold_sliders[hand + ":" + key] = s
	var back := _button(box, "Back in the hand as made", func():
		(look["hold"] as Dictionary).erase(hand)
		touched["hold:" + hand] = true
		_fill()
		changed.emit(look.duplicate(true)))
	back.tooltip_text = "Forgets the numbers above."
	box.add_child(HSeparator.new())
	hold_boxes[hand] = box
	hold_buttons[hand] = b


func _swap_hands() -> void:
	for k in ["parts", "tint", "hold"]:
		var d: Dictionary = look[k]
		var was := [d.get("right"), d.get("left")]
		for i in 2:
			var hand: String = ["left", "right"][i]
			d.erase(hand)
			if was[i] != null:
				d[hand] = was[i]
			touched[k + ":" + hand] = true
	_fill()
	changed.emit(look.duplicate(true))


func _set_hold(hand: String, key: String, v: float) -> void:
	if _updating:
		return
	if not (look["hold"] as Dictionary).has(hand):
		look["hold"][hand] = {}
	look["hold"][hand][key] = snappedf(v, 0.01)
	touched["hold:" + hand] = true
	changed.emit(look.duplicate(true))


func _set_extra(id: String, on: bool) -> void:
	if _updating:
		return
	var ex: Array = look.get("extras", [])
	if on and not ex.has(id) and ex.size() < Modular.MAX_EXTRAS:
		ex.append(id)
	elif not on:
		ex.erase(id)
	look["extras"] = ex
	touched["extras:" + id] = true
	changed.emit(look.duplicate(true))


func _set_part(slot: String, id: String) -> void:
	if _updating:
		return
	look["parts"][slot] = id
	touched["parts:" + slot] = true
	_show_holds()
	_show_head()
	changed.emit(look.duplicate(true))


# An empty hand has nothing to fit.
func _show_holds() -> void:
	for hand in hold_buttons:
		var has: bool = str(look["parts"].get(hand, "")) != ""
		hold_buttons[hand].visible = has
		if not has:
			hold_boxes[hand].visible = false


func _set_tint(slot: String, c: Color, refill := false) -> void:
	if _updating:
		return
	touched["tint:" + slot] = true
	if c.is_equal_approx(Color.WHITE):
		look["tint"].erase(slot)
	else:
		look["tint"][slot] = c.to_html(false)
	if refill:
		_fill()
	changed.emit(look.duplicate(true))


func _set_shape(key: String, v: float) -> void:
	if _updating:
		return
	look["shape"][key] = snappedf(v, 0.01)
	touched["shape:" + key] = true
	changed.emit(look.duplicate(true))


# A face setting changes; the custom head goes on if it wasn't.
func _set_face(key: String, v) -> void:
	if _updating:
		return
	look["face"][key] = v
	touched["face:" + key] = true
	if look["parts"].get("head", "") != Parts.CUSTOM_HEAD:
		_use_custom_head()
		_fill()
	changed.emit(look.duplicate(true))


func _build_face_tab(box: VBoxContainer) -> void:
	head_choice_row = HBoxContainer.new()
	box.add_child(head_choice_row)
	var group := ButtonGroup.new()
	for c in [["own", "The model's own head", "Shapes and colours the head it has."],
			["made", "A head made of shapes", "Another head: eyes, hair, beard, horns and more to choose from."]]:
		var b := _button(head_choice_row, c[1], _choose_head.bind(c[0]))
		b.toggle_mode = true
		b.button_group = group
		b.tooltip_text = c[2]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for state in ["pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(state, (kinds._buttons[LookKind.MODEL] as Button).get_theme_stylebox("pressed"))
		head_choice[c[0]] = b
	own_box = VBoxContainer.new()
	box.add_child(own_box)
	_build_own_head(own_box)
	made_box = VBoxContainer.new()
	box.add_child(made_box)
	box = made_box
	_button(box, "Random face", _random_face)
	for k in Face.COLORS:
		var key: String = k
		var r := HBoxContainer.new()
		box.add_child(r)
		_label(r, Face.COLORS[k][0]).custom_minimum_size = Vector2(160, 0)
		var cb := ColorPickerButton.new()
		cb.custom_minimum_size = Vector2(60, 26)
		cb.focus_mode = Control.FOCUS_NONE
		cb.edit_alpha = false
		cb.color_changed.connect(func(c: Color): _set_face(key, c.to_html(false)))
		r.add_child(cb)
		face_controls[k] = cb
	# Each style, then the sliders that belong to it.
	var groups := [
		["hair_style", ["hair_len"]], ["beard_style", ["beard_len"]],
		["eye_style", ["eye_size", "eye_gap", "eye_y", "eye_tilt"]], ["brow_style", ["brow_y"]],
		["nose_style", ["nose_size", "nose_y"]], ["mouth_style", ["mouth_w", "mouth_y"]],
		["ear_style", ["ear_size"]], ["horns", ["horn_size"]], ["tusks", []],
		["", ["head_w", "head_h", "jaw", "chin", "cheeks"]],
	]
	for g in groups:
		box.add_child(HSeparator.new())
		if g[0] != "":
			var key: String = g[0]
			var r := HBoxContainer.new()
			box.add_child(r)
			_label(r, Face.STYLE_LABELS[key]).custom_minimum_size = Vector2(160, 0)
			var ob := OptionButton.new()
			ob.focus_mode = Control.FOCUS_NONE
			for st in Face.STYLES[key]:
				ob.add_item(str(st).capitalize())
			ob.item_selected.connect(func(i: int): _set_face(key, Face.STYLES[key][i]))
			r.add_child(ob)
			face_controls[key] = ob
		for n in g[1]:
			var key: String = n
			face_controls[n] = _slider(box, Face.NUMBERS[n][0], Face.NUMBERS[n][1], Face.NUMBERS[n][2],
				func(v: float): _set_face(key, snappedf(v, 0.01)))


func _build_own_head(box: VBoxContainer) -> void:
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Random face", _random_own_head)
	_button(row, "As made", func():
		for k in look["head"]:
			touched["head:" + k] = true
		for k in look["colors"]:
			touched["colors:" + k] = true
		look["head"] = {}
		look["colors"] = {}
		_fill()
		changed.emit(look.duplicate(true))).tooltip_text = "Forgets the shape and colours below."
	for k in HeadShape.NUMBERS:
		var key: String = k
		var n: Array = HeadShape.NUMBERS[k]
		var s := _slider(box, n[0], n[1], n[2], func(v: float):
			if _updating:
				return
			touched["head:" + key] = true
			if absf(v) < 0.005:
				(look["head"] as Dictionary).erase(key)
			else:
				look["head"][key] = snappedf(v, 0.01)
			changed.emit(look.duplicate(true)))
		s.tooltip_text = n[3]
		head_sliders[k] = s
	head_colors = VBoxContainer.new()
	box.add_child(head_colors)
	head_colors.visibility_changed.connect(_find_colors)


func _random_own_head() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for k in HeadShape.NUMBERS:
		look["head"][k] = snappedf(clampf(rng.randfn(0.0, 0.4), HeadShape.NUMBERS[k][1], HeadShape.NUMBERS[k][2]), 0.01)
		touched["head:" + k] = true
	_fill()
	changed.emit(look.duplicate(true))


# "own" or "made" was clicked at the top of the Face tab.
func _choose_head(which: String) -> void:
	var now := str(look["parts"].get("head", ""))
	if which == "made":
		_use_custom_head()
	elif now == Parts.CUSTOM_HEAD:
		look["parts"]["head"] = _own_head if _own_head != "" else str(Parts.preset("Knight")["parts"]["head"])
		touched["parts:head"] = true
	_fill()
	changed.emit(look.duplicate(true))


# Only what belongs to the head in use.
func _show_head() -> void:
	var classic: bool = str(look.get("base", "")) == "" and str(look.get("model", "")) == ""
	var now := str(look["parts"].get("head", ""))
	var made := classic and now == Parts.CUSTOM_HEAD
	if classic and not made and now != "":
		_own_head = now
	head_choice_row.visible = classic
	head_choice["made" if made else "own"].set_pressed_no_signal(true)
	own_box.visible = not made
	made_box.visible = made


# A button for each colour the head has as made. None where its texture is painted.
func _show_head_colors() -> void:
	for c in head_colors.get_children():
		head_colors.remove_child(c)
		c.queue_free()
	if _own_colors.is_empty():
		return
	_label(head_colors, "Colours of this head: click one to change it.")
	var row := HFlowContainer.new()
	head_colors.add_child(row)
	for k in _own_colors:
		var key: String = k
		var cb := ColorPickerButton.new()
		cb.custom_minimum_size = Vector2(60, 26)
		cb.focus_mode = Control.FOCUS_NONE
		cb.edit_alpha = false
		cb.color = Color.html(str(look["colors"].get(key, key)))
		cb.tooltip_text = "Another colour wherever the head has this one."
		cb.color_changed.connect(func(c: Color):
			look["colors"][key] = c.to_html(false)
			touched["colors:" + key] = true
			changed.emit(look.duplicate(true)))
		row.add_child(cb)


# Puts the custom head on. A helmet that hides the face comes off (it can go
# back on in the Parts tab).
func _use_custom_head() -> void:
	if look["parts"].get("head", "") == Parts.CUSTOM_HEAD:
		return
	look["parts"]["head"] = Parts.CUSTOM_HEAD
	touched["parts:head"] = true
	if str(look["parts"].get("hat", "")).contains("Helmet"):
		touched["parts:hat"] = true
		look["parts"]["hat"] = ""


func _random_face() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var f := Face.defaults()
	for k in Face.STYLES:
		var opts: Array = Face.STYLES[k]
		# Horns and tusks now and then; everything else freely.
		if (k == "horns" or k == "tusks") and rng.randf() < 0.7:
			continue
		f[k] = opts[rng.randi() % opts.size()]
	for k in Face.NUMBERS:
		f[k] = snappedf(lerpf(Face.NUMBERS[k][1], Face.NUMBERS[k][2], clampf(rng.randfn(0.5, 0.18), 0.0, 1.0)), 0.01)
	var skins := ["f2d0b0", "e8b48c", "c68e62", "8d5a3b", "5c3a24", "6a9a50", "c04040", "8a9ab0"]
	var hairs := ["1a1a1a", "3a2414", "5a3a22", "8a5a2a", "c08040", "e0d070", "dddddd", "a03020"]
	f["skin"] = skins[rng.randi() % (skins.size() if rng.randf() < 0.2 else 5)]
	f["hair_color"] = hairs[rng.randi() % hairs.size()]
	f["eye_color"] = Color.from_hsv(rng.randf(), 0.6, 0.7).to_html(false)
	look["face"] = f
	for k in f:
		touched["face:" + k] = true
	_use_custom_head()
	_fill()
	changed.emit(look.duplicate(true))


# How we sit on the animal or vehicle we are on. Kept for that one, for everybody to see.
func _build_seat(box: VBoxContainer) -> void:
	for row in [["Height (m)", -1.0, 1.0], ["Forward / back (m)", -1.5, 1.5], ["Right / left (m)", -1.0, 1.0], ["Turn (°)", -180.0, 180.0]]:
		seat_sliders.append(_slider(box, row[0], row[1], row[2], _on_seat))
	seat_sliders[3].step = 1.0
	_button(box, "Usual seat", func():
		show_seat([0.0, 0.0, 0.0, 0.0])
		_on_seat(0.0)).tooltip_text = "Back to where everybody sits on it."


func _on_seat(_v: float) -> void:
	if _updating or seat_sliders.size() < 4:
		return
	var n: Array = seat_sliders.map(func(s): return s.value)
	seat_changed.emit([n[2] / SQUARE, n[0] / SQUARE, -n[1] / SQUARE, deg_to_rad(n[3])])


# at: our seat now, [] = we ride nothing.
func show_seat(at: Array) -> void:
	tabs.set_tab_hidden(4, at.is_empty())
	if at.is_empty():
		return
	_updating = true
	seat_sliders[0].value = float(at[1]) * SQUARE
	seat_sliders[1].value = -float(at[2]) * SQUARE
	seat_sliders[2].value = float(at[0]) * SQUARE
	seat_sliders[3].value = rad_to_deg(float(at[3]))
	_updating = false


func _tab_page(title: String) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = title
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tabs.add_child(scroll)
	var b := VBoxContainer.new()
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_constant_override("separation", 5)
	scroll.add_child(b)
	return b


func _set_num(key: String, v: float) -> void:
	if _updating:
		return
	look[key] = snappedf(v, 0.01)
	touched[key] = true
	changed.emit(look.duplicate(true))


# What is made for that place (a random character has its weapon in the right hand).
func _usual(slot: String) -> Array:
	return Parts.parts_for(slot).filter(func(id): return Parts.parts[id]["slot"] == slot)


# Any mix of parts, the odd colour, a random size.
func _randomize() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var keep_height = look.get("height", 50)
	var base_id := str(look.get("base", ""))
	_touch_figure()
	if base_id == "":
		for k in ["size", "width", "shape"]:
			touched[k] = true
	if base_id != "":
		_random_modular(rng, base_id)
		return
	look = Parts.clean({})
	look["height"] = keep_height
	for slot in Parts.SLOTS:
		var ids: Array = _usual(slot)
		var optional: bool = slot in ["hat", "back", "left"]
		if ids.is_empty() or (optional and rng.randf() < 0.35):
			look["parts"][slot] = ""
		else:
			look["parts"][slot] = ids[rng.randi() % ids.size()]
		if rng.randf() < 0.25:
			look["tint"][slot] = Color.from_hsv(rng.randf(), 0.45, 1.0).to_html(false)
	for k in Parts.SHAPES:
		if rng.randf() < 0.4:
			look["shape"][k] = snappedf(rng.randf_range(0.85, 1.2), 0.01)
	look["size"] = snappedf(rng.randf_range(0.85, 1.15), 0.01)
	look["width"] = snappedf(rng.randf_range(0.9, 1.1), 0.01)
	if look["parts"]["head"] == Parts.CUSTOM_HEAD:
		_random_face()  # also fills the controls and shows it
		return
	_fill()
	changed.emit(look.duplicate(true))


# Random clothes, hair and colours for a modular body; the body stays.
func _random_modular(rng: RandomNumberGenerator, base_id: String) -> void:
	var outfits := Modular.presets_for(base_id)
	look = _keep_body(Parts.clean(Modular.base_look(base_id, outfits[rng.randi() % outfits.size()] if not outfits.is_empty() else "")))
	for slot in Modular.SLOTS:
		var ids: Array = _usual(slot) if slot in Modular.HAND_SLOTS else Modular.parts_for(base_id, slot)
		if not slot in Modular.HAND_SLOTS:
			ids = ids.filter(func(id): return not Modular.parts[id]["external"])  # local-only packs: others may lack them
		if ids.is_empty() or rng.randf() < 0.5:
			continue
		var optional: bool = slot in ["headwear", "beard", "left"]
		look["parts"][slot] = "" if optional and rng.randf() < 0.5 else ids[rng.randi() % ids.size()]
		if rng.randf() < 0.25 and not slot in Modular.HAND_SLOTS:
			look["tint"][slot] = Color.from_hsv(rng.randf(), 0.45, 1.0).to_html(false)
	if rng.randf() < 0.3:
		look["tint"]["skin"] = Color.from_hsv(rng.randf_range(0.02, 0.1), rng.randf_range(0.1, 0.5), rng.randf_range(0.7, 1.0)).to_html(false)
	_fill()
	changed.emit(look.duplicate(true))


# ---------------- Imported 3D model ----------------

func _build_import(box: VBoxContainer) -> void:
	_label(box, "Your own 3D model (.glb .gltf .vrm .fbx .obj .stl)")
	import_note = _label(box, "")
	import_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	import_note.custom_minimum_size = Vector2(380, 0)
	var row := HBoxContainer.new()
	box.add_child(row)
	_button(row, "Import 3D model...", func():
		if models == null:
			return
		import_dialog.popup_centered_ratio(0.7))
	import_redo = _button(row, "Redo", func(): _start_import(_import_path))
	import_redo.tooltip_text = "Import the same file again with the settings below"
	import_clear = _button(row, "Use parts", func():
		if look.has("model"):
			_forget_head()
		look.erase("model")
		_touch_figure()
		_fill()
		changed.emit(look.duplicate(true)))
	import_clear.tooltip_text = "Go back to the ready-made parts"
	row = HBoxContainer.new()
	box.add_child(row)
	import_fix = row
	_label(row, "Up")
	import_up = _choice(row, ["Auto", "Y", "Z"])
	_label(row, "Turn")
	import_turn = _choice(row, ["Auto", "0", "90", "180", "270"])
	_label(row, "Base")
	import_base = _choice(row, ["Auto", "None", "2%", "4%", "6%", "8%", "10%", "12%"])
	import_base.tooltip_text = "How much to cut off the bottom (a miniature's base)"
	import_info = _label(box, "Or drop a model file on the window.")
	import_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	import_info.custom_minimum_size = Vector2(380, 0)
	import_dialog = FileDialog.new()
	import_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	import_dialog.access = FileDialog.ACCESS_FILESYSTEM
	import_dialog.use_native_dialog = true
	import_dialog.title = "Choose a 3D character model"
	import_dialog.filters = PackedStringArray(["*.glb, *.gltf, *.vrm, *.fbx, *.obj, *.stl ; 3D models"])
	import_dialog.file_selected.connect(_start_import)
	add_child(import_dialog)
	get_window().files_dropped.connect(func(files: PackedStringArray):
		if not is_open() or files.is_empty():
			return
		if AutoRigRef.can_load(files[0]):
			_start_import(files[0])
		elif files[0].get_extension().to_lower() in AssetUpload.PICTURES:
			kinds.upload(files[0]))


# An imported model goes on the classic rig: keep the model, the hand items and
# the colours; the modular parts don't apply.
func _classic_with(l: Dictionary) -> Dictionary:
	var out := Parts.preset("")
	out["model"] = l["model"]
	for slot in Modular.HAND_SLOTS:
		out["parts"][slot] = str(l["parts"].get(slot, ""))
	return out


func _choice(parent: Node, items: Array) -> OptionButton:
	var o := OptionButton.new()
	o.focus_mode = Control.FOCUS_NONE
	for it in items:
		o.add_item(str(it))
	parent.add_child(o)
	return o


func _start_import(path: String) -> void:
	if models == null or path == "":
		return
	if models.busy():
		import_info.text = "Still working on the last one ..."
		return
	_import_path = path
	var opts := {"up": UP_CHOICES[import_up.selected], "turn": TURN_CHOICES[import_turn.selected],
		"base": BASE_CHOICES[import_base.selected], "as_is": kinds.kind == LookKind.OBJECT}
	if models.import_file(path, opts):
		import_info.text = "Reading %s ... (big files take a while)" % path.get_file()


func on_import_done(r: Dictionary) -> void:
	if not r.get("ok", false):
		import_info.text = "Couldn't use that model: " + str(r.get("error", "unknown error"))
		return
	if r.get("as_is", false):
		ObjectFigure.name_import("model:" + str(r["id"]), str(r["info"]["file"]))
		_use_object("model:" + str(r["id"]))
		import_info.text = "%s, %.1f MB to share. Wrong size, or facing the wrong way? See Size & shape. Save shares it with everyone." % [r["info"]["file"], r["info"]["bytes"] / 1048576.0]
		return
	_leave_object()
	if str(look.get("model", "")) != str(r["id"]):
		_forget_head()
	look["model"] = r["id"]
	_touch_figure()
	look.erase("flat")
	look.erase("art")
	if look.has("base"):
		look = _keep_body(Parts.clean(_classic_with(look)))
	var info: Dictionary = r.get("info", {})
	var lines := ["%s: %d triangles, %.1f MB to share." % [info.get("file", "Model"), info.get("triangles", 0), info.get("bytes", 0) / 1048576.0]]
	lines.append("Stood up on %s, turned %s, base cut %d%%." % [str(info.get("up", "y")).to_upper(), str(info.get("turn", 0)), int(round(float(info.get("base", 0.0)) * 100.0))])
	for w in info.get("warnings", []):
		lines.append(str(w))
	lines.append("Wrong way round or lying down? Change Up/Turn and press Redo. Save shares it with everyone.")
	import_info.text = "\n".join(lines)
	_fill()
	changed.emit(look.duplicate(true))


# Shows the look in the controls.
func _fill() -> void:
	_updating = true
	_build_rows()
	var base_id := str(look.get("base", ""))
	kinds.show_choice(LookKind.FLAT if look.has("flat") else LookKind.OBJECT if look.has("obj") else LookKind.MODEL,
			str(look.get("obj", kinds.object)), str(look.get("pic", "")))
	_select_figure()
	_show_kind()
	for k in fit_boxes:
		(fit_boxes[k] as HSlider).value = float(look.get(k, 0.0))
	walk_list.select(maxi(Moves.GAITS.keys().find(look.get("walk", "step")), 0))
	own_moves.button_pressed = not look.has("whole")
	var has_model := str(look.get("model", "")) != ""
	if import_clear != null:
		import_clear.disabled = not has_model
		import_redo.disabled = _import_path == ""
	for slot in part_lists:
		var list: OptionButton = part_lists[slot]
		list.disabled = has_model and Parts.BODY_SLOTS.has(slot) and base_id == ""
		var want := str(look["parts"].get(slot, ""))
		if base_id == "" or slot in Modular.HAND_SLOTS:
			want = Parts.canonical(want)
		list.select(0)
		for i in list.item_count:
			if str(list.get_item_metadata(i)) == want:
				list.select(i)
	for slot in color_buttons:
		var t = look["tint"].get(slot, "")
		(color_buttons[slot] as ColorPickerButton).color = Color.html(t) if str(t) != "" else Color.WHITE
	for k in hold_sliders:
		var key := str(k).get_slice(":", 1)
		(hold_sliders[k] as HSlider).value = float(look["hold"].get(str(k).get_slice(":", 0), {}).get(key, Parts.HOLD[key][3]))
	_show_holds()
	for k in head_sliders:
		(head_sliders[k] as HSlider).value = float(look["head"].get(k, 0.0))
	_show_head()
	_show_head_colors()
	var ex: Array = look.get("extras", [])
	for id in extra_checks:
		(extra_checks[id] as CheckBox).button_pressed = ex.has(id)
	size_slider.value = float(look["size"])
	width_slider.value = float(look["width"])
	height_slider.value = float(look.get("height", 50))
	for k in shape_sliders:
		(shape_sliders[k] as HSlider).value = float(look["shape"].get(k, 1.0))
	var f: Dictionary = look["face"]
	for k in face_controls:
		var c = face_controls[k]
		if c is OptionButton:
			c.select(maxi(Face.STYLES[k].find(f[k]), 0))
		elif c is HSlider:
			c.value = float(f[k])
		elif c is ColorPickerButton:
			c.color = Color.html(f[k])
	_updating = false


# Another tab: the Face tab moves the camera in.
func _on_tab_changed(i: int) -> void:
	face_view = (i == 1)


const BODY_KEYS := ["size", "width", "height", "shape", "turn", "tip", "lift", "walk"]

# The Size & shape tab (size, build, height, proportions) from another look.
func _body_from(src: Dictionary) -> void:
	look.erase("whole")
	if src.has("whole"):
		look["whole"] = src["whole"]
	touched["whole"] = true
	for k in BODY_KEYS:
		touched[k] = true
		look[k] = src[k].duplicate(true) if src[k] is Dictionary else src[k]
	_fill()
	changed.emit(look.duplicate(true))


# A button that acts on the second click; the first asks to confirm. Moving the
# mouse away cancels.
func _confirm_button(parent: Node, text: String, ask: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(_confirm_press.bind(b, text, ask, action))
	b.mouse_exited.connect(func(): b.text = text)
	parent.add_child(b)
	return b


func _confirm_press(b: Button, text: String, ask: String, action: Callable) -> void:
	if b.text == text:
		b.text = ask
		return
	b.text = text
	action.call()


func _slider(parent: Node, text: String, lo: float, hi: float, on_change: Callable) -> HSlider:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var l := _label(row, text)
	l.custom_minimum_size = Vector2(160, 0)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 0.01
	s.focus_mode = Control.FOCUS_NONE
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.allow_lesser = true
	s.allow_greater = true
	s.value_changed.connect(on_change)
	row.add_child(s)
	# Any number can be typed; the slider covers the usual range.
	var box := SpinBox.new()
	s.share(box)
	var edit := box.get_line_edit()
	edit.focus_mode = Control.FOCUS_CLICK
	edit.text_submitted.connect(func(_t): edit.release_focus())
	row.add_child(box)
	return s


func _label(parent: Node, text: String) -> Label:
	var l := Label.new()
	l.text = text
	parent.add_child(l)
	return l


func _button(parent: Node, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(action)
	parent.add_child(b)
	return b
