# UI map

Where each part of the game's UI is built. The rules for the GM menus are in
`docs/ui-rules.md`. The target for every element (conventions, layout, keys,
build jobs J1-J16) is in `docs/standards-audit.md`; start every new feature
there. "Target" notes below say where a job moves a part.

## Shared

- `client/ui_panels.gd`: the panel manager. Docks (left, right, optional top
  and bottom), floating panels, the saved layout (`user://ui/layout.json`; old
  files are carried over), and the GM's four side windows, which only the GM
  fills (the arrow in the title, the x, the strip's Windows list); a fifth floats.
- `client/input_actions.gd` (J1, J2): the one registry of named, rebindable
  actions and the typing guard. Shortcuts match the key's label in the
  user's layout; movement, hotbar and E match by place and show the user's
  labels. Keys saved in `user://keys.cfg`. Drives the Keys panels, the F1
  Help overlay, tooltips and window titles (`fmt`, `bind_text`) and
  Settings > Controls.
- `client/debug_log.gd`: the built-in debug log. Every run writes
  the full log `logs/<date>_<time>.log` in the game's own folder (from source, or
  where that can't be written: `user://game-logs/`), and `user://debug/<date>_<time>/`
  (events.jsonl, errors-summary.txt, perf.csv); the last 10 sessions are kept, 50 MB
  each at most. Engine errors come in with their backtraces (Logger); scripts add
  events with DebugLog.event(), critical ones with critical(). `clean()` takes
  addresses, names and passwords out before anything is written.
- `client/log_sender.gd`: sends logs to the GM if the player ticked it (start screen,
  Settings > Logs). The bot's side is `rules-bot/player_logs.js`.
  `node tools/check_player_logs.js` (`BUILT=<folder>` = a finished build).
- `client/settings.gd` (J2): the Settings screen (Graphics, Audio, Controls
  with rebinding, Interface; saved in `user://settings.cfg`), opened from
  the launch screen, the GM top bar and the Game menu; its tab Gameplay (GM, in a
  world) is kept in Foundry by `rules-bot/new_characters.js`; and the Game menu
  (Esc) for the player and the GM in Play as, with every player window and its key
  (WINDOWS; check: `tools/check_game_menu.js`). `client/sounds.gd` makes the
  Music, Ambience ("Ambient") and Effects audio buses its volumes set, and loads sound files.
- `client/terrain_sheet.gd`: draws the ground of the ground storey in chunks: the terrain,
  what is laid on it and the world's own ground out to the horizon. `client/terrain.gd`
  holds the heights, `scene_view.gd` "Terrain" ties both to the scene.
- `client/ground.gd`: lays and erases ground, the one way for every tool;
  `client/regions.gd`: adding, cutting and covering areas on the map.
- `client/soft_edges.gd`: draws soft edges between textures (ground, room floors, walls);
  `client/soft_joins.gd`: the same where floors, walls, ceilings and objects meet;
  `client/soft_moves.gd`: takes soft edges along when rooms and walls are moved;
  `client/dm_smooth.gd`: the Smooth edges tool and the "Soft edges" setting of Floor and
  Surfaces; `client/paint_mask.gd`: the Mask those three share.
- `client/mix_player.gd`: plays the music and ambience everybody hears, with its fades, and goes on to a playlist's next track by itself. What plays is decided and kept by `rules-bot/music.js` (`rules-bot/music.json`), never by Foundry. `client/volumes.gd`: how all the volumes come together. Checks: `tools/check_playlist.js`, `tools/check_music.js` (the Music window).

## Player

- `client/hud.gd`: the player's screen (also the GM's in Play as): its pieces, where
  they are, what the rules module says is in them. `client/hotbar.gd` = the hotkey
  slots, `client/hud_editor.gd` = Edit HUD, `client/hud_skin.gd` + `client/skins/<name>/`
  = the look (Mörk Borg's pictures come from `tools/make_skin_morkborg.py`).
- `client/main.gd`: the launch screens (server, role, user; for the GM: bot, GM or both), mouse-look and the
  player's keys; fills the HUD.
  Also the black loading screen (progress, automatic retries, Retry / Continue):
  creatures and items are placed only once the scene is complete.
  On it, `client/grave_runner.gd`: the little running game while you wait.
  `client/scene_warm.gd` reads the scene and its characters in the background, so that it runs smoothly.
  Creates the DM layer for a GM. Play as: the GM plays a token in first person
  with the player screen (Return to GM button, F4). Target: one Connect /
  Sign in flow where the role comes from the Foundry account (D5, J12); mouse
  captured on entering the world, Esc opens the Game menu (D4, J14).
- `client/pointer.gd`: pings and the Measure tool, for the GM and players; check: `tools/check_pointer.js`.
- `client/sheet.gd`: the Character window (C): the figure (`client/figure_view.gd`), and tabs. The tabs Character, Items and Abilities come from the rules module (`rules-bot/systems/README.md`, "The character sheet"); lists of things are `client/item_list.gd`, Story is `client/story_page.gd` (the bot's side: `rules-bot/story.js`). The tab Look is `client/look_editor.gd`, a panel of its own in the same place with the same row of tabs (`client/character_tabs.gd`). Formatted text of Foundry is drawn by `client/text_blocks.gd` (handouts too). The same window is the GM's Stats and items (`sheet_edit.gd`). `node tools/check_character.js` checks it; what somebody carries and what it weighs (Mörk Borg's `rules.js` `loadOf`, `weightText`): `tools/check_weight.js`.
- `client/sheet_edit.gd`: the same window for the GM (Selection > Stats and items...): everything Foundry keeps of a
  creature or character, for the picked ones or their whole kind. The bot's side is `rules-bot/stats.js`.
- `client/sheet_import.gd`: the Import sheet window (PDF or JSON).
- `client/char_creator.gd`: the Characters window (Characters in the Game
  menu and the sheet): all your characters (the dead apart, below), and making a new one:
  Random (from the ticked classes), one class, or blank. A roll shows on the
  right before it is played. Also the creation screen of a player who joins without a
  character (`first`; the bot's side: `rules-bot/bot.js`, "Players without a character").
  The warning before a new one replaces a living one (`_may`), the GM's yes and re-rolls:
  `rules-bot/new_characters.js`. Check: `tools/check_new_character.js`.
- `rules-bot/followers.js`: which character a player's creature belongs to; nobody's once that one is dead.
- `client/dm_object_ride.gd`: Selection, Scene mode: makes vehicles or mounts of picked objects.
- `client/follower_orders.gd` (`main.followers`): a follower picked by a click, then right click = go there or attack.
- `client/mirror_clip.gd`: the left-handed version of any attack animation; `character_parts.gd in_hand` mirrors what is held. Check: `tests/either_hand_check.tscn`.
- `client/party_bar.gd`: "Your characters", the portraits of a player with two or more living characters (click, X, Shift+X). It only shows the list (message `party`); switching itself is `_go_into` and `_on_playing` in main.gd.
- `client/dm_behave.gd`: Selection > By itself: what a creature does by itself, drawing its route, the rings and the route on the map. `client/roam.gd` finds the places it goes to; `rules-bot/behave.js` decides, and watches the distances of triggers. `tools/check_behave.js` checks all of it (`ONLY=crowd`: the timing of 150).
- `client/road.gd` (`view.road`): the road of a travel scene, the scenery beside it and how one walks along. `client/dm_travel.gd` (`dm.travel_ui`): its settings and Set off / Stop in the World window. `rules-bot/travel.js`: where the party is, and who comes along without a player. Checks: `tests/travel_check.tscn`, `tools/check_travel.js`.
- `client/game_window.gd`: size and place of every window that isn't one of the GM's side windows; `client/window_edges.gd`: the edges to drag, for all of them. Checked by `client/tests/windows_check.gd`.
- `client/settle.gd`: lays out the windows before the picture is drawn (`Settle.add`, `Settle.after`), used by `ui_panels.gd`, `game_window.gd` and `hud.gd`. Checked by `tools/check_flicker.sh`.
- `client/loot_window.gd`: what a body carries, with Take and Take all (E next to it). The bot's side is `rules-bot/bodies.js`.
- `client/graves.gd`: the gravestones of the players' dead characters near the spawn point, their names and the line one reads up close. Which there are comes from the bot (message `graves`, the game system's own rule `graves`); the places are worked out here. The GM's switch: World window in Play mode (`dm_builder.gd _grave_controls`).
- `client/dm_fill.gd`: the GM's window "Fill the scene" (Library, Play mode): suggests fights, treasure and a shop, which the GM changes and places; also a creature's own shop (Selection > Shop...). `client/shop_window.gd`: what a player sees of a shop. The bot's side is `rules-bot/fill.js`.
- `client/clean_up.gd`: the GM's Clean up window (World, Play mode): old characters, gravestones and bodies. The bot's side is `rules-bot/cleanup.js`.
- `client/groups_window.gd`: the Groups window (Selection > Groups...): the groups creatures and characters are in. `rules-bot/groups.js` keeps them and says who is meant (`means`); `behave.js` (runs away) and `triggers.js` (`IN "Rats"`, `GROUP "Rats"`) use them. `tools/check_creature_groups.js` checks them, and creatures that open no doors (`pathfind.gd doors`).
- `client/status_window.gd`: the GM's Status effects window (Selection, Play mode): puts Foundry's status effects on the picked creatures and characters. The bot's side is `rules-bot/status.js`; who has which comes with the message `positions` (`fxs`, `fx`, `mv`; `foundry.js getPositions`). `client/status_icons.gd` = their pictures, above heads (`avatar.gd show_effects`) and in the HUD piece "effects" (`hud.gd set_effects`).
- `client/macro_editor.gd`: the macro editor (M), and what a button of the sheet does (`open_button`: right click on it, `sheet.gd button_menu`, or on an ability in the GM's Selection). The language is `rules-bot/macros.js`, the buttons are `rules-bot/buttons.js`, running them is `bot.js startScript`. A player's Edit... on the sheet is `sheet_edit.gd` with `sheet.own_edit`. `node tools/check_systems.js` checks all of it.
- `client/reach.gd`: the "3.2 squares. Too far" line (player: under the crosshair; GM: at the mouse while aiming) the player's ring for how far the weapon in hand reaches (Settings > Interface: on or off, thickness, colour), and the ring for how far an ability reaches (GM, only while aiming).
- `client/roll_prompt.gd`: the roll window (a roll the player is asked for, choices on R F G H J K), the "Waiting for ..." lines with the GM's Roll for them, Hide roll and Call off buttons, and new rolls with their dice for a moment.
- `client/roll_log.gd`: the dice log and the chat: keeps every roll and line this user may see, draws one (`row`, `Die`), is the player's window (T), and the list (`View`) in it and in the GM's windows.
- `client/handouts.gd`: what the GM has shown: the player's window (N) and the page itself, for the GM too. `client/dm_handouts.gd`: the GM's Handouts window (the list, Show, Take back, New). The bot's side is `rules-bot/journal.js`. `node tools/check_handouts.js` checks all of it.
- `client/opening_look.gd`: how the first screens look (start, log-in, joining): plates, font, buttons, their place, and the version top right (from `project.godot`, `application/config/version`: the only place it is kept; it is also at the top of each log). `main.gd` builds them.
- `client/splash.gd`: the picture behind the log-in screens, until the player stands in a scene (`hold`); `client/splash/boot.png` = the same picture as `default.jpg` for Godot's own start (it only takes PNG); `client/dm_splash.gd`: the GM's File > Log-in picture.... Which one it is, is kept by `rules-bot/foundry.js splash`. `node tools/check_splash.js` checks all of it.
- `rules-bot/clock.js`: the world clock (Foundry's world time); `client/world_clock.gd` = the same on every computer, `client/dm_clock.gd` = its controls in World, `client/day_curve.gd` = a curve over the day, dragged with the mouse. `node tools/check_clock.js`.
- `client/trade_window.gd`: two characters trade (E at another player's character), made of the parts of `loot_window.gd`. The bot's side, and what moves the things in Foundry, is `rules-bot/trade.js`. `node tools/check_trade.js` checks it, also with Foundry failing at every step.
- `client/chat.gd`: what is in the player's window (T) and the GM's Chat and dice window: the log, the line to write in, dice, roll tables. The bot's side is `rules-bot/chat.js`. `node tools/check_chat.js` checks all of it.
- `client/death_scene.gd`: the player's own screen while their character is down: the view from above, the reaper, the black YOU DIED screen and its buttons. `client/reaper_model.gd` builds the reaper.
- `client/look_editor.gd`: the character editor: the tab Look of the Character window (V), and Change look... for the GM. At the top 3D model / Flat picture / Object (`client/look_kind.gd`, the same buttons as in the Creature tool and New creature; `client/object_picker.gd` = the list of objects, `client/picture_picker.gd` = the pictures, sent and listed by `client/pictures.gd`), which decides which tabs show. Parts tab: Figure (Classic KayKit or a modular base from `client/modular_chars.gd`), Start from (outfits), one row per slot, Extras tick boxes. Then Face, Size & shape, Your own 3D file. What stands for a character: `client/flat_figure.gd` (picture), `client/object_figure.gd` (object). `client/whole_moves.gd`: the moves of the whole body. The GM opens the same editor for one or several creatures (`main.gd npc_edit`). Its camera, for both: `client/look_camera.gd`.

## GM

- `client/dm_frame.gd`: the frame around the map: the tool strip (every tool and
  window, in the tables TOOLS and WINDOWS) and the bottom line (messages, view switches).
- `client/dm_mode.gd`: the DM layer. The top bar with its menus and dialogs; what
  is in Tool settings (`tool_parts`, one part per tool), Library, Selection
  (`_build_inspect_ui`, `_build_creature_box`, `_show_selection_parts`), Combat
  and Keys; the GM hotkeys, the scene's undo stack and the GM camera.
  suspend()/resume() keep the GM view as it was while the GM plays a character.
- `client/pathfind.gd`: the ways creatures walk (Godot's navigation). Orders are given
  in `dm_mode.gd` (`_order_move`, `_order_attack`), scripts ask through `main.gd` `_answer_route`.
- `client/scene_model.gd` (`view.hull`): a 3D model that is the scene: floors, walls, sight, light, its doors. `client/hollow.gd` (`view.hollow`) = the one to ask about it and the carved caves together; `client/model_ways.gd`, `client/hollow_ways.gd` = creatures' ways through both. `client/dm_model.gd` (`dm.model_ui`): File > New from 3D model... and "3D model" in the World window. `rules-bot/models.js`: stores the files in Foundry. Checks: `tests/model_scene_check.tscn`, `tools/check_scene_model.js`.
- `client/scene_sky.gd`: the sky, the players' draw distance and the landscape on the horizon.
- `client/dm_gizmo.gd`: the arrows, squares and rings on what Select has picked; `client/shape_axes.gd`: along which lines an object's lie, and its middle
- `client/dm_builder.gd`: the structure tools and their settings, what Selection
  shows for several picked walls or wall sections and the one-side paint buttons, the World window
  (sky, time of day with the world clock of `client/dm_clock.gd`, draw distance and horizon, weather, fog), and the Select tool's selection set (copy, paste,
  duplicate, turn, group).
- `client/wall_controls.gd`: wall type, its own settings and the height: once for
  new walls (Tool settings), once for several picked walls (Selection).
- `client/scatter.gd` (`dm.scatter`): Scatter in the Objects tool: its settings (mix, density) and its
  brush. Check: `tests/scatter_check.tscn`.
- `client/brush_marker.gd`: the blue marker of what a click or drag at the mouse
  changes, for every tool that covers an area.
- `client/dm_join.gd` (`dm.join`): File > Add a saved scene...: the list, the scene in the hand with
  its snapping, and its part of Tool settings. `client/scene_join.gd` works out the scene data and
  triggers with it in them; `rules-bot/joins.js` brings its creatures and laid items.
- `client/dm_ground.gd`: the Floor and Terrain tools: their settings and strokes, and the
  brush (shape, snapping) that Surfaces uses too.
- `client/build_grid.gd`: the see-through grid at the height the GM builds on.
- `client/texture_look.gd`: one texture with its scale, rotation and tint: the
  Surfaces tool's brush, and the window behind the New walls, New floors and
  Texture (Objects) buttons (`dm_mode.gd _open_look`).
- `client/dm_stickers.gd`: the Stickers tool's settings, the preview
  under the mouse, and a sticker's fields in the Selection window.
  `client/stickers.gd` (GM and players) keeps and draws the stickers;
  `client/sticker_cut.gd` cuts them out of the surfaces, on other threads.
- `client/dm_pictures.gd`: the Pictures tool's settings and a picture's fields in Selection.
  `client/picture_piece.gd` makes pictures as scenery; they are objects whose kind starts with
  `pic:` (`models.gd is_kind` knows them), placed by the Objects tool's code in `dm_mode.gd`.
- `client/dm_fx.gd`: the Light and Sound tools' settings, and the scene's lighting
  in the World window.
- `client/scene_weather.gd` (GM and players, made by `scene_fx.gd`): rain and snow, their
  sound, where it is dry, and whether somebody is inside (`inside`).
- `client/lamp_share.gd` (GM and players, made by `scene_fx.gd`): where lamps overlap the brightest counts: what each
  lamp gives, and how far each sees past walls, floors and rock. `client/tests/lamp_check.tscn`.
- `client/mist_light.gd` (GM and players): how lamps light the mist of `client/scene_fog.gd`.
- `client/dark_volume.gd` (GM and players, made by `scene_fx.gd`): a darkness source:
  its shape, how it looks, the light it stops, and what it hides for the rules.
- Reload scene: `dm_mode.gd _reload_scene`, `main.gd _reload_scene`, message `scene-reload`. `node tools/check_reload.js`; together with character requests, kept rolls, gravestones and cave heights: `tools/check_reload_more.js`.
- Rename scenes: `dm_mode.gd _ask_rename`, `scene_renamed`, `main.gd _scene_renamed`; `rules-bot/rename.js` (what Foundry keeps) and `bot.js renameScene`, `callIt`; message `scene-rename`. `node tools/check_rename.js`.
- `client/sound_mixer.gd`: the Music window: global volumes and the scene's, Stop all, what plays now, Foundry's
  playlists and their tracks, what plays when players come to the scene, fades, music for fights.
- `client/sound_picker.gd`: its "Add sounds..." window: every sound file in Foundry's data folder.
- `client/asset_upload.gd`: sends files from this computer to Foundry, any number, one after the other.
- `client/dm_generator.gd`: the Generator window. `client/group_list.gd`: the window of a
  group in it (several textures or wall styles, each with how often it comes up).
- `client/land_gen.gd`: the Generator's landscapes (hills, valleys, lakes, rivers, woods, rocks,
  paths, clearings). `client/water.gd` (`view.water`, GM and players): sheets of water; the Terrain
  tool's Water fills hollows (`dm_ground.gd _water`). Checks: `tests/land_check.tscn`,
  `tests/ways_check.tscn -- --kind=land`.
- `client/bumpy.gd`: shapes from noise: cave walls, floors and ceilings, generated
  plants, stalagmites, stalactites and columns (`stone()`; placed by `_drip` in
  `dungeon_gen.gd`, their texture and sight in `scene_view.gd` "Stalagmites ...").
- `client/stairs.gd`: the shapes of stairs, spiral stairs and ramps, filled and floating;
  how bodies walk over and under them is in `scene_view.gd` "Ramps and stairs".
- `client/dm_hard_ground.gd`: the Difficult ground tool's settings, and in World (Play mode) which areas players
  see. The areas are entries with an `f` at the end of `dm.triggers`, so Select handles them like zones; saved
  beside the triggers as `ground`, never in the scene file. `client/hard_ground.gd` (`view.hard`) draws them and works
  out the ring (`main.gd _lay_move_ring`); `rules-bot/ground.js` counts them.
- Turns of a fight: `rules-bot/turns.js` (what somebody has in a turn), `rules-bot/acts.js` (Act now, the order),
  `bot.js` (`actNow`, `nextTurn`, `countSteps`, `walked`). The Combat window's Act now, order, Movement left and
  Ignores difficult ground: `dm_mode.gd`; the tick Own turn in fights: `client/dm_ride.gd`. Breathes and walks: also `dm_ride.gd`, decided in `rules-bot/core.js lively`. Check:
  `node tools/check_turns.js`.
- Vehicles: `client/riding.gd` (`main.riding`: riding, pulling, the hints for E and I), `client/vehicle_box.gd` (their
  settings, the same in Selection through `client/dm_ride.gd` and on the character sheet through `client/pets.gd`),
  `client/cargo_window.gd` (what they carry). Bot: `riders.js`, `companions.js`, `bot.js` ("What a vehicle or an animal
  carries"). Check: `node tools/check_hauling.js`, `node tools/check_vehicles.js`.
- `client/trigger_reset.gd`: which triggers have gone off and the two reset buttons: in the
  Trigger zone tool's settings, and in the World window in Play mode.
- `client/clutter_editor.gd`: the Clutter window ("Edit..." beside Clutter style
  in the Generator): the clutter lists, the clutter styles and what each puts
  where, how often and how many. `client/asset_roles.gd` holds them (shipped
  starting data plus the GM's own file) and picks from them.
- `client/dm_laid.gd`: the items lying in the scene, picked, dragged and taken away with Select in both
  modes, with undo (`rules-bot/bot.js` keeps them: `loot-place`, `loot-move`, `loot-remove`, `loot-back`).
- `client/place_surface.gd`: the "Place surface" window (Objects and Item tools, Selection): how a kind of object lies on
  floors, walls and ceilings. `client/resting.gd` (`view.resting`) knows it on every computer and works out places
  (`resting-set`, `resting`); check: `tests/resting_check.tscn`.
- **Clicking things:** `client/picker.gd` is the one place that knows what is under the mouse, for Scene mode, Play mode and
  players. `client/thing_card.gd`: picture, what it is and Foundry's description (`about-get`, `about`), at the top of the GM's
  Selection (`dm_mode.gd _show_card`, `_watch_pick`) and in the players' window `client/thing_window.gd`. Check:
  `tools/check_clicks.sh` (`ONLY=land_gm|cave_gm|land_player|cave_player`).
- `client/in_reach.gd`: what E uses (doors, items, bodies, traders, vehicles ...), its hint, and the mouse wheel that goes
  through it when there is more than one; check: `tests/in_reach_check.tscn`.
- `client/placing.gd`: players put their own items down (at the crosshair), and move them with the GM's gizmo; the bot's side is
  `rules-bot/placing.js` (`place-ask`, `place-ready`, `item-place`, `item-move`, `loot-lit`, `loot-at`); check: `tools/check_place.js`.
- `client/throwing.gd`: throwing an item: aiming, hurt or pass, where it comes down (asked by the bot), how it flies.
  `client/item_weight_box.gd`: how heavy it counts, for the GM. The bot's side is `rules-bot/throwing.js` (`throw-ask`, `throw-ready`,
  `item-throw`, `thrown`, `item-weight-get`/`-set`); check: `tools/check_throw.js`.
- `client/item_look_box.gd`: what an item looks like in the world and how it moves there, in the Item tool and in Selection of a
  laid item (`item-look-get`, `item-look-set`, `item-look`, `loot-look`); `client/item_moves.gd` plays the animations.
- `client/item_light_box.gd`: the light an item gives when it is held, in the Item tool and in Selection of a laid item
  (`item-light-get`, `item-light-set`, `item-light`); check: `tools/check_laid.js`. What counts: `rules-bot/core.js lightSettings`.
- `client/dm_content.gd`: the Library in Play mode (creatures: the game's own
  kinds and Foundry's; items; New item...) and the Creature and Item tools' settings.
- `client/dm_npc.gd`: the "New creature..." dialog.
- `client/asset_browser.gd`: the Library in Scene mode (textures and objects in
  one list), and the list in the texture popup and the Clutter window: search, by tag or by pack, ticks to combine tags, tagging
  under the list and by dragging. `client/tag_editor.gd`: the "Edit tags..."
  window (tag tree, name, colour, keywords, items it has).
  `client/asset_tags.gd`: which item has which tag (keywords plus what was
  given or taken off by hand), saved on the GM's computer.
  `client/default_tags.gd`: the starting tag tree.
  "Browse..." in any of these lists opens `client/asset_viewer.gd`: the same list with
  large pictures, one alone, a texture repeated. `client/asset_pictures.gd` makes the
  pictures, only of what is in view. Whatever holds one texture, picture, sky or object is a
  button that opens it straight away (`dm_mode.gd browse`; in Selection: `client/texture_field.gd`),
  as do the Generator and the masks. Checked by `client/tests/viewer_check.tscn`.
- `client/tests/menu_check.gd`, run by `tools/check_menus.sh`: checks every GM
  control against `client/tests/menu_list.txt` and the rules in `docs/ui-rules.md`.
- `client/tests/storey_check.tscn`: Shift+PgUp / PgDn, dragging out a light's reach, Recently used, recent servers.
- `client/tests/below_check.tscn`: building below 0 with the GM's tools, saving, walking there. `tools/check_below.js` (`node tools/check_below.js`): the same in a player's and the GM's game with the whole rules bot.
- `client/tests/controls_check.gd`, run by `tools/check_controls.sh <report> [--only=part] [--state=name]`:
  presses, picks, types and drags every one of those controls (players' windows too) with
  real input and writes down what each changed: scene, messages, windows, texts, and what a
  tool makes afterwards. "NOTHING" and "COVERED" lines are the ones to look at.
- `rules-bot/names.js`: what players may know of a creature: takes names and hit points out of everything the bot sends them. `tools/check_names.js` (`node tools/check_names.js`): checks it, every switch, and what stands on a player's and the GM's screen (`client/tests/names_check.gd`).
- `tools/check_looks.js` (`node tools/check_looks.js`): the bot's side of looks: own pictures, and the lists creatures draw from (`rules-bot/looks.js`; the GM's window is `client/looks_window.gd`), and Save as default for this kind.
- `tools/check_creature_looks.js`: Change look..., Save as default for this kind and Looks of its kind... in the real game.
- `tools/check_status.js`: status effects in the real game, for the GM and two players, and what Mörk Borg's rules make of them.
- `tools/check_animate.js` (`node tools/check_animate.js`): the Animate menu, macros and triggers have characters, creatures, objects and pictures move, as the GM and players see it.
- `tools/check_moves.js` (`node tools/check_moves.js`): the GM drags and sends players' characters, the bot walks them, and the player's screen follows (`client/tests/move_check.gd`).
- `tools/check_gm_join.js`: the GM and the rules bot come in together, or one after the other.
- `tools/check_join.js` (`node tools/check_join.js`, also run by `build.sh`): players get the
  look of their screen (the skin) before they start, and the skin is complete.
- `client/tests/ground_check.tscn`: drives the Floor, Room, Surfaces and Terrain tools with
  the mouse and checks what lies where, undo, saving, players and older scenes.
  `client/tests/terrain_bench.tscn`: how long shaping and painting take (`--soft`: with soft edges).
  `client/tests/soft_check.tscn`: the same kind of check for soft edges and masks;
  `join_check.tscn`: where floors, walls, ceilings and objects meet; `move_soft_check.tscn`:
  moving them; `tools/check_soft.js`: through the whole rules bot to Foundry and a player.
- `client/room_build.gd` (`view.built`): remembers what is built of rooms, walls, doors, roofs
  and their floors, so that an edit builds only what is next to it anew (`scene_view.gd rebuild_rooms`).
  `client/tests/build_check.tscn`: many random changes, compared with the same scene built from nothing.
  `client/tests/undo_check.tscn`: undo and redo of every kind of edit, and what players get of them.
  `client/tests/undo_load_check.tscn`: undo right after opening, and while a building or map is still being built.
  `client/tests/wait_check.tscn`: breaking off a load never freezes the game (`scene_warm.gd wait_for`).
  `client/tests/big_land_bench.tscn`: how long very large landscapes take, and many maps broken off at random.
- `client/tests/mouse_bench.tscn`: how long a mouse move takes with every tool and drag, in a
  big town, dungeon or cave; `--picks=<file>`: what the mouse is on, to compare two versions.
- `client/tests/ways_check.tscn`: walks generated maps to every door, room and stair, as a creature
  and as a player.
- `client/tests/generator_check.tscn`: the Generator's groups, that old settings make the same
  map as before, saving, presets and placing a building.
- `client/asset_upload.gd`: the "From my computer..." uploads of pictures and
  sounds.
- `client/scene_upload.gd`: File > Save sends the scene to the rules bot in
  30 KB pieces (Godot sends at most 64 KB per message); the DM layer shows its
  progress, the success, or a Save failed / Show failed dialog with Retry.
