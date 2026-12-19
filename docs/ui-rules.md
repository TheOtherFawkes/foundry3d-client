# GM UI rules

These rules decide where every GM control lives, what it is called, and how
keys behave. Any change to the GM menus must follow them. Rule 6 also covers
the player screen.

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
  sound, the generator, sky and time.
- **Play mode** holds what happens in the world: characters, enemies, Foundry
  content, triggers, checkpoints, spawns and turns.
- Only two panels appear in both modes: **Main** and **Keys**. Everything else
  belongs to exactly one mode and is hidden in the other.

## 3. Top bar

The top bar is always visible to the GM. It contains:

- The **mode switch**: Scene / Play.
- In Scene mode only, the **cursors**: Select / Place / Paint.
- The **File menu**: New scene, Save scene, Load scene, Delete scene, Show to
  players. Delete scene asks first and refuses the scene shown to players.

There is exactly one Save action and exactly one Show-to-players action in the
whole UI, and both are in the File menu. No other control saves or shows the
scene: no panel button, and not pressing Enter in a name field.

## 4. Panels, grouped by noun

Each panel is named after the thing it works on.

**Scene mode panels**

| Panel | Contents |
|---|---|
| Structure | Room, Walls, Doors/Windows, Stairs, Roof, Floor, Terrain and their settings (including floor mode and brush size); wall type; build height |
| Paint | All wall, floor and object textures; wall styles; wall faces; paint reach |
| Objects | Clutter and effects (including the effect list) |
| Light & Sound | Lights and sounds |
| Generator | The scene generator |
| World | Skybox and time of day |

**Play mode panels**

| Panel | Contents |
|---|---|
| Enemies | Enemies; Play as (the selected enemy, or a player character clicked on the map) |
| Content | Foundry content |
| Triggers | Triggers, checkpoints, spawns |
| Turns | Turn order |

**Both modes**

| Panel | Contents |
|---|---|
| Main | Group, Ungroup, Delete, and buttons that open panels |
| Keys | Shared between modes |

## 5. Tools open their own panel

- Picking a tool opens that tool's panel in window 1 of the GM window slots.
- A setting lives in the panel of the tool that uses it. It is placed there
  when the UI is built and is never moved to another panel while the game runs.
- A setting that tools in several panels share (Brush size: Structure, Objects,
  Triggers) gets its own control in each of those panels; all of them show and
  set one shared value.
- Every panel shown in a window slot can be closed.
- F1 for the GM lists which panels can be put in each window slot.

## 6. Hotkeys

**For every hotkey (GM and player):**

- A key has one meaning per mode. If a key does different things for different
  cursors, each cursor's meaning is written down (see R below).
- No hotkey fires while the focus is in a text field: a LineEdit, a TextEdit, a
  SpinBox, or the line edit inside a SpinBox.

**GM:**

- Every GM hotkey checks the current mode (Scene or Play) before acting.
- Tab never fires while a text field has focus.
- T and N work in Play mode only.
- R in Select: rotate the selection. R in Place: rotate the next item to be
  placed.
- Delete and Backspace both delete the selection, in both modes.
- Esc does the first of these that applies, then stops:
  1. Cancel the current action (for example a room outline being drawn, or a
     stamp being placed).
  2. Switch the tool back to Select.
  3. Clear the selection.
  4. Close the top popup.

  If none applies, Esc does nothing.

**Player:**

- Esc does the first of these that applies, then stops:
  1. Close the top open window (look editor, character sheet, macro editor,
     sheet import).
  2. Release the captured mouse.
- F4, only while the GM plays a character (Play as): back to the GM view.
  The same as the Return to GM button in the Character panel.

## 7. Undo

- In Scene mode, Ctrl+Z (undo) and Ctrl+Y (redo) are the only undo and redo
  keys.
- Every Undo button in a Scene panel calls the same undo stack as Ctrl+Z. No
  panel keeps its own separate undo.
- This rulebook sets no rule for undo in Play mode yet.

## How to add a new control

1. **Mode:** decide whether it belongs to Scene or Play. Only Main and Keys
   are in both modes.
2. **Panel:** find the panel whose noun it works on (rule 4). If it is a
   setting for a tool, it goes in that tool's panel (rule 5).
3. **Name:** give it one label and an id that says the same thing. Check that
   no other control already uses that name. Do not use "Build".
4. **Placement:** create it in the owning panel's build code. Never move it to
   another panel at runtime.
5. **Tool:** if it is a tool, picking it must open its panel in window 1.
6. **Hotkey:** if it has one, make sure the key has no other meaning in that
   mode. Check the mode, and check that no text field has focus. Add it to the
   hotkey help.
7. **Undo:** if it changes the scene, push the change onto the shared undo
   stack. An Undo button must call that same stack.
8. **No duplicates:** do not add another Save or Show-to-players action. Those
   live only in the File menu.
9. **No hard-coding:** nothing specific to one game system, and no generated
   art or sound.
10. **Docs:** update the help texts and `docs/map.md` if a UI file gains or
    loses a job.
11. **Test:** try it in both modes, while typing in a text field, and with Esc.
