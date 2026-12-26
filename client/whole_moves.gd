extends RefCounted
# Animations that move a character as a whole: it leans, hops, lunges and tips over.
# They need no skeleton, so they work on every model and on flat pictures. avatar.gd has
# one of these for each character and lays the result on whatever stands for it.
#
# A new move is one entry in MOVES (and its name in ACTS in rules-bot/triggers.js, for
# scripts). Its curves are [time, value, time, value, ...], time from 0 to 1:
#   ahead, side, up   squares (up from where it stands)
#   pitch             leaning ahead, roll = to its right, yaw = turning left (radians)
#   tall              stretched in height, thinner for it (0.1 = a tenth taller)
#   red               flashes red (0 to 1)
# loop: goes on until its time is over; still: only while it stands still.
# clips: the names packs give their own animation of it, best first. words: else any
# animation with such a word in its name. A model with one of these plays that instead.

const MOVES := {
	"attack": {"label": "Attack", "time": 0.5, "clips": ["1H_Melee_Attack_Chop", "Sword_Attack", "Sword_Slash", "Attack", "Bite_Front", "Punch", "Headbutt", "Attack_Headbutt", "Attack_Kick", "Weapon"],
		"words": ["attack", "bite", "slash", "punch", "strike"],
		"ahead": [0, 0, 0.25, -0.1, 0.45, 0.35, 1, 0], "pitch": [0, 0, 0.25, -0.15, 0.45, 0.35, 1, 0], "tall": [0, 0, 0.25, 0.06, 0.45, -0.06, 1, 0]},
	"bite": {"label": "Bite", "time": 0.6, "clips": ["Bite_Front", "Bite", "Bite_InPlace"], "words": ["bite"],
		"ahead": [0, 0, 0.3, -0.12, 0.5, 0.45, 0.62, 0.4, 0.72, 0.46, 1, 0], "pitch": [0, 0, 0.3, -0.3, 0.5, 0.75, 0.62, 0.5, 0.72, 0.8, 1, 0], "tall": [0, 0, 0.3, 0.05, 0.5, -0.12, 1, 0]},
	"shoot": {"label": "Shoot", "time": 0.5, "clips": ["1H_Ranged_Shoot", "Pistol_Shoot", "Gun_Shoot", "Spell_Simple_Shoot"], "words": ["shoot", "spit"],
		"ahead": [0, 0, 0.3, 0.04, 0.45, -0.12, 1, 0], "pitch": [0, 0, 0.3, 0.05, 0.45, -0.2, 1, 0]},
	"throw": {"label": "Throw", "time": 0.6, "clips": ["Throw", "OverhandThrow", "Sword_Attack", "Punch_Cross", "Punch_Right", "Punch"], "words": ["throw", "toss"],
		"ahead": [0, 0, 0.35, -0.1, 0.55, 0.2, 1, 0], "pitch": [0, 0, 0.35, -0.25, 0.55, 0.35, 1, 0]},
	"cast": {"label": "Cast a spell", "time": 1.2, "clips": ["Spellcast_Long", "Spell_Simple_Shoot"], "words": ["cast", "spell"],
		"up": [0, 0, 0.4, 0.15, 0.7, 0.15, 1, 0], "tall": [0, 0, 0.4, 0.15, 0.7, 0.12, 0.85, -0.08, 1, 0], "roll": [0, 0, 0.2, 0.08, 0.35, -0.08, 0.5, 0.08, 0.65, -0.08, 0.8, 0, 1, 0]},
	"hit": {"label": "Get hit", "time": 0.4, "clips": ["Hit_A", "Hit_Chest", "HitReact", "HitRecieve", "HitReceive", "Idle_HitReact1"], "words": ["hit", "hurt", "damage"],
		"ahead": [0, 0, 0.3, -0.14, 1, 0], "pitch": [0, 0, 0.3, -0.16, 1, 0], "roll": [0, 0, 0.3, 0.12, 0.6, -0.05, 1, 0], "red": [0, 0, 0.2, 1, 1, 0]},
	"block": {"label": "Block", "time": 0.4, "clips": ["Block", "Hit_Head", "HitRecieve_2", "Duck", "Idle_HitReact2"], "words": ["block", "defend", "dodge"],
		"ahead": [0, 0, 0.35, -0.12, 1, 0], "tall": [0, 0, 0.35, -0.12, 1, 0]},
	"use": {"label": "Reach out", "time": 0.8, "clips": ["Interact", "PickUp", "PickUp_Table"], "words": ["interact", "pickup"],
		"ahead": [0, 0, 0.4, 0.15, 0.65, 0.15, 1, 0], "pitch": [0, 0, 0.4, 0.35, 0.65, 0.35, 1, 0]},
	"talk": {"label": "Talk", "time": 2.2, "loop": true, "clips": ["Idle_Talking_Loop", "Talk", "Talking"], "words": ["talk", "speak"],
		"pitch": [0, 0, 0.08, 0.09, 0.16, 0, 0.26, 0.07, 0.36, 0, 0.6, 0.1, 0.7, 0.02, 0.8, 0.06, 1, 0],
		"tall": [0, 0, 0.08, -0.03, 0.16, 0.03, 0.26, -0.03, 0.36, 0.02, 0.6, -0.04, 0.7, 0.03, 0.8, -0.02, 1, 0],
		"yaw": [0, 0, 0.3, 0.12, 0.55, 0.05, 0.75, -0.14, 1, 0], "roll": [0, 0, 0.3, 0.04, 0.65, -0.05, 1, 0]},
	"nod": {"label": "Nod (yes)", "time": 0.9, "clips": ["Yes"], "words": ["nod"],
		"pitch": [0, 0, 0.2, 0.2, 0.4, 0, 0.6, 0.2, 1, 0]},
	"shake": {"label": "Shake (no)", "time": 0.9, "clips": ["No"], "words": ["shake"],
		"yaw": [0, 0, 0.17, 0.35, 0.4, -0.35, 0.62, 0.3, 0.82, -0.2, 1, 0]},
	"wave": {"label": "Wave", "time": 1.2, "clips": ["Wave"], "words": ["wave", "greet"],
		"roll": [0, 0, 0.15, 0.2, 0.35, -0.2, 0.55, 0.2, 0.75, -0.2, 1, 0], "up": [0, 0, 0.15, 0.04, 0.8, 0.04, 1, 0]},
	"bow": {"label": "Bow", "time": 1.6, "words": ["bow_", "_bow"],
		"pitch": [0, 0, 0.35, 0.65, 0.65, 0.65, 1, 0]},
	"look": {"label": "Look around", "time": 2.4, "words": ["look"],
		"yaw": [0, 0, 0.2, 0.7, 0.4, 0.7, 0.65, -0.7, 0.8, -0.7, 1, 0]},
	"jump": {"label": "Jump", "time": 0.8, "clips": ["Jump_Full_Short", "Jump"], "words": [],
		"up": [0, 0, 0.2, 0, 0.5, 0.5, 0.8, 0, 1, 0], "tall": [0, 0, 0.18, -0.2, 0.35, 0.15, 0.5, 0.05, 0.82, -0.18, 1, 0]},
	"cheer": {"label": "Cheer", "time": 0.6, "loop": true, "clips": ["Cheer"], "words": ["cheer", "victory"],
		"up": [0, 0, 0.45, 0.22, 0.9, 0, 1, 0], "tall": [0, -0.08, 0.3, 0.1, 0.9, 0, 1, -0.08], "roll": [0, 0, 0.25, 0.06, 0.75, -0.06, 1, 0]},
	"dance": {"label": "Dance", "time": 1.6, "loop": true, "still": true, "clips": ["Dance", "Dance_Loop"], "words": ["dance"],
		"roll": [0, 0, 0.12, 0.2, 0.37, -0.2, 0.62, 0.2, 0.87, -0.2, 1, 0], "side": [0, 0, 0.12, 0.1, 0.37, -0.1, 0.62, 0.1, 0.87, -0.1, 1, 0],
		"up": [0, 0, 0.12, 0.08, 0.25, 0, 0.37, 0.08, 0.5, 0, 0.62, 0.08, 0.75, 0, 0.87, 0.08, 1, 0], "yaw": [0, 0, 0.25, 0.4, 0.75, -0.4, 1, 0]},
	"tremble": {"label": "Tremble", "time": 0.16, "loop": true, "words": ["tremble", "scared"],
		"side": [0, 0, 0.25, 0.02, 0.75, -0.02, 1, 0], "tall": [0, -0.06, 1, -0.06]},
	"eat": {"label": "Eat", "time": 1.4, "loop": true, "still": true, "clips": ["Eating", "Eat"], "words": ["eating"],
		"pitch": [0, 0.3, 0.25, 0.42, 0.5, 0.3, 0.75, 0.42, 1, 0.3]},
	"sit": {"label": "Sit", "time": 3.0, "loop": true, "still": true, "clips": ["Sit_Chair_Idle", "Sitting_Idle_Loop", "Sitting_Idle", "Sit_Idle"], "words": ["sitting"],
		"tall": [0, -0.12, 0.5, -0.1, 1, -0.12]},
	"sleep": {"label": "Sleep", "time": 3.6, "loop": true, "still": true, "clips": ["Lie_Idle", "Sleep"], "words": ["sleep"],
		"lie": [0, 1, 1, 1], "tall": [0, 0, 0.45, 0.05, 1, 0]},
}
# How it gets along when it has no walk of its own; the number says how much of each.
const GAITS := {
	"step": {"label": "Steps", "up": 0.04, "roll": 0.05},
	"hop": {"label": "Hops", "up": 0.22, "tall": 0.14},
	"waddle": {"label": "Waddles", "up": 0.03, "roll": 0.16},
	"gallop": {"label": "Gallops", "up": 0.1, "pitch": 0.14},
	"slither": {"label": "Slithers", "yaw": 0.3, "side": 0.07},
	"glide": {"label": "Glides"},
	"float": {"label": "Floats", "float": 0.12},
}
# What the rest of the game calls them (the classic models' animation names).
const NAMES := {"1H_Melee_Attack_Chop": "attack", "1H_Ranged_Shoot": "shoot", "Hit_A": "hit", "Block": "block"}
const WALK := {"clips": ["Walking_A", "Walk", "Walking", "Walk_Loop", "Fast_Flying", "Run", "Gallop"], "words": ["walk", "run", "crawl", "slither", "fly", "move", "swim"]}
const STROLL := {"clips": ["Strolling"]}  # (a real walk, where the usual one is a jog)
const BACK := {"clips": ["Walking_Backwards", "Walk_Back", "Run_Back"], "words": ["backward"]}
const IDLE := {"clips": ["Idle", "Idle_Loop", "Flying_Idle"], "words": ["idle", "stand"]}
const DIE := {"clips": ["Death_A", "Death", "Death01", "Die"], "words": ["death", "die", "dead"]}

const MOVING := 0.3            # squares per second; slower than this counts as standing
const LOOP_TIME := 4.0         # seconds a looping move goes on when nobody says how long
const EASE := 0.25             # seconds a looping move takes to begin and to end
const FALL_TIME := 0.45

# The pose now.
var ahead := 0.0
var side := 0.0
var up := 0.0
var pitch := 0.0
var roll := 0.0
var yaw := 0.0
var tall := 0.0
var red := 0.0
var lie := 0.0                 # 0 = stands, 1 = lies on its side

var gait := "step"
var once := ""                 # the move playing one time
var loop := ""                 # the one going on ...
var kept := ""                 # ... and the one it goes on with until told otherwise
var dead := false              # nothing goes on any more (it falls here, or has its own animation for that)
var falls := false
var fall := 0.0                # 0 = standing, 1 = lying dead

var _once_t := 0.0
var _loop_t := 0.0
var _left := 0.0               # seconds the loop still has
var _amp := 0.0                # how much of the loop shows: it eases in and out
var _walk := 0.0               # the same for walking
var _phase := 0.0
var _age := randf() * 10.0     # so a herd doesn't breathe in step


static func id_of(name: String) -> String:
	return name if MOVES.has(name) else str(NAMES.get(name, ""))


# The animation of these that means `what` (an entry of MOVES, or WALK, IDLE ...), or "".
static func clip(names: PackedStringArray, what: Dictionary) -> String:
	var plain := {}
	for n in names:
		plain[n.get_slice("|", n.get_slice_count("|") - 1).to_lower()] = n
	for c in what.get("clips", []):
		if plain.has(str(c).to_lower()):
			return plain[str(c).to_lower()]
	for w in what.get("words", []):
		for p in plain:
			if str(p).contains(w):
				return plain[p]
	return ""


# seconds: for a looping one; 0 = its usual time.
func start(id: String, seconds := 0.0) -> void:
	if not MOVES.has(id) or dead:
		return
	if MOVES[id].has("loop"):
		if loop != id:
			_loop_t = 0.0
			_amp = 0.0
		loop = id
		_left = seconds if seconds > 0.0 else LOOP_TIME
	else:
		once = id
		_once_t = 0.0


# Goes on with this one until told otherwise ("" = no longer).
func keep(id: String) -> void:
	if id == kept:
		return
	if kept == loop:
		_left = 0.0
	kept = id if MOVES.has(id) and MOVES[id].has("loop") else ""


func stop() -> void:
	once = ""
	_left = 0.0


# tips: it falls over here; else an animation of its own shows that.
func set_dead(on: bool, tips: bool, instant: bool) -> void:
	dead = on
	falls = on and tips
	once = ""
	if on:
		loop = ""
	on = falls
	if instant:
		fall = 1.0 if on else 0.0


func busy() -> bool:
	return once != ""


# The next pose. whole: it walks and breathes this way too, having no animations of its own.
func step(delta: float, speed: float, whole: bool) -> void:
	ahead = 0.0
	side = 0.0
	up = 0.0
	pitch = 0.0
	roll = 0.0
	yaw = 0.0
	tall = 0.0
	red = 0.0
	lie = 0.0
	_age += delta
	fall = move_toward(fall, 1.0 if falls else 0.0, delta / FALL_TIME)
	if whole and (falls or not dead):
		_gait(delta, speed)
	if once != "":
		var m: Dictionary = MOVES[once]
		_once_t += delta / float(m["time"])
		if _once_t >= 1.0:
			once = ""
		else:
			_add(m, _once_t, 1.0)
	if loop == "" and kept != "" and not dead:
		loop = kept
		_loop_t = 0.0
		_amp = 0.0
	if loop != "":
		var m: Dictionary = MOVES[loop]
		_left -= delta
		var on := (_left > 0.0 or loop == kept) and not (m.has("still") and speed > MOVING)
		_amp = move_toward(_amp, 1.0 if on else 0.0, delta / EASE)
		_loop_t = fmod(_loop_t + delta / float(m["time"]), 1.0)
		if _amp > 0.0:
			_add(m, _loop_t, smoothstep(0.0, 1.0, _amp))
		elif _left <= 0.0 and loop != kept:
			loop = ""


func _gait(delta: float, speed: float) -> void:
	var g: Dictionary = GAITS.get(gait, GAITS["step"])
	_walk = move_toward(_walk, clampf(speed / 2.0, 0.0, 1.0) if speed > MOVING and not falls else 0.0, delta * 5.0)
	_phase = fmod(_phase + delta * (5.0 + 2.5 * minf(speed, 6.0)), TAU) if _walk > 0.0 else 0.0
	var s := sin(_phase)
	var alive := 1.0 - fall
	up += float(g.get("up", 0.0)) * absf(s) * _walk
	tall += float(g.get("tall", 0.0)) * (absf(s) - 0.5) * _walk
	roll += float(g.get("roll", 0.0)) * s * _walk
	pitch += float(g.get("pitch", 0.0)) * s * _walk
	yaw += float(g.get("yaw", 0.0)) * s * _walk
	side += float(g.get("side", 0.0)) * cos(_phase) * _walk
	if g.has("float"):
		up += float(g["float"]) * (1.0 + 0.4 * sin(_age * 2.0)) * alive
	tall += 0.012 * sin(_age * 1.8) * alive  # it breathes


func _add(m: Dictionary, t: float, k: float) -> void:
	ahead += at(m, "ahead", t) * k
	side += at(m, "side", t) * k
	up += at(m, "up", t) * k
	pitch += at(m, "pitch", t) * k
	roll += at(m, "roll", t) * k
	yaw += at(m, "yaw", t) * k
	tall += at(m, "tall", t) * k
	red += at(m, "red", t) * k
	lie += at(m, "lie", t) * k


# A curve of a move at time t.
static func at(m: Dictionary, channel: String, t: float) -> float:
	var c: Array = m.get(channel, [])
	for i in range(2, c.size(), 2):
		if t <= float(c[i]):
			return lerpf(float(c[i - 1]), float(c[i + 1]), smoothstep(float(c[i - 2]), float(c[i]), t))
	return 0.0


# The pose as a transform for something that fills `box` (in the character's own space,
# facing -Z, its feet at 0), so that none of it goes below where it stands.
func transform(box: AABB) -> Transform3D:
	var down := maxf(fall * fall, clampf(lie, 0.0, 1.0))  # falls faster and faster
	# Tall things tip over sideways. Low, wide ones (a snake, a spider) turn on their backs.
	var over := PI if fall > 0.0 and box.size.y < 0.6 * minf(box.size.x, box.size.z) else PI / 2.0
	if lie > 0.0 and fall == 0.0 and box.size.y < minf(box.size.x, box.size.z):
		over = 0.0  # it lies already
	var thin := 1.0 / sqrt(maxf(1.0 + tall, 0.1))
	var b := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -pitch) * Basis(Vector3.BACK, -roll - over * down) \
			* Basis.from_scale(Vector3(thin, maxf(1.0 + tall, 0.1), thin))
	# It turns about the middle of what it stands on.
	var foot := Vector3(box.get_center().x, box.position.y, box.get_center().z)
	var low := 0.0
	if b != Basis.IDENTITY:
		low = INF
		for i in 8:
			low = minf(low, (b * (box.get_endpoint(i) - foot)).y)
	var o := foot - b * foot + Vector3(side, up - low - box.position.y * fall, -ahead)
	return Transform3D(b, o)
