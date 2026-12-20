--!strict
-- Heroes: upgradable player cards that sit beside the play cards.
--
-- A player's first win opens a Rookie Heroes pack: a quarterback, a receiver
-- and a running back, one of them Rare or better. Heroes go into a lineup of
-- four slots (QB, WR, RB, TE) and boost the plays that use them.
--
-- A hero's rating IS its level. It starts by rarity (62 for Common up to 78
-- for Legendary) and climbs one point at a time to 99. Nothing is bought
-- with coins: each kind of upgrade moves at its own pace.
--
--   Reps        every finished game in the lineup          slow and steady
--   Big Plays   what the hero does on the field            the main source
--               (a QB's touchdowns, a back's yards ...)
--   Coach's     every new challenge star you earn          a small bonus
--   Trust
--   Film Room   pulling a hero you already have            rare, big jump
--
-- Each point costs more than the one before, so 62 to 80 takes a few weeks
-- of games and 90 to 99 takes a long season. A hero's boost grows with its
-- rating and tops out at +10% (+6% on its main stat, +4% on its second),
-- and any one stat stays under Heroes.STAT_CAP once Play Mastery is added,
-- so nobody runs away with a game.
--
-- Tiers mark the climb and change how the card looks:
--   Rookie (under 70), Pro (70+), Star (80+), Elite (90+), Prime (95+),
--   Icon (99).
--
-- Every hero is an original character. None is based on a real player.

local Types = require(script.Parent.Types)

local Heroes = {}

Heroes.MAX_RATING = 99
Heroes.MIN_RATING = 60
local ROLES: { Types.HeroRole } = { "QB", "WR", "RB", "TE" }
Heroes.ROLES = ROLES

local ROLE_LABEL: { [Types.HeroRole]: string } = {
	QB = "Quarterback",
	WR = "Wide Receiver",
	RB = "Running Back",
	TE = "Tight End",
}
Heroes.ROLE_LABEL = ROLE_LABEL

local START_RATING: { [Types.Rarity]: number } = {
	Common = 62,
	Uncommon = 66,
	Rare = 70,
	Epic = 74,
	Legendary = 78,
}
Heroes.START_RATING = START_RATING

-- XP sources (see the table at the top).
local XP = {
	REPS = 15, -- every finished game a hero is in the lineup for
	WIN = 10, -- extra for a win
	BIG_PLAY_CAP = 60, -- most Big Play XP one hero can earn in one game
	STAR = 20, -- per new challenge star, to every hero in the lineup
	DUPLICATE = 300, -- Film Room: a duplicate pull
}
Heroes.XP = XP

-- Big Play XP by role and moment.
local BIG_PLAYS = {
	QB = { completion = 2, longCompletion = 3, touchdown = 10 },
	WR = { catch = 3, longCatch = 4, touchdown = 10 },
	TE = { catch = 3, firstDown = 2, touchdown = 10 },
	RB = { per10Yards = 3, firstDown = 2, touchdown = 10 },
}
Heroes.BIG_PLAYS = BIG_PLAYS

-- What each role's Big Plays are, in words, for the hero screen.
local HOW_TO_UPGRADE: { [Types.HeroRole]: string } = {
	QB = "Completions, 20+ yard throws and touchdown passes",
	WR = "Catches, 20+ yard catches and receiving touchdowns",
	TE = "Catches, first downs and touchdowns",
	RB = "Rushing yards, first downs and rushing touchdowns",
}
Heroes.HOW_TO_UPGRADE = HOW_TO_UPGRADE

-- XP to go from `rating` to `rating + 1`; nil at the top.
function Heroes.xpToNext(rating: number): number?
	if rating >= Heroes.MAX_RATING then
		return nil
	end
	local r = math.max(Heroes.MIN_RATING, rating)
	return math.floor(40 * 1.075 ^ (r - 60) + 0.5)
end

-- Adds `amount` XP and returns the new rating and leftover XP.
function Heroes.addXp(rating: number, xp: number, amount: number): (number, number)
	local r = math.clamp(math.floor(rating), Heroes.MIN_RATING, Heroes.MAX_RATING)
	local total = math.max(0, xp) + math.max(0, amount)
	while true do
		local need = Heroes.xpToNext(r)
		if not need or total < need then
			break
		end
		total -= need
		r += 1
	end
	if r >= Heroes.MAX_RATING then
		total = 0
	end
	return r, total
end

-- Tiers ---------------------------------------------------------------------

export type HeroTier = {
	name: string,
	minRating: number,
	frameColors: { Color3 }, -- card frame gradient
	glow: number, -- 0 to 1, how much the card glows
}

local HEX = Color3.fromHex
local TIERS: { HeroTier } = {
	{ name = "Rookie", minRating = 0, frameColors = { HEX("#9AA6B8"), HEX("#4B5563") }, glow = 0 },
	{ name = "Pro", minRating = 70, frameColors = { HEX("#E2E8F0"), HEX("#94A3B8") }, glow = 0.2 },
	{ name = "Star", minRating = 80, frameColors = { HEX("#FFE27A"), HEX("#B7791F") }, glow = 0.45 },
	{ name = "Elite", minRating = 90, frameColors = { HEX("#7DD3FC"), HEX("#6366F1") }, glow = 0.65 },
	{ name = "Prime", minRating = 95, frameColors = { HEX("#F0ABFC"), HEX("#DB2777") }, glow = 0.85 },
	{ name = "Icon", minRating = 99, frameColors = { HEX("#7CF7D4"), HEX("#C084FC") }, glow = 1 },
}
Heroes.TIERS = TIERS

function Heroes.tierFor(rating: number): HeroTier
	local found = TIERS[1]
	for _, tier in TIERS do
		if rating >= tier.minRating then
			found = tier
		end
	end
	return found
end

-- Boosts --------------------------------------------------------------------

Heroes.MAIN_BOOST = 0.06
Heroes.SECOND_BOOST = 0.04
-- Most any one gameplay stat can be boosted by heroes and Play Mastery together.
Heroes.STAT_CAP = 0.12

type RoleBoost = { main: string, second: string, mainLabel: string, secondLabel: string, playTypes: { Types.PlayType } }
local ROLE_BOOST: { [Types.HeroRole]: RoleBoost } = {
	QB = {
		main = "ThrowAccuracy",
		second = "PocketTime",
		mainLabel = "Throw Accuracy",
		secondLabel = "Pocket Time",
		playTypes = { "Deep", "Medium", "Short" },
	},
	WR = {
		main = "Separation",
		second = "CatchRadius",
		mainLabel = "Separation",
		secondLabel = "Catch Radius",
		playTypes = { "Deep", "Medium" },
	},
	TE = {
		main = "SureHands",
		second = "YardsAfterCatch",
		mainLabel = "Drop Resistance",
		secondLabel = "Yards After Catch",
		playTypes = { "Medium", "Short" },
	},
	RB = {
		main = "Burst",
		second = "BreakTackle",
		mainLabel = "Burst",
		secondLabel = "Broken Tackles",
		playTypes = { "Run" },
	},
}
Heroes.ROLE_BOOST = ROLE_BOOST

-- 0 at the starting floor (60), 1 at 99.
local function climb(rating: number): number
	return math.clamp((rating - Heroes.MIN_RATING) / (Heroes.MAX_RATING - Heroes.MIN_RATING), 0, 1)
end

-- The hero's two boosts at `rating`, rounded to a tenth of a percent.
function Heroes.boostsAt(role: Types.HeroRole, rating: number): { { stat: string, amount: number, label: string } }
	local info = ROLE_BOOST[role]
	local t = climb(rating)
	local main = math.floor(Heroes.MAIN_BOOST * t * 1000 + 0.5) / 1000
	local second = math.floor(Heroes.SECOND_BOOST * t * 1000 + 0.5) / 1000
	return {
		{ stat = info.main, amount = main, label = string.format("+%.1f%% %s", main * 100, info.mainLabel) },
		{ stat = info.second, amount = second, label = string.format("+%.1f%% %s", second * 100, info.secondLabel) },
	}
end

-- Does a hero in `role` help on a play of `playType`?
function Heroes.helps(role: Types.HeroRole, playType: Types.PlayType): boolean
	return table.find(ROLE_BOOST[role].playTypes, playType) ~= nil
end

-- Roster --------------------------------------------------------------------

local function hero(
	id: string,
	name: string,
	nickname: string,
	role: Types.HeroRole,
	rarity: Types.Rarity,
	number: number,
	tagline: string,
	art: Types.HeroArt
): Types.HeroDef
	return {
		id = id,
		name = name,
		nickname = nickname,
		role = role,
		rarity = rarity,
		number = number,
		tagline = tagline,
		art = art,
	}
end

local SKIN = {
	HEX("#F1C9A5"),
	HEX("#D9A27A"),
	HEX("#B57A50"),
	HEX("#8A5A3B"),
	HEX("#5E3B25"),
}

local LIST: { Types.HeroDef } = {
	-- Quarterbacks -------------------------------------------------------------
	hero("gus_cannon", "Gus McGraw", "Cannon", "QB", "Common", 12, "Throws so hard the ball needs a nap after.", {
		primary = HEX("#1E3A8A"),
		secondary = HEX("#F8FAFC"),
		accent = HEX("#60A5FA"),
		skin = SKIN[1],
		helmet = "Classic",
		face = "Grin",
		motif = "Bolt",
		backdrop = "Stripes",
	}),
	hero(
		"duke_pockets",
		"Duke Pockets",
		"The Statue",
		"QB",
		"Uncommon",
		7,
		"Has never left the pocket. Has never needed to.",
		{
			primary = HEX("#14532D"),
			secondary = HEX("#FACC15"),
			accent = HEX("#4ADE80"),
			skin = SKIN[3],
			helmet = "Retro",
			face = "Mustache",
			motif = "Gear",
			backdrop = "Halftone",
		}
	),
	hero(
		"rocket_ramirez",
		"Rocky Ramirez",
		"Rocket",
		"QB",
		"Rare",
		3,
		"Reads defenses like a menu. Orders the deep shot every time.",
		{
			primary = HEX("#7F1D1D"),
			secondary = HEX("#FDE68A"),
			accent = HEX("#F97316"),
			skin = SKIN[2],
			helmet = "Stripe",
			face = "Focus",
			motif = "Rocket",
			backdrop = "Rays",
		}
	),
	hero(
		"professor_spiral",
		"Percival Quill",
		"Professor Spiral",
		"QB",
		"Epic",
		16,
		"Wrote a 400-page book on the perfect spiral. Read it twice.",
		{
			primary = HEX("#312E81"),
			secondary = HEX("#E0E7FF"),
			accent = HEX("#A78BFA"),
			skin = SKIN[4],
			helmet = "Visor",
			face = "Shades",
			motif = "Star",
			backdrop = "Grid",
		}
	),
	hero(
		"captain_comet",
		"Cass Comet",
		"Captain Comet",
		"QB",
		"Legendary",
		1,
		"Throws so far the ball comes down with a tan.",
		{
			primary = HEX("#0B1026"),
			secondary = HEX("#FFC83D"),
			accent = HEX("#3DE0FF"),
			skin = SKIN[5],
			helmet = "Wings",
			face = "Wink",
			motif = "Comet",
			backdrop = "Aurora",
		}
	),
	-- Wide receivers -----------------------------------------------------------
	hero("twitch_tanaka", "Toby Tanaka", "Twitch", "WR", "Common", 81, "Gets open by being too fidgety to cover.", {
		primary = HEX("#0F766E"),
		secondary = HEX("#F0FDFA"),
		accent = HEX("#2DD4BF"),
		skin = SKIN[1],
		helmet = "Classic",
		face = "Grin",
		motif = "Wave",
		backdrop = "Stripes",
	}),
	hero(
		"velcro_vance",
		"Vinnie Vance",
		"Velcro",
		"WR",
		"Uncommon",
		88,
		"Hasn't dropped a pass since the third grade.",
		{
			primary = HEX("#9A3412"),
			secondary = HEX("#FFEDD5"),
			accent = HEX("#FB923C"),
			skin = SKIN[3],
			helmet = "Stripe",
			face = "Focus",
			motif = "Star",
			backdrop = "Halftone",
		}
	),
	hero(
		"moonwalk_reyes",
		"Sky Reyes",
		"Moonwalk",
		"WR",
		"Rare",
		11,
		"Catches it, then moonwalks into the end zone. Every time.",
		{
			primary = HEX("#1E1B4B"),
			secondary = HEX("#C7D2FE"),
			accent = HEX("#818CF8"),
			skin = SKIN[4],
			helmet = "Visor",
			face = "Shades",
			motif = "Moon",
			backdrop = "Grid",
		}
	),
	hero(
		"jetpack_jones",
		"Jett Jones",
		"Jetpack",
		"WR",
		"Epic",
		10,
		"Insists the jetpack is just a backpack. Nobody believes him.",
		{
			primary = HEX("#831843"),
			secondary = HEX("#FCE7F3"),
			accent = HEX("#F472B6"),
			skin = SKIN[2],
			helmet = "Flame",
			face = "Grin",
			motif = "Rocket",
			backdrop = "Burst",
		}
	),
	hero(
		"neon_nova",
		"Nova Starling",
		"Neon Nova",
		"WR",
		"Legendary",
		0,
		"Glows in the dark. Defenses can see her fine. They just can't catch her.",
		{
			primary = HEX("#020617"),
			secondary = HEX("#FF46AA"),
			accent = HEX("#22D3EE"),
			skin = SKIN[5],
			helmet = "Wings",
			face = "Wink",
			motif = "Star",
			backdrop = "Aurora",
		}
	),
	-- Running backs ------------------------------------------------------------
	hero(
		"bulldozer_brooks",
		"Barney Brooks",
		"Bulldozer",
		"RB",
		"Common",
		34,
		"Goes around people only by accident.",
		{
			primary = HEX("#713F12"),
			secondary = HEX("#FEF3C7"),
			accent = HEX("#F59E0B"),
			skin = SKIN[4],
			helmet = "Retro",
			face = "Beard",
			motif = "Gear",
			backdrop = "Stripes",
		}
	),
	hero(
		"jukebox_jackson",
		"Jules Jackson",
		"Jukebox",
		"RB",
		"Uncommon",
		22,
		"Every cut comes with its own soundtrack.",
		{
			primary = HEX("#4C1D95"),
			secondary = HEX("#FDE047"),
			accent = HEX("#C084FC"),
			skin = SKIN[3],
			helmet = "Stripe",
			face = "Grin",
			motif = "Wave",
			backdrop = "Halftone",
		}
	),
	hero("waffle_wade", "Wade Waffleton", "Waffle Iron", "RB", "Rare", 28, "Leaves a grid pattern on every tackler.", {
		primary = HEX("#B45309"),
		secondary = HEX("#FFFBEB"),
		accent = HEX("#FCD34D"),
		skin = SKIN[2],
		helmet = "Classic",
		face = "Mustache",
		motif = "Waffle",
		backdrop = "Grid",
	}),
	hero(
		"thunder_tubbs",
		"Theo Tubbs",
		"Thunder",
		"RB",
		"Epic",
		44,
		"You hear him before you see him. Then all you see is sky.",
		{
			primary = HEX("#111827"),
			secondary = HEX("#FACC15"),
			accent = HEX("#FDE047"),
			skin = SKIN[5],
			helmet = "Visor",
			face = "Focus",
			motif = "Bolt",
			backdrop = "Burst",
		}
	),
	hero(
		"turbo_tortellini",
		"Tony Tortellini",
		"Turbo",
		"RB",
		"Legendary",
		99,
		"Fastest man alive after pasta night. Every night is pasta night.",
		{
			primary = HEX("#14532D"),
			secondary = HEX("#F8FAFC"),
			accent = HEX("#EF4444"),
			skin = SKIN[1],
			helmet = "Flame",
			face = "Wink",
			motif = "Flame",
			backdrop = "Aurora",
		}
	),
	-- Tight ends ---------------------------------------------------------------
	hero(
		"big_fridge",
		"Frank Ferguson",
		"Big Fridge",
		"TE",
		"Common",
		85,
		"Six foot seven. Keeps snacks in his shoulder pads.",
		{
			primary = HEX("#334155"),
			secondary = HEX("#E2E8F0"),
			accent = HEX("#94A3B8"),
			skin = SKIN[2],
			helmet = "Classic",
			face = "Beard",
			motif = "Gear",
			backdrop = "Stripes",
		}
	),
	hero(
		"sir_catchalot",
		"Lance Catchalot",
		"Sir Catchalot",
		"TE",
		"Uncommon",
		87,
		"Knighted for services to the seam route.",
		{
			primary = HEX("#1E40AF"),
			secondary = HEX("#FDE68A"),
			accent = HEX("#93C5FD"),
			skin = SKIN[1],
			helmet = "Retro",
			face = "Mustache",
			motif = "Crown",
			backdrop = "Halftone",
		}
	),
	hero(
		"moose_bramble",
		"Morris Bramblewood",
		"Moose",
		"TE",
		"Rare",
		89,
		"Blocks like a wall, catches like a net, dances like a moose.",
		{
			primary = HEX("#365314"),
			secondary = HEX("#ECFCCB"),
			accent = HEX("#A3E635"),
			skin = SKIN[4],
			helmet = "Stripe",
			face = "Beard",
			motif = "Crown",
			backdrop = "Rays",
		}
	),
	hero(
		"postman_pete",
		"Pete Parcel",
		"Postman",
		"TE",
		"Epic",
		80,
		"Always delivers. Signature required in the end zone.",
		{
			primary = HEX("#0C4A6E"),
			secondary = HEX("#FEF08A"),
			accent = HEX("#38BDF8"),
			skin = SKIN[3],
			helmet = "Visor",
			face = "Grin",
			motif = "Star",
			backdrop = "Burst",
		}
	),
}

Heroes.LIST = LIST

local byId: { [string]: Types.HeroDef } = {}
for _, def in LIST do
	assert(not byId[def.id], `duplicate hero id {def.id}`)
	byId[def.id] = def
end

function Heroes.get(id: string): Types.HeroDef?
	return byId[id]
end

function Heroes.isRole(value: any): boolean
	return typeof(value) == "string" and ROLE_LABEL[value :: Types.HeroRole] ~= nil
end

-- Every hero of `role` (and `rarity`, if given).
function Heroes.pool(role: Types.HeroRole?, rarity: Types.Rarity?): { Types.HeroDef }
	local list = {}
	for _, def in LIST do
		if (role == nil or def.role == role) and (rarity == nil or def.rarity == rarity) then
			table.insert(list, def)
		end
	end
	return list
end

-- Packs ---------------------------------------------------------------------

export type HeroPackDef = {
	id: string,
	name: string,
	description: string,
	roles: { Types.HeroRole }?, -- one hero per role, in this order
	count: number?, -- otherwise this many heroes of any role
	guaranteeRare: boolean?, -- at least one Rare or better
	minimumRarity: Types.Rarity?,
	noDuplicates: boolean?, -- only heroes the player doesn't have yet
	accent: Color3,
}

local PACKS: { HeroPackDef } = {
	{
		id = "hero_first",
		name = "Rookie Heroes",
		description = "Your first heroes for your first win: a quarterback, a receiver and a running back.",
		roles = { "QB", "WR", "RB" },
		guaranteeRare = true,
		noDuplicates = true,
		accent = HEX("#FFC83D"),
	},
	{
		id = "hero",
		name = "Hero Pack",
		description = "One hero, Uncommon or better. A hero you already have turns into Film Room XP.",
		count = 1,
		minimumRarity = "Uncommon",
		accent = HEX("#FF46AA"),
	},
}
Heroes.PACKS = PACKS

local packById: { [string]: HeroPackDef } = {}
for _, def in PACKS do
	packById[def.id] = def
end

function Heroes.getPack(id: string): HeroPackDef?
	return packById[id]
end

-- Hero pack odds, in percent. Heroes are rarer than plays.
local ODDS: { [Types.Rarity]: number } = {
	Common = 45,
	Uncommon = 32,
	Rare = 15,
	Epic = 6,
	Legendary = 2,
}
Heroes.ODDS = ODDS

return Heroes
