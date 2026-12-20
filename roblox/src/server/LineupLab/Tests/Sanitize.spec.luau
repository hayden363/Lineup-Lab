--!strict
-- Sanitize.playerData: old and damaged saves load as valid data without
-- losing anything real.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Mastery = require(Shared:WaitForChild("Mastery"))
local Chapters = require(Shared:WaitForChild("Chapters"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))

local Sanitize = require(script.Parent.Parent:WaitForChild("Sanitize"))

return function(t: any)
	-- Nothing stored, or junk: fresh defaults.
	local junks = table.pack(nil, "corrupt", 42, true)
	for i = 1, junks.n do
		local junk: any = junks[i]
		local data = Sanitize.playerData(junk)
		t.eq(data.coins, 0, `{tostring(junk)} gives 0 coins`)
		t.eq(data.starterGranted, false, `{tostring(junk)} gives a fresh profile`)
		t.eq(#data.playbook, 0, `{tostring(junk)} gives an empty playbook`)
	end
	local fresh = Sanitize.defaultData()
	t.ok(fresh ~= Sanitize.defaultData(), "each default is a new table")
	t.eq(Sanitize.playerData({}).gauntlet.active, false, "missing gauntlet is filled in")

	-- A damaged save.
	local sigId = Chapters.LIST[1].signaturePlayId
	local stored: any = {
		coins = 12.7,
		dailyDriveDay = -4,
		starterGranted = true,
		plays = {
			four_verts = {}, -- missing every field
			dig = { count = 0 / 0, level = 99, xp = -5, tier = 99, progress = 7, finish = "Bogus" },
			hitch = { count = 3, level = 2, xp = 10, tier = -2, progress = "x", filmStudy = 0 },
			hb_dive = { count = 2, level = 1, xp = 0, tier = 2, progress = 1.9, filmStudy = 3, finish = "Foil" },
			[sigId] = { count = 1, level = 1, xp = 0 },
			old_removed_play = { count = 4, level = 3, xp = 0, tier = 3 },
			[5] = { count = 1 },
			comeback = "not a table",
		},
		retiredPlays = {
			inside_zone = { count = 2, level = 1, xp = 0, tier = 1 },
		},
		packs = { daily_drive = 2.9, standard = -1, chapter = 0 / 0, rookie = math.huge },
		playbook = { "dig", "dig", "old_removed_play", "power_o", 7, "hitch", "four_verts" },
		challenges = {
			grandma_1 = {}, -- missing stars and attempts
			grandma_2 = { stars = { bonus = true }, attempts = "3" },
			grandma_3 = { stars = { clear = true, bonus = true, mastery = "yes" }, attempts = 2.5 },
			grandma_4 = "broken",
		},
		chapters = {
			grandma = { bossCleared = "true", starRewardsClaimed = { ["6"] = true, ["12"] = 1 } },
		},
		gauntlet = { active = true, wins = 7, losses = "x", bestWins = -1, completed = false },
		pendingChoices = {
			{ id = "a", source = "gauntlet", options = { "dig", "not_a_play", "dig" } },
			{ id = "b", options = { "nope" } },
			"junk",
			{ options = { "dig" } },
		},
	}
	local data = Sanitize.playerData(stored)

	t.eq(data.coins, 12, "coins floored")
	t.eq(data.dailyDriveDay, 0, "negative day reset")
	t.eq(data.starterGranted, true, "starter flag kept")
	t.eq(data.version, Sanitize.DATA_VERSION, "version set")

	local fv = data.plays.four_verts
	t.ok(fv ~= nil, "empty owned play kept")
	if fv then
		t.eq(fv.count, 1, "missing count -> 1")
		t.eq(fv.level, 1, "missing level -> 1")
		t.eq(fv.xp, 0, "missing xp -> 0")
		t.eq(fv.tier, 0, "missing tier -> 0")
		t.eq(fv.progress, 0, "missing progress -> 0")
	end
	local dig = data.plays.dig
	if dig then
		t.eq(dig.count, 1, "NaN count -> 1")
		t.eq(dig.tier, Mastery.MAX_TIER, "tier clamped to max")
		t.eq(dig.progress, 0, "no progress at max tier")
		t.eq(dig.xp, 0, "negative xp -> 0")
		t.eq(dig.finish, nil, "unknown finish dropped")
	else
		t.ok(false, "dig kept")
	end
	local hitch = data.plays.hitch
	if hitch then
		t.eq(hitch.count, 3, "good count kept")
		t.eq(hitch.tier, 0, "negative tier -> 0")
		t.eq(hitch.progress, 0, "non-number progress -> 0")
		t.eq(hitch.filmStudy, nil, "zero film study removed")
	end
	local dive = data.plays.hb_dive
	if dive then
		t.eq(dive.tier, 2, "good tier kept")
		t.eq(dive.progress, 1, "progress floored")
		t.eq(dive.filmStudy, 3, "film study kept")
		t.eq(dive.finish, "Foil", "known finish kept")
	end
	t.ok(data.plays[sigId] ~= nil, "signature play kept")
	t.eq(data.plays.old_removed_play, nil, "unknown play left the collection")
	local retired = data.retiredPlays
	t.ok(retired ~= nil and retired.old_removed_play ~= nil, "unknown play kept in retiredPlays")
	if retired and retired.old_removed_play then
		t.eq(retired.old_removed_play.count, 4, "retired play keeps its count")
	end
	t.ok(data.plays.inside_zone ~= nil, "a retired play that exists again comes back")
	t.ok(retired == nil or retired.inside_zone == nil, "and leaves retiredPlays")
	t.eq((data.plays :: any)[5], nil, "non-string play key dropped")
	t.eq(data.plays.comeback, nil, "non-table owned play dropped")

	t.eq(data.packs.daily_drive, 2, "pack count floored")
	t.eq(data.packs.standard, nil, "negative pack count dropped")
	t.eq(data.packs.chapter, nil, "NaN pack count dropped")
	t.eq(data.packs.rookie, nil, "infinite pack count dropped")

	t.eq(#data.playbook, 3, "playbook keeps known, owned, unique ids")
	t.eq(data.playbook[1], "dig", "playbook order kept")
	t.eq(data.playbook[2], "hitch", "playbook skips junk")
	t.eq(data.playbook[3], "four_verts", "playbook keeps the rest")
	t.ok(#data.playbook <= PlaybookRules.MAX_SIZE, "playbook within max size")

	local c1 = data.challenges.grandma_1
	t.ok(c1 ~= nil and c1.stars.clear == false and c1.attempts == 0, "missing stars and attempts filled in")
	local c2 = data.challenges.grandma_2
	t.ok(c2 ~= nil and c2.stars.bonus == false and c2.attempts == 0, "bonus without clear removed, bad attempts reset")
	local c3 = data.challenges.grandma_3
	t.ok(c3 ~= nil and c3.stars.clear and c3.stars.bonus and not c3.stars.mastery, "only true flags count")
	t.eq(c3 and c3.attempts, 2, "attempts floored")
	t.eq(data.challenges.grandma_4, nil, "broken challenge entry dropped")

	local ch = data.chapters.grandma
	t.ok(ch ~= nil and ch.bossCleared == false and ch.mastered == false, "chapter flags are real booleans")
	t.ok(
		ch ~= nil and ch.starRewardsClaimed["6"] == true and ch.starRewardsClaimed["12"] == nil,
		"claimed only when true"
	)

	t.eq(data.gauntlet.wins, Chapters.GAUNTLET.games, "gauntlet wins clamped")
	t.eq(data.gauntlet.losses, 0, "bad losses reset")
	t.eq(data.gauntlet.active, false, "a finished run isn't active")
	t.ok(data.gauntlet.bestWins >= data.gauntlet.wins, "best wins at least current wins")

	t.eq(#data.pendingChoices, 1, "only the well-formed choice is kept")
	local choice = data.pendingChoices[1]
	if choice then
		t.eq(choice.id, "a", "choice id kept")
		t.eq(#choice.options, 1, "unknown and repeated options removed")
		t.eq(choice.options[1], "dig", "known option kept")
	end

	-- Running it twice changes nothing more.
	local again = Sanitize.playerData(data)
	t.eq(again.coins, 12, "second pass keeps coins")
	t.eq(#again.playbook, 3, "second pass keeps the playbook")
	t.ok(again.retiredPlays ~= nil and again.retiredPlays.old_removed_play ~= nil, "second pass keeps retired plays")

	-- Too many reward choices: newest kept.
	local many: any = { pendingChoices = {} }
	for i = 1, Sanitize.MAX_PENDING_CHOICES + 5 do
		table.insert(many.pendingChoices, { id = `c{i}`, source = "x", options = { "dig" } })
	end
	local trimmed = Sanitize.playerData(many)
	t.eq(#trimmed.pendingChoices, Sanitize.MAX_PENDING_CHOICES, "choices capped")
	t.eq(trimmed.pendingChoices[#trimmed.pendingChoices].id, `c{Sanitize.MAX_PENDING_CHOICES + 5}`, "newest kept")
end
