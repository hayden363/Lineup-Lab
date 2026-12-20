--!strict
-- Rarity.pick: bounds, minimum re-weighting and the pack odds.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Rarity = require(Shared:WaitForChild("Rarity"))

return function(t: any)
	-- Odds add up to 100 and follow the agreed split.
	local total = 0
	for _, tier in Rarity.ORDER do
		total += Rarity.ODDS[tier]
	end
	t.eq(total, 100, "odds add up to 100")
	t.eq(Rarity.ODDS.Common, 35, "Common is 35%")
	t.eq(Rarity.ODDS.Uncommon, 30, "Uncommon is 30%")
	t.eq(Rarity.ODDS.Rare, 20, "Rare is 20%")
	t.eq(Rarity.ODDS.Epic, 10, "Epic is 10%")
	t.eq(Rarity.ODDS.Legendary, 5, "Legendary is 5%")

	-- Bounds.
	t.eq(Rarity.pick(0), "Common", "roll 0 is Common")
	t.eq(Rarity.pick(34.999), "Common", "just under 35 is Common")
	t.eq(Rarity.pick(35), "Uncommon", "35 is Uncommon")
	t.eq(Rarity.pick(64.999), "Uncommon", "just under 65 is Uncommon")
	t.eq(Rarity.pick(65), "Rare", "65 is Rare")
	t.eq(Rarity.pick(85), "Epic", "85 is Epic")
	t.eq(Rarity.pick(95), "Legendary", "95 is Legendary")
	t.eq(Rarity.pick(100), "Legendary", "roll 100 is Legendary")
	t.eq(Rarity.pick(-5), "Common", "a negative roll is clamped to Common")
	t.eq(Rarity.pick(500), "Legendary", "a huge roll is clamped to Legendary")
	t.eq(Rarity.pick(0 / 0), "Common", "NaN is treated as 0, not Legendary")

	-- Minimum re-weighting: nothing below the floor, ratios kept above it.
	for i = 0, 100, 0.5 do
		if Rarity.rank(Rarity.pick(i, "Uncommon")) < Rarity.rank("Uncommon") then
			t.ok(false, `pick({i}, Uncommon) gave a Common`)
			break
		end
	end
	t.eq(Rarity.pick(0, "Uncommon"), "Uncommon", "lowest roll with Uncommon floor")
	t.eq(Rarity.pick(0, "Rare"), "Rare", "lowest roll with Rare floor")
	t.eq(Rarity.pick(0, "Legendary"), "Legendary", "Legendary floor always gives Legendary")
	t.eq(Rarity.pick(99.9, "Legendary"), "Legendary", "Legendary floor, high roll")
	-- Uncommon floor: total 65; Uncommon is 30/65 = 46.15% of rolls.
	t.eq(Rarity.pick(46, "Uncommon"), "Uncommon", "46 with Uncommon floor is Uncommon")
	t.eq(Rarity.pick(47, "Uncommon"), "Rare", "47 with Uncommon floor is Rare")

	-- Distribution over 20,000 rolls, within 1.5 points of each target.
	local rng = Random.new(12345)
	local counts: { [string]: number } = {}
	local rolls = 20000
	for _ = 1, rolls do
		local tier = Rarity.pick(rng:NextNumber(0, 100))
		counts[tier] = (counts[tier] or 0) + 1
	end
	for _, tier in Rarity.ORDER do
		local share = (counts[tier] or 0) / rolls * 100
		local want = Rarity.ODDS[tier]
		t.ok(math.abs(share - want) <= 1.5, `{tier} rolled {string.format("%.2f", share)}%, want {want}%`)
	end

	-- rank / atLeast.
	t.eq(Rarity.rank("Common"), 1, "Common ranks 1")
	t.eq(Rarity.rank("Legendary"), 5, "Legendary ranks 5")
	t.ok(Rarity.atLeast("Epic", "Rare"), "Epic is at least Rare")
	t.ok(not Rarity.atLeast("Uncommon", "Rare"), "Uncommon is not at least Rare")
end
