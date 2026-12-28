# Light, sight, weather, sky, clock

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Twenty-second slice: light, vision, sound, scripted movement, LLM.md (owner ask, built 2026-12-14, awaiting the owner's test)

- Scene JSON adds `lighting` {on, amb}, `lights` [{x,z,y,b,d,c,neg,on}], `sounds` [{x,z,y,s,r,v,on}], prop name at index 9, piece `lb`/`sb` (light/sound blocked). Full format in `LLM.md` (kept for AIs; update it with any format change).
- `client/scene_fx.gd` (child of SceneView): OmniLights (negative = darkness), AudioStreamPlayer3D loops (`sounds.gd` LOOPS/fetch_loop), DM marks, grey post shader for darkvision/amp, ambient by `amb`; `light_at(p)` 0-2 uses `scene_view.light_blocked` (LIGHT_PASS/SOUND_PASS by wall type, piece overrides). Quality 0-2 caps lights on/shadows (`user://launch.cfg` [graphics], F2). Carried lights from token `light` (`lt` in positions).
- Vision: foundry.js `visionOf`/`lightOf`/`tokenVision` read token sight + detection modes (system-agnostic; Mörk Borg sets only sight on/off). Clients send `light` {a, b, los, dist} with attacks/rolls/enemy orders; bot `lightInfo` + `LIGHT_RULES` (config `lightRules`) -> drMod; Foundry hook `foundry3d.lightCheck(kind, info)` may change it; stored as chat flag `foundry3d.light`.
- DM: Light/Sound tools + `client/dm_fx.gd` panel (dm.fx), object Name field, Wall style Light/Sound dropdowns.
- Scripts: `WHEN scene STARTS`, `MOVE/PATROL/HALT` (bot movers; props glide via `prop-move`, late joiners get `prop-moves`; enemies via enemyMove + `enemy-path`). Movers stop on setLogic/new scene.
- Import folder `rules-bot/import/*.json` (runImports on scene-list): full scenes saved; `{name, generate}` sent to the DM client as `generate-request`, which generates and saves without touching the edited scene. done/ and failed/ subfolders.

### Darkness sources (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/dark_volume.gd`, one per light with `neg` 1 and per token with a darkness light: a black cloud (dome, down to the floor) drawn by its own shader, because Godot's fog volumes need Forward+. It replaces the negative light.
- Light: an unseen mesh of the same shape on visual layer 3 casts the shadows. Walls, shut doors, floors and roofs cut the shape.
- Rules use the same shape and numbers as the shader: `scene_fx.gd light_at` and `dark_between`. Clients send `dark` beside `los`; `los` stays walls only, so darkness makes a target unseen but never refuses an attack.
- Foundry decides which senses work in it: `pierce` in `foundry.js visionOf` = detection modes that aren't sight or ignore walls. Darkvision doesn't, as in Foundry.
- See-through things are sorted against it by `sorting_offset`; mist is drawn first while a scene has darkness.

### Rain and snow (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/scene_weather.gd` (child of `scene_fx.gd`): the shader works out every drop from its number and the time; no particle nodes, no physics. Shaders adapted from NIMBLUX Lite (MIT, notice in the file).
- **Cover map:** the height of the highest thing (roof, upper floor, terrain, object) for every quarter square around the camera, a texture made in tiles, at most ~2 ms a frame. Drops below it aren't drawn, splashes lie on it. A new kind of thing that keeps rain off has to be added in `_structure`.
- `inside(p)` is the one answer to "inside or outside": under a ceiling, roof square, higher floor, or an object with roof, overhang, canopy, awning or tent in its name. Only clients know it.
- Scene JSON `weather` {k, a, w, dir} = the scene's own. What scripts or the GM in Play mode make of it is runtime state in the bot (`sc.weather`, gone when the scene is shown anew or the GM changes the scene's own): GM `weather-set {scene, weather|null, fade}`; bot `weather {scene, weather|null, fade}`.
- The bot asks a client `place-get {req, userId or id}` -> `place {req, inside}` (`askClient`, also used for routes). `light` in attacks, abilities and rolls carries `in: [attacker, target]`.
- Rules modules get `place` in `attack`, `use` and `testPenalty` (`systems/README.md`); the core gives weather no effect.
- Sound: bus Weather (low-pass) into Ambient. The setting `show_gm_fog` is now `show_gm_weather`.

### Mist without stacked shadows (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** the layers of fog make it look authentic, but a new shadow on each layer is ugly. So shadows of objects and characters lie on the ground only; the mist (`client/scene_fog.gd`) keeps its sheets and its look.
- `client/mist_light.gd`: lamps leave the mist out (visual layer 4); a second pass of its shader adds all lamps at once, which is also cheaper than Godot's pass per lamp. A new kind of lamp has to be in `scene_fx.gd shining()` and leave out that layer.
- Walls, shut doors, floors, roofs and darkness still stop the light: for each lamp and storey, a row of a picture says from where to where light gets in 256 directions, worked out anew when the lamp, a door or the walls move (under 1 ms). Edges fade on the lit side only.
- That pass is drawn after all the mist (`render_priority`), and what it gives goes to the screen without Godot's sRGB step; the shader does it.
- Check: `godot --headless --path client res://tests/mist_check.tscn`.

### Fog that starts at a distance, fog on always visible objects (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** distance fog is "only supposed to populate at distance"; objects that "always appear regardless of draw distance, with a pre determined fog value".
- Scene JSON `fog.st` = where the distance fog starts (m). Missing = 30, in older scenes too: that they fogged up right at the player was the complaint. `scene_fog.gd _set_haze` puts it and the draw distance into the one fog Godot has: clear up to where the first of them starts. `haze()` stays the one answer for shaders.
- `cover` (how much fog hides sky and horizon) gets less the further away the fog starts, so the landscape shows with ordinary fog.
- Object key `fa` (0-1, props index 19, only with `far`): `scene_view.gd _fog_on` mixes it into the object's own material (less albedo, the fog's colour as emission). A second see-through layer over the object flickered. `tint_far` follows the fog's colour and the light.
- Selection of several objects has "All picked objects" (`dm_builder.gd _build_picked_objects`): the place for more settings several objects share.

### Sight per wall section (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Beside the existing Light and Sound settings, add Sight: whether targeting and attacks pass through. Invisible walls let them through by default. Walking stays blocked as it is."
- Piece key `vb` (as `lb`, `sb`); types in `scene_view.gd SIGHT_PASS`. This is new for existing scenes: attacks now go through invisible walls that have no setting of their own.
- `blocks_line` asks the walls themselves (`wall_parts`), so a setting counts at once; `segments` are only for walking now. It is the only line-of-sight check there is: the bot knows no walls, its answers come from the clients (`los`, `route`).
- Whoever has to walk there must not be judged by `blocks_line` (`main.gd _spot_beside` uses `slide_move`).
- Also fixed: Light and Sound set on a plain wall did nothing until something else was changed.
- Check: `godot --headless --path client res://tests/sight_check.tscn`.

### World clock (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Runs on Foundry's own world time, so other modules see it. The GM can set it, pause it, choose its speed, or let it follow real time. Sky and overall light change smoothly between day and night, along curves the GM can edit. Off by default and switched on per scene."
- `rules-bot/clock.js`: the time is Foundry's `game.time`, always written with `advance` (never `set`), so what others add is kept: once a minute of the world, at most once a second, and at once when the GM changes it. How it runs and the curves = flag `foundry3d.clock` of the bot's Foundry user.
- A scene follows it with `sky.c: 1` (World > Time of day); missing = as before. `sky.h` = a fixed hour, never both. Rules (who is seen in the dark) still go by the scene's Lighting, not by the clock.
- Client: `view.clock` (`world_clock.gd`) carries the time on between messages and glides 1.5 s when it is set; `scene_sky.gd _process` makes the sky anew only when a difference shows (0.4 ms). Its usual curves look like the fixed hours.
- GM: `dm_clock.gd` in World (always in Play mode, in Scene mode when the scene follows it), curves in `day_curve.gd`.
- Triggers: `WHEN time 18:30` (every scene players are in, whether its sky follows or not; also when the GM moves the time forward past it, once however far; never backwards), `IF time 18:00 TO 6:00`.
- Nothing here stops it in fights or while Foundry is paused. Another module that also makes time go by itself adds to it: use one of them.
- Messages: `clock {t, hours, mins, secs, run, speed, sky, light}` to all on changes and to whoever joins; GM `clock-set {run, speed, sec | add, sky, light}` (null = the usual curve).
- Checks: `node tools/check_clock.js`, `tests/clock_check.tscn`.

### Skies, draw distance, landscape on the horizon (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "now that we have an infinite plane we need to build in paralax distance images. Trees, mountains, clouds, etc. These should be as simple as possible and obscured by the draw distance". Players only: the GM's view never fades.
- `client/scene_sky.gd` (`view.fx.sky`): the sky, the veil (one sphere around the camera that lays sky and landscape over what is far, by the depth picture) and the landscape (four strips on rings around the spawn point, so near ones shift more). At low graphics quality things only fade into the colour of the horizon.
- Skies are pictures (Library category "sky", CC0 panoramas from Poly Haven, or the host's own). Ambient light, sun and fade colour are read from the picture: no numbers per sky. With an hour, night and dusk pictures fade in and out around it: that is where a world clock can go in.
- Draw distance = Godot's own fog in depth mode (`scene_fog.gd _set_haze`), together with the scene's fog if it has some; `haze()` is what other shaders ask. A new shader that draws far things without Godot's fog has to use it. The camera's far plane follows (`far_plane`).
- Scene JSON `distance` {on, d, trees, hills, mountains, clouds, size}; props index 18 = always visible (its materials are drawn after the veil). No `distance` = an older scene: `sky_of` gives it the open sky if it says dark but has open land and no lighting of its own.
- New scenes and towns start with the open sky, dungeons and caves from the Generator with none, unless the GM chose another sky.
- Its shaders count in screen colours: give them colours as `source_color`, never linear numbers.
- `rules-bot/library.js`: sky and landscape pictures aren't shrunk for players, and file names may have spaces (they were refused).
- World window: each change of sky, hour and distance is one undo step (`dm._inspect_edit`).
- Checks: `node tools/check_sky.js` (every control, on the GM's and on a bare player's screen: `startGame(.., true)` = a game without the asset library) and `godot --headless --path client res://tests/sky_check.tscn`; both take pictures with `SHOTS=<folder>`.

### Lights don't add up, objects without shadows (owner asks, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "Light stacks, and it shouldn't. Just because you have two campfires within 10 feet of each other, doesn't mean the point between them is as bright as day."; "I need to be able to select individual objects to NOT cast shadows."
- The brightest light counts, on screen as in the rules (`light_at` always did). Godot draws each lamp on its own and can only add them, so each gives just its share: `client/lamp_share.gd` explains how. Red, green and blue are compared on their own.
- `light_specular` is the number of a lamp now; its bright radius is `LampShare.bright_of(lamp)`. A shader of our own that lamps shine on is made with `scene_fx.gd with_light()`.
- Each lamp near another has a small picture of how far it sees, made on another thread. A new thing that stops light has to be added in `lamp_share.gd _look_around`, or lamps behind it take light away on this side.
- The scene's base light and the sun still add to a lamp's light.
- Object key `ns` (props index 23) = casts no shadow, for lamps, torches and the sun. Selection > Casts shadows, for one or several.
- Check: `tests/lamp_check.tscn` (`xvfb-run`; `-- --time` = frame times).

### Skies for day, dusk and night (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "I need to be able to decide what the different skies are for the 3 times, night, dusk, and day." World > Sky (the day), Sky at dusk, Sky at night; the two show only with a fixed hour or the world clock.
- Per scene: scene JSON `sky.dusk`, `sky.night` = "file:..."; missing = the usual ones (`scene_sky.gd NAMED`, `at_time`). Whatever picture is used at night is evened out around the horizon (`_evened`).
- Check: `SHOTS=<folder> node tools/check_sky.js`.
