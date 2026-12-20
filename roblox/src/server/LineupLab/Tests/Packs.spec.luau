--!strict
-- Packs: every pack is well formed, and the Rookie pack is a legal playbook.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Plays = require(Shared:WaitForChild("Plays"))
local Packs = require(Shared:WaitForChild("Packs"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))

return function(t: any)
	local ids: { [string]: boolean } = {}
	for _, pack in Packs.LIST do
		t.ok(not ids[pack.id], `pack id {pack.id} is unique`)
		ids[pack.id] = true
		t.ok(Packs.get(pack.id) == pack, `Packs.get finds {pack.id}`)
		if pack.fixed then
			t.ok(#pack.fixed > 0, `{pack.id} has fixed plays`)
		else
			t.ok((pack.cards or 0) >= 1, `{pack.id} gives at least one card`)
		end
		if pack.minimumRarity then
			t.ok(table.find(Rarity.ORDER, pack.minimumRarity) ~= nil, `{pack.id} minimum rarity is real`)
		end
		if pack.coinPrice then
			t.ok(pack.coinPrice > 0 and pack.coinPrice % 1 == 0, `{pack.id} price is a positive whole number`)
		end
	end
	for _, needed in { "rookie", "daily_drive", "standard", "chapter" } do
		t.ok(Packs.get(needed) ~= nil, `pack {needed} exists`)
	end
	t.eq(Packs.get("quick_slants"), nil, "the old Quick Slants starter pack is gone")

	local rookie = Packs.get("rookie")
	if not rookie or not rookie.fixed then
		t.ok(false, "rookie pack has fixed plays")
		return
	end
	t.eq(rookie.coinPrice, nil, "rookie pack can't be bought")

	local counts = { Deep = 0, Medium = 0, Short = 0, Run = 0 }
	local seen: { [string]: boolean } = {}
	for _, id in rookie.fixed do
		local def = Plays.get(id)
		t.ok(def ~= nil, `rookie play {id} exists`)
		t.ok(not seen[id], `rookie play {id} appears once`)
		seen[id] = true
		if def then
			t.ok(not def.signature, `rookie play {id} isn't a signature play`)
			counts[def.type] += 1
		end
	end
	for playType, need in PlaybookRules.MINIMUM do
		t.eq(counts[playType], need, `rookie pack has exactly {need} {playType}`)
	end
	t.ok(#rookie.fixed >= PlaybookRules.MIN_SIZE, "rookie pack fills a minimum playbook")
	t.ok(#rookie.fixed <= PlaybookRules.MAX_SIZE, "rookie pack fits in a playbook")

	-- Every rarity has plays packs can give, so no roll comes up empty.
	for _, tier in Rarity.ORDER do
		t.ok(#Plays.packPool(tier) > 0, `{tier} has pack plays`)
	end
end
