--!strict
-- Pack definitions. Packs are the only way plays come into a collection,
-- apart from a chapter's signature play.
--
-- The old starter "Quick Slants" pack is gone. New players get the Rookie
-- Playbook pack instead: exactly the plays a legal playbook needs
-- (1 Deep, 3 Medium, 3 Short, 3 Run), so they can play straight away.

local Types = require(script.Parent.Types)

export type PackDef = {
	id: string,
	name: string,
	description: string,
	-- Fixed cards (the Rookie pack). When set, `cards` and odds are unused.
	fixed: { string }?,
	-- Otherwise: how many cards, each rolled at Rarity.ODDS.
	cards: number?,
	minimumRarity: Types.Rarity?, -- re-weights the odds (see Rarity.pick)
	coinPrice: number?, -- can be bought with coins earned in Challenges
	showOdds: boolean,
	accent: Color3,
}

local Packs = {}

local LIST: { PackDef } = {
	{
		id = "rookie",
		name = "Rookie Playbook",
		description = "Your first 10 plays: 1 Deep, 3 Medium, 3 Short and 3 Run.",
		fixed = {
			"four_verts",
			"dig",
			"comeback",
			"curl_flat",
			"quick_slants",
			"hitch",
			"bubble_screen",
			"hb_dive",
			"inside_zone",
			"power_o",
		},
		showOdds = false,
		accent = Color3.fromHex("#1ED760"),
	},
	{
		id = "daily_drive",
		name = "Daily Drive Pack",
		description = "One play for finishing today's Daily Drive.",
		cards = 1,
		showOdds = true,
		accent = Color3.fromHex("#FFC83D"),
	},
	{
		id = "standard",
		name = "Lab Pack",
		description = "Three plays. Buy it with coins from Challenges.",
		cards = 3,
		coinPrice = 750,
		showOdds = true,
		accent = Color3.fromHex("#3B8BFF"),
	},
	{
		id = "chapter",
		name = "Chapter Pack",
		description = "Two plays, each Uncommon or better.",
		cards = 2,
		minimumRarity = "Uncommon",
		showOdds = true,
		accent = Color3.fromHex("#A855F7"),
	},
}

Packs.LIST = LIST

local byId: { [string]: PackDef } = {}
for _, def in Packs.LIST do
	byId[def.id] = def
end

function Packs.get(id: string): PackDef?
	return byId[id]
end

return Packs
