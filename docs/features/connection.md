# Joining, the rules bot, position sync, builds, logs

Part of the developer brief; `CLAUDE.md` is the overview and lists the other files.

## 4. Core flows

### Joining a game

1. Player pastes the Foundry server URL into the client.
2. The client shows Foundry's user list (the same list its login page shows). The player picks their pre-created user and enters its password, if it has one; the client logs into Foundry as that user without a browser.
3. The rules bot links that user to the character assigned to them in Foundry, else the one with the same name, and places a token with exactly that name in the sync scene, or reuses the existing one. Who has none makes one first (see "Players without a character"). All scripts and movement for that player go through that character and token only.

- Name matching ignores capitals, so "Mike" and "mike" are the same character.
- Disconnected characters stay where they stand in the 3D scene, marked "(disconnected)"; the GM can play them (Play as) or remove them (Delete), and they survive a restart of the GM's game. Reconnecting shows the user list again.

### Position sync

- Foundry holds a token for each character on a large blank grid: no art, walls, lights or textures.
- Each client records its own character's position and facing 10 times a second and sends that path to the rules bot 5 times a second (every 0.2 s). The bot passes the path straight on to all clients and writes the latest point to the matching token at most once a second.
- Once a second, the bot also sends every token's position to the clients; this adds and removes characters and corrects anyone who moved without a path.
- Other characters replay the recorded path (0.1 s per sample, after a 0.25 s buffer, sped up 1.5x if more than 6 samples are queued), so they move exactly as the player did, roughly 0.3–0.5 s behind.
- A player's own character moves instantly on their screen.
- Foundry stores 2D grid coordinates plus elevation; convert to and from Godot's 3D coordinates.
- Don't write per-frame movement into Foundry: each update is a database write.

### Current build: second slice (built and working)

Folders: `client/` (Godot project), `rules-bot/` (Node + Playwright), `foundry-module/foundry3d/` (bridge module), `Godot/` (engine binary). The game works; don't change code without being asked.

- **Bridge module** (`foundry3d` v0.2.0, Foundry v13 minimum, v14 verified): only `module.json` with `"socket": true`, so Foundry relays the `module.foundry3d` socket event. No scripts. Published from github.com/TheOtherFawkes/foundry3d; `release.yml` (local copy) builds `module.zip` on each GitHub release.
- **Client** (`client/main.gd`, `client/foundry_link.gd`, built entirely in code; `main.tscn` is just a root node): URL screen, then Foundry's user list via the `getJoinData` socket call (Gamemaster users hidden, logged-in users marked). If no list arrives within 8 s, the player types their user name. Login is POST `/join`, then a logged-in Socket.IO socket. Protocol-sensitive spots are marked "FOUNDRY PROTOCOL". Waits 15 s for the bot's `joined` reply. HUD shows name, HP and the four abilities, with Test buttons for Strength, Agility, Presence and Toughness. WASD or arrows move at 4 squares/s; own position recorded 10 times a second and sent as a path (now every 0.2 s, see sixth slice), only if it changed.
- **Rules bot** (`bot.js`, `foundry.js`): Playwright Chromium with a persistent profile in `.browser-profile/`; handles both join-form styles (text box or dropdown). Requires a GM user, the module enabled, and warns if the system isn't `morkborg`. Turns on Foundry's `noCanvas` setting for its own browser to save CPU. Joins run one at a time; each player's messages are queued in order. Ability tests use the Mörk Borg system's own `game.exporter.test<Ability>` and read the total back from chat, falling back to `1d20+ability`. Relays each `move` path to all clients at once, writes only the final point to Foundry, and every second broadcasts joined players' token positions. A disconnect leaves the character in the scene (session flag `away`; its player is kept in the token flag `foundry3d.player`, so `restorePlayers` brings it back when the bot starts).
- **Messages** (all on `module.foundry3d`, tagged `to`/`from` with Foundry user ids or `"bot"`/`"all"`): client sends `join`, `move {x,z,path:[[x,z],...]}`, `roll {ability}`; bot sends `joined {character, position}`, `positions {players}`, `path {userId, points}`, `roll {ability,total,formula}`, `error {message}`.
- **Coordinates:** 1 Godot unit = 1 grid square; Godot (0,0) = centre of the sync scene (10000x10000, grid 100); Godot X/Z = Foundry x/y, using the token's centre. Elevation isn't used yet.
- **Config** (`rules-bot/config.json`, gitignored): `foundryUrl`, `botUser`, `botPassword`, plus optional `syncSceneName` (default "3D Sync Grid") and `showBrowser` (default false).

### Exports (2026-12-13)

- `client/export_presets.cfg`: presets "Windows" and "Linux", x86_64, pck embedded, `modify_resources=false` (no rcedit needed). Export from the command line: `godot --headless --export-release "Windows" ../build/windows/Foundry3D.exe` (needs 4.8 export templates). Exported pack tested: part library (`list_directory`) and custom heads work. The Windows exe is not tested on Windows yet. `PLAYER-HOWTO.md` is the friend's guide.

### Launch screen (owner ask, built 2026-12-13, awaiting the owner's test)

- First screen: Join as GM / Join as Player, then the URL. Players see only non-Gamemaster users. GM: `main.gd` `_show_gm_login` picks the bot user (remembered, else name containing "bot") and the owner's GM user from Foundry's Gamemaster users; names + passwords per server in `user://launch.cfg`. Nothing joins before the button (see "Bot and GM join apart").
- **Safer login:** an address typed without `http://` or `https://` is tried with https first (6 s), then http (`foundry_link.gd` `fetch_users`). Over http to another computer the login screens warn that the password could be read. The GM's tick "Remember passwords on this computer" (on by default, saved per server) decides whether both passwords go into `launch.cfg`; off removes the saved ones, and the bot's is then kept only while the game runs. On Linux only the owner can read that file. Older spellings of one server are merged into one section (`main.gd` `_launch_section`). Check: `tools/check_safer_login.js`.
- `client/bot_runner.gd` starts the bot: finds `rules-bot/` (next to the exe, one up, or beside `client/` in the editor) and Node (`node/` folder next to the exe or in rules-bot, else PATH); first run does `npm install` + `playwright install chromium`; runs `node bot.js` via `OS.execute_with_pipe` (non-blocking), logs to `user://rules-bot.log`, treats "Logged into world" as ready, then logs the GM in. Bot user already active = skip the launch.
- `bot.js`: `FOUNDRY3D_URL/BOT_USER/BOT_PASSWORD` env vars override config.json (now optional); `FOUNDRY3D_CHILD` makes it exit when its stdin pipe closes (game closed or crashed).
- Builds ship `rules-bot/` with platform `node_modules` (`npm ci --os=win32|linux --cpu=x64`) and portable Node 26 LTS in `node/` (`node/node.exe` on Windows, `node/bin/node` on Linux) next to the exe, so the GM installs nothing. Chromium: `playwright install chromium` runs (non-fatal) before every bot start; downloads once per computer.

### Running game on the loading screen (owner ask, built 2026-12-23, awaiting the owner's test)

- `client/grave_runner.gd`, one Control on main.gd's loading screen, for players and the GM. Our own runner (graveyard, stones, cats, ghosts), not a copy of Chrome's; pictures CC0 (`client/runner/CREDITS.md`), sounds the built-in ones.
- Loading never waits for it: `_load_cancel` ends a run at once (see "Smooth loading"). It shows after 0.7 s and does nothing before Space.
- Long frames count as 0.05 s at most, and after one it speeds up again gently. The Game menu pauses it.
- `GraveRunner.keys_taken` stays true until its keys are let go after loading; walking and the GM's camera check it.
- Best score: `user://runner.cfg`.

### The rules bot comes back by itself (owner report, built 2026-12-25, awaiting the owner's test)

- **Owner's words:** "I get the banner, but the rules bot never restarts automatically. There's also no escape - relog option for the DM"; "The GM client is constantly losing Foundry connection ... Meanwhile, the Player client runs happily on."
- **The false alarm:** a GM in a scene without a name gets no positions, so nothing was heard for 8 s. The bot now answers every `here` at once (`onMessage`, outside the queues). Silence alone must never be taken for a lost bot without having asked.
- `bot_runner.gd` keeps the bot running once it was in Foundry (`starting_again`, 2 to 30 s between tries; not after exit code 3 = another world). After 90 s without an answer, while Foundry itself is heard, `main.gd` restarts it.
- Every start of the bot has an id (`BOOT`, in the message `system`). `started {boot}` goes to all when it is ready, and to whoever says `here` without having joined; clients that joined an older one join again (`_join_anew`) and stay in their scene.
- `comeBack`: what was asked of Foundry's page just before a drop is never answered, so `install` can be cut short.
- Fights go on too, see "Fights go on after the bot is started anew".
- GM: File > Leave game...
- Check: `node tools/check_reconnect.js` (`ONLY=quiet` = only the false alarm).

### Bot and GM join apart (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** joining "should not automatically begin ... until the GM clicks the button"; "a 3-way toggle to only have the bot join, join without the bot, or do both. It should default to both."
- `main.gd gm_who` ("both", "bot", "gm"), always "both" when the window opens. The button asks Foundry anew who is logged in (`_gm_join`), as the window may have been open for long.
- The GM without a rules bot (`_enter_alone`) is in the GM view as after a lost one: `join` is asked again and again, and what was made is stored once one is there. `dm_mode.gd names_known`: until the list of scenes has come, a save waits, or it could replace a scene of the same name unasked.
- File > Launch bot starts it from inside the game. A bot started here ends with the game.
- Check: `node tools/check_gm_join.js`.

### Log-in picture (owner ask, built 2026-12-24, awaiting the owner's test)

- **Owner's words:** "A default picture on the log-in screen until the server is known. After the Foundry address is entered: the GM's own picture, else the system module's, else the default. The GM can replace it inside the game, and players get it from Foundry automatically."
- `client/splash.gd` (`main.splash`) shows it behind the log-in panels. The world's own log-in picture set in Foundry (`background`) counts as the GM's too, after the one set in the game.
- The bot keeps `foundry3d-splash/<world id>.json` {picture, system} in Foundry's data folder, because players read it before they have logged in; the rules module's picture is uploaded beside it at every start (`shareSplash`). The bot never started for a world = only Foundry's own or the default.
- A system module's picture is simply `splash.jpg` (.png, .webp) in its folder. Mörk Borg's is made by `tools/make_splash.py` from CC0 pictures. Our own (`client/splash/default.jpg`) is the owner's picture (2026-12-25): never make or change it.
- GM: File > Log-in picture... (`dm_splash.gd`). Messages: `splash-get`, `splash-set {picture}` -> `splash {picture, usual, saved}`; uploads have the kind "splash" and aren't shrunk.
- Check: `node tools/check_splash.js`.

### Logs that send themselves to the GM (owner ask, built 2026-12-26, awaiting the owner's test)

- **Owner's words:** "an off-by-default check button to automatically send the GM error logs and events through foundry. And the full log itself will be created inside the games own installation folder"; "it should only send logs when critical errors are encountered, and on window close. If it's a critical error, it only sends the most recent logs, then the final close sends the whole thing."
- `client/debug_log.gd` writes `logs/<date>_<time>.log` beside the game (else `user://game-logs/`, and the start screen says so). **Whatever is written goes through `clean()`**: server addresses, Foundry log-in names, passwords, the session and the home folder never reach the file. A new secret needs its `hide()`.
- Critical = `DebugLog.critical()`: a new kind of script or shader error, 60 s without Foundry or the rules bot, a scene that can't be loaded. At most one message a minute and 20 a session. A crashed or killed session is found at the next start and sent whole.
- `client/log_sender.gd` sends, never from the GM's own computer (`bot.running()`), and holds up closing for 6 s at most. Only to the world the session was played in. `rules-bot/player_logs.js` writes to `<GM's logs>/from players/<player>/`, 60 files each.
- Messages: `log-hello` -> `log-ready`; `log-part {id, i, of, kind, session, n, data}` -> `log-got` / `log-again`; only to the bot's user (`recipients`).
- **Builds use Godot's debug templates** (`build.sh`): release ones say nothing at all about script errors, so logs would miss them. About a tenth slower to work out a picture, drawing is the same. `RELEASE=1` = the old kind. Without the debug templates installed it builds the old kind and says so.
- Check: `node tools/check_player_logs.js` (`BUILT=<folder of a build>`).

### The bot asks the GM before something very big (owner's decision, built 2026-12-28, awaiting the owner's test)

- **Owner's words:** size limits "send a prompt to the GM to ask permission". Nothing is refused by size alone, and GMs are never asked about their own files.
- `rules-bot/permits.js`: `need(key, {name, title, text})` -> promise of yes/no, `allowed(key)`, `here(gm)` for a GM who joins later. The question is an ordinary `prompt` to every GM (ids from -3000000001 down); the first answer counts, until the bot restarts.
- What asks (`MODEL_ASK`, `EYES_ASK` in `bot.js`, `ASK` in `player_logs.js`): a player's 3D model over 100 MB, a player's picture over the GM's own limit for pictures (Settings, 10 MB at first), a player's new eye height once 5000 are stored, a player's logs over 1 GB. A model waits for the answer by itself; a picture has to be sent again after a yes. One open question per player for models and one for pictures; a no counts for that one file. Logs: the oldest are deleted until the GM says yes.
- Big pictures from the web or Foundry have their own question (`big_pictures.js`, see `character-looks.md`). An allowed upload counts there too (`bigPictures.allow`), so nobody is asked twice.
- Leftover pieces of model uploads are deleted: when one breaks off, when the player leaves, and at the bot's start when older than a day (`models.js clean`).

### Protecting the GM's computer (audit, built 2026-12-28, awaiting the owner's test)

- The bot's browser starts with Chromium's own sandbox; where a computer can't do that, without it, and the log says so (`openTab`).
- Text from Foundry is cleaned before the bot's browser works on it (`journal.js f3dClean`): no scripts, frames, forms or event attributes. Check: `node tools/check_clean_text.js` (known attacks in a real browser; run it after every change to `f3dClean`). What is read out of a text goes through `DOMParser`, never `innerHTML` on the live page.
- A rolled character that any player already owns is never shown as, or deleted with, untaken rolls (`charShow`, `charDrop`).
- Feats that run a macro: see `combat.md`.
