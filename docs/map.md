# UI map

Where each part of the game's UI is built. The rules for the GM menus are in
`docs/ui-rules.md`.

## Shared

- `client/ui_panels.gd`: the panel manager. Docks (left, right, optional top
  and bottom), floating panels, the F1 menu, the saved layout
  (`user://ui/layout.json`), and the GM's four side windows (window 1 follows
  what the GM is doing, windows 2-4 are picked; the x closes a window).

## Player

- `client/main.gd`: the launch screens (server, role, user), the player's own
  panels (Character, Messages, Keys), mouse-look and the player's hotkeys.
  Creates the DM layer for a GM. Play as: the GM plays a token in first person
  with the player screen (Return to GM button, F4).
- `client/sheet.gd`: the character sheet (C) and the hotbar.
- `client/sheet_import.gd`: the Import sheet window (PDF or JSON).
- `client/char_creator.gd`: the Characters window (Characters... button in the
  Character panel): play another of your characters or make a new one.
- `client/macro_editor.gd`: the macro editor (M).
- `client/look_editor.gd`: the character editor (V). Parts tab: Body (Classic KayKit or a modular base from `client/modular_chars.gd`), Start from (outfits), one row per slot, Extras tick boxes.

## GM

- `client/dm_mode.gd`: the DM layer. Top bar (Scene / Play, Select / Place /
  Paint, File menu, scene name, saved scenes), Main panel, Paint panel,
  Objects panel, Enemies (with Play as), Triggers, Turns and Keys panels; the
  GM hotkeys and the scene's undo stack. suspend()/resume() keep the GM view
  as it was while the GM plays a character.
- `client/dm_builder.gd`: the Structure panel (Room, Walls, Doors / Windows,
  Stairs, Roof, Floor, Terrain and their settings, wall type), the wall faces
  section of the Paint panel, and the World panel (skybox, time of day).
- `client/dm_fx.gd`: the Light & Sound panel.
- `client/dm_generator.gd`: the Generator panel.
- `client/dm_content.gd`: the Content panel (the game system's items and
  creatures from Foundry; New item).
- `client/dm_npc.gd`: the New NPC dialog (Main in Play mode, and the Enemies
  panel).
- `client/asset_upload.gd`: the "From my computer..." uploads of pictures and
  sounds.
