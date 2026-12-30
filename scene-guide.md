# 3D Foundry Module: guide for Claude

This file ships with the module. Give it to Claude, together with your scene or project files, and Claude can help you build, edit and debug scenes without any other context.

## What the module is

A turn-based 3D game layer for tabletop RPGs, run by a live DM. Players see only the 3D game. Most rolls are automated through clicks; anything beyond that goes through the character sheet on a hotkey. Foundry VTT runs in the background for rules, characters, scripts and keeping players in sync.

It is built with Godot to run on low-end PCs, with simple scenes rather than sprawling multi-level complexes.

## How the parts fit together

| Part | What it does |
|---|---|
| Player client | Each player's only program: the 3D view, movement, clicks, and the character sheet on a hotkey. |
| DM client | Bird's-eye view for running the scene, first person on demand. The inactive view shows in a resizable side window. |
| Foundry server | Rules, character data, scripts, saved scenes, and a token for each character on a blank grid to keep positions in sync. Maps and gameplay are never stored there. |
| Rules bot | A separate GM user, logged into Foundry by a headless browser on the host. It places and moves every token, makes every roll, runs scripts, relays positions, and tells clients which scene to load. |

Only the person hosting Foundry needs a Foundry license. Game-system content belongs to its publishers and follows their terms.

## Where models and textures come from

The asset library (library objects, wall kits, library textures, modular characters) ships only with the GM's copy of the game. When the GM saves or shows a scene, the rules bot copies the library files it uses into Foundry's data folder, `foundry3d-library/` (one folder shared by all worlds). Players' copies download just the files the shown scene and the characters on screen use, keep them in their own cache, and load them from there next time. A file Foundry can't give shows as a plain purple box (objects), a plain wall (wall kits) or a stand-in character until it arrives, and the player's log names it. The first visit to a scene can download a lot (library textures are large); later visits use the cache.

## Joining a game

1. Paste the Foundry server URL into the client. No extra ports or settings are needed beyond a working Foundry server.
2. Pick your Foundry user from the list and enter its password, if it has one. Each player needs their own Foundry user, which the DM creates in Foundry as usual.
3. The rules bot puts you in the character assigned to your user in Foundry (or the one with your user's name) and places its token. If you have none, you first get a screen to make your character: roll one, start blank, or pick one you own. The GM sees "Making a character: ..." meanwhile and can also give you one, which then appears on that screen. "You are ..." at the top right of the screen always says who you play; Game menu > Edit HUD moves or hides it. Your login only identifies you; the rules bot does everything else.

**The GM** picks who joins: **Bot and GM**, **Bot only** or **GM only**, then clicks the button; nothing starts before that. Without a rules bot the GM can build scenes, which are stored once one is there; players can only join while one runs. **File > Launch bot** starts it later.

Disconnected characters stay where they stand in the 3D scene, marked "(disconnected)"; the GM can play them (Play as) or remove them (Delete), and they survive a restart of the GM's game. Reconnecting shows the user list again.

**When the connection drops:** the game stays on the screen, says so at the top, and goes back in by itself, players and GM alike. If the rules bot stops or hangs, the GM's game starts it again and everybody joins it again by themselves. A fight goes on where it was: the same order and round, whose turn it is and what is left of it, and rolls that somebody still owes. It also waits when the game is closed in the middle of it. You never have to close the game for it: the GM leaves with **File > Leave game...**, players with the Game menu (Esc).

Moving characters as the GM (Play mode, Select): drag a player's character, a creature or a vehicle to put it somewhere at once, through walls too (in caves: on the floor you see under the mouse); right click the ground and whoever is selected walks there. Shift + click or a box selects several, players and creatures together. It works on anybody's turn and for disconnected players. While the GM walks a character its player can look around, but not walk.

### Several characters for one player

- The GM picks a character or creature in Play mode and opens **Give to player** in the Selection window. Ticked players can play it, besides their own; another click takes it back. This is Foundry's own ownership, so a character shared in Foundry works the same.
- A player with two or more characters gets their portraits at the top left. A click, or X / Shift+X, puts them into that character; the view goes along. One that isn't in the scene yet comes in beside them.
- **New character:** in the Characters window (Game menu or the sheet), **Roll a random character** draws from all classes the game system's generator offers, classless included; untick classes to leave them out, or pick one class in the list above. The finished character shows first: **Play** it or **Roll again**. In Mörk Borg there is no rolling again: the first roll stands, and still waits there after leaving the game.
- **While the old character lives,** a warning comes first, and the GM has to say yes: Allow, Allow and keep the old one, or Forbid. Once the new one is finished, the old one dies and all its equipment is deleted for good, unless the GM keeps it. Until then nothing happens to it, so a player can still back out. A first character, and a new one after a death, needs no permission.
- **The GM's rules for this:** File > Settings > **Gameplay**. New character while playing one: ask me each time, always allowed (the old one dies, or is kept), or not allowed. **No re-rolls:** on or off; while it is on, ticking a player's name lets them roll once more.
- **Large pictures:** when a character's or creature's picture is above the limit (10 MB, Settings > Gameplay > Character pictures up to), the GM is asked "Show it" or "Don't show it". Until then everyone sees the 3D figure. "Ask again about refused pictures" in the same place takes back every no.
- **Other questions to the GM:** the GM is also asked "Allow" or "Don't allow" when a player shares a 3D model over 100 MB, shares a picture file over the same limit as above (after "Allow", the player sends it again), adds an eye height when 5000 are stored already, or has sent logs of more than 1 GB (until the GM allows more, the oldest are deleted). An answer counts until the game is started again.
- **Feats with a macro (Mörk Borg):** a feat runs a macro of the world only when a GM wrote it and no player may edit it. Otherwise the roll log says why nothing ran. Macros from compendiums always run.
- **Creatures belong to the character, not to the player.** A creature given to a player belongs to the character they are in at that moment, and stays with that one when they play another. When that character dies or is deleted, the creature is nobody's again and stays where it stands, until the GM gives it to somebody. If the character comes back to life, so do its creatures.
- The characters a player isn't in stand still. In a fight each has its own turn, movement and attacks. Rolls for any of them come to the player, whoever they are in. X goes straight to the one whose turn it is.
- All of them come along when the GM shows another scene, and a player who rejoins is back in the one they played last.
- The GM can take a further character out of the scene with Delete; it comes back when its player clicks its portrait.

### Animals and vehicles

- **Telling followers what to do:** click your follower (Shift + click for more), then right click the ground to send it there, or somebody to have it go up and attack once. It then stays; Z calls all of them back to you. In a fight a creature does this on its own turn, as far as it can. For everything else play it yourself (its portrait, or X).
- **Starting animals:** when a new character starts with a donkey, monkey, dog and so on, the animal comes into the scene, follows its player and can be played by them (portraits at the top left). Characters made before this, and imported ones, keep theirs as items.
- **Starting carts** come as vehicles. Any creature can be made one: pick it in Play mode, then Selection > **Vehicle or mount**.
- **Hauled / Self-propelled:** a hauled one only moves when somebody pulls it. Any character or creature can pull any hauled one, whatever its size. **Rideable** is a separate tick.
- **Pull:** E beside it, E again to let go. It stays where it is let go, with everything in it. A character needs both hands: what they hold is put away, and they let go when they draw something or attack. Untick "Takes both hands" to change that for one vehicle.
- **Let an animal pull:** "Pulled by" in the settings; then your hands are free.
- **Breathing and walking:** a model without animations of its own breathes and steps along as a whole. Carts and other vehicles don't: they stand still and glide. Pick one or several and tick or untick **Breathes and walks** in Selection (GM); **Set for its kind** does the same for all creatures of that kind, placed already or new.
- **What it carries:** I beside it. Put things on it and take them off; they move between the Foundry actors.
- **Objects you placed in Scene mode:** pick one and tick **Vehicle or mount** in Selection. It keeps its look, place and name, can now move, and gets the same settings (seats, speed, hauled and so on). Undo makes it an object again.
- **How you sit:** press V while riding, then the tab **Seat**: height, forward or back, right or left, turn. Save keeps it for that animal or vehicle, also next time.
- **In a fight** getting on a mount or vehicle costs the action. Getting off is free.
- **Weight:** everybody on it, all they have with them and what lies on it count. Too much shows an orange line and one message to the GM and the riders. It never keeps anybody from anything. The GM can set "Carries up to" under the settings; 0 = by the game system's rules. In Mörk Borg a person counts as 10, a number of ours in `rules-bot/systems/morkborg/data/load.json`.
- The same settings are on the character sheet (C) of its player, under Animals and vehicles.
- When the GM shows another scene, what somebody pulls comes along. A parked cart stays behind.

### Torches

- A torch burns while it is held. **L** takes your torch in the hand, and puts it away again. What was in that hand is put away for it and comes back afterwards.
- **Which torch, which hand:** at the top of the tab Items of the Character window (C). The left hand at first.
- **Putting it down:** **P** takes your torch to where you look: on the floor, a wall, a ceiling, a table, up to 5 squares (7.5 m) away. The mouse wheel turns it, a click puts it there, a right click keeps it. It burns there for everybody, and is gone from your inventory. **Place** in the Character window does the same with any item you carry, and goes on a hotkey too; Shift + click puts down the whole stack.
- **Moving it, putting it out, taking it:** look at it and press **P**: it is in your hand again, a click puts it where you look, a right click leaves it where it was. Press **P** once more for exact work: arrows move it, rings turn it, and a small bar has Lit, Take and Done. **E** takes it at once. Every player within reach can move it or take it, whoever put it there, you as the GM too.
- **Throwing:** **Throw** stands beside Place on the tab Items, and can go on a hotkey. A line shows how it flies, the ring where it lands, the circle around it where a miss comes down. A click throws, a right click keeps it. If somebody stands there you are asked: to hurt them, or to pass it to them.
- **The dice decide where it lands** (Mörk Borg: Presence, DR 12): right there, up to 1 square off, or up to 2 on a fumble, never through a wall. Whoever stands where it comes down is hit by it, whoever it was meant for. A good pass goes straight into the other one's inventory, a bad one lies on the ground. A weapon does its own damage, anything else d4. A burning torch lights its way while it flies, and goes on burning where it lands.
- **How far:** light things 18 m, medium ones 9 m, heavy ones 4.5 m. The GM changes that in Settings > Gameplay, where Strength and weight can decide too. How heavy an item counts comes from its weight in Foundry; the GM changes it with **Thrown as** (Item tool, or Selection of one that lies there), also to "Can't be thrown" (the Throw button of these things goes away) or to **Ask me**: the first time a player wants to throw one, the GM is asked, and the answer counts for every item of that name.
- In a fight, throwing something to hurt somebody is your attack; passing it, or throwing it on the ground, is an action.
- **What an item looks like:** by its name at first (a rope is a rope, whatever the game doesn't know is a chest). The GM changes it with **Looks like** and **Animation**, in the Item tool for the next one, or in Selection for one that lies there. **Set as default** makes it count for every item of that name, wherever it lies and whoever puts it down.
- **How far players reach** (7.5 m) is in Settings > Gameplay.
- What lies in a scene stays there when the party goes on. The GM picks it with Select like any laid item (Lit is in Selection); if the scene is deleted, everybody gets their things back.
- **Every item has a light of its own**, so a lamp shines differently from a torch. Items that give light say how far in the list ("light 3 m, dim 6 m"), with a dot in the light's colour. Whatever gives light can be your torch.
- **The GM sets the light:** pick an item with the Item tool, or one that lies in the scene, and change bright, dim and colour. It counts for every item of that name. "Gives light when held" makes any item shine. For a single item of somebody: Stats and items, under Light.
- Lamps, candles and other objects of the scene show their light in Selection too. It counts for every object of that kind.
- **Either hand:** weapons, shields and torches go in the left or the right hand. **To left hand** / **To right hand** on the sheet moves one over; what was there changes places with it. A weapon in each hand works too. The GM has "In hand" in Stats and items. How it looks is in the character editor (V): both hands list everything, **Swap hands** changes them over, and attacks swing the hand that has the weapon.
- A torch goes with a one-handed weapon, not with a shield beside that weapon, a bow or another two-handed weapon: taking up one puts the other away. Shooting a bow from the sheet puts the torch away too.
- In a fight a torch takes the second hand, so there is one attack less, as with a shield.
- A light the GM set on a token in Foundry works without anything in the hand.

### Ammo

- A shot uses up one arrow, bolt or sling stone, and without any left a character can't shoot. Bows take arrows, crossbows bolts, slings stones. If you have several kinds, pick one at the weapon on the tab Items.
- It counts for weapons with "Uses ammo" ticked (Stats and items). Nobody counts the ammo of creatures.
- **The GM can switch it off:** Settings > Gameplay > Track ammo. It is the same setting as Foundry's own "Track ammo".

### Carrying too much (Mörk Borg)

- A character can carry Strength + 8. Whoever carries more has DR +2 on Strength and Agility tests, melee attacks and dodging included.
- The character window (C) says "Carrying 15 of 9" on the tabs Character and Items, and how much is too much. On the tab Items each thing shows what it counts: its weight times its quantity, rounded up, so 20 arrows of 0.5 count 10. What is in a container counts with the container; a container that weighs 0 counts for nothing, nor does what is in it.
- **Changing a weight:** click the thing on the tab Items and type the number at **Weight** (for several: **Weight of one**). Players can do that for their own things at any time, also in a fight. The GM does it in Selection > Stats and items. It changes that one item in Foundry, and also how far it can be thrown when that goes by its weight.
- **The GM can switch the penalty off:** Settings > Gameplay > Penalty for carrying too much. It is the same setting as Foundry's own "Apply Overcapacity Penalty". The window still shows how much they carry.

### Getting Better (Mörk Borg)

- A character gets better only when the GM says so. The GM picks one or several characters in Play mode and presses **Gets better** in Selection, or **Party gets better** in Combat for all living ones. Each press gives one.
- The player opens their character (C) and presses **Get better...** when they like. It rolls hit points, abilities and what is left in the debris with the Foundry system's own rules, and uses one up. A scroll that turns up is put among their things.
- **At the start:** Settings > Gameplay > Getting Better at the start = how many each character has from the beginning. It also counts for existing characters who were never given or used one. The exact number of one character: Selection > Stats and items.

### Bodies

- The dead stay where they fell, creatures and characters, also when the players come back to the scene later. Only the GM removes one: pick it in Play mode and press Delete.
- Walk up to a body and press E to see what it carries. **Take** takes one thing, **Take all** everything, silver included. Esc or walking away closes it.
- The things move to your character in Foundry. Several players can search one body; whoever is quicker gets it. During a fight you can look any time, but take only on your turn.
- A character who is down but not dead can be searched in the same way.
- The game's own skeletons carry a few things from the start. Change them in Foundry (folder "3D Enemies") for all new ones, or on one creature.
- To put something on a creature beforehand, use Selection > Stats and items....
- **What is this?** Click anything in the scene. The GM's Selection window shows its name, picture, description and everything that can be done with it; if it was closed, it opens by itself. Players get a window of their own for characters, creatures, bodies, items, doors, vehicles and objects, with buttons such as Take, Open, Search, Trade or Attack; a grey button means "Come closer". Names the GM hides stay hidden there.
- **Everyone** in the GM's top bar lists all characters and creatures in the scene, the dead too: a click picks one and goes there.
- The Item tool (Play mode) lays an item on the floor or ground you click. With Select, in Scene or Play mode, click a laid item to pick it: drag it, or type its Position in Selection; Delete or **Take away** removes it, Ctrl+Z brings it back. Players take it with E. A picked item has the same arrows and rings as objects have in Scene mode, so it can stand on a shelf, hang on a wall or lie on its side; Rotation and Size are in Selection too. Dragging the item by its middle puts it back on the floor.
- **How things lie: Place surface...** (Objects tool, Item tool, or Selection for something picked) opens a window with the object by itself. Choose Floor, Wall or Ceiling, then click the side of the object that goes there, or turn it with the rings; "Off the surface" keeps it at a distance. Save counts for every one placed from then on, in all scenes, and lays the picked one like that at once. If only one surface is set, it counts on the other two as well. What is put on an object lies as on the surface that object is on; **Counts as** in Selection makes a single object a floor, wall or ceiling of its own.
- Beside a door or a laid item, look at the body to search it; otherwise E uses the door or the item.
- **Several things in reach** (items lying close together, a door beside a chest, two bodies): turn the mouse wheel to go through them. The one E would use shines, and the text says what E does with it.

### Names and hit points of creatures

- Players see nothing above a creature until the GM shows its name. This goes for friendly ones too, for new ones, and for all that were placed before. In texts such as the turn order it is "Unknown Creature".
- One or several: pick them in Play mode, then Selection > **Name shown to players**. All in the scene: World window in Play mode, **Show all names** / **Hide all names**. It can be switched back at any time and stays as set after a restart.
- It is Foundry's own setting of the token ("Display Name"): "Hovered by Anyone" and "Always for Everyone" show it in the game too.
- **Names** in the bottom line only switches the names on the GM's own screen. While the GM plays a character, they see what its player sees.
- Hit points of creatures are never shown above them or told to players. The GM finds them in Selection.
- Players' characters always show their names.
- Nothing stands above the dead. Click a body to aim at it, and its name shows, if it was ever shown to players.
- **Light** in Selection (Play mode) says how well lit the picked ones are: fully lit (within a light's bright range), low light (within its dim range) or darkness. Walls, shut doors and floors stop light; furniture doesn't. The scene's Base light counts as well: above 10 % it is low light everywhere, above 50 % fully lit. Without Lighting everything is fully lit.

### What a kind of creature looks like

- Pick a creature in Play mode > Selection > **Change look...**. **Save** changes only that one. **Save as default for this kind** also makes every new creature of that kind look the same: picture or model, size, height and shape. Those already placed change only if you tick the box below.
- Several creatures picked: each gets only what you change (the size, say) and keeps its own picture.
- **Imported models are for everyone:** a 3D model the GM saves on a character or creature can be chosen by players too, in the character editor's figure list, or under Object > Shared models. The GM takes one out with the tick "Players can choose this model"; whoever already looks like it keeps it. Models from before this appear once the GM saves a look with them again.
- **Looks of its kind...** is the list new ones draw from. Each look has its own size and height there, and **Edit...** opens it in the character editor.

### Dead characters

- A dead character leaves the portraits once its player goes on to another one. In the Characters window the dead are listed apart, at the bottom.
- In Mörk Borg each gets a gravestone with its name near the spawn point of every scene, for everyone to see. Up close it says who they were and what killed them. Nobody bumps into the stones, and they are never saved into a scene.
- They stand in rows on free ground, clear of walls, doors, stairs and ways out. In a cramped place some stand further off, and when a scene is full the rest are left out there.
- Brought back to life in Foundry (hit points above 0), the character is back in the portraits and its stone is gone.
- The GM: World window in Play mode has **Gravestones** (on or off for everyone) and **Clean up...**, a list of all characters, gravestones and bodies.
- In Clean up, tick what should go and press **Remove ticked...**, or press **Remove everything dead...**. It says how many of what will go and asks once. Removing a character deletes it from Foundry for good, with its gravestone and body; this can't be undone. A gravestone or a body can also go alone, and then the character stays in Foundry. Living characters are marked ALIVE and only go when ticked by hand. Nothing is ever cleaned up by itself.

## What happens on an attack

1. A player clicks a target (any character, other players too) and presses a weapon's Attack button. Esc or a click on nothing clears the target. The GM selects a character or creature, presses one of its attacks or abilities and clicks the target, or right-clicks a player. Walls, shut doors and too much distance stop an attack; it isn't used up then.
2. An attacked player is asked to roll: first to dodge, then, if hit, for their armor. At exactly 0 HP they are asked for the Broken roll on their screen, however they got there (also when the HP is changed in Foundry). With Omens left, each question also offers what an Omen can do there. There is no time limit.

   At 0 HP the player's character falls over and their view rises above the body, where a reaper only they can see watches them. With hit points again they get up. If the character dies, the reaper comes for them, the screen goes black and they are offered a new character or another one of theirs. What counts as down or dead, the words and what follows are in the game system's rules (Mörk Borg: `data/death.json`).
3. The dice are rolled in Foundry by the system's rules, and show up in its chat and, with the dice themselves, on everyone's screen. **T** opens chat and dice with every roll so far (the DM has the window Chat and dice, and the rolls also in the Combat window). There everybody can write, whisper, roll dice of their own (for everyone, or secretly for the DM) and draw from Foundry's roll tables. A player gets the tables they have at least Observer permission for in Foundry; give it there to share one. The DM can hide rolls: **Players see new rolls** in the Combat window for all of them, **Hide roll** on the "Waiting for ..." line for one, **Hide from players** for a roll already made. Players then see only what comes of it, such as damage, and it is whispered in Foundry's chat.
4. Everyone sees who the game waits for. The GM can call the attack off, or play a disconnected player's character (Play as) and answer for it.
5. The 3D client animates the result. The DM can undo it in the Combat window.
- Creatures can attack each other: the GM picks one in Play mode, presses Attack... and clicks a character or another creature. A right click on a player attacks only with hostile ones.
- While a fight is on, creatures that are not in the turn order wait. The GM can move them, press "Act now", or add them to the fight.

## Movement and scenes

- Positions are sent once a second. Other characters appear one second behind, moving smoothly. Your own character moves instantly.
- Scenes are saved on the host's PC and in Foundry. When the DM loads a scene, every client downloads it and its textures automatically.

## Player modes

- **Free explore:** players move as they wish. Triggers are active.
- **Turn-based:** for everyone in the fight, movement and actions are locked until it is that character's turn. The DM decides who is in it: the Combat window has an In / Out button for everyone in the scene, before and during the fight. It starts with the players and the creatures selected on the map; creatures placed later stay out until the DM puts them in. The players roll the initiative (the first to press the button rolls for the group, or each for their own character). A trigger can start turn-based mode: `TURNS START` with only the players, `TURNS START WITH "Skeleton Minion" "Troll"` with those creatures too, `TURNS START WITH ALL` with every creature in the scene.
- **Rolling for a player:** while a player is asked for a roll, the DM sees "Waiting for ..." with "Roll for them". It makes that roll and all that follow from it (dodge, armor and so on), spends nothing, and works for disconnected players too.

## Pointing and measuring

- **Ping:** shows a spot to everybody who is in the scene, with your name and an arrow for whoever looks elsewhere. GM: hold the left mouse button still on the map (Play mode), or press B. Players: middle click, or B.
- **Measure:** U, or the Measure tool on the GM's left strip. Click one point, then another (or drag): the straight distance through the air in metres, heights included. On a character it counts from where they stand. A player sees the distance from themselves until the first click. Only you see your line. Right click (GM) or Esc takes it away; U again ends it.
- Both keys can be changed in Settings > Controls.

## DM modes

| Layer | GM mode | Scene edit mode |
|---|---|---|
| Characters | Selectable | Not selectable |
| Items | Selectable | Moves with locked element |
| Lights | Selectable | Moves with locked element |
| Walls | Locked | Movable |
| Floors | Locked | Movable |
| Ceilings | Locked | Movable |
| Background | Not selectable | Selectable |

### Locking and orientation

- **Auto-lock:** a placed item or light locks to the scene element it is dropped on, unless auto-lock is turned off. Moving that element moves everything locked to it.
- **Manual lock:** you can choose which scene element any placeable locks to.
- **Auto-orient:** a placeable rotates to fit its surface. A table placed on a ceiling stands with its feet on the ceiling.

## Building scenes (scene edit mode)

What works today: log in as a Gamemaster user (marked "(DM)") to get the bird's-eye view. Tab switches GM mode and scene edit mode. Paint floor squares and walls on grid lines (left-drag paints, right-drag erases), then save the scene by name. Pick a saved scene and press "Show selected scene to players": every player downloads it from the Foundry server and keeps a local copy. Scenes are stored in Foundry's data folder under `worlds/<world>/foundry3d-scenes/` as JSON files listing floors (`[x, z]`) and walls (`[x, z, axis]`, where axis `x` means the wall runs along X). The rest of this section is planned.

- Drag and drop walls, ceilings and floors. Edges snap.
- Click two edges, one after the other, to snap them together without dragging.
- After placing anything: rotate, scale, offset position, mirror, and the other standard adjustments.
- **Look around something:** drag with the middle mouse button. The camera turns around what is picked, if it is on the screen, else around the spot you clicked, also high up on a wall or roof.
- **The camera has no limits:** it can look straight up and go under floors and the ground.
- **Where new things go:** "Goes on" in the tool's settings, for objects, pictures, effects, lights, sounds, trigger zones, checkpoints, the spawn point, creatures and items. "What I point at" = the floor, roof or object under the mouse. "The build level" = the height you are building at (PgUp / PgDn), also in empty air. Creatures always stand on the floor nearest to it.
- **Smoke on a chimney:** an effect stays at the height of what you click.
- **Move anything:** pick it with Select and pull the coloured arrows; the rings turn it around its middle. On an object they lie along its length, width and height, however it is turned; T, or the button "Gizmo: own axes" in Tool settings, switches to the world's directions: there the arrow that points up always moves it straight up and down. Dragged along a surface, a thing follows its curve (Free place off). Walls, rooms, stairs, doors and effects too. Doors slide along their wall and go along when the wall moves.
- **Grid:** the see-through grid shows the height you are building at. PgUp / PgDn go one storey up or down; the Grid switch on the bottom line hides it.
- **Cellars:** PgDn goes below the ground too, and the build level can be typed as a minus number. With Hide above on, the ground disappears while you work under it. Rooms, walls, floors, objects, lights, trigger zones, checkpoints and creatures work there as above. For the way down, go back to level 0 and draw stairs with a minus number as their climb. The ground above the stairs stays closed to the eye, but everybody can walk down through it; lower it there with Terrain if you want to see a hole. Give a cellar a roof, or one sees the sky from inside.
- **Roofs are hidden or in the way?** Roofs is on the bottom line and in the View menu; Show roofs is also in the Roof tool.
- **Ceilings:** Roofs off hides roofs only from above. Zoom into a room and its ceiling is there; drag it with the middle mouse button to look up. Click it with Surfaces to paint it, or with Objects to put something on it. A room's ceiling and roof are one surface with one texture, so painting one changes both. From above, turn Roofs on and click the roof. Things that hang (stalactites, or Mount set to the top) go to the ceiling also when you click the floor or roof from above.
- **A room on top of a room:** PgUp, then draw it. The storeys meet. Older scenes can have a gap of half a metre: pick the upper room and pull it down.
- Auto-scale button: fits a wall to one dimension of the floor it sits on.

### A 3D model as the whole scene

File > New from 3D model... takes a building or a whole place made in a 3D program and makes it the scene. World > 3D model does the same for the open scene, and holds its Size, Turn, Height and Up axis.

- **Its real shape counts.** Players and creatures walk on its floors, porches, stairs and slopes, on every storey, and through its open doorways. Its walls and railings stop them, and stop sight and light. Glass (see-through material) stops them but not sight.
- Everything else goes on top as in any scene: spawn points, lights, triggers, creatures, objects, stickers, more walls.
- **File:** .glb is best; .gltf, .vrm, .fbx, .obj and .stl work too. Files of Blender, Cinema 4D, 3ds Max, SketchUp ... have to be exported as .glb first. There is no size limit; big files take a while to upload, and the bottom line shows how far it is. Players download it from Foundry once.
- **Export without compression** (Draco, meshopt, KTX2); the game says so if it can't read one. .gltf files need their pictures and .bin beside them; .glb has everything in one file.
- **Units:** 1 unit = 1 metre, up is up as the export makes it (glTF: Y up, which exporters do by themselves). A square is 1.5 m. If the size is wrong, change Size in World: 30.48 for a model made in feet, 2.54 for inches, 1 for centimetres.
- **It lies on its side or stands on its head?** Change Up axis in World. .stl files start with Z, all others with Y.
- **.obj files** name their pictures in a second file, the .mtl; send that and the pictures along, all in one folder. Without it the game takes the only picture in that folder, or the one called like the model, and otherwise asks which picture the model wears.
- **Walking:** a player is a body half a square (0.75 m) wide. Doorways should be at least 0.9 m wide, steps at most 0.6 m high, slopes at most 60 degrees.
- **Ladders:** parts with "ladder" in their name are climbed by walking at them, however steep they are, by players and creatures. They lead to the floor at their head.
- **Doors that open** (not in .stl files, which keep no names): make each leaf an object of its own whose name begins with "door", for example "Door_front", with its origin at the hinge. Add "slide" to the name for one that slides. The frame stays a part of the wall. They open with E, can be locked, and scripts can use them. "Find its doors" in World looks again.
- **Names that mean something** (as in Godot and Unreal): ending in "-colonly" or beginning with "UCX_" = not seen, but in the way; ending in "-nocol" = seen, but not in the way.
- **A newer version of the same model:** choose the file again. It takes the old one's place and keeps size, turn and the doors with the same names.
- **Not taken from the file:** lamps, cameras and animations. Use the Light tool. Parts below the ground (cellars) can't be entered, as the world's ground is solid: raise the model with Height instead.
- Its surfaces keep their own textures: Surfaces doesn't paint them, Stickers stick to them.

### Procedural generation

Pick the textures and items allowed, click the button, and the scene builds itself. It handles interiors (buildings, caves) and exteriors (open areas with trees).

**Construction** chooses how walls are made: Modular (the village pieces with timber, windows and corners) or Procedural (shapes the game makes itself). Modular walls take any texture from the Library on their sides (**Walls**) and at their foot (**Wall base**); the timber stays as it is, and **Roofs** is the texture of roofs, stairs and foundations. "Own look" is the pieces' own.

**Groups:** press **+** beside Floor, Wall style, Walls, Wall base or Roofs to add one more. Each house then draws its own from the group; click the button to say how often each comes up, or to take one out. In dungeons and caves each room draws its floor, and the walls are the same all over the map. Another choice of textures keeps the streets and rooms of a layout number. Presets keep groups.

**Landscapes:** What to make > Landscape gives open country: hills and valleys, lakes, rivers, woods, rocks, paths and level clearings, running down to the flat land around it. Everything is in metres. Players start on the first path; paths cross rivers in shallow fords. "More about the land" has the sizes. The clutter style decides what grows: Wilderness, Autumn woods, Dead land, or your own. Many trees cost speed on weak computers: a larger "Tree to tree" or a smaller area helps. Afterwards all of it can be changed by hand like any other scene.

**Large maps take time:** the game goes on while a map is made and built. **Stop** in the middle of the screen, or Esc, ends it at any time, and the scene is again what it was. The same works while a building is put down and during a big undo or redo.

What it strews about is yours to decide: **Edit...** beside **Clutter style** in the Generator opens the Clutter window. Changes count at once, in every world.

- **Clutter lists** are sets of objects. Fill a list with tags, with parts of file names, or by hand from "All objects" (pick, then Add; or drag). The x takes an object out, and it stays out. "How often" says how much each one comes up: 2 is twice as often as 1, 0 is never.
- **Clutter styles** say which lists, or single objects, go where: dungeon rooms, houses, caves, stalagmites and stalactites in caves, outside, round houses, the town square, lights, fences, house walls. "Amounts and sizes" sets how many and how big.
- Lists and styles can be made, copied, renamed and deleted, also the ones that came with the game. "Restore deleted" and "Reset..." bring those back.

### Caves dug out of rock

In the Generator pick the preset "Carved cave", or Kind: Cave with Caves: Carved.

- There are no storeys and no stairs. Chambers lie at different heights, and the tunnels between them climb, dip, wind and sometimes turn over themselves. Every slope can be walked, by players and creatures.
- **Climb** = metres from the lowest chamber to the highest. 0 = the whole cave at one height.
- **Chamber height** is the average. **Height variation** makes some chambers low and others high vaults, and tunnels lower and higher too; 0 = all the same. **Tunnel width variation** does it for the width of tunnels. Nothing gets too low or too narrow to walk through.
- **Loops** = how many extra tunnels lead to chambers a second way, over and under the others. 0 = one way only.
- **Hallway length** 0 = chambers melt into each other without tunnels.
- Whatever you place by clicking (spawn points, checkpoints, trigger zones, lights, creatures ...) lands on the cave floor you see under the mouse, at any height. Zones painted in one passage don't count in another above or below it. Spawn points placed wrongly before have to be placed again.
- PgUp and PgDn go through the cave's heights in steps while you build, so you can place things at each of them. The Carve tool changes the cave by hand.
- Caves you saved earlier stay as they are. Generate makes a new one.

### Stalagmites, stalactites and cave columns

- The cave generator puts them in by itself. How many, how big and how high: **Edit...** beside Clutter style > the style > Amounts and sizes > "Stalagmites, stalactites, columns" (the number per square counts times the Generator's Clutter). Which ones: "What goes where" > "Caves: stalagmites, stalactites, columns".
- By hand: search the Library for "stalagmite", "stalactite" or "cave column" and place it with Objects. A stalactite hangs from the ceiling over the spot you click; a column reaches from the floor to the ceiling.
- They look like the cave wall beside them and change with it. Selection > Texture gives one its own; Size, Height and Rotation (X and Z lean it) are there too. "Shape number" is another shape.
- Standing ones stop walking, light and sight when they are big enough; low ones are stepped over. Hanging ones stop nobody from walking. The generator keeps the ways between chambers, the slopes and the spawn point free.
- In Play mode with Roofs off, hanging ones are hidden along with the ceiling.

## Trading

- **E** in front of another player's character asks that player to trade. When they say yes, the window opens on both screens: tick what you give, or set how much of it. Giving something away is a trade in which the other one gives nothing. It also works with neutral and friendly creatures: the GM answers for them (or whoever plays them).
- Everything changes hands at once, when both have pressed **Agree**. Any change takes both agreements back. If somebody leaves before that, everybody keeps what they have.
- What can be traded is what can be taken from a body. A character of your own that you aren't playing needs nobody's yes.
- In a fight, only on the turn of one of the two. Reset turn takes the trade back; if the other one has used the things up already, the trade stays.

## Rename a scene

- **File > Rename...** gives the open scene another name; **File > Open...** has Rename... for any other. Everything in the scene stays with it, and you can do it while players are in it.

## Reload scene

- **Reload scene** (top bar) makes the scene anew on your screen and for every player in it, as if everybody had left and come back. Use it when something looks wrong on somebody's screen. Where everybody stands, a running fight, opened doors and triggers that have gone off stay as they are.

## Log-in picture

- **File > Log-in picture...** sets what everybody sees behind the log-in screens, for the whole Foundry world. Pick one of the pictures in Foundry, or send your own with **From my computer...**; 1920 x 1080 or larger looks best. "The usual one" takes it back.
- Without one, the picture set for the world in Foundry shows (Setup, Edit World, Background), else the game system's, else the game's own.
- Players need nothing for it: it comes from Foundry once they have entered the address.

## Handouts

- **Handouts window** (Scene and Play mode): the journal of the Foundry world. Pick an entry, or one page of it, choose Everyone or Some players, and press **Show**: it opens on their screens, and they can open it again with **N**. **Take back** closes it to them.
- Showing sets the permission Observer in Foundry. Whatever players may read there is in their list, also when it was set in Foundry. Secret blocks stay hidden until revealed in Foundry.
- **New...** makes one from a picture, words, or both. Tables, headings and links: write the entry in Foundry; the game shows it. A PDF or video page only opens in Foundry.

## Music and ambience

- The game itself plays the music, for everyone and everywhere in the scene, on top of the sounds placed in it. The files and playlists are kept in Foundry, but Foundry stays silent: Play and Stop are only in the game, and pressing Play in Foundry does nothing. A sound in Foundry's Music channel is music; every other channel is ambience.
- **Music window** (both modes): playlists on the left, the tracks of the picked one on the right. What you rarely need is folded away under "More".
  - **Make a playlist:** press **+ New** beside MUSIC or AMBIENCE and type its name. Then **Add sounds...** lists every sound in Foundry, in a playlist or not: tick the ones you want and press Add. ▶ there lets only you listen. **Upload from this computer...** sends as many files as you like; you can also drop files or whole folders on the game while the Music window is open. Files that can't be used are named, and the rest still go through.
  - **Play:** ▶ in front of a playlist or a track plays it for everyone, ■ stops it. Any number of playlists play at once; starting one never stops another.
  - **Tracks:** drag them to change their order, or onto another playlist to have them there too. Ctrl or Shift picks several.
  - **More about this playlist:** Music or Ambience (music makes room for music for fights, ambience goes on), and how it plays: In order, Shuffled, All at once (ambience made of layers), or Each on its own (Play starts the picked tracks; they add up). They are Foundry's own playlists, so all this shows there too.
  - **More about the picked track:** Loop (the next one doesn't come), its own fade, Listen (only you hear it) and Copy to...
- **Volumes:** **Global** counts everywhere for everybody: **Master** for everything they hear, and Music, Ambience and Effects each; **This scene** only in the scene you are viewing (it is saved with it). Every playlist has its own, and so has every track in it; with several tracks picked, dragging the slider of one sets them all. They multiply: turning up any of them makes it louder, one at 0 silences it, and it is as loud as the file only with all of them at 100. All players hear a change at once. What each person sets in Settings > Audio (Master volume and the others there) is only for their own computer and counts on top.
- **Rain and wind** of the scene's weather belong to no playlist. Their volume stands under AMBIENCE while they can be heard; you can type more than 100 %. If you still hear rain with a rain playlist turned down, it is the weather's.
- If your own volume is at 0, the window says so and **Turn it on** sets it to 100 %; a player gets a line on their screen.
- **Stop all** silences every screen: playlists, sounds placed in the scene, rain and what triggers play. After that nothing starts by itself, no trigger, macro or music for fights. Playlists you play do. "Scene and trigger sounds back on" ends it, and so does showing a scene.
- **When players come to this scene, play** (Music window, in both modes; the heading names the scene): one playlist for music and one for ambience. They are saved with the scene and take the place of what plays when it is shown. If the players are there already, press **Start now**. Several playlists, single tracks or silence are under "More for this scene". Nothing chosen: the sound goes on.
- **Music for fights** (Music window, "More"): pick a playlist or tracks and add them. They start by themselves when turns begin, whoever started the fight, and the music from before comes back at the end, from where it was.
  - Play: Shuffle, In order over and over, In order once, or Only the first track over and over. Up moves a track earlier.
  - "Fights have own music" is the list for the whole world and its switch. Under "More for this scene" the scene you are viewing can have its own list, for a boss for example. An empty one leaves the music alone.
  - Start other music during a fight (you or a trigger) and it stays until the fight ends; what played before the fight doesn't come back then. Stopping the music works the same way.
- **Fades:** starting, stopping and changing sounds fades, and music crossfades. "Usual fade" (Music window, "More") is the time for every sound; "More about the picked track" gives the picked ones their own. A fade duration set in Foundry on a sound or its playlist is used, the sound's before the playlist's. Ambience that plays once starts at once, unless it has a fade of its own.
- **Triggers and macros** can do it too: `MUSIC "Battle" FADE 5`, `AMBIENCE "Rain" VOLUME 40`, `MUSIC STOP`, `AMBIENCE STOP "Rain"`, `MIX SCENE` (the scene's own mix), `MIX STOP` (silence). The name can also be a whole playlist. A script's `MUSIC` line takes the place of the music that plays.
- The game plays .ogg (Vorbis), .mp3 and .wav. Foundry's other formats (flac, m4a, aac, opus, webm, midi) stay silent in the game and are marked in the list: convert them.
- If the next scene has the same music or ambience, it plays on without starting again, also when it is in another playlist there.

## Sky, draw distance and horizon

- **World window, Scene mode:** Sky (ten skies, your own pictures, or Dark for indoors), Time of day (None = the sky's own light, a fixed hour, or the world clock), Draw distance, and what stands on the horizon: Trees, Hills, Mountains, Clouds and their height.
- **Draw distance** is for players: things begin to fade a little before the middle and are gone at that many metres. The GM's view never fades. Any number can be typed.
- **The horizon** is pictures far away. They shift a little as one walks and can't be reached. They don't show with the Dark sky.
- **An object without a shadow:** pick it (or several) and untick Casts shadows in Selection
- **One object from far away** (a tower, a volcano): pick it and tick Always visible in Selection. "Fog on it (%)" then gives it a fixed amount of fog, the same from near and far: 0 = none, 100 = only its outline. Several picked objects can be set at once.
- **Day, dusk and night:** with a fixed hour or the world clock, World shows two more buttons under Sky: **Sky at dusk** and **Sky at night**. Sky itself is the one by day. Each opens the skies as pictures, your own too; "The usual one" takes it back.
- **Own sky:** Library > From my computer, then World > Sky opens all skies as pictures, yours among them. A panorama twice as wide as high looks right; other pictures are stretched.
- A new scene has the open sky; a dungeon or cave from the Generator has none until you pick one.
- **Fog in this scene** (World window): the air is clear up to "Distance fog starts at (m)", 30 unless you change it, and thickens from there. It also hides the sky and the horizon, the more the thicker it is and the nearer it starts. The drifting mist is separate: Mist density 0 turns it off.
- Far things look like flat shapes in the colour of the horizon instead of dissolving into the sky: that is graphics quality Low.

## Travel scenes

A scene the party walks through by itself while the players talk: an endless road with scenery going by.

- **Make one:** File > New, World window in Scene mode, tick **Travel scene**. Path and Shoulder are textures; Clutter is what stands beside the path (click it for the list with "How often", + adds a clutter list or the object picked in the Library). Path width, how dense and how far out the clutter stands, walking speed and group spread are below it. Sky, hour, weather and draw distance are the scene's own, as in any scene. Save and Show to players as usual.
- **Set off:** World window in Play mode, **Set off**. It first brings everybody back onto the road, wherever they ran, also characters nobody is playing and creatures that follow a player. **Stop** halts the party for a camp or an encounter, Set off goes on from there. The speed can be changed on the way. The trip ends when another scene is shown.
- **Players can set off too** (below Set off, off at first): while the party stands, any player in the scene can start the walk with O; their screen says so. Only the GM can stop it. It counts for all travel scenes of the world.
- **Players** walk along by themselves, also while typing or with a window open. W and S let them get a little ahead or fall back, A and D move them sideways, the mouse looks around. They stay on the path and within the group's spread.
- Characters nobody is playing and friendly creatures within 12 squares come along. Neutral and hostile creatures stay where they are.
- A fight stops the trip. Set off again afterwards.
- Everybody sees the same scenery, also those who join on the way. "Another layout" places it differently. Nobody bumps into it, and none grows where a floor, a room or an object is.
- Camps and places for encounters can be built along the road: it starts at the middle of the map and goes up. The GM's camera goes along with the party while it is near it; **P** (or View > Go to the players) brings it back to them, in any scene.
- The walk goes on whatever window a player has open, also while they change how their character looks.
- Every scene opens with the GM's view over what is built in it. **Shift+Home** (or View > Go to what is built, or **F** with nothing picked) brings the view back there at any time.
- Scenery pops up instead of fading in: Draw distance is off.

## Rain and snow

- **World window, Scene mode:** Weather (Clear, Rain, Snow) with strength, wind and wind direction. It is saved with the scene.
- **World window, Play mode:** changes the weather live for everyone in the scene. It stays until it is changed or the scene is shown again; "Back to the scene's own" ends it sooner.
- It stays dry under a room's roof, roof squares, upper floors and objects such as trees and tables; through doors, windows and openings it is seen falling outside. A room without a roof is open to the sky: rain falling in a house or cave means its roof is off.
- Rain is heard on the Ambience volume, with its own slider in the Music window under AMBIENCE, dull and softer indoors, clearer near an open door or window. Snow makes no sound.
- **World clock:** Foundry's own world time, one for the whole world. World window: type a time and press Enter, step it with the buttons (+ 8 h = a night's rest), and choose Paused, Running (with a speed: 60 = an hour in a minute) or Real time. Scenes only change with it when their Time of day says World clock. "Day and night curves..." says how sky and light change over the day. It also shows in Foundry and its modules; don't let a second module run the time as well.
- **Time in triggers:** `WHEN time 18:30` needs no painted squares and also goes off when you move the time forward past it; `IF time 18:00 TO 6:00`.
- **Triggers:** `WEATHER RAIN STRENGTH 150 WIND 6 FADE 10`, `WEATHER SNOW`, `WEATHER CLEAR`, `WEATHER SCENE`; `IF weather rain`, `IF outside`, `IF inside`. **Macros** can read it: `IF outside AND weather rain`, `{weather}`, `{place}`.
- Weather has no effect on the rules by itself; a game system's rules module can give it one.
- The GM sees no rain: check the Weather switch on the bottom line. Too slow: Settings > graphics quality; Low draws fewer drops and lamps don't light them.

## Triggers

A trigger is a zone the DM places in the scene. When a specific entity, or one of a chosen selection of entities, enters the zone, an automated event fires: a sound, the start of turn-based mode, or another action. Triggers live in the 3D scene, not in Foundry.

**Distances:** `WHEN player WITHIN 3 OF "Goblin"` goes off when a player comes within 3 squares of the goblin, `WHEN player BEYOND 10 OF "Goblin"` when they get farther away than that. It is measured in a straight line from middle to middle, to where both are at that moment, and needs no painted zone. The name can be a creature, a character, an object with a name or a checkpoint. `IF WITHIN 5 OF "Goblin"` asks in the middle of a script. If several creatures are called "Goblin 1", "Goblin 2" and so on, "Goblin" means each of them and "Goblin 2" only that one. `THAT` instead of a name means the one it was measured to: `FLEE THAT`.

## Creatures that move by themselves

- **On the creature:** Play mode, pick it (or several), Selection > **By itself**: Stays, Wanders (how far around, speed, pause) or Patrols a route. **Draw route...**, then click the points on the map; right click takes the last one back, Enter finishes. **Runs away** goes with each of them: from players, from anyone, from one name, or by groups, when they are nearer than the distance you type. It is saved on the creature, and Duplicate copies it.
- **Groups:** pick creatures (and players' characters) and press Selection > **Groups...**. Type a name such as "Rats" and press Add: everyone picked is in it. Anyone can be in several. Then Runs away > From > **All but these groups** > Rats: rats run from everybody but other rats. **Only these groups** is the opposite. In triggers: `WHEN anyone NOT IN "Rats" ENTERS`, `IF IN "Rats"`, `FLEE GROUP "Rats" FROM anyone NOT IN "Rats" WITHIN 5`, `SPAWN warrior COUNT 2 IN "Rats"`; the Trigger zone tool's Add list has these lines.
- **Opens doors** (Selection > By itself, also for several at once): on, a creature goes through every door that isn't locked. Off, a shut door is a wall to it, whether it moves by itself, a script sends it or you do. Open doors and doorways it still goes through.
- **In a script:** `WANDER "Rat" WITHIN 6`, `FLEE "Deer" FROM players WITHIN 8 SPEED 4`, `PATROL "Guard" 0 0, 8 0 PINGPONG`, `HALT "Guard"`. With `WHEN scene STARTS` it begins when the scene is shown. A script's order goes before the creature's own setting until Reset triggers, or until the scene is shown anew.
- **When they stop:** in a fight, while somebody plays them, and when dead; they go on by themselves afterwards. When you drag, turn or send a creature it stays there until you press **Go on**. Dragging takes the area it wanders in along.
- They walk only while somebody (the GM or a player) has the scene open, and stop at locked doors. Painted trigger zones notice them (`WHEN enemy ENTERS`).

`ACT "Name" talk FOR 6` makes a character or creature talk (or wave, bow, dance, sleep ... `KEEP` = until `ACT "Name" STOP`).

`SHOW "Name"` and `HIDE "Name"` in a trigger's script make stickers with that name appear and vanish, such as a rune.

**Trigger zones and height:** normally a zone counts at every height above and below its squares. Painted with "Goes on: The build level" it counts on that storey only. Or set **From height** and **To height** of the trigger in Selection; with To height not above From height it counts everywhere again.

A `ONCE` trigger that has gone off stays used up, even when the same scene is shown again. **Reset this trigger** or **Reset all triggers** (Trigger zone tool's settings; in Play mode the World window) lets it go off again. Reset all also undoes what scripts did in the scene, but nothing about the players: their place, hit points and items stay.

## The player's Game menu

Esc (with no window open and no target) opens the Game menu: Character, Look, Chat and dice, Handouts, Animations, Macros, Cargo, Characters, Keys, Edit HUD, Settings and Leave game, each with its key beside it, as it is set in Settings > Controls. A click opens it. Grey ones can't open right now; hold the mouse over one to read why.

## Character sheets

- **C opens the Character window.** The figure is on the left (drag turns it, the wheel comes closer); on the right are the tabs Character, Items, Abilities, Story and Look. What stands on the first three comes from the game system's module.
- **Items:** click one to read what Foundry says about it, with all its buttons below. Search and the filters above the list narrow it down. Any button can be dragged to a hotkey.
- **Story:** "Who I am" is the character's description in Foundry, "My notes" are the player's own. Both save by themselves and stay with the character in Foundry, where the GM can read them. A text with formatting (headings, pictures) is shown as it is; **Edit as plain text** keeps only its words once something is changed. If the GM changed the same text meanwhile, the player is asked which one stays.
- **Look** (V goes straight there) changes how the character looks. If you leave it with changes that aren't saved, it asks: Save (everyone sees it), Don't save (your changes are lost) or Keep editing.
- The sheet translator imports Foundry characters or PDFs, including PDFs from online character generators. Scanned sheets aren't supported.
- It guesses what each field is (HP and so on). Reassign any field it gets wrong.
- Each finished mapping is saved. A PDF with exactly the same structure reuses it; anything else starts from the closest saved mapping.

## Hotkeys and scripts

- Build them in-game by picking steps from menus. No coding needed.
- A code editor is there if you want it.
- Scripts are saved and run on Foundry.

## Textures and objects

- The module ships with starter textures from free packs, credited.
- More can be added from the linked sites, which the module downloads and imports directly, or by placing texture files in the module's texture folder by hand.
- The texture and object lists are organised with tags. An item can have several, tags can sit inside tags, and ticking tags combines them. Tags come from keywords (matched as whole words with the file and pack name) and from what the GM gives or takes off by hand.
- **Browse...** (in the Library and in every small list of textures or objects) opens the list with large pictures, to look through. Search, tags and packs are on the left. Click a picture to see it large, tick Repeated to see a texture as on a wall, drag an object to turn it; the arrow keys go to the next, Esc goes back. "Use this" picks it; until then nothing changes, and nothing in the scene does before you use the tool.
- **Choosing one for something:** the texture of a picked object, wall, room, floor or stairs, the picture of a sticker, the Sky, what a laid item looks like, the Generator's textures and the masks are buttons that open the same large pictures at once. "Use this" or a double click on the large picture takes it; the button beside it (Original look, Plain, ...) takes the texture off. For the Generator's + and the masks, Ctrl or Shift + click chooses several.
- **Paint:** pick a texture in the Library, then with the Surfaces tool click a wall, floor, roof or object: what you click gets it. Scale, rotation and tint are in Tool settings; "One click paints" sets how far a click reaches. Right click copies the texture under the mouse. "No texture" takes one off.
- "Paint it" in the Selection window puts the texture on what Select picked; the buttons under it paint one side of a picked wall section.
- **Wall type** (Room and Walls tools): Plain, Rough (cave) with Roughness and Lump size, or Village kit with its own choices. To change walls you already have, pick them with Select and choose another type in Selection: that turns village walls into cave walls.
- **Textures on village walls:** Face texture and Base texture, under the Village kit's choices, take any texture from the Library in place of the kit's own. The timber stays. Selection has the same for walls you already have, also for several at once. To change one stretch or one side only, paint it with Surfaces: a click on the face or on the base changes that part. The inside of a kit wall has no base.
- **Ground:** the world is ground everywhere, grass at first; World > Ground changes what it is made of. The Floor tool lays other ground on it: with a round or square brush, as a box, or filling a walled area. Whatever is laid takes the place of what was there, and a room shows its own floor over the ground it stands on. Take the room away and the ground is back.
- **Erase ground:** Floor tool, Does: Erase ground (or drag with the right button). The world's own ground shows again.
- **Tiles or free:** "Snap to grid" lays whole squares; without it the brush goes anywhere. The round brush without snapping is the one for paths.
- **Soft edges:** textures meet in a sharp line unless you ask for more. Tick "Soft edges" in the Floor or Surfaces tool and what you lay fades raggedly into what lies beside it; "Width (m)" sets how far. For what is already there, use the Smooth edges tool: left makes edges soft, right makes them sharp again, with a brush, for a whole patch or wall, or for the whole scene. "Which edges" says what a click works on: all, or only those between two textures, floor to outside ground, walls to floor, wall corners, walls to roof (seen from inside), or around objects (the ground climbs up a little on the object you click). Soft edges go along when you move a room or a wall. The town generator has "Soft paths (m)".
- These stay sharp: the outside edge of roofs, stairs, door leaves, and objects standing on other objects.
- **Mask:** in the Floor, Surfaces and Smooth edges tools. "Only chosen textures" changes nothing but those; "Never chosen textures" protects them. Choose any number with "Pick on the map" (Esc ends picking) or "Add from the list...". The mask is shared by the three tools, stays until you turn it off, and is saved with the scene; undo takes back a change of it. With soft edges, a protected texture stays whole: the blend lies only on the other side of the edge. One exception: a village wall's own look, when it is the protected one, keeps a sharp edge.
- **Water:** Terrain tool > Water. Shape a hollow, set how deep the water is in the middle, click into it: it fills up to that level. Click again with another depth to change it, right click takes it away. On ground without a hollow nothing happens. Everybody can wade through water.
- **Terrain:** works everywhere. Raise / lower: hold left or right. Level: press where the height is right and drag. Equalize smooths bumps. Lower to level and Raise to level bring an area to its lowest or highest point, as a box or with the brush.
- Scatter (a tick in the Objects tool): click or drag to strew objects inside the round brush, up to "Density per 10 x 10 m". It strews the object picked in the Library, or a mix: + adds clutter lists and objects. When nothing fits, the bottom line says why.
- What new walls and floors come with is set with the tools that make them (New walls, New floors), new objects with the Objects tool (Texture).
- Placing an object: R turns the one in hand 90°, Ctrl+wheel 15°, Shift+wheel resizes it; what is already in the scene stays as it is (use Select to change that). Hold Alt to place it off the grid.
- Furniture is built from simple low-poly shapes with a texture on each face (a table is about five boxes). Foliage and small clutter use crossed flat images.

### Pictures as scenery

- **Place:** the Pictures tool: pick a picture in the Library ("From my computer..." adds your own), then click the ground or a wall. Upright it stands facing you, or hangs flat on the wall you click. "Lying flat" makes it a piece of floor, or a ceiling with Free place on. Shift+wheel or "Height (m)" sets the size; see-through parts stay see-through.
- **Far views:** Trees, Hills, Mountains and Clouds are wide strips that players always see, a little paler the further away they are meant to be. Put them behind your scene, one behind the other. "Repeat" makes a strip longer, "Bend" curves it around the scene. The landscape in World > On the horizon is something else: it goes all around and can never be reached.
- **Walking:** players walk through pictures unless you pick one with Select and tick "Blocks movement". A bent one then blocks everything inside its curve; put an invisible wall there instead.

### Stickers

- A sticker is a picture on top of a surface: a stain, rune, sign or poster. It follows the surface's shape: round corners, over terrain, from the floor up the wall. See-through parts stay see-through.
- **Place:** the Stickers tool: pick a picture in the Library (the tag Stickers lists the ones made for it, "From my computer..." adds your own), then click a floor, wall, roof, terrain or object. The preview shows where it goes. R turns, Shift+wheel resizes, right click removes.
- **Change:** Select picks a sticker like anything else. Its window has the picture, size, rotation, tint, opacity, name and the order where stickers overlap.
- A sticker on an object goes with the object. One on terrain follows when the terrain is reshaped. When its wall or floor is deleted it goes too; undo brings both back.
- **Shown at start** off: players see it only after a trigger script says `SHOW "Name"`. The GM sees it faintly in Scene mode.
- A sticker doesn't show: check "Shown at start", and that it still lies on a surface.

## Debugging checklist

- **Can't join:** check the server URL, and that Foundry and the rules bot are both running.
- **Rolls or scripts don't run:** check that the rules bot is logged in as its GM user.
- **A character is missing:** the GM may have removed it while its player was disconnected; it comes back when they rejoin.
- **Other characters lag:** a one-second delay is expected. Longer means the connection to the host is slow.
- **An item didn't move with a wall or floor:** check what it is locked to, and whether auto-lock was off when it was placed.
- **A window is gone:** its button is in the strip on the left (Windows). View > Reset layout puts all of them back.
- **A window is too small or in the way** (players too): drag its edges to size it (the mouse may be a little beside them) and its title to move it; a double click on an edge is the usual size again. It stays that way after a restart.
- **Something can't be selected:** check which DM mode you're in against the table above.
- **A player can't move:** check whether turn-based mode is active, whose turn it is, and in the Combat window whether the character is in the fight.
- **A sheet field shows the wrong value:** reassign the field in the sheet translator; the fix is saved for that sheet type.
