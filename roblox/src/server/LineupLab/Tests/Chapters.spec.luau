--!strict
-- Chapters: six chapters of six challenges, unique ids, valid objectives and
-- scenarios, and the unlock chain (checked with made-up player data).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Plays = require(Shared:WaitForChild("Plays"))
local Chapters = require(Shared:WaitForChild("Chapters"))

local Sanitize = require(script.Parent.Parent:WaitForChild("Sanitize"))

local VALID_STATS: { [string]: boolean } = {
	touchdowns = true,
	passTouchdowns = true,
	runTouchdowns = true,
	completions = true,
	deepCompletions = true,
	longCompletions = true,
	passYards = true,
	rushYards = true,
	firstDowns = true,
	sacks = true,
	turnovers = true,
	stops = true,
	pointsAllowed = true,
	playsCalled = true,
	wins = true,
	margin = true,
}

local function clear(data: Types.PlayerData, challengeId: string)
	data.challenges[challengeId] = {
		stars = { clear = true, bonus = false, mastery = false },
		attempts = 1,
	}
end

return function(t: any)
	t.eq(#Chapters.LIST, 6, "six chapters")

	local chapterIds: { [string]: boolean } = {}
	local challengeIds: { [string]: boolean } = {}
	for index, chapter in Chapters.LIST do
		t.ok(not chapterIds[chapter.id], `chapter id {chapter.id} is unique`)
		chapterIds[chapter.id] = true
		t.eq(chapter.order, index, `{chapter.id} order matches its place`)
		t.eq(Chapters.get(chapter.id), chapter, `Chapters.get finds {chapter.id}`)
		t.eq(#chapter.challenges, 6, `{chapter.id} has 6 challenges`)
		t.ok(#chapter.character.name > 0, `{chapter.id} host has a name`)
		t.eq(#chapter.character.colors, 2, `{chapter.id} host has 2 colours`)
		t.ok(Plays.get(chapter.signaturePlayId) ~= nil, `{chapter.id} signature play exists`)

		for i, c in chapter.challenges do
			t.ok(not challengeIds[c.id], `challenge id {c.id} is unique`)
			challengeIds[c.id] = true
			t.eq(c.order, i, `{c.id} order`)
			t.eq(c.chapterId, chapter.id, `{c.id} chapter id`)
			t.eq(c.isBoss, i == 6, `{c.id} boss flag`)
			t.ok(#c.title > 0 and #c.intro > 0, `{c.id} has title and intro`)
			t.ok(c.firstClearCoins > 0, `{c.id} gives first-clear coins`)
			local found = Chapters.getChallenge(c.id)
			t.eq(found, c, `Chapters.getChallenge finds {c.id}`)

			for _, key in { "clear", "bonus", "mastery" } do
				local objective: Types.Objective = (c :: any)[key]
				t.ok(VALID_STATS[objective.stat] == true, `{c.id} {key} uses a real stat ({objective.stat})`)
				t.ok(
					typeof(objective.target) == "number" and objective.target >= 0 and objective.target % 1 == 0,
					`{c.id} {key} target is a whole number`
				)
				t.ok(#objective.text > 0, `{c.id} {key} has text`)
			end

			local s = c.scenario
			t.ok(s.kind == "Drive" or s.kind == "Half" or s.kind == "Game", `{c.id} scenario kind`)
			if s.startYardLine then
				t.ok(s.startYardLine >= 1 and s.startYardLine <= 99, `{c.id} start yard line in 1..99`)
			end
			if s.opponentStyle then
				t.ok(
					Chapters.OPPONENT_STYLES[s.opponentStyle] ~= nil,
					`{c.id} opponent style {s.opponentStyle} is known`
				)
			end
			if s.onlyPlayTypes then
				for _, playType in s.onlyPlayTypes do
					t.ok(table.find(Plays.TYPE_ORDER, playType) ~= nil, `{c.id} only-type {playType} is real`)
				end
			end
			if s.maxPlays then
				t.ok(s.maxPlays >= 1, `{c.id} allows at least one play`)
			end
		end
		t.eq(Chapters.boss(chapter.id), chapter.challenges[6], `{chapter.id} boss is the 6th challenge`)
	end

	-- Unlock chain with made-up data.
	local data = Sanitize.defaultData()
	local first = Chapters.LIST[1]
	local second = Chapters.LIST[2]

	t.ok((Chapters.isUnlocked(data, first.challenges[1].id)), "chapter 1, challenge 1 is open from the start")
	local open2, reason2 = Chapters.isUnlocked(data, first.challenges[2].id)
	t.ok(not open2, "chapter 1, challenge 2 starts locked")
	t.ok(
		reason2 ~= nil and string.find(reason2, first.challenges[1].title, 1, true) ~= nil,
		"lock reason names challenge 1"
	)
	t.ok(not (Chapters.isUnlocked(data, second.challenges[1].id)), "chapter 2 starts locked")
	t.ok(not (Chapters.isUnlocked(data, "nope")), "an unknown challenge is never unlocked")

	-- A bonus star alone doesn't count as a clear.
	data.challenges[first.challenges[1].id] = {
		stars = { clear = false, bonus = true, mastery = false },
		attempts = 1,
	}
	t.ok(not (Chapters.isUnlocked(data, first.challenges[2].id)), "no clear star, still locked")

	clear(data, first.challenges[1].id)
	t.ok((Chapters.isUnlocked(data, first.challenges[2].id)), "clearing challenge 1 opens challenge 2")
	for i = 2, 5 do
		clear(data, first.challenges[i].id)
	end
	t.ok((Chapters.isUnlocked(data, first.challenges[6].id)), "clearing 1-5 opens the boss")
	t.ok(not (Chapters.isUnlocked(data, second.challenges[1].id)), "chapter 2 waits for the boss")
	clear(data, first.challenges[6].id)
	t.ok((Chapters.isUnlocked(data, second.challenges[1].id)), "beating the boss opens chapter 2")
	t.eq(Chapters.chapterStars(data, first.id), 6, "six clear stars in chapter 1")

	-- bossCleared on the chapter also counts (older saves).
	local viaFlag = Sanitize.defaultData()
	viaFlag.chapters[first.id] = { bossCleared = true, starRewardsClaimed = {}, mastered = false }
	t.ok((Chapters.isUnlocked(viaFlag, second.challenges[1].id)), "chapter bossCleared flag opens the next chapter")

	-- Gauntlet: locked until every boss is beaten.
	local gauntletOpen, gauntletReason = Chapters.isGauntletUnlocked(data)
	t.ok(not gauntletOpen, "Gauntlet locked with one boss beaten")
	t.ok(
		gauntletReason ~= nil and string.find(gauntletReason, "5 bosses", 1, true) ~= nil,
		"Gauntlet says 5 bosses left"
	)
	for _, chapter in Chapters.LIST do
		clear(data, `{chapter.id}_boss`)
	end
	t.ok((Chapters.isGauntletUnlocked(data)), "Gauntlet opens once every boss is beaten")

	-- Full stars in a chapter is 18.
	local full = Sanitize.defaultData()
	for _, c in first.challenges do
		full.challenges[c.id] = { stars = { clear = true, bonus = true, mastery = true }, attempts = 1 }
	end
	t.eq(Chapters.chapterStars(full, first.id), 18, "all stars in a chapter is 18")
end
