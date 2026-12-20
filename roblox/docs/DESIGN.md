# Lineup Lab: packs, Playbook, stadiums and Challenges

Design for the menu and progression redesign, Dec 20, 2026. Based on three
research passes (Madden Ultimate Team packs and Solo Challenges, football game
presentation and playcalling, Roblox football UI and premium mobile UI), 40+
sources. Sources are listed at the end.

## Story

The story, names, tagline and the order of every scene live in
[STORY.md](STORY.md). It is the single source of truth: if a line, screen or
cutscene disagrees with it, the line changes. In short: you are a rookie
play-caller who signs with Lineup Lab tonight. Plays are cards, heroes sign
with you after your first win, Next Game is the next week of Season 1 at
Lineup Lab Stadium, Play a Friend is a scrimmage in the Lot across the street,
and the six Lab Legends run the Challenges. Tagline: **Call the plays. Build
the playbook. Own the field.**

## The big picture

The menu becomes a stadium concourse with four big tiles:

| Tile | What it does |
| --- | --- |
| **Next Game** (was Season) | The next week of Season 1. Shows a matchup card for your next opponent, then walks you into Lineup Lab Stadium for the game. |
| **Play a Friend** (was 1v1) | Pick a friend and scrimmage in the Lot, across the street. Same field size, smaller, rowdier stands. |
| **Challenges** (was Career) | Six chapters run by the Lab Legends, original retired stars. Short drive challenges inside real gameplay, stars, rewards, a boss, then the Gauntlet. |
| **My Team** | Collection of play cards, the Playbook builder and your packs. |

## Plays are cards

- Every play is a card: name, formation, play type (Deep, Medium, Short, Run),
  rarity, Play Mastery tier and a drawn play diagram.
- Rarities and colours: Common grey, Uncommon green, Rare blue, Epic purple,
  Legendary gold. The tier name is always printed on the card so colour-blind
  players can read it.
- The old starter "Quick Slants" pack is removed. New players open the
  **Rookie Playbook** pack: exactly 1 Deep, 3 Medium, 3 Short and 3 Run, all
  Common, which is a complete legal playbook. It is set as their playbook.
- **Plays upgrade through Play Mastery** (below), by being used in real
  games. Duplicates feed Mastery instead of coins.

## Packs and odds

| Pack | How you get it | Cards |
| --- | --- | --- |
| Rookie Playbook | First join | The 10 starter plays |
| Daily Drive Pack | Finish the Daily Drive (once a day) | 1 card |
| Lab Pack | 750 coins earned in Challenges | 3 cards |
| Chapter Pack | Star milestones in Challenges | 2 cards, Uncommon or better |

Odds for every rolled card: **Common 35%, Uncommon 30%, Rare 20%, Epic 10%,
Legendary 5%.** Every pack shows its odds on a "View odds" button. Nothing is
sold for Robux: every play can be earned by playing.

**Opening a pack is a staged reveal** (about 3 seconds per card, tap to
skip): the play type badge, then a glow in the rarity colour, then the card
flips. Epic and Legendary get light beams, a white flash and a holo shine.
Each card says what it does for you: "New! Fills a Deep slot in your
Playbook" or "+1 Film Study: your next game with Smash counts double".

## The Playbook

- My Team has a **Playbook** button.
- Rules: at least 1 Deep, 3 Medium, 3 Short and 3 Run (10 plays), at most 16,
  and at most 4 Deep, 6 of the others. You can only use plays you own.
- The builder shows four rows of slots, one per play type, with a balance
  meter. Tap a card in your collection to add it, tap a slot to remove it.
  Missing slots glow and say what's needed. Save is disabled until it's legal.
- The server checks every save. The playbook is locked during a game; changes
  apply to the next game.

## Next Game and Play a Friend

- **Next Game:** a broadcast-style matchup screen (your team vs the opponent,
  records, a "key play" from each playbook), then the full kickoff cutscene in
  the big stadium: three tiers of stands, light towers, a scoreboard.
- **Play a Friend:** a friend picker, then the "Lot": the same field, with one
  low tier of bleachers, string lights and a chain-link fence. Smaller and
  rowdier, still made to look great. It uses the quick kickoff.
- Both stadiums are built by `StadiumBuilder` around the existing field part,
  so the field itself never changes size.

## Challenges (replaces Career)

**Six chapters, one Lab Legend each.** The Legends are retired stars who
still hang around the Lab and test every new play-caller (see STORY.md).
They are original characters with cartoon styling. None of them is based on,
named after or meant to sound like a real person, and none uses a real
person's catchphrase, photo or face, because Roblox's rules don't allow
using real people without permission and a game can be taken down for it.

| # | Legend | Who they are | Teaches |
| --- | --- | --- | --- |
| 1 | Grandma Gridiron | Old-school legend, undefeated at bingo | The run game |
| 2 | Professor Pigskin | Tenured professor of the short pass | Short passes |
| 3 | Showtime Sully | Retired shutdown corner with 40 pairs of sunglasses | Deep shots |
| 4 | Coach Grumbles | Retired defensive coach who last smiled in 1987 | Defense (you defend the drive) |
| 5 | DJ Two-Minute | Halftime show superstar | The two-minute drill |
| 6 | Captain Comeback | Retired quarterback who never leaves early | Comebacks |

Each Legend introduces each challenge with one line, and that line must use
the challenge's real numbers: yards to go, score, clock, play limit and play
types.

**Each chapter:** 5 challenges and a boss. Challenges are short drive
scenarios (about 1 to 2 minutes): "Score from your own 30 in 6 plays",
"Complete 2 Deep passes of 20+ yards", "Hold them to 10 yards or fewer". The
5th adds a twist. The boss is a short half against the Legend's team with
their own rules.

**Stars:** 3 per challenge: clear, bonus and mastery.

**Rewards:**

| When | Reward |
| --- | --- |
| Any attempt, even a loss | 25 coins |
| First clear of a challenge | 100 to 200 coins |
| 6 stars in a chapter | Chapter Pack |
| 12 stars in a chapter | Chapter Pack |
| Boss cleared | Choose 1 of 3 Rare-or-better plays, plus a Hero Pack |
| All 18 stars | The Legend's **signature play** (unique, only from Challenges) |

**The Gauntlet** unlocks when every boss is beaten: 5 short games in a row,
2 lives. Win it and choose 1 of 3 Epic-or-better plays.

**Progress is saved on the server after every attempt** and confirmed on
screen.

## Play Mastery (card upgrades)

Cards upgrade by being **used well in real games, never with coins**.

| Tier | Name | Example task (Deep pass) | Boost | Card look |
| --- | --- | --- | --- | --- |
| 1 | Scouted | Complete it 2 times | +2% core stat (deep throw accuracy) | Brushed-steel frame, light sweep |
| 2 | Drilled | Gain 100 yards with it | +2% second stat (separation) | Play art breaks out of the frame |
| 3 | Chrome | Break a 40+ yard gain | +2% on 3rd down or in the red zone | Chrome frame, parallax, sparks |
| 4 | Gold | Score 2 touchdowns with it | +2% pocket time or lead blocking | Gold frame, orbiting embers |
| 5 | Lab Legend | 4th-quarter TD in a win | A signature trait (Moonball, Back-Shoulder, Hot Read, Second Effort) | Rotating prism frame, holo, crest |

- Each play type has its own tasks and boost kinds. The total boost is
  capped at +8%, so skill still decides games.
- Progress only counts in finished games, and one game can move a play up at
  most one tier, so nobody can farm one play against the CPU.
- **Duplicates** become Film Study tokens: your next game with that play
  counts double. After tier 5, duplicates roll a cosmetic finish (Foil,
  Prism, Ink, Gold Leaf, Aurora).
- Each upgrade gets its own moment after the game: the old frame shatters,
  the new material sweeps on, and the boost or trait slams in.

## Loading screen

A night-stadium loading screen that builds the Lineup Lab logo piece by
piece (tile, football, laces, bars, rising arrow, shine), slams in the
wordmark, shows a progress bar and tips, then hands straight to the
cinematic intro. The logo is rebuilt from UI shapes because Roblox can only
show images that were uploaded to it. Upload `static/icons/source2.png` and
paste its id into `LOGO_IMAGE_ID` to use the real image instead.

## On the field

- **Receiver icons**, the way Madden does them: small X, Y, RB, A and B
  badges just above each receiver's head (PlayStation shapes on a
  PlayStation controller, 1 to 5 on a keyboard, tappable on phones). The
  primary read pulses and covered receivers dim.
- **Players feel cooler:** a team-colour outline on the ball carrier, a ring
  under your player, speed trails at top speed, bursts for jukes, catches,
  big hits, interceptions and touchdowns (with confetti), and a flame aura
  for a player on a hot streak. Phones get a lighter version automatically.

## Feel and look

- Night-game broadcast style: dark navy panels, gold action buttons, field
  green for success. The panels are opaque, because see-through panels
  stacked on top of each other are hard to read.
- Phone first: buttons at least 48 px tall, no controls in the bottom corners
  where Roblox's touch controls sit, and 3 cards per row in grids.
- Motion: buttons pop when pressed, panels slide in, and rewards count up.
  Epic and Legendary cards get a shine sweep.
- No pay prompts on load. Menus open instantly.

## Wiring into the game (needs the place file)

See also the header comment in `src/server/LineupLab/Main.server.luau` and
`src/client/Field/README.md`.


These modules are drop-in. Hooking them into the existing game needs the
`.rbxlx`:

1. Remove the old Quick Slants starter pack and the old Season / 1v1 /
   Career / My Team screens.
2. Call `CollectionService.grantDailyDrive(player)` when the Daily Drive is
   finished.
3. Read `CollectionService.getPlaybook(player)` when a game starts.
4. Report gameplay to `ChallengeService.recordEvent(player, event, value,
   details)` (pass completions, rushes, touchdowns, stops, game end), and
   apply the challenge's scenario (start yard line, clock, play limits).
5. Point `GameModes.onSeason` and `GameModes.onVersus` at the game's real
   match start, and give `StadiumBuilder` the field part.

## Sources

Packs and challenges: ea.com/news/ultimate-team-packs; ea.com Madden pack
probability; Madden 26 Gridiron Notes (Ultimate Team, Franchise); mut.gg
Solo Challenge guide and Gauntlet notes; Game Informer on duplicates and
training; Engadget on pack psychology; fut.gg on staged reveals; Tom's Guide
first-time MUT; EA forums threads on rewards and lost progress; RealSport101.

Presentation and playcalling: Madden 15 playcall UX case study; College
Football 26 presentation deep dive and Stadium Pulse help page; Tom's Guide,
GamesRadar, Operation Sports, Game Informer and RogerEbert reviews; Den of
Geek on NFL Blitz; GamesRadar and PocketGamer.biz on Retro Bowl; Bleacher
Report on Madden 15 Gauntlet; EA forums on custom playbooks; SVG on score
bugs.

Roblox UI: Creator Hub docs (cross-platform design, adaptive design,
appearance modifiers, animation, rounded corners, Font); DevForum (Builder
fonts, holographic card effect); PocketGamer.biz on mobile share; Apple HIG
touch targets; Sportskeeda and Pro Game Guides on Roblox football games.
