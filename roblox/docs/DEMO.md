# Board demo: 5 minutes with the demo panel

Everything here runs in a Studio test session with no real matches. The
**DEMO** button (top left, gold) opens the panel; **F4** also toggles it.
Every button shows its result on the coloured line at the top of the panel.

## Before the meeting (5 minutes, not part of the demo)

1. Run `rojo serve` in the `roblox` folder and connect the Rojo plugin in
   Studio (see `docs/SETUP.md`, steps 1 and 2).
2. Press **Play**. Open the panel, scroll to **Reset**, tap **Reset my
   data** twice. Stop the game.
3. Studio: View tab, close the Output and Properties windows so the game
   view is big. Turn graphics up (Studio Settings > Rendering, quality 21).
4. Have the panel closed when you start.

Tip: rewards (pack reveals, challenge results, Mastery upgrades) only show
while the menu is on screen. If a step hid the menu, tap **Show menu**
under Menus first.

## The script

| Time | Click | Say (one line) |
| --- | --- | --- |
| 0:00 | Press **Play** | "First impression: the loading screen builds the Lineup Lab logo, then a movie-style intro walks you onto the field." |
| 0:35 | Nothing: the Rookie Playbook pack opens by itself | "Plays are cards now. New players get a complete starter playbook, revealed one card at a time." |
| 1:00 | Tap through the cards, then the **My Team** tile, **Playbook** tab | "You build your own balanced playbook: at least 1 deep, 3 medium, 3 short and 3 runs, checked by the server." |
| 1:25 | Panel > Packs > **Daily Drive**, then My Team > **Packs**, open it, tap **View odds** | "Finishing the Daily Drive earns a pack. Odds are printed on every pack, and nothing is sold for Robux." |
| 1:50 | Panel > Menus > **Challenges** | "Career is now Challenges: six chapters, each hosted by an original comedy character." |
| 2:05 | Panel > Challenges: chapter **Grandma Gridiron**, challenge **#1**, tap **★★★** | "Short drive challenges inside real gameplay, three stars each, with a reward every time." |
| 2:25 | Panel > **Clear whole chapter (18 stars)**, tap through the results and the reward choice | "Finish a chapter and you get Chapter Packs, a choice of rare plays and the host's signature play you can't get anywhere else." |
| 2:55 | Panel > Plays and Mastery: picker on **Four Verticals**, tap **Finish next tier** three times, then **Legend** | "Cards upgrade by being used well in real games, not with coins: five tiers, each with its own look and boost, capped at +8% so skill still wins." |
| 3:25 | Menus > **My Team** to show the upgraded card | "Each tier changes the card: steel, chrome, gold, then a holographic Lab Legend frame." |
| 3:40 | Panel > Stadiums > **Grand (Next Game)**, then **Night lights** | "Next Game walks you into a full night stadium built around the same field." |
| 3:55 | Panel > Cutscenes > **Kickoff** | "Every game opens like a broadcast." |
| 4:05 | Panel > Stadiums > **The Lot (Friend)** | "Play a Friend uses the Lot: same field, smaller and rowdier." |
| 4:15 | Panel > Field FX > **Spawn receivers**, **Run routes**, then press **2** (or tap a badge) | "On the field, Madden-style X, Y, RB, A, B icons float over each receiver without covering them, and the primary read pulses." |
| 4:35 | **Ball carrier**, **Hot streak**, **Big Hit**, **Touchdown** | "Players feel cooler: the ball carrier glows, hot players catch fire and big moments get their own effects, lighter on phones." |
| 4:50 | Panel > Cutscenes > **Touchdown**, then Menus > **Show menu** | "And a score gets the full touchdown moment. That's Lineup Lab." |

## Heroes (a 60-second beat)

Heroes are upgradable player cards: a first win opens the Rookie Heroes
pack, and every hero climbs from its starting rating to 99 by playing. Run
this after the main script, or on its own after **Reset heroes**. The
panel's **Heroes** section has every button.

| Time | Click | Say (one line) |
| --- | --- | --- |
| 0:00 | Panel > Heroes > **Play a demo win** | "Your first win gives you something new: heroes." |
| 0:05 | Nothing: the Rookie Heroes pack opens by itself ("FIRST WIN! MEET YOUR HEROES"). Tap through the three cards | "A quarterback, a receiver and a running back, one Rare or better. Epic and Legendary heroes get the big reveal." |
| 0:25 | **SEE MY HEROES** | "They go straight into your lineup. Each one boosts the plays that use them: the QB helps Deep, Medium and Short throws, the back helps runs." |
| 0:35 | Tap the QB card | "Every hero is rated from the 60s up to 99. That rating is its level. You raise it by playing: reps, big plays, challenge stars and duplicates. No coins." |
| 0:45 | Close the sheet, Panel > Heroes > **+500 XP to my QB** | "Here's what a few good games look like: the rating counts up, and crossing 70, 80 or 90 changes the card's tier and frame." |
| 0:55 | Panel > Heroes > **Give Hero Pack**, then **OPEN HERO PACK** on the Heroes screen | "More heroes come from Hero Packs. A duplicate isn't wasted: it becomes Film Room XP." |

Notes:

- The Rookie Heroes pack only comes once. To show it again, tap **Reset
  heroes** twice, then **Play a demo win**.
- **Play a demo win** with heroes already in the lineup gives them game XP,
  so their level-up screen follows (it waits for the menu).
- **+500 XP to my QB** needs a QB in the lineup, so open the Rookie Heroes
  pack first.
- Demo win, Hero XP and Reset heroes are Studio-only, like Mastery.

## If something goes wrong

- **A button says "Slow down a moment"**: wait a second and tap again.
- **A cutscene doesn't play**: another one is still running, or the join
  intro hasn't finished. Wait for it to end.
- **Rewards don't appear**: tap **Show menu**; they wait for the menu.
- **The stadium looks empty around you**: tap **Go to field**. Without a
  marked field part the panel builds a plain temporary field where you
  stand.
- **Start over**: Reset (tap twice), then stop and press Play again.
- **The panel says "Studio only today"**: you're on a live server. Challenge
  scoring, Mastery progress and Reset only work in a Studio test session.
