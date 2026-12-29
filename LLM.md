# LLM.md: building scenes for 3D Foundry with an AI

This file is for an AI assistant (Claude, Gemini, ChatGPT...) asked to make maps,
e.g. "Build me three maps, 40 by 30 squares, a flooded crypt, a bandit camp and
a wizard's tower". It explains everything needed to write scene files by hand
or to ask for generated dungeons. Humans can read it too.

## How a file gets into the game

1. Write one JSON file per scene into `rules-bot/import/` (next to the game,
   on the GM's computer; create the folder if missing).
2. When the GM's client next lists scenes (entering Build mode or saving), the
   rules bot reads every `*.json` there:
   - a **full scene** (format below) is saved to Foundry under its name, with
     its triggers;
   - a **generate request** `{"name": "...", "generate": {...}}` is passed to
     the GM's client, which runs the dungeon generator and saves the result.
3. Files that worked move to `import/done/`. Files that failed move to
   `import/failed/` with a `.error.txt` next to them saying why.

The GM then opens the scene with File > Open and presses File > Show to players.

Import file shapes:

```json
{"name": "flooded-crypt", "scene": { ...scene data... }, "logic": { ...triggers... }}
{"name": "flooded-crypt", "floors": [...], "rooms": [...] }          // scene data directly, no logic
{"name": "goblin-warren", "generate": {"rooms": 14, "theme": "cave", "seed": 42}}
```

Names: letters, digits, `-` and `_` (others are replaced). An existing scene
with the same name is overwritten.

## Campaigns: a folder of files

A **folder** in `rules-bot/import/` is imported as one: every `*.json` directly in
it (folders inside it are ignored). It moves to `import/done/` as a whole, or to
`failed/` if a file couldn't be used (the others are imported all the same).
`campaigns/nine-nights-unburied/` is a complete example.

Besides scenes, a file may bring people, things and papers. Who and what comes
first, whatever the files are called, then the scenes that use them:

```json
{
  "system": "morkborg",             // the Foundry game system "type" and "system" below are written for
  "folder": "My Campaign",          // Foundry folders for all of it; keep it the same in every file and later versions
  "actors": [{
    "key": "hedda",                 // what the scenes call it; never change it
    "name": "Hedda Grole",
    "type": "creature", "system": {"hp": {"value": 9, "max": 9}, "armor": "", "attack": "Bone saw d6", "morale": 9, "special": "<p>..</p>", "description": "<p>..</p>"},
    "hp": 9, "description": "Undertaker.",      // used instead with any other game system
    "attitude": "friendly",         // enemy (usual), neutral, friendly
    "known": true,                  // players see its name from the start
    "height": 50,                   // 1-100 and more, 50 = as made, 100 = twice
    "look": { ... }                 // or "model": "skeleton-minion", "asset:..."
  }],
  "items": [{"key": "old-key", "name": "Old Key", "type": "misc", "system": { ... }, "description": "Iron, warm."}],
  "journal": [{"key": "letter", "name": "The letter", "text": "Paragraphs with an empty line between them.", "img": "path in Foundry's data folder"}]
}
```

- `look` is what the character editor makes: `{"v": 1, "base", "parts", "extras", "tint",
  "size", "width", ...}` for people, `{"v": 1, "obj": "asset:...", "size", "turn", "tip", "lift",
  "walk", "tint": {"object": "rrggbb"}}` for any object or animal model. The
  easiest way to get one is to make it in the game and copy the flag
  `foundry3d.look` of the token. Size multiplies the model as it was made: look at
  the result, animal models come in any size.
- Journal entries are hidden from players until the GM shows them (Handouts).
- The GM finds the actors in the Library with their looks, like any other creature.

A scene file places them with two more keys beside `scene` and `logic`:

```json
"creatures": [{"actor": "hedda", "x": 7.7, "z": 4.5, "y": 0, "rot": 0,
               "behave": {"move": "wander", "radius": 4, "speed": 0.8, "pause": 8}}],
"loot": [{"item": "old-key", "x": 2, "z": 3, "y": 0, "count": 1, "look": "chest"}]
```

- `look` of loot: an object kind such as `chest`, `crate`, `barrel`, `table`, `rock`, or `asset:<library>/<path>`, any
  model of the asset library in its own size.
- `rot` in radians, 0 = looking to -z. Optional per creature: `name`, `known`,
  `attitude`, `look`, `behave` (`move`: stay, wander, patrol with `points`
  [[x, z, y]], follow; `flee`: {"on": 1, "from": "player", "within": 4};
  `doors`: 0 = it opens no doors: a shut one is a wall to it).
- A creature that stands in a scene once has its actor's name ("Hedda Grole"), several
  of a kind get numbers ("Risen 1", "Risen 2"). Scripts call them by these names;
  "Risen" means all of them.
- An item's `look` is one of the built-in objects (chest, crate, barrel ...).

Importing the same campaign again is harmless: the scenes are overwritten, actors,
items and papers that are there already stay as the GM has changed them, and
creatures and items that were placed once aren't placed again, even if the GM
has removed them. Delete the scene in the game to get them back with the next import.

## Coordinates and units

- One grid square = 1 unit = Foundry's grid size. x goes east, z goes south
  (Foundry's y), y is height (levels).
- Square centres are on whole numbers: the square (3, 4) covers x 2.5-3.5,
  z 3.5-4.5. Room corners and walls may use any decimals (0.01 precision).
- The map is centred on 0,0: Foundry's scene centre. Keep maps within about
  -100..100.
- Levels: y in metres, ~3 per floor (room height + 0.5). Everything has an
  optional `y`; missing = 0 (ground). Below 0 = under the ground (cellars);
  only an object's y of exactly -1 means "sits on the ground": write -1.001 for one at -1.
- Angles (`facing`, `rot`) are radians; 0 faces -z (north).

## Scene data

All keys are optional. A minimal walkable room:

```json
{"format": 1,
 "rooms": [{"p": [[-5,-4],[5,-4],[5,4],[-5,4]], "h": 3}],
 "spawn": [0, 0, 0]}
```

| key | shape | meaning |
|---|---|---|
| `format` | 1 | always 1 |
| `textures` | `[{"t": id, "s": scale, "r": turns, "c": "rrggbb"}]` | palette; others refer to an entry by index `i` (-1 or missing = plain). Max 64. |
| `rooms` | `[{"p": [[x,z],...], "cut": 0/1, "roof": 0/1, "f": i, "w": i, "r": i, "h": height, "b": [bump 0-1, bump size], "g": group, "y": level, "st": style}]` | polygon rooms with floor and walls. Overlapping rooms on the same level merge; only the merged outline gets walls. `cut: 1` removes floor (holes, courtyards). `f/w/r` = floor/wall/roof texture. `h` 0.5-8. `b` makes cave-like bumpy walls (0.3-0.7 is good for caves). `st` wall style: `plain` (default), `arch` (arched doorways), `framed` (timber frame), `battlement`, `pillars`. `kf`/`kb` = textures on village kit walls (`st` starting with `kit:`): the face (both sides) and the base, in place of the kit's own; missing or -1 = the kit's own. `w` doesn't show on kit walls. `sd` [x,z] is written by the game when a rough room is moved, so that its bumps stay as they are; leave it out. Max 400. |
| `lines` | `[{"a": [x,z], "b": [x,z], "h": height, "w": i, "bump": [..], "g": group, "y": level, "st": style}]` | free straight walls at any angle (inner walls, fences of stone). Where a line lies on a room edge or an earlier line, only one wall is built. `kf`/`kb` as in rooms. Max 2000. |
| `grounds` | `[{"p": [[x,z],...], "h": [[[x,z],...]], "f": i, "y": level, "u": 0/1}]` | ground laid over the world's own (paths, a square, painted patches). `h` = holes. Where areas overlap only the later one shows. `u: 1` = ground outside: rooms built on it show their own floor. `u: 0` lies on room floors too (a painted part of a room). On level 0 all of it follows the terrain. |
| `base` | `i` | what the world is made of everywhere else on level 0, out to the horizon. Missing = grass, -1 = plain. |
| `terrain` | `{"at": [x, z], "cell": m, "blocks": {"i,j": base64}}` | hills. Each block holds the heights of 32 x 32 points `cell` apart (little-endian 32-bit floats, x fastest), the first point at `at + (i, j) * 32 * cell`. Blocks that aren't listed are flat at 0. Leave it out when writing scenes by hand; older scenes have one sheet instead (`origin`, `cell`, `w`, `h`, `heights`). |
| `rock` | `{"blocks": {"i,j,k": base64}, "w": wall look, "f": floor look, "open": [[x, y, z, radius], ...]}` | caves dug out of solid rock (Carve tool). Each block holds 16 x 16 x 16 samples half a square apart (deflated bytes: 128 = the surface, more = air, less = rock); a block that is missing is solid. `open` = ways in from outside. Better made with the tool or the generator than by hand |
| `model` | `{"id": id, "n": "Barn", "s": size, "x", "y", "z", "r": turn}` | a 3D model that is the scene or part of it. Its real shape counts: floors, stairs, slopes and walls. `s` 1 = 1 unit in the file is 1 metre; x, y, z = where its origin lies, in squares; r = turn in degrees; `u` = which way is up in the file (missing = Y, 1 Z, 2 X, 3 -Y, 4 -Z, 5 -X). The file is `foundry3d-models/<id>.glb` in Foundry's data folder, or parts named in `<id>.json`; only the game itself makes the id (File > New from 3D model...), so never invent one. Doors that are parts of the model are entries of `doors` with the part's name as 8th value. |
| `doors` | `[[x, z]]` or `[x, z, kind, locked, "Name", y]` | a gap in the nearest room or line wall at that point. kind 0 open doorway, 1 door, 2 hidden door (looks like wall). locked 0/1. Name lets scripts OPEN/LOCK it. Max 400. |
| `windows` | `[[x, z, level, "window.shutters"], ...]` | kit windows, one per kit wall section (the point snaps to the section's middle; only kit walls show them). Styles: window wideflat, wideround, thinround, slats; shutters none, open, closed, mixed. |
| `soft` | `[{"p": [[x,z],...], "h": [holes], "y": level, "w": width, "mask": as below, "k": kind}]` | where edges are soft: inside these areas one texture fades raggedly into the other over `w` squares. `k` = of which edges: missing = between two ground or room floor textures, `floor` = a room's floor and the ground outside it, `foot` = walls and the floor they stand on, `corner` = two walls that meet, `roof` = walls and the ceiling. An area counts for the side of a wall that lies in it. Missing = sharp everywhere. Later ones win. `mask` (optional): the textures it protects stay whole there, the fade lies on the other side of the edge only. |
| `mask` | `{"m": 0/1/2, "t": [texture ids]}` | which textures the GM's Floor, Surfaces and Smooth edges tools may change: 0 all, 1 only these, 2 never these. `""` = no texture. Changes nothing by itself; leave it out when writing scenes by hand. |
| `pieces` | `[{"a": [x,z], "b": [x,z], "t": type, "f": [6 palette indexes], "y": level, "lb": 0/1, "sb": 0/1, "vb": 0/1, "ws": "window.shutters"}]` | change one wall edge (a to b must match a room/line edge). t: `wall`, `none` (opening), `window`, `glass`, `force` (force field), `phantom` (walk through), `invisible` (blocks, not seen). f: texture per face [front, back, top, bottom, start, end]. `lb`/`sb`/`vb`: light/sound/sight (targeting and attacks) blocked 1 or passes 0 (missing = the type's default; sight: only `wall`, `glass` and `force` block). `vb` doesn't change walking. `ws` (windows on kit walls only): the window's own style, e.g. `"wideround.open"` (window: wideflat, wideround, thinround, slats; shutters: none, open, closed, mixed); missing = the wall style's window. `k` (kit walls only): textures [inside, outside, base]; -1 = as the rest of the wall, -2 = the kit's own. `s`: widths in squares over which its texture fades into the next piece's: [front at a, front at b, back at a, back at b], 0 = sharp. `e` (with `s`, same order): where that fade lies: 0 on both pieces, 1 only on this one, 2 only on the next one; missing = both. |
| `ramps` | `[{"a": [x,z], "b": [x,z], "w": width, "y0": low, "y1": high, "k": "stairs"/"spiral"/"ramp", "s": i, "fill": 0/1}]` | climb from a (at y0) to b (at y1). Spiral: a = centre, b = a point on the outer edge where it starts; one full turn counter-clockwise (seen from above). `fill`: 1 = solid down to the floor, 0 = floating: only the steps or the slope with boards, beams or a post that carry them, and characters walk under it where there are 1.3 m of head room; missing = spirals float, the others are filled. |
| `roofs` | `[[x, z, i]]` | roof squares anywhere (rooms use `"roof": 1`). |
| `water` | `[{"p": [[x,z],...], "h": [[[x,z],...]], "y": height, "c": "rrggbb"}]` | level sheets of water at height y. They show only where the ground (`terrain`) is lower; everybody can wade through. |
| `floors` / `walls` | `[[x, z, i]]` / `[[x, z, "x"/"z", i]]` | old one-square grid floors and walls. Prefer rooms; loaded floor squares become `grounds`. |
| `props` | `[[kind, x, z, facing, size, i, group, seed, y, "Name"]]` | objects (list below). size 0.25-4. i = texture or -1. Name (optional) lets scripts MOVE/PATROL it and lights/sounds follow it. Optional after the name: blocks (0/1, -1 = the kind's own), height above its floor, tilt x, tilt z, id, parent id, mount side, height stretch (1 = none), always visible (1 = neither draw distance nor fog hides it), fog on it instead (0-1, the same from near and far; missing = 0), soft edge at its foot (how many squares the ground climbs up on it; missing = 0, sharp), on uneven ground (1 = level, 2 = tilted with it, -1 = put on the ground as it is there when the scene is loaded; missing = the height and tilt given), what it is for things put on it (1 floor, 2 wall, 3 ceiling; 0 or missing = the same as what it is on itself), casts no shadow (1; missing = it does). Mount side = "base", "back", "top", or the direction away from the surface in the object's own axes, such as "0,0,1". A picture as scenery is an object too, with the kind `pic:<repeat>,<bend in degrees>,<v or ->,<tint rrggbb>\|<texture id>`, such as `pic:1,0,-,ffffff\|file:backdrops/Trees.png` (also Hills, Mountains, Clouds): v = always turns to whoever looks; size = its height in squares, the width follows from the picture; its front faces like other objects'; tilt x = pi/2 lays it flat; nobody is stopped by it unless blocks = 1. In JSON the \| is a plain vertical bar. |
| `effects` | `[[x, z, kind, facing, group, height]]` | `fire`, `smoke`, `waterfall`, `sparkles` on a square. height (optional, with group 0 before it): only for the floor of a carved cave; missing = on the ground. |
| `sky` | `{"k": "dark"/"day"/"dusk"/"night"/"overcast", "h": hour}` or `{"k": "image", "t": "file:skies/Sunset.jpg"}` | the sky and the light it gives. Pictures: Clear day, Day with clouds, Sunrise, Sunset, Dusk, Overcast, Stormy, Misty morning, Moonlit night, Starry night, or an own one (`file:<name>`, best twice as wide as high). dark = none, for indoors. Optional `h` (0-24): sun, sky and light follow that time of day (not for "dark"). `"c": 1` instead: they follow the world clock (Foundry's world time), from day over dusk to night and back. With either, optional `"dusk"` and `"night"`: `"file:..."` are the skies for those times, `t` is the one by day. |
| `travel` | `{"on": 0/1, "path": i, "w": width, "v": squares a second, "spread": m, "dens": objects per 100 m2, "reach": m, "seed": n, "clutter": [["id", weight, [["kind", weight], ...]], ...]}` | an endless road along x = 0 towards -z, which the party walks along when the GM presses Set off. path = texture index; the shoulder is `base`. `id` = a clutter list's id or `kind:<kind>`; the kinds beside it are what is really placed |
| `distance` | `{"on": 0/1, "d": metres, "trees": 0/1, "hills": 0/1, "mountains": 0/1, "clouds": 0/1, "size": percent}` | how far players see before things fade out (missing = 150; the GM's view never fades), and which pictures stand on the horizon and how tall. Not shown with a dark sky. Write it whenever you choose the sky: without it a scene with open land that says "dark" is taken for an older one and gets the open sky. |
| `fog` | `{"on": 0/1, "c": "rrggbb", "dd": distance fog density, "st": metres, "md": mist density, "h": mist height, "sp": drift speed, "dir": degrees, "in": 0/1, "out": 0/1, "lo": metres, "hi": metres}` | distance fog, which starts `st` metres from the player (missing = 30, 0 = right at them), and drifting mist above the floors, in rooms and outside them, on the storeys from `lo` to `hi` (missing = all) |
| `spawn` | `[x, z, y]` | where players start. Put it on a floor, away from walls. |
| `weather` | `{"k": "clear"/"rain"/"snow", "a": percent, "w": wind, "dir": degrees, "v": 0-1}` | rain or snow for everyone. `a` strength (100 = steady), `w` wind in m/s, `dir` where it blows to (0 = up on the map, 90 = right), `v` how loud the rain is (missing = 1). It stays dry under roofs, upper floors and objects. |
| `lighting` | `{"on": 0/1, "amb": "dark"/"dim"/"bright"}` | `on: 0` = evenly lit (default). `on: 1` = only lights show the scene; `amb` is the light level where no light reaches. |
| `lights` | `[{"x","z","y","b","d","c","neg","on"}]` | b bright radius, d dim radius (squares), c colour `"rrggbb"`, neg 1 = a darkness source instead of a light, also with lighting off: a black cloud of radius d (b, c, e and sh don't count) that no light or sight gets into or through; it reaches down to the floor and stops at walls and shut doors that block light, on = name of an object or enemy it follows. Height is 1.5 above y. |
| `propLights` | `[[kind, bright, dim, "rrggbb", height, brightness %]]` | objects of this kind give this light in this scene, instead of their usual one or none. `[kind]` alone = they give none. |
| `sounds` | `[{"x","z","y","s","r","v","on"}]` | s = `fire`, `wind`, `drip`, `water`, `hum`, `crowd`, `rain` or a sound file path in Foundry's data folder (`.ogg/.mp3/.wav`). r = heard up to r squares (fades with distance), v volume 0-1, on = follows that name. Walls muffle it. |
| `mix` | `[{"s","n","l","v","loop"}]` | the scene's own music and ambience, heard everywhere, started when the scene is shown in place of what plays. s = sound file path in Foundry's data folder (`.ogg/.mp3/.wav`), n = name, l = `music` (one) or `ambience` (any number), v = loudness 0-1, loop 0/1. An entry `{"p","n","l"}` is a whole Foundry playlist (p = its id, n = its name). Missing = what plays goes on; `[]` = silence. |
| `vol` | `{"music","ambience","effects"}` | how loud each kind is in this scene, 0-1, on top of every other volume; ambience is also the placed sounds and the rain. Missing = 1 |
| `combat` | `{"mode","list":[{"s","n","v"}]}` | the scene's own combat music, played when turns begin instead of the world's. mode = `shuffle`, `loop` (in order, over and over), `once` (in order, then silence) or `one` (only the first track, over and over); s, n, v as in `mix`. Missing = the world's combat music; an empty list = fights leave the music alone |
| `stickers` | `[{"t","p","n","r","w","h", ...}]` | pictures lying on any surface, cut to its shape (round corners, over terrain, from floor to wall). t = texture id. p = `[x, y, z]` a point on the surface (y up), n = `[x, y, z]` the way the surface faces there (floor `[0,1,0]`), r = turn in radians, w / h = size in squares. Optional: c tint `rrggbb`, a = opacity 0-1, name (for SHOW / HIDE), off 1 = hidden until a script shows it, o 1 = also over the objects it touches, g group. u = the object it is on (p, n, w, h are then in that object's own space; leave it out when writing scenes by hand). Later ones lie on top. One with no surface within 0.35 of p isn't drawn. |

Texture ids: stone bricks flagstones cobble tiles marble plaster rock moss
planks wood bark dirt mud grass sand leaves straw cloth metal water. Custom
images: `"file:<path in Foundry Data/foundry3d-textures>"`.

Object kinds: table chair stool bench bed chest barrel crate bookshelf cupboard
door doorway pillar statue altar coffin gravestone well fence brazier torch
candles lantern campfire rug rock boulder tree pine dead_tree tree_gen bush_gen
stalagmite_gen stalactite_gen column_gen
bush mushrooms grass flowers fern. `brazier`, `torch`, `candles`, `lantern` and
`campfire` give light by themselves. `tree_gen`/`bush_gen` are random plants
(their `seed` picks the shape).
`stalagmite_gen` (1.2 high at size 1), `stalactite_gen` (hangs 1.2 down: give the
ceiling's height as height above its floor) and `column_gen` (3 high) also take
their shape from `seed`; with texture -1 they look like the cave wall beside them.
Reuse few seeds when there are many. The cave generator places its own.

Tips: build each area as rooms (rectangles or many-point circles); overlap a
hallway rectangle into two rooms to join them; add `doors` where rooms meet a
line wall. For outdoor maps the world is already ground everywhere: set `base` if it
shouldn't be grass, add paths as `grounds` (`"u": 1`), `sky: day`, and many props; houses are rooms with
`"roof": 1` standing on the grass. Keep the whole file under 400 KB.

## Dungeon generator settings

`generate` takes any of these (missing = default; values are clamped):

| key | default | range | meaning |
|---|---|---|---|
| kind | rooms | rooms, cave, town, building, land | dungeon; organic cave (chambers and winding tunnels; hall_len 0 = chambers melt together); town (houses on grass with paths: hall_len = space between houses, hall_w = path width); one building of 1-2 rooms (the DM places it by hand); land = open country, see below |
| rooms | 10 | 1-60 | rooms in all (over all levels); hallways don't count. Caves: chambers; towns: houses |
| size | 6 | 3-20 | average room width/depth in squares |
| vary | 0.3 | 0-1 | 0 all the same size, 1 wildly different |
| height | 3 | 1.5-8 | wall height; carved caves: average height of a chamber |
| h_vary | 0.5 | 0-1 | carved caves only: 0 = every chamber exactly `height`, 1 = from very low to twice as high; tunnels vary too |
| hall_len | 4 | 0-20 | hallway length; 0 = rooms join wall to wall (sprawl) |
| hall_w | 2 | 1-5 | hallway width (1.5+ for doors) |
| w_vary | 0.3 | 0-1 | carved caves only: 0 = every tunnel exactly `hall_w` wide, 1 = from narrow to twice as wide |
| levels | 1 | 1-4 | stacked floors joined by stairs (not in carved caves: they use `climb`) |
| climb | 6 | 0-36 | carved caves only: squares from the lowest chamber to the highest; sloping tunnels join them, no stairs; 0 = all at one height |
| loops | 0.4 | 0-1 | carved caves only: extra tunnels (share of the chambers) that join chambers a second way, over and under the others |
| doors | 0.5 | 0-1 | chance an entrance has a door |
| clutter | 0.4 | 0-1 | furniture and debris |
| round | 0 | 0-1 | share of round rooms |
| rough | 0 | 0-1 | bumpy cave walls |
| caves | built | built, carved | caves only: built = level floors and upright walls (`rooms`); carved = dug out of solid rock (`rock`): chambers at any height, sloping and winding tunnels over and under each other, domed ceilings |
| roofs | true | | ceilings |
| floor / wall | stone | texture id, or a group | plain walls and floors; stairs and roofs take the wall's |
| face / base | "" | texture id, or a group | village kit walls (styles `kit...`): both sides, and the strip at the foot of plaster walls; "" = the kit's own look |
| ground / path | grass / dirt | texture id | towns only |
| soft | 0 | 0+ | towns: metres over which paths fade raggedly into the ground (0 = sharp) |
| style | plain | plain, arch, framed, battlement, pillars, kit_plaster, kit_plaster_arch, kit_brick, kit_brick_arch, `kit:...` (scene data), theme (the clutter style's own walls), or a group | wall style |
| theme | castle | crypt, castle, cave, ruin, storage, village, or the name of a clutter style the GM made | which clutter |
| seed | random | number | same settings + seed = same dungeon |

`"kind": "land"` makes hills, water, woods, rocks and paths, running down to flat land all around.
Besides hills, hill_size, clutter, soft, ground, path, hall_w (path width, squares) and theme
(wilds, autumn, blight ...) it takes, lengths in metres:
land 90 (across), valleys 0.35, forest 0.45, wood_size 30, trees 4 (tree to tree), rocks 0.3 (0-1),
lakes 1, lake_size 22, rivers 1, river_w 5, deep 0.6, trails 2 (paths), clearings 1, clear_size 14,
and the textures (or groups) steep, shore, woods ("" = the ground goes on).

A group mixes several: `[[id, how often], ...]`, for example
`"face": [["bricks", 2], ["plaster", 1], ["", 1]]` (2 comes up twice as often as 1;
`["bricks", "plaster"]` = equally often). Each house draws one of each and keeps it. In
dungeons and caves each room draws its floor; the walls are drawn once for the map.

Presets in the GM's panel: Crypt, Castle keep, Cave, Cavern (no tunnels),
Town, One building, Sprawl (no hallways).
Generated scenes are evenly lit; add lights by hand-writing a scene if needed.

## Triggers and scripts (`logic`)

```json
"logic": {
  "triggers": [{"id": 1, "name": "Spike trap", "cells": [[3,4],[4,4]], "script": "WHEN player ENTERS\nTEST agility DR 12\nIF failed\n  DAMAGE 1d6\nEND"}],
  "checkpoints": [{"name": "Gate", "x": 0, "z": 0}],
  "ground": [{"id": "g1", "name": "Bog", "f": 2, "show": false, "y": 0, "cells": [[6,4],[7,4]]}]
}
```

`ground` = difficult ground: in a fight each metre walked there uses up `f` metres of movement (any number over 0).
`show` = players see it; `y` = the storey's height; a cell may have a third number, its own height (hills; the
game works these out itself when the GM opens the scene).

`cells` are the squares of the zone (a `WHEN scene STARTS` trigger may have none):
`[x, z]`, or `[x, z, height]` on the floor of a carved cave, so that passages above
each other are told apart. One statement per line, keywords in any case, `#` comment:

- `WHEN player|enemy|anyone|"Name" ENTERS|LEAVES|USES` (USES = player presses E
  in the zone), or `WHEN scene STARTS` (runs when the GM shows the scene), or `WHEN time 18:30`
  (when the world clock gets there; no squares needed).
- `ONCE` / `ONCE EACH` - fire once / once per character.
- `IF cond` ... `ELSE` ... `END`; conditions: passed, failed, turn-based, inside, outside, weather rain|snow|clear, time 18:00 TO 6:00,
  player, enemy, `chance 30`, `named "Name"`, `open "Door"`, `locked "Door"`,
  `NOT ...`.
- `WEATHER RAIN|SNOW|CLEAR [STRENGTH percent] [WIND m/s] [DIRECTION degrees] [FADE s]` for everyone in the scene,
  `WEATHER SCENE [FADE s]` = the scene's own `weather` again. CLEAR without WIND is calm.
- Actions: `TURNS START` (only the players are in the fight; `TURNS START WITH ALL` or
  `TURNS START WITH "Name" "Name"` adds creatures, also to a fight that is on), `TURNS END`, `SOUND name-or-file [VOLUME 0-100]`, `EFFECT kind [AT x z] [FOR s]`,
  music and ambience for everyone: `MUSIC "Name" [FROM "Playlist"] [VOLUME 0-100] [FADE s]` (in place of the music that plays),
  `AMBIENCE "Name" ...` (the same, but added to what plays), `MUSIC STOP [FADE s]`, `AMBIENCE STOP ["Name"] [FADE s]`,
  `MIX SCENE [FADE s]` (the scene's own `mix`), `MIX STOP [FADE s]` (silence); Name = a sound or a whole playlist in Foundry, or a sound file path,
  `SHOOT arrow|bullet|stone FROM x z`, `TEST ability [DR n]`, `DAMAGE dice`,
  `HEAL dice`, `TELEPORT "checkpoint"`, `SAY "text"`, `WAIT seconds`, `STOP`,
  `ACT ["Name"] move [FOR seconds] [KEEP]` (no name = whoever set it off; moves: attack bite shoot throw cast hit block use talk nod shake wave bow look jump cheer dance tremble eat sleep; FOR and KEEP with talk cheer dance tremble eat sleep; `ACT "Name" STOP` ends it),
  `OPEN|CLOSE|TOGGLE|LOCK|UNLOCK "Door"`, `SHOW|HIDE "Sticker"` (every sticker with that name), `SPAWN enemy-type [COUNT n] [AT x z] [LEVEL y]` (each draws from its kind's list of looks, if the GM made one),
  `PLACE object-kind [AT x z] [LEVEL y] [SIZE s]`, `GIVE "Item" [COUNT n]`.
- Movement (named objects, or enemies/NPCs by name):
  `MOVE "Name" TO x z [SPEED s] [STRAIGHT]`,
  `PATROL "Name" x z, x z, ... [SPEED s] [PINGPONG] [WAIT s] [STRAIGHT]`,
  `WANDER "Name" [WITHIN n] [OF x z] [SPEED s] [WAIT s] [STRAIGHT]` (creatures: random places within n squares
  of that point, default 5 around where it stands, speed 1, pauses of about 3 s),
  `FLEE "Name" [FROM players|anyone|"Name"] [WITHIN n] [SPEED s] [SEEN]` (creatures: run from whoever comes
  within n squares, default players, 5, speed 3.5; SEEN = not through walls; afterwards they go on with what
  they did or back to their place), `FLEE "Name" STOP`,
  `HALT "Name"`. Speed in squares a second (default 1.5). "Goblin" = the one called exactly that, else every
  "Goblin" with a number; "Goblin 2" = that one. `THAT` (no quotes) instead of a name = whoever or whatever the
  trigger's distance was measured to.
- Groups the GM made (Selection > Groups...; they must exist): `IN "Rats"` = those in it, `NOT IN "Rats"` = everyone but
  those, several with OR (`IN "Rats" OR "Bats"`). After player, enemy or anyone wherever a line says who:
  `WHEN anyone NOT IN "Rats" WITHIN 3 OF GROUP "Rats"`, `IF [NOT] IN "Rats"` (whoever set the trigger off).
  `GROUP "Rats"` in place of a name = everyone in it: `MOVE|PATROL|WANDER|FLEE|HALT|ACT GROUP "Rats" ...`,
  `FLEE GROUP "Rats" FROM anyone NOT IN "Rats" WITHIN 5`, `TURNS START WITH GROUP "Rats"`.
  `SPAWN warrior COUNT 2 IN "Rats"` puts the new ones in it.
- Distances: `WHEN player|enemy|anyone|"Name" WITHIN n OF "Name"` (comes that near) and `... BEYOND n OF "Name"` (gets
  farther away than that), to a creature, character, named object or checkpoint, wherever it is at that moment, in a
  straight line in squares. They need no `cells`. `IF [NOT] [player|enemy|anyone|"Name"] WITHIN|BEYOND n OF "Name"|THAT`:
  nobody named = whoever set the trigger off.
  Creatures find their own way between the points: around walls and objects, through
  unlocked doors (they open them, unless the GM set that they open none), up and down stairs. At a locked door they stop.
  With `STRAIGHT` they go through everything in a straight line, as objects always do.

Example: a guard walks the hall and a cart rolls along when the scene opens.

```
WHEN scene STARTS
PATROL "Guard" 0 0, 8 0, 8 6 SPEED 1 WAIT 2
PATROL "Cart" -4 2, 4 2 PINGPONG SPEED 0.5
```

Ability names and dice follow the game system in use (Mörk Borg now:
strength, agility, presence, toughness).

## Light, vision and the rules

- Light levels: 0 dark, 1 dim, 2 bright. Walls block light by type (see
  `pieces`) and so do darkness sources (`neg` 1); inside one the level is 0 whatever shines there.
- Vision comes from each Foundry token (sight mode and range, detection modes):
  darkvision sees in the dark within its range but without colour, so light
  sources still matter.
- A darkness source hides who is in it or behind it, darkvision or not, as in
  Foundry. Only detection modes that Foundry (or its game system) doesn't count
  as sight, or that walls don't stop, work in it (tremorsense, Sense All ...),
  up to their range. It never stops an attack: the target is just unseen.
- Every attack and test is sent with the light at attacker and target and
  whether each sees the other. The rules bot adds DR changes from
  `config.json` `"lightRules"` (defaults: target unseen +2, attacker unseen -2,
  in darkness 0) and calls the Foundry hook `foundry3d.lightCheck(kind, info)`,
  where any module can change `info.drMod`. The info is saved on the chat
  message as `flags.foundry3d.light`.
