# How characters look and move

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Eleventh slice: character editor (roadmap step 8, built, awaiting the owner's test)

- **Owner's goal (2026-12-12):** in the end every part of a character is editable by the player (features, clothes, weapons, everything), because the module will later serve D&D and Pf2e too. The look format and part library are built to grow to that; this slice is the first, small version.
- **Parts:** `client/character_parts.gd`. All KayKit models share one 41-bone skeleton (same order), so parts mix freely. Every .glb in `models/characters` and `models/enemies` is read at first use (`ResourceLoader.list_directory`, works in exports): skinned slots head/body/arms/legs found by mesh name endings, attached slots hat/back/right/left by the bone they hang on. Part id = `<model>/<slot or mesh>`; a part shared by two models gets both ids (the second is an alias, listed once). A new model on the same skeleton dropped in those folders adds its parts with no code. Build = Knight.glb (rig + animations) with its meshes removed and the chosen ones added (skin + `skeleton = ".."`, or under a BoneAttachment3D). Missing head/body falls back to the Knight's, so nobody is invisible.
- **Look format:** `{"v":1, "parts":{slot:id}, "tint":{slot:"rrggbb"}, "size":0.75–1.3, "width":0.8–1.25}`. Unknown ids are skipped. Add slots/keys later without breaking old looks. Stored as JSON text in actor flag `foundry3d.look`.
- **Editor:** `client/look_editor.gd`, **V** opens/closes (Esc too). Presets (the 9 models), per slot a part list + colour picker + reset, Size, Build, Random, Save, Cancel. While open: HUD hidden, no walking, camera in front of a preview of the player's character (drag to turn), preview refreshed ≤ 8×/s. Hands are looks only; attacks still use the sheet's weapon.
- **Bot:** `cleanLook`; on join it reads the look, sends `look {userId, look}` to all and `looks {list}` to the newcomer (and to DMs). `look-set {look}` saves (once per 2 s per player) and broadcasts. Players without a look get a preset picked from their name, as before.
- Known: the Build slider scales the whole model, so held items and hats stretch with it.
- **Feature editor (added same day, owner asked for real face/body editing, chose to keep the chunky low-poly style):** editor has tabs Parts, Face, Body.
  - Body: `SHAPES` in character_parts.gd (head, chest, hips, arms, hands, legs, feet). `apply_shape` sets bone pose scales with inverse scale on the child bone (hips/spine, chest/head, upperarm/hand, upperleg/foot); KayKit animations have no scale tracks, so the scales survive playback (checked). `leg_lift` raises the model for longer legs.
  - Face: `client/face_builder.gd` builds a head in code (deformed sphere skull, eyes, brows, nose, mouth, ears, hair, beard, horns, tusks), hung on the head bone when head part = `custom/head`. 18 sliders, 5 colours, style lists (`STYLES`). Choosing the custom face removes Helmet hats.
  - Look format adds `"shape":{key:number}` (only non-1 values) and `"face":{...}` (`FaceBuilder.clean` clamps everything). Bot `cleanLook` keeps short keys with numbers ±5 or short strings.

### Nineteenth slice: auto-rigging imported models (owner ask, built 2026-12-13, awaiting the owner's test)

- **Goal (owner):** players bring their own humanoid models (owner sources .glb from Avaturn; HeroForge has no usable export) and they use the KayKit animations. Predictable poses (T/A) are an accepted requirement.
- `client/auto_rig.gd` (plain GDScript, runs in a Thread): load GLB/GLTF/VRM (GLTFDocument, from a buffer), FBX (FBXDocument), OBJ+MTL and STL (own parsers); skinned meshes are CPU-skinned into their rest pose. Prepare: up axis (auto = Z if clearly taller), scale to KayKit height (Knight body top, 2.31), base cut (`_guess_base`: bottom layers much deeper than knee level), vertex-clustering simplification over 40k triangles (UV seams kept), facing (feet stick out ahead of the shins), textures to 512 px.
- **Landmarks** from a 256-row front silhouette: crotch (centre column), leg x (runs at knee height), arms traced from the hand tips in until the run gets body-tall (`ROWS*0.17`, so sleeves don't stop it), arm line fitted through the thin part. The same code runs once on the KayKit Knight (`kaykit()`), and every KayKit joint is moved to the matching place: vertical piecewise map through ground/crotch/shoulder/top, legs scaled by leg spacing, arm chain rotated onto the model's arm line with elbow/wrist fractions blended from KayKit's chibi values to human ones by arm length. Bone orientations stay KayKit's (only the arm chain turns), so the animations' rotations fit.
- **Weights:** nearest bone segment divided by that bone's thickness, side-restricted, blended with neighbouring bones (`BLEND`); arms own everything past the armpit plane near the arm line (wider at the shoulder for sleeves, wide at the hand for fingers), with a blend band at the armpit; big heads never go to the arms.
- **Output:** a GLB (skeleton with KayKit bone names + one skinned mesh). glTF renames `upperarm.l` to `upperarm_l` and turns unweighted bones into nodes; `load_rigged` maps both back. A hand-rigged GLB with KayKit bone names also loads. `dress_rig` puts it on a Knight rig instance: rests from the file, mesh + named-bind skin, and a copy of the animation library without position keys except root and hips (hips scaled to the new hip height), cached per ratio.
- `client/custom_models.gd`: id = first 16 hex of the GLB's SHA-256; cache `user://models/<id>.glb`; download from `<foundry>/foundry3d-models/<id>.glb` (checked against the id); `model-chunk` upload (30 KB pieces, paced) before `look-set`; avatars in group `avatars` rebuild when a model arrives (`refresh_model`).
- Look format adds `"model": "<id>"` (character_parts `clean`, bot `cleanLook`); with it, head/body/arms/legs parts are skipped, hat/back/hand items stay, tint.body tints the model. Character editor: Import 3D model..., Redo with Up/Turn/Base choices, Use parts; files can be dropped on the window.
- Bot: `model-chunk` → hash check → `foundry.js saveModel` (FilePicker upload to `foundry3d-models/`, shared by all worlds; glb is an allowed Foundry upload type) → `model-saved {id}`. (No size limit any more, see "3D models as whole scenes".)
- Tested in the cloud: KayKit Knight re-rigged (near identical to the original), Z-up STL with a base, a 1.1M-triangle STL (6 s), OBJ, VRM 1.0 sample (realistic proportions), all in the exported Linux build too. Not tested: real Avaturn and FBX files, Windows, the live upload through Foundry.
- Gotcha: keeping the built scene alive after export crashed exported (release) builds on the next import; `rig_file` frees it.

Not built yet: first-person DM view and side window, more clothes and weapons beyond the KayKit sets.

### Character height (owner ask, built 2026-12-17, awaiting the owner's test)

- Every character has a height 1-100 (50 = normal, 1 = half, 100 = double; scale = 2^((h-50)/50), `Avatar.height_scale`), stored system-agnostically in actor flag `foundry3d.height` (default 50). Players: look key `height` (character editor slider; bot `setLook` writes the flag, `getLook` reads it). Enemies: `positions` entries carry `h`; DM enemy panel "Set height" sends `enemy-height {id, h}` (unlinked tokens, so per placed enemy). Multiplies the look's own Size.

### Modular characters (owner ask, built 2026-12-19, awaiting the owner's test)

- `client/modular_chars.gd` reads the asset libraries' `characters/*/` and `animations/*/` folders at run time (only each glTF's JSON header; cached in `user://modular_headers.json`). Files are grouped by skin bone names; humanoid groups only (`AutoRig.role_of`). No file names in code: any pack laid out the same way adds options, missing packs just mean fewer.
- **Bases:** a file with a mesh named "...Eyes" (Universal Base Characters Superhero Male/Female; Fantasy Races Elf/Orc from assets-external, local only) gives the skeleton rests; animations come from the group's file with most animations (Universal Animation Library), with position keys dropped except root and scaled hips. Groups without such a file (Ultimate Modular Men/Women) get one base per pack using the pack's own animations; their parts mix only within the pack.
- **Parts:** every other skinned mesh; slot from name words (head, body, arms, legs, feet, headwear, hair, beard, brows); a slot word followed by more words or no slot word = an extra (bracers, belts, pauldrons, backpack). Male/Female in names (men/women in pack names) keeps clothes on the matching body. Files with several parts = outfits ("Start from").
- Outfits are made on a slimmer body than Superhero: `_fitted` pushes base-body points that have clothing above them in by 2 cm (per base mesh + clothing set, ~130 ms, cached).
- Game animation names map to the packs' (`ANIMS`: Idle -> Idle_Loop, Walking_A -> Jog_Fwd_Loop, attacks -> Sword_Attack / Pistol_Shoot ...). Bodies are real size (1.8 m = 1.2 squares).
- **Look format:** `"base": "<pack>/<file>"` (or `"<pack>/all"`), parts use `Modular.SLOTS`, `"extras": [ids]` (max 12), tints per slot plus `skin`/`extras`. No base = classic KayKit as before; a base this computer lacks shows a classic preset. Bot `cleanLook` keeps both forms. Default look for players without one = a modular base + outfit picked from their name (classic if no library).
- **Hands:** KayKit hand items go on the role-mapped hand bone (`hand_r`, `Wrist.R`, ...) at the KayKit hand slot's offset, turned by the forearm direction (`_hold`). Classic and auto-rigged characters keep `handslot.*` (checked: at the hands in rest and Idle; the shoulder report was not reproduced).
- **Auto-rig:** `role_of` maps Unreal, Mixamo, Blender `.L/.R`, VRM and KayKit bone names to KayKit roles; an imported model with its own skeleton gets its joints placed from it (`_use_named_joints`), the silhouette guess stays the fallback. `apply_shape`/`leg_lift` use roles, so body sliders work on every rig.
- Known: first build of a base loads its files (~2 s once per session); the Face tab is only for classic characters.
- **NPC looks (owner ask, 2026-12-19):** creatures keep the model they were placed with by default. Selection > Change look... opens the same character editor on the selected creature (changes show on it live; Esc/Cancel puts it back), Save sends `enemy-look {id, look}`; "Back to model" sends look null. The bot keeps it as JSON in token flag `foundry3d.look` (per placed token); `positions` enemies carry `lk` (a short key of it); clients send `enemy-looks-get {ids}` for keys they lack and get `enemy-looks {list:[{id, lk, look}]}`. Duplicate copies the look (`enemy-place` entries may carry `look`).

### Flat pictures as characters (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** flat images in place of 3D models, no 8-direction sprites. One picture = the actor's avatar in Foundry (not the token art), always facing the viewer.
- `client/flat_figure.gd` stands in for the model in `avatar.gd`; `character_parts.gd build` makes it. 1.2 squares tall before size and height. From above it leans back to the view; dead = tipped over; attack = a lunge, hit = a red flash. A picture that can't be used = the 3D look.
- Look key `flat: 1`; the other keys stay for switching back. The bot sends the avatar's address as `art` beside a look; it is never saved, so a new avatar in Foundry shows by itself (`refreshSheets`; for creatures the key `lk` changes). GIF, AVIF and moving WebP are copied as PNG into `foundry3d-art/` (`foundry.js artPaths`), as Godot can't read them.
- Chosen at the top of the character editor and when placing creatures (see "Any look for any creature"). Change look... works on several picked creatures at once (`main.gd npc_edit`).
- Held items aren't drawn on a picture; carried light works.

### Character editor camera (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/look_camera.gd`: circles whoever is being dressed, for players, Play as and the GM's Change look. Drag = turn and tilt, right drag or Shift = move, wheel = zoom. It is a Control over the free part of the screen, so windows and sliders never move it; the picture is shifted into that part with an off-centre projection.
- Walls, ceilings, doors, terrain and big objects bring it closer (rays against the drawn meshes), the ground stops the tilt. Closer than the whole body needs, it keeps its distance and hides what is between, told to the renderer only (`_hide`; shadows stay). The player's own preview turns to where there is room; creatures stay as they stand.

### Players choose animations (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "There should also be an animation selection, so players can manually choose an animation for their character to do." Q opens the list (`main.gd _open_acts`), and every entry can go on a hotkey (action kind `animate`). The list is `whole_moves.gd` MOVES, so new ones come by themselves.
- Only for show: also off-turn, never an attack. Those that go on (sit, dance ...) end when the character walks away, or the same one is chosen again.
- Message: client `my-act {act}` ("" = stop), for whoever they play; the rest is the GM's `animate`.
- Check: `node tools/check_animate.js`.

### Any look for any creature, moves without a skeleton (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** creatures must be able to be given object images rather than the strict creature models; universal animations that need no skeleton, so they also work on flat images. The flat picture's place in the old Body list was "god-awful placement": the kind of look is now the first choice, above the tabs, and only what belongs to it shows.
- `client/look_kind.gd` = 3D model / Flat picture / Object, one control for the character editor, the Creature tool and New creature. A new kind of look is an entry there. "Body" is only the name of a part now; the tab is Size & shape.
- Look key `obj`: `asset:...`, a built-in object's kind, or `model:<id>` (a 3D file used as it is). With `turn`, `tip`, `lift`, `walk` (GAITS), `whole` (never its own animations). `client/object_figure.gd` builds it; how a kind was made to fit is kept in `user://creature_fits.json` and used for the next one (`look_for`). It has a box (`avatar.gd body_box`) instead of a body: clicks, outlines and portraits use that.
- `client/whole_moves.gd`: a move is an entry in MOVES (curves over time) and its name in ACTS in `triggers.js`. `avatar.gd play_action(id)` plays the model's own animation if it has one (`clips`, `words`), else moves the whole body (`pivot`). `keep_action` = until told otherwise.
- Messages: GM `animate {scene, who:[{userId} or {id}], act, keep}` ("" = stop); bot `act {.., s}` to all, kept ones as `ac` in `positions`. Scripts `ACT` (`parseAct`), also in macros for one's own character.
- Imported models may be of any size.
- Never name a new message to the bot like an existing one: its switch quietly takes the first (Animate was `act` too, and every use ended in "That character isn't in this scene").
- Checks: `godot --headless --path client res://tests/moves_check.tscn`, and `node tools/check_animate.js` (every way to start a move, on the GM's and players' screens).

### Own pictures for flat characters (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** players need a way to upload and select their 2D images without the GM having to log in to Foundry. Nothing for the GM to approve; the avatar in Foundry is left alone.
- Look key `pic` = a path in Foundry's data folder; missing = the avatar. `character_parts.gd clean` turns it into `art`, which is all that `flat_figure.gd` reads. `foundry3d-library/...` = a picture of the Library, taken from this computer if it is there.
- `client/pictures.gd` (`Pictures.instance`) sends and lists, `picture_picker.gd` is the window, both reached through `look_kind.gd`, so the character editor, the Creature tool and New creature have the same. Pictures are trimmed, shrunk to 1024 and sent as PNG with the uploader of textures (`asset_upload.gd`, kind "picture").
- They lie in `foundry3d-pictures/<Foundry user id>/`; the folder is the list, no other record. Foundry can't delete files, so there is no Remove.
- Messages: `asset-chunk` with kind "picture" from anybody; `pictures-list {source: uploads|actors|folder, dir}` -> `pictures {source, dir, list:[{p, n, d}], first, last}`. Players only ever get their own uploads.
- The character editor is on a layer above the GM's bars and opens clear of them: the tool strip used to take the clicks on Save.

### Large character pictures ask the GM (owner decision, built 2026-12-28, awaiting the owner's test)

- **Owner's decision:** a size limit asks the GM for permission; it never simply refuses.
- Settings > Gameplay: "Character pictures up to (MB)", 10 unless changed (gameplay key `pictureLimit`). It counts for flat pictures of characters and creatures that come from Foundry's data folder or another site. "Ask again about refused pictures" forgets every no.
- Each game stops the download at the limit, keeps the 3D stand-in and sends `picture-big {path, bytes}` (0 = the server didn't say). The GM gets one question per picture, however many games report it: "Show it" / "Don't show it". No GM there: it waits for the next one.
- The answers stay in the bot user's Foundry flag `bigPictures` (path -> yes/no). `pictures-rule {limit, allowed, retry, refusedCount}` tells the games; allowed pictures download without a limit. After a no, the player whose picture it is reads "The GM didn't allow this picture."
- A size told by a game never decides anything by itself. The bot only asks about pictures it has sent to somebody (`rememberPictures` in bot.js).
- `rules-bot/big_pictures.js`, `pictures_rule` and `_picture_path` in `client/asset_cache.gd`. In the cache, downloads go by key ("files/<path>", "web/<address>"), the GM's answers by plain path. Check: `tools/check_big_pictures.js`.

### Several looks per kind of creature, drawn at random (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** any enemy a variety of art assets, one drawn at random; a toggle of 2D or 3D so they are consistent, and an override for a mix.
- The list is on the kind's base actor, flag `foundry3d.looks` {draw: 3d|2d|both, list: [{id, w, model, look, name?}]} (`rules-bot/looks.js`). Its first look sets `draw` to its own kind. Nothing that fits = the usual look.
- The bot draws, in `placeEnemies`, for entries with `draw`: placing, Place at random, SPAWN, duplicates of ones that drew. A new way to make creatures has to set `draw`. The result is kept on the token like any look, with the flag `drawn` (`dr` in positions), which Change look... clears.
- Client: `looks_window.gd`, opened from the Creature tool (`dm_content.gd`: with a list, "Random look" is on and hides the choice of one look) and from Selection.
- Messages (GM): `looks-get {who}`, `looks-change {who, change: {op: add|often|remove|draw, ..}}` -> `looks {who, name, draw, list, first, last}`, who = {type}, {ref} or {id}; `enemy-draw {ids}`.
- The built-in kinds' actors are made by `foundry.js kindActors`, at the first placing or the first look.
- Check: `node tools/check_looks.js` (own pictures too).

### Default look of a kind, changing several at once (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Save as default for this kind" beside Save: new creatures of the kind get the same picture or model, size, height and shape; with several looks it updates the one this creature has; placed ones only if a box is ticked. With several creatures picked only the values that were changed are applied, so each keeps its own picture.
- The default is an entry of the kind's list of looks; a kind without a list gets one with that entry. Token flag `from` = the entry a creature drew or was saved as; it stays after Change look..., so Save as default finds the right one (`looks.js asDefault`).
- `look_editor.gd touched` = what was changed since it opened; `over(own)` puts only that on another creature's look. A new control there has to add itself to `touched`, or it does nothing for the others picked.
- A creature without a look of its own starts as the model it stands there as (`avatar.gd look_of_model`), no longer as a random outfit.
- **One height for creatures:** the actor flag `foundry3d.height` (Selection > Height). A look's height goes there whenever it reaches a token (`bot.js bodyLook`), and its own is 50 from then on; the entries of a list and the editor have the whole height (`main.gd _npc_look`). Bodies of players' characters keep it in the look, as their actor is the player's.
- Looks of its kind: size, height and "Edit..." per look (`main.gd _edit_entry_look`: a figure of its own on a free spot).
- Messages (GM): `looks-default {save, id, look, placed, last}`, one per creature; `looks-change` op `look {id, look}`; `enemy-place` entries may carry `h`; `looks` has `art`.
- Check: `node tools/check_looks.js`, `node tools/check_creature_looks.js`.

### Breathing and walking can be switched off (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The dynamic "breathing" animation is terrific for the unanimated models, but there's no way to disable it. Now I have carts that walk and breathe too."
- Selection > Breathes and walks, only for those that move by `whole_moves.gd`; Set for its kind = all of the same actor, new ones too. `rules-bot/core.js lively` decides: token flag `foundry3d.lively`, else the kind's actor flag, else on, but off for vehicles that are pulled or look like an object. Only what differs from the kind is kept on the token.
- Off = no breathing, no steps or hops, whatever "Gets along" says; attacks, falling over and Animate still show. Positions carry `nb: 1`. Messages (GM): `lively-set {ids, on, kind?}`; `enemy-place` entries may carry `lively`.
- Check: `node tools/check_vehicles.js`.

### Walk and run (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The current speed is good for running, but it should be half as fast for walking. Standard, shift to run." Walking 2 squares a second, with Shift (action `run`, changeable) 4 (`main.gd` MOVE_SPEED, WALK).
- While somebody runs, Shift means only that: `_unhandled_input` takes it off every key and click (`InputActions.without`), so 1 is still 1. Standing or walking, Shift + key is what it always was. Only Shift + Backspace (Reset turn) works in both. A new key with Shift needs nothing for this.
- Below 3 squares a second models walk instead of jog (`avatar.gd STROLL_SPEED`).
- Not changed: distances in fights, animals and vehicles that are driven (their own speed), drifting within the group on travel scenes, and creatures.
- Check: `node tools/check_walk.js`.

### Editing the avatar while travelling (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "When a player enters the avatar editing menu while actively travelling, their character stops. They should continue to follow the group and they can edit while walking."
- While the party walks along a road (`main.gd _travels`), no window stops one's own character: only its own keys rest. A new window that ends `_process` early has to let the walk through, as `dressing` does.
- The figure in the editor walks too, facing as the others see it.
- Check: `node tools/check_travel.js` opens every player window on the way; add new ones there.

### Players may choose every model the GM has (owner ask, built 2026-12-29, awaiting the owner's test)

- **Owner's words:** "players should always be able to choose the models the GM has available".
- A model the GM saves is shared from then on. `rules-bot/shared_models.js` keeps the list ({name, whole, hidden} by model id, flag `foundry3d.sharedModels` of the bot's user) and sends `shared-models {list}` on joining and after every change. Hidden ones go to the GM only.
- Rigged models are in the character editor's figure list (`look_editor.gd refill_figures`), whole ones in the object list under "Shared models" (`object_picker.gd`). `model-save` carries `name` and `whole`.
- The GM's tick "Players can choose this model" sends `shared-model-set {id, hidden}`. Taking it off changes nobody's look.
- Models saved before this are shared once the GM saves a look with them again.
