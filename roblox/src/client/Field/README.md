# Field: receiver icons and on-field effects

Two drop-in client modules for the gameplay itself. They live in
`StarterPlayer.StarterPlayerScripts.Client.Field` and only change what this
player sees. Nothing replicates and no server code is needed.

```lua
local Field = script.Parent.Field -- from a script in Client
local ReceiverIcons = require(Field.ReceiverIcons)
local FieldFX = require(Field.FieldFX)
```

Both use colours from `LineupLab/UI/Theme.luau`.

## ReceiverIcons

Madden-style button badges that float small above each eligible receiver's
head, about 30 px on screen: eased up to 8% bigger up close and down to 86%
far away, so they never jump in size. Each badge sits 2.6 studs above the
head and is lifted by its own height, so it never covers the player, even far
away. Badges bob gently (upward only, still when Reduced Motion is on) and
carry a small drop shadow that stays inside the badge's own box.

| When | Call |
| --- | --- |
| The ball is snapped on a pass play and you are the QB | `ReceiverIcons.show(receivers, { primary = "Y", onPick = throwTo })` |
| You know who the primary read is, or it changes | `ReceiverIcons.setPrimary("X")` |
| Your coverage check says a receiver is covered or open again | `ReceiverIcons.setCovered("RB", true)` |
| The ball is thrown, the QB is sacked or runs, or the play ends | `ReceiverIcons.hide()` |

- `receivers` is a list of receiver models in play-art order. Icons go out in
  that order, `X, Y, RB, A, B` by default, one per receiver, up to 5. Pass
  `keys` to use another order.
- `onPick(key, receiver)` is called when the player presses that button,
  presses number key 1 to 5, or taps or clicks the badge. Do the throw there,
  then call `hide()`.
- Gamepad buttons and number keys are bound at high priority only while the
  icons are shown, so they don't fight with jump or other controls after.
- The look follows the last input: Xbox colours (A green, B red, X blue,
  Y yellow, RB silver pill), PlayStation glyphs (✕ ◯ ▢ △ R1) when the pad is
  a PlayStation pad, number keycaps on keyboard, and tappable badges on touch.
- The primary read pulses with a gold ripple. A covered receiver's badge is
  greyed and see-through.

```lua
-- Example on a pass play
ReceiverIcons.show(routeRunners, {
	primary = playCard.primaryKey,
	onPick = function(key, receiver)
		PassRemote:FireServer(receiver)
		ReceiverIcons.hide()
	end,
})
```

## FieldFX

| When | Call |
| --- | --- |
| Someone gains possession (snap to a runner, catch, pick, fumble recovery) | `FieldFX.setBallCarrier(model)`, and `setBallCarrier(nil)` when the play is dead |
| You switch the player you control, and at the start of each play | `FieldFX.setControlled(model)` |
| Snap | `FieldFX.enableSpeedTrails(allPlayersOnField)` |
| Play is dead | `FieldFX.disableSpeedTrails()` |
| A juke or spin works | `FieldFX.burst("Juke", carrier.HumanoidRootPart.Position)` |
| A catch | `FieldFX.burst("Catch", ballPosition)` |
| A big tackle (high speed, or a stiff arm that lands) | `FieldFX.burst("BigHit", hitPosition)` |
| A touchdown | `FieldFX.burst("Touchdown", endZonePosition, teamColor)` |
| An interception | `FieldFX.burst("Interception", ballPosition)` |
| A player gets 3 catches, 2 sacks or 50+ yards in a drive (your rule) | `FieldFX.hotStreak(model, true)`, and `false` when it ends |
| Settings menu or a low frame rate | `FieldFX.setQuality("Low")` or `("High")` |
| The game ends | `FieldFX.clear()` |

- The ball carrier gets a team-colour outline that shows through other
  players, so you can find the ball in a pile (it fades in when the ball
  changes hands), and a glow ring under their feet, plus a faint slow halo on
  High quality. The colour comes from the model's `TeamColor` attribute (a Color3),
  then the player's Team, then Lineup Lab gold. You can also pass a colour:
  `setBallCarrier(model, color)`.
- Your controlled player gets a thin white ring and a gold chevron pointing
  the way they face, fading in when you switch players. It is a different
  size from the carrier ring, so both can show at once.
- Speed trails only appear while a player runs above about 85% of their
  WalkSpeed, so they mean "breakaway speed" and aren't on all the time. They
  start soft at the runner, are brightest just behind them and taper out.
- Bursts are sparks, turf dust, a shockwave ring on the ground, a flash of
  light, a camera shake on big hits and picks, confetti and a light column on
  touchdowns. Camera shake is skipped when the player has Reduced Motion on.
- Hot streak is a flame aura with embers and a throbbing ring, like a zone
  ability in Madden. At most 6 players at once.
- Quality defaults to the player's graphics setting (level 4 or lower is
  Low). On Automatic, phones start on Low. Low means 40% of the particles, no
  trails, no carrier halo, no lights and no light columns.
- Bursts use 4 reused rigs, and the number of burst particles alive at once
  is capped (260 on High, 90 on Low). The outline is one Highlight that moves
  between players. Per-player effects are removed when the model leaves the
  game.

## Cutscenes

Nothing to call. `CinematicGate` watches `PlayerGui.CinematicOverlay`: while
a cutscene is on screen the receiver icons are hidden and their buttons
released, and FieldFX hides the carrier outline, rings and auras and pauses
trails and camera shake. Everything comes back as it was when the cutscene
ends. `FieldFX.setSuspended(true/false)` does the same by hand.

## Why it looks like this (research)

- **Madden puts small button icons over receivers' heads** and lets players
  enlarge them in accessibility settings. Some abilities make the first open
  receiver's icon bigger, which is where the pulsing primary read comes from.
  ([EA Madden 21 accessibility, visual feedback](https://www.ea.com/able/resources/madden/madden-nfl-21/ps4/visual-feedback),
  [Game Informer on Madden 20 abilities](https://www.gameinformer.com/2019/04/25/madden-20s-new-ability-system-spotlights-the-leagues-superstars),
  [Digital Trends Madden tips](https://www.digitaltrends.com/gaming/madden-23-tips-and-tricks/))
- **Stars are marked on the field.** Madden's X-Factor players are "always
  marked so everyone knows" and enter a zone when they get hot, which is the
  idea behind the hot streak aura.
  ([EA X-Factor deep dive](https://ea.com/news/gridiron-notes-madden-nfl-21-x-factor-and-superstar-abilities-deep-dive-07-31))
- **Presentation sells the big moments**: walkouts, crowd and camera work make
  the game feel alive, so the effects are saved for the moments that matter
  (jukes, hits, catches, scores) instead of being on all the time.
  ([Operation Sports on College Football 25 presentation](https://www.operationsports.com/ea-sports-college-football-25-presentation-breakdown-and-analysis))
- **Roblox Highlights**: the first one costs up to about 1 ms of GPU time on
  phones and more the more of the screen it covers. Changing one is cheap but
  adding or removing one can rebuild geometry, so there is one Highlight for
  the ball carrier that moves between players. Outlines now work on phones.
  ([Highlighting docs](https://create.roblox.com/docs/effects/highlighting),
  [DevForum: outlines on mobile](https://devforum.roblox.com/t/highlights-now-support-outlines-on-mobile-client-beta/3059061))
- **Roblox Trails** keep drawing segments until they expire after disabling,
  which gives a natural fade when a player slows down.
  ([Trail reference](https://create.roblox.com/docs/reference/engine/classes/Trail))
- **Roblox particles**: phones are limited to about 100 particles per second,
  and big overlapping see-through particles are what cost GPU time. So bursts
  use `Emit()`, small sizes and a hard cap.
  ([Particle emitters](https://create.roblox.com/docs/effects/particle-emitters))
