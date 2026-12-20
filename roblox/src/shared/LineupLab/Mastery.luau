--!strict
-- Play Mastery: the card upgrade system.
--
-- A play card climbs 5 tiers by being USED well in real games, never by
-- spending coins. Each tier asks for one task done with that play called
-- (completions, yards, a 3rd-down conversion, a touchdown ...). Tiers unlock
-- in order, progress never goes down, and progress only counts from games
-- that are finished. One game can finish at most one tier per play.
--
-- Each tier adds a different KIND of boost (core stat, then a secondary
-- stat, then a situational boost, then stability), +2% each, capped at +8%
-- in total. Tier 5 adds a signature trait instead of more stats.
--
-- Duplicates of a play become Film Study tokens: the next game that play is
-- used in counts double. After tier 5, duplicates roll a cosmetic finish.
--
-- Research behind this: EA FC Evolutions, Madden Evos and Power Ups, Marvel
-- Snap upgrades and splits, Hearthstone golden cards, Clash Royale
-- Evolutions and Star Points, Call of Duty mastery camos, NBA 2K badges,
-- College Football abilities, and Game Developer on power caps (see
-- docs/DESIGN.md).

local Types = require(script.Parent.Types)

local Mastery = {}

Mastery.MAX_TIER = 5
Mastery.BOOST_PER_TIER = 0.02
Mastery.MAX_BOOST = 0.08

export type TierDef = {
	tier: number,
	name: string,
	-- how the card looks at this tier (PlayCard reads these)
	material: "Steel" | "Breakout" | "Chrome" | "Gold" | "Prism",
	frameColors: { Color3 }, -- gradient for the frame
}

-- A per-play stat the tasks count. Tracked per play, per game.
export type MasteryStat =
	"completions" -- pass plays completed with this play
	| "carries" -- run plays with this play
	| "yards" -- yards gained with this play
	| "bigPlays" -- single gains of 40+ yards with this play
	| "thirdDowns" -- 3rd-down conversions with this play
	| "firstDowns" -- first downs gained with this play
	| "touchdowns" -- touchdowns scored with this play
	| "twoMinute" -- completions inside the last two minutes of a half
	| "clutchTouchdowns" -- 4th-quarter touchdowns in a game you won

export type Task = {
	text: string, -- player-facing, e.g. "Complete it 3 times"
	stat: MasteryStat,
	target: number,
	-- for tasks needing two things (Short tier 4), a second stat
	alsoStat: MasteryStat?,
	alsoTarget: number?,
}

export type Boost = {
	stat: string, -- the gameplay stat the game should boost
	label: string, -- shown on the card, e.g. "+2% Throw Accuracy"
	situational: string?, -- "ThirdDown" or "RedZone" when it only applies there
}

export type Trait = {
	id: string,
	name: string,
	description: string,
}

local HEX = Color3.fromHex

local TIERS: { TierDef } = {
	{ tier = 1, name = "Scouted", material = "Steel", frameColors = { HEX("#C9D1DE"), HEX("#7B8698") } },
	{ tier = 2, name = "Drilled", material = "Breakout", frameColors = { HEX("#E2E8F0"), HEX("#94A3B8") } },
	{ tier = 3, name = "Chrome", material = "Chrome", frameColors = { HEX("#F8FAFC"), HEX("#64748B") } },
	{ tier = 4, name = "Gold", material = "Gold", frameColors = { HEX("#FFE27A"), HEX("#B7791F") } },
	{ tier = 5, name = "Lab Legend", material = "Prism", frameColors = { HEX("#7CF7D4"), HEX("#C084FC") } },
}
Mastery.TIERS = TIERS

local TASKS: { [Types.PlayType]: { Task } } = {
	Deep = {
		{ text = "Complete it 2 times", stat = "completions", target = 2 },
		{ text = "Gain 100 yards with it", stat = "yards", target = 100 },
		{ text = "Break a 40+ yard gain with it", stat = "bigPlays", target = 1 },
		{ text = "Score 2 touchdowns with it", stat = "touchdowns", target = 2 },
		{ text = "Score a 4th-quarter touchdown with it in a win", stat = "clutchTouchdowns", target = 1 },
	},
	Medium = {
		{ text = "Complete it 3 times", stat = "completions", target = 3 },
		{ text = "Gain 120 yards with it", stat = "yards", target = 120 },
		{ text = "Convert 3 third downs with it", stat = "thirdDowns", target = 3 },
		{ text = "Score 2 touchdowns with it", stat = "touchdowns", target = 2 },
		{ text = "Score a 4th-quarter touchdown with it in a win", stat = "clutchTouchdowns", target = 1 },
	},
	Short = {
		{ text = "Complete it 5 times", stat = "completions", target = 5 },
		{ text = "Gain 100 yards with it", stat = "yards", target = 100 },
		{ text = "Convert 3 third downs with it", stat = "thirdDowns", target = 3 },
		{
			text = "Score a touchdown with it, and complete it in a two-minute drill",
			stat = "touchdowns",
			target = 1,
			alsoStat = "twoMinute",
			alsoTarget = 1,
		},
		{ text = "Score a 4th-quarter touchdown with it in a win", stat = "clutchTouchdowns", target = 1 },
	},
	Run = {
		{ text = "Run it 8 times", stat = "carries", target = 8 },
		{ text = "Gain 150 yards with it", stat = "yards", target = 150 },
		{ text = "Get 4 first downs with it", stat = "firstDowns", target = 4 },
		{ text = "Score 2 touchdowns with it", stat = "touchdowns", target = 2 },
		{ text = "Score a 4th-quarter touchdown with it in a win", stat = "clutchTouchdowns", target = 1 },
	},
}
Mastery.TASKS = TASKS

-- Boost earned at tiers 1 to 4 (tier 5 gives the trait).
local BOOSTS: { [Types.PlayType]: { Boost } } = {
	Deep = {
		{ stat = "ThrowAccuracy", label = "+2% Deep Throw Accuracy" },
		{ stat = "Separation", label = "+2% Receiver Separation" },
		{ stat = "ThrowAccuracy", label = "+2% Accuracy on 3rd Down", situational = "ThirdDown" },
		{ stat = "PocketTime", label = "+2% Pocket Time" },
	},
	Medium = {
		{ stat = "CatchRadius", label = "+2% Catch Radius" },
		{ stat = "YardsAfterCatch", label = "+2% Yards After Catch" },
		{ stat = "CatchRadius", label = "+2% Catch Radius in the Red Zone", situational = "RedZone" },
		{ stat = "PocketTime", label = "+2% Pocket Time" },
	},
	Short = {
		{ stat = "ReleaseSpeed", label = "+2% Quick Release" },
		{ stat = "SureHands", label = "+2% Drop Resistance" },
		{ stat = "ReleaseSpeed", label = "+2% Release on 3rd Down", situational = "ThirdDown" },
		{ stat = "PocketTime", label = "+2% Pocket Time" },
	},
	Run = {
		{ stat = "Burst", label = "+2% Burst" },
		{ stat = "BreakTackle", label = "+2% Broken Tackles" },
		{ stat = "Burst", label = "+2% Burst in the Red Zone", situational = "RedZone" },
		{ stat = "LeadBlock", label = "+2% Lead Blocking" },
	},
}
Mastery.BOOSTS = BOOSTS

local TRAITS: { [Types.PlayType]: Trait } = {
	Deep = {
		id = "Moonball",
		name = "Moonball",
		description = "The receiver gets a burst of separation as the ball peaks.",
	},
	Medium = {
		id = "BackShoulder",
		name = "Back-Shoulder",
		description = "A catch that beats tight coverage.",
	},
	Short = {
		id = "HotRead",
		name = "Hot Read",
		description = "The quarterback reads the blitz and gets it out instantly.",
	},
	Run = {
		id = "SecondEffort",
		name = "Second Effort",
		description = "One guaranteed broken tackle per game.",
	},
}
Mastery.TRAITS = TRAITS

-- Cosmetic finishes rolled from duplicates after tier 5. No stats.
local FINISHES: { string } = { "Foil", "Prism", "Ink", "Gold Leaf", "Aurora" }
Mastery.FINISHES = FINISHES

-- Most progress one game can give a play on its current task, as a share of
-- the target. Stops farming one play against the CPU.
Mastery.MAX_PROGRESS_PER_GAME = 1

function Mastery.tierOf(owned: Types.OwnedPlay?): number
	return if owned and owned.tier then owned.tier else 0
end

function Mastery.tierDef(tier: number): TierDef?
	return TIERS[tier]
end

-- The task for the next tier, or nil at max tier.
function Mastery.nextTask(playType: Types.PlayType, owned: Types.OwnedPlay?): Task?
	local tier = Mastery.tierOf(owned)
	if tier >= Mastery.MAX_TIER then
		return nil
	end
	return TASKS[playType][tier + 1]
end

-- Every boost this play has earned, plus its trait at tier 5. The game reads
-- this when the play is called and multiplies the named stat by (1 + amount).
function Mastery.boostsFor(
	playType: Types.PlayType,
	owned: Types.OwnedPlay?
): ({ { stat: string, amount: number, situational: string? } }, Trait?)
	local tier = Mastery.tierOf(owned)
	local list = {}
	for i = 1, math.min(tier, 4) do
		local boost = BOOSTS[playType][i]
		table.insert(list, { stat = boost.stat, amount = Mastery.BOOST_PER_TIER, situational = boost.situational })
	end
	local trait = if tier >= 5 then TRAITS[playType] else nil
	return list, trait
end

-- Total boost shown on the card, e.g. 0.06 for tier 3. Never above MAX_BOOST.
function Mastery.totalBoost(owned: Types.OwnedPlay?): number
	return math.min(math.min(Mastery.tierOf(owned), 4) * Mastery.BOOST_PER_TIER, Mastery.MAX_BOOST)
end

return Mastery
