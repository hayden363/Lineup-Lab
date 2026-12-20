--!strict
-- Rarity tiers, their pack odds and their look.
--
-- Odds set by Hayden for the Daily Drive pack:
--   Common 35%, Uncommon 30%, Rare 20%, Epic 10%, Legendary 5%

local Types = require(script.Parent.Types)

local Rarity = {}

local ORDER: { Types.Rarity } = { "Common", "Uncommon", "Rare", "Epic", "Legendary" }

-- Percent chances for one card from a standard roll. Must add up to 100.
local ODDS: { [Types.Rarity]: number } = {
	Common = 35,
	Uncommon = 30,
	Rare = 20,
	Epic = 10,
	Legendary = 5,
}

-- Colours follow the convention players already know from other games:
-- grey, green, blue, purple, gold. The tier name is always shown with the
-- colour so colour-blind players can tell them apart.
local COLOR: { [Types.Rarity]: Color3 } = {
	Common = Color3.fromHex("#A0A7B4"),
	Uncommon = Color3.fromHex("#2ECC71"),
	Rare = Color3.fromHex("#3B8BFF"),
	Epic = Color3.fromHex("#A855F7"),
	Legendary = Color3.fromHex("#FFB020"),
}

-- Second colour for gradients (Legendary runs gold to pale gold).
local COLOR_2: { [Types.Rarity]: Color3 } = {
	Common = Color3.fromHex("#6B7280"),
	Uncommon = Color3.fromHex("#15803D"),
	Rare = Color3.fromHex("#1D4ED8"),
	Epic = Color3.fromHex("#6D28D9"),
	Legendary = Color3.fromHex("#FFE27A"),
}

-- XP a duplicate gives to the copy you own.
local DUPLICATE_XP: { [Types.Rarity]: number } = {
	Common = 10,
	Uncommon = 20,
	Rare = 40,
	Epic = 80,
	Legendary = 160,
}

-- Whether the pack reveal gets the big moment (beams, shine, flash).
local BIG_REVEAL: { [Types.Rarity]: boolean } = {
	Common = false,
	Uncommon = false,
	Rare = false,
	Epic = true,
	Legendary = true,
}

Rarity.ORDER = ORDER
Rarity.ODDS = ODDS
Rarity.COLOR = COLOR
Rarity.COLOR_2 = COLOR_2
Rarity.DUPLICATE_XP = DUPLICATE_XP
Rarity.BIG_REVEAL = BIG_REVEAL

function Rarity.rank(rarity: Types.Rarity): number
	return table.find(Rarity.ORDER, rarity) or 1
end

function Rarity.atLeast(rarity: Types.Rarity, minimum: Types.Rarity): boolean
	return Rarity.rank(rarity) >= Rarity.rank(minimum)
end

-- Picks a rarity using the odds. `roll` is a number from 0 up to 100 (the
-- server passes Random:NextNumber(0, 100)). `minimum` re-weights the roll so
-- nothing below that tier can come out, keeping the higher tiers' ratios.
-- `odds` defaults to Rarity.ODDS (play packs); hero packs pass their own.
function Rarity.pick(roll: number, minimum: Types.Rarity?, odds: { [Types.Rarity]: number }?): Types.Rarity
	local weights = odds or Rarity.ODDS
	-- NaN or out-of-range rolls would otherwise fall through to Legendary.
	if roll ~= roll then
		roll = 0
	end
	roll = math.clamp(roll, 0, 100)
	local floor = if minimum then Rarity.rank(minimum) else 1
	local total = 0
	for i = floor, #Rarity.ORDER do
		total += weights[Rarity.ORDER[i]]
	end
	local scaled = roll / 100 * total
	local acc = 0
	for i = floor, #Rarity.ORDER do
		local tier = Rarity.ORDER[i]
		acc += weights[tier]
		if scaled < acc then
			return tier
		end
	end
	return Rarity.ORDER[#Rarity.ORDER]
end

return Rarity
