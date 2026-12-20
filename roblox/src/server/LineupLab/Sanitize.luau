--!strict
-- Turns whatever came out of the DataStore into a valid Types.PlayerData.
-- Pure: no DataStore, no Players, no yields, so it runs inside tests.
--
-- Old and damaged saves are repaired field by field instead of being reset:
--   * missing or wrong-typed fields get their default
--   * numbers that aren't finite whole numbers in range are fixed
--   * owned plays get count / level / xp / tier / progress back
--   * plays the catalogue no longer knows move to `retiredPlays` (and move
--     back automatically if the play returns), so nothing is ever deleted
--   * the playbook and reward choices only keep known, owned plays
--   * challenge, chapter and Gauntlet progress get their flags and counters
--   * arrays are rebuilt so they have no holes (JSON stops at the first one)
--   * heroes get rating / xp / copies / games back, and the hero lineup only
--     keeps owned heroes in their own role's slot

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Plays = require(Shared:WaitForChild("Plays"))
local Mastery = require(Shared:WaitForChild("Mastery"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))
local Heroes = require(Shared:WaitForChild("Heroes"))

local Sanitize = {}

Sanitize.DATA_VERSION = 1
Sanitize.MAX_PENDING_CHOICES = 20
Sanitize.MAX_PACKS_PER_KIND = 999
Sanitize.MAX_ID_LENGTH = 64
Sanitize.MAX_COINS = 1e9

-- Chapters registers the signature plays in Plays. Without it they would
-- look unknown, so plays are only retired when Chapters loaded.
local catalogueComplete = false
local GAUNTLET_GAMES = 5
local GAUNTLET_LIVES = 2
do
	local chapters = Shared:FindFirstChild("Chapters")
	if chapters and chapters:IsA("ModuleScript") then
		local ok, module = pcall(require, chapters)
		if ok and typeof(module) == "table" then
			catalogueComplete = true
			local g = (module :: any).GAUNTLET
			if typeof(g) == "table" then
				GAUNTLET_GAMES = if typeof(g.games) == "number" then g.games else GAUNTLET_GAMES
				GAUNTLET_LIVES = if typeof(g.lives) == "number" then g.lives else GAUNTLET_LIVES
			end
		end
	end
end

local KNOWN_FINISH: { [string]: boolean } = {}
for _, finish in Mastery.FINISHES do
	KNOWN_FINISH[finish] = true
end

function Sanitize.defaultData(): Types.PlayerData
	return {
		version = Sanitize.DATA_VERSION,
		coins = 0,
		plays = {},
		packs = {},
		playbook = {},
		starterGranted = false,
		dailyDriveDay = 0,
		challenges = {},
		chapters = {},
		gauntlet = { active = false, wins = 0, losses = 0, bestWins = 0, completed = false },
		pendingChoices = {},
		heroes = {},
		heroLineup = {},
		heroPacks = {},
		firstWinHeroPack = false,
	}
end

-- Helpers ----------------------------------------------------------------

local function finite(n: any): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

-- A whole number in [lo, hi], or `fallback` when `n` isn't a finite number.
local function whole(n: any, lo: number, hi: number, fallback: number): number
	if not finite(n) then
		return fallback
	end
	return math.clamp(math.floor(n), lo, hi)
end

local function isId(value: any): boolean
	return typeof(value) == "string" and #value > 0 and #value <= Sanitize.MAX_ID_LENGTH
end

local function deepCopy(value: any): any
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value do
		copy[deepCopy(k)] = deepCopy(v)
	end
	return copy
end

-- Fills in any field the stored table is missing or has the wrong type for,
-- recursing into record-like defaults (e.g. gauntlet).
local function reconcileInto(target: { [any]: any }, defaults: { [any]: any })
	for key, default in defaults do
		local current = target[key]
		if typeof(current) ~= typeof(default) then
			target[key] = deepCopy(default)
		elseif typeof(default) == "table" and next(default) ~= nil then
			reconcileInto(current, default)
		end
	end
end

-- An owned play with every field present and in range.
function Sanitize.ownedPlay(raw: any): Types.OwnedPlay
	local t: { [string]: any } = if typeof(raw) == "table" then raw else {}
	local tier = whole(t.tier, 0, Mastery.MAX_TIER, 0)
	local film = whole(t.filmStudy, 0, 1e6, 0)
	local finish = t.finish
	return {
		count = whole(t.count, 1, 1e6, 1),
		level = whole(t.level, 1, Plays.MAX_LEVEL, 1),
		xp = if finite(t.xp) then math.max(0, t.xp) else 0,
		tier = tier,
		progress = if tier >= Mastery.MAX_TIER then 0 else whole(t.progress, 0, 1e6, 0),
		filmStudy = if film > 0 then film else nil,
		finish = if typeof(finish) == "string" and KNOWN_FINISH[finish] then finish else nil,
	}
end

-- An owned hero with every field present and in range. A rating below the
-- hero's starting rating is raised to it.
function Sanitize.ownedHero(raw: any, heroId: string?): Types.OwnedHero
	local t: { [string]: any } = if typeof(raw) == "table" then raw else {}
	local def = if heroId then Heroes.get(heroId) else nil
	local floor = if def then Heroes.START_RATING[def.rarity] else Heroes.MIN_RATING
	local rating = whole(t.rating, floor, Heroes.MAX_RATING, floor)
	local need = Heroes.xpToNext(rating)
	local xp = if finite(t.xp) then math.max(0, math.floor(t.xp)) else 0
	return {
		rating = rating,
		-- leftover XP never reaches a whole point (that would be a missed level)
		xp = if need then math.min(xp, need - 1) else 0,
		copies = whole(t.copies, 1, 1e6, 1),
		games = whole(t.games, 0, 1e9, 0),
	}
end

local function challengeProgress(raw: any): Types.ChallengeProgress
	local t: { [string]: any } = if typeof(raw) == "table" then raw else {}
	local stars: { [string]: any } = if typeof(t.stars) == "table" then t.stars else {}
	return {
		stars = {
			clear = stars.clear == true,
			-- bonus and mastery stars only ever come with a clear
			bonus = stars.clear == true and stars.bonus == true,
			mastery = stars.clear == true and stars.mastery == true,
		},
		attempts = whole(t.attempts, 0, 1e9, 0),
	}
end

local function chapterProgress(raw: any): Types.ChapterProgress
	local t: { [string]: any } = if typeof(raw) == "table" then raw else {}
	local claimed: { [string]: boolean } = {}
	if typeof(t.starRewardsClaimed) == "table" then
		for k, v in t.starRewardsClaimed do
			if typeof(k) == "string" and #k <= 8 and v == true then
				claimed[k] = true
			end
		end
	end
	return {
		bossCleared = t.bossCleared == true,
		starRewardsClaimed = claimed,
		mastered = t.mastered == true,
	}
end

-- Public -----------------------------------------------------------------

-- Repairs `stored` in place where it can and returns valid PlayerData.
-- Anything that isn't a table becomes fresh default data.
function Sanitize.playerData(stored: any): Types.PlayerData
	if typeof(stored) ~= "table" then
		return Sanitize.defaultData()
	end
	local data = stored :: { [any]: any }
	reconcileInto(data, Sanitize.defaultData() :: any)

	data.coins = whole(data.coins, 0, Sanitize.MAX_COINS, 0)
	data.dailyDriveDay = whole(data.dailyDriveDay, 0, 1e7, 0)

	-- Plays: fix every field; retire unknown ids, restore returning ones.
	local retired: { [string]: any } = if typeof(data.retiredPlays) == "table" then data.retiredPlays else {}
	local plays: { [string]: Types.OwnedPlay } = {}
	for id, owned in data.plays do
		if typeof(id) ~= "string" or typeof(owned) ~= "table" then
			continue
		end
		if Plays.get(id) or not catalogueComplete then
			plays[id] = Sanitize.ownedPlay(owned)
		else
			retired[id] = Sanitize.ownedPlay(owned)
		end
	end
	local keptRetired: { [string]: Types.OwnedPlay } = {}
	local anyRetired = false
	for id, owned in retired do
		if typeof(id) ~= "string" or typeof(owned) ~= "table" then
			continue
		end
		if Plays.get(id) then
			if not plays[id] then
				plays[id] = Sanitize.ownedPlay(owned)
			end
		else
			keptRetired[id] = Sanitize.ownedPlay(owned)
			anyRetired = true
		end
	end
	data.plays = plays
	data.retiredPlays = if anyRetired then keptRetired else nil

	-- Packs: whole positive counts only.
	local packs: { [string]: number } = {}
	for id, count in data.packs do
		if isId(id) then
			local n = whole(count, 0, Sanitize.MAX_PACKS_PER_KIND, 0)
			if n > 0 then
				packs[id] = n
			end
		end
	end
	data.packs = packs

	-- Playbook: known, owned, no repeats, at most MAX_SIZE.
	local book: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, id in data.playbook do
		if typeof(id) == "string" and not seen[id] and plays[id] and Plays.get(id) then
			seen[id] = true
			table.insert(book, id)
			if #book >= PlaybookRules.MAX_SIZE then
				break
			end
		end
	end
	data.playbook = book

	-- Challenges and chapters.
	local challenges: { [string]: Types.ChallengeProgress } = {}
	for id, progress in data.challenges do
		if isId(id) and typeof(progress) == "table" then
			challenges[id] = challengeProgress(progress)
		end
	end
	data.challenges = challenges

	local chapters: { [string]: Types.ChapterProgress } = {}
	for id, progress in data.chapters do
		if isId(id) and typeof(progress) == "table" then
			chapters[id] = chapterProgress(progress)
		end
	end
	data.chapters = chapters

	-- Gauntlet.
	local g = data.gauntlet
	g.wins = whole(g.wins, 0, GAUNTLET_GAMES, 0)
	g.losses = whole(g.losses, 0, GAUNTLET_LIVES, 0)
	g.bestWins = math.max(whole(g.bestWins, 0, GAUNTLET_GAMES, 0), g.wins)
	if g.active and (g.wins >= GAUNTLET_GAMES or g.losses >= GAUNTLET_LIVES) then
		g.active = false
	end

	-- Reward choices: well-formed, known plays only, newest kept.
	local choices: { Types.PendingChoice } = {}
	for _, choice in data.pendingChoices do
		if typeof(choice) ~= "table" or not isId(choice.id) then
			continue
		end
		local options: { string } = {}
		if typeof(choice.options) == "table" then
			for _, playId in choice.options do
				if typeof(playId) == "string" and Plays.get(playId) and not table.find(options, playId) then
					table.insert(options, playId)
				end
			end
		end
		if #options > 0 then
			table.insert(choices, {
				id = choice.id,
				source = if typeof(choice.source) == "string" then string.sub(choice.source, 1, 64) else "reward",
				options = options,
			})
		end
	end
	while #choices > Sanitize.MAX_PENDING_CHOICES do
		table.remove(choices, 1)
	end
	data.pendingChoices = choices

	-- Heroes: ratings in range, lineup only holds owned heroes in the right
	-- slot, hero packs only of known kinds. Heroes the catalogue doesn't know
	-- are kept as they are (never deleted), just left out of the lineup.
	local heroes: { [string]: Types.OwnedHero } = {}
	for id, raw in data.heroes do
		if isId(id) and typeof(raw) == "table" then
			heroes[id] = Sanitize.ownedHero(raw, id)
		end
	end
	data.heroes = heroes

	local lineup: { [string]: string } = {}
	for role, heroId in data.heroLineup do
		if Heroes.isRole(role) and typeof(heroId) == "string" and heroes[heroId] then
			local def = Heroes.get(heroId)
			if def and def.role == role then
				lineup[role] = heroId
			end
		end
	end
	data.heroLineup = lineup

	local heroPacks: { [string]: number } = {}
	for id, count in data.heroPacks do
		if typeof(id) == "string" and Heroes.getPack(id) then
			local n = whole(count, 0, Sanitize.MAX_PACKS_PER_KIND, 0)
			if n > 0 then
				heroPacks[id] = n
			end
		end
	end
	data.heroPacks = heroPacks
	data.firstWinHeroPack = data.firstWinHeroPack == true

	data.version = Sanitize.DATA_VERSION
	return data :: Types.PlayerData
end

return Sanitize
