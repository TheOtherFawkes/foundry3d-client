extends RefCounted
# Everybody of the campaign: names, looks and stats (Moerk Borg's; other systems get only the hit points).

const UB := "universal-base-characters/"
const OF := "modular-character-outfits-fantasy/"


# tints: slot -> colour; hair "" = bald.
static func person(sex: String, outfit: String, skin: String, hair: String, hair_c: String, cloth: String, legs: String, more := {}) -> Dictionary:
	var parts := {"body": OF + sex + "_" + outfit + "_Body", "arms": OF + sex + "_" + outfit + "_Arms", "legs": OF + sex + "_" + outfit + "_Legs", "brows": UB + "Eyebrows"}
	parts["feet"] = OF + sex + "_Peasant_Feet"
	if hair != "":
		parts["hair"] = UB + hair
	if more.get("beard"):
		parts["beard"] = UB + "Hair_Beard"
	if more.get("hood"):
		parts["headwear"] = OF + sex + "_Ranger_Head_Hood"
	var tint := {"skin": skin, "body": cloth, "arms": cloth, "legs": legs, "feet": "4a3a30", "hair": hair_c, "beard": hair_c, "brows": hair_c, "headwear": more.get("hood", cloth)}
	var look := {"v": 1, "base": UB + "Superhero_%s_FullBody" % sex, "parts": parts, "extras": more.get("extras", []), "tint": tint}
	if more.has("width"):
		look["width"] = more["width"]
	return look


static func beast(file: String, more := {}) -> Dictionary:
	var l := {"v": 1, "obj": "asset:bundled/" + file}
	l.merge(more)
	return l


static func actor(key: String, name: String, hp: int, armor: String, attack: String, morale: int, special: String, description: String, more := {}) -> Dictionary:
	var a := {"key": key, "name": name, "type": "creature", "hp": hp,
			"system": {"hp": {"value": hp, "max": hp}, "armor": armor, "attack": attack, "morale": morale, "special": "<p>%s</p>" % special, "description": "<p>%s</p>" % description}}
	a.merge(more, true)
	return a


static func make() -> Dictionary:
	var F := "friendly"
	var N := "neutral"
	var dead := "8f9c84"
	var list := [
		# 1 Crow's Rest
		actor("hedda", "Hedda Grole", 9, "", "Bone saw d6", 9, "Knows every corpse by its feet.", "Undertaker of Crow's Rest. Dry, tired, exact. Has laid out four hundred dead and never yet had to feed one.",
				{"attitude": F, "known": true, "height": 47, "look": person("Female", "Peasant", "d8b8a4", "Hair_Buns", "8c8a86", "3c3a40", "2c2a30")}),
		actor("risen", "The Unburied", 6, "", "Cold hands d4", 12, "Falls at 0 HP and gets up again after d6 rounds, unless its name is said over it.", "Somebody's father. The feet still have the tag on.",
				{"look": person("Male", "Peasant", dead, "Hair_Buzzed", "4c4a44", "7c7868", "5a5648")}),
		actor("risen-woman", "The Unburied", 5, "", "Cold hands d4", 12, "Falls at 0 HP and gets up again after d6 rounds, unless its name is said over it.", "She was buried in her good dress.",
				{"look": person("Female", "Peasant", dead, "Hair_Long", "5a5248", "8a8478", "5c584e")}),
		actor("grave-rat", "Grave Rat", 2, "", "Bite d3", 7, "Its bite festers: test Toughness DR 8 or lose 1 HP at dawn.", "Fat, unafraid, and fond of candles.",
				{"look": beast("clutter/easy-animated-enemy-pack-jan-2019/Rat.obj", {"walk": "waddle", "size": 3.2})}),
		# 2 The gallows road
		actor("ketil", "Ketil One-Shoe", 5, "", "Boot d3", 7, "Sells what the dead no longer need. Never says where he got it.", "A pedlar with one good shoe and an eye for yours.",
				{"attitude": F, "known": true, "height": 45, "look": person("Male", "Ranger", "c8a184", "Hair_SimpleParted", "6a3c22", "6c5a34", "3e3424", {"beard": true, "extras": [OF + "Male_Ranger_Body_Belts"]})}),
		actor("gallows-dog", "Gallows Dog", 6, "-d2", "Bite d6", 8, "Smells fear: attacks whoever has the fewest HP.", "It learned to wait under the rope.",
				{"look": beast("characters/ultimate-animated-animals-july-2021/Wolf.gltf", {"size": 0.36})}),
		actor("corpse-thief", "Corpse Thief", 7, "-d2", "Hook and knife d6", 6, "Flees when the first of them falls.", "They stopped waiting for people to die by themselves.",
				{"look": person("Male", "Ranger", "b89a80", "", "2a2420", "4a4238", "302a24", {"hood": "3a3630", "extras": [OF + "Male_Ranger_Body_Belts", OF + "Male_Ranger_Arms_Bracer"]})}),
		actor("toll-keeper", "Old Marrow", 12, "-d4", "Halberd d8", 10, "Cannot be bribed, only answered.", "Keeper of the toll at Tollen Water for longer than anyone has lived.",
				{"attitude": N, "known": true, "height": 58, "look": person("Male", "Ranger", "a89c90", "Hair_Long", "c8c4bc", "2e3034", "24262a", {"beard": true, "hood": "26282c", "extras": [OF + "Male_Ranger_Acc_Pauldron", OF + "Male_Ranger_Body_Belts"]})}),
		# 3 The drowned camp
		actor("anselm", "Brother Anselm", 6, "", "Staff d4", 8, "Prays aloud, and gets the words a little wrong.", "Pilgrim, was a monk. Shares his bread with everyone and notices who doesn't eat.",
				{"attitude": F, "known": true, "look": person("Male", "Peasant", "caa88e", "Hair_Buzzed", "7a6a58", "5c4632", "46362a", {"beard": true})}),
		actor("ysolde", "Dame Ysolde", 10, "-d2", "Sword d6", 9, "Sworn to see the others to Tollen.", "An old soldier with her husband's name sewn into her coat. She wants it rung for.",
				{"attitude": F, "known": true, "height": 53, "look": person("Female", "Ranger", "b88f74", "Hair_Buzzed", "b8b4ac", "5c2e2a", "33282a", {"extras": [OF + "Female_Ranger_Body_Belts", OF + "Female_Ranger_Acc_Pauldrons"]})}),
		actor("wenna", "Wenna", 4, "", "Kitchen knife d4", 6, "Has the sharpest ears in the camp.", "Fourteen, or says so. Carries her brother's shoes.",
				{"attitude": F, "known": true, "height": 32, "look": person("Female", "Peasant", "d6b096", "Hair_SimpleParted", "9a5a30", "7a7450", "4c4a38")}),
		actor("tomas", "Tomas the Cooper", 6, "", "Fists d2", 12, "Has been dead for nine days. If told so kindly he sits down and stays; if told cruelly he screams, and the mere hears.", "Quiet. Wet to the knees though it hasn't rained at the camp. Never eats, never blinks at the smoke.",
				{"attitude": F, "known": true, "look": person("Male", "Peasant", "b4b49c", "Hair_SimpleParted", "4a4034", "586064", "3c4246")}),
		actor("drowned", "Drowned Pilgrim", 7, "", "Drags under d6", 10, "On a hit: test Strength DR 12 or be pulled one step nearer to the water.", "The mere keeps what falls into it, and since the bell fell it gives some back.",
				{"look": person("Male", "Peasant", "7c958e", "Hair_Long", "2c3a34", "465650", "38443f")}),
		# 4 Tollen
		actor("krane", "Reeve Aldous Krane", 8, "", "Silver-topped cane d4", 7, "Lies with his hands folded.", "Head of Tollen. Sold the bell-metal in his head already, for what it would fetch.",
				{"attitude": N, "known": true, "look": person("Male", "Ranger", "d2a890", "Hair_SimpleParted", "3a3634", "3a2c4a", "2a2430", {"width": 1.2, "extras": [OF + "Male_Ranger_Body_Belts"]})}),
		actor("brida", "Brida of the Ninth Bell", 7, "", "Cleaver d6", 8, "Keeps a tally of strangers.", "Innkeeper. Loud, warm, frightened. Her cellar door is nailed shut and something knocks from inside in the evenings.",
				{"attitude": F, "known": true, "look": person("Female", "Peasant", "d4a486", "Hair_Buns", "a0481e", "8c3a30", "4a3a34", {"width": 1.15})}),
		actor("marta", "Marta Veil", 4, "", "None", 10, "Will answer any question that has Liv's name in it.", "The sexton's wife. Sits by a small grave and hums, so that it is not silent there.",
				{"attitude": F, "known": true, "look": person("Female", "Peasant", "cfb8a8", "Hair_Long", "56504a", "2a2c34", "20222a")}),
		actor("pim", "Old Pim", 5, "", "Spade d6", 8, "Counts under his breath. Never gets past nine.", "Gravedigger. Has dug the same six graves every morning for nine days.",
				{"attitude": F, "known": true, "height": 44, "look": person("Male", "Peasant", "b8947a", "", "d8d4cc", "6a6248", "4a4434", {"beard": true})}),
		actor("villager", "Villager of Tollen", 4, "", "Pitchfork d4", 5, "Hides at the first sign of the dead.", "Hasn't slept.",
				{"attitude": N, "look": person("Male", "Peasant", "c8a088", "Hair_SimpleParted", "5a4632", "746a54", "4a4438")}),
		actor("village-woman", "Woman of Tollen", 4, "", "Broom d3", 5, "Hides at the first sign of the dead.", "Hasn't slept.",
				{"attitude": N, "look": person("Female", "Peasant", "d0ac94", "Hair_Buns", "6a4a30", "5c6a5c", "464a40")}),
		# 5 The Quiet Mouth
		actor("orm", "Orm Veil", 8, "", "Bell hammer d6", 9, "Will not fight anyone who says Liv's name.", "Sexton of Tollen. He has been down here for nine nights, holding a rope that goes into the dark.",
				{"attitude": N, "known": true, "height": 55, "look": person("Male", "Peasant", "b89c88", "Hair_Long", "6a625a", "3c3e44", "2e3034", {"beard": true})}),
		actor("unrung", "The Unrung", 5, "", "Bone claw d4", 12, "Their mouths move, but nothing is heard within 3 m of them: no spoken spells there.", "Choir of those whose toll was swallowed. They sing with great feeling.",
				{"look": person("Female", "Peasant", "7f8c80", "Hair_Long", "3a3c3a", "8a8678", "7a7668")}),
		actor("cantor", "The Cantor", 9, "-d2", "Hymnal d6", 12, "While it stands, the Unrung get back d3 HP each round.", "Beats time for a choir nobody can hear.",
				{"height": 60, "look": person("Male", "Peasant", "74807a", "", "2a2c2a", "3a2024", "2a181c", {"hood": "3a2024", "beard": true})}),
		actor("quiet-mouth", "The Quiet Mouth", 40, "-d6", "Swallow d10", 10, "Swallowed on a natural 1 to defend: d6 a round, cut free with 8 damage. Every toll of the bell inside it costs it d8 HP and one step of armor (d6, d4, d2, none), and it loses its next turn.", "It is mostly mouth. It came up for the sound, and it has never been so full.",
				{"look": beast("clutter/easy-animated-enemy-pack-jan-2019/Frog.obj", {"walk": "hop", "size": 30.0, "tint": {"object": "ff9ec8"}}), "height": 100}),
	]
	return {"system": "morkborg", "folder": "Nine Nights Unburied", "actors": list}
