# GM menu redesign (2026-12-22, approved by the owner and built the same day)

Picture: `menu-redesign.png`. No function was removed. The rules are in `ui-rules.md`; this page keeps why each control moved. "Today" is what it was before.

## The layout

- **Tool strip (left edge):** every tool by name, one click away, always visible.
- **Tool settings window:** only the settings of the tool in use.
- **Library window:** one list with tags. Scene: textures, stickers and objects; picking one switches to its tool. Play: creatures and items.
- **Selection window:** the only place to change something that already exists.
- **Up to four windows, and the GM picks all four.** A click never replaces a window. If no window is free, the new one floats.
- **Bottom line:** messages on the left (always visible), everything about the GM's own view on the right.
- Paint (b701a75) and Structure already show only the tool in use. That stays; their tool buttons move to the strip, their settings to Tool settings and their list to the Library.

## What happens to every control

| Today | Problem | Proposal |
|---|---|---|
| Main: Group, Ungroup, Delete, Attach, Detach | Same as Edit menu | Main goes. Edit menu keeps them; Selection has buttons for what is picked |
| Main: buttons that open panels | Same as window titles and Panels... | "Windows" at the bottom of the strip |
| Main: message line; Enemies: message line | The only places messages show; closed panel = no feedback | Bottom line |
| Top bar: Select / Place / Paint | "Place" silently uses the last tool | The strip shows the exact tool; keys 1 / 2 / 3 stay |
| Show: File menu, chip, Play banner | Two visible at once in Play | One button in the top bar, only when the players are elsewhere; File keeps its entry |
| Level, Hide above, Ignore surfaces, light/sound icons, fog to me, Show roofs to me, Preview what players see | Spread over top bar, View menu, Structure and Light & Sound | All on the bottom line |
| Panels... window, Keys panel | Same as window titles, View menu and F1 | Panels... goes (Show all / Hide all move to View). Keys stays pickable as a window |
| Structure: tools and their settings | Was 1421 px tall with every tool's settings at once; being fixed now | Strip + Tool settings |
| Structure: wall type, light, sound, open / close door, "with Select" settings | Do nothing without a pick, and repeat Selection | Selection only |
| Structure and Objects: Free place, Object axes | Twice | Tool settings of Select and of Objects, one shared value |
| Paint: list, Surfaces, Stickers | Fine | Strip + Tool settings + Library |
| Paint: Paint it, Back to plain wall, six wall face buttons | Do nothing without a pick | Selection, for picked walls |
| Objects: Effect list | Shown for the Objects tool too | Tool settings of Effects |
| Objects: Size, Mount, Texture, Scatter, Brush size, Blocks movement | Shown for Effects too; Brush size works only with Scatter | Tool settings of Objects; Brush size only with Scatter on |
| Objects: Name | Names the last object; does nothing without one | Selection |
| Light & Sound: next light, next sound | Both always shown; "Follows" is a list for one and typed text for the other | One tool each; both a list |
| Light & Sound: Lighting on, Base light | Belong to the whole scene | World |
| World: Hour, fog settings | Hour does nothing without its tick; fog settings show while fog is off | Show only when switched on |
| Scene Mix / Music & Ambience | Same sound list twice | One "Music" window: the scene's mix in Scene mode, what plays now in Play mode |
| Generator: 11 sliders for every kind | Some don't apply to the chosen kind | Only those that apply, named for that kind |
| Generator: floor, wall, grass, path textures | Plain drop-down lists | The Library list |
| Generator: Undo; "Save it afterwards" | Same as Ctrl+Z; text is out of date | Undo stays in Edit; text corrected |
| Generator: Clutter "Edit..." | Fine | Stays |
| Triggers: three tools | Shown in Play, although moving them to Scene was decided (D2) | Strip, Scene mode: "Markers" |
| Triggers: list, name, script, checks | Name and script also in Selection | Tool settings of Trigger zone; Selection edits a picked one |
| Enemies: kinds, New NPC (twice), Content > Creatures | Three ways to add a creature | One: Library, Creatures, with "New creature..." |
| Enemies: Generate N | Kind hides at the end of a list | Creature tool: one by one, or a number at random |
| Enemies: Attack, abilities, Use now, Morale, Reaction, Play as, Give to player | Shown, or silent, without a pick | Selection, only with a creature or character picked |
| Enemies: HP, height, body, model | Also in Selection | Selection only |
| Enemies: Deselect | Same as Esc | Edit menu |
| Enemies: Remove all | Next to everyday buttons | Edit menu, still asks |
| Enemies: attack log, undo attack | Far from the turns | Combat |
| Content: Give, Looks like, Lay in the scene, Pick up | Always shown | Tool settings of the Item tool |
| Content: New item form | Always open | "New item..." in the Library |
| Turns | Fine | Combat (turns + attack log) |
| Questions waiting for rolls, Settings, character editor, tag editor, Clutter window | Fine | Stay as they are |

## Why it got messy again

1. The last overhaul stopped halfway: the tool strip, the merge of the three creature lists and moving the triggers (jobs J7, J8, J15) were never built.
2. The Selection window was added, but the older controls doing the same were left in place.
3. New features were added to whichever panel was closest. The rules are only text, and some of them allow doubles.

## Keeping it clean

**Rule:** every control is entered once in one list, with its mode, its tool or window, and what it needs to work. A new control that is not in the list, or does what a listed one does, is not finished.

**Automatic check**, run before every commit that touches the menus. It opens the game without a window, goes through every mode and tool, and fails when:

- a control is not in the list, or two do the same thing;
- a setting shows for a tool that doesn't use it;
- a button that needs a selection can be pressed without one;
- a control has no explanation when you point at it;
- a window covers the top bar or needs sideways scrolling at 1280 x 720.

A trial script already walked through all the building and playing panels this way. The check is `tools/check_menus.sh`.

## Compared with

- The Sims 4 (wiki): a tool menu plus one catalogue, sorted by room or by function.
- Godot (official guide): an Inspector for the selected thing and a toolbar that changes with it.
- TaleSpire and Dungeon Alchemist: the pages found don't describe their panels well enough to rely on.

## Checked and not checked

- The controls were listed from the code, and the panels photographed in a copy without Foundry, before the current Structure rework landed. That part must be checked again before building.
- The strip has 25 rows. On a 720-pixel-high screen it uses two columns.
