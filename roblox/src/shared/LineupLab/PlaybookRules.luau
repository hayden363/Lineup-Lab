--!strict
-- What makes a playbook legal. The server checks every save with these
-- rules; the client uses the same rules to show the balance meter.
--
-- A playbook needs at least 1 Deep, 3 Medium, 3 Short and 3 Run plays
-- (10 plays), and holds at most 16. Plays must be owned, and each play can
-- only be in it once. The playbook is locked during a game: saves made
-- mid-game apply from the next game.

local Types = require(script.Parent.Types)
local Plays = require(script.Parent.Plays)

local PlaybookRules = {}

local MINIMUM: { [Types.PlayType]: number } = {
	Deep = 1,
	Medium = 3,
	Short = 3,
	Run = 3,
}

-- Keeps playbooks balanced so nobody fills 16 slots with deep shots.
local MAXIMUM: { [Types.PlayType]: number } = {
	Deep = 4,
	Medium = 6,
	Short = 6,
	Run = 6,
}

PlaybookRules.MIN_SIZE = 10
PlaybookRules.MAX_SIZE = 16

PlaybookRules.MINIMUM = MINIMUM
PlaybookRules.MAXIMUM = MAXIMUM

export type Check = {
	ok: boolean,
	counts: { [Types.PlayType]: number },
	problems: { string }, -- plain sentences for the player
}

function PlaybookRules.counts(playIds: { string }): { [Types.PlayType]: number }
	local counts: { [Types.PlayType]: number } = { Deep = 0, Medium = 0, Short = 0, Run = 0 }
	for _, id in playIds do
		local def = Plays.get(id)
		if def then
			counts[def.type] += 1
		end
	end
	return counts
end

-- `owned` is the player's collection. Pass nil on the client to skip the
-- ownership check (the client only ever shows owned plays anyway).
function PlaybookRules.check(playIds: { string }, owned: { [string]: Types.OwnedPlay }?): Check
	local problems: { string } = {}
	local seen: { [string]: boolean } = {}

	for _, id in playIds do
		local def = Plays.get(id)
		if not def then
			table.insert(problems, "A play in this playbook doesn't exist anymore.")
		elseif seen[id] then
			table.insert(problems, `{def.name} is in the playbook twice.`)
		elseif owned and not owned[id] then
			table.insert(problems, `You don't own {def.name} yet.`)
		end
		seen[id] = true
	end

	if #playIds > PlaybookRules.MAX_SIZE then
		table.insert(problems, `A playbook holds up to {PlaybookRules.MAX_SIZE} plays.`)
	end

	local counts = PlaybookRules.counts(playIds)
	for _, playType in Plays.TYPE_ORDER do
		local label = Plays.TYPE_LABEL[playType]
		local need = PlaybookRules.MINIMUM[playType]
		local cap = PlaybookRules.MAXIMUM[playType]
		if counts[playType] < need then
			local missing = need - counts[playType]
			table.insert(problems, `Add {missing} more {label} play{if missing == 1 then "" else "s"}.`)
		elseif counts[playType] > cap then
			table.insert(problems, `Use at most {cap} {label} plays.`)
		end
	end

	return { ok = #problems == 0, counts = counts, problems = problems }
end

return PlaybookRules
