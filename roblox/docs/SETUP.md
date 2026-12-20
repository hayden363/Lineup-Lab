# Setting up Lineup Lab in Studio

This guide gets the new Lineup Lab code (menus, play cards, packs, Playbook,
Challenges, Play Mastery, stadiums, cutscenes, loading screen, receiver icons
and field effects) into your game, then shows every place where the old game
has to call it. You don't need to be a programmer to do steps 1 to 4. Steps 5
and 6 are copy and paste.

If you only want to show the features (for example at a meeting), do steps 1
to 3 and then follow `docs/DEMO.md`. You don't need to wire anything for that.

## 1. Install Rojo (once)

Rojo copies the code from this folder into Studio and keeps it in sync.

1. Go to [rojo.space](https://rojo.space) and follow the install steps for
   the **Rojo command** (version 7.3 or newer). The easiest ways are the
   download on the Rojo GitHub releases page, or a tool manager such as
   Rokit or Aftman.
2. Install the **Rojo Studio plugin**: in a terminal run

   ```
   rojo plugin install
   ```

   or get "Rojo" from the Creator Store inside Studio (Toolbox > Plugins).
3. Check it worked: `rojo --version` should print 7.3 or higher.

## 2. Connect Studio to this folder

1. Open a terminal in the `roblox` folder of this project.
2. Run:

   ```
   rojo serve
   ```

   Leave this window open. It says it's listening on port 34872.
3. Open your game in Studio.
4. Open the Rojo plugin (Plugins tab > Rojo) and click **Connect**.
5. In the Explorer you should now see:

   | Where | What |
   | --- | --- |
   | `ReplicatedFirst.LineupLabLoading` | the loading screen and logo |
   | `ReplicatedStorage.Shared` | plays, packs, chapters, Mastery, cutscene sequences |
   | `ServerScriptService.Server` | saving, packs, Challenges, Mastery, stadiums, cutscenes, the demo service |
   | `StarterPlayer.StarterPlayerScripts.Client` | the menus, field effects and the cinematic player |

Rojo keeps these up to date while it's connected. To keep them in the place
for good, save the place (File > Save to Roblox) while connected.

## 3. Let Studio use DataStores

Player progress (plays, packs, coins, stars, Mastery) is saved with
DataStores. Studio can only use them if you turn it on:

1. Publish the place at least once (File > Publish to Roblox).
2. Home tab > **Game Settings** > **Security**.
3. Turn on **Enable Studio Access to API Services** and click Save.

Without this everything still works in Studio, but progress resets every
time you press Play (you'll see a warning in the Output window).

## 4. Remove the old parts of the game

The new screens replace these. Find them in the Explorer (use the search box
at the top) and delete them, or drag them into a Folder in ServerStorage
named `OldUI` if you want to keep a copy:

- [ ] The old **Quick Slants starter pack**: the code that gives new
      players Quick Slants (search for `QuickSlants` / `Quick Slants`), and
      any old pack screen. New players now get the Rookie Playbook pack.
- [ ] The old **Season** screen and its button. Now: the **Next Game** tile.
- [ ] The old **1v1** screen and its button. Now: the **Play a Friend** tile.
- [ ] The old **Career** screen and its button. Now: **Challenges**.
- [ ] The old **My Team** screen. Now: the new **My Team** (cards,
      Playbook, packs).
- [ ] An old loading screen in ReplicatedFirst, if there is one. Keep only
      `LineupLabLoading`.

Press Play after each removal and check the Output window for red errors.

## 5. Wire the gameplay in (server)

Put these calls in the old game's server scripts, at the moments described.
Every snippet starts with the same lines at the top of the script:

```lua
local ServerScriptService = game:GetService("ServerScriptService")
local LL = ServerScriptService.Server.LineupLab
local Collection = require(LL.Collection)
local ChallengeService = require(LL.ChallengeService)
local MasteryService = require(LL.MasteryService)
local GameModes = require(LL.GameModes)
local CutsceneService = require(ServerScriptService.Server.CutsceneService)
```

If a script can't `require` these (for example it lives somewhere odd), use
the BindableFunctions in `ServerStorage.LineupLabAPI` instead. They are
listed at the top of `src/server/LineupLab/Main.server.luau` (Option B).

### 5.1 The Daily Drive is finished

```lua
-- Gives a Daily Drive Pack, once per day (UTC). Returns true if it was given.
Collection.grantDailyDrive(player)
```

### 5.2 Next Game and Play a Friend start a real match

The menu tiles call these. Point them at the old game's match start, once,
when the server starts:

```lua
GameModes.onSeason = function(player)
	GameModes.ensureStadium("Grand") -- the big stadium
	-- start the old game's season match for `player` here
end

GameModes.onVersus = function(player, friend)
	local lot = GameModes.ensureStadium("Lot") -- the smaller stadium, its own field
	-- start the old game's 1v1 match for `player` and `friend` here, on the
	-- Lot's field (the WalkOutStart and WalkOutEnd parts inside `lot` show
	-- where it is)
end
```

### 5.3 A match starts (kickoff)

```lua
-- Hides the menu (sets the player attribute LineupLabInMatch) and locks the
-- playbook. Always use this; don't set LineupLabInMatch yourself.
Collection.setInGame(player, true)
-- Starts counting Play Mastery for this game.
MasteryService.beginGame(player)

-- The plays this player may call this game (a list of play ids).
local playbook = Collection.getPlaybook(player)

-- Is this match a Challenge or a Gauntlet game? Then set it up the way the
-- scenario says (start yard line, clock, score, play limits, CPU style).
local challengeId, scenario = ChallengeService.getActive(player)
if scenario then
	-- scenario.kind ("Drive" | "Half" | "Game"), scenario.side,
	-- scenario.startYardLine, scenario.scoreDiff, scenario.clockSeconds,
	-- scenario.maxPlays, scenario.onlyPlayTypes, scenario.opponentStyle
end

-- Optional: the kickoff cutscene for everyone in the match
CutsceneService.playForAll("Kickoff", {
	vars = { matchup = "LAB RATS vs NIGHT OWLS", stadium = "LINEUP LAB STADIUM" },
})
```

### 5.4 A play is called: read its Mastery boosts

```lua
local boosts, trait = MasteryService.getBoosts(player, playId)
for _, boost in boosts do
	-- boost.stat is the stat to raise, boost.amount is 0.02 (= +2%).
	-- If boost.situational is "ThirdDown" or "RedZone", only apply it then.
	-- Example: throwAccuracy *= (1 + boost.amount)
end
if trait then
	-- tier 5 only: trait.id, trait.name, trait.description
end
```

The total is capped at +8%, so skill still decides games.

### 5.5 Report what happens on every play

Send every event, in every mode (not only Challenges). This one call feeds
both Challenges and Play Mastery. Don't call `MasteryService.recordEvent`
as well, or events count twice.

```lua
local function details(playId, playType, down, quarter, secondsLeftInHalf)
	return {
		playId = playId, -- the play card that was called
		playType = playType, -- "Deep" | "Medium" | "Short" | "Run"
		down = down, -- 1 to 4
		quarter = quarter, -- 1 to 4 (5 for overtime)
		twoMinute = secondsLeftInHalf <= 120,
	}
end

local d = details(playId, "Medium", 3, 2, 400)
ChallengeService.recordEvent(player, "PlayCalled", nil, d)
ChallengeService.recordEvent(player, "PassComplete", 23, d) -- 23 yards
ChallengeService.recordEvent(player, "Rush", 6, d) -- 6 yards on a run
ChallengeService.recordEvent(player, "FirstDown", nil, d)
ChallengeService.recordEvent(player, "Touchdown", nil, d)
-- on defense:
ChallengeService.recordEvent(player, "Sack", nil, d)
ChallengeService.recordEvent(player, "Turnover", nil, d)
ChallengeService.recordEvent(player, "DefensiveStop", nil, d)
ChallengeService.recordEvent(player, "PointsAllowed", 7, d)
```

### 5.5a Heroes come from the same calls

Heroes (the upgradable player cards) need no extra wiring for XP: the same
`ChallengeService.recordEvent` calls above (or
`ServerStorage.LineupLabAPI.RecordGameEvent:Invoke(...)`) feed Hero XP too,
and `"GameEnd"` with `details.won` commits it. Every hero in the lineup
gets XP for playing, more for a win, and Big Play XP for what its position
did (completions and touchdown passes for the QB, catches for the WR and
TE, yards for the RB). The player's first won game gives the Rookie Heroes
pack, once.

If the game knows who caught a pass, add it to the details on
`PassComplete` and `Touchdown`:

```lua
ChallengeService.recordEvent(player, "PassComplete", 23, {
	playId = playId,
	playType = "Medium",
	receiverRole = "TE", -- "WR", "TE" or "RB" (optional)
})
```

Without `receiverRole`, Deep and Medium catches count for the WR hero and
Short catches for the TE hero.

`GetPlayBoosts` now includes the hero lineup: its `boosts` list is Play
Mastery and hero boosts added together, each stat capped at +12% in total,
and `heroBoosts` lists the hero part on its own (for a "+4% from Captain
Comet" line, say). Apply `boosts` exactly as before. To give hero packs
from your own code, use `GrantHeroPack:Invoke(player, packId, count?)`
(`"hero"` is the normal Hero Pack).

### 5.6 A match, drive or challenge ends

```lua
-- Commits Play Mastery for the game (an unfinished game gives nothing).
ChallengeService.recordEvent(player, "GameEnd", nil, { won = won, margin = myScore - theirScore })

-- If it was a Challenge or Gauntlet game, score it (stars, coins, packs).
if ChallengeService.getActive(player) then
	ChallengeService.finish(player, won)
end

-- Shows the menu again and applies a playbook saved during the game.
Collection.setInGame(player, false)

-- Optional: touchdown cutscene, when someone scores
CutsceneService.playForAll("Touchdown", {
	subject = scorer,
	vars = { player = scorer.DisplayName, score = "21 - 14" },
})
```

If the player **quits** a game instead: call `ChallengeService.abandon(player)`
(or `MasteryService.abandonGame(player)` outside Challenges), then
`Collection.setInGame(player, false)`.

### 5.7 Mark the field

The stadiums are built around the existing field and never change its size.
Tell them which part is the field:

1. Select the field part in the Explorer.
2. In Properties, scroll to **Attributes**, click **+**, name it
   `LineupLabField`, type Boolean, and tick it.

Or paste this in the Command Bar (View > Command Bar), changing the path:

```lua
workspace.Field:SetAttribute("LineupLabField", true)
```

Without the attribute, the builder uses the biggest part named `Field`,
`FootballField` or `Pitch`.

The Lot (Play a Friend) has its own field, so a 1v1 never takes over the big
stadium. By default it copies your field and puts the copy well off to one
side. To choose the spot yourself, place a field-sized part where you want it
and give it the Boolean attribute `LineupLabLotField`, ticked. If your 1v1
code moves players or the ball, use that field for Play a Friend games.

## 6. Wire the gameplay in (client)

In the old game's client code that runs the play (a LocalScript in
StarterPlayerScripts):

```lua
local Client = game:GetService("Players").LocalPlayer.PlayerScripts:WaitForChild("Client")
local ReceiverIcons = require(Client.Field.ReceiverIcons)
local FieldFX = require(Client.Field.FieldFX)

-- Snap on a pass play when you're the QB: X, Y, RB, A, B over the receivers
ReceiverIcons.show(receiverModels, {
	primary = "Y", -- the play's primary read pulses
	onPick = function(key, receiver)
		ThrowRemote:FireServer(receiver) -- the old game's throw
		ReceiverIcons.hide()
	end,
})
ReceiverIcons.setCovered("RB", true) -- if the game knows a receiver is covered
ReceiverIcons.hide() -- ball thrown, sack, scramble or the play ends

-- Players that feel cooler
FieldFX.setBallCarrier(carrierModel) -- outline and glow ring; nil when the play is dead
FieldFX.setControlled(myModel) -- your ring and arrow
FieldFX.enableSpeedTrails(allPlayerModels) -- at the snap
FieldFX.disableSpeedTrails() -- when the play is dead
FieldFX.burst("Catch", ballPosition) -- also "Juke", "BigHit", "Touchdown", "Interception"
FieldFX.hotStreak(model, true) -- your rule, e.g. 3 catches in a drive
FieldFX.clear() -- end of the game
```

More detail: `src/client/Field/README.md`.

## 7. Cutscene triggers

| Moment | Call (server) |
| --- | --- |
| Join | Nothing to do: the intro plays by itself (full the first time, "Welcome back" after) |
| Kickoff | `CutsceneService.playForAll("Kickoff", { vars = { matchup = "...", stadium = "..." } })` |
| Touchdown | `CutsceneService.playForAll("Touchdown", { subject = scorer, vars = { player = scorer.DisplayName, score = "21 - 14" } })` |
| One player only | `CutsceneService.playFor(player, "Kickoff")` |

Only put player names or text the game wrote in `vars`. Anything a player
typed (like a team name) must go through Roblox text filtering first.

## 8. Run the tests

The `Server.LineupLab.Tests` folder has quick checks for plays, packs, odds,
playbook rules, chapters, Mastery and data cleanup.

1. Select **Workspace** in the Explorer.
2. Attributes > **+**: name `LineupLabRunTests`, type Boolean, ticked.
3. Press Play. The Output window shows
   `[LineupLab tests] ... passed, 0 failed. All good.` or lists each failure.
4. Untick (or delete) the attribute when you're done. Tests never run
   outside Studio.

## 9. The demo panel

In any Studio test session a gold **DEMO** button appears at the top left
(F4 also toggles it). It gives packs, coins and plays, scores challenges,
ranks up Mastery, gives hero packs and Hero XP, plays a demo win (the
first-win Rookie Heroes pack), builds the stadiums, plays cutscenes and previews the
receiver icons and field effects. See `docs/DEMO.md`.

Outside Studio it's off. To use it on a live private server, open
`src/server/LineupLab/DevService.server.luau`, set `DEMO_MODE = true`, and
add your UserId to `ALLOWED_USER_IDS` (the place owner is allowed
automatically). Challenge scoring, Mastery progress and Reset still only
work in Studio.

## 10. Before you publish

- [ ] `DEMO_MODE = false` and `ALLOWED_USER_IDS = {}` in `DevService.server.luau`.
- [ ] The `LineupLabRunTests` attribute is off or removed.
- [ ] Old Quick Slants pack and old Season / 1v1 / Career / My Team
      screens are gone (step 4).
- [ ] The field part has `LineupLabField` (step 5.7).
- [ ] `GameModes.onSeason` and `GameModes.onVersus` start real matches
      (step 5.2), and every game calls `setInGame(true)`, `beginGame`,
      `recordEvent` and `GameEnd`, then `setInGame(false)`.
- [ ] Play one full game: the menu hides at kickoff and comes back after,
      and a Mastery task moves (My Team shows the progress).
- [ ] Press Play with no errors in the Output window.
- [ ] Test on a phone: Test tab > Device, pick a phone. Buttons are big
      enough and nothing sits under the thumbstick or jump button.
- [ ] Studio API access is on and progress is still there after you stop
      and press Play again.
- [ ] Optional: upload the logo image and paste its id into `LOGO_IMAGE_ID`
      in `src/first/Logo.luau`, and a music id into `MUSIC_ID` in
      `src/shared/Cinematic/Sequences/Intro.luau`.
- [ ] Save the place while Rojo is connected (File > Save to Roblox), then
      File > Publish to Roblox.

## Cutscenes

Every cutscene follows `docs/STORY.md`. All of them are skippable (hold
Space, A or the on-screen button) and play on a bare baseplate too: without
`Workspace.LineupLabStadium` each shot frames the player's character instead.

| Cutscene | When | Shots |
| --- | --- | --- |
| Intro | first visit | aerial, crowd, scoreboard ("WELCOME, ROOKIE"), field orbit with the title, the tunnel, the walk-out ending on your name (about 33 s) |
| WelcomeBack | later visits | push-in, "WELCOME BACK", your name and Season 1 |
| Kickoff | each match (server call, section 7) | flyover, crowd, sideline push with "KICKOFF", turf-level shot |
| Touchdown | each score (server call, section 7) | spin, end-zone low angle, hero shot with the score |
| FirstWin | the first win, before the Rookie Heroes pack opens | crowd, end zone, "FIRST WIN" (played by the menu; nothing to call) |

- **Stadium markers.** With the stadium built, the shots use its marker parts
  (CamAerial, CamCrowd, CamScoreboard, CamTunnel, CamEndZone, WalkOutStart,
  WalkOutEnd). In the intro the player is placed at the tunnel mouth for the
  walk-out and put back where they were when it ends, under black. The
  scoreboard message is shown on that player's screen only and put back too.
- **Your own shots.** A Folder in `Workspace.Cinematics` named after a
  cutscene (Intro, WelcomeBack, Kickoff, Touchdown) with parts named 1, 2,
  3 ... replaces its first shot (attributes `Duration` and `Fov` per part).
- **Sounds.** Each sequence in `src/shared/Cinematic/Sequences/` has empty
  sound ids at the top (music, crowd bed, hits, horn). Paste ids you own;
  empty ones are skipped.
- **Comfort.** With Roblox's Reduced Motion setting on, camera shake and zoom
  kicks are dropped and flashes are softer. On low graphics settings the
  background blur and bloom are left out.
- **Studio preview keys** (play test only): F2 FirstWin, F6 Kickoff, F7
  Intro, F8 Touchdown.
