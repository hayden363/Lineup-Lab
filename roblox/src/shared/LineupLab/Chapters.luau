--!strict
-- Challenges content: six chapters, each hosted by an original parody
-- character. Every chapter has 5 short challenges and a boss, 3 stars per
-- challenge (clear, bonus, mastery), and a signature play for 18 stars.
--
-- All hosts are made-up characters. They are not based on, named after or
-- meant to sound like any real person.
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
	"Run plays: pound the rock and move the chains on the ground.",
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
			intro = "Back in my day we didn't even HAVE forward passes. Show me a real drive, dear.",
			scenario = drive(40, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Rush for 40+ yards", "rushYards", 40),
			mastery = obj("Score on a run play", "runTouchdowns", 1),
		},
		{
			title = "Second Helpings",
			intro = "You look hungry. Have another drive. And eat your vegetables: that means run plays.",
			scenario = drive(35, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Get 3 first downs", "firstDowns", 3),
			mastery = obj("Rush for 60+ yards", "rushYards", 60),
		},
		{
			title = "Goal Line Granny",
			intro = "Ten yards to go. I've crossed the street faster than that. Run it in!",
			scenario = drive(90, 4, 90),
			clear = obj("Score on a run play", "runTouchdowns", 1),
			bonus = obj("Score in 3 plays or fewer", "playsCalled", 3, true),
			mastery = obj("Score on the very first play", "playsCalled", 1, true),
		},
		{
			title = "Rocking Chair Drive",
			intro = "Nice and steady, like my rocking chair. Long drive, lots of first downs.",
			scenario = drive(30, 10, 180),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Rush for 70+ yards", "rushYards", 70),
			mastery = obj("Get 4 first downs", "firstDowns", 4),
		},
		{
			title = "No Passing at the Dinner Table",
			intro = "House rules: no throwing. Not the ball, not the mashed potatoes. Run plays only!",
			scenario = drive(25, 10, 180, { onlyPlayTypes = RUN_ONLY }),
			clear = obj("Score a touchdown using only run plays", "touchdowns", 1),
			bonus = obj("Rush for 75+ yards", "rushYards", 75),
			mastery = obj("Score in 7 plays or fewer", "playsCalled", 7, true),
		},
		{
			title = "BOSS: Sunday Dinner Showdown",
			intro = "My knitting club plays defense. They've never lost. Now pass the gravy and let's play.",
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
		"TV Booth Analyst Who Draws on Everything",
		"BOOM! Draw it up short and watch the little guy GO!",
		"#2F5D50",
		"#F2E8C9",
		"PP"
	),
	"Short passing: quick reads, easy completions, keep the chains moving.",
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
			intro = "Class is in session! A short pass is just a long pass that already finished its homework.",
			scenario = drive(30, 8, 150),
			clear = obj("Complete 4 passes", "completions", 4),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Throw for 60+ yards", "passYards", 60),
		},
		{
			title = "Show Your Work",
			intro = "I don't just want the answer. I want every step. Every completion. Every first down.",
			scenario = drive(35, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete 5 passes", "completions", 5),
			mastery = obj("Get 4 first downs", "firstDowns", 4),
		},
		{
			title = "Extra Credit",
			intro = "Seventy-five yards of field. I've prepared a slideshow. It has 200 slides. Go!",
			scenario = drive(25, 10, 180),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Throw for 75+ yards", "passYards", 75),
			mastery = obj("Score on a pass", "passTouchdowns", 1),
		},
		{
			title = "Third Down Thesis",
			intro = "My research shows first downs are good. Very good. Peer reviewed by my cat.",
			scenario = drive(40, 6, 120),
			clear = obj("Get 3 first downs", "firstDowns", 3),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Complete 5 passes", "completions", 5),
		},
		{
			title = "Pop Quiz: Shorts Only",
			intro = "Surprise test! Short passes only. Pencils down, helmets on.",
			scenario = drive(25, 10, 180, { onlyPlayTypes = SHORT_ONLY }),
			clear = obj("Score a touchdown using only short passes", "touchdowns", 1),
			bonus = obj("Complete 6 passes", "completions", 6),
			mastery = obj("Throw for 75+ yards", "passYards", 75),
		},
		{
			title = "BOSS: The Thesis Defense",
			intro = "My defense is a two-deep zone. I calculated it to be unbeatable. Prove my math wrong.",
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
		"Shutdown Corner · Owns 40 Pairs of Sunglasses",
		"Go ahead, throw it deep. I DARE you.",
		"#FF3EA5",
		"#00E5FF",
		"SS"
	),
	"Deep shots: take the top off the defense with big plays.",
	signature(
		"sully",
		"Spotlight Bomb",
		"Deep",
		"Epic",
		"Gun Showtime",
		"Two decoys, one rocket, zero chance he stops talking.",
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
			intro = "Nobody throws deep on me. NOBODY. Okay, maybe you can try. Once.",
			scenario = drive(35, 8, 150),
			clear = obj("Complete a Deep pass", "deepCompletions", 1),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "Highlight Reel",
			intro = "I'm filming my highlight tape today. Please do NOT make me look bad.",
			scenario = drive(30, 8, 150),
			clear = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
			bonus = obj("Score a touchdown", "touchdowns", 1),
			mastery = obj("Throw for 100+ yards", "passYards", 100),
		},
		{
			title = "Over the Top",
			intro = "Eighty yards? That's like four of my famous backflips. Let's see you do it.",
			scenario = drive(20, 8, 150),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete 2 Deep passes", "deepCompletions", 2),
			mastery = obj("Score in 5 plays or fewer", "playsCalled", 5, true),
		},
		{
			title = "Bomb Squad",
			intro = "Four plays, sixty yards. I already practiced my 'no way!' face.",
			scenario = drive(40, 4, 90),
			clear = obj("Score on a pass", "passTouchdowns", 1),
			bonus = obj("Complete a pass of 20+ yards", "longCompletions", 1),
			mastery = obj("Score in 2 plays or fewer", "playsCalled", 2, true),
		},
		{
			title = "Deep or Go Home",
			intro = "New rule: only deep balls. If it's short, it doesn't count. My rules, my show!",
			scenario = drive(25, 8, 150, { onlyPlayTypes = DEEP_ONLY }),
			clear = obj("Score a touchdown using only deep passes", "touchdowns", 1),
			bonus = obj("Complete 3 Deep passes", "deepCompletions", 3),
			mastery = obj("Throw for 120+ yards", "passYards", 120),
		},
		{
			title = "BOSS: Sully's Big Show",
			intro = "Lights! Camera! Press coverage! It's MY show and I'm the star. Try to keep up.",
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
		"Hooded Genius Coach · Has Never Answered a Question",
		"We're on to the next drive. Smiling is for people who allow touchdowns.",
		"#4B5563",
		"#E11D48",
		"CG"
	),
	"Getting stops: sacks, takeaways and drives that go nowhere.",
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
			intro = "Hmph. You're on defense. Don't let them score. Don't let them smile. Go.",
			scenario = drive(30, 10, 150, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Stop the drive without allowing points", "stops", 1),
			bonus = obj("Get a sack", "sacks", 1),
			mastery = obj("Force a turnover", "turnovers", 1),
		},
		{
			title = "No Fly Zone",
			intro = "They think they can pass on us. I think they're wrong. I'm always right. Ask anyone.",
			scenario = drive(40, 10, 150, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Stop the drive without allowing points", "stops", 1),
			bonus = obj("Get 2 sacks", "sacks", 2),
			mastery = obj("Force a turnover", "turnovers", 1),
		},
		{
			title = "Sack Lunch",
			intro = "I packed you a lunch. It's sacks. Only sacks. Now go get the quarterback.",
			scenario = drive(35, 10, 150, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Get a sack", "sacks", 1),
			bonus = obj("Stop the drive without allowing points", "stops", 1),
			mastery = obj("Get 3 sacks", "sacks", 3),
		},
		{
			title = "Red Zone Grumpiness",
			intro = "They're twenty yards from the end zone. Not on my watch. My watch is also grumpy.",
			scenario = drive(80, 8, 120, { opponentStyle = "DefendDrive", side = "Defense" }),
			clear = obj("Don't let them score", "stops", 1),
			bonus = obj("Force a turnover", "turnovers", 1),
			mastery = obj("Get 2 sacks", "sacks", 2),
		},
		{
			title = "Guard the Lead",
			intro = "We're up by 3. If you blow this lead, I will frown even harder. You don't want that.",
			scenario = drive(25, 12, 180, { opponentStyle = "DefendDrive", side = "Defense", scoreDiff = 3 }),
			clear = obj("Protect the 3-point lead: stop the drive", "stops", 1),
			bonus = obj("Force a turnover", "turnovers", 1),
			mastery = obj("Get 3 sacks", "sacks", 3),
		},
		{
			title = "BOSS: The Grudge Match",
			intro = "My defense blitzes every play. Every. Single. Play. I haven't smiled since 1987. Make me.",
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
	"Two-minute drill: beat the clock with quick, smart drives.",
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
			intro = "Check, check, one two! Two minutes on the clock. Let's get this party moving!",
			scenario = drive(35, nil, 120),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete 5 passes", "completions", 5),
			mastery = obj("Get 4 first downs", "firstDowns", 4),
		},
		{
			title = "Hurry-Up Remix",
			intro = "Faster! FASTER! This track is 200 beats per minute and so are you!",
			scenario = drive(25, nil, 120),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Throw for 100+ yards", "passYards", 100),
			mastery = obj("Score in 8 plays or fewer", "playsCalled", 8, true),
		},
		{
			title = "Sixty-Second Set",
			intro = "One minute. Sixty yards. One epic drop. No pressure. Okay, a LITTLE pressure.",
			scenario = drive(40, nil, 60),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Complete a pass of 20+ yards", "longCompletions", 1),
			mastery = obj("Score in 5 plays or fewer", "playsCalled", 5, true),
		},
		{
			title = "Beat the Buzzer",
			intro = "Eighty yards and the crowd is already counting down. Make some noise!",
			scenario = drive(20, nil, 100),
			clear = obj("Score a touchdown", "touchdowns", 1),
			bonus = obj("Get 5 first downs", "firstDowns", 5),
			mastery = obj("Throw for 120+ yards", "passYards", 120),
		},
		{
			title = "The Mid-Tempo Mashup",
			intro = "Tonight's playlist: no runs, no bombs. Just medium and short passes. Bring it!",
			scenario = drive(25, nil, 90, { onlyPlayTypes = NO_RUNS_NO_BOMBS }),
			clear = obj("Score a touchdown using medium and short passes", "touchdowns", 1),
			bonus = obj("Complete 6 passes", "completions", 6),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "BOSS: Halftime Headliner",
			intro = "I'm the headliner and my offense never huddles. Keep up with the beat or get dropped!",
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
		"Ageless Quarterback · Owns Too Many Rings",
		"Down by 25? Relax. I've been here before.",
		"#2563EB",
		"#F97316",
		"CC"
	),
	"Comebacks: score when you're behind and the clock is running out.",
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
			intro = "We're losing! Fantastic! I LIVE for this. Score the go-ahead touchdown, partner!",
			scenario = drive(30, nil, 120, { scoreDiff = -4 }),
			clear = obj("Score the go-ahead touchdown", "touchdowns", 1),
			bonus = obj("Get 4 first downs", "firstDowns", 4),
			mastery = obj("Score in 8 plays or fewer", "playsCalled", 8, true),
		},
		{
			title = "Backed Up",
			intro = "Our own 5-yard line, down by 3. Everyone's leaving the stadium. Rookie mistake.",
			scenario = drive(5, nil, 150, { scoreDiff = -3 }),
			clear = obj("Go 95 yards for the winning touchdown", "touchdowns", 1),
			bonus = obj("Rush for 30+ yards", "rushYards", 30),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "Fourth Quarter Fever",
			intro = "Seventy-five seconds, down by 6. My heart rate is perfectly normal. Totally fine.",
			scenario = drive(25, nil, 75, { scoreDiff = -6 }),
			clear = obj("Score the winning touchdown", "touchdowns", 1),
			bonus = obj("Complete a Deep pass", "deepCompletions", 1),
			mastery = obj("Score in 5 plays or fewer", "playsCalled", 5, true),
		},
		{
			title = "No Timeouts, No Problem",
			intro = "One minute, no timeouts, down by 5. The other captain is already celebrating. Silly.",
			scenario = drive(20, nil, 60, { scoreDiff = -5 }),
			clear = obj("Score the winning touchdown", "touchdowns", 1),
			bonus = obj("Complete 6 passes", "completions", 6),
			mastery = obj("Complete 2 passes of 20+ yards", "longCompletions", 2),
		},
		{
			title = "The Last Gasp",
			intro = "Twenty seconds. Fifty yards. Three plays. Down by 4. Air it out. This is our moment!",
			scenario = drive(50, 3, 20, { scoreDiff = -4, onlyPlayTypes = AIR_IT_OUT }),
			clear = obj("Score the winning touchdown with deep and medium passes", "touchdowns", 1),
			bonus = obj("Complete a Deep pass", "deepCompletions", 1),
			mastery = obj("Win it on a single play", "playsCalled", 1, true),
		},
		{
			title = "BOSS: The Impossible Half",
			intro = "You're down 14 at halftime against my team. Everyone says it's impossible. I say: GO!",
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
