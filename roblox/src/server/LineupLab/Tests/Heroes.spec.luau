--!strict
-- Heroes: roster data, the rating climb to 99, tiers, boosts, packs, odds and
-- repairing saved heroes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Heroes = require(Shared:WaitForChild("Heroes"))
local Rarity = require(Shared:WaitForChild("Rarity"))
local Sanitize = require(script.Parent.Parent:WaitForChild("Sanitize"))

return function(t: any)
	-- Roster: unique ids, every role covered at every rarity a pack can roll.
	local seen: { [string]: boolean } = {}
	for _, def in Heroes.LIST do
		t.ok(not seen[def.id], `hero id {def.id} is unique`)
		seen[def.id] = true
		t.ok(Heroes.get(def.id) == def, `Heroes.get finds {def.id}`)
		t.ok(Heroes.isRole(def.role), `{def.id} has a real role`)
		t.ok(table.find(Rarity.ORDER, def.rarity) ~= nil, `{def.id} has a real rarity`)
		t.ok(#def.name > 0 and #def.nickname > 0 and #def.tagline > 0, `{def.id} has its text`)
		t.ok(def.number >= 0 and def.number <= 99, `{def.id} has a jersey number`)
	end
	for _, role in Heroes.ROLES do
		t.ok(#Heroes.pool(role, "Common") > 0, `there is a Common {role}`)
		t.ok(#Heroes.pool(role, nil) >= 4, `at least 4 heroes play {role}`)
	end

	-- The climb: every point costs at least as much as the one before, and
	-- 62 to 99 takes thousands of XP (a long season, not a weekend).
	local last = 0
	local total = 0
	for rating = Heroes.MIN_RATING, Heroes.MAX_RATING - 1 do
		local need = Heroes.xpToNext(rating)
		t.ok(need ~= nil and need >= last, `XP to leave {rating} never drops`)
		last = need or last
		if rating >= Heroes.START_RATING.Common then
			total += need or 0
		end
	end
	t.eq(Heroes.xpToNext(Heroes.MAX_RATING), nil, "nothing past 99")
	t.ok(total > 5000, `62 to 99 takes over 5000 XP (got {total})`)
	local perGameMax = Heroes.XP.REPS + Heroes.XP.WIN + Heroes.XP.BIG_PLAY_CAP
	t.ok(total / perGameMax > 80, "a Common hero needs more than 80 great games to reach 99")

	-- addXp rolls over several points and stops at 99.
	local r, xp = Heroes.addXp(62, 0, Heroes.xpToNext(62) :: number)
	t.eq(r, 63, "exactly one point's XP gives one point")
	t.eq(xp, 0, "with nothing left over")
	r, xp = Heroes.addXp(98, 0, 1e9)
	t.eq(r, 99, "huge XP stops at 99")
	t.eq(xp, 0, "and keeps no XP at 99")
	r = Heroes.addXp(70, 0, -50)
	t.eq(r, 70, "negative XP does nothing")

	-- Tiers.
	t.eq(Heroes.tierFor(62).name, "Rookie", "62 is Rookie")
	t.eq(Heroes.tierFor(70).name, "Pro", "70 is Pro")
	t.eq(Heroes.tierFor(85).name, "Star", "85 is Star")
	t.eq(Heroes.tierFor(94).name, "Elite", "94 is Elite")
	t.eq(Heroes.tierFor(97).name, "Prime", "97 is Prime")
	t.eq(Heroes.tierFor(99).name, "Icon", "99 is Icon")

	-- Boosts top out at +6% / +4% and stay under the stat cap.
	for _, role in Heroes.ROLES do
		local top = Heroes.boostsAt(role, 99)
		t.eq(top[1].amount, Heroes.MAIN_BOOST, `{role} main boost at 99`)
		t.eq(top[2].amount, Heroes.SECOND_BOOST, `{role} second boost at 99`)
		local low = Heroes.boostsAt(role, 60)
		t.eq(low[1].amount, 0, `{role} has no boost at the floor`)
	end
	t.ok(Heroes.MAIN_BOOST + Heroes.SECOND_BOOST <= Heroes.STAT_CAP, "a hero's boosts fit under the stat cap")
	t.ok(Heroes.helps("QB", "Deep") and not Heroes.helps("QB", "Run"), "a QB helps passes, not runs")
	t.ok(Heroes.helps("RB", "Run") and not Heroes.helps("RB", "Deep"), "a back helps runs")

	-- Packs and odds.
	local first = Heroes.getPack("hero_first")
	t.ok(first ~= nil and first.roles ~= nil and #(first.roles :: { any }) == 3, "Rookie Heroes gives three roles")
	t.ok(Heroes.getPack("hero") ~= nil, "the Hero Pack exists")
	local oddsTotal = 0
	for _, tier in Rarity.ORDER do
		oddsTotal += Heroes.ODDS[tier]
	end
	t.eq(oddsTotal, 100, "hero odds add up to 100")
	t.eq(Rarity.pick(99.9, nil, Heroes.ODDS), "Legendary", "hero odds can roll Legendary")
	t.eq(Rarity.pick(0, "Rare", Heroes.ODDS), "Rare", "minimum Rare is respected with hero odds")

	-- Saved heroes are repaired.
	local fixed = Sanitize.ownedHero({ rating = 140, xp = -5, copies = 0 }, "gus_cannon")
	t.eq(fixed.rating, 99, "rating capped at 99")
	t.eq(fixed.xp, 0, "no XP kept at 99")
	t.eq(fixed.copies, 1, "copies at least 1")
	local low = Sanitize.ownedHero({ rating = 10 }, "captain_comet")
	t.eq(low.rating, Heroes.START_RATING.Legendary, "a Legendary never drops below its start")
	local data = Sanitize.playerData({
		heroes = { gus_cannon = { rating = 64 } },
		heroLineup = { QB = "gus_cannon", WR = "gus_cannon", RB = "nobody" },
		heroPacks = { hero_first = 1, fake = 3 },
	})
	t.eq(data.heroLineup.QB, "gus_cannon", "an owned QB stays in the QB slot")
	t.eq(data.heroLineup.WR, nil, "a QB can't sit in the WR slot")
	t.eq(data.heroLineup.RB, nil, "an unowned hero leaves the lineup")
	t.eq(data.heroPacks.fake, 3, "unknown hero packs are kept, never deleted")
	t.eq(data.firstWinHeroPack, false, "first-win flag defaults to false")
end
