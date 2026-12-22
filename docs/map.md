# UI map

Where each part of the game's UI is built. The rules for the GM menus are in
`docs/ui-rules.md`. The target for every element (conventions, layout, keys,
build jobs J1-J16) is in `docs/standards-audit.md`; start every new feature
there. "Target" notes below say where a job moves a part.

## Shared

- `client/ui_panels.gd`: the panel manager. Docks (left, right, optional top
  and bottom), floating panels, the F1 menu, the saved layout
  (`user://ui/layout.json`), and the GM's four side windows (window 1 follows
  what the GM is doing, windows 2-4 are picked; the x closes a window).
  Target: panel management moves to the View menu and F1 becomes Help (D1);
  tool palette, Inspector and Library replace the window slots (J7).
- `client/input_actions.gd` (J1, J2): the one registry of named, rebindable
  actions and the typing guard. Shortcuts match the key's label in the
  user's layout; movement, hotbar and E match by place and show the user's
  labels. Keys saved in `user://keys.cfg`. Drives the Keys panels, the F1
  Help overlay, tooltips and window titles (`fmt`, `bind_text`) and
  Settings > Controls.
- `client/debug_log.gd`: the built-in debug log. Every run writes
  `user://debug/<date>_<time>/` (events.log, events.jsonl, errors-summary.txt,
  perf.csv); the last 10 sessions are kept, 50 MB each at most. Engine errors
  come in with their backtraces (Logger); scripts add events with DebugLog.event().
- `client/settings.gd` (J2): the Settings screen (Graphics, Audio, Controls
  with rebinding, Interface; saved in `user://settings.cfg`), opened from
  the launch screen, the GM top bar and the Game menu; and the Game menu
  (Esc) for the player and the GM in Play as. `client/sounds.gd` makes the
  Music, Ambience ("Ambient") and Effects audio buses its volumes set, and loads sound files.
- `client/mix_player.gd`: plays the music and ambience everybody hears.

## Player

- `client/main.gd`: the launch screens (server, role, user), the player's own
  panels (Character, Messages, Downloads, Keys), mouse-look and the player's hotkeys.
  Also the black loading screen (progress, automatic retries, Retry / Continue):
  creatures and items are placed only once the scene is complete.
  Creates the DM layer for a GM. Play as: the GM plays a token in first person
  with the player screen (Return to GM button, F4). Target: one Connect /
  Sign in flow where the role comes from the Foundry account (D5, J12); mouse
  captured on entering the world, Esc opens the Game menu (D4, J14).
- `client/sheet.gd`: the character sheet (C) and the hotbar.
- `client/sheet_import.gd`: the Import sheet window (PDF or JSON).
- `client/char_creator.gd`: the Characters window (Characters... button in the
  Character panel): play another of your characters or make a new one.
- `client/macro_editor.gd`: the macro editor (M).
- `client/reach.gd`: the reach ring on the ground and the "3.2 squares. Too far" line (player: under the crosshair; GM: at the mouse while aiming).
- `client/roll_prompt.gd`: the roll window (a roll the player is asked for, choices on R F G H J K), the "Waiting for ..." lines with the GM's Roll for them and Call off buttons, and everyone's latest rolls.
- `client/look_editor.gd`: the character editor (V). Parts tab: Body (Classic KayKit or a modular base from `client/modular_chars.gd`), Start from (outfits), one row per slot, Extras tick boxes.

## GM

- `client/dm_mode.gd`: the DM layer. Top bar (Scene / Play, Select / Place /
  Paint, File / Edit / View / Help menus with the Open and Save as dialogs, the scene title with its unsaved "*", the editing / players-see chip and the Play-mode banner), Main panel, Paint panel,
  Objects panel, Enemies (with Play as), Triggers, Turns and Keys panels; the
  GM hotkeys and the scene's undo stack, and the GM camera (J3: middle-drag
  orbit, zoom toward the cursor, Q/E turns, F frame selection, Home reset
  view; the right button never moves it, D3), and the J4 Scene keys (picking a
  tool switches to Place; 1/2/3 cursors; PgUp/PgDn one storey; Alt no
  snapping). suspend()/resume() keep the GM
  view as it was while the GM plays a character. Target: Triggers panel,
  checkpoints and spawns move to Scene mode (D2, J15); no undo in Play mode
  (D6); File/Edit/View/Help
  menus and the editing/shown status chip (J6); Main panel removed (J7).
- `client/dm_builder.gd`: the Structure panel (Room, Walls, Doors / Windows,
  Stairs, Roof, Floor, Terrain and their settings, wall type), the wall faces
  section of the Paint panel, and the World panel (skybox, time of day).
  J5: the Select tool's selection set (Ctrl+A, Ctrl+C / Ctrl+V with a
  session clipboard, Ctrl+D, R / Shift+R 90°, Ctrl+wheel 15°). Target:
  selection moves with ground-drag plus a height handle, no full gizmo
  (D7, J5b).
- `client/brush_marker.gd`: the blue marker of what a click or drag at the mouse
  changes, for every tool that covers an area.
- `client/texture_look.gd`: one texture with its scale, rotation and tint: the
  Paint panel's brush, and the window behind the New walls / New floors
  (Structure) and Texture (Objects) buttons (`dm_mode.gd _open_look`).
- `client/dm_stickers.gd`: the Sticker section of the Paint panel, the preview
  under the mouse, and a sticker's fields in the Selection window.
  `client/stickers.gd` (GM and players) cuts and draws the stickers.
- `client/dm_fx.gd`: the Light & Sound panel.
- `client/sound_mixer.gd`: the Music & Ambience panel (Play) and the Scene Mix
  panel (Scene), with the list of sounds in Foundry's playlists.
- `client/dm_generator.gd`: the Generator panel.
- `client/clutter_editor.gd`: the Clutter window ("Edit..." beside Clutter style
  in the Generator): the clutter lists, the clutter styles and what each puts
  where, how often and how many. `client/asset_roles.gd` holds them (shipped
  starting data plus the GM's own file) and picks from them.
- `client/dm_content.gd`: the Content panel (the game system's items and
  creatures from Foundry; New item).
- `client/dm_npc.gd`: the New NPC dialog (Main in Play mode, and the Enemies
  panel). Target: Enemies, New NPC and Content > Creatures merge into one
  Creatures library with a "New creature..." button (J8).
- `client/asset_browser.gd`: the texture list (Paint panel) and the object list
  (Objects panel): search, by tag or by pack, ticks to combine tags, tagging
  under the list and by dragging. `client/tag_editor.gd`: the "Edit tags..."
  window (tag tree, name, colour, keywords, items it has).
  `client/asset_tags.gd`: which item has which tag (keywords plus what was
  given or taken off by hand), saved on the GM's computer.
  `client/default_tags.gd`: the starting tag tree.
- `client/asset_upload.gd`: the "From my computer..." uploads of pictures and
  sounds.
- `client/scene_upload.gd`: File > Save sends the scene to the rules bot in
  30 KB pieces (Godot sends at most 64 KB per message); the DM layer shows its
  progress, the success, or a Save failed / Show failed dialog with Retry.
