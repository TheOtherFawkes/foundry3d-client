# Nine Nights Unburied

A one-shot for Mörk Borg in five scenes, for 3 to 5 fresh characters and one long evening (or two short ones).

Tollen's passing bell was rung nine times over every corpse, and that kept them down. Nine nights ago the sexton
could not ring it for his own daughter. He cut it loose, it fell into the dark under the chapel, and something there
swallowed it. The characters were taken for dead and wake up on the slabs of a corpse-house. Nobody has rung for them,
"so you are not dead, only late."

## Getting it into the game

1. Copy this whole folder into `rules-bot/import/` beside the game (make the folder `import` if it isn't there).
2. Start the game as the GM and go to Scene mode, or press File > Open. A line says when it is imported.
3. Open `corpse-house` and press File > Show to players.

It brings the five scenes, everybody in them with stats and looks, the items, six GM notes and four handouts. Importing it
again overwrites the scenes and nothing else. In another game system people only get their hit points: give them
numbers of that system.

## For the GM

The notes are in Handouts as "GM 0" to "GM 5" and are hidden from the players. Never press Show on those. In short:

| Scene | What happens | Puzzle and its solution | On to the next |
|---|---|---|---|
| `corpse-house` | They wake up. Hedda the undertaker explains. The Unburied in the ossuary. | Three saints in the chapel. Touch them in the order of the verse: Orla weeps, Hob sleeps, Vael reaps. | The gate in the graveyard |
| `gallows-road` | A travel scene: press Set off. Ketil the pedlar at 50 m, an ambush at the robbed wagon at 105 m, the toll house at 165 m. Press the same button to stop there. | The toll is "given to you, weighs nothing, others use it more than you": your name. Write it in the book. | Through the toll gate |
| `drowned-camp` | Four pilgrims at a fire. Whoever sleeps there brings the drowned out of the mere. | One of the four is dead. The packs tell: Tomas has green bread and a toe tag. | The path north |
| `tollen` | The village that doesn't sleep. The Reeve lies, the innkeeper is afraid, a mother hums at a grave. | Every gravestone says nine tolls, except Liv's. The key to the crypt lies there. | The hole in the crypt |
| `the-quiet-mouth` | The choir nobody hears, the sexton, and the toad with the bell in its belly. | Three bell ropes. Each pull takes d8 HP from the toad and one step of its armor; the third brings the bell out. | Ring the bell and say one name: that one lies down for good, all others are let go. |

What scripts can't do and you do by hand: the toad's lost HP and armor (Selection), taking away drowned pilgrims
if Tomas was told kindly, and showing the next scene.

### Who is who

- **Hedda Grole**, undertaker. Dry, tired, exact. Wants them out by the door the dead use.
- **Ketil One-Shoe**, pedlar. Sells boots of the hanged, one at a time.
- **Old Marrow**, keeper of the toll. Cannot be bribed, only answered.
- **Brother Anselm, Dame Ysolde, Wenna, Tomas**, pilgrims. Ysolde wants the bell rung for her husband Halvard, Wenna for her
  brother. Tomas hasn't noticed that he died.
- **Reeve Krane**. "The bell is being repaired." He has sold it in his head already.
- **Brida**, innkeeper. Saw the sexton go into the chapel and not come out.
- **Marta Veil**. Answers any question that has Liv's name in it. **Old Pim** digs the same graves every morning.
- **Orm Veil**, the sexton. Won't fight anyone who says Liv's name, and will pull a rope if asked.
- **The Quiet Mouth**. It came up for the sound. It has never been so full.

## Changing it

The scenes are ordinary ones: change them in the game. The files were written by the scripts in `make/` (see `make/run.gd`);
`make/` isn't imported. All models, textures and pictures come from the game's own library; their credits are there. The text is
our own. Mörk Borg is a game by Ockult Örtmästare Games and Stockholm Kartell; this is a fan-made adventure without any tie to them.
