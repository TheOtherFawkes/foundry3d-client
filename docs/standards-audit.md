docs/standards-audit.md: UI standards audit and rebuild spec

Date: 2026-12-19. Scope: every user-facing element of the Godot client (client/) and the parts of the rules bot (rules-bot/) that users see.
Method: Every "Current" line comes from read-only script output and is cited as file:line. Every "Convention" line cites a reference source. ⚠ marks something not yet verified (see Appendix A).
Priority: P1 = broken or confusing. P2 = works but unfamiliar to users of the reference tools. P3 = polish.

0. Top findings
#	Finding	Where	P
1	Picking a Structure/Objects tool while the cursor is Select only remembers the tool and opens its panel. The tool does nothing until the GM also presses Place.	dm_mode.gd:675-699	P1
2	The right mouse button means "remove" in Scene mode but "orbit camera / give orders" in Play mode. The orbit button changes between modes.	dm_mode.gd:1362-1387, Keys text 841-856	P1
3	There are three separate ways to create a creature, in three panels: Enemies, the New NPC dialog, and Content > Creatures.	dm_mode.gd:1407-1517, dm_npc.gd, dm_content.gd	P1
4	Every hotkey is a hard-coded physical_keycode. project.godot has no input actions. Nothing can be rebound, and the only setting is graphics quality.	scan 1, main.gd:322-331	P1
5	Play mode on a scene that isn't shown to players blocks enemy editing. The only explanation is a status-line message.	dm_mode.gd:1580-1583, 1709	P1
6	The game system (Mörk Borg) is hard-coded in the client and the bot. This contradicts your ui-rules rule 9.	main.gd:42, sheet.gd:15, sheet_import.gd:15, bot.js:154-155	P2
7	Passwords are stored in plain text in user://launch.cfg. Saving is disclosed, but there is no opt-out.	main.gd:640-644, label 397	P2
1. Element audit
1.1 Launch, login, join

Current. There are three screens:

Join as GM / Join as Player, plus a Graphics choice (Low/Medium/High) (main.gd:351-361).
Foundry server URL, with Connect and Back. The last URL is remembered (368-375, 247, 551).
GM: rules-bot user (a second Gamemaster) and its password, your GM user and password, then "Start bot and join". The two users must differ (382-398, 634). Player: pick or type a user name, enter the password, then Join (407-423).

After joining, the client waits up to 60 s for the bot and re-asks every 6 s (40-41). Passwords are saved in plain text (640-644).

Convention. On Foundry's join page, the user selects their user account, enters a password, and joins the session. On first join, a player sees a configuration screen where they can claim a character the GM has assigned to them. The user account itself is what decides player or GM permissions.

Gap.

The person picks their role instead of the account deciding it.
Joining takes three screens.
There is no "remember me" choice.
There is no step for claiming or choosing a character.

Target.

Connect: URL field with a recent-servers dropdown, then Connect.
Sign in: Foundry user list, password field, and a "Remember password on this computer" tick (off by default), then Join. The role comes from the Foundry user ⚠ (this needs the bot to report the user's role).
GM only, first time per server: rules-bot user and password, remembered afterwards. A progress line reads "Starting rules bot… 12 s" with a Cancel button.
Player: go to the Character screen (§1.22).

Errors appear under the field they relate to. Graphics moves to Settings.

Priority. P2.

1.2 GM camera and controls

Current.

Built in J3 (dm_mode.gd: _orbit_input, _zoom_at, _camera_keys, _frame_selection, _reset_view, _glide_step; settings.gd; dm_builder.gd sel_rect):
Pan: WASD/arrows, relative to the camera's turn. Shift pans 3× faster; pan speed scales with zoom and with Settings > Controls "GM camera pan speed". Ignored while Ctrl is held or a text field has focus.
Zoom: mouse wheel between 4 and 60, toward the ground point under the cursor (toward the screen centre over the sky or far out on the horizon).
Orbit: middle-drag in both modes, with "GM camera turn speed" and "GM camera: invert up/down". Pitch is limited to 0.15–1.55 rad. The right button never moves the camera; in Play mode a right click (moved under 5 px) gives orders on release and a right drag does nothing.
Q / E turn the view to the next 45° mark in a 0.2 s glide. F frames the selection (Scene: the picked things; Play: the selected enemies, else the clicked player) so it fills about half the view, in a 0.25 s glide; with nothing selected a status line says so. Home glides back to the default angle and zoom and keeps the focus point.

Convention.

In Baldur's Gate 3, WASD pans, and Q/E or a held middle button rotates the camera.
Foundry pans with right-drag and zooms with the wheel. Its 3D Canvas module uses left-drag to rotate, right-drag to pan and the wheel to zoom, and every control can be rebound.
In editors, F frames the selection.
A Foundry zoom module describes zooming around the cursor as how many other applications behave.

Gap.

The orbit button changes with the mode.
There is no frame or home key.
Zoom ignores where the cursor is.

Target (both modes).

Middle-drag orbits. The right button never moves the camera.
Q/E rotate 45° per press.
F frames the selection. Home resets the view.
The wheel zooms toward the cursor.
WASD with Shift pans as now. Camera keys are ignored while Ctrl is held, so Ctrl+S/D/A work.
Settings adds pan speed, orbit speed and invert-orbit-Y.

Priority. P1.

1.3 Scene vs Play modes

Current.

Scene and Play are two toggle buttons, and Tab switches between them. Tab is ignored while typing (dm_mode.gd:714-725, 1190-1198).
Scene mode shows the Select/Place/Paint cursors and the Scene panels. Play mode shows Select, New NPC, Enemies, Content, Triggers and Turns (532-549, 821-826).
Players see nothing until File > Show to players (tooltip 714).
Enemy edits only work when the loaded scene is the shown scene (1580-1583, 1709).
Triggers, checkpoints and spawns are Play-mode tools, but they are saved with the scene and use the Scene undo stack (1216, 3178-3179).

Convention.

Tab switching between building and live play is standard in builder games: Paralives uses it for Build Mode and Live Mode, and The Sandbox Game Maker uses it for Play and Editor Modes.
Foundry treats viewing a scene and activating it differently: clicking a scene's name only moves your own view, while activating it pulls the players to it.

Gap. Nothing on screen tells the GM which scene they are editing and which one the players are on.

Target.

Keep Tab and the two names.
Add a status chip to the top bar: "Editing: tavern • Players see: crypt". It turns amber when the two differ and has a one-click Show button.
In Play mode on a scene that isn't shown, show a banner: "Players are on crypt. Creatures here are read-only. [Show this scene] [Go to crypt]".
Decision D2 (Appendix B): whether triggers, checkpoints and spawns belong in Scene mode.

Priority. P1 for the banner and chip. P2 for D2.

Built in J6 (dm_mode.gd _update_chip, _go_to_shown): the chip sits in the top bar after the title, amber with a Show button when the edited and shown scenes differ; the banner sits under the top bar in Play mode. The shown scene comes from the rules bot's scene-shown and once-a-second positions messages.

1.4 Top bar and File menu

Current.

Order: [Scene|Play] | [Select|Place|Paint] (Scene only) | File ▾ | Name [field] | [saved scenes ▾] (dm_mode.gd:704-767).
File contains New scene, Save scene, Load scene, Delete scene, a separator, and Show to players.
Load and Delete act on whatever is picked in the dropdown. Delete asks first (786-801). New and Load only warn about lost changes in their tooltips.
There are no shortcuts. ⚠ I found no unsaved-changes indicator.

Convention.

Map editors use Ctrl+N for a new map and Ctrl+O to open files.
Creative-mode tools use Ctrl+S to save, Ctrl+Shift+S for Save As, and Ctrl+L to load.

Gap.

"Open" is split between a menu item and a separate dropdown.
There is no Save As and no prompt about unsaved changes.

Target.

File ▾: New (Ctrl+N), Open… (Ctrl+O), Save (Ctrl+S), Save as… (Ctrl+Shift+S), separator, Show to players. These are still the only Save and Show actions, so rule 3 holds. Deleting happens only in the Open dialog (Foundry deletes from its directory list, not a menu).
Open… is a dialog: a scene list with search, a badge on the shown scene, and Open/Delete buttons.
The scene name appears as the title with "*" when there are unsaved changes (Godot, VS Code and window-title convention). New, Open and leaving the game prompt Save / Don't save / Cancel.
Add Edit ▾ (Undo/Redo with labels, Copy, Paste, Duplicate, Delete, Select all, Group), View ▾ (panels, docks, reset layout, show lights/sounds icons) and Help ▾ (Keys F1).

Priority. P2.

Built in J6 (dm_mode.gd _build_top_bar, _on_open, _on_save_as, ask_save, _edit_states, _unrecorded_label; main.gd _notification; settings.gd show_fx_icons). The Name field, saved-scenes dropdown and the Panels and Settings buttons left the top bar (Settings is under Edit, Panels under View). The Open dialog also opens on double-click; Enter in Save as saves. Panel tooltips name View > Panels... for the GM and the Panels button for players (ui_panels.gd _grip_tips).

1.5 Panels, docks, window slots, Main panel

Current.

There are left and right docks, plus optional top and bottom docks. Panels can float or be dragged by their grip to dock. The layout is saved to user://ui/layout.json (ui_panels.gd:23).
Default right dock: Messages, Enemies, Content, Generator, Light & Sound, Structure, Paint, Objects, World, Triggers (32-35).
The GM also has four window slots. Window 1 follows the current tool or click; windows 2-4 are picked (56-58).
F1 opens the "UI PANELS" menu (143-187).
The Main panel holds Group, Ungroup and Delete, plus buttons that open other panels (dm_mode.gd:526-549).

Convention.

Foundry has a fixed Scene Controls column on the left: you pick a layer, then a tool.
The Neverwinter Nights toolset keeps a Blueprints palette (bottom-right by default) and a Property panel for the selected object (top-right).
Unity opens its standard windows with Ctrl/Cmd+number shortcuts.

Gap.

Tools are reached through panel buttons instead of a fixed palette.
Panel management lives on F1, which is normally a help key.
Docks and slots are two overlapping layout systems.

Target (Scene mode).

Left: a vertical tool palette with icon and label. Select; then Structure (Room, Walls, Doors/Windows, Stairs, Roof, Floor, Terrain); then Paint; Objects and Effects; Light; Sound; Generator; World.
Right top: an Inspector. It shows tool settings when nothing is selected and the selection's properties when something is. This replaces window 1.
Right bottom: the Library (§1.10) for tools that use assets.
Bottom: a status line with key hints for whatever is under the mouse.

Target (Play mode).

Palette: Select, Place creature, Trigger zone, Checkpoint, Spawn, Attack.
Right: Inspector and the Creatures/Items library.
Top centre: a turn strip.

The Main panel is removed; its actions move to the Edit menu, the Inspector and a right-click context menu. Panel management moves to View ▾. This needs changes to ui-rules 3, 4 and 5 (decision D1).

Priority. P2.

1.6 Selection, gizmos, move, rotate, delete

Current, Scene mode (dm_builder.gd:955-1056, 1175-1199):

Click picks; Shift toggles; dragging on empty space draws a selection box.
Dragging the selection moves it, snapped to 0.5 (0.25 for props). R turns it 90°.
Del/Backspace delete. Esc deselects. Ctrl+G groups and Ctrl+Shift+G ungroups. Right-click clears the selection.
There is no gizmo, no height move, no duplicate/copy/paste and no free placement.
Since J4, holding Alt (was Shift on Walls) turns snapping off for room corners, walls, stairs, objects and moves.

Current, Play mode (dm_mode.gd:1606-1751): click, Shift and box select; drag to move; R; Del.

⚠ Rotation direction: the builder turns by +π/2 (dm_builder.gd:1189) while enemies turn by −π/2 (dm_mode.gd:1613). Check in-game that both turn the same way on screen.

Convention.

Foundry: Shift-click adds or removes selected objects. Delete, Ctrl+C, Ctrl+V and Ctrl+Z work on the canvas. Ctrl/Shift+wheel rotates.
Unity: Ctrl/Cmd+D duplicates and F frames the selection.
The Sims 4: holding Alt places objects off the grid.
Enshrouded: R turns a piece 90° and X toggles snapping.

Target.

Keep click, Shift and box selection.
Add: Ctrl+A select all, Ctrl+D duplicate (offset one cell, new copy selected), Ctrl+C / Ctrl+V (paste at cursor), Shift+R to rotate the other way (same direction everywhere), Ctrl+wheel to rotate 15°, hold Alt for no snapping (replacing Shift on Walls).
Shift+PgUp/PgDn moves the selection one level.
Gizmo: decision D7 (changed 2026-12-21): a move / rotate gizmo in Select for objects, lights and sounds (Godot / Unity style: axis arrows, plane squares, rotation rings; no scale, Shift+wheel resizes). All handles show at once, so no W/E/R tool keys are needed; T switches object / world axes; snapping is on, Alt turns it off. Built on Gizmo3D (MIT, client/addons/gizmo3d). Since 2026-12-23 it is on everything Select picks (walls, rooms, stairs, doors, effects, markers, mixed picks); the ground-drag stays.

Priority. P2.

1.7 Undo

Current.

One stack of whole-scene snapshots, 40 steps deep (dm_mode.gd:3175-3275).
Ctrl+Z undoes. Ctrl+Y or Ctrl+Shift+Z redoes. Cmd works on macOS. Text fields keep their own undo.
The Generator's Undo uses the same stack (dm_generator.gd:348-349).
The stack is active in Scene mode and while a Play marking tool is in use (1216).
Play mode has a separate "Undo selected attack" list (1505-1510).

Convention. The Sims 4 uses Ctrl+Z / Ctrl+Y. Xbox guidelines recommend an Undo for reversible actions.

Gap. Undo in Play mode has no rule (rule 7 says so), and snapshots have no names.

Target.

The Edit menu reads "Undo Move 3 objects" and "Redo …", so each snapshot needs an action label.
For Play mode, either undo GM placements and moves on the server, or disable Ctrl+Z with a tooltip. That is decision D6.

Priority. P3, with D6 at P2.

1.8 Structure tools (room, walls, doors/windows, stairs, roof, floor, terrain)

Current (dm_builder.gd:135-310, 343-406):

Room: Rectangle, Circle or Polygon. Enter or clicking the first corner closes a polygon. Add room or Cut a hole; overlapping rooms merge.
Walls: drag a straight wall; Shift turns snapping off; right-click removes.
Doors/Windows: click a wall. Style applies to new ones; type is Open/Door/Hidden; Locked; a Name for scripts; Open/close now.
Stairs: Straight, Spiral or Ramp, with width and rise.
Roof: Fill or Tile, Autoroof, and "Show roofs to me".
Floor: Tile, Fill walled area, or Fill empty ground.
Terrain: hold left to raise and right to lower; level 0 only.
Levels: "Build at height (m)" plus "Hide what's above".
Wall type: Wall, Opening, Window, Glass, Force field, Phantom or Invisible.
Built in J4: picking a tool (its button, or a panel list that picks it) switches the cursor to Place and starts the tool; 1/2/3 pick Select/Place/Paint; PgUp/PgDn build one storey (wall height; + 0.5 m until 2026-12-23) up or down; holding Alt turns snapping off for room corners, walls, stairs, objects and moves (dm_mode.gd _set_tool, _scene_keys, _prop_snap; dm_builder.gd _snap, step_level).

Convention.

In The Sims 4, B jumps straight to the wall tool.
Dungeon Alchemist automatically creates doorways when rooms connect.
Foundry chains walls while Ctrl is held.
Kenshi uses Page Up / Page Down to move between floors.

Target.

Clicking a tool activates it immediately. Place is implied and Select is just another tool.
1/2/3 switch Select, Place (last tool) and Paint.
PgUp/PgDn change the build level. A chip shows "Level 2 · +6 m" with an eye toggle for Hide above.
Alt turns snapping off.
Live dimensions appear while drawing (P3).

Priority. P1 for activation. P2 for levels.

1.9 Painting and textures

Current.

With the Paint cursor, left-click paints and right-click copies a texture (dm_mode.gd:731-732).
There are wall, floor and object slots with icons (2686-2730), plus search.
Paint reach: One square, Whole wall, Whole room or Whole scene. Ctrl is read when the reach is chosen ⚠ (2888-2893).
Other controls: Apply to what's picked, From my computer…, Scale, Rotate. The wall-faces section needs walls picked with Select first.

Convention. The Sims 4 has an eyedropper tool to copy items and uses Alt to flood-fill a single wall with a pattern.

Target.

Keep right-click for the eyedropper.
Alt+click fills to Whole wall.
Show a hover preview of the area that will be painted ⚠ (check whether one exists).
Wall faces become clickable directly with the Paint cursor.

Priority. P3.

1.10 Object/clutter placement and asset browser

Built 2026-12-22: both lists (objects, textures) now group by editable, nested tags, with search and combining (asset_browser.gd). Large pictures: Browse... (2026-12-24). "Recently used" stands first in every list (2026-12-25). Favourites: a tag of one's own.

Current.

The Objects panel has an Effects tool with an effect list, a search box, and a text-only tree grouped by source pack. "Built-in objects" is open; packs start collapsed (dm_mode.gd:2981-3005). The only set_item_icon call is for textures (2730).
Other controls: Size (Shift+wheel resizes the object under the mouse), Name, Scatter while dragging, Blocks movement.
Place: left-click places, right-click removes, R turns the next object.

Convention.

The NWN toolset has a Blueprints window with a button per category and an expandable tree.
Paralives' build catalogue has a search shortcut (Ctrl+F).
The Sims 4 rotates objects 45° with comma and period, and Shift copies an object when you place it.

Gap. There are no thumbnails, no recently used items and no favourites. The tree is grouped by pack, not by what things are.

Target: Library panel.

Search with Ctrl+F.
Category chips (Furniture, Containers, Light sources, Nature, Effects…) and a pack filter.
A thumbnail grid ⚠ (thumbnails would be rendered once and cached), a Recent row and favourites.
Clicking an item arms Place with a ghost preview. R / Shift+R rotate; Alt places off-grid; Shift+click keeps placing.
Scatter becomes a brush-mode toggle.

Priority. P2.

1.11 Lights and sounds

Current.

Scene lighting: on/off, base light, and "Preview what players see".
Next light: bright and dim radius in squares, colour, darkness, follows.
Next sound: Foundry path or a file from your computer, carries, volume, follows (dm_fx.gd:41-111).
Clicking places; right-click removes the nearest (135-148).
Selecting a light opens Light & Sound (dm_builder.gd:988-989). ⚠ I couldn't confirm whether the panel then edits that light.

Convention. Foundry creates an ambient sound by clicking a point and dragging out its radius. Double-clicking its icon opens its configuration, and you drag the icon to move it.

Target.

Music and ambience (built 2026-12-22). Convention: Foundry plays playlists for everyone, each sound with its own volume and loop, in the Music or Environment channel; each user has a volume per channel; a scene can start a playlist. Mixer modules save several layers as a preset per scene. Ours (since 2026-12-24): one Music window over those same playlists, with playlists on the left and tracks on the right, a volume for everyone per kind, and per scene one playlist for music and one for ambience.
Click-drag sets the radius for both lights and sounds. (Built 2026-12-25.)
Double-click opens the light or sound in the Inspector.
View ▾ gets "Show light/sound icons".

Priority. P2.

1.12 Generators

Current.

Presets: built-in and your own, with Save and Delete.
Kind: Dungeon, Cave, Town or One building, each with its own settings.
Layout number with New layout.
Generate replaces the whole scene; Undo restores it (dm_generator.gd:14-180).
One building follows the mouse as a stamp. R turns it; right-click or Esc stops (dm_mode.gd:3279-3317).

Convention. Dungeon Alchemist lets you choose a theme per room and re-roll it with a randomize button.

Target.

Keep the current design.
Clutter sets are the GM's own data (built 2026-12-22: clutter_editor.gd). Convention: Unreal's foliage palette and Dungeondraft's Scatter tool let you put together the set of assets yourself, by picking several in the library, with a density per asset; sets are saved and reused.
Ask for confirmation before replacing a scene with unsaved changes.
Add "Generate into box" (P3).

Priority. P3.

1.13 Sky and time

Current. The World panel has Sky (Dark, Open sky, Dusk, Night, Overcast or a picture), Time of day (None, Fixed hour, World clock) and Hour (dm_builder.gd:389-406).

Convention. Foundry's scene configuration has separate Lighting and Ambience sections.

Target. Keep it. Add an hour slider with a sun-direction preview.

Priority. P3.

1.14 Triggers, checkpoints, spawns

Current.

These are Play-mode tools: Trigger zone (painted with a brush), Checkpoint, and Spawn point (one; click to set, right-click to remove).
The Triggers panel has a list with New and Delete, Name, a Script text box, templates with Add line, and Check script (dm_mode.gd:2183-2270).
Saving reports broken triggers (379).
The script language has WHEN, IF, TEST, DAMAGE, SAY, OPEN, SPAWN, TELEPORT and more (132-143).

Convention. In the NWN toolset, encounter blueprints are placed in an area, and scripts attach to an object's events from its Properties tab.

Gap.

Triggers are authored content, but they are made in Play mode.
Scripting is text-only.

Target.

A trigger is a region object that can be selected like anything else.
Its Inspector shows When (event dropdown), Conditions and Actions as rows of dropdowns, one row per script line. An "Edit as text" toggle keeps the language.
Checkpoints and spawns become icon markers. Allow several spawns ⚠ (needs bot support).

Priority. P2.

1.15 Enemies and NPCs (create, place, edit, Play as)

Current: three ways to create.

Enemies panel: kind list, then the Place tool or "Generate N" (dm_mode.gd:1407-1517).
New NPC… dialog: name, type, Friendly/Neutral, model, and "open editor"; it needs a scene that is named and shown (dm_npc.gd:45-171).
Content > Creatures: search, then Place (dm_content.gd:55-140).

Current: editing and use.

Buttons: Set HP, Height, Body/outfit… (Esc closes without saving: main.gd:2389-2392), Back to model, Duplicate, Delete, Morale check, Attack…
A stats card shows Armour, Attack, Morale and Special (dm_mode.gd:3134-3139).
Right-click on ground moves the selection; right-click on a player attacks.
Play as: select one enemy or click one player, then Play as. F4 or Return to GM restores the GM view as it was (main.gd:805-883).

Convention.

In NWN, you press the Creatures button in the Blueprints window to see all creature blueprints, place one, then click it to edit it in a Property panel with tabs for Statistics, Feats and Skills.
In Divinity: Original Sin 2's Game Master mode, the GM can possess a character or creature and move and fight with it.
Disconnected players (built): the character stays in the scene and in the turn order, as a Foundry combatant is a token and not a connection; its turn waits for the GM, who can play it (Play as) as in Baldur's Gate 3, where a missing player's character can be given to someone else.

Target.

One Creatures library: Foundry actors from the world and compendiums, with search and an attitude filter. A "New creature…" button opens today's NPC dialog, extended with a Hostile option.
Select in the library, then click the map to place (ghost preview, R rotates).
Inspector tabs for the selected creature:
Overview: name, HP, attitude, height.
Appearance: opens the editor.
Stats: from the game system; read-only, with "Open in Foundry".
Actions: Attack, checks, Play as (F4 to return).
Right-clicking a creature opens a context menu with the same actions.
Right-click commands stay the same in Play mode.

Priority. P1.

1.16 Foundry content browser

Current.

Items or Creatures; a search box with a Search button; source All, World or Compendiums.
Items: Give (to a player), "Looks like" (chest, crate…), Lay in scene, Pick up laid item.
New item: name and description, created in Foundry under "3D Items".
Creatures: Model, then Place (dm_content.gd:55-283).

Convention. Foundry's sidebar has tabs such as Combat Tracker and Actors, and documents are dragged from those directories onto the canvas or the hotbar.

Target.

Becomes the Library's Items tab; creatures move to §1.15.
Search as you type.
Drag an item onto the map to lay it down, or onto a player's portrait to Give it.

Priority. P2.

1.17 Turn-based combat

Current.

GM: Turns panel with "Start turn-based (T)" and "Next turn (N)". The status line shows the round, whose turn it is, and the order (dm_mode.gd:437-446, 556-565).
Player: a label shows "TURN-BASED Round n / YOUR TURN", with squares of movement left. Enter ends the turn and Backspace resets it (main.gd:2213-2258, 1775-1791).
A shrinking ring on the ground shows the remaining movement (2306-2332).
Players can't walk on others' turns.

Convention.

Foundry's Combat Tracker shows the turn order, who can act now and who acts next. It has Start/End Combat and Previous/Next Turn buttons, and an End Turn button for the player whose turn it is.
Roll20's turn tracker appears on every player's screen when the GM opens it.

Gap.

Players can't see the order ⚠ (check whether turn-state includes it).
There is no on-screen End turn button.
Backspace is a risky key for a reset.

Target.

A turn strip at top centre for everyone: portraits, current one highlighted, next one marked, round number.
Player buttons: "End turn (Enter)" and "Reset turn (Shift+Backspace)".
GM buttons: Start/End, Previous/Next turn. Drag to reorder is P3.

Priority. P2.

1.18 Player movement and mouse-look

Current.

W/S or ↑/↓ walk at 4 squares/s. A/D strafe. ←/→ turn at 2.2 rad/s.
There is no jump, sprint or crouch.
Characters slide along walls, follow floors and stairs, and fall at 7 m/s (main.gd:28-34, 1313-1350).
Mouse-look: the mouse is captured only while look mode is on and no window is open. Tab toggles look mode. Esc frees the mouse.
Sensitivity is fixed at 0.0025 rad per pixel and pitch at ±1.4. There is no invert option (30-31, 2388-2441).
Left-click attacks the enemy at the crosshair (1792-1806). E uses the nearest door or loot and shows a hint (1853-1859).
Movement is blocked while typing (1304-1309).

Convention.

In play mode, W/A/S/D move relative to the camera and the mouse aims; in builder mode the mouse is needed for panels, so camera controls differ.
Accessibility guidelines call for remappable controls and adjustable sensitivity, and for an adjustable field of view in 3D games.

Target.

The mouse is captured on entering the world.
Esc opens the Game menu and frees the cursor.
Holding Alt frees the cursor while held ⚠ (my proposal). Tab stays as a toggle option in Settings.
Arrow keys mirror WASD by default, with an "Arrow keys turn" setting.
Settings adds sensitivity, invert Y and FOV.
Shift for sprint and Space for jump are P3 ⚠ (they interact with turn allowance).

Priority. P2.

1.19 HUD

Current.

Rebuilt 2026-12-23 after the owner's sketch, which wins over the Target below: client/hud.gd, pieces the player can move, resize and hide (Edit HUD). Own health as a round piece, the system's resource as dots, hotkeys on both sides, held items in the corners, target under the crosshair, turn order in a fight, fading messages. No map, no health of others.

Convention.

Accessibility guidelines say players should be reminded of the controls during play.
Foundry's macro hotbar sits along the bottom of the window.
Downloads: Foundry shows a loading bar while a scene loads or preloads; Steam shows download progress and speed and marks a paused download in another colour; web 3D loaders show "Loaded x of y assets" with a sign of activity so a large file doesn't look stalled.

Target.

Bottom centre: hotbar 1–0 with HP and resource bars above it.
Bottom left: chat (Enter to type).
Top centre: turn strip.
Centre: crosshair and an interact prompt such as "E · Open door".
Short pop-up notices for rolls.
Top centre, while library files download: the Downloads panel (player.downloads) with files done / total, MB downloaded and speed; amber "Stalled – no data for N s" after 5 s without data; hidden when idle, kept while files failed (Retry). Each player sees only their own downloads.
Panels can still be docked, but the default positions are fixed.

Priority. P2.

1.20 Hotbar and macros

Current.

client/hotbar.gd: any number of slots in any number of bars, keys 1–9 and 0 for the first ten. Drag a sheet button or macro onto a slot, or click an empty one to choose. Right-click empties it. Saved per character.
M opens the macro editor: list, New, Example, Delete, name, a ROLL-language script with help, Check, Save, Save and run, Drag to hotbar (macro_editor.gd).

Convention.

Foundry's macro hotbar shows 10 macros at a time and stores up to 50. Slots usually fire on number keys 1–9 and 0, and clicking an empty slot creates a new macro.
A popular module switches hotbar pages with Ctrl+Shift+1 to 5.

Target.

Clicking an empty slot opens the macro editor for that slot.
Right-clicking a slot opens a menu with Edit and Remove.
Ctrl+Shift+1…5 switch hotbar pages (P3).

Priority. P3.

1.21 Character sheet and sheet import

Current.

C toggles the sheet and Esc closes it. It is fetched fresh each time (main.gd:1754-1763).
Sections: HP ±, Omens, Powers, Silver, New day, abilities (Test), weapons (Equip), armour (Wear), scrolls (Read), class abilities, equipment (Use). Buttons can be dragged to the hotbar (sheet.gd:47-264).
Import sheet…: PDF or JSON up to 4 MB. Guessed fields are marked ?. Buttons: Apply, Choose another, Undo import (sheet_import.gd).
Every field is Mörk Borg.

Convention.

Foundry opens the controlled token's actor sheet with C.
Foundry's settings include options added by the game system.

Target.

The sheet is built from the game system's data. The bot supplies a per-system mapping; the client renders a generic layout: header, resource bars, attribute grid, rollable sections, inventory.
Keep an "Open in Foundry" fallback.
Import stays in the sheet header.

Priority. P2. Under your rule 9 it counts as P1.

1.22 Character creation and appearance editor

Current.

Characters window: opened by the "Characters…" button. "Your characters" with "Play this character"; a New section with name, Foundry type, Start blank or Generator, then "Create and play" (char_creator.gd:43-184).
V: opens the appearance editor (look_editor.gd:71-566). Its tabs:
Parts: body base, outfits, slots with colour, extras.
Face.
Body: Size, Build, Height.
Import a 3D model (.glb .gltf .vrm .fbx .obj .stl) with auto-rigging.
The editor also has Random, Save and Cancel, and you drag the preview to turn it. The character can't walk while it is open.

Convention.

Baldur's Gate 3 has a dedicated creation screen with six tabs across the top. You can jump between pages without losing changes, and appearance can be changed later at the Magic Mirror.
Foundry offers characters to claim on a player's first join.

Target.

A full-screen Character screen. It appears after join if the player has no character, and from Game menu > Characters.
Left: a list of characters (portrait, name, type) and a New button.
New character: tabs across the top that can be revisited freely:
Identity
Start: blank or the system's generator
Appearance: the look editor embedded
Review, then Create & play
Centre: a 3D preview with drag-to-turn and zoom.
V opens the same Appearance screen in game.

Priority. P2.

1.23 Settings

Current.

Built in J2 (client/settings.gd, saved in user://settings.cfg; keys in user://keys.cfg):
Graphics: quality (also on the launch screen; F2 cycles it), fullscreen, first-person FOV (the GM view keeps its own).
Audio: master, music, ambience (with the placed sounds) and effects (trigger sounds); sounds.gd makes the buses.
Controls: mouse sensitivity, invert Y, key rebinding (two keys per action, search, clash warnings, reset per action and for the tab).
Interface: UI scale.
Changes apply at once and are saved when the window closes. Opened from the launch screen, the GM top bar (until J6's menus) and the Game menu.
Still open: arrow keys turn or strafe and mouse-look toggle or hold (J14); interface sound volume, key hints, reset layout.
The UI layout is saved.

Convention.

Foundry's client settings apply to one browser on one device.
Accessibility guidelines ask for:
remappable controls, adjustable sensitivity, and saved settings;
separate volume controls;
resizable interfaces.

Target: Settings, reached from the Game menu and a gear on the launch screen.

Graphics: quality, FOV.
Audio: master, effects, ambient, interface ⚠.
Controls: sensitivity, invert Y, arrow keys turn or strafe, mouse-look toggle or hold, and key rebinding with conflict warnings and reset to defaults.
Interface: UI scale, key hints, reset layout.

Changes apply immediately and are saved.

Game menu (built in J2). Convention: in most PC games Esc with nothing open opens a pause menu with Resume, Settings, controls help and Quit, and Esc again resumes; Foundry's Esc closes the top window first. Built: Esc closes the top window first, then opens the Game menu: Resume, Settings, Keys (F1), Return to GM (Play as only), Leave game (asks first). It frees the mouse; Esc inside it means Resume; Settings opened from it returns to it. Characters joins it in J13.

Priority. P1.

1.24 Hotkey infrastructure and help

Current.

Since J1/J2 every key is a named action in client/input_actions.gd. Shortcuts match the key's label in the user's layout (keycode), so Ctrl+Z is the key labelled Z on QWERTZ and AZERTY too; movement, hotbar and E match by place (physical_keycode) and are shown with the user's labels (DisplayServer.keyboard_get_label_from_physical). The Godot editor team gives the same advice: logical keys for shortcuts, physical keys only where the place matters (WASD). Every key text is built from the registry and redraws after a rebinding or a keyboard layout change.
Help is the Keys panel text (dm_mode.gd:841-856) and tooltips.
The typing guard follows rule 6 (main.gd:2407-2409, dm_mode.gd:1203-1205).

Convention.

Foundry lets users rebind almost every action, warns about conflicting keybinds, and has Reset Defaults. (Foundry does not let mouse functions be rebound.)
In Godot, the InputMap can be changed at runtime, but changes must be saved by the game itself, for example with ConfigFile.
Xbox guidelines say remapped bindings should update hints, tips and tutorials.
In PlayCanvas's editor, movement keys work whenever keyboard focus isn't in a text field, which matches your rule 6.

Target.

All keys become named actions in one registry.
That registry drives the Keys panel, the F1 overlay, tooltips and Settings > Controls.

Priority. P1 (foundation).

1.25 Game-system independence (cross-cutting)

Current (verified).

Ability lists are hard-coded in three files (main.gd:42, sheet.gd:15, sheet_import.gd:15).
The trigger template "TEST agility DR 12" (dm_mode.gd:137).
The Armour/Morale stats card.
The bot warns when a world isn't Mörk Borg (bot.js:154-155).
System words also appear in macros.js, sheet_import.js, triggers.js and foundry.js.

Target. A system adapter in the bot: per-system lists of abilities and resources, roll formulas and attack resolution. The client reads all of them from the bot.

Priority. P2.

2. Unified hotkey table

"Kept", "Changed" and "New" are relative to today. Camera keys must be ignored while Ctrl is held. On Linux, some window managers use Alt as a mouse modifier, which can clash with Alt in 3D apps, so Alt actions must also be rebindable.

Global

Key	Action	Status
F1	Help / keys overlay	Changed (today: panel menu → View ▾)
Esc	Cancel → Select → deselect → close popup. Player: close window → Game menu	Changed (player step 2)
Ctrl+Z / Ctrl+Y / Ctrl+Shift+Z	Undo / Redo	Kept
F2	Cycle graphics quality	Kept (also in Settings)

GM, both modes

Key	Action	Status
Tab	Scene ↔ Play	Kept
WASD / arrows, Shift	Pan, fast pan	Kept
Q / E	Rotate camera 45°	New
Middle-drag	Orbit	Changed (Play no longer uses right-drag)
Wheel	Zoom toward cursor	Changed
F / Home	Frame selection / reset view	New
Del / Backspace	Delete selection	Kept
R / Shift+R	Rotate +90° / −90°	Kept / New
Ctrl+A, Ctrl+D, Ctrl+C, Ctrl+V	Select all, duplicate, copy, paste	New
Ctrl+G / Ctrl+Shift+G	Group / Ungroup	Kept
Ctrl+F	Focus Library search	New
Ctrl+N / O / S / Shift+S	New / Open / Save / Save as	New

GM, Scene mode only

Key	Action	Status
1 / 2 / 3	Select / Place / Paint	New
Left click / drag	Use tool	Kept
Right click	Remove (Place), copy texture (Paint), deselect (Select)	Kept
Alt (hold)	No snapping	Changed (was Shift on Walls)
PgUp / PgDn, Shift+PgUp/PgDn	Build level, move selection a level	New
Shift+wheel	Resize object	Kept
Enter	Finish polygon	Kept

GM, Play mode only

Key	Action	Status
Right click	Move to ground / attack player (click only, no drag)	Kept
T / N	Turn-based on/off / Next turn	Kept
F4	Return from Play as	Kept

Player

Key	Action	Status
WASD; arrows	Move; arrows mirror WASD (setting: turn)	Changed
Mouse	Look (captured by default)	Changed
Alt (hold) / Tab	Free cursor while held / toggle	New / Kept as option
Left click	Attack at crosshair	Kept
E	Use / take	Kept
1–0	Hotbar	Kept
C / V / M	Sheet / Appearance / Macros	Kept
Enter / Shift+Backspace	End turn / Reset turn	Kept / Changed
F4	Return to GM (Play as)	Kept
3. Screens and flows
Connect: URL and recent servers, Settings gear.
Sign in: user list, password, remember tick. The role comes from the account ⚠.
Rules bot setup: GM only, first time per server.
Character screen: list, New with tabs Identity / Start / Appearance / Review, and a 3D preview.
Appearance editor: full-screen. Reached from creation, from V, and from GM > creature > Appearance.
Player HUD: layout as in §1.19.
Game menu (Esc): Resume, Characters, Settings, Help, Leave game.
Settings: Graphics, Audio, Controls (rebinding), Interface.
GM Scene editor: top bar, tool palette, Inspector, Library, status line.
GM Play view: top bar, palette, Inspector, Creatures/Items library, turn strip, and the "players are elsewhere" banner.
File > Open dialog: scene list, search, shown badge, Open, Delete.
New creature dialog: name, type, attitude including Hostile, model, then place.
Play as view: the player HUD plus a "Playing as X · F4 Return" banner.
F1 Help overlay: keys for the current mode, generated from the action registry.
4. Ordered build plan

Each job can be built and tested on its own. Files marked ⚠ weren't inspected.

An instance assigned a job (J#) builds that job only and stops there. It never starts, or partly builds, a later job, even when it looks small or related; it lists such ideas in its report instead.

#	Job	Depends on	Files
J0	Write the decided rule changes (Appendix B) into the rulebook	none	docs/ui-rules.md, docs/map.md
J1	Action registry: named actions for all keys, typing guard in one place, Keys panel and F1 generated from it	J0	client/project.godot, new client/input_actions.gd, main.gd, dm_mode.gd, dm_builder.gd, ui_panels.gd, sheet.gd
J2	Done. Settings screen and Game menu (Esc); rebinding saved to a file; sensitivity, invert, FOV, volumes; shortcuts match the user's key labels	J1	client/settings.gd, input_actions.gd, main.gd, dm_mode.gd, sounds.gd, scene_fx.gd
J3	Done. GM camera standard (§1.2): middle-drag orbit only, right button never moves the camera, zoom toward the cursor, Q/E 45° turns, F frame selection, Home reset view, GM camera settings	J1	dm_mode.gd, dm_builder.gd (sel_rect), input_actions.gd, settings.gd, main.gd
J4	Done. Tool activation fix (picking a tool switches to Place and starts it) and 1/2/3 cursors; levels on PgUp/PgDn (one storey: wall height; + 0.5 m until 2026-12-23); Alt (hold) for no snapping of room corners, walls, stairs, objects and moves	J1	dm_mode.gd (_set_tool, _set_cursor, _scene_keys, _prop_snap), dm_builder.gd (_snap, _select_motion, step_level), input_actions.gd
J5	Done. Selection set: Ctrl+A (this build level; Play: the enemies on it), Ctrl+C / Ctrl+V (session clipboard, paste at the mouse on the build level), Ctrl+D (one square toward the screen's bottom right; Play: the Duplicate button), R / Shift+R 90° everywhere (Place too), Ctrl+wheel 15° (objects, lights, sounds), F frames doors and effects, R in Select turns around the selection's middle	J1, J3	dm_builder.gd (select_all, copy_selection, paste_at, duplicate_selection, turn_picked, _gather, _paste_data, _centre, sel_rect), dm_mode.gd (_scene_keys, _wheel_turn, _turn_object, _gm_input), input_actions.gd
J5b	Done (the gizmo; Shift+PgUp/PgDn 2026-12-25, `dm_builder.gd move_level`). Height handle for the selection (D7) and Shift+PgUp / Shift+PgDn to move the selection one level	J5	dm_builder.gd (_select_*, _move_by, _show_marks), dm_mode.gd (_scene_keys), input_actions.gd
J6	File/Edit/View/Help menus, Open dialog, unsaved-changes prompt, undo labels, editing/shown status chip and banner	J1	dm_mode.gd (_build_top_bar, _on_*, undo), ui_panels.gd
J7	Panel layout: tool palette, Inspector, Library slot, status hints; remove Main panel	J4, J6	ui_panels.gd (DEFAULTS, SLOT_DEFAULTS, menu), dm_mode.gd (_build_ui), dm_builder.gd, dm_fx.gd, dm_generator.gd
J8	Merge creatures into one library + Inspector + context menu	J7	dm_mode.gd (_build_enemy_ui, _open_npc_dialog), dm_npc.gd, dm_content.gd, main.gd (_edit_npc_look)
J9	Library thumbnails, categories, recent, favourites; Items tab	J7	dm_mode.gd (_build_art_ui, _fill_prop_tree), models.gd ⚠, props.gd ⚠, textures.gd ⚠, dm_content.gd
J10	Lights and sounds: drag radius, double-click to Inspector	J7	dm_fx.gd, dm_mode.gd (_apply), scene_view.gd
J11	Turn strip and End/Reset buttons for both roles	J1	main.gd (_on_turn_state, HUD), dm_mode.gd (Turns), rules-bot/bot.js ⚠
J12	Launch flow consolidation	J2	main.gd (_build_ui, _on_*_pressed, launch.cfg), foundry_link.gd ⚠, rules-bot/bot.js ⚠
J13	Character screen with embedded appearance editor	J12	char_creator.gd, look_editor.gd, main.gd, rules-bot/foundry.js ⚠
J14	Player controls and HUD layout	J2, J11	main.gd (_process, _input, _look_input, _update_mouse_capture), sheet.gd
J15	Triggers as objects with a row editor (decision D2)	J7	dm_mode.gd (triggers), areas.gd ⚠, rules-bot/triggers.js
J16	System adapter: sheet, import, abilities, stats card, templates	J8	sheet.gd, sheet_import.gd, main.gd, macro_editor.gd, dm_mode.gd, dm_builder.gd, rules-bot/*.js
Appendix A: items still to verify (⚠)
Volume controls in sounds.gd: checked in J2 (there were none; J2 added the Effects and Ambient buses).
What right-click on a hotbar slot does (sheet.gd:295).
What Ctrl changes in paint reach (dm_mode.gd:2888).
Rotation direction of _turn_object: checked in J5. Every turn (Select, Place objects and effects, enemies, the building stamp) lowers the facing angle, and Shift+R is the exact opposite. The on-screen direction (clockwise seen from above) was not checked in game.
Why F, with an object picked (or a click meant for a door, which opened the Paint panel), frames a far point: open after J5. sel_rect() handles objects and wall stretches; check whether the pick was part of a locked group (a generated building), which F frames as a whole.
Whether Light & Sound edits the selected light or sound.
Whether players receive the turn order.
Whether the bot can report a user's Foundry role.
Whether HP is shown on the HUD.
What the four game-system hits in dm_builder.gd are.
Whether builder._centre() returns the real centre: checked in J5. It didn't: the grow lambda's copies of r and first were lost (GDScript lambdas copy locals), so R in Select swung the selection around (0, 0) and far away (seen in game). _centre() now uses sel_rect().
Appendix B: decisions needed before any code
D1. F1 becomes Help, and panel management moves to View ▾. This changes ui-rules rule 5.
D2. Triggers, checkpoints and spawns move to Scene mode. This changes rule 2.
D3. The right mouse button never moves the camera, in either mode.
D4. The player mouse is captured by default; Esc opens the Game menu; Tab becomes optional.
D5. The role comes from the Foundry account (if the bot can report it).
D6. Play-mode undo: support it or explicitly disable it. This writes rule 7.
D7. Move gizmo: a ground-drag plus height handle, or none.

Decisions (approved 2026-12-19)

D1. Yes. F1 becomes Help, and panel management moves to View ▾.
D2. Yes. Triggers, checkpoints and spawns move to Scene mode.
D3. Yes. The right mouse button never moves the camera, in either mode.
D4. Yes. The player mouse is captured by default; Esc opens the Game menu; Tab becomes optional.
D5. Yes. The role comes from the Foundry account (if the bot can report it).
D6. No undo in Play mode for now: Ctrl+Z and Ctrl+Y are disabled there, with a tooltip saying so.
D7. Ground-drag plus a height handle only; no full move gizmo.

J5 decisions (approved 2026-12-20)

Ctrl+A selects everything on the current build level only (Roll20 selects all per layer).
The clipboard lasts the session, inside the game only; New and Open keep it. No system clipboard, no saving.
Play mode: Ctrl+D runs the existing Duplicate, Shift+R turns enemies the other way, Ctrl+A selects the enemies on the level. Copying creatures waits for J8.
R turns 90° everywhere, Place included; Ctrl+wheel turns 15° (Place: the object; Select: objects, lights and sounds only).
The height handle (D7) and Shift+PgUp/PgDn move to job J5b.
Ctrl+D puts the copy one square toward the screen's bottom right and selects it; the clipboard is untouched.
Ctrl+V puts the copy's middle at the mouse, snapped like a move, on the build level, keeping its height differences.
Copies include the doors, windows and wall paints on copied walls; lone doors and wall parts are left out with a status line.
Copies get new groups and numbered names ("Chest" becomes "Chest 2").
No Ctrl+X (not in the hotkey table).

J6 decisions (approved 2026-12-20)

The title is the scene name, "Untitled" until saved (Apple HIG); the Name field and saved-scenes dropdown are removed. Save on a never-saved scene opens Save as… (Microsoft common dialogs). Save as… onto a saved name asks "already exists. Do you want to replace it?".
No File > Delete…; deleting is only via the Open dialog's Delete button, with a confirm.
Unsaved marker: "*" before the title. Save / Don't save / Cancel on New, Open, the banner's Go to, closing the window, and Leave game (Apple HIG: close, quit, log out). If that save fails: stop, show the error, keep the changes and the mark, don't run the action (VS Code).
Settings… goes under Edit (Blender, Unity). Unavailable menu items are greyed out, not hidden (Microsoft, KDE, GNOME). Ungroup sits next to Group (Inkscape). Paste from the menu pastes at the centre of the view (Inkscape, GIMP).
Undo labels: "Undo <action>" (Unity). Changes caught without their own step are named from the changed control's label or tooltip ("Change Wall height"); several in one panel: "Change <panel> settings"; across panels: "Change N settings"; no control: "Change scene".
Chip with nothing shown: "Players see: no scene" (the bot sends no scene then). Play-mode banner with nothing shown uses the bot's text "Show a scene to the players first."
View > Show light/sound icons drives the existing scene_fx.show_marks markers, saved in settings.cfg (settings are saved), default on.


Stickers (built 2026-12-22)

A sticker is an ordinary thing in the scene: the same Select, move, copy, delete, group and undo as objects; no tool of its own for editing.
The tool sits in the Paint panel next to Surfaces, because it takes its picture from the same texture list.
Order: To front / Forward / Backward / To back (the four commands of Figma, PowerPoint and Inkscape).
Hidden at start shows faintly to the GM in Scene mode, as hidden doors and lights have marks there.

Paint panel (built 2026-12-22)

One brush texture instead of a wall, a floor and an object texture: what is clicked decides what is painted. The Sims 4 works like that: the eyedropper copies a pattern under the cursor, and the click puts it down.
The textures new walls, floors and objects come with are settings of the tools that build them, so they sit in Structure and Objects (ui-rules, section 5). Their button opens the same texture list.
A texture picked while Select has something picked keeps Select on, so "Paint it" can use it.

Several characters per player (built 2026-12-23)

Portraits of the party, a click or a key goes into that character and the view goes along: Baldur's Gate 3, Pillars of Eternity and Divinity all do this. In a fight each has its own turn.
Whose a character is stays Foundry's own ownership, as every Foundry module does it; no second list.
The view doesn't jump by itself when another of the player's characters has the turn, since that would take the mouse out of their hands; the turn line and the green name say so, and one key goes there.

Dice log (built 2026-12-23)

Foundry, Roll20 and Baldur's Gate 3 all show the dice, what is added, the number to beat and the result, and keep a log to scroll back through. Ours does the same and is Foundry's own chat.
Foundry's public and GM-only rolls are kept: a hidden roll is whispered to the GMs there, and can be shown later as with its "Reveal to everyone".
The highest and lowest side of a die are green and red, as in Foundry's chat.

Chat and dice (built 2026-12-24)

One window for chat and rolls, newest at the bottom, the line to write in below: Foundry and Roll20 both do it so. The GM's Combat window keeps the rolls alone.
Whispers go to one person from a list, or with Foundry's own /w. As in Foundry, a GM doesn't see whispers between players.
A click on a die rolls it at once (Roll20, D&D Beyond); right click adds it to the formula (Foundry's dice tray modules).
Who sees a roll: Foundry's public, private (you and the GM) and blind (only the GM) rolls.
While the GM hides new rolls, players' own dice go to the GM alone, like all others.
Enter sends and keeps the line ready; Esc closes the window (player) or leaves the line (GM).

Trading (built 2026-12-24)

As in Item Piles and Let's Trade 5e (Foundry modules): one asks, the other accepts, both put things in, both agree, and any change takes the agreements back. A line in chat says what went where.
Quantities are set at each thing; money is one more row.

Log-in picture (built 2026-12-24)

As in Foundry, where a world has a background picture for its log-in page ("Edit World"); that one is used too. Set in the File menu, since it belongs to the whole world and not to a scene.
A choice counts at once, without Save.

Handouts (built 2026-12-24)

Foundry's journal is the only list, and its permissions say who can open what: Observer = in the player's list. Foundry's own "Show Players" shows something once, unless "Change permissions" is ticked; ours always gives the permission, because players have to be able to open it again (as in Roll20's journal).
Shown = it opens on their screens at once, like Foundry and Roll20.
An entry or a single page can be shown. Secret blocks stay with the GM until revealed in Foundry.
Everyone also counts for players who come later; Some players = tick boxes, as in Foundry's dialog.

Soft edges and masks (built 2026-12-23)

Off by default. "Soft edges" with a width sits beside the brush settings, as brush softness does in Photoshop and Unreal's landscape tools; the click-to-smooth tool sits beside Surfaces, since it changes what is painted.
Left does, right undoes it (sharp again), like Raise / lower.
The mask has the three states of Unreal's paint restriction: off, only these, never these. It is one mask for all painting tools, so it can't be on in one and forgotten in another.

Groups of creatures and characters (built 2026-12-26)

As with Tagger for Foundry and Godot's own groups: a group is only a name, anybody can be in any number of them, and whoever uses one names it. No attitudes between groups, as Unreal's teams have: whom somebody runs from is set on the creature.
A tick that only some of the picked ones have shows "2 of 5"; a click puts all of them in.

3D model as a scene (built 2026-12-27)

In the File menu beside New, as "New from ..." in office and 3D programs; its settings are in World, because it is the whole scene. Units and directions are those of glTF: metres, Y up.
Choosing another file replaces the model and keeps its place, as Reimport does in Unity and Unreal.
Doors are found by name, like collision shapes in Godot and Unreal.
