extends "res://tests/menu_check.gd"
const Avatar := preload("res://avatar.gd")
var sent := []
var dir := OS.get_environment("OUTDIR")
func _ready() -> void:
	m = load("res://main.tscn").instantiate()
	add_child(m)
	get_window().size = Vector2i(1600, 900)
	await _wait(20)
	_msg({"type": "joined", "role": "dm", "name": "GM"})
	_msg({"type": "system", "can": ["attack"], "initiative": "party"})
	_msg({"type": "enemy-types", "types": [{"id": "skeleton-minion", "name": "Skeleton Minion"}]})
	await _wait(20)
	dm = m.dm
	var ds = dm.send
	dm.send = func(d): sent.append(d); print("SENT ", JSON.stringify(d).left(400))
	await dm.view.load_data({"format": 1, "floors": []})
	dm.loaded_scene = "crypt"
	dm.shown_scene = "crypt"
	dm._mark_saved()
	dm._set_edit_mode(false)
	var S := "asset:bundled/clutter/easy-animated-enemy-pack-jan-2019/Snake.obj"
	var C := "asset:bundled/clutter/farm-animals/Cow.obj"
	var lk: Dictionary = Avatar.ObjectFigure.look_for(S)
	_msg({"type": "enemy-looks", "list": [{"id": "a", "lk": "k1", "look": lk}]})
	_msg({"type": "positions", "scene": "crypt", "players": [], "enemies": [
		{"id": "a", "name": "Snake 1", "type": "skeleton-minion", "model": S, "lk": "k1", "x": 0.0, "z": 0.0, "rot": 0.0, "hp": 4, "maxHp": 4, "dead": false, "ac": "sleep"},
		{"id": "c", "name": "Cow 1", "type": "skeleton-minion", "model": C, "x": 2.0, "z": 1.0, "rot": 1.0, "hp": 4, "maxHp": 4, "dead": false},
		{"id": "b", "name": "Skeleton 2", "type": "skeleton-minion", "x": -2.0, "z": 0.0, "rot": 0.0, "hp": 6, "maxHp": 6, "dead": false}]})
	await _wait(60)
	print("kept ", m.enemies["a"]["node"].kept, " obj ", m.enemies["a"]["node"].is_object(), m.enemies["c"]["node"].is_object())
	dm._set_selection(["a"])
	dm.act_menu.get_popup().popup(Rect2i(700, 200, 200, 100))
	await _wait(20)
	await _shot("1")
	dm.act_menu.get_popup().hide()
	dm._on_act(6)
	dm._on_act(dm.act_menu.get_popup().item_count - 2)
	dm._on_act(6)
	_msg({"type": "act", "scene": "crypt", "who": [{"id": "c"}], "act": "talk", "s": 3})
	await _wait(10)
	print("cow loops ", m.enemies["c"]["node"].moves.loop)
	dm._set_selection([])
	dm._use_gm_tool("place")
	await _wait(10)
	var b: Button = get_tree().root.find_children("*", "Button", true, false).filter(func(x): return x.text == "Any object..." and x.is_visible_in_tree())[0]
	b.pressed.emit()
	await _wait(60)
	await _shot("2")
	var picker = b.get_child(0) if b.get_child_count() else null
	for c in b.get_children(): if c.has_method("open"): picker = c
	picker._done.call(C)
	picker.hide()
	print("list ", dm.content.creature())
	dm._use_gm_tool("select")
	m._edit_npc_look(["a"])
	await _wait(60)
	var ed = m.look_editor
	print("body ", ed._body_id(), " ", ed.base_list.text, " / ", ed.object_button.text)
	await _shot("3")
	ed._use_object(C)
	ed.tabs.current_tab = ed.tabs.get_tab_count() - 1
	ed.fit_boxes["turn"].value = 45
	await _wait(40)
	await _shot("4")
	print("look ", ed.look.get("obj"), " turn ", ed.look.get("turn"))
	ed.base_list.select(0)
	ed.base_list.item_selected.emit(0)
	await _wait(20)
	print("back ", ed._body_id(), " ", ed.look.has("obj"), " turn ", ed.look.get("turn"), " parts ", ed.parts_box.visible)
	ed._use_object(C)
	await _wait(5)
	var r = ed.look.duplicate(true)
	m._save_npc_look(r)
	await _wait(20)
	print("after ", m.enemies["a"]["node"].last_look.get("obj"))
	get_tree().quit()
func _shot(n: String) -> void:
	await RenderingServer.frame_post_draw
	if dir != "": get_viewport().get_texture().get_image().save_png(dir + "/s" + n + ".png")
