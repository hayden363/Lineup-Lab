# Lineup Lab (Roblox): menus, play cards, Challenges, cutscenes and intro

What's in this folder:

- `docs/DESIGN.md`: the design for play cards, packs, the Playbook, Play
  Mastery upgrades, Next Game and Play a Friend stadiums, Challenges and the
  Gauntlet, the loading screen and on-field effects.
- `src/first`: the loading screen with the rebuilt Lineup Lab logo.
- `src/shared/LineupLab`: plays, rarities and odds, packs, playbook rules,
  Mastery, Challenges chapters.
- `src/server/LineupLab`: saving, packs, playbook, Challenges, Mastery,
  stadium builder and game-mode hooks.
- `src/client/LineupLab`: the hub, My Team, pack opening, Challenges and
  every other screen.
- `src/client/Field`: receiver icons and on-field effects.
- `src/client/Cinematic` and `src/shared/Cinematic`: the cutscene system
  (below).

## Cutscenes and intro

A drop-in system that gives the game a movie-style intro and lets you add
cutscenes anywhere: widescreen film bars, fades, a warm film colour grade with
a darkened-edge vignette, a camera that keeps the subject in focus while the
background softens, smooth camera moves, flash cuts, big title cards,
subtitles, a typed-out caption, music and a hold-to-skip button.

Nothing here touches the live game until you publish from Studio.

## What players see

- **First visit:** the full intro (about 20 seconds). Fade in from black on a
  wide shot, a subtitle, a slow orbit with the LINEUP LAB title, then a quick
  walk-out: the player runs at the camera while the edit cuts on the beat
  (low front shot, flash to a side shot, flash to a hero shot with their
  name), straight into play.
- **Later visits:** a short "Welcome back" with their name (about 5 seconds).
- **Kickoff:** a fast cable-cam pass over the field and the matchup on a title
  card.
- **Touchdown:** a flash and zoom kick on the moment, a fast spin round the
  scorer that lands on "TOUCHDOWN" and their name, then a flash cut to a low
  hero shot with the score.
- **Any time:** hold the skip button (or Space, Enter, or A on a controller)
  for under a second to skip. Skipping counts as having seen the intro.

The server remembers who has seen the full intro. In Studio the full intro
always plays so it's easy to test.

## Add it to the game

You need [Rojo](https://rojo.space) 7.3 or newer (the Rojo plugin in Studio
plus the `rojo` command).

1. In this folder run `rojo serve`.
2. In Studio, open the game, open the Rojo plugin and click Connect.
3. Press Play. The intro works right away with automatic camera shots around
   the spawn.
4. While testing in Studio, press **F6** for Kickoff, **F7** for the intro and
   **F8** for Touchdown (with you as the scorer). These keys only work in
   Studio.

The files land here:

| In Studio | From |
| --- | --- |
| `ReplicatedStorage.Shared.Cinematic` | `src/shared/Cinematic` (types and sequences) |
| `StarterPlayer.StarterPlayerScripts.Client` | `src/client` (the player) |
| `ServerScriptService.Server` | `src/server` (intro memory, cutscene triggers) |

## Make the shots your own

The camera follows small parts that you place in the world.

1. In Workspace, add a Folder named `Cinematics`, and inside it a Folder named
   `Intro`.
2. Add small anchored parts named `1`, `2`, `3` ... Turn each so its front
   face points where the camera should look. The camera glides through them in
   order on a smooth curve.
3. Optional attributes on each part:
   - `Duration` (number): seconds to travel to this part from the previous one.
   - `Fov` (number): zoom at this part. Lower is tighter, like a long lens. 60
     is normal.
4. Add a part named `WalkEnd` to the `Intro` folder to choose where the
   player runs to in the walk-out. Without it they run 22 studs straight
   ahead from where they spawn.
5. In `src/shared/Cinematic/Sequences/Intro.luau`, shot 1 uses parts 1 and 2,
   shot 2 uses 3 and 4, shot 3 uses 5 and 6. Change the `markers` lists to use
   any parts you like.

The server hides these parts and moves them out of the world when the game
starts, so players never see or bump into them.

Also in `Intro.luau`:

- `MUSIC_ID`: paste a music asset id, like `"rbxassetid://1234567890"`.
- `GAME_TITLE` and `TAGLINE`: the words on the title card.

## Add a new cutscene

1. Copy `Sequences/WelcomeBack.luau` to a new file, for example `Kickoff.luau`,
   and change the steps and `name`.
2. From any server script:

```lua
local CutsceneService = require(game.ServerScriptService.Server.CutsceneService)

-- everyone, with the matchup on the title card
CutsceneService.playForAll("Kickoff", { vars = { matchup = "Ducks vs Beavers" } })

-- everyone watches the scorer
CutsceneService.playForAll("Touchdown", {
	subject = scoringPlayer,
	vars = { player = scoringPlayer.DisplayName, score = "21 - 14" },
})

-- one player
CutsceneService.playFor(player, "Kickoff")
```

Words in braces in a cutscene's text, like `{player}`, are filled in from
`vars`. A word with no value is left out, and a caption that ends up empty is
skipped. Player names are fine to show. Anything a player typed, like a team
name, has to go through Roblox's text filtering first.

A player who is still watching their join intro skips server cutscenes, so
nobody's first impression gets cut off.

### Steps you can use

| Step | What it does | Main fields |
| --- | --- | --- |
| `Fade` | fade to or from black | `to` (1 black, 0 clear), `time` |
| `Letterbox` | slide the film bars in or out | `on`, `time` |
| `Look` | film colour grade, vignette and focus | `on`, `time` |
| `Camera` | move through marker parts | `path`, `markers`, `time`, `shake` (0 to 1), `easing`, `auto`, `follow` |
| `Cut` | jump to one marker | `marker` ("Folder/Name") |
| `Title` | big title card | `text`, `subtext`, `time`, `hold` |
| `Subtitle` | line of text above the bottom bar | `text`, `hold` |
| `Location` | small caption typed out letter by letter, top left | `text`, `hold` |
| `Flash` | quick bright flash, for impact | `color`, `time` |
| `Punch` | quick zoom kick and shake on a beat | `amount`, `time` |
| `Walk` | this player's character runs forward, or to a marker | `distance`, `speed`, `marker` |
| `Music` | start a looping track, fades out at the end | `id`, `volume`, `time` |
| `Sound` | one-shot sound | `id`, `volume` |
| `Wait` | hold | `time` |

Add `async = true` to a step to start it and move straight on, so camera moves,
music and text can overlap. End a sequence with a step that isn't async (the
intro ends with a `Handoff` camera move) so it doesn't cut off early.

`auto` camera shots work with no parts placed: `Establishing` (high and wide),
`Orbit` (around the subject), `PushIn` (slow move toward the subject), `Hero`
(low angle looking up), `Flyover` (fast high pass), `Sideline` (low side-on
shot), `Spin` (fast tight spin round the subject), `WalkFront` (knee height in
front of someone walking at the camera) and `Handoff` (back to the normal play
camera). Add `follow = true` to
keep the camera moving with the subject if they keep running.

If a sequence ends on a `Fade` to black, the camera switches back unseen and
the picture fades up. Otherwise it eases back to normal play.

## Safety notes

- Whatever happens (finish, skip or an error), the camera, controls and game UI
  are put back, so no one gets stuck in a cutscene.
- Cutscenes only start from the server or on join. The one message players send
  (`IntroFinished`) carries no data and only sets one flag once.
- If the DataStore is down, the player just sees the full intro again.
