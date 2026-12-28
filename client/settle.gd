extends Node
# Lays out the windows before the picture is drawn, not one picture later. Godot's containers settle
# step by step: a text that wraps, a row that breaks or something new in a list changes how big its
# window has to be, and that again what is in it. So whoever sizes windows itself (ui_panels.gd,
# game_window.gd, hud.gd) doesn't do that in _process but gives it to add() here: it runs once
# everything else of this frame is done, and again until nothing changes any more.

const HOPS := 8                # steps Godot's containers get in between: about as deep as windows are nested
const ROUNDS := 6              # at most: a layout that never settles must not hold up the game

static var _all: Array = []    # Callables: () -> anything that says what it came to (compared as text)
var _was := ""
var _round := 0
var _hop := 0


static func add(does: Callable) -> void:
	_all.append(does)


# Calls it once, still in this frame, when the containers have settled.
static func after(does: Callable, hops := HOPS * 2) -> void:
	if hops <= 0:
		does.call()
	else:
		(func(): after(does, hops - 1)).call_deferred()


func _init() -> void:
	process_priority = 1000        # after everybody else's _process


func _process(_delta: float) -> void:
	_round = 0
	_hop = 0
	_next.call_deferred()


# Calls that are deferred while deferred ones run still belong to this frame.
func _next() -> void:
	if _hop < HOPS:
		_hop += 1
		_next.call_deferred()
		return
	_hop = 0
	_round += 1
	_all = _all.filter(func(c): return c.is_valid() and is_instance_valid(c.get_object()))
	var now := str(_all.map(func(c): return c.call()))
	if now != _was and _round < ROUNDS:
		_next.call_deferred()
	_was = now
