# Windows, menus, HUD

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

### Sixteenth slice: docked UI (owner ask, built 2026-12-13, awaiting the owner's test)

- `client/ui_panels.gd` now docks panels: opaque docks left and right (always), top and bottom (F1 switches; off by default). Registered panels are reparented into a dock's VBox/HBox (in a CanvasLayer at layer 0, under the game's windows) or float in their owner's parent. Defaults: player Character + Keys left, Messages right; DM Scene, Turns, Keys left, Enemies, Rooms & sky, Textures & objects, Triggers right; hotbar floats. Row panels (hotbar) go only top, bottom or floating; the sheet and character editor never dock.
- Drag: the panel lifts only after the mouse moves 5 px (a click changes nothing); drop on a dock or within 60 px of an edge docks it at the drop spot (order saved per dock), elsewhere it floats. Docked panels still follow their owner's visibility (`_shown` of the original parent: the HUD, the DM's CanvasLayer).
- A window Theme makes every PanelContainer opaque. Layout file `user://ui/layout.json` is now `{v:2, panels:{id:{dock,x,y,hidden}}, order:{dock:[ids]}, top, bottom}`; v1 files keep only "hidden"; bad values are ignored.
- Fresh review found 6 problems (click undocked a lone panel, same-frame click, panel left invisible after undocking, hotbar in a side dock, bad layout values, drag stuck after releasing outside the window); all fixed.

### GM menu rulebook (owner spec, built 2026-12-19, awaiting the owner's test)

- The GM UI follows `docs/ui-rules.md`; `docs/map.md` lists the UI files and what each builds. This replaces the panel list in "Builder menu overhaul" above.
- **Names:** modes Scene / Play (mode ids "scene"/"play", slot keys dm.scene/dm.play); cursors Select / Place / Paint. Panel ids match titles: dm.main, dm.structure, dm.paint, dm.objects, dm.light_sound, dm.generator, dm.world (Skybox + Time merged), dm.enemies, dm.content, dm.triggers, dm.turns, dm.keys. Tool ids: walls, stairs, doors_windows, objects; scene data keeps "line", "ramp", "door" and the "object" texture slot. Old layout.json ids aren't translated: F1 > Reset layout once.
- **Top bar** (`dm_mode._build_top_bar`): Scene/Play, the cursors (Scene only), File menu (New, Save, Load, Delete, Show to players), scene name, saved scene list. The only Save and Show; Enter in the name box only leaves it. Show to players = save the edited scene and show it.
- **Delete scene:** `scene-delete {name}`; the bot's `F.deleteScene` sets `flags.foundry3d.deleted` on the scene's triggers journal entry (Foundry's FilePicker can't delete files), `listScenes` hides it, the local copy in rules-bot/scenes is removed, saving that name again clears the mark. The shown scene can't be deleted. Reply `scene-deleted {name}`.
- **Settings built in their own panel:** floor mode (Structure), effect list (Objects), Brush size in Structure, Objects and Triggers (`_brush_row`, one shared value), wall type (Structure), wall faces (Paint). Nothing is reparented at runtime.
- **Removed:** the piece (Wall piece), erase and grid wall tools; "Activate current scene", the second Save, "Save scene with its triggers", "Show picked scene to players".
- **Window slots:** the x in a window's title closes it (window 1 reopens on the next tool or click); F1 lists the four windows with a picker for 2-4 (`ui_panels._set_slot`).
- **Hotkeys:** `_typing_in_field()` (dm_mode, main) blocks every hotkey while a LineEdit, TextEdit or SpinBox has focus, Tab included; T/N in Play only; R turns the selection (Select) or the next object/effect (Place); Delete and Backspace delete in both modes; Esc goes one step at a time: cancel, back to Select, deselect, close F1 (Play: attack target, armed content, Place tool, selection, F1). Player Esc closes sheet import, macro editor, sheet, F1, then frees the mouse.
- **Undo:** `dm_mode.undo_step(redo)` is the one undo stack; Ctrl+Z / Ctrl+Y and the Generator's Undo button call it.

### New GM menus (owner-approved picture `docs/menu-redesign.png`, built 2026-12-22, awaiting the owner's test)

- **This replaces every earlier description of the GM's panels in this brief** (Main, Structure, Paint, Objects, Light & Sound, Triggers, Enemies, Content, Turns, Scene Mix, Music & Ambience, "window 1"). Rules: `docs/ui-rules.md`; which file builds what: `docs/map.md`; why each control moved: `docs/menu-redesign.md`.
- Frame: top bar (`dm_mode._build_top_bar`), tool strip and bottom line (`dm_frame.gd`, tables TOOLS and WINDOWS). Windows: Tool settings, Library, Selection, World, Generator, Music, Combat, Keys. The GM alone fills the four places; nothing the GM clicks replaces a window; a fifth floats, as does one pulled out by its title.
- Where a control goes: next thing = Tool settings, existing thing = Selection, choice of what to place = Library, own view = bottom line, whole scene = World.
- Triggers, checkpoints and spawn points are Scene mode tools (D2). Play mode's tools: Select, Creature, Item (`gm_tool` "select" / "place" / "item").
- Old layout files are carried over (`ui_panels.gd` OLD_PANELS, `_new_slots`).
- **`tools/check_menus.sh` before every commit that touches the GM's menus.** It fails on a control that is not in `client/tests/menu_list.txt`, shows twice or has no tooltip, on windows that cover the bars or are too wide, and on script errors. After a wanted change run it with `--write` and read the difference.

### Player HUD (owner ask, built 2026-12-23, awaiting the owner's test)

- Replaces the player's docked panels, the hotbar and the Panels button of earlier slices. The GM's menus are unchanged; in Play as the GM gets the player's HUD.
- **Owner's words:** most of the screen empty, no map, no health bars except one's own, the look styled after the game system (Mörk Borg: ugly yellow and black, grimy, rusty), built into the core and easy to mould.
- `client/hud.gd` = pieces with a place (screen point, own point, pixels), scale, hidden. Player's changes (`user://hud/<system id>.json`) win over the module's `layout`, which wins over LAYOUT. A new thing that always shows is a new piece (`add_piece`), never a panel.
- `client/hotbar.gd`: any number of slots and bars. The slots hold the module's suggestions until the player changes one; then `user://hotbar/...` as before.
- **From the rules module:** rule `hud({actor})` (health, resources, held, hotkeys, tests), sent as `sheet.hud`; `data/hud.json` (skin, layout, words), sent in the message `system`. See `systems/README.md`, "The player's screen". Without them: a plain look with the hit points.
- **Skins:** `client/skins/<name>/skin.json` + pictures + fonts (`client/hud_skin.gd`), in every build. A theme doesn't pass a CanvasLayer: `main.gd _dress_ui` gives it to every player window, so add new ones there.
- The bot sends a fresh sheet within a second when a played character changes in Foundry (`changedActors`, `refreshSheets`).
- The skin comes only with the message `system`. Whoever gets `joined` must get it before that: the bot also answers players itself while it starts (`restorePlayers`), and once left it out, which gave a plain HUD. `node tools/check_join.js` checks it, and `restorePlayers` and the case `join` share `greet` and `settle`.
- **The owner likes this look: features added later must not change it or its layout unasked.**

### Every window can be sized and moved (owner ask, built 2026-12-24, awaiting the owner's test)

- Rules: `docs/ui-rules.md` 4, "Size and place". `client/window_edges.gd` = the edges that can be dragged; `client/ui_panels.gd` = the GM's windows (`floats`, `places`, `widths`, `shares` in `user://ui/layout.json`); `client/game_window.gd` = all others (`user://ui/windows.json`).
- **How far beside a window its edges can be grabbed** is `window_edges.gd` `beside(size)`: 5 % of its shorter side (`PART`), at least 6 px, the same for the GM's windows, all others and Godot's own (`popup_kept` sets their `resize_margin`). It lies outside the window, because scroll bars, buttons and the title are inside. A list under a button gets no mouse outside itself: there it is 10 px inside, its own margin.
- **Godot's own windows** (Browse, Clutter, Add sounds ...) save their size half a second after it was changed and again when they close (`_store`), so it survives a game that ends by force; their place alone is saved at closing.
- `GameWindow.keep(panel, id, title, lists)` puts the contents in a scroll box and sets size and place every frame: never set them elsewhere. `lists` = what gives way when the window is small; texts that wrap are added by themselves.
- Check: `godot --headless --path client res://tests/windows_check.tscn -- --size=1920x1080` with an own `XDG_DATA_HOME`, or it changes your layout (`SHOTS=<folder>` with `xvfb-run` for pictures). Lists get checked for height only on a screen over 1000 high. Headless, Godot's `popup()` ignores the size it is given.

### Ten hotkey slots (owner ask, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "hotkeys should go up to 0. No reason for them to stop at 6." Five on each side of the hit points, in `hud.gd` LAYOUT and Mörk Borg's `hud.json`. On a narrow screen the weapon, messages and roll question move above them (`UPWARDS`), unless the player placed those.

### Windows settle before they are drawn (owner report, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "The windows stutter and glitch every single time anything is clicked." The cause: windows took their size in `_process` from the picture before, so one or two wrong pictures were drawn after a click; lists were emptied with `queue_free` alone, which leaves the old rows in for one more picture; and Selection was emptied and filled again when the bot answered.
- `client/settle.gd`: whoever sizes or places windows gives that to `Settle.add()` instead of `_process`. It runs after everything else of the frame, and again until nothing changes. `Settle.after()` = once, for a window that has just been opened (`game_window.gd popup_kept`).
- Emptying a box: `remove_child` before `queue_free`.
- What waits for the bot keeps showing what was there before (or room for it) until the answer; "Loading ..." only after a second or so (`dm_mode.gd ability_cache`, `_show_sheet`, `dm_content.gd _had`).
- The tool strip is as wide as the wider mode needs, so Scene / Play doesn't move the windows; the side windows keep room for their scrollbar.
- Check: `tools/check_flicker.sh` compares every picture after a click.

### Game menu with every window (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "so players don't have to memorize hotkeys." Esc lists every window a player can open with its key, as set in Settings; a click opens it.
- A new player window needs its row in `settings.gd WINDOWS` and its line in `main.gd _toggle_window` (its hotkey goes through there too) and, if it can't always open, in `_why_not_open`.
- Check: `node tools/check_game_menu.js`.
