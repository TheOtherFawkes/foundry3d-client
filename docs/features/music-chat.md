# Music, chat, dice log, handouts, pings

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Pings and measuring (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "Anyone can ping a spot that everybody in the scene sees. A measuring tool for GM and players shows true straight-line distance in metres, never squares."
- `client/pointer.gd` (`main.pointer`, also `dm.pointer`): both, for the GM and players, drawn on a layer over the world and under every window.
- **Ping:** the GM holds the left button still (Play mode, Select or Measure), players middle click, B for both and in Scene mode. The name (the character's, or "GM") in the user's colour from Foundry, 5 s, through walls, with an arrow at the edge while it is out of view. Message `ping {scene, x, y, z}` -> `ping {scene, x, y, z, name, color}` to all; screens showing another scene leave it out.
- **Measure:** a tool in both modes of the GM (`measure`), U for everybody. Click and click, or drag; only on one's own screen. Distances are 3D, `Models.SQUARE` metres a square; a character counts from where it stands, as for attacks. A player reads the distance from themselves before the first click.
- A new state in which a held left button means something else in Play mode has to be in `_may_hold`.
- Weapon ranges are decided in squares by the rules module; people read them in metres (`reach.gd metres`, `data.metresPerSquare` for the module). Only what the GM types into fields is in squares.
- Check: `SHOTS=<folder> node tools/check_pointer.js` (needs a screen).

### Music and ambience (owner ask, built 2026-12-22, awaiting the owner's test)

- (What plays is no longer kept in Foundry: see "The game plays the music itself".) `rules-bot/music.js`: `install()` runs in the bot's Foundry tab, watches the playlists and reports changes; `Music.run(what, arg)` = play, stop, stopAll, set, add, mix. Layer = Foundry's audio channel (music, or anything else = ambience). Files the GM adds go in the playlists "3D Music" / "3D Ambience" (flag `foundry3d.layer`).
- The bot's tab makes no sound, so it also does the end of a sound that doesn't loop (Foundry's `_onSoundEnd`, 1.5 s late so an open GM browser comes first).
- Messages: `mix {list:[{id, path, name, layer, v, loop, k, at}]}` to all on every change and to each client on join (k changes when a sound begins anew, at = seconds since then); GM `music-list`, `music-do {what, ...}`, `music-scene`; bot `music-list`, `music-changed {list, gone}`, `music-added {entry}`.
- Client: `mix_player.gd` (one AudioStreamPlayer per sound, see Fades), `sound_mixer.gd` (the Music window, see below), `sounds.gd open_stream` (cached through asset_cache; web addresses from playlists too, without our login). Buses Music, Ambient, Effects.
- Scene JSON `mix` [{id, s, n, l, v, loop}]: missing = what plays goes on, [] = silence. Starts on every Show to players.
- Uploads of pictures and sounds: no size limit of ours.
- **Fades (built 2026-12-23, awaiting the owner's test):** time = the sound's `fade` in Foundry, else its playlist's, else the GM's usual one (2 s; user flag `foundry3d.fade` on the bot's user). The usual one doesn't fade in ambience that plays once, nor any sound's own ending. `mix` entries carry `in`, `out`, `end` and `g` (seconds this change takes), the message `out {id: s}` for sounds it stops. Music that is still being downloaded: the old track plays on until it is there. `f3dMusic` calls run one after another.
- **Scripts:** `music.js parseMusic` reads `MUSIC`, `AMBIENCE` and `MIX` lines for triggers.js and macros.js; `bot.js scriptMusic` runs them. The trigger editor lists the sounds (`dm_mode.gd _on_template`). A name Foundry doesn't have is reported by Check script and Save; the trigger still runs its other lines.
- **Combat music (owner ask, built 2026-12-23, awaiting the owner's test):** a list {on, mode: shuffle|loop|once|one, list: [{id, s, n, v}]}: the world's = flag `foundry3d.combat` of the playlist "3D Combat"; a scene's own = scene JSON `combat` (without `on`), used instead. `bot.js combatMusic` (called by `broadcastTurn`) says for which scene's fight; `music.js steer` / `next` play it, from copies of the tracks in "3D Combat" (`c` in entries; left out of the pick lists), because Foundry's own modes would go on with the wrong playlist and never play "once". The next track starts one fade before the end of the one playing.
  - The music from before is kept with its place (`pausedTime`) and its ids in the flag `foundry3d.fight`, so it also comes back when the bot was stopped in a fight.
  - `judge`: any other music that starts, or the track being stopped, by whoever = their choice until the fight ends (`st.gone`). Showing a scene in a fight (`shown`) doesn't count: its mix's music comes after the fight.
  - `mix` has `soon`, the files of the next tracks, which clients fetch ahead. GM: `music-do {what: "combat", on, mode, list}`; `music-list` / `music-changed` carry `combat`.
- Checked for reuse: Soundscape (MIT, a Foundry module, unmaintained), Audio Console (GPL-3.0), Godot Sound Manager (MIT; ambience can't start at a position, so late joiners would be out of step). None fits.

### Music window: playlists (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** "There's a LOT of buttons, but no clear way to create an isolated playlist, set its order, play the current playlist"; more than one track of music and ambience at once; Stop all must stop everything on the players' side; volumes must reach them; batch upload.
- One window for both modes; how it looks now: see "Simple Music window". A playlist's layer = the channel of all its tracks. Ways = Foundry's own modes: `hand` -1, `order` 0, `shuffle` 1, `all` 2.
- Playing from the window only adds. Only a script's `MUSIC`, a scene's mix and combat music take the place of other music. `music.js begin` = what changes for a playlist to play.
- **Stop all** = the bot's `hushed`, message `hush {on, cut}`: clients silence placed sounds, rain and trigger sounds (`scene_fx.gd hushed`, `sounds.gd hushed`, `stop_all`), and until it ends no trigger, macro or fight starts anything (`scriptMusic`, `combatMusic`). Ends with the GM's button, a shown scene or its mix. A new kind of sound in the game has to obey it.
- **Volumes** go out every 0.1 s while a slider is dragged (`music-level`, see below); for placed sounds `sound-level {scene, i, s, v}`, as the scene itself is only saved on release. Placed sounds play on when the scene's sounds are made anew.
- **Uploads** (`asset_upload.gd`, a queue): `asset-saved` / `asset-failed` carry `uploadId`; one bad file never stops the rest. `target` says where a file goes (`on_file`). Another sound of the same name gets a number, the identical one isn't stored twice (`foundry.js saveAsset`).
- GM messages: `music-do {what: list-play {id, with}, list-stop, list-new, list-set, list-delete, list-order, list-copy, remove, hush}`; bot `music-made {id, ask}`; `music-list` / `music-changed` carry `lists`, `music-list` also `files`. Scene `mix` entries may be `{p, n, l}` = a whole playlist.
- Reset triggers brings combat music back if a script had replaced it (`st.gone` = "script"), not if somebody else had.
- Godot's Tree doesn't always name the row under the mouse at a drop: work it out from `get_item_area_rect` (`_drop_on_tracks`).
- A game that stands still while joining hears `mix` and `clock` late: it then asks again (`time-get`), and of two starts the earlier one counts (`mix_player.gd`).
- Check: `node tools/check_music.js` (`SHOTS=<folder>` in a window: with real dragging). `tools/stand_in.js` = the stand-in for Foundry, the whole bot and the real game, shared with `check_creation.js`.

### Simple Music window, volumes for everyone (owner ask, built 2026-12-24, awaiting the owner's test)

- The everyday view shows only what is needed 90 % of the time: playlists left, the picked one's tracks right, on top the volumes for everyone, Stop all and, in Scene mode, one playlist each for music and ambience (scene `mix`). The rest is under a "More". The window is wide and opens floating (`ui_panels.gd` WIDE).
- `client/sound_picker.gd` ("Add sounds..."): every sound file in Foundry's data folder, in a playlist or not (GM `sound-files` -> bot `sound-files {list, first, last}` bit by bit; `music-do {what: "list-add"}`).
- **Volumes:** a track's own x its playlist's (playlist flag `foundry3d.level`) x the GM's for everyone (flag `foundry3d.levels` on the bot's user, message `levels {music, ambience, effects}`) x each player's own settings. GM `music-level {track | list | all, v}` goes straight to the players, outside the queue; Foundry gets it once the slider rests (`music.js level`, `keep`).
- **Volumes the owner asked for (built 2026-12-25, awaiting the owner's test):** what is heard = global x scene x playlist x track x the player's own settings. All of them stand in sight in the Music window, in both modes. Scene: JSON `vol` (missing = 1), message `scene-level {scene, kind, v}`, heard at once and saved with the scene. A track's slider is drawn in the list's last column (`sound_mixer.gd _draw_track_level`, `_slide_tracks`): real sliders for hundreds of tracks would be slow.
- **Rain and wind of the weather** play beside all playlists, so turning a rain playlist down leaves them as loud as before (the owner took that for a fault). Their volume (weather key `v`) is therefore set in the Music window under AMBIENCE and no longer in World (above 100 % can be typed, as everywhere it could before); `scene-level` kind `weather` = the scene's own, `weather-now` = what the GM or a script made of it. A new kind of sound without a playlist needs its volume there too.
- **Foundry's audio lock:** nobody ever clicks in the bot's page, so Foundry's `_createSound` threw "You may not call ... until after game audio is unlocked" in the middle of updates. `install()` replaces `sync`, `_createSound` and `load` of PlaylistSound there: that page makes no sound anyway.
- **At volume 0 nothing plays** (`sounds.gd silent(bus)`): music and ambience come in where the others are when the volume is up again (`mix_player.gd _quiet`), placed sounds and rain begin again, a trigger's sound is left out. New kinds of sound have to ask it too.
- A player whose own volume is at 0 is told once (`main.gd _tell_muted`); the GM sees it in the window with "Turn it on".
- In the check, songs end when they really do: compare what is heard with what plays now, not with the song from before.

### The game plays the music itself (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The audio should be a client playlist, not a direct stream from Foundry. It'll be smoother and more reliable that way."; "Why would I ever want to control from Foundry? That has NEVER been the case for anything." This replaces "Foundry's own playlists are the only state" and the end of sounds of the sections above.
- Foundry keeps the files, the playlists and their settings. **What plays is never written there**: it is the Map `on` in `music.js install()` (id -> {t0, w, v, loop}), kept in `rules-bot/music.json` per world. `still()` switches off whatever somebody starts in Foundry. Never set `playing` on a PlaylistSound.
- A scene's mix, combat music and scripts have their own volume and loop in `on` while they play (`v`, `loop`); the track's own in Foundry stay as they are.
- `mix` entries carry `v` (track), `lv` (playlist) and `next` (up to 5 tracks to come). Clients read the next track 15 s ahead and go on to it by themselves, exactly at the end; the bot does the same at that moment. So music goes on without the bot.
- The same file goes on when the scene changes, whatever playlist it is in there: `does.mix` in music.js keeps the place, `mix_player.gd _settle` keeps the player.
- **Volumes:** track x playlist x scene x everyone's (Master, and one per kind) x this computer's own, all worked out in `client/volumes.gd`. A new volume goes there. `levels` has `master` too.
- Checks: `node tools/check_playlist.js` (a muted GM and a player at full volume), `check_music.js`, `check_reconnect.js`. The first two use `tools/stand_in_music.js` = Foundry's playlists.

### Dice log (owner ask, built 2026-12-23, awaiting the owner's test)

- **Owner's words:** the dice were never displayed; a proper log of tests given and their results for everyone, and the GM can disable public display of any roll.
- The log is Foundry's chat. `foundry.js installRolls` (hooks in the bot's tab) sends every message with dice to `bot.js onRoll`; `foundry3dRolls.job` runs whatever rolls, one at a time, puts the dice on cards that lack them, and whispers hidden ones to the GMs. **Everything in bot.js that rolls goes through `withDice(F.x, arg, {hidden, name})`**, never plain `foundry()`: otherwise it can't be hidden.
- Messages: `roll-log {list, fresh, start}` (public to all; hidden only to the GMs or whoever Foundry's whisper names, with `recipients`), `roll-gone {id}`, `rolls-hidden {on}` and `system.hideRolls`; GM `rolls-hide {on}` (default, kept as a flag on the bot's Foundry user), `flow-hide {id, on}`, `roll-hide {id, on}`. The old `rolls` and `macro-result` are gone. Joining sends the last 300.
- Hidden = no dice, total, target number or outcome for players (`whatIsSeen`, `sendWaiting`); hit, damage and HP still show. The one who rolls reads "Only the GM sees this roll."
- Client: `client/roll_log.gd` (see `docs/map.md`); new rolls stand top centre for a moment; on the player's screen without a box, so the HUD keeps its look (owner, 2026-12-23). Words for the log come from the rules module (`systems/README.md`, "The dice log").
- Morale rolls used to be whispered; now they follow the switch like all others.

### Chat and dice (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "A dice window for everyone: buttons d4 to d100 or a typed formula, with secret rolls to the GM. Text chat, whispers, and roll tables. All through Foundry's own rolls, chat messages and roll tables."
- `client/chat.gd` is in the player's window (T, `roll_log.gd`) and in the GM's window `dm.chat` (both modes). What people write comes through the dice log's own hooks (`foundry.js installRolls`, entries with `chat: 1`), so what is written in Foundry's browser shows too.
- `rules-bot/chat.js`: commands (Foundry's), and what runs in Foundry's page. Messages are made in the player's name: `withDice(.., {as: {author, speaker, whisper, blind}})`.
- Whispers only go to those Foundry names; a GM who isn't named doesn't get them. Texts people wrote aren't searched for hidden creature names, only the speaker's name is.
- Messages: `chat-say {text, whom}`, `dice-roll {formula, show: all|gm|blind}`, `table-list` -> `table-list {list, first, last}`, `table-roll {id, show}`; bot `chat-people {list}`.
- A text field anywhere stops all hotkeys (`InputActions.is_typing`), F1, F2, F4 and Ctrl+N/O/S too (owner, 2026-12-24). `node tools/check_keys.js` presses every key in every field and looks for keys used twice.
- Check: `node tools/check_chat.js` (`SHOTS=<folder>` under `xvfb-run`). Not tested on a real Foundry: messages in another user's name, real tables' cards.

### Handouts (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "The GM shows a picture or text to all or chosen players, and players can reopen what they were shown. Uses Foundry's own journals and their permissions."
- No list of our own: showing gives Observer on the entry or page, taking back removes it, and a player's list (N) is what Foundry lets them read. Permissions changed in Foundry count at once.
- `rules-bot/journal.js` runs in Foundry's page. It turns Foundry's HTML into blocks (heading, BBCode, picture); secret blocks never leave the bot for players. A new kind of page or tag goes there.
- Edit works only for plain ones (one picture, words without formatting: `f3dPlainPage`), so nothing written in Foundry loses its formatting. Pictures from the GM's computer lie in `foundry3d-handouts/`.
- The module's own journal entries (flag `logicFor`) never show.
- Messages: `handouts-get` -> `handouts {list, first, last}` (again at every change), `handout-get {id}` -> `handout {id, name, list, first, last}`; GM `handout-show {id, who: "all" or [user ids], on}`, `handout-edit`, `handout-save`, `handout-delete`; bot `handout-shown {id, name}` to players, `handout-done`, `handout-saved` to the GM. id = "<entry>" or "<entry>.<page>".
- Check: `node tools/check_handouts.js`. Not tested on a real Foundry. PDF and video pages only say that they need Foundry; journals in compendiums aren't listed (import them first).
