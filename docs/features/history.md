# First build, roadmap, open questions

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

## 13. Suggested first build (proposed)

The smallest end-to-end slice:

1. One Godot client logs into Foundry by server URL and pre-created user.
2. Imports one Mörk Borg character.
3. Shows its token on a grid.
4. Moves it.
5. Makes one roll through Foundry.

Everything else comes after this works.

## 14. Roadmap

Build order (set 2026-12-12; one step per build):

1. Walls block movement; small 3D model library (characters, enemies); movement animations. *(fifth slice)*
2. Enemy placement + duplication/generation; click-to-attack. *(sixth slice, plus less movement lag)*
3. Effect animations (arrows, bullets, waterfalls). *(seventh slice)*
4. Turn-based mode. *(eighth slice)*
5. Character sheet on hotkey. *(ninth slice, with a drag-and-drop hotbar)*
6. Triggers + checkpoints (auto-teleport). *(tenth slice)*
7. Scene builder usability *(fifteenth slice: shape rooms, line walls, doorways, roofs, skies, select/lock, bumpy caves, generated plants)*
8. Simple character editor (faces, clothes, weapons). *(eleventh slice; long-term: everything editable, for D&D/Pf2e too)*
9. Textures and low-poly objects. *(twelfth slice)*
10. Hotkeys/scripts as macros *(fourteenth slice)*
11. Sheet translator (PDF import) *(fourteenth slice; also Foundry and Alchemy JSON)*
12. Procedural generation

**Turn-based spec (owner, 2026-12-12):** started by triggers or a DM hotkey. Movement per turn = the character's speed, shown as a radius ring that shrinks as they move; when spent it disappears and movement halts. A player hotkey resets the whole turn: back to the start position, and undoes every action that turn (damage dealt and received, items or potions taken, and so on). Ending is not stated yet; assume a DM hotkey ends it unless the owner says otherwise.

**Fixed in the tenth slice:** effects now stack on a square; UI panels can be moved and hidden (owner asks, 2026-12-12).

**No fog of war** (owner decided: first person makes it pointless).

## 15. Open questions

- What ends turn-based mode? (Built: the DM's T key. Triggers could end it too, later.)
- Where the manual texture folder lives (the user guide refers to it).
