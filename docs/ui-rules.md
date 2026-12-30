# GM UI rules

These rules decide where every GM control lives, what it is called, and how
keys behave. Any change to the GM menus must follow them. Rule 6 also covers
the player screen.

## 0. Start from the standards audit

- Every new feature, and every change to an existing one, starts from
  `docs/standards-audit.md`: read the section for that element, follow its
  Convention and Target, and respect the approved decisions (D1-D7) at its end.
- If a feature has no section there yet, first write down the convention of the
  reference tools (Foundry, Baldur's Gate 3, The Sims 4, NWN toolset, Unity...)
  for it in the audit, then build to it.
- Where a rule below still describes today's layout and the audit's Target
  differs, the Target is where the work is heading; the jobs J1-J16 in the
  audit move the code there step by step.

## 1. One name per thing

- Every control, panel and tool has exactly one name. The visible label and
  the code id say the same thing: the window titled "World" has the id
  `dm.world`, the "Walls" tool has the id `walls`.
- The word "Build" is retired. It is not used for any label, id, tool, cursor,
  mode or help text.
- The two GM modes are named "Scene" and "Play".
- When something is renamed, its label, id and every help text change together.
- **Textures, pictures, skies and objects are chosen by their pictures (owner, 2026-12-26).** A control
  that holds one is a button with its small picture and name; a click opens the picture browser
  (`dm_mode.gd browse`). Never a drop-down list of names.
- **Same name = same view (owner, 2026-12-25).** What has the same name in Scene and in
  Play mode shows the same things in both. What would look different gets another name:
  the fix is a second name, or one content for both, never one name with two contents.
  A button for what a mode can't do right now is greyed out, not left out. What only
  follows the picked thing or the tool in use (Selection, Tool settings) is judged by
  whether the same pick or tool gives the same view in both modes.
  Music already follows this. The other windows wait for the names the owner chooses.

## 2. Two modes, each with its own content

- **Scene mode** holds the world: structure, textures, objects, light and
  sound, the generator, sky and time, and the authored markers saved with the
  scene: triggers, checkpoints and spawns (decision D2).
- **Play mode** holds what happens in the world: creatures, items, combat and
  what everybody hears.
- Tool settings, Library, Selection, World, Music, Chat and dice, Handouts and Keys are in
  both modes. Music, Chat and dice and Handouts are the same in both; the others still
  change with the mode (see the last point of rule 1). Generator is Scene mode only, Combat is
  Play mode only.

## 3. The fixed frame

Always visible, never in a window (`client/dm_frame.gd`, top bar in
`dm_mode.gd _build_top_bar`):

- **Top bar:** Scene / Play; the menus; the title of the scene being edited ("*"
  = the last change is still being saved, "Untitled" until it has a name);
  where the players are ("hall (2), cave (1)" when they are apart). A click on it
  lists who is where, to tick and send some of them to the scene being viewed.
  Only when they are on another scene: **Go to players** and one blue
  **Show <scene> to players** (all of them; also shown while they are apart).
  **Reload scene** makes the scene anew on the GM's screen and for the players in it, as
  if everybody had left and come back. It changes nothing in the scene.
- **File menu:** New, Open..., Save, Save as..., Rename..., Show to players, Log-in picture..., Launch bot, Leave game.... Open... lists
  the saved scenes; its Rename... and Delete... buttons are for the one picked there. Delete asks first and refuses
  the scene shown to players. Launch bot starts the rules bot on this computer; it is grey while one is there. Rename... changes only the name, at any time; another scene's name is refused. Save, and Show to players, on a scene that was never saved ask for a
  name first. Save as... asks before replacing a saved scene.
- **Edit menu:** Undo / Redo (named after the step), Copy, Paste, Duplicate,
  Delete, Select all, Deselect, Group, Ungroup, Attach, Detach, Remove all
  enemies... (asks first), Settings....
- **View menu:** Open all windows, Close all windows, Reset layout, Top dock,
  Bottom dock, and the bottom line's view switches as ticked items (owner ask,
  2026-12-23: the same switches in two places, always in step). **Help menu:**
  Keys (F1).
- **Tool strip (left):** every tool of the mode by its name, always one click
  away, then the windows of the mode. On a low screen it wraps into a second
  column; tools are never folded away or scrolled out of sight.
- **Bottom line:** messages on the left (the only place they show); on the
  right everything that only changes the GM's own view: level and its height,
  Hide above, Roofs, Weather, Icons, Names, Players' light, Grid (Scene mode),
  Click through walls. On a narrow screen the switches wrap onto a second line.

There is exactly one Save action and exactly one Show-to-players action in the
whole UI, and both are in the File menu. The top bar's blue button is a shortcut
that runs that same File > Show to players, and the
Retry button of the Save failed / Show failed dialog runs the action that
failed again. No other
control saves or shows the scene: no panel button, and not pressing Enter in a
name field.

## 4. Windows, each with one job

Settings > Gameplay includes the GM's "Character pictures up to (MB)" number.
It starts at 10 and accepts any value above 0. Pictures above it ask the GM
before players download them. "Ask again about refused pictures" appears only
when a picture has been refused.

| Window | Its one job |
|---|---|
| Tool settings | The settings of the tool in use, for what it makes next. Nothing of any other tool |
| Library | Everything that can be placed or painted with. Scene: textures and objects in one list with tags. Play: creatures and items, and "Fill the scene..." (a whole fight, treasure, a shop). Picking one switches to its tool |
| Selection | The only place to change something that already exists: its fields, and buttons for what can be done with it. Only what fits the picked thing shows. At the top what it is, its picture and its description. In Play mode things that were built show too, with "Change it in Scene mode" |
| World | What belongs to the whole scene: sky, time of day, draw distance and horizon, lighting, weather, fog. In Play mode: the world clock, the weather everybody has now, the gravestones, the names of all creatures (shown or hidden), which triggers have gone off, with their reset, and the way to Clean up (old characters, gravestones, bodies) |
| Generator | Makes a map. Only the settings the picked kind of map uses |
| Music | Both modes: the global volumes (Master first), those of this scene and of its rain and wind, Stop all, what plays now, Foundry's playlists with their tracks, each with its volume; what plays when players come to the scene being viewed (named in the heading) and its own music for fights, saved with that scene in either mode; the usual fade and the music for all fights. The same in both modes. What is rarely needed is folded under a "More" of what it belongs to |
| Chat and dice | Both modes: what everybody writes and rolls, a line to write in, whispers, dice, Foundry's roll tables |
| Handouts | Both modes: Foundry's journal: show an entry or a page to players, take it back, make simple ones |
| Combat | Turn-based mode, who is in the fight, the dice log: every roll, whether players see new rolls, hide or show one, undo an attack |
| Keys | The keys of the mode |

- There are four places at the sides. **The GM alone decides what is in them.**
  No click, tool or message ever puts a window there or takes one away. A window
  opened while all four are full floats.
- **A click on anything always shows the Selection window**, in both modes, also if that very
  thing is picked already. If the window is closed, it opens floating, so it takes no other
  window's place; if it was left off the screen, it comes back onto it. For players the same: a
  click on anything but floors, walls and ground shows a window that says what it is and has
  a button for everything they can do with it. `tools/check_clicks.sh` clicks every kind of
  thing in every one of these cases, and nothing is built if one fails.
- Every window can be closed and opened again from the strip.
- The Music window opens floating and wider than the others (`ui_panels.gd` WIDE), because
  its playlists and their tracks stand side by side.
- A window never covers the frame. Until the GM sizes it, it is never wider than a
  quarter of the screen (Music: see above) and never needs scrolling sideways at 1280 x 720
  (let rows wrap). How big the GM makes it is up to the GM.

**Size and place, for every window of the game (GM and player):**

- Every edge and corner can be dragged, the title moves it, and a double click on an
  edge is the usual size again. Both are remembered on that computer; View > Reset
  layout forgets them all. No largest size.
- An edge can be grabbed up to 5 % of the window's shorter side beside it
  (`window_edges.gd` `beside`, for every window alike).
- A GM window pulled out of its place by its title floats; dropped at the left or right
  edge of the screen it goes back to the side. The bar between two windows at a side
  shares out the height.
- A new window gets this from `client/game_window.gd` (`keep` for our own panels,
  `popup_kept` for Godot's windows, `keep_popup` for a list under a button); the GM's
  windows get it from `ui_panels.gd`. Never give a window a fixed size or place of its own.
- Nothing may flicker: whoever sizes or places windows does it through `client/settle.gd`, never
  in `_process`; a list is emptied with `remove_child` before `queue_free`; what waits for the
  rules bot leaves the old contents until the answer is there.
- **Contents use the room:** lists, text fields, sliders and pictures get wider with the
  window (`SIZE_EXPAND_FILL`), and at least one list or text box gets higher. A fixed
  `custom_minimum_size` is only for the usual size: hand it to `keep`, so that it gives way.
- **Too narrow or too low: it scrolls**, or can't be made smaller. Nothing is cut off. The title
  (with the buttons in its row) stays where it is while the contents scroll under it.
- No window is see-through. (A theme doesn't pass a CanvasLayer: give a new one its background.)
- `client/tests/windows_check.tscn` drags, sizes and measures them all. A new window needs
  its line there.

## 5. Every control once

- **A setting for the next thing** goes in Tool settings, in the part of the
  tool that uses it. **A setting of an existing thing** goes in Selection.
  **A choice of what to place** goes in the Library. **A view switch** goes on
  the bottom line. Nothing goes in two of them, except what the owner asked for:
  the view switches are in the View menu too, and Show roofs is also in the Roof
  tool's settings.
- A setting several tools use (Brush size, the wall settings, New walls / New
  floors) is one control that shows for each of those tools. Free place is one
  value with a switch in Select's and in Objects' settings.
- A control that does nothing right now is hidden, or greyed out when hiding it
  would make the others jump.
- Every control has a tooltip.
- `client/tests/menu_list.txt` lists every control with its window and when it
  shows. **A control that is not in the list, or does what a listed one does, is
  not finished.** `tools/check_menus.sh` opens the game, goes through every tool,
  window and kind of selection, and fails when a control is missing from the list
  or gone, shows twice, has no tooltip, or a window breaks rule 4. Run it before
  every commit that touches the GM's menus. After a wanted change: `--write`,
  then read the difference in the list before you commit it.

## 6. Hotkeys

**For every hotkey (GM and player):**

- A key has one meaning per mode. If a key does different things for different
  tools, each tool's meaning is written down (see R below).
- No hotkey fires while the focus is in a text field: a LineEdit, a TextEdit, a
  SpinBox, or the line edit inside a SpinBox, F keys and Ctrl+S included (owner,
  2026-12-24). Only Ctrl+Enter, which presses the main button of a box of several
  lines, and Esc, which leaves the field or closes its window, are for typing. The text keys (undo, redo, select
  all, copy, paste, cut) stay with the text field.
- The mouse wheel over a panel never zooms or turns the map, even when the
  panel can't scroll further.
- Shortcuts match the key by the label the user sees in their keyboard layout:
  Ctrl+Z is the key labelled Z on QWERTY, QWERTZ and AZERTY. Keys chosen for
  their place (WASD, arrows, the hotbar digits, E) match by place. Every key
  list (Keys panels, F1 Help, tooltips) shows the user's own labels.
- Any text that names a key (help, tooltips, window titles, status lines) is
  built from the action registry (`InputActions.fmt`, `bind_text` or
  `key_text` in `client/input_actions.gd`), never typed in, so it follows
  rebinding (Settings > Controls) and the keyboard layout.

**GM:**

- Every GM hotkey checks the current mode (Scene or Play) before acting.
- Tab never fires while a text field has focus.
- N works in Play mode only. T is Turn-based on/off in Play mode and, in
  Scene mode (Select), switches the gizmo between the object's own axes (at first:
  along its length, width and height) and the world's.
- R in Select: rotate the selection. R with a placing tool: rotate the next item to
  be placed. Both turn 90°; Shift+R turns the other way. Ctrl+wheel turns 15°
  (Objects: the one in hand, never what is under the mouse; Select: picked objects,
  lights and sounds; what is built turns in steps of 90°, with R or the gizmo).
- Ctrl+A selects everything on the build level. Ctrl+C copies the selection to
  a clipboard kept for the session; Ctrl+V pastes it at the mouse on the build
  level; Ctrl+D duplicates it one square toward the screen's bottom right. All
  three leave the tool on Select with the copy picked. Doors, windows and wall
  paints go with their whole walls; copies get new groups and numbered names.
- Delete and Backspace both delete the selection, in both modes.
- Esc does the first of these that applies, then stops:
  1. Cancel the current action (for example a room outline being drawn, or a
     stamp being placed).
  2. Switch the tool back to Select.
  3. Clear the selection.
  4. Close the top popup.

  If none applies, Esc does nothing.

- The right mouse button never moves the camera, in either mode (decision
  D3). Middle-drag orbits in both modes.
- Camera keys are ignored while Ctrl is held, so Ctrl+S/D/A work.

**Player:**

- The mouse is captured on entering the world (decision D4). Holding Alt frees
  it while held; Tab as a toggle is an option in Settings.
- Esc does the first of these that applies, then stops:
  1. Close the top open window (Edit HUD, the tab Look, handouts, chat and dice, Characters, Character
     window, macro editor, sheet import).
  2. Clear the target. (A left click on nothing does the same.)
  3. Open the Game menu, which frees the cursor.
- The Game menu lists every window a player can open, with its key as it is set
  now beside it, so nobody has to know the keys. A click does what the key does.
  What can't open just now is grey, and its tooltip says why. A new player window
  needs its row in `settings.gd WINDOWS` and its line in `main.gd _toggle_window`.
- The screen stays empty but for the pieces of `client/hud.gd`: nothing docks
  there, windows open only when the player asks. Everything that shows all the
  time is such a piece, so the player can move, resize and hide it (Edit HUD).
  Only the question for a roll can't be hidden: the game waits for it.
- No map, and no health but the character's own.
- What the pieces hold, where they are at first and how they look comes from
  the game system's rules module, never from the core.
- F4, only while the GM plays a character (Play as): back to the GM view.
  The same as the Return to GM button on the screen.

## 7. Undo

- In Scene mode, Ctrl+Z (undo) and Ctrl+Y or Ctrl+Shift+Z (redo) are the only
  undo and redo keys.
- Undo buttons live only in the Edit menu. No window has or keeps its own undo
  (the attack log's "Undo the picked attack" gives hit points back; that is not
  a scene change).
- Every undo step carries an action label ("Undo Move 3 objects").
- There is no undo in Play mode for now (decision D6). Ctrl+Z and Ctrl+Y do
  nothing there, and the Undo/Redo menu items are disabled with a tooltip:
  "No undo in Play mode".

## 8. Hotkey table

The target key map, from `docs/standards-audit.md` §2 with decisions D1-D7
applied. New keys use exactly these meanings; a key not listed here needs a
row added before it is used. All keys become named, rebindable actions in one
registry (audit job J1); Alt actions must be rebindable because some Linux
window managers take Alt. While Alt is held in Scene mode the game holds the pointer
(`dm_mode.gd holds_mouse`), so those desktops leave Alt+click to it.

**Global**

| Key | Action |
|---|---|
| F1 | Help / keys overlay |
| Esc | GM: cancel, then Select, then deselect, then close popup. Player: close window, then clear the target, then Game menu |
| Ctrl+Z / Ctrl+Y, Ctrl+Shift+Z | Undo / Redo (Scene mode only; disabled in Play mode, D6) |
| F2 | Cycle graphics quality (also in Settings) |
| Arrows, Home / End, Enter, Space, Esc | Only in the Browse window: go through the pictures, use the one shown large, open / close it large, back (then close) |
| Ctrl+Enter | In a box of several lines: press its panel's main button (Enter adds a line) |

**GM, both modes**

| Key | Action |
|---|---|
| Tab | Scene / Play |
| WASD / arrows, Shift | Pan, fast pan (ignored while Ctrl is held) |
| Q / E | Rotate camera 45° |
| Middle-drag | Orbit around what is picked, if it is on the screen, else around what was clicked, at its own height (right button never moves the camera, D3) |
| Wheel | Zoom toward cursor |
| F / Home | Frame selection (nothing picked: all that is built) / reset view |
| Shift+Home | Go to what is built |
| B | Ping: everybody in the scene sees the spot under the mouse (players too; they also middle click) |
| U | Measure tool on / off (players too) |
| Del / Backspace | Delete selection |
| R / Shift+R | Rotate +90° / -90° (same direction everywhere) |
| Ctrl+A, Ctrl+D, Ctrl+C, Ctrl+V | Select all on the build level, duplicate (one square toward the screen's bottom right), copy, paste at the mouse on the build level (session clipboard). Play mode: Ctrl+A selects the enemies on this level, Ctrl+D duplicates the selected enemy; Ctrl+C / Ctrl+V are Scene mode only until J8 |
| Ctrl+G / Ctrl+Shift+G | Group / Ungroup |
| Ctrl+F | Focus Library search |
| Ctrl+N / Ctrl+O / Ctrl+S / Ctrl+Shift+S | New / Open / Save / Save as |

**GM, Scene mode only**

| Key | Action |
|---|---|
| 1 / 2 / 3 | Select / the placing tool used last / Surfaces |
| Left click / drag | Use tool; ground-drag moves the selection; Select: the gizmo's arrows and squares move whatever is picked, its rings turn it (D7) |
| Right click | Remove (placing tools), copy texture (Surfaces), deselect (Select) |
| Alt (hold) | No snapping |
| Alt+click (Surfaces) | Fill whole wall |
| PgUp / PgDn | Build level up / down |
| Shift+PgUp / Shift+PgDn | Move selection one level |
| Shift+wheel / Ctrl+wheel | Resize object or sticker / rotate 15° |
| Enter | Finish polygon |
| G | Objects and Select: Free place on / off (else lock to the surface) |
| T | Select: gizmo on the object's own axes / the world's |
| [ / ] | Objects: lower / raise (Free place) |

**GM, Play mode only**

| Key | Action |
|---|---|
| Right click | Move to ground / attack player (click only, no drag) |
| T / N | Turn-based on/off / Next turn |
| Left button held still | Ping (Select and Measure) |
| F4 | Return from Play as |

**Player**

| Key | Action |
|---|---|
| WASD; arrows | Move; arrows mirror WASD (setting: arrows turn) |
| Mouse | Look (captured by default, D4) |
| Alt (hold) / Tab | Free cursor while held / toggle (Tab is a Settings option) |
| Left click | Target whoever is at the crosshair; on anything: its window, with what can be done with it |
| E | Use / take |
| Wheel | The next thing in reach, when there are several |
| 1-0 | Hotkey slots (more slots get their keys in Settings > Controls) |
| C / V / M | Character window / its tab Look / Macros |
| T / N | Chat and dice / Handouts |
| L | Take the torch in the hand / put it away |
| P | Put your torch down where you look; on an item of your own there: move it (gizmo), again: done |
| O | Travel scene: the party sets off (if the GM lets players) |
| Q | Animations of your own character (wave, bow, sit ...) |
| R, F, G, H, J, K | The choices of a roll that waits for an answer |
| X / Shift+X | Your next / previous character (in a fight: the one whose turn it is) |
| Enter / Shift+Backspace | End turn / Reset turn |
| F4 | Return to GM (Play as) |

## How to add a new control

0. **Standards:** read the element's section in `docs/standards-audit.md`
   and build to its Convention and Target (rule 0).
1. **Mode:** decide whether it belongs to Scene or Play (rule 2).
2. **Place:** next thing, existing thing, choice, view switch or whole scene?
   That decides the window or bar (rules 3-5). Look in
   `client/tests/menu_list.txt` first: if something there does the same, change
   that instead.
3. **Name:** give it one label and an id that says the same thing. Check that
   no other control already uses that name. Do not use "Build".
4. **Tool:** a new tool is a row in `dm_frame.gd` TOOLS plus its part in
   `tool_parts` (or `dm_builder.gd` parts). Give it a tooltip and a help text.
5. **Check:** run `tools/check_menus.sh`, then `--write`, and read what changed
   in the list. A list, text field, slider or picture: also `windows_check.tscn`.
6. **Hotkey:** if it has one, it must match the hotkey table (rule 8), or get
   a new row there first. Check the mode, and check that no text field has
   focus. Add it to the hotkey help.
7. **Undo:** if it changes the scene, push the change, with an action label,
   onto the shared undo stack. Play
   mode has no undo (D6).
8. **No duplicates:** do not add another Save or Show-to-players action. Those
   live only in the File menu.
9. **No hard-coding:** nothing specific to one game system, and no generated
   art or sound.
10. **Docs:** update the help texts and `docs/map.md` if a UI file gains or
    loses a job.
11. **Test:** try it in both modes, while typing in a text field, and with Esc.
