extends RefCounted
# Tags for textures and objects (the GM's Paint and Objects lists). Files never
# move: an item shows under every tag it has, and tags sit inside other tags.
#
# An item gets a tag in two ways:
# - by keyword: the tag's keywords are compared, as whole words, with the item's
#   name, its pack's name and its type ("texture" or "object"). This is worked
#   out fresh each time, so new assets are tagged as soon as they are in a list.
# - by hand: added ("add"), or taken off ("off"). By hand always wins, so a tag
#   taken off stays off whatever the keywords say.
#
# Keywords, separated by commas or lines:
#   tree          the word "tree" ("BirchTree_1" is the words birch, tree, 1)
#   dead tree     these words next to each other, in this order
#   candle*       any word that starts with "candle"
#   -stump        never an item with the word "stump" (words with - win)
#
# Kept on the GM's computer in FILE, so every world and server has the same tags:
#   {"v": 1, "tags": [{"id", "name", "parent", "color", "words"}],
#    "items": {"<item key>": {"add": [tag ids], "off": [tag ids]}},
#    "had": [ids of the starting tags there were then]}  (newer ones are added on load)
# Item keys: "o:<object kind>", "t:<texture id>". Until the first change the
# tags are the starting ones (default_tags.gd). A library folder may bring
# starting tags for its own files: tags.json {"items": {...}}, used for items the
# GM hasn't tagged by hand.

const Defaults := preload("res://default_tags.gd")
const Textures := preload("res://textures.gd")
const FILE := "user://asset_tags.json"

signal changed                 # tags or items changed (sent once per frame at most)

static var _shared = null

var tags := {}                 # id -> {"id", "name", "parent", "color", "words"}
var items := {}                # item key -> {"add": [ids], "off": [ids]}, set by hand
var _start := {}               # the same, brought by the libraries (tags.json)
var _known := {}               # item key -> {"name", "label", "pack", "type"}
var _tokens := {}              # item key -> [words of the name, label, pack, type]
var _index := {}               # word -> {item key: true}
var _direct := {}              # tag id -> {item key: true}, worked out when asked for
var _deep := {}                # the same with the tags inside it
var _announced := false
var _save_failed := false


# The one set of tags, used by every list.
static func shared():
	if _shared == null:
		_shared = new()
		_shared._load()
	return _shared


# ---------------- Items ----------------

# Tells which items there are. type: "texture" or "object"; list: [{"key",
# "name", "label", "pack"}]. Replaces the items of that type.
func register(type: String, list: Array) -> void:
	for key in _known.keys():
		if _known[key]["type"] == type:
			_known.erase(key)
			for seg in _tokens[key]:
				for w in seg:
					if _index.has(w):
						(_index[w] as Dictionary).erase(key)
			_tokens.erase(key)
	for it in list:
		var key: String = it["key"]
		_known[key] = {"name": it["name"], "label": it["label"], "pack": it["pack"], "type": type}
		_tokens[key] = [words_of(it["name"]), words_of(it["label"]), words_of(it["pack"]), PackedStringArray([type])]
		for seg in _tokens[key]:
			for w in seg:
				if not _index.has(w):
					_index[w] = {}
				_index[w][key] = true
	_forget()


func known() -> Dictionary:
	return _known


# A name's words, lower case: "BirchTree_Snow1" -> birch, tree, snow, 1.
static func words_of(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var word := ""
	var last := 0  # what the character before was: 0 none, 1 lower case or no case, 2 upper case, 3 digit, 4 *
	for ch in text:
		var kind := 0
		if ch >= "0" and ch <= "9":
			kind = 3
		elif ch == "*":
			kind = 4
		elif ch.to_lower() != ch.to_upper():
			kind = 2 if ch == ch.to_upper() else 1
		elif ch.unicode_at(0) > 0x2E7F:
			kind = 1  # scripts without capitals
		var cut := kind == 0 or (kind == 2 and last == 1) or (kind == 3 and last in [1, 2]) or (last == 3 and kind in [1, 2])
		if cut and word != "":
			out.append(word)
			word = ""
		if kind != 0:
			word += ch.to_lower()
		last = kind
	if word != "":
		out.append(word)
	return out


# ---------------- Which items have a tag ----------------

# The items a keyword list picks: {item key: true}.
func match_words(words: String) -> Dictionary:
	var yes := {}
	var no := {}
	for part in words.replace("\n", ",").split(",", false):
		var p := part.strip_edges()
		if p.begins_with("-"):
			_match_phrase(words_of(p.substr(1)), no)
		else:
			_match_phrase(words_of(p), yes)
	for key in no:
		yes.erase(key)
	return yes


func _match_phrase(phrase: PackedStringArray, into: Dictionary) -> void:
	if phrase.is_empty():
		return
	var first := {}
	if phrase[0].contains("*"):
		for w in _index:
			if (w as String).match(phrase[0]):
				first.merge(_index[w])
	else:
		first = _index.get(phrase[0], {})
	if phrase.size() == 1:
		into.merge(first)
		return
	for key in first:
		for seg: PackedStringArray in _tokens[key]:
			if _has_run(seg, phrase):
				into[key] = true
				break


static func _has_run(seg: PackedStringArray, phrase: PackedStringArray) -> bool:
	for i in seg.size() - phrase.size() + 1:
		var all := true
		for j in phrase.size():
			if not seg[i + j].match(phrase[j]):
				all = false
				break
		if all:
			return true
	return false


# What was set by hand (or came with the library) for an item.
func by_hand(key: String) -> Dictionary:
	return items.get(key, _start.get(key, {}))


# The items that have this very tag.
func direct(id: String) -> Dictionary:
	if not _direct.has(id):
		var out := match_words(str(tags[id]["words"])) if tags.has(id) else {}
		for from in [_start, items]:
			for key in from:
				if not _known.has(key) or (from == _start and items.has(key)):
					continue
				if id in from[key]["off"]:
					out.erase(key)
				elif id in from[key]["add"]:
					out[key] = true
		_direct[id] = out
	return _direct[id]


# The items that have this tag or one inside it.
func members(id: String) -> Dictionary:
	if not _deep.has(id):
		var out: Dictionary = direct(id).duplicate()
		for c in children(id):
			out.merge(members(c))
		_deep[id] = out
	return _deep[id]


# The tags an item has itself (not the ones around them), by path.
func tags_of(key: String) -> Array:
	var out := []
	for id in sorted_ids():
		if direct(id).has(key):
			out.append(id)
	return out


func untagged(type: String) -> Array:
	var tagged := {}
	for id in tags:
		tagged.merge(direct(id))
	return _known.keys().filter(func(key): return _known[key]["type"] == type and not tagged.has(key))


# ---------------- The tag tree ----------------

# Tags inside a tag ("" = the outermost ones), by name.
func children(id: String) -> Array:
	var out: Array = tags.keys().filter(func(t): return _parent(t) == id)
	out.sort_custom(func(a, b): return str(tags[a]["name"]).naturalnocasecmp_to(str(tags[b]["name"])) < 0)
	return out


func _parent(id: String) -> String:
	var p := str(tags[id]["parent"])
	return p if tags.has(p) else ""


# Every tag, each followed by the ones inside it.
func sorted_ids(from := "") -> Array:
	var out := []
	for id in children(from):
		out.append(id)
		out.append_array(sorted_ids(id))
	return out


func depth(id: String) -> int:
	var n := 0
	while _parent(id) != "":
		id = _parent(id)
		n += 1
	return n


# "Nature > Trees > Pines".
func path(id: String) -> String:
	var out := str(tags[id]["name"])
	while _parent(id) != "":
		id = _parent(id)
		out = str(tags[id]["name"]) + " > " + out
	return out


# True when tag a is tag b or sits somewhere inside it.
func is_inside(a: String, b: String) -> bool:
	while a != "":
		if a == b:
			return true
		a = _parent(a)
	return false


func color(id: String) -> Color:
	return Color.from_string(str(tags[id]["color"]), Color.GRAY) if tags.has(id) else Color.GRAY


# ---------------- Changes ----------------

func new_tag(name: String, parent := "") -> String:
	var id := ""
	while id == "" or tags.has(id):
		id = "tag-%08x" % (randi() & 0xffffffff)
	# A new colour each time, spread around the colour wheel.
	tags[id] = {"id": id, "name": name, "parent": parent if tags.has(parent) else "",
			"color": Color.from_hsv(fmod(tags.size() * 0.618034, 1.0), 0.55, 0.8).to_html(false), "words": ""}
	_touch()
	return id


# what: "name", "color" or "words".
func set_tag(id: String, what: String, value: String) -> void:
	if tags.has(id) and tags[id][what] != value:
		tags[id][what] = value
		_touch()


# Moves a tag into another ("" = outermost). Not into itself or its own insides.
func set_parent(id: String, parent: String) -> bool:
	if not tags.has(id) or (parent != "" and (not tags.has(parent) or is_inside(parent, id))):
		return false
	if _parent(id) != parent:
		tags[id]["parent"] = parent
		_touch()
	return true


# The tags inside a deleted one move up to where it was.
func delete_tag(id: String) -> void:
	if not tags.has(id):
		return
	var up := _parent(id)
	for c in children(id):
		tags[c]["parent"] = up
	tags.erase(id)
	for key in items.keys():
		items[key]["add"].erase(id)
		items[key]["off"].erase(id)
		_tidy(key)
	_touch()


# Gives items a tag by hand, or takes it off (then it stays off).
func give(keys: Array, id: String, on: bool) -> void:
	if not tags.has(id):
		return
	var by_word := match_words(str(tags[id]["words"]))
	for key in keys:
		var h := _own(key)
		h["add"].erase(id)
		h["off"].erase(id)
		if on != by_word.has(key):
			h["add" if on else "off"].append(id)
		_tidy(key)
	_touch()


# This item's own hand-set entry, ready to change.
func _own(key: String) -> Dictionary:
	if not items.has(key):
		var s: Dictionary = _start.get(key, {})
		items[key] = {"add": s.get("add", []).duplicate(), "off": s.get("off", []).duplicate()}
	return items[key]


# Drops an entry that says nothing (unless it overrules the library's).
func _tidy(key: String) -> void:
	if items[key]["add"].is_empty() and items[key]["off"].is_empty() and not _start.has(key):
		items.erase(key)


func _touch() -> void:
	_forget()
	_save()


func _forget() -> void:
	_direct.clear()
	_deep.clear()
	if not _announced:
		_announced = true
		_announce.call_deferred()


func _announce() -> void:
	_announced = false
	changed.emit()


# ---------------- The file ----------------

func _load() -> void:
	for root in Textures.library_roots():
		var p: String = (root as String).path_join("tags.json")
		var d = JSON.parse_string(FileAccess.get_file_as_string(p)) if FileAccess.file_exists(p) else null
		if d is Dictionary and d.get("items") is Dictionary:
			for key in d["items"]:
				_start[str(key)] = _clean_item(d["items"][key])
	if FileAccess.file_exists(FILE):
		var d = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		if d is Dictionary and d.get("tags") is Array and d.get("items") is Dictionary:
			for t in d["tags"]:
				if t is Dictionary and str(t.get("id", "")) != "":
					_add(str(t["id"]), str(t.get("name", "")), str(t.get("parent", "")), str(t.get("color", "")), str(t.get("words", "")))
			for key in d["items"]:
				items[str(key)] = _clean_item(d["items"][key])
			for t in Defaults.TAGS:
				# A starting tag that came with an update; those the GM deleted stay away.
				if not tags.has(t[0]) and not (t[0] in d["had"] if d.get("had") is Array else t[0] != "stickers"):
					_add(t[0], t[1], t[2], t[3], t[4])
			_break_loops()
			return
		# Unreadable: kept under another name, never overwritten.
		var aside := FILE.get_basename() + "-unreadable-%d.json" % int(Time.get_unix_time_from_system())
		DirAccess.rename_absolute(FILE, aside)
		push_warning("%s could not be read (kept as %s); the starting tags are used." % [FILE, aside])
	for t in Defaults.TAGS:
		_add(t[0], t[1], t[2], t[3], t[4])


func _add(id: String, name: String, parent: String, col: String, words: String) -> void:
	tags[id] = {"id": id, "name": name, "parent": parent, "color": col, "words": words}


# A hand-edited file could put a tag inside itself: such a tag becomes an outermost one.
func _break_loops() -> void:
	for id in tags:
		var seen := {}
		var at: String = id
		while at != "" and not seen.has(at):
			seen[at] = true
			at = _parent(at)
		if at != "":
			tags[at]["parent"] = ""


static func _clean_item(e) -> Dictionary:
	var out := {"add": [], "off": []}
	if e is Dictionary:
		for k in out:
			if e.get(k) is Array:
				out[k] = e[k].map(func(x): return str(x))
	return out


# Written beside the old file first, so a crash halfway never loses the tags.
func _save() -> void:
	var f := FileAccess.open(FILE + ".new", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({"v": 1, "tags": tags.values(), "items": items,
				"had": Defaults.TAGS.map(func(t): return t[0])}, " "))
		var ok := f.get_error() == OK
		f.close()
		if ok and DirAccess.rename_absolute(FILE + ".new", FILE) == OK:
			_save_failed = false
			return
	if not _save_failed:
		_save_failed = true
		push_warning("The tags could not be saved to " + ProjectSettings.globalize_path(FILE))


func save_failed() -> bool:
	return _save_failed
