# The one place where volumes come together. What anybody hears of a sound is
#   its own x its playlist's x the scene's x the GM's for everyone x this computer's own (Settings > Audio).
# They all multiply: turning up any of them makes it louder, one at 0 silences it, and it is as loud as
# the recording only with all of them at 100 %. A track's own and its playlist's are its player's (track); the
# others belong to all sounds of a kind and are those of the audio buses (bus): "vol_music", "vol_ambient",
# "vol_effects", and "vol_master" for everything. All are loudness, 0 to 1; sliders show percent (sound_mixer.gd).


# e: a sound of the message "mix": v = its own, lv = its playlist's.
static func track(e: Dictionary) -> float:
	return maxf(0.0, float(e.get("v", 0.0))) * maxf(0.0, float(e.get("lv", 1.0)))


# own: this computer's, everyone: the GM's for everyone, scene: the shown scene's, each kind -> loudness (missing = 1).
static func bus(kind: String, own: Dictionary, everyone: Dictionary, scene: Dictionary) -> float:
	return float(own.get(kind, 1.0)) * float(everyone.get(kind, 1.0)) * float(scene.get(kind, 1.0))
