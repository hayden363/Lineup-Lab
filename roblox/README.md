# Lineup Lab (Roblox): cutscenes and intro

A drop-in system that gives the game a movie-style intro and lets you add
cutscenes anywhere: film bars, fades, a warm film colour grade with soft
background blur, smooth camera moves, big title cards, subtitles, music and a
hold-to-skip button.

Nothing here touches the live game until you publish from Studio.

## What players see

- **First visit:** the full intro (about 20 seconds). Fade in from black on a
  wide shot, a subtitle, a slow orbit with the LINEUP LAB title, then a push-in
  on their character and a smooth hand-off to normal play.
- **Later visits:** a short "Welcome back" (about 5 seconds).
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
4. In `src/shared/Cinematic/Sequences/Intro.luau`, shot 1 uses parts 1 and 2,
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
CutsceneService.playForAll("Kickoff")       -- everyone
CutsceneService.playFor(player, "Kickoff")  -- one player
```

### Steps you can use

| Step | What it does | Main fields |
| --- | --- | --- |
| `Fade` | fade to or from black | `to` (1 black, 0 clear), `time` |
| `Letterbox` | slide the film bars in or out | `on`, `time` |
| `Look` | film colour grade and blur | `on`, `time` |
| `Camera` | move through marker parts | `path`, `markers`, `time`, `shake` (0 to 1), `easing`, `auto` |
| `Cut` | jump to one marker | `marker` ("Folder/Name") |
| `Title` | big title card | `text`, `subtext`, `time`, `hold` |
| `Subtitle` | line of text above the bottom bar | `text`, `hold` |
| `Music` | start a looping track, fades out at the end | `id`, `volume`, `time` |
| `Sound` | one-shot sound | `id`, `volume` |
| `Wait` | hold | `time` |

Add `async = true` to a step to start it and move straight on, so camera moves,
music and text can overlap. End a sequence with a step that isn't async (the
intro ends with a `Handoff` camera move) so it doesn't cut off early.

`auto` camera shots work with no parts placed: `Establishing` (high and wide),
`Orbit` (around the player), `PushIn` (slow move toward the player) and
`Handoff` (back to the normal play camera).

## Safety notes

- Whatever happens (finish, skip or an error), the camera, controls and game UI
  are put back, so no one gets stuck in a cutscene.
- Cutscenes only start from the server or on join. The one message players send
  (`IntroFinished`) carries no data and only sets one flag once.
- If the DataStore is down, the player just sees the full intro again.
