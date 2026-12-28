# 3D Foundry Module: second slice

What works so far: players log into Foundry from the Godot client as their own pre-made Foundry user, walk around in first person (the mouse looks around, W/S forward and back, A/D step sideways; Tab frees the mouse for buttons), see the other players move, and make ability tests that Foundry rolls. The rules bot (a Gamemaster user) does all the Foundry work. Everything goes through Foundry's own address: no extra ports or firewall rules. Works on Windows and Linux.

## Setup (once)

1. **Install the bridge module in Foundry.** In Foundry's setup screen: Add-on Modules, Install Module, paste `https://github.com/TheOtherFawkes/foundry3d/releases/latest/download/module.json` as the manifest URL, and press Install. (The module's source is in `foundry-module/foundry3d`, published from https://github.com/TheOtherFawkes/foundry3d.)
2. **Prepare the world.** Launch a world that uses the Mörk Borg system (Foundry v13 or v14). Under Game Settings, Manage Modules, enable **3D Foundry Module bridge**.
3. **Create the users.** In Foundry's User Management:
   - one user for the bot (for example `RulesBot`) with the **Gamemaster** role and a password;
   - one user per player (Player role), named like their character. Passwords are optional.
   - you need two Gamemaster users: your own and the bot's (a name containing "bot", like `RulesBot`, is picked automatically).
4. Nothing else to install: the builds carry their own Node.js and the bot's packages. On the first "Join as GM" the game downloads the bot's browser once (about a minute, needs internet). Running from source instead needs Node.js installed; the game then runs `npm install` itself.

## Game files for players (no Godot needed)

- Give friends the player build: `Foundry3D-windows-player.zip` (Windows) or `Foundry3D-linux-player.tar.xz` (Linux). `PLAYER-HOWTO.md` is in it. The ones without `-player` are for the GM: they also hold the rules bot and, if it was in `client/assets` when they were built, the asset library.
- To rebuild after changes: in Godot, Editor, Manage Export Templates, Download and Install (once). Then `./build-windows.sh --player --pack` or `./build-linux.sh --player --pack` (without `--player`: the GM's). Files land in `Test Builds/`.
- Friends only need the game file and your Foundry address. The bot runs on the GM's side, started by the game.

## Playing

1. Start the game (a build, or Godot 4.8: Import `client/project.godot`, Play).
2. **GM:** press **Join as GM**, paste the Foundry URL, Connect. The game finds the bot user and your GM user. The first time, check the two users and type their passwords; they are remembered on this computer (`launch.cfg` in Godot's user folder). Then pick who joins: **Bot and GM** (the usual one), **Bot only** (players can play, you join later) or **GM only** (the bot runs elsewhere, or comes later: **File > Launch bot**), and click the button below. Nothing starts before that. The bot stops when you close the game. Its output is in `rules-bot.log` in the same user folder. Updates to the game or the bot take effect the next time you start the game; there is nothing to restart by hand. (Developers only: a bot already started by hand with `npm start` and a `config.json` is used as is.)
3. **Player:** press **Join as Player**, paste the URL, Connect, pick your user (only player users are listed), type its password if it has one, and Join.
4. The rules bot must sit in a `rules-bot` folder next to the game (the builds include it) or beside `client/` when run from Godot.
5. Click the Test buttons to roll Strength, Agility, Presence or Toughness.

## Building scenes as the DM

1. In Foundry's User Management, create a second **Gamemaster** user for yourself (for example `DM`), separate from the bot. Don't have it logged into Foundry in a browser at the same time.
2. Start the client as above and pick the user marked **(DM)**.
3. You get a bird's-eye view. **Tab** switches between GM mode (just watch the players) and scene edit mode (build).
4. In **Scene** mode pick a tool in the strip on the left, for example **Room**, and drag on the map. Right click removes. WASD or arrows pan, the mouse wheel zooms.
5. **Effects** places fire, smoke, a waterfall or sparkles (pick one in Tool settings) on the square you click. **R** turns the next effect (and the one under the mouse); a waterfall falls along the square's edge marked by the preview bar. Players see effects when you show the scene.
6. The **File** menu has New, Open, Save and Save as.

Scenes are saved in Foundry's data folder (`worlds/<your world>/foundry3d-scenes/`) and copied to `rules-bot/scenes/`. 

To show a scene to the players, press **File > Show to players** (when the players are on another scene, there is also a blue button at the top right). Everyone in the game loads it at once, and players who join later get it too. If you change and re-save it, press Show again. Players keep a copy of each scene they've seen, so a failed download falls back to their last copy. Walls block players' movement; they slide along them.

Other players appear as small animated fantasy characters (picked from the character's name, so everyone sees the same one) that walk, walk backwards and stand idle as they move. The first time you open the project, Godot imports the models; that takes a few seconds. The models are free CC0 packs by Kay Lousberg (KayKit); see `client/models/CREDITS.md`. Built-in sounds are CC0 recordings from OpenGameArt.org (rubberduck, Kenney, PagDev, Tsorthan Grove, qubodup, StarNinjas); see `client/sounds/CREDITS.md`.

Each player comes in with the character assigned to their user in Foundry, or else the one with their user's name. A player who has neither gets a screen to make one (or to choose one they own) and enters the world with it. The bot gives each character a token on a blank scene called "3D Sync Grid" (created if missing). Rolls appear in Foundry's chat. When a player disconnects, their character stays in the scene, marked "(disconnected)", until they rejoin. The GM can click it and press **Play as** to play it, or **Delete** to remove it until then.

## Building with rooms (DM)

The GM has two modes, switched at the top left or with Tab. **Scene** is the map; **Play** is the game on it (creatures, items, combat).

- **Tool strip (left):** every tool by name, one click away. Below them, the windows you can open.
- **Tool settings:** the settings of the tool in use, and nothing else.
- **Library:** what the tools place. In Scene mode textures and objects with your tags; picking one switches to its tool. In Play mode creatures and items.
- **Selection:** whatever you picked with **Select**: its settings and what you can do with it.
- **Other windows:** World (sky, time of day, how far players see, the landscape on the horizon, lighting, weather, fog; in Play mode the world clock and the weather everybody has now), Generator, Music, Chat and dice, Handouts, Combat (Play mode), Keys.
- **Up to four windows at the sides, and you pick all four:** the arrow in a window's title changes what it shows, the x closes it. If all four are full, the next one floats. Drag a window by its title to put it anywhere, or back to the left or right edge of the screen; drag its edges to size it, double click an edge for the usual size. Nothing you click ever replaces a window.
- **Bottom line:** messages on the left; on the right what only changes your own view: level, Hide above, Roofs, Weather, Icons, Players' light, Click through walls.

**Camera:** WASD moves (forward is where the camera faces; hold **Shift** to go faster), the wheel zooms toward what is under the mouse (as close or as far as you like), and dragging with the **middle** mouse button turns and tilts the view.

- **Structure tools:** Room (Rectangle, Circle or Polygon; Add or Cut), Walls, Doors / Windows, Stairs (straight, spiral, ramp; each filled or floating), Roof (Fill: click a room; Tile: brush squares), Floor (Tile, fill a walled area, or fill empty ground), Terrain.
- **Select:** click anything you built: a wall section, a room's floor, a wall end, an object, light, sound, door, stairs, sticker or effect (Shift adds; drag empty ground to box-select). Drag moves, R turns, Delete removes, Ctrl+G groups. Everything else about it is in the Selection window.
- **Undo:** Ctrl+Z undoes the last change to the map; Ctrl+Y or Ctrl+Shift+Z redoes.

## Map generator (DM)

Open the **Generator** window (Scene mode). Pick a **Kind**: a dungeon, a cave (organic chambers and winding tunnels), a town (houses of different sizes on grass, with paths between them) or **one building** (1-2 rooms; click the map to place it, R turns it, every click places another, right click or Esc stops). Only the settings that kind of map uses show. Pick a preset (Crypt, Castle keep, Cave, Cavern, Town, One building, Sprawl) or set them yourself: rooms, room size, size variation (0 = all the same size), room height, hallway length (0 = rooms join wall to wall, no hallways), hallway width, levels (joined by stairs), doors, clutter, round rooms and roughness, plus floor and wall textures, wall style (arched doorways and more), grass and path textures for towns, and the clutter style. **Generate** replaces the scene you're editing (**Edit > Undo** brings it back); **New layout** rolls a different one. Save your own settings with **Save preset**. Save the scene afterwards as usual.

## Spawn point and rejoining

Use the **Spawn point** tool (Scene mode) to click where players start; save the scene. Showing a different scene sends everyone to its spawn point. A player who rejoins starts exactly where they last stood (the game keeps that exact spot, not Foundry's token position). If that spot is no longer inside the level (the scene was changed), they go to the last checkpoint they reached, else to the spawn point.

## Light, darkness and sound (DM)

Use the **Light** and **Sound** tools. The scene's own switch is in the **World** window: **Lighting on** makes the scene dark except where light reaches (Base light sets how dark); off keeps it evenly lit. Lights have a bright and a dim radius, and a colour. Tick **Darkness** for a black cloud instead: no light and no sight gets into it or through it, also in an evenly lit scene; walls and shut doors stop it. You see through it while **Players' light** is off. Attacks into it are possible, but the target counts as unseen. Of a token's Foundry detection modes, only those that aren't sight (such as Sense All or Feel Tremor) work in it. Sounds loop (fire, wind, drip, water, hum, crowd, or a sound file from Foundry), fade with distance and are muffled by walls. Both can **follow** a character or a named object. Torches, candles, lanterns, braziers and campfires light up by themselves. Right click removes. **Players' light** (bottom line) shows the darkness; you otherwise see everything lit.

Characters carry the light set on their Foundry token, and see the way their token's vision says (darkvision sees in the dark, but without colour). Walls stop light and sound; For a picked wall section, Selection sets whether light and sound get through. Attacks and tests know the light at both sides: see `lightRules` in `config.example.json` and **LLM.md**. Graphics quality (launch screen, **F2** in game) sets how many lights shine and cast shadows.

## Moving objects and NPCs (DM)

Pick an object with **Select** and give it a name in the Selection window. Scripts move it, or an enemy by its name: `MOVE "Cart" TO 4 2`, `PATROL "Guard" 0 0, 8 0 PINGPONG WAIT 2`, `HALT "Guard"`. Creatures can also walk about at random or run from whoever comes near: `WANDER "Rat" WITHIN 6`, `FLEE "Deer" FROM players WITHIN 8`; or set it on the creature itself, without a script (Play mode, Selection, By itself). `WHEN player WITHIN 3 OF "Guard"` and `WHEN player BEYOND 10 OF "Guard"` go off by distance, wherever the guard is at that moment, and need no painted zone. Creatures walk around walls, open unlocked doors and use stairs by themselves, so a patrol only needs its corner points; add `STRAIGHT` for a ghost that goes through walls. Put patrols in a trigger that starts with `WHEN scene STARTS`.

## Maps from an AI

**LLM.md** explains the scene format, the generator and scripts for any AI. Drop the JSON files it writes into `rules-bot/import/`; they're saved next time you enter Scene mode.

## Doors, wall pieces and levels (DM)

- **Door:** the **Doors / Windows** tool: pick Door type (Doorway, Door, Hidden door), tick Locked, give it a Name for scripts, then click a wall. To change or open a door, click it: the Selection window has its settings and **Open / close it now**. Players press **E** near a door; locked ones say "It's locked." Hidden doors look like wall and show no hint.
- **Wall sections:** pick one with Select (Shift adds). Selection sets its type (window, glass, force field, phantom = walk-through, invisible, opening), whether light, sound and sight get through, and what each side looks like. Sight = targeting and attacks; walking stays as the type says. With the **Surfaces** tool, click a wall face.
- **Level:** the number on the bottom line. New rooms, walls, doors and objects go on this level; "Hide above" lets you look inside. **Stairs:** drag from bottom to top, set Width, "Stairs rise by" and Body: **Filled** is solid down to the floor, **Floating** is only the steps or the slope and what carries them, and characters can walk under it where there is room. Selection changes the Body of stairs that are there. Open the upper room's wall where the stairs arrive (a doorway or an opening).

## Foundry content (DM)

In Play mode the **Library** lists creatures (the game's own kinds, your Foundry world and its compendiums) and items; search by name.
- **Many looks for one kind of creature:** **Its looks...** (Creature tool) or **Looks of its kind...** (Selection) opens a list with any number of models, objects and flat pictures, and how often each comes up. Every new creature of that kind draws one and keeps it, also with Place at random, Duplicate and scripts. **New ones look like** chooses only 3D, only 2D, or both mixed. **Random look** (Selection) draws again for the picked ones; **Change look...** sets one by hand.
- **Creatures:** pick one, then click the map with the **Creature** tool (Esc stops). Tool settings has what it looks like (**3D model**, **Flat picture** or **Object**), the attitude, "Change its look after placing" and **Place at random** for many at once. **New creature...** makes one of your own. Compendium creatures are copied into the world's "3D Enemies" folder once.
- **Items:** pick one, then click the map with the **Item** tool to lay it in the scene; players walk up and press **E** to take it. **Give** puts it straight into a player's equipment. **New item...** makes one in Foundry ("3D Items" folder).

## Enemies and attacks

- **GM:** press **Tab** for Play mode, on the scene the players are on. With **Select** you click a creature to pick it and drag it to move it. **R** turns it, and **Delete** removes it. Selection has its hit points, height, looks, attacks and **Duplicate**. **Edit > Remove all enemies** empties the scene (it asks first). The attack list in the **Combat** window lets you **undo** an attack, which gives back the hit points it took.
- **Stats, armor, attacks, items:** pick one or several creatures, then **Selection > Stats and items...**. Change any field; it is saved in Foundry when you press Enter or leave the field. Tick **Held** or **Worn** to equip an item, **Add from Foundry** or **Make a new one** to add items, click an item to change it, give it to somebody or remove it. The window follows whoever you pick next, and works for players' characters too.
- **Only this one, or all of the kind:** the two buttons at the top of that window. "All of the kind" changes every one that is placed and those you place later. A kind is a Mörk Borg creature in Foundry's "3D Enemies" folder; you can also edit it there.
- In the fight, a weapon a creature holds goes before its own attack, and armor it wears before its own armor. Its Strength (Presence at range) makes it harder to dodge, its Agility harder to hit; 0 changes nothing.
- **Players:** click an enemy to attack it with your equipped weapon (melee: within 1 square; ranged: any distance in sight). **Esc** or a click on nothing clears the target. Foundry rolls it by Mörk Borg's rules and posts it in chat. Bows and crossbows shoot arrows, guns shoot bullets and slings throw stones; misses fly past. The enemy bleeds, blocks or falls when the blow lands, and dead enemies stay down.

## Running enemies (DM)

- Press **Play** at the top left (or Tab). Show the scene to players and keep it open.
- Click an enemy to select it (Shift+click adds more), or drag a box over several.
- **Right click the ground**: they walk there, around walls and furniture, up and down stairs, and open unlocked doors on the way. A locked door stops them: a red ring with the reason shows where. To let them through, click the door and untick Locked. **Right click a player**: they go next to them and attack (the player is asked to dodge; you can roll it for them with **Roll for them** at the top).
- Selection shows the picked enemy's stats, with **Attack...** (then click a player) and **Morale check**.
- In turn-based mode, of the enemies in the fight, only the one whose turn it is moves, and it stops when its movement for the turn is used up.

## Turn-based mode

- **DM:** press **T** (or **Start turn-based** in the Combat window) to start. The players and the enemies you have selected are in the fight; the Combat window shows everyone with an **In / Out** button, which works at any time. Everyone who is out moves and acts freely. The players get a button to roll initiative: the first to press it rolls for the group (party d6), or each rolls for their own character (individual d20). **Roll for them** at the top of your screen rolls it for them. **N** moves to the next turn; on an enemy's turn, drag the enemy, then press N. **T** again ends turn-based mode.
- **Players:** you can only act on your turn. A yellow ring on the ground shows how far you can still walk (6 squares by default); it shrinks as you move, and you stop when it's gone. You can attack once. **Enter** ends your turn. **Shift+Backspace** resets it: you go back to where you started, and your attack, its damage and any HP or item changes are undone.
- Movement per turn: set `turnMoveSquares` in `rules-bot/config.json`, or give one character its own number with the actor flag `foundry3d.moveSquares` in Foundry.

## Character sheet and hotbar

- **T** opens chat and dice: everything said and rolled so far, and a line to write in. **Esc** closes it.
  - Pick a name beside the line to whisper. Foundry's commands work too: `/w Name text`, `/r 2d6+3`, `/gmr 1d20`, `/me waves`.
  - Click **d4** to **d100** to roll one, right click them to put a formula together, or type one (`2d6+3 # Sneaking`). Beside it you choose who sees the roll: everyone, you and the GM, or only the GM.
  - **Roll tables** lists the tables of Foundry that you may see.
- **E** in front of another player's character asks them to trade. Both put in what they give, nothing for a gift, and once both agree it changes hands.
- **N** opens the handouts: every picture and text the GM has shown you. New ones open by themselves. A click on a picture shows it as large as the screen.
- **C** opens or closes your character sheet; **Esc** closes it. Its buttons act in Foundry (equip, use, read a scroll, spend an Omen, new day, HP, tests).
- Hotkeys sit beside your health at the bottom of the screen. With the mouse free (**Tab**), click an empty slot to choose what goes on it, or drag any sheet button or macro onto a slot. Keys **1–0** press them. Drag between slots to swap; right-click a slot to clear it. They are saved per character.
- During turn-based mode the buttons only work on your turn.

## Macros (M)

- **M** opens the macro editor. Write a macro, press **Check**, then **Save** (or **Save and run**). **Example** loads the summon spell. Drag **Drag to hotbar** onto a slot to put it on a key.
- Lines: `ROLL kind d6`, `PICK who kind 1-3 "skeletons" 4-6 "zombies"`, `ROLL count d4`, `TEST control presence DR 12`, `IF control passed` … `ELSE` … `END`, `SET`, `SAY "You summon ({count}) ({who})."`. Only the SAY text is shown; the rolls are folded in the chat card.

## Import a sheet

- On the character sheet (**C**) press **Import sheet...** and pick a PDF (fillable Mörk Borg sheet, or a Scvmbirther PDF in English or Swedish) or a JSON file (Foundry actor export, Alchemy RPG export).
- Check the fields (yellow **?** = guessed from the text), fix them, press **Apply**. Your character keeps its name. **Undo import** works for 2 minutes.
- After updating, run `npm install` once more in `rules-bot` (the importer needs a new package).

## Triggers and checkpoints (DM)

- In Scene mode pick the **Trigger zone** tool, press **New** in Tool settings, then paint its squares (right-drag removes squares).
- Write its script in the box, or pick a line under **Add** and press **Add line**. **Check script** shows mistakes. Example:
  `WHEN player ENTERS` / `TEST agility DR 12` / `IF failed` / `DAMAGE 1d6` / `SAY "Spikes!"` / `END`
- The **Checkpoint** tool places named spots (type the name first); `TELEPORT "Start"` sends whoever set the trigger there.
- Sounds: `SOUND bell` (also chime, thud, alarm, whoosh, click), or a sound file in Foundry's data folder, e.g. `SOUND worlds/myworld/door.ogg`.
- **Music and ambience for everyone:** `MUSIC "Battle"` changes the music, `AMBIENCE "Rain"` adds a sound, `MUSIC STOP`, `AMBIENCE STOP "Rain"` (or `AMBIENCE STOP` for all), `MIX SCENE` (back to the scene's own mix), `MIX STOP` (silence). The names are those of the sounds in Foundry's playlists; under **Add** you pick them from a list. Put `VOLUME 60` or `FADE 5` (seconds) behind a line if you like, and `FROM "Playlist"` when two sounds share a name. The same lines work in macros (**M**).
- Press **Save**. Triggers work once the scene is shown to players. Players don't see zones or scripts.
- **Reset:** the list says which triggers have gone off. **Reset this trigger** lets that one go off again (what it did stays). **Reset all triggers** puts the scene back to how it was when you first showed it: every trigger can go off again; doors, stickers, objects, weather and music that scripts changed go back; creatures they spawned are removed and those they moved return; a fight that a trigger started ends (it asks first); `WHEN scene STARTS` runs again. Players keep their place, hit points and items, and creatures and items you placed stay. Both buttons are in the Trigger zone tool's settings and, in Play mode, in the **World** window. Someone standing in a zone has to leave it and come back to set it off.
- **Things players use:** start with `WHEN player USES`; players press **E** inside the zone, and the trigger's name is their hint (name it "Pull the lever"). Example: `WHEN player USES` / `TEST strength DR 12` / `IF passed` / `OPEN "Gate"` / `ELSE` / `SPAWN warrior COUNT 2 AT 4 6` / `END`
- **Time of day:** `WHEN time 18:30` when the world clock (World window) gets there or you move it past it, `IF time 18:00 TO 6:00`.
- **Weather:** `WEATHER RAIN`, `WEATHER SNOW STRENGTH 60 WIND 3 FADE 10`, `WEATHER CLEAR`, `WEATHER SCENE` (the scene's own again); `IF weather rain`, and `IF outside` / `IF inside` for whoever set the trigger off.
- **World changes:** `OPEN`, `CLOSE`, `TOGGLE`, `LOCK`, `UNLOCK "Door name"`; `SPAWN type [COUNT n] [AT x z] [LEVEL y]`; `PLACE chest [AT x z]` (an object appears until the scene is shown again); `GIVE "Rope" [COUNT 2]`; `IF open "Gate"`, `IF locked "Gate"`.

## Textures and objects (DM)

- **Surfaces** tool: pick a texture in the Library, then drag over floors, walls or objects (scale, turn and tint are in Tool settings). **One click paints** sets how much one click covers: one square (a square of floor or a metre of wall), the whole wall, the whole room (everything inside the walls around the spot; hold Ctrl for this) or the whole scene. Right click copies the look of what you click. What new rooms, walls and floors look like is set with the Room, Walls and Floor tools.
- **Finding things with tags:** the Library is sorted by tags, and something with several tags shows under each of them. Tick the boxes to the right of tags to see only what has all of them (Snow & ice + Pines), or type in the search box. **By pack** groups by the pack the files came in.
- **Tagging:** click something (Ctrl or Shift+click for more) and its tags show under the list: **×** takes a tag off, **+ Tag** gives one or makes a new one. You can also drag things onto a tag, and a tag onto another tag to put it inside. **Edit tags...** changes names, colours and keywords: whatever has a tag's keyword in its name or pack gets that tag by itself, and a tag you took off by hand stays off. Tags are kept on your computer and are the same in every world.
- **Floor** tool: **Tile** paints floor squares with the brush; **Fill a walled area** floors everything inside the walls you click in; **Fill empty ground** lays ground (e.g. grass) in a box you drag, only where there is no floor yet. Right click removes the filled area under the mouse.
- **Object** tool: pick an object (tables, beds, barrels, doors, pillars, trees, rocks, plants and more) and click to place it. Drag to move, right click removes, **R** turns it, **Shift+wheel** resizes. Furniture, trees and rocks block walking.
- **Your own textures and sounds:** press **From my computer...** next to the texture list (or **Upload sound files...** in the Sound tool, or **Add sounds...** > **Upload from this computer...** in the Music window, both for many files at once) and pick a .png, .jpg or .webp picture (or an .ogg, .mp3 or .wav sound). The game saves it in Foundry (`foundry3d-textures` / `foundry3d-sounds`) and players download it automatically. Files already in those folders show up too.

## Your character's look

- Press **V** to open the character editor. At the very top you choose what you are: a **3D model**, a **Flat picture** or an **Object**. Everything below belongs to that choice.
- **3D model:** pick a ready-made character, then change any part: head, body, arms, legs, hat, cape and what each hand holds. Each part has a colour button (x puts the original colours back), and sliders for size and build. **Random** makes a surprise.
- Look at your character from any side: drag to turn and tilt, right-drag (or Shift+drag) to move the view, wheel to zoom; **Reset view** goes back to the front. The view stays inside the room. In a very tight spot, whatever stands in the way is hidden on your screen only. **Save** and every player sees your new look; it's kept on your character in Foundry.
- **Face** tab: tick **Use a custom face**, then shape the head, eyes, nose, mouth, ears, hair, beard, horns and tusks with the lists and sliders, and pick skin, eye and hair colours. **Random face** makes a surprise.
- **Size & shape** tab: size, build, height, how far above the ground, and the proportions of head, chest, hips, arms, hands, legs and feet. **Reset** and **Default** put them back.
- What your hands hold is only for looks: attacks use the weapon from your character sheet.
- **Flat picture:** one picture that always faces whoever looks at it. **Upload...** takes one from your computer (png, jpg, webp, bmp or svg), or drop it on the window; nobody has to log into Foundry for it, and everyone sees it after **Save**. The button beside **Which one** shows all you have sent, and first your avatar from Foundry, which follows when it is changed there. Each of your characters can have its own. A see-through background (.png or .webp) looks best. The GM can do the same for creatures, and also choose from everybody's pictures, those of Foundry's actors, Foundry's folders and the Library.
- **Object:** any object or animal of the Library, or a 3D file of your own used as it is. It needs no skeleton: it hops, lunges, leans and falls over as a whole. Wrong size, or facing the wrong way? **Size & shape** has Size, Turn, Tip over and Above the ground, and **Gets along**: steps, hops, waddles, gallops, slithers, glides or floats.
- Your 3D parts are kept for when you switch back.
- **GM:** pick one or several creatures in Play mode, then **Selection > Change look...**: the same choice, **Save**. For new creatures the same three buttons are in Tool settings (Creature) and in **New creature...**. An object you made fit once starts out like that the next time.

## Animations for everybody

Attacks, hits, blocks and deaths show by themselves, on models without a skeleton and on flat pictures too. Besides those, every character and creature can talk, nod, shake its head, wave, bow, look around, jump, cheer, dance, tremble, eat, sleep, cast a spell or reach out.
- **GM:** pick one or several in Play mode, then **Selection > Animate**. Tick **Until I say stop** first to let them go on talking, dancing or sleeping.
- **Triggers:** `ACT talk` (whoever set it off), `ACT "Goblin" sleep KEEP`, `ACT "Goblin" STOP`, `ACT "Bertha" talk FOR 6`.
- **Players:** a macro (M) with `ACT wave` or `ACT talk FOR 5`.

## Your own 3D model (auto-rigging)

Press **V**, choose **3D model** at the top, then on the tab **Your own 3D file** press **Import 3D model...** (or drop the file on the game window). Any humanoid model standing in a **T-pose or A-pose** works: .glb, .gltf, .vrm, .fbx, .obj (with its .mtl and textures beside it) or .stl. The game finds the body's joints by itself, fits the game's skeleton to it and weights the mesh, so it walks, attacks and dies with the usual animations. Avaturn, VRoid and Ready-Player-style .glb/.vrm files, and 3D-print .stl miniatures (Z up, with a round base) are all fine.

- If it lies down or faces the wrong way, set **Up** or **Turn** and press **Redo**. **Base** cuts off a miniature's base (Auto guesses it).
- Arms held against the body or a long robe make the guess worse; the editor says so.
- Very detailed models are simplified to about 40,000 triangles and textures shrunk to 512 pixels, so the shared file stays small.
- An animal, a thing, or a model with its own animations: choose **Object** at the top first. The file is then used as it is.
- The hat, back and hand items still work; the Body colour tints the whole model.
- **Save** sends the model to Foundry (data folder `foundry3d-models/`), and every other player downloads it once.

## The player's screen

- Your health is the round piece at the bottom, with your Omens as dots above it. What you hold is in the bottom corners, your target under the crosshair, the turn order at the top during a fight. Messages fade; free the mouse to read the last ones again.
- **Esc > Edit HUD** moves, resizes and hides every piece, and adds hotkeys. **Reset** puts everything back. Saved on your computer.
- The look and the first layout come from the game system's rules module (`rules-bot/systems/README.md`).

## If something goes wrong

- **"No game world is running"**: launch the world in Foundry.
- **Logs:** every game writes a full log of each session in the folder `logs` beside the game (Settings > Logs opens it). A player who ticks **Send error logs to the GM** on the first screen sends it to you through Foundry: the last part when something goes badly wrong, all of it when they close the game. They arrive in `logs/from players/<player>/` beside your own game. Players should close their game while yours is still running; otherwise theirs comes the next time they join this world. Server addresses, log-in names and passwords are taken out.
- **"The rules bot didn't answer"**: check `rules-bot.log`, and check that the foundry3d module is enabled in the world.
- **The bot stops at startup**: read its message. Usual causes: wrong name or password in `config.json`, the bot user isn't a Gamemaster, it's already logged in elsewhere, or the foundry3d module isn't enabled.
- **"Foundry refused to save the scene"**: the bot's Gamemaster user needs Foundry's file upload permission (Gamemasters have it by default).
- **A user shows "(already logged in)"**: that user is logged in somewhere else, for example in a browser. Log it out there first.

The client logs in the way Foundry's own login page does. That isn't an official Foundry feature, so a Foundry update can break it. The parts most likely to change are marked "FOUNDRY PROTOCOL" in `client/foundry_link.gd`.
