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
  the code id say the same thing: the panel titled "Light & Sound" has the id
  `dm.light_sound`, the "Walls" tool has the id `walls`.
- The word "Build" is retired. It is not used for any label, id, tool, cursor,
  mode or help text.
- The two GM modes are named "Scene" and "Play".
- The cursor that puts things into the world is named "Place".
- When something is renamed, its label, id and every help text change together.

## 2. Two modes, each with its own content

- **Scene mode** holds the world: structure, textures, objects, light and
  sound, the generator, sky and time, and the authored markers saved with the
  scene: triggers, checkpoints and spawns (decision D2).
- **Play mode** holds what happens in the world: characters, enemies, Foundry
  content and turns.
- Only two panels appear in both modes: **Main** and **Keys**. Everything else
  belongs to exactly one mode and is hidden in the other.

## 3. Top bar

The top bar is always visible to the GM. It contains:

- The **mode switch**: Scene / Play.
- In Scene mode only, the **cursors**: Select / Place / Paint.
- In Scene mode only, the **level controls**: ▼ / ▲ (one storey down / up, the
  same as PgDn / PgUp), a chip "Level n · +h m", and a **Hide above** toggle
  (nowhere else).
- The **File menu**: New (Ctrl+N), Open... (Ctrl+O), Save (Ctrl+S), Save as...
  (Ctrl+Shift+S), Show to players. Open... lists the saved scenes with a
  search and a badge on the scene shown to players; its Delete button asks
  first and refuses the scene shown to players (deleting happens only there).
  Save, and Show to players, on a scene that was never saved ask for a name
  first (Save as...). Save as... asks before replacing a saved scene.
- The **Edit menu**: Undo / Redo (named after the step, e.g. "Undo Move"),
  Copy, Paste (at the middle of the view), Duplicate, Delete, Select all,
  Group, Ungroup, Attach, Detach, Settings... Play mode greys out Undo, Redo,
  Copy, Paste, Group, Ungroup, Attach and Detach.
- The **View menu**: Panels..., Top dock, Bottom dock, Reset layout, Show
  light/sound icons, Show fog to me.
- The **Help menu**: Keys (F1).
- The **title**: the scene being edited, "*" in front with unsaved changes,
  "Untitled" until it is saved. New, Open, the banner's Go to, closing the
  window and Leave game ask Save / Don't save / Cancel first.
- The **status chip**: "Editing: tavern  •  Players see: crypt" ("no scene"
  when nothing is shown). Amber with a **Show** button when the two differ.
- In Play mode on a scene the players aren't on, a **banner** under the bar:
  "Players are on crypt. Creatures here are read-only." with **Show this
  scene** and **Go to crypt** (nothing shown: "Show a scene to the players
  first.").

There is exactly one Save action and exactly one Show-to-players action in the
whole UI, and both are in the File menu. The chip's Show and the banner's Show
this scene are shortcuts that run that same File > Show to players, and the
Retry button of the Save failed / Show failed dialog runs the action that
failed again. No other
control saves or shows the scene: no panel button, and not pressing Enter in a
name field.

## 4. Panels, grouped by noun

Each panel is named after the thing it works on.

**Scene mode panels**

| Panel | Contents |
|---|---|
| Structure | Room, Walls, Doors/Windows, Stairs, Roof, Floor, Terrain and their settings (including floor mode and brush size); the looks of new walls and new floors; one wall type choice (Plain, Rough, Village kit), for new walls or the picked ones; section type of picked walls; build height. Only the settings of the tool in use show |
| Paint | One texture list with tags, and two tools: Surfaces (one texture for whatever is clicked: wall, floor, roof or object; paint reach; painting what Select picked, whole or one wall face) and Stickers (pictures on top of any surface). Only the settings of the tool in use show |
| Objects | The object list with tags; the look of new objects; clutter and effects (including the effect list) |
| Light & Sound | Lights and sounds |
| Scene Mix | The music and ambience saved with the scene, which start when it is shown; Listen (only the GM hears it) |
| Generator | The scene generator; "Edit..." beside Clutter style opens the Clutter window (clutter lists, clutter styles) |
| World | Skybox, time of day and fog |
| Triggers | Triggers, checkpoints, spawns (moved from Play mode, D2) |

**Play mode panels**

| Panel | Contents |
|---|---|
| Enemies | Enemies; one button per attack and ability of the selected character or creature (then click its targets, Shift for several, Esc cancels; tests roll at once); Play as (the selected enemy, or a player character clicked on the map); Delete (the selection, or a disconnected player's clicked character) |
| Content | Foundry content |
| Turns | Start, end, next turn; everyone in the scene with an In / Out button (who is in the fight, in turn order), Add / Take out selected; how initiative is rolled |
| Music & Ambience | What everybody hears now: play, stop, volume, loop; the sounds of Foundry's playlists; music or ambience from this computer |

**Both modes**

| Panel | Contents |
|---|---|
| Main | Group, Ungroup, Delete, and buttons that open panels |
| Keys | Shared between modes |

## 5. Tools open their own panel

- Picking a tool activates it at once (Place is implied; Select is just another
  tool) and opens that tool's settings in window 1 of the GM window slots
  (later: the Inspector, audit §1.5).
- A setting lives in the panel of the tool that uses it. It is placed there
  when the UI is built and is never moved to another panel while the game runs.
- A setting that tools in several panels share (Brush size: Structure, Objects,
  Triggers) gets its own control in each of those panels; all of them show and
  set one shared value.
- Every panel shown in a window slot can be closed.
- F1 is Help: it shows the keys overlay for the current mode, for GM and
  player (decision D1).
- Panel management (which panels go in which dock or window slot, reset
  layout, show light/sound icons) lives in the View menu, not on F1.

## 6. Hotkeys

**For every hotkey (GM and player):**

- A key has one meaning per mode. If a key does different things for different
  cursors, each cursor's meaning is written down (see R below).
- No hotkey fires while the focus is in a text field: a LineEdit, a TextEdit, a
  SpinBox, or the line edit inside a SpinBox. Exceptions: New, Open, Save and
  Save as (Ctrl+N/O/S/Shift+S), F1, F2 and F4 still work, and Ctrl+Enter presses
  the main button of a box of several lines. The text keys (undo, redo, select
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
  Scene mode (Select), switches the gizmo between the object's own axes and
  the world's.
- R in Select: rotate the selection. R in Place: rotate the next item to be
  placed. Both turn 90°; Shift+R turns the other way. Ctrl+wheel turns 15°
  (Place: the object under the mouse or the next one; Select: picked objects,
  lights and sounds; rooms, walls and stairs turn only with R).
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
  1. Close the top open window (look editor, Characters, character sheet,
     macro editor, sheet import).
  2. Open the Game menu, which frees the cursor.
- F4, only while the GM plays a character (Play as): back to the GM view.
  The same as the Return to GM button in the Character panel.

## 7. Undo

- In Scene mode, Ctrl+Z (undo) and Ctrl+Y or Ctrl+Shift+Z (redo) are the only
  undo and redo keys.
- Every Undo button in a Scene panel calls the same undo stack as Ctrl+Z. No
  panel keeps its own separate undo.
- Every undo step carries an action label ("Undo Move 3 objects").
- There is no undo in Play mode for now (decision D6). Ctrl+Z and Ctrl+Y do
  nothing there, and the Undo/Redo menu items are disabled with a tooltip:
  "No undo in Play mode".

## 8. Hotkey table

The target key map, from `docs/standards-audit.md` §2 with decisions D1-D7
applied. New keys use exactly these meanings; a key not listed here needs a
row added before it is used. All keys become named, rebindable actions in one
registry (audit job J1); Alt actions must be rebindable because some Linux
window managers take Alt.

**Global**

| Key | Action |
|---|---|
| F1 | Help / keys overlay |
| Esc | GM: cancel, then Select, then deselect, then close popup. Player: close window, then Game menu |
| Ctrl+Z / Ctrl+Y, Ctrl+Shift+Z | Undo / Redo (Scene mode only; disabled in Play mode, D6) |
| F2 | Cycle graphics quality (also in Settings) |
| Ctrl+Enter | In a box of several lines: press its panel's main button (Enter adds a line) |

**GM, both modes**

| Key | Action |
|---|---|
| Tab | Scene / Play |
| WASD / arrows, Shift | Pan, fast pan (ignored while Ctrl is held) |
| Q / E | Rotate camera 45° |
| Middle-drag | Orbit (right button never moves the camera, D3) |
| Wheel | Zoom toward cursor |
| F / Home | Frame selection / reset view |
| Del / Backspace | Delete selection |
| R / Shift+R | Rotate +90° / -90° (same direction everywhere) |
| Ctrl+A, Ctrl+D, Ctrl+C, Ctrl+V | Select all on the build level, duplicate (one square toward the screen's bottom right), copy, paste at the mouse on the build level (session clipboard). Play mode: Ctrl+A selects the enemies on this level, Ctrl+D duplicates the selected enemy; Ctrl+C / Ctrl+V are Scene mode only until J8 |
| Ctrl+G / Ctrl+Shift+G | Group / Ungroup |
| Ctrl+F | Focus Library search |
| Ctrl+N / Ctrl+O / Ctrl+S / Ctrl+Shift+S | New / Open / Save / Save as |

**GM, Scene mode only**

| Key | Action |
|---|---|
| 1 / 2 / 3 | Select / Place / Paint |
| Left click / drag | Use tool; ground-drag moves the selection; Select: the gizmo's arrows and squares move picked objects, lights and sounds, its rings turn them (D7) |
| Right click | Remove (Place), copy texture (Paint), deselect (Select) |
| Alt (hold) | No snapping |
| Alt+click (Paint) | Fill whole wall |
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
| F4 | Return from Play as |

**Player**

| Key | Action |
|---|---|
| WASD; arrows | Move; arrows mirror WASD (setting: arrows turn) |
| Mouse | Look (captured by default, D4) |
| Alt (hold) / Tab | Free cursor while held / toggle (Tab is a Settings option) |
| Left click | Attack at crosshair |
| E | Use / take |
| 1-0 | Hotbar |
| C / V / M | Sheet / Appearance / Macros |
| Enter / Shift+Backspace | End turn / Reset turn |
| F4 | Return to GM (Play as) |

## How to add a new control

0. **Standards:** read the element's section in `docs/standards-audit.md`
   and build to its Convention and Target (rule 0).
1. **Mode:** decide whether it belongs to Scene or Play (rule 2). Only Main
   and Keys are in both modes.
2. **Panel:** find the panel whose noun it works on (rule 4). If it is a
   setting for a tool, it goes in that tool's panel (rule 5).
3. **Name:** give it one label and an id that says the same thing. Check that
   no other control already uses that name. Do not use "Build".
4. **Placement:** create it in the owning panel's build code. Never move it to
   another panel at runtime.
5. **Tool:** if it is a tool, picking it must open its panel in window 1.
6. **Hotkey:** if it has one, it must match the hotkey table (rule 8), or get
   a new row there first. Check the mode, and check that no text field has
   focus. Add it to the hotkey help.
7. **Undo:** if it changes the scene, push the change, with an action label,
   onto the shared undo stack. An Undo button must call that same stack. Play
   mode has no undo (D6).
8. **No duplicates:** do not add another Save or Show-to-players action. Those
   live only in the File menu.
9. **No hard-coding:** nothing specific to one game system, and no generated
   art or sound.
10. **Docs:** update the help texts and `docs/map.md` if a UI file gains or
    loses a job.
11. **Test:** try it in both modes, while typing in a text field, and with Esc.
