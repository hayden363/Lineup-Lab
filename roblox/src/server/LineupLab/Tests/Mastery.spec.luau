--!strict
-- Mastery: tasks and boosts for every type and tier, the +8% cap, and no
-- next task at max tier.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Plays = require(Shared:WaitForChild("Plays"))
local Mastery = require(Shared:WaitForChild("Mastery"))

local VALID_STATS: { [string]: boolean } = {
	completions = true,
	carries = true,
	yards = true,
	bigPlays = true,
	thirdDowns = true,
	firstDowns = true,
	touchdowns = true,
	twoMinute = true,
	clutchTouchdowns = true,
}

local function atTier(tier: number): Types.OwnedPlay
	return { count = 1, level = 1, xp = 0, tier = tier, progress = 0 }
end

return function(t: any)
	t.eq(Mastery.MAX_TIER, 5, "five tiers")
	t.ok(Mastery.MAX_BOOST <= 0.08 + 1e-9, "boost cap is at most 8%")
	t.eq(#Mastery.TIERS, Mastery.MAX_TIER, "one look per tier")
	for i, def in Mastery.TIERS do
		t.eq(def.tier, i, `tier {i} numbered in order`)
		t.eq(#def.frameColors, 2, `tier {i} has two frame colours`)
		t.eq(Mastery.tierDef(i), def, `tierDef({i})`)
	end
	t.ok(#Mastery.FINISHES >= 2, "at least two cosmetic finishes")

	for _, playType in Plays.TYPE_ORDER do
		local tasks = Mastery.TASKS[playType]
		t.ok(tasks ~= nil, `{playType} has tasks`)
		if tasks then
			t.eq(#tasks, Mastery.MAX_TIER, `{playType} has a task per tier`)
			for tier, task in tasks do
				t.ok(VALID_STATS[task.stat] == true, `{playType} tier {tier} task stat {task.stat} is real`)
				t.ok(
					task.target > 0 and task.target % 1 == 0,
					`{playType} tier {tier} target is a positive whole number`
				)
				t.ok(#task.text > 0, `{playType} tier {tier} task has text`)
				if task.alsoStat then
					t.ok(VALID_STATS[task.alsoStat] == true, `{playType} tier {tier} second stat is real`)
					t.ok((task.alsoTarget or 0) > 0, `{playType} tier {tier} second target is positive`)
				end
			end
		end
		local boosts = Mastery.BOOSTS[playType]
		t.eq(#boosts, Mastery.MAX_TIER - 1, `{playType} has a boost for tiers 1-4`)
		for tier, boost in boosts do
			t.ok(#boost.stat > 0 and #boost.label > 0, `{playType} tier {tier} boost has stat and label`)
			if boost.situational then
				t.ok(
					boost.situational == "ThirdDown" or boost.situational == "RedZone",
					`{playType} tier {tier} situation is ThirdDown or RedZone`
				)
			end
		end
		t.ok(Mastery.TRAITS[playType] ~= nil, `{playType} has a tier 5 trait`)

		-- Next task walks the list and stops at max tier.
		t.eq(Mastery.nextTask(playType, nil), tasks[1], `{playType} unowned starts at task 1`)
		for tier = 0, Mastery.MAX_TIER - 1 do
			t.eq(Mastery.nextTask(playType, atTier(tier)), tasks[tier + 1], `{playType} tier {tier} next task`)
		end
		t.eq(Mastery.nextTask(playType, atTier(Mastery.MAX_TIER)), nil, `{playType} has no task at max tier`)
		t.eq(Mastery.nextTask(playType, atTier(Mastery.MAX_TIER + 3)), nil, `{playType} has no task past max tier`)

		-- Boost cap, whatever the saved tier says.
		for tier = 0, 12 do
			local list, trait = Mastery.boostsFor(playType, atTier(tier))
			local sum = 0
			for _, boost in list do
				sum += boost.amount
			end
			t.ok(sum <= Mastery.MAX_BOOST + 1e-9, `{playType} tier {tier} boosts sum to at most 8%`)
			t.ok(Mastery.totalBoost(atTier(tier)) <= Mastery.MAX_BOOST + 1e-9, `tier {tier} total boost capped`)
			t.eq(trait ~= nil, tier >= Mastery.MAX_TIER, `{playType} tier {tier} trait only at max tier`)
		end
	end

	t.eq(Mastery.tierOf(nil), 0, "no copy is tier 0")
	t.eq(Mastery.totalBoost(nil), 0, "no copy has no boost")
	t.ok(math.abs(Mastery.totalBoost(atTier(3)) - 0.06) < 1e-9, "tier 3 is +6%")
	t.ok(math.abs(Mastery.totalBoost(atTier(5)) - 0.08) < 1e-9, "tier 5 is +8%")
end
