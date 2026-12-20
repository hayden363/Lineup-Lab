# Lineup Lab: the story

One page that every scene, line and screen follows, so the whole game tells
one story. If a line anywhere disagrees with this page, the line changes.

## The premise

You are a **rookie play-caller**. Tonight you sign with **Lineup Lab**, a
football club famous for the **Lab**: the playbook room under the stadium
where every play is a card. You call the plays, and in the cutscenes you are
the one who walks out of the tunnel.

- **Plays are cards.** You start with the **Rookie Playbook** (10 plays: 1
  Deep, 3 Medium, 3 Short, 3 Run). You earn more from the Daily Drive, Lab
  Packs (coins) and Challenges. A **Playbook** is 10 to 16 of them, balanced.
- **Play Mastery** is how a card gets better: by being used well in real
  games, never with coins (Scouted, Drilled, Chrome, Gold, Lab Legend).
- **Heroes** are players. Nobody signs with a rookie who hasn't won, so the
  first heroes arrive after your **first win**: a quarterback, a receiver and
  a running back (the Rookie Heroes pack). A hero's rating is its level, from
  its start (62 to 78) to 99, earned on the field.
- **The season** is simple: **Next Game** is the next week of Season 1, in the
  big home stadium (the Grand). **Play a Friend** is a scrimmage in **the
  Lot**, a parking-lot field across the street: same size field, smaller and
  rowdier.
- **Challenges** are run by the six **Lab Legends**, retired stars who still
  hang around the Lab and test every new play-caller. Each teaches one part
  of the game, in this order, and each chapter is 5 challenges and a boss:
  1. Grandma Gridiron: the run game.
  2. Professor Pigskin: short passes.
  3. Showtime Sully: deep shots.
  4. Coach Grumbles: defense.
  5. DJ Two-Minute: the two-minute drill.
  6. Captain Comeback: comebacks.
  Beat a Legend's boss to earn a Rare-or-better play pick and a Hero Pack.
  Master a chapter (18 stars) to earn that Legend's signature play.
- **The Gauntlet** unlocks after the six chapters: five games in a row against
  the Legends, two lives.

All characters, heroes and Legends are original. None is based on, named
after or meant to sound like a real person.

## Words the game uses

- The player is "rookie" until their first win, then "coach" is fine; never
  "squad", "captain" or "general manager" for the player.
- Tagline (loading screen, intro title): **Call the plays. Build the
  playbook. Own the field.**
- The club and the room are both "the Lab"; the game is "Lineup Lab".
- The home stadium is "Lineup Lab Stadium" (built in the Grand style). The
  friend field is "the Lot".
- Season 1, Week 1 is the first Next Game.

## Moments, in the order a new player sees them

1. **Loading screen.** The full Lineup Lab logo, the tagline, tips that are
   all true in this game.
2. **Intro** (first visit only, skippable):
   - Night. An aerial shot over the stadium. Caption: "SEASON 1 · WEEK 1 ·
     LINEUP LAB STADIUM". Line: "Tonight the Lab signs a new play-caller."
   - The crowd and the scoreboard ("WELCOME, ROOKIE" when the stadium is
     there). Line: "Every play is a card. Every card is a choice."
   - Orbit of the field. Title: "LINEUP LAB" with the tagline.
   - The tunnel: you, waiting in the light at the tunnel mouth. Line: "Your
     first ten plays are waiting in the Lab."
   - The walk-out, cut on the beat, ending on your name with "ROOKIE
     PLAY-CALLER".
   - Hand-off to the menu, where the Rookie Playbook pack opens.
3. **Welcome back** (later visits): a short push-in, "WELCOME BACK", your name
   and "SEASON 1".
4. **Kickoff** (every Next Game): flyover of the stadium, the crowd, both
   teams on the field, "KICKOFF" with the matchup.
5. **Touchdown**: the spin, "TOUCHDOWN", your name, the score.
6. **First win**: a short celebration scene. Line: "Word gets around fast.
   Three players want to sign with you." Then the Rookie Heroes pack opens:
   "FIRST WIN!" / "Three heroes signed with you."
7. **Challenges**: each Legend introduces each challenge with one line. The
   line must match the challenge: the yards, the score, the clock and the
   play types it says must be the scenario's real numbers.

## Markers the stadium provides for the cutscenes

The stadium model (`LineupLabStadium`, Grand style) holds invisible anchored
parts the cutscenes look for. Each faces where the camera should look. The
cutscenes fall back to automatic shots when a marker is missing.

| Part | Where | Used by |
| --- | --- | --- |
| WalkOutStart, WalkOutEnd, WalkOutTunnelBack | tunnel mouth, 20-yard line, deep in the tunnel | walk-out |
| CamAerial | high above one end zone, looking down the field | intro shot 1, kickoff |
| CamScoreboard | in front of the main scoreboard, looking at it | intro shot 2 |
| CamCrowd | low on the sideline, looking up into the stands | intro shot 2, kickoff, first win |
| CamTunnel | inside the tunnel, behind the player, looking out | intro tunnel shot |
| CamEndZone | at the back of an end zone, low, looking upfield | touchdown, first win |

The main scoreboard has a TextLabel named `ScoreLine`; `StadiumBuilder.setMessage(stadium, text)`
shows a message such as "WELCOME, ROOKIE" on it.
