# 3D Foundry Module: developer brief

This brief is for building the module. It is the short overview. How each feature works is in `docs/features/`: before you change something, read the sections about it, and only those. Anything marked **proposed** or listed under "Open questions" is not decided yet. Ask, don't assume.

The project lives in the owner's local folder, and Claude works on the files there.

A separate file, `scene-guide.md`, ships with the module so end users' Claude can build and debug scenes. When a decision here changes something users see, update that guide too, and keep this brief's personal working notes out of it.

## 1. What this is

A turn-based 3D game with a live human DM: the missing link between tabletop RPGs and modern videogames. Players see only a 3D game. Most rolls are automated through clicks; anything beyond that goes through a character sheet on a hotkey.

Foundry VTT runs in the background for rules, character data, macros and position sync. All maps, gameplay, triggers and scene building happen in the 3D game.

The module is shared with others. Foundry and the engine are not distributed with it. Only the person hosting Foundry needs a Foundry license.

## 2. Decisions

| Topic | Decision |
|---|---|
| Engine | Godot 4 (currently 4.8 stable; the Linux build is in `Godot/`), Compatibility renderer (OpenGL), for low-end PCs |
| First test system | Mörk Borg |
| Hardware target | Must run on a "potato". Players run only the 3D client, never Foundry. |
| Platforms | Everything (clients and rules bot) must work on both Windows and Linux. |
| Scene scale | Simple scenes; no sprawling multi-level complexes |
| Shared game state | Foundry, through the rules bot |
| Networking | No special setup: once a Foundry server works normally, the module connects to it with no extra ports, firewall rules or Foundry settings. Player traffic goes through Foundry's own address and port (its built-in socket messaging, relayed by a module), never a separate bot port. Installing the module is fine. |
| Player accounts | One Foundry user per player, pre-created by the DM in Foundry the normal way (Foundry allows one connection per user). Players pick theirs when joining. The login only identifies the player and their character and token; the rules bot does everything else. |
| Client connection | Godot logs into Foundry without a browser and talks over Foundry's own socket connection (Socket.IO), exchanging module messages with the rules bot. Accepted risk: Foundry's login step and message format can change between versions. |

## 3. Architecture

| Part | Where it runs | Role |
|---|---|---|
| Player client | Each player's PC (Godot) | The only thing players run. 3D view, movement, clicks, character sheet on a hotkey. |
| DM client | DM's PC (Godot) | Bird's-eye view for scene control, first person on demand; the inactive view shows in a resizable side window. GM mode, scene edit mode, scene builder, triggers, scripts. |
| Foundry server | Host | Rules (the game system's own automation), character data, macros, tokens on a blank grid for position sync, saved scene files. |
| Rules bot | Host, beside Foundry | A separate GM user logged into Foundry by a headless browser. Does everything for the players: places their tokens, moves them, makes every roll, runs macros, relays positions, tells clients which scene to load. |

The rules bot is a headless browser on the host, logged into Foundry as its GM user, with the module running inside that session. Clients and the bot exchange messages through Foundry's module socket channel. The bot has no server or port of its own.

### Why the rules bot carries everything

Game-system rolls and macros are JavaScript that only runs inside a full Foundry session, and that needs a browser, which is too heavy for low-end PCs. Players' clients only log in and exchange messages; the bot's session does the actual work.

## 11. Tooling

- Godot project files (scripts and scenes) are plain text and can be edited directly.
- A community Godot MCP server lets Claude run the project and read its errors: `claude mcp add godot -- npx @coding-solo/godot-mcp`.
- **The rules bot is not started by hand.** The GM game client starts it automatically on join (`client/bot_runner.gd`) and stops it when the game closes, so any code change (client or bot) takes effect on the next game start. Never tell the owner to restart the bot or the game, and don't add "restart the bot after updating" notes to docs. Running `node bot.js` / `npm start` with a `config.json` is for development only.

## 12. Working with the owner

- He is not a programmer and can't verify code himself. **Claude never codes here, ever, for any reason:** it reasons, writes the prompts and judges; a local model does all the coding (next line).
- **How code gets written here stands in `CLAUDE.local.md` in the main checkout** (the first line of `git worktree list`), and goes before this file. Git doesn't carry it, so in a worktree read it there before any code job. What you learn goes into the guides it names or `docs/`, never only into an assistant's own memory: new instances can't see that.
- Keep builds minimal and step by step, against observed behaviour. Don't solve problems before they exist.
- An instance given a job number (J# from `docs/standards-audit.md`) builds that job only and never goes beyond it: no later job, not even part of one. Ideas for later jobs go in its report.
- Feedback and change requests are queued for the next build. Don't produce a new build until told to go, and never a whole build for one minor fix.
- **CRITICAL: one function, one implementation** (owner, 2026-12-29): before adding a function, check whether it is already implemented elsewhere in the game, and use that. Every tool that does the same job (e.g. picking, or picking and distributing) is the same tool. Name the existing function in every prompt.
- **Always check for prebuilt tools first** (owner, 2026-12-21): before building any system from scratch, check Godot's built-in classes, the Godot Asset Library, npm and GitHub for an openly licensed tool that does it (MIT, Apache-2.0, BSD or CC0; Godot 4.8, Compatibility renderer, Windows + Linux, no extra ports). Propose it with its licence and link; build our own only when nothing fits, and say why. `docs/reuse-audit.md` lists what was already checked.

## Where the details are

Read only the sections a job needs. List a file's sections with `grep -n '^##' docs/features/NAME.md`, or find a word in all of them with `grep -rn 'WORD' docs/features/`. A reference such as (see "Smooth loading") names a section in one of these files.

| File in `docs/features/` | Look here for |
|---|---|
| `connection.md` | Logging in to Foundry, messages between client and bot, coordinates, `config.json`, launch screen, starting and restarting the bot, exports, players' logs |
| `scenes.md` | Scene format, showing a scene, asset delivery and cache, loading speed, travel scenes, opening screens, reload, renaming, 3D models as whole scenes |
| `builder.md` | GM layer, rooms, wall pieces, doors, windows, ramps, stairs, levels, structure panel, builder menus |
| `builder-tools.md` | Selection and clicks, gizmo, build grid, ghost while placing, wheel and Alt/Ctrl, scatter, delete, zoom, undo, which floor something is on |
| `textures-objects.md` | Low-poly objects, painting, tags, stickers, brush marker, clutter lists, picture browser |
| `terrain-generator.md` | Dungeon generator, spawn point, groups in the generator, trees, cave columns, carved caves, terrain editing, ground layer, soft edges and masks |
| `light-weather-sky.md` | Lights, vision, darkness, rain, snow, mist, fog, sight per wall section, shadows, skies, horizon, world clock |
| `windows-hud.md` | Docks and panels, saved layout, GM menu rulebook, GM menus, player HUD, hotkey slots, Game menu |
| `character-looks.md` | Auto-rigging, character editor, modular characters, height, flat pictures, looks for creatures, animations, walking and running |
| `character-sheets.md` | Sheet and hotbar, sheet import, macros, creating and re-rolling characters, several per player, character window, Getting Better |
| `combat.md` | Attacks, effect animations, turn-based mode, initiative, roll prompts, targeting, range and line of sight, death screen, gravestones |
| `creatures.md` | Placing and commanding enemies, pathfinding, creatures that move by themselves, stats, names and hit points, orders for followers, clean up |
| `triggers-scripts.md` | Trigger zones, script commands, checkpoints, reset triggers, trigger groups, Set off |
| `items-trade.md` | Foundry content browser, items lying in the scene, lootable bodies, trading, hauling, carts, torches, ammo, placing and throwing items, weights |
| `music-chat.md` | Music and ambience, playlists, volumes, dice log, chat, handouts, pings, measuring |
| `history.md` | The original build order, the turn-based spec, open questions |

Also:

| File | For |
|---|---|
| `docs/map.md` | Which code file builds which part of the screen |
| `docs/ui-rules.md` | Binding rules for the GM's menus |
| `docs/standards-audit.md` | Conventions and the J# jobs; start here for every new feature |
| `docs/reuse-audit.md` | Openly licensed tools already looked at |
| `rules-bot/systems/README.md` | How a game system plugs in |
| `LLM.md` | Scene format, generator, scripts |

**Writing it down:** a new or changed feature is described in the matching file above, never here. This file is loaded into every session and every helper, so keep it short: only what every job needs.
