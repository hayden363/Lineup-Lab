--!strict
-- PlaybookRules.check: the Rookie pack is legal, and each failure explains itself.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Plays = require(Shared:WaitForChild("Plays"))
local Packs = require(Shared:WaitForChild("Packs"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))

local function ownAll(ids: { string }): { [string]: Types.OwnedPlay }
	local owned: { [string]: Types.OwnedPlay } = {}
	for _, id in ids do
		owned[id] = { count = 1, level = 1, xp = 0, tier = 0, progress = 0 }
	end
	return owned
end

local function hasProblem(problems: { string }, needle: string): boolean
	for _, p in problems do
		if string.find(p, needle, 1, true) then
			return true
		end
	end
	return false
end

-- All non-signature plays of a type, in catalogue order.
local function ofType(playType: Types.PlayType): { string }
	local ids = {}
	for _, def in Plays.LIST do
		if def.type == playType and not def.signature then
			table.insert(ids, def.id)
		end
	end
	return ids
end

return function(t: any)
	local rookie = Packs.get("rookie")
	t.ok(rookie ~= nil and rookie.fixed ~= nil, "rookie pack exists with fixed plays")
	if not rookie or not rookie.fixed then
		return
	end
	local book = table.clone(rookie.fixed)
	local everything: { string } = {}
	for _, def in Plays.LIST do
		table.insert(everything, def.id)
	end
	local owned = ownAll(everything)

	local check = PlaybookRules.check(book, ownAll(book))
	t.ok(check.ok, `rookie playbook is legal ({table.concat(check.problems, " / ")})`)
	t.eq(#check.problems, 0, "rookie playbook has no problems")
	t.ok(PlaybookRules.check(book, nil).ok, "client-side check (no ownership) also passes")

	-- Unknown play.
	local withGhost = table.clone(book)
	table.insert(withGhost, "not_a_real_play")
	local ghost = PlaybookRules.check(withGhost, owned)
	t.ok(not ghost.ok, "unknown play fails")
	t.ok(hasProblem(ghost.problems, "doesn't exist anymore"), "unknown play message")

	-- Duplicate.
	local twice = table.clone(book)
	table.insert(twice, book[1])
	local dup = PlaybookRules.check(twice, owned)
	t.ok(not dup.ok, "duplicate fails")
	t.ok(hasProblem(dup.problems, "is in the playbook twice"), "duplicate message")

	-- Not owned.
	local notOwned = PlaybookRules.check(book, ownAll({ book[1] }))
	t.ok(not notOwned.ok, "unowned plays fail")
	t.ok(hasProblem(notOwned.problems, "You don't own"), "unowned message")

	-- Missing minimums, one type at a time.
	for _, playType in Plays.TYPE_ORDER do
		local short: { string } = {}
		for _, id in book do
			local def = Plays.get(id)
			if def and def.type ~= playType then
				table.insert(short, id)
			end
		end
		local result = PlaybookRules.check(short, owned)
		local need = PlaybookRules.MINIMUM[playType]
		local label = Plays.TYPE_LABEL[playType]
		local plural = if need == 1 then "" else "s"
		t.ok(not result.ok, `missing {playType} fails`)
		t.ok(hasProblem(result.problems, `Add {need} more {label} play{plural}.`), `missing {playType} message`)
		t.eq(result.counts[playType], 0, `count of {playType} is 0`)
	end

	-- Over a type's cap (only possible when the catalogue has enough plays).
	for _, playType in Plays.TYPE_ORDER do
		local pool = ofType(playType)
		local cap = PlaybookRules.MAXIMUM[playType]
		if #pool > cap then
			local over: { string } = {}
			for i = 1, cap + 1 do
				table.insert(over, pool[i])
			end
			local result = PlaybookRules.check(over, owned)
			t.ok(
				hasProblem(result.problems, `Use at most {cap} {Plays.TYPE_LABEL[playType]} plays.`),
				`{playType} cap message`
			)
		end
	end

	-- Too big overall.
	local big: { string } = {}
	for _, id in everything do
		table.insert(big, id)
		if #big > PlaybookRules.MAX_SIZE then
			break
		end
	end
	local tooBig = PlaybookRules.check(big, owned)
	t.ok(not tooBig.ok, "more than MAX_SIZE fails")
	t.ok(hasProblem(tooBig.problems, `A playbook holds up to {PlaybookRules.MAX_SIZE} plays.`), "size message")

	-- Empty playbook lists every missing type.
	local empty = PlaybookRules.check({}, owned)
	t.ok(not empty.ok, "empty playbook fails")
	t.eq(#empty.problems, #Plays.TYPE_ORDER, "empty playbook: one problem per type")
end
