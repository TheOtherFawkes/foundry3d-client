extends RefCounted
# What the players can be shown (Handouts, all hidden until the GM shows them), the GM's notes, and the items.


static func item(key: String, name: String, description: String, more := {}) -> Dictionary:
	var o := {"key": key, "name": name, "type": "misc", "description": description, "system": {"description": "<p>%s</p>" % description, "quantity": 1}}
	o["system"].merge(more.get("system", {}), true)
	if more.has("type"):
		o["type"] = more["type"]
	return o


static func page(key: String, name: String, text: String) -> Dictionary:
	return {"key": key, "name": name, "text": text.dedent().strip_edges()}


static func make() -> Dictionary:
	return {"system": "morkborg", "folder": "Nine Nights Unburied", "items": [
		item("lych-coin", "Lych Coin", "Two were laid on your eyes. This is the third. Whoever pays with it gets what they asked for, once, and the seller regrets it at dawn."),
		item("name-tags", "String of Name Tags", "Eleven toe tags on a cord. Read one aloud over one of the Unburied and it stays down. (Nine of the names fit somebody.)"),
		item("drowned-bell-rope", "Drowned Bell Rope", "Nine fathoms, always wet. A knot tied in it can only be undone by whoever tied it."),
		item("hammer-of-hanne", "Hammer of Hanne", "The bell-founder's hammer. Rings when it strikes the dead. The Quiet Mouth's armor counts as one step less against it.",
				{"type": "weapon", "system": {"damageDie": "1d6", "weaponType": "melee", "handed": 1}}),
		item("sextons-key", "Sexton's Key", "Iron, warm, tied to a child's hair ribbon."),
	], "journal": [
		page("gm-0", "GM 0: Nine Nights Unburied", """
			What happened. Tollen's passing bell, Mother Hush, was rung nine times over every corpse. That is what keeps the dead down. Nine nights ago the sexton Orm Veil had to bury his daughter Liv. He could not ring for her. He cut the bell down, and it fell through the crypt floor into the cave below. The Quiet Mouth, a pale toad as big as a barn door, swallowed it whole. Since then no toll has been heard, and nobody stays buried.

			The characters were taken for dead and laid out in Crow's Rest. Nobody has rung for them. "So you are not dead", says the undertaker, "only late."

			The end. Whoever rings Mother Hush again says one name aloud. That one lies down for good. All others are let go: the Unburied lie down in peace, the late are simply alive. The name can be anybody's: Liv's, Orm's, the Reeve's, their own.

			The five scenes, in order: corpse-house, gallows-road, drowned-camp, tollen, the-quiet-mouth. About one evening, two if they talk to everybody.

			For parties of 3 to 5 fresh characters. Too hard? Leave out one creature of each pair. Too easy? Let the Unburied get up again.
			"""),
		page("gm-1", "GM 1: Corpse-house", """
			Read aloud: "Cold stone under your back. A coin slides off your eye and rolls away. Somebody has tied a tag to your toe, and the name on it is yours."

			Hedda Grole sits in the office next door, writing. She isn't surprised. She wants them to leave by the lych door, as the dead do: the front door is for the living. She has the key to nothing.

			The ossuary west of the hall holds two of the Unburied and a rat. They only want to be let out.

			Puzzle, the three saints (chapel, east): touch them in the order of the undertaker's verse: Orla weeps (left), Hob sleeps (on the altar), Vael reaps (right). Vael too early: test Agility DR 10 or d2 damage, and it starts over. The last one opens the lych door. Handout: The undertaker's verse.

			In the chapel lies a Lych Coin. The gate in the churchyard is the way out: show them gallows-road.
			"""),
		page("gm-2", "GM 2: The gallows road", """
			A travel scene. Press Set off in the bottom line; the group walks by itself, slowly, and everyone can move within it.

			Read aloud: "Rain. The road to Tollen is lined with gallows, and somebody has been taking good care of them."

			After 50 m: Ketil One-Shoe under his own gallows, with a fire. He sells boots, one at a time, and tells them what he heard: nine nights without a bell, and the dead walking towards Tollen, not away from it.

			After 105 m: the robbed corpse wagon. Two thieves and two gallows dogs. The fight starts by itself. In the wagon: the String of Name Tags.

			After 165 m: the toll house. Stop the group here. Old Marrow says: "What did you bring into the world, and will leave behind, and others use it more than you?" Puzzle: coin, bread or book. The answer is your name: write it in the book and the gate opens. Whoever writes has trouble remembering it for an hour. Handout: The toll rhyme.

			Behind the gate: show them drowned-camp.
			"""),
		page("gm-3", "GM 3: The drowned camp", """
			Read aloud: "A fire on the shore of a black mere. Four pilgrims make room without asking who you are. Out in the water stands a shrine, up to its windows."

			Brother Anselm shares bread, Dame Ysolde keeps watch, Wenna listens, Tomas the Cooper says little.

			Puzzle, who is dead? Tomas. Look into the packs (E): his bread is green, he has a toe tag. He doesn't eat or blink, and he is wet to the knees. Told kindly, he sits down and stays, and tells them the bell lies under the chapel. Told cruelly, he screams and the mere hears.

			Sleeping by the fire heals as usual. It also brings four Drowned Pilgrims out of the mere. If Tomas was told kindly, two of them stay in the water: delete them.

			In the shrine lies the Drowned Bell Rope. The way north leads to Tollen: show them tollen.
			"""),
		page("gm-4", "GM 4: Tollen", """
			Read aloud: "Tollen. Lights in every window and nobody asleep. The chapel tower has four open arches, and nothing hangs in them."

			Reeve Krane (square) says the bell is being repaired. It isn't. He sold the metal in his head already. Brida (inn) knows Orm went into the chapel nine nights ago and didn't come out. Old Pim (churchyard) digs the same graves every morning. Marta Veil sits by the smallest stone.

			Puzzle, the stone without tolls: every gravestone says nine tolls. Read them (E). Liv's, by the dead willow in the east corner, says none. The Sexton's Key lies there, and the crypt door behind the chapel's altar opens. Handouts: The sexton's letter, The parish book.

			Three of the Unburied wander behind the chapel. In the crypt: the Hammer of Hanne, and the hole. Climbing down: show them the-quiet-mouth.
			"""),
		page("gm-5", "GM 5: The Quiet Mouth", """
			Read aloud: "You land on bricks and other people's coffins. It drips. You see it drip. You don't hear it."

			The choir: five Unrung and their Cantor. They only fight whoever crosses the rows or speaks up. South of them a passage leads to Orm Veil and his nine candles. He won't fight anyone who says Liv's name. He knows about the ropes, and can be brought along to pull one.

			The Quiet Mouth sits in the pool: 40 HP, armor d6, bite d10. Three bell ropes hang around the cave. Puzzle: each pull (E) tolls the bell in its belly. Take d8 from its HP, lower its armor by one step (d6, d4, d2, none), and it loses its next turn. The third toll makes it give up the bell. It can also simply be killed.

			Then somebody rings Mother Hush (E at the bell) and says one name. Give them time for this.

			Read aloud at the end: "Nine tolls. After the ninth it is quiet, and for the first time it is only quiet."
			"""),
		page("verse", "The undertaker's verse", """
			Chalked on the lid of a coffin:

			First she weeps for you.
			Then he sleeps for you.
			Last he reaps you, and the door is open.
			Do not hurry him.
			"""),
		page("toll", "The toll rhyme", """
			Cut into the board beside the gate:

			It was given to you and you never paid.
			You carry it everywhere and it has no weight.
			Others use it more than you.
			Leave it here and go through.
			"""),
		page("letter", "The sexton's letter", """
			Marta,

			they want nine for her. I have rung nine for everyone, for drunks and for the old Reeve and for the brothers who killed each other. I had my hand on the rope and I counted to none.

			If nobody rings, she isn't gone. That is what the bell is for. So there will be no bell.

			I left the key with her.

			O.
			"""),
		page("book", "The parish book", """
			Aldis Krane, nine tolls.
			Old Tove, nine tolls.
			A stranger, nine tolls all the same.
			Miller Jost, nine tolls.
			Gerda who sang, nine tolls.
			Liv, daughter of the sexton,

			The line ends there. The pen went through the paper.
			"""),
	]}
