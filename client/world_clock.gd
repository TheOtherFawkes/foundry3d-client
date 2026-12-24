extends RefCounted
# The world clock on this computer: Foundry's world time as the bot last sent it (message "clock",
# rules-bot/clock.js), carried on in between. Scenes whose sky says so ("c": 1) take their hour
# from it, and their sky and light from two curves over the day that the GM can edit
# (day_night.gd): points [hour 0-24, 0-1], smooth from one to the next and over midnight.

# As a scene at a fixed hour looks. sky: 0 = night, 0.5 = dusk, 1 = the scene's own sky.
# light: 1 = as bright as that sky makes it by day, 0 = black.
const USUAL := {
	"sky": [[5.0, 0.0], [6.2, 0.5], [7.4, 1.0], [16.6, 1.0], [17.8, 0.5], [19.0, 0.0]],
	"light": [[5.0, 0.35], [6.2, 0.9], [7.4, 1.0], [16.6, 1.0], [17.8, 0.9], [19.0, 0.35]],
}
const GLIDE := 1.5                 # seconds in which the sky follows when the time is changed

var known := false                 # Foundry's time has come
var run := ""                      # "" = stands still, "speed", "real" = keeps to real time
var speed := 1.0                   # seconds of the world per second
var hours := 24
var mins := 60
var secs := 60
var curves := USUAL.duplicate(true)
var _t := 12.0 * 3600.0            # the time ...
var _at := 0                       # ... at this moment (ms)
var _off := 0.0                    # how far the sky still is from the hour it should have
var _off_at := 0


func take(msg: Dictionary) -> void:
	var was := sky_hour()
	hours = maxi(1, int(msg.get("hours", 24)))
	mins = maxi(1, int(msg.get("mins", 60)))
	secs = maxi(1, int(msg.get("secs", 60)))
	run = str(msg.get("run", ""))
	speed = maxf(0.0, float(msg.get("speed", 1.0)))
	_t = float(msg.get("t", 0.0))
	_at = Time.get_ticks_msec()
	for k in USUAL:
		curves[k] = msg[k] if msg.get(k) is Array and not msg[k].is_empty() else USUAL[k].duplicate(true)
	_off = wrapf(was - hour(), -12.0, 12.0) if known else 0.0
	_off_at = _at
	known = true


func day() -> float:
	return float(hours * mins * secs)


# Seconds since midnight.
func of_day() -> float:
	var passed := (Time.get_ticks_msec() - _at) / 1000.0 * speed if run != "" else 0.0
	return fposmod(_t + passed, day())


# The time of day as 0-24, whatever the length of the world's days.
func hour() -> float:
	return of_day() / day() * 24.0


# The hour the sky shows: it glides there when the time is changed.
func sky_hour() -> float:
	var p := (Time.get_ticks_msec() - _off_at) / 1000.0 / GLIDE
	return hour() if p >= 1.0 else fposmod(hour() + _off * (1.0 - smoothstep(0.0, 1.0, p)), 24.0)


# "14:05". of: seconds since midnight.
func text(of := -1.0) -> String:
	var s := int(of_day() if of < 0.0 else of)
	return "%02d:%02d" % [s / secs / mins, s / secs % mins]


func value(which: String, at: float) -> float:
	return sample(curves[which], at)


static func sample(points: Array, at: float) -> float:
	var n := points.size()
	var i := 0
	while i < n and float(points[i][0]) <= at:
		i += 1
	var a: Array = points[posmod(i - 1, n)]
	var b: Array = points[i % n]
	var from := float(a[0]) - (24.0 if i == 0 else 0.0)
	var to := float(b[0]) + (24.0 if i == n else 0.0)
	if to - from < 0.001:
		return float(b[1])
	return lerpf(float(a[1]), float(b[1]), smoothstep(0.0, 1.0, (at - from) / (to - from)))
