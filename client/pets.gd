extends VBoxContainer
# On the character sheet: the animals, vehicles and other creatures here that belong to the player, and
# what they may change about them (vehicle_box.gd).

const Box := preload("res://vehicle_box.gd")

var main
var shown := "-"


func _ready() -> void:
	_process(0.0)


func _process(_delta: float) -> void:
	var ids: Array = main.riding.own()
	var text := str(ids.map(func(id): return [id, main.enemies[id]["name"], main.riding.info(main.enemies[id]).is_empty()]))
	if text == shown:
		return
	shown = text
	for c in get_children():
		remove_child(c)
		c.queue_free()
	visible = not ids.is_empty()
	if not visible:
		return
	main.sheet._section(self, "ANIMALS AND VEHICLES")
	for id in ids:
		var row := HFlowContainer.new()
		add_child(row)
		main.sheet._label(row, str(main.enemies[id]["name"]), 15)
		var look := Button.new()
		look.text = "What it carries..."
		look.focus_mode = Control.FOCUS_NONE
		look.tooltip_text = "Put things on it and take them off. You have to stand beside it."
		look.pressed.connect(func():
			main.sheet.close()
			main.cargo_window.look(id))
		look.visible = not main.riding.info(main.enemies[id]).is_empty()
		row.add_child(look)
		var box := Box.new()
		box.ids = [id]
		add_child(box)
		box.setup(main, main._send, false)
