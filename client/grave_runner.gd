extends Control
# The little game on the loading screen (main.gd _build_load_screen): run through a
# graveyard, jump over stones, bushes and cats, duck under ghosts. Nothing starts,
# moves or sounds before Space is pressed. When loading ends the game just stops:
# the scene never waits for it. Pictures: runner/CREDITS.md.

const SHEET := preload("res://runner/runner.png")
const FILE := "user://runner.cfg"     # the best score on this computer
const WORLD := Vector2(384, 128)      # in the pictures' own pixels
const GROUND := 106.0                 # where the feet are
const SHOW_AFTER := 0.7               # seconds: not on loads that are over at once
const STEP := 1.0 / 120.0
const MAX_FRAME := 0.05               # a longer frame only counts as this much
const HITCH := 0.12                   # after a frame this long it starts again slowly
const RECOVER := 0.6                  # seconds until it is at full speed again

const SPEED := 165.0                  # pixels a second
const SPEED_UP := 4.0                 # more of them every second
const SPEED_MAX := 370.0
const JUMP := 400.0
const GRAVITY := 1333.0               # a full jump: 60 high, 0.6 s
const HERO_X := 34.0                  # left edge of the runner's picture

const HERO_SIZE := Vector2(76, 50)
const RUN := [0, 1, 2, 3, 4, 5]
const UP := 6
const FALL := 7
const DUCK := 8
const HURT := 9
const IDLE := [10, 11, 12, 13]
# The runner's body, from the picture's left edge and the feet: forgiving on purpose.
const BODY := Rect2(35, -36, 17, 34)
const BODY_DUCK := Rect2(35, -21, 20, 19)

# frames: places in the picture; up: height above the ground; hit: the part that
# counts; fast: its own speed on top; from: not before this speed.
const KINDS := {
	"stone1": {"frames": [Rect2(244, 453, 27, 39)], "hit": Rect2(6, 6, 15, 33)},
	"stone2": {"frames": [Rect2(272, 453, 27, 40)], "hit": Rect2(6, 6, 14, 34)},
	"stone3": {"frames": [Rect2(300, 453, 27, 33)], "hit": Rect2(4, 5, 19, 28)},
	"stone4": {"frames": [Rect2(328, 453, 19, 38)], "hit": Rect2(4, 5, 12, 33)},
	"bush": {"frames": [Rect2(348, 453, 34, 29)], "hit": Rect2(8, 9, 18, 20)},
	"stones": {"parts": ["stone3", "stone4"], "from": 215.0},
	"cat": {"frames": [Rect2(40, 453, 68, 36), Rect2(108, 453, 68, 36), Rect2(176, 453, 68, 36)], "hit": Rect2(10, 10, 38, 24), "fast": 60.0, "from": 230.0},
	"ghost": {"frames": [Rect2(256, 243, 37, 52), Rect2(293, 243, 37, 52), Rect2(330, 243, 37, 52), Rect2(0, 453, 37, 52)], "hit": Rect2(9, 6, 16, 42), "up": 24.0, "from": 185.0},
}

# Its keys still count as pressed for the game behind (walking, the GM's camera):
# true from the first jump until loading is over and the keys have been let go.
static var keys_taken := false

var play_sound := Callable()          # play_sound(name): sounds.gd
var paused := Callable()              # true while the Game menu is open
var state := "wait"                   # "wait" (for Space), "run", "over"
var open := false                     # something is loading
var best := 0
var _shown := 0.0
var _speed := SPEED
var _way := 0.0                       # how far we ran, in pixels
var _y := 0.0                         # height above the ground
var _vy := 0.0
var _duck := false
var _things: Array = []               # [{k, x}], left edge in the world
var _next := ""
var _wait := 0.0                      # seconds until the next one appears
var _left := 0.0                      # time not played yet, under one STEP
var _slow := 0.0                      # > 0: getting back to full speed after a hitch
var _t := 0.0
var _over_at := 0
var _closed_at := 0
var _record := false
var _saved := 0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	clip_contents = true
	visible = false
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	var f := ConfigFile.new()
	if f.load(FILE) == OK:
		best = maxi(int(f.get_value("runner", "best", 0)), 0)
	_saved = best
	(get_parent() as Control).resized.connect(_place)


# Loading began (also called when it goes on with something else: the run goes on).
func begin() -> void:
	if open:
		return
	open = true
	_shown = 0.0
	state = "wait"
	_reset()


# Loading is over: at once, whatever happens in the game.
func end() -> void:
	if not open:
		return
	open = false
	visible = false
	_closed_at = Time.get_ticks_msec()
	_keep_best()


func score() -> int:
	return int(_way / 12.0)


# A key while something loads, or just after. True: it was for this game.
func key(event: InputEventKey) -> bool:
	if not event.keycode in [KEY_SPACE, KEY_UP, KEY_DOWN]:
		return false
	if not open:
		return keys_taken  # still tapping when the scene appeared
	if visible and event.pressed and not event.echo and event.keycode != KEY_DOWN:
		match state:
			"wait":
				if event.keycode == KEY_SPACE:
					_start()
			"over":
				if Time.get_ticks_msec() - _over_at > 500:
					_start()
			"run":
				_jump()
	return true


func _start() -> void:
	keys_taken = true
	_reset()
	state = "run"
	_jump()


func _reset() -> void:
	_speed = SPEED
	_way = 0.0
	_y = 0.0
	_vy = 0.0
	_duck = false
	_things = []
	_next = "stone1"
	_wait = 1.2
	_left = 0.0
	_slow = 0.0
	_record = false


func _jump() -> void:
	if _y <= 0.0:
		_vy = JUMP
		_y = 0.01
		_sound("whoosh")


func _sound(which: String) -> void:
	if play_sound.is_valid():
		play_sound.call(which)


func _process(delta: float) -> void:
	if not open:
		if keys_taken and Time.get_ticks_msec() - _closed_at > 400 and not _held(KEY_SPACE) and not _held(KEY_UP) and not _held(KEY_DOWN):
			keys_taken = false
		return
	if not visible:
		_shown += delta
		if _shown >= SHOW_AFTER:
			visible = true
			_place()
		return
	if paused.is_valid() and paused.call() or not get_window().has_focus():
		return
	# Building a scene makes long frames. Time that nobody saw isn't played.
	if delta > HITCH:
		_slow = RECOVER
	_t += minf(delta, MAX_FRAME)
	if state != "run":
		if state == "wait":
			queue_redraw()
		return
	_left += minf(delta, MAX_FRAME) * lerpf(1.0, 0.35, _slow / RECOVER)
	_slow = maxf(_slow - minf(delta, MAX_FRAME), 0.0)
	while _left >= STEP and state == "run":
		_left -= STEP
		_step()
	queue_redraw()


func _held(k: Key) -> bool:
	return Input.is_key_pressed(k)


func _step() -> void:
	_speed = minf(_speed + SPEED_UP * STEP, SPEED_MAX)
	var before := score()
	_way += _speed * STEP
	if score() / 100 > before / 100:
		_sound("chime")
	var down := _held(KEY_DOWN)
	if _y > 0.0:
		var g := GRAVITY
		if down:
			g *= 3.0  # down in the air: land sooner
		elif _vy > 0.0 and not (_held(KEY_SPACE) or _held(KEY_UP)):
			g *= 1.7  # a tap is a lower jump
		_vy -= g * STEP
		_y += _vy * STEP
		if _y <= 0.0:
			_y = 0.0
			_vy = 0.0
	_duck = down and _y <= 0.0
	_wait -= STEP
	if _wait <= 0.0:
		_appear()
	for th in _things:
		th["x"] -= (_speed + float(KINDS[th["k"]].get("fast", 0.0))) * STEP
	_things = _things.filter(func(th): return th["x"] > -90.0)
	var me := BODY_DUCK if _duck else BODY
	me.position += Vector2(HERO_X, GROUND - _y)
	for th in _things:
		var hit := _hit(th["k"])
		hit.position += Vector2(th["x"], GROUND - _height(th["k"]))
		if hit.intersects(me):
			_crash()
			return


func _hit(k: String) -> Rect2:
	return KINDS[k]["hit"]


# How far the top of its picture is above the ground.
func _height(k: String) -> float:
	return KINDS[k]["frames"][0].size.y + float(KINDS[k].get("up", 0.0))


# The next one comes in on the right. The time between two is measured where the
# runner is, so a fast one never arrives together with the one before it.
func _appear() -> void:
	var parts: Array = KINDS[_next].get("parts", [_next])
	var x := WORLD.x + 4.0
	for p in parts:
		_things.append({"k": p, "x": x})
		x += KINDS[p]["frames"][0].size.x - 4.0
	var last := _next
	var can := KINDS.keys().filter(func(k): return _speed >= float(KINDS[k].get("from", 0.0)))
	_next = can.pick_random()
	_wait = 1.15 + randf() * 0.9 + _travel(last) - _travel(_next)


func _travel(k: String) -> float:
	return (WORLD.x - HERO_X - BODY.position.x) / (_speed + float(KINDS[k].get("fast", 0.0)))


func _crash() -> void:
	state = "over"
	_over_at = Time.get_ticks_msec()
	_sound("thud")
	_keep_best()


func _keep_best() -> void:
	if score() > best:
		best = score()
		_record = true
	if best > _saved:
		var f := ConfigFile.new()
		f.set_value("runner", "best", best)
		if f.save(FILE) == OK:
			_saved = best


# Under the progress, which stays in the middle of the screen.
func _place() -> void:
	var room := (get_parent() as Control).size
	var k := floorf(minf((room.y * 0.5 - 104.0) / WORLD.y, room.x / WORLD.x))
	k = maxf(k, 1.0)
	size = WORLD * k
	position = Vector2(roundf((room.x - size.x) * 0.5), roundf(room.y * 0.5 + 96.0))
	queue_redraw()


func _draw() -> void:
	var k := size.x / WORLD.x
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(k, k))
	draw_texture_rect_region(SHEET, Rect2(0, 0, 384, 120), Rect2(0, 0, 384, 120))
	_row(Rect2(0, 243, 192, 60), 60.0, 0.08, k)
	_row(Rect2(0, 120, 384, 100), 28.0, 0.25, k)
	for th in _things:
		var frames: Array = KINDS[th["k"]]["frames"]
		var r: Rect2 = frames[int(_t * 9.0) % frames.size()]
		draw_texture_rect_region(SHEET, Rect2(Vector2(_snap(th["x"], k), GROUND + 2.0 - _height(th["k"])), r.size), r)
	var f: int
	if state == "over":
		f = HURT
	elif state == "wait":
		f = IDLE[int(_t * 6.0) % IDLE.size()]
	elif _y > 0.0:
		f = UP if _vy > 0.0 else FALL
	elif _duck:
		f = DUCK
	else:
		f = RUN[int(_way / 17.0) % RUN.size()]
	draw_texture_rect_region(SHEET, Rect2(Vector2(HERO_X, _snap(GROUND + 2.0 - _y, k) - HERO_SIZE.y), HERO_SIZE),
		Rect2(Vector2(f % 5 * 76, 303 + f / 5 * 50), HERO_SIZE))
	_row(Rect2(192, 243, 64, 41), GROUND - 7.0, 1.0, k)
	draw_set_transform(Vector2.ZERO)
	var px := int(clampf(7.0 * k, 12.0, 28.0))
	var font := get_theme_default_font()
	var pad := px * 0.6
	_text(font, "%05d" % score(), px + pad * 0.5, HORIZONTAL_ALIGNMENT_RIGHT, px, Color.WHITE)
	if best > 0:
		_text(font, "Best %05d" % best, px + pad * 0.5, HORIZONTAL_ALIGNMENT_LEFT, px, Color(1, 1, 1, 0.75))
	if state == "wait":
		_text(font, "Space: run while you wait", size.y * 0.32, HORIZONTAL_ALIGNMENT_CENTER, px, Color.WHITE)
		_text(font, "Space or Up: jump    Down: duck", size.y * 0.32 + px * 1.5, HORIZONTAL_ALIGNMENT_CENTER, px, Color(1, 1, 1, 0.75))
	elif state == "over":
		_text(font, "New best!" if _record else "Dead.", size.y * 0.32, HORIZONTAL_ALIGNMENT_CENTER, px, Color.WHITE)
		_text(font, "Space: again", size.y * 0.32 + px * 1.5, HORIZONTAL_ALIGNMENT_CENTER, px, Color(1, 1, 1, 0.75))


# On whole screen pixels, or the pictures shimmer.
func _snap(v: float, k: float) -> float:
	return roundf(v * k) / k


# A strip repeated from left to right that moves by with this share of the speed.
func _row(r: Rect2, y: float, share: float, k: float) -> void:
	var x := -_snap(fposmod(_way * share, r.size.x), k)
	while x < WORLD.x:
		draw_texture_rect_region(SHEET, Rect2(Vector2(x, y), r.size), r)
		x += r.size.x


func _text(font: Font, t: String, y: float, align: HorizontalAlignment, px: int, color: Color) -> void:
	var pad := px * 0.6
	draw_string_outline(font, Vector2(pad, y), t, align, size.x - 2.0 * pad, px, 4, Color.BLACK)
	draw_string(font, Vector2(pad, y), t, align, size.x - 2.0 * pad, px, color)
