--!strict
-- Challenges content: six chapters, each run by one of the Lab Legends,
-- retired stars who test every new play-caller (see docs/STORY.md). Every
-- chapter has 5 short challenges and a boss, 3 stars per challenge (clear,
-- bonus, mastery), and a signature play for 18 stars.
--
-- All Legends are made-up characters. They are not based on, named after or
-- meant to sound like any real person, and their lines quote no one.
--
-- Each intro line must use the scenario's real numbers: yards to go
-- (100 - startYardLine on offense; on defense, the CPU starts at its own
-- startYardLine), scoreDiff, clockSeconds, maxPlays and onlyPlayTypes.
--
-- Scenario notes for the game (see Types.Scenario):
--   * startYardLine is the offense's own yard line (1 to 99).
--   * Coach Grumbles' chapter is defense: opponentStyle "DefendDrive" means
--     the CPU has the ball and the player defends. startYardLine is then the
--     CPU offense's own yard line and maxPlays limits the CPU's plays.
--   * opponentStyle values used here are listed in Chapters.OPPONENT_STYLES.

local Types = require(script.Parent.Types)
local Plays = require(script.Parent.Plays)

local Chapters = {}

local STAR_MILESTONES: { number } = { 6, 12 }
local GAUNTLET = { games = 5, lives = 2 }

Chapters.STAR_MILESTONES = STAR_MILESTONES
Chapters.ATTEMPT_COINS = 25
Chapters.BOSS_COINS = 300
Chapters.GAUNTLET = GAUNTLET
Chapters.GAUNTLET_ID = "gauntlet"

-- Every opponentStyle this file uses, with what the game should do for it.
local OPPONENT_STYLES: { [string]: string } = {
	Balanced = "Normal CPU play calling.",
	DefendDrive = "Player is on defense; the CPU offense runs the drive.",
	StackTheBox = "Eight in the box, sells out against the run.",
	TwoDeepZone = "Soft two-deep zone, gives up short throws, takes away deep ones.",
	PressMan = "Press man coverage, jumps short routes, gambles deep.",
	BlitzHeavy = "Blitzes a lot, fast pressure on the quarterback.",
	HurryUp = "CPU offense runs no-huddle at top speed.",
	Prevent = "Deep prevent coverage, protects a lead.",
}
Chapters.OPPONENT_STYLES = OPPONENT_STYLES

-- Route helpers (same field drawing as Plays.luau) -------------------------

local X, SL, TE, SR, Z = -0.85, -0.5, 0.25, 0.5, 0.85
local RB = Vector2.new(0, -0.22)

local function v(x: number, y: number): Vector2
	return Vector2.new(math.clamp(x, -1, 1), y)
end

local function side(x: number): number
	return if x < 0 then -1 else 1
end

local function r(primary: boolean?, ...: Vector2): Types.Route
	return { points = { ... }, primary = primary, kind = "Route" }
end

local function run(...: Vector2): Types.Route
	return { points = { ... }, primary = true, kind = "Run" }
end

local function block(...: Vector2): Types.Route
	return { points = { ... }, primary = false, kind = "Block" }
end

local function go(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 1))
end
local function post(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 0.5), v(x * 0.25, 0.95))
end
local function slant(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 0.07), v(x * 0.35, 0.3))
end
local function hitch(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 0.24), v(x * 0.97, 0.19))
end
local function curl(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 0.4), v(x * 0.85, 0.34))
end
local function dig(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 0.42), v(-x * 0.25, 0.42))
end
local function out(x: number, depth: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, depth), v(side(x) * 0.98, depth))
end
local function flat(x: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, 0.04), v(side(x) * 0.97, 0.09))
end
local function cross(x: number, depth: number, p: boolean?): Types.Route
	return r(p, v(x, 0), v(x, depth * 0.45), v(-x * 0.9, depth))
end
local function wheel(x: number, p: boolean?): Types.Route
	return r(p, v(x * 0.2, -0.15), v(side(x) * 0.9, 0.04), v(side(x) * 0.93, 0.75))
end

-- Content helpers --------------------------------------------------------

local function obj(text: string, stat: Types.Stat, target: number, atMost: boolean?): Types.Objective
	return { text = text, stat = stat, target = target, atMost = atMost }
end

type ScenarioExtras = {
	side: ("Offense" | "Defense")?,
	scoreDiff: number?,
	onlyPlayTypes: { Types.PlayType }?,
	opponentStyle: string?,
}

local function drive(
	startYardLine: number,
	maxPlays: number?,
	clockSeconds: number?,
	extras: ScenarioExtras?
): Types.Scenario
	local e: ScenarioExtras = extras or {}
	return {
		kind = "Drive",
		side = e.side,
		startYardLine = startYardLine,
		maxPlays = maxPlays,
		clockSeconds = clockSeconds,
		scoreDiff = e.scoreDiff,
		onlyPlayTypes = e.onlyPlayTypes,
		opponentStyle = e.opponentStyle,
	}
end

local function half(clockSeconds: number, opponentStyle: string, scoreDiff: number?): Types.Scenario
	return {
		kind = "Half",
		clockSeconds = clockSeconds,
		opponentStyle = opponentStyle,
		scoreDiff = scoreDiff,
	}
end

-- First-clear coins ramp with chapter and challenge order, 100 to 200.
local function coinsFor(chapterOrder: number, order: number): number
	return math.min(200, 100 + (chapterOrder - 1) * 10 + (order - 1) * 10)
end

type ChallengeSpec = {
	title: string,
	intro: string,
	scenario: Types.Scenario,
	clear: Types.Objective,
	bonus: Types.Objective,
	mastery: Types.Objective,
}

local function challenge(
	chapterId: string,
	chapterOrder: number,
	order: number,
	spec: ChallengeSpec
): Types.ChallengeDef
	local isBoss = order == 6
	return {
		id = if isBoss then `{chapterId}_boss` else `{chapterId}_{order}`,
		chapterId = chapterId,
		order = order,
		isBoss = isBoss,
		title = spec.title,
		intro = spec.intro,
		scenario = spec.scenario,
		clear = spec.clear,
		bonus = spec.bonus,
		mastery = spec.mastery,
		firstClearCoins = if isBoss then Chapters.BOSS_COINS else coinsFor(chapterOrder, order),
	}
end

local function character(
	id: string,
	name: string,
	title: string,
	catchphrase: string,
	color1: string,
	color2: string,
	initials: string
): Types.Character
	return {
		id = id,
		name = name,
		title = title,
		catchphrase = catchphrase,
		colors = { Color3.fromHex(color1), Color3.fromHex(color2) },
		initials = initials,
	}
end

local function chapter(
	id: string,
	order: number,
	host: Types.Character,
	theme: string,
	signature: Types.PlayDef,
	specs: { ChallengeSpec }
): Types.ChapterDef
	assert(#specs == 6, `chapter {id} needs 5 challenges and a boss`)
	local list: { Types.ChallengeDef } = {}
	for i, spec in specs do
		table.insert(list, challenge(id, order, i, spec))
	end
	-- Module caching registers each signature once per VM; the guard keeps
	-- a hot reload from tripping the duplicate-id assert.
	if not Plays.get(signature.id) then
		Plays.addSignature(signature)
	end
	return {
		id = id,
		order = order,
		character = host,
		theme = theme,
		signaturePlayId = signature.id,
		challenges = list,
	}
end

local function signature(
	chapterId: string,
	name: string,
	playType: Types.PlayType,
	rarity: Types.Rarity,
	formation: string,
	blurb: string,
	routes: { Types.Route }
): Types.PlayDef
	return {
		id = `sig_{chapterId}`,
		name = name,
		type = playType,
		rarity = rarity,
		formation = formation,
		blurb = blurb,
		routes = routes,
		signature = true,
	}
end

local RUN_ONLY: { Types.PlayType } = { "Run" }
local SHORT_ONLY: { Types.PlayType } = { "Short" }
local DEEP_ONLY: { Types.PlayType } = { "Deep" }
local NO_RUNS_NO_BOMBS: { Types.PlayType } = { "Medium", "Short" }
local AIR_IT_OUT: { Types.PlayType } = { "Deep", "Medium" }

-- Chapter 1: Grandma Gridiron (run plays) ----------------------------------

local GRANDMA = chapter(
	"grandma",
	1,
	character(
		"grandma",
		"Grandma Gridiron",
		"Old-School Legend · 50 Seasons, Still Undefeated at Bingo",
		"Run the ball, sweetie. Then run it again.",
		"#B57EDC",
		"#8B5A2B",
		"GG"
	),
	"The run game, from the handoff to the goal line",
	signature(
		"grandma",
		"Secret Recipe Sweep",
		"Run",
		"Epic",
		"Full House Knit",
		"Three lead blockers and a pinch of love. Nobody knows what's in it.",
		{
			run(RB, v(-0.15, -0.12), v(0.35, -0.02), v(0.5, 0.5)),
			block(v(TE, 0), v(0.4, 0.12)),
			block(v(-0.15, -0.12), v(0.3, 0.08)),
			block(v(0.15, -0.12), v(0.55, 0.1)),
		}
	),
	{
		{
			title = "Meat and Potatoes",
			intro = "Sixty yards, eight plays. Back in my day we only HAD the run. Lean on it and score, dear.",
			scenario = drive(40, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Rush for 40+ yards", "rushYards", 40),
			mastery = obj("Score on a run play", "runTouchdowns", 1),
		},
		{
			title = "Second Helpings",
			intro = "You look hungry, dear. Have another drive: 65 yards. Eat your vegetables first. That means runs.",
			scenario = drive(35, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Get 3 first downs", "firstDowns", 3),
			mastery = obj("Rush for 60+ yards", "rushYards", 60),
		},
		{
			title = "Goal Line Granny",
			intro = "Ten yards, four plays. I've crossed the street faster than that. Run it in, sweetie!",
			scenario = drive(90, 4, 90),
			clear = obj("Score on a run play", "runTouchdowns", 1),
			bonus = obj("Score in 3 plays or fewer", "playsCalled", 3, true),
			mastery = obj("Score on the very first play", "playsCalled", 1, true),
		},
		{
			title = "Rocking Chair Drive",
			intro = "Seventy yards. Nice and steady, like my rocking chair. Stack up first downs and score.",
			scenario = drive(30, 10, 180),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Rush for 70+ yards", "rushYards", 70),
			mastery = obj("Get 4 first downs", "firstDowns", 4),
		},
		{
			title = "No Passing at the Dinner Table",
			intro = "House rules: no throwing. Not the ball, not the potatoes. Run plays only, all 75 yards!",
			scenario = drive(25, 10, 180, { onlyPlayTypes = RUN_ONLY }),
			clear = obj("Score a touchdown with only Run plays", "touchdowns", 1),
			bonus = obj("Rush for 75+ yards", "rushYards", 75),
			mastery = obj("Score in 7 plays or fewer", "playsCalled", 7, true),
		},
		{
			title = "BOSS: Sunday Dinner Showdown",
			intro = "My knitting club stacks eight in the box and has never lost a half. Pass the gravy, then win it.",
			scenario = half(300, "StackTheBox"),
			clear = obj("Beat Grandma's team", "wins", 1),
			bonus = obj("Rush for 100+ yards", "rushYards", 100),
			mastery = obj("Win by 14 or more", "margin", 14),
		},
	}
)

-- Chapter 2: Professor Pigskin (short passing) -------------------------------

local PROFESSOR = chapter(
	"professor",
	2,
	character(
		"professor",
		"Professor Pigskin",
		"Tenured Professor of the Short Pass · Grades in Red Ink",
		"Short throws, long drives. Class dismissed!",
		"#2F5D50",
		"#F2E8C9",
		"PP"
	),
	"Short passes that keep the chains moving",
	signature(
		"professor",
		"The Pop Quiz",
		"Short",
		"Epic",
		"Gun Lecture Hall",
		"Four quick answers. The defense didn't study.",
		{
			r(true, v(SL, 0), v(SL, 0.15), v(-0.05, 0.18)),
			flat(SR),
			hitch(Z),
			slant(X),
		}
	),
	{
		{
			title = "Lesson One: Short and Sweet",
			intro = "Class is in session! Lesson one: a short pass is a sure pass. Complete four of them.",
			scenario = drive(30, 8, 150),
			clear = obj("Complete 4 passes", "completions", 4),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Throw for 60+ yards", "passYards", 60),
		},
		{
			title = "Show Your Work",
			intro = "Don't just give me the answer. Show every step: catch, first down, catch. Then score.",
			scenario = drive(35, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete 5 passes", "completions", 5),
			mastery = obj("Get 4 first downs", "firstDowns", 4),
		},
		{
			title = "Extra Credit",
			intro = "Seventy-five yards, ten plays. I made a slideshow about it. It has 200 slides. Go score!",
			scenario = drive(25, 10, 180),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Throw for 75+ yards", "passYards", 75),
			mastery = obj("Score on a pass", "passTouchdowns", 1),
		},
		{
			title = "Third Down Thesis",
			intro = "My thesis: first downs are good. Prove it with three in six plays. Peer reviewed by my cat.",
			scenario = drive(40, 6, 120),
			clear = obj("Get 3 first downs", "firstDowns", 3),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Complete 5 passes", "completions", 5),
		},
		{
			title = "Pop Quiz: Shorts Only",
			intro = "Pop quiz! Short passes only, 75 yards to the end zone. Pencils down, helmets on.",
			scenario = drive(25, 10, 180, { onlyPlayTypes = SHORT_ONLY }),
			clear = obj("Score a touchdown with only Short plays", "touchdowns", 1),
			bonus = obj("Complete 6 passes", "completions", 6),
			mastery = obj("Throw for 75+ yards", "passYards", 75),
		},
		{
			title = "BOSS: The Thesis Defense",
			intro = "My two-deep zone takes away the deep ball. I calculated it unbeatable. Prove my math wrong.",
			scenario = half(300, "TwoDeepZone"),
			clear = obj("Beat the Professor's team", "wins", 1),
			bonus = obj("Complete 10 passes", "completions", 10),
			mastery = obj("Allow 7 points or fewer", "pointsAllowed", 7, true),
		},
	}
)

-- Chapter 3: Showtime Sully (deep shots) ------------------------------------

local SULLY = chapter(
	"sully",
	3,
	character(
		"sully",
		"Showtime Sully",
		"Retired Shutdown Corner · Owns 40 Pairs of Sunglasses",
		"Go ahead, throw it deep. I DARE you.",
		"#FF3EA5",
		"#00E5FF",
		"SS"
	),
	"Deep shots that take the top off a defense",
	signature(
		"sully",
		"Spotlight Bomb",
		"Deep",
		"Epic",
		"Gun Showtime",
		"Three decoys, one rocket, and Sully won't stop talking about it.",
		{
			go(Z, true),
			post(X),
			out(SL, 0.2),
			wheel(1),
		}
	),
	{
		{
			title = "Prove It",
			intro = "Nobody throws deep on me. NOBODY. Go on, complete one Deep pass. I'll wait.",
			scenario = drive(35, 8, 150),
			clear = obj("Complete a Deep pass", "deepCompletions", 1),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "Highlight Reel",
			intro = "I'm filming my highlight tape. Two catches of 20+ yards on me? Don't you dare.",
			scenario = drive(30, 8, 150),
			clear = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Throw for 100+ yards", "passYards", 100),
		},
		{
			title = "Over the Top",
			intro = "Eighty yards, eight plays. That's a whole highlight tape. Score, and make it pretty.",
			scenario = drive(20, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete 2 Deep passes", "deepCompletions", 2),
			mastery = obj("Score in 5 plays or fewer", "playsCalled", 5, true),
		},
		{
			title = "Bomb Squad",
			intro = "Four plays, sixty yards. Score through the air. I already practiced my 'no way!' face.",
			scenario = drive(40, 4, 90),
			clear = obj("Score on a pass", "passTouchdowns", 1),
			bonus = obj("Complete a pass of 20+ yards", "longCompletions", 1),
			mastery = obj("Score in 2 plays or fewer", "playsCalled", 2, true),
		},
		{
			title = "Deep or Go Home",
			intro = "New rule: Deep plays only, 75 yards. Call anything else and it doesn't count. My show!",
			scenario = drive(25, 8, 150, { onlyPlayTypes = DEEP_ONLY }),
			clear = obj("Score a touchdown with only Deep plays", "touchdowns", 1),
			bonus = obj("Complete 3 Deep passes", "deepCompletions", 3),
			mastery = obj("Throw for 120+ yards", "passYards", 120),
		},
		{
			title = "BOSS: Sully's Big Show",
			intro = "Lights! Camera! Press coverage! My corners play you tight all half. Beat them over the top.",
			scenario = half(300, "PressMan"),
			clear = obj("Beat Sully's team", "wins", 1),
			bonus = obj("Complete 4 passes of 20+ yards", "longCompletions", 4),
			mastery = obj("Throw 3 touchdown passes", "passTouchdowns", 3),
		},
	}
)

-- Chapter 4: Coach Grumbles (getting stops) ---------------------------------

local GRUMBLES = chapter(
	"grumbles",
	4,
	character(
		"grumbles",
		"Coach Grumbles",
		"Retired Defensive Coach · Last Smiled in 1987",
		"Hmph. Smiling is for people who allow touchdowns.",
		"#4B5563",
		"#E11D48",
		"CG"
	),
	"Defense, with sacks, takeaways and stops",
	signature(
		"grumbles",
		"Grumble Rumble",
		"Run",
		"Epic",
		"Jumbo Grump",
		"A power run so boring it puts the defense to sleep. Then it scores.",
		{
			run(RB, v(0, -0.08), v(-0.1, 0.15), v(-0.05, 0.45)),
			block(v(-0.2, -0.12), v(-0.15, 0.1)),
			block(v(TE, 0), v(0.05, 0.1)),
			block(v(-0.35, 0), v(-0.3, 0.12)),
		}
	),
	{
		{
			title = "Bend, Don't Break",
			intro = "Hmph. You're on defense. They start at their own 30. Don't let them score. Don't smile.",
			scenario = drive(30, 10, 150, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Stop the drive without allowing points", "stops", 1),
			bonus = obj("Get a sack", "sacks", 1),
			mastery = obj("Force a turnover", "turnovers", 1),
		},
		{
			title = "No Fly Zone",
			intro = "They start at their 40 and think they can pass on us. Stop the drive. I'm always right.",
			scenario = drive(40, 10, 150, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Stop the drive without allowing points", "stops", 1),
			bonus = obj("Get 2 sacks", "sacks", 2),
			mastery = obj("Force a turnover", "turnovers", 1),
		},
		{
			title = "Sack Lunch",
			intro = "I packed you a lunch. It's a sack. Now go get the quarterback.",
			scenario = drive(35, 10, 150, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Get a sack", "sacks", 1),
			bonus = obj("Stop the drive without allowing points", "stops", 1),
			mastery = obj("Get 3 sacks", "sacks", 3),
		},
		{
			title = "Red Zone Grumpiness",
			intro = "They're twenty yards from the end zone. Keep them out. My watch is grumpy too.",
			scenario = drive(80, 8, 120, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Stop the drive without allowing points", "stops", 1),
			bonus = obj("Force a turnover", "turnovers", 1),
			mastery = obj("Get 2 sacks", "sacks", 2),
		},
		{
			title = "Guard the Lead",
			intro = "We're up by 3 and they start at their 25. Hold them to zero, or I frown harder.",
			scenario = drive(25, 12, 180, { opponentStyle = "DefendDrive", side = "Defense", scoreDiff = 3 }),
			clear = obj("Keep the lead: stop them without allowing points", "stops", 1),
			bonus = obj("Force a turnover", "turnovers", 1),
			mastery = obj("Get 3 sacks", "sacks", 3),
		},
		{
			title = "BOSS: The Grudge Match",
			intro = "My defense blitzes. A lot. I haven't smiled since 1987. Win this half and maybe I will.",
			scenario = half(300, "BlitzHeavy"),
			clear = obj("Beat the Coach's team", "wins", 1),
			bonus = obj("Allow 7 points or fewer", "pointsAllowed", 7, true),
			mastery = obj("Force 2 turnovers", "turnovers", 2),
		},
	}
)

-- Chapter 5: DJ Two-Minute (two-minute drill) -------------------------------

local DJ = chapter(
	"dj",
	5,
	character(
		"dj",
		"DJ Two-Minute",
		"Halftime Show Superstar · Tempo Enthusiast",
		"When the beat drops, you hurry up!",
		"#FACC15",
		"#7C3AED",
		"DJ"
	),
	"The two-minute drill, beating the clock",
	signature(
		"dj",
		"Bass Drop",
		"Medium",
		"Epic",
		"Gun Turntable",
		"Drop it right between the speakers. Er, the safeties.",
		{
			dig(Z, true),
			go(SR),
			cross(SL, 0.3),
			curl(X),
		}
	),
	{
		{
			title = "Warm-Up Mix",
			intro = "Check, one two! Sixty-five yards, two minutes on the clock. Get this party to the end zone!",
			scenario = drive(35, nil, 120),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete 5 passes", "completions", 5),
			mastery = obj("Get 4 first downs", "firstDowns", 4),
		},
		{
			title = "Hurry-Up Remix",
			intro = "Same two minutes, 75 yards this time. Faster! This track is 200 beats a minute and so are you!",
			scenario = drive(25, nil, 120),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Throw for 100+ yards", "passYards", 100),
			mastery = obj("Score in 8 plays or fewer", "playsCalled", 8, true),
		},
		{
			title = "Sixty-Second Set",
			intro = "One minute. Sixty yards. One big drop. No pressure. Okay, a LITTLE pressure.",
			scenario = drive(40, nil, 60),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete a pass of 20+ yards", "longCompletions", 1),
			mastery = obj("Score in 5 plays or fewer", "playsCalled", 5, true),
		},
		{
			title = "Beat the Buzzer",
			intro = "Eighty yards, 100 seconds, and the crowd is already counting down. Make some noise!",
			scenario = drive(20, nil, 100),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Get 5 first downs", "firstDowns", 5),
			mastery = obj("Throw for 120+ yards", "passYards", 120),
		},
		{
			title = "The Mid-Tempo Mashup",
			intro = "Tonight's playlist: no runs, no bombs. Medium and Short plays only, 75 yards in 90 seconds.",
			scenario = drive(25, nil, 90, { onlyPlayTypes = NO_RUNS_NO_BOMBS }),
			clear = obj("Score a touchdown with only Medium and Short plays", "touchdowns", 1),
			bonus = obj("Complete 6 passes", "completions", 6),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "BOSS: Halftime Headliner",
			intro = "I'm the headliner and my offense never huddles. Outscore them this half or get dropped!",
			scenario = half(240, "HurryUp"),
			clear = obj("Beat the DJ's team", "wins", 1),
			bonus = obj("Score 3 touchdowns", "touchdowns", 3),
			mastery = obj("Win by 10 or more", "margin", 10),
		},
	}
)

-- Chapter 6: Captain Comeback (comebacks) -----------------------------------

local CAPTAIN = chapter(
	"captain",
	6,
	character(
		"captain",
		"Captain Comeback",
		"Retired Quarterback · Never Leaves Early",
		"Behind? Good. Now it's a story.",
		"#2563EB",
		"#F97316",
		"CC"
	),
	"Comebacks when you're behind and time is short",
	signature(
		"captain",
		"Never Say Never",
		"Deep",
		"Legendary",
		"Gun Miracle",
		"Four verticals and a wheel. Works best when everyone says it won't.",
		{
			go(X),
			go(SL, true),
			go(SR),
			go(Z),
			wheel(-1),
		}
	),
	{
		{
			title = "Down by Four",
			intro = "Down 4, two minutes, 70 yards to go. Fantastic! I LIVE for this. Go take the lead, partner!",
			scenario = drive(30, nil, 120, { scoreDiff = -4 }),
			clear = obj("Score the go-ahead touchdown", "touchdowns", 1),
			bonus = obj("Get 4 first downs", "firstDowns", 4),
			mastery = obj("Score in 8 plays or fewer", "playsCalled", 8, true),
		},
		{
			title = "Backed Up",
			intro = "Our own 5, down by 3, and the fans are leaving. Big mistake. Go 95 yards and win it.",
			scenario = drive(5, nil, 150, { scoreDiff = -3 }),
			clear = obj("Go 95 yards for the winning touchdown", "touchdowns", 1),
			bonus = obj("Rush for 30+ yards", "rushYards", 30),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "Fourth Quarter Fever",
			intro = "Seventy-five seconds, 75 yards, down by 6. We need a touchdown. My heart rate is totally fine.",
			scenario = drive(25, nil, 75, { scoreDiff = -6 }),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete a Deep pass", "deepCompletions", 1),
			mastery = obj("Score in 5 plays or fewer", "playsCalled", 5, true),
		},
		{
			title = "One Minute, No Problem",
			intro = "One minute, 80 yards, down by 5. The other sideline is already celebrating. Silly them.",
			scenario = drive(20, nil, 60, { scoreDiff = -5 }),
			clear = obj("Score the winning touchdown", "touchdowns", 1),
			bonus = obj("Complete 6 passes", "completions", 6),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "The Last Gasp",
			intro = "Twenty seconds, three plays, fifty yards, down by 4. Deep and Medium plays only. Air it out!",
			scenario = drive(50, 3, 20, { scoreDiff = -4, onlyPlayTypes = AIR_IT_OUT }),
			clear = obj("Score the winning touchdown with only Deep and Medium plays", "touchdowns", 1),
			bonus = obj("Complete a Deep pass", "deepCompletions", 1),
			mastery = obj("Score on your first play", "playsCalled", 1, true),
		},
		{
			title = "BOSS: The Impossible Half",
			intro = "You start this half down 14 against my prevent defense. They say it's impossible. Prove them wrong.",
			scenario = half(300, "Prevent", -14),
			clear = obj("Come back and win", "wins", 1),
			bonus = obj("Score 3 touchdowns", "touchdowns", 3),
			mastery = obj("Win by 7 or more", "margin", 7),
		},
	}
)

local LIST: { Types.ChapterDef } = { GRANDMA, PROFESSOR, SULLY, GRUMBLES, DJ, CAPTAIN }
Chapters.LIST = LIST

local chapterById: { [string]: Types.ChapterDef } = {}
local challengeById: { [string]: Types.ChallengeDef } = {}
for _, def in LIST do
	assert(not chapterById[def.id], `duplicate chapter id {def.id}`)
	chapterById[def.id] = def
	for _, c in def.challenges do
		assert(not challengeById[c.id], `duplicate challenge id {c.id}`)
		challengeById[c.id] = c
	end
end

function Chapters.get(chapterId: string): Types.ChapterDef?
	return chapterById[chapterId]
end

function Chapters.getChallenge(challengeId: string): (Types.ChallengeDef?, Types.ChapterDef?)
	local def = challengeById[challengeId]
	if not def then
		return nil, nil
	end
	return def, chapterById[def.chapterId]
end

-- The boss of a chapter (always the last challenge).
function Chapters.boss(chapterId: string): Types.ChallengeDef?
	local def = chapterById[chapterId]
	return if def then def.challenges[#def.challenges] else nil
end

local function hasClear(data: Types.PlayerData, challengeId: string): boolean
	local progress = data.challenges and data.challenges[challengeId]
	return progress ~= nil and progress.stars ~= nil and progress.stars.clear == true
end

local function bossBeaten(data: Types.PlayerData, chapterId: string): boolean
	local progress = data.chapters and data.chapters[chapterId]
	if progress and progress.bossCleared then
		return true
	end
	return hasClear(data, `{chapterId}_boss`)
end

-- Stars earned in one chapter (0 to 18).
function Chapters.chapterStars(data: Types.PlayerData, chapterId: string): number
	local def = chapterById[chapterId]
	if not def or not data.challenges then
		return 0
	end
	local total = 0
	for _, c in def.challenges do
		local progress = data.challenges[c.id]
		if progress and progress.stars then
			total += (if progress.stars.clear then 1 else 0) + (if progress.stars.bonus then 1 else 0) + (if progress.stars.mastery
				then 1
				else 0)
		end
	end
	return total
end

-- Whether the player may start a challenge. The reason is player-facing.
function Chapters.isUnlocked(data: Types.PlayerData, challengeId: string): (boolean, string?)
	local def, chapterDef = Chapters.getChallenge(challengeId)
	if not def or not chapterDef then
		return false, "That challenge doesn't exist."
	end
	if def.order > 1 then
		local previous = chapterDef.challenges[def.order - 1]
		if not hasClear(data, previous.id) then
			return false, `Clear "{previous.title}" first.`
		end
		return true, nil
	end
	if chapterDef.order == 1 then
		return true, nil
	end
	local previousChapter = LIST[chapterDef.order - 1]
	if not bossBeaten(data, previousChapter.id) then
		return false, `Beat {previousChapter.character.name}'s boss challenge to meet {chapterDef.character.name}.`
	end
	return true, nil
end

-- The Gauntlet opens once every chapter's boss is beaten.
function Chapters.isGauntletUnlocked(data: Types.PlayerData): (boolean, string?)
	local remaining = 0
	for _, def in LIST do
		if not bossBeaten(data, def.id) then
			remaining += 1
		end
	end
	if remaining > 0 then
		local noun = if remaining == 1 then "boss" else "bosses"
		return false, `Beat every chapter's boss to unlock the Gauntlet ({remaining} {noun} left).`
	end
	return true, nil
end

return Chapters
