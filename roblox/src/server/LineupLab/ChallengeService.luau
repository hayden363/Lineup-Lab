--!strict
-- Runs Challenges attempts on the server: starting a challenge or a Gauntlet
-- game, counting what happens in the game, scoring stars and handing out
-- rewards. Progress is saved through PlayerData after every attempt.
--
-- How the game uses it:
--   1. Main calls ChallengeService.start / startGauntlet from the remotes.
--   2. The game reads ChallengeService.getActive(player) and applies the
--      scenario (start yard line, clock, play limits, opponent style).
--   3. The game reports plays with ChallengeService.recordEvent. Every
--      event is also forwarded to MasteryService (Play Mastery) and
--      HeroService (Hero XP), during an
--      attempt or not, so the game only reports to this one function.
--   4. When the drive, half or game is over, the game calls
--      ChallengeService.finish(player, won).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Chapters = require(Shared:WaitForChild("Chapters"))
local Net = require(Shared:WaitForChild("Net"))

local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Collection = require(script.Parent:WaitForChild("Collection"))

local ChallengeService = {}

export type StartResult = {
	ok: boolean,
	error: string?,
	scenario: Types.Scenario?,
}

type Attempt = {
	kind: "Challenge" | "Gauntlet",
	challengeId: string,
	scenario: Types.Scenario,
	stats: { [string]: number },
	lastPlayType: Types.PlayType?,
	gameEnded: boolean,
	ruleBroken: boolean, -- called a play type the scenario doesn't allow
	startedAt: number,
}

local MAX_ID_LENGTH = 64
-- An attempt nobody finished (crash, lost remote) is dropped after this.
local STALE_SECONDS = 30 * 60
local MAX_EVENT_VALUE = 150
local GAUNTLET_CLOCK_SECONDS = 240

local STAT_NAMES: { Types.Stat } = {
	"touchdowns",
	"passTouchdowns",
	"runTouchdowns",
	"completions",
	"deepCompletions",
	"longCompletions",
	"passYards",
	"rushYards",
	"firstDowns",
	"sacks",
	"turnovers",
	"stops",
	"pointsAllowed",
	"playsCalled",
	"wins",
	"margin",
}

local isStat: { [string]: boolean } = {}
for _, name in STAT_NAMES do
	isStat[name] = true
end

local active: { [Player]: Attempt } = {}
local initialized = false

-- MasteryService, required lazily (and safely) the first time it's needed,
-- so a problem there can never break Challenges.
type MasteryForward = {
	recordEvent: (
		player: Player,
		event: Types.GameEventName,
		value: number?,
		details: Types.GameEventDetails?
	) -> (),
	beginGame: (player: Player) -> (),
	abandonGame: (player: Player) -> (),
}

-- HeroService (Hero XP, the first-win Hero pack) takes the same events.
local forwardModules: { [string]: MasteryForward | false } = {}

local function forwardTo(name: string): MasteryForward?
	local cached = forwardModules[name]
	if cached ~= nil then
		return if cached then cached else nil
	end
	forwardModules[name] = false
	local moduleScript = script.Parent:FindFirstChild(name)
	if moduleScript and moduleScript:IsA("ModuleScript") then
		local ok, result = pcall(require, moduleScript)
		if ok and typeof(result) == "table" then
			forwardModules[name] = result :: any
			return result :: any
		else
			warn(`[ChallengeService] {name} failed to load: {result}`)
		end
	end
	return nil
end

-- Tells MasteryService and HeroService. A failure in one never stops the
-- other, or Challenges.
local function tellMastery(label: string, fn: (MasteryForward) -> ())
	for _, name in { "MasteryService", "HeroService" } do
		local service = forwardTo(name)
		if service then
			local ok, err = pcall(fn, service)
			if not ok then
				warn(`[ChallengeService] {name}.{label} failed: {err}`)
			end
		end
	end
end

-- Helpers ----------------------------------------------------------------

local function freshStats(): { [string]: number }
	local stats: { [string]: number } = {}
	for _, name in STAT_NAMES do
		stats[name] = 0
	end
	return stats
end

local function copyScenario(scenario: Types.Scenario): Types.Scenario
	local only: { Types.PlayType }? = nil
	if scenario.onlyPlayTypes then
		only = table.clone(scenario.onlyPlayTypes)
	end
	return {
		kind = scenario.kind,
		side = scenario.side,
		startYardLine = scenario.startYardLine,
		scoreDiff = scenario.scoreDiff,
		clockSeconds = scenario.clockSeconds,
		maxPlays = scenario.maxPlays,
		onlyPlayTypes = only,
		opponentStyle = scenario.opponentStyle,
	}
end

local function isValidId(value: any): boolean
	return typeof(value) == "string" and #value > 0 and #value <= MAX_ID_LENGTH
end

local function cleanNumber(value: any): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return 0
	end
	return math.clamp(value, -MAX_EVENT_VALUE, MAX_EVENT_VALUE)
end

local function passes(objective: Types.Objective, stats: { [string]: number }): boolean
	local value = stats[objective.stat] or 0
	if objective.atMost then
		return value <= objective.target
	end
	return value >= objective.target
end

local function currentAttempt(player: Player): Attempt?
	local attempt = active[player]
	if attempt and os.clock() - attempt.startedAt > STALE_SECONDS then
		active[player] = nil
		return nil
	end
	return attempt
end

local function ensureChallenge(data: Types.PlayerData, challengeId: string): Types.ChallengeProgress
	if not data.challenges then
		data.challenges = {}
	end
	local progress = data.challenges[challengeId]
	if typeof(progress) ~= "table" then
		progress = { stars = { clear = false, bonus = false, mastery = false }, attempts = 0 }
		data.challenges[challengeId] = progress
	end
	-- Loads are sanitized, but never let a damaged entry break an attempt.
	if typeof(progress.stars) ~= "table" then
		progress.stars = { clear = false, bonus = false, mastery = false }
	end
	if typeof(progress.attempts) ~= "number" or progress.attempts ~= progress.attempts then
		progress.attempts = 0
	end
	return progress
end

local function ensureChapter(data: Types.PlayerData, chapterId: string): Types.ChapterProgress
	if not data.chapters then
		data.chapters = {}
	end
	local progress = data.chapters[chapterId]
	if typeof(progress) ~= "table" then
		progress = { bossCleared = false, starRewardsClaimed = {}, mastered = false }
		data.chapters[chapterId] = progress
	end
	if typeof(progress.starRewardsClaimed) ~= "table" then
		progress.starRewardsClaimed = {}
	end
	return progress
end

local function ensureGauntlet(data: Types.PlayerData): Types.GauntletRun
	if not data.gauntlet then
		data.gauntlet = { active = false, wins = 0, losses = 0, bestWins = 0, completed = false }
	end
	return data.gauntlet
end

-- The Gauntlet's round N is against chapter N+1's host (round 1 is the
-- Professor, round 5 is Captain Comeback), using that host's boss style.
local function gauntletScenario(run: Types.GauntletRun): Types.Scenario
	local round = math.clamp(run.wins + 1, 1, Chapters.GAUNTLET.games)
	local chapterDef = Chapters.LIST[math.min(round + 1, #Chapters.LIST)]
	local boss = chapterDef.challenges[#chapterDef.challenges]
	return {
		kind = "Game",
		clockSeconds = GAUNTLET_CLOCK_SECONDS,
		opponentStyle = boss.scenario.opponentStyle or "Balanced",
	}
end

local function newAttempt(kind: "Challenge" | "Gauntlet", challengeId: string, scenario: Types.Scenario): Attempt
	return {
		kind = kind,
		challengeId = challengeId,
		scenario = copyScenario(scenario),
		stats = freshStats(),
		lastPlayType = nil,
		gameEnded = false,
		ruleBroken = false,
		startedAt = os.clock(),
	}
end

local function fireResult(player: Player, result: Types.ChallengeResult)
	if player.Parent then
		Net.event(Net.EVENTS.ChallengeResult):FireClient(player, result)
	end
end

local function safely(label: string, fn: () -> ())
	local ok, err = pcall(fn)
	if not ok then
		warn(`[ChallengeService] {label} failed: {err}`)
	end
end

-- Finishing --------------------------------------------------------------

local function finishChallenge(player: Player, attempt: Attempt): Types.ChallengeResult?
	local def, chapterDef = Chapters.getChallenge(attempt.challengeId)
	if not def or not chapterDef then
		return nil
	end
	local stats = attempt.stats

	-- Bonus and mastery stars only count on an attempt that also clears.
	local cleared = passes(def.clear, stats) and not attempt.ruleBroken
	local earned = {
		clear = cleared,
		bonus = cleared and passes(def.bonus, stats),
		mastery = cleared and passes(def.mastery, stats),
	}

	local newStars: { string } = {}
	local firstClear = false
	local bossFirstClear = false
	local packsEarned = 0
	local milestonesHit: { number } = {}
	local justMastered = false

	local saved = PlayerData.update(player, function(data: Types.PlayerData)
		local progress = ensureChallenge(data, def.id)
		progress.attempts += 1
		firstClear = earned.clear and not progress.stars.clear
		for _, star in { "clear", "bonus", "mastery" } do
			if (earned :: any)[star] and not (progress.stars :: any)[star] then
				(progress.stars :: any)[star] = true
				table.insert(newStars, star)
			end
		end

		local chapterProgress = ensureChapter(data, chapterDef.id)
		if def.isBoss and earned.clear and not chapterProgress.bossCleared then
			chapterProgress.bossCleared = true
			bossFirstClear = true
		end

		local total = Chapters.chapterStars(data, chapterDef.id)
		for _, milestone in Chapters.STAR_MILESTONES do
			local key = tostring(milestone)
			if total >= milestone and not chapterProgress.starRewardsClaimed[key] then
				chapterProgress.starRewardsClaimed[key] = true
				packsEarned += 1
				table.insert(milestonesHit, milestone)
			end
		end
		if total >= #chapterDef.challenges * 3 and not chapterProgress.mastered then
			chapterProgress.mastered = true
			justMastered = true
		end
	end)

	if not saved then
		Collection.toast(player, "Your challenge result couldn't be saved. Try again in a moment.", "error")
		return nil
	end

	-- Rewards. The flags above are already saved, so nothing is given twice.
	local coins = Chapters.ATTEMPT_COINS + (if firstClear then def.firstClearCoins else 0)
	local packs: { string } = {}
	local choiceId: string? = nil
	local host = chapterDef.character.name

	safely("grantCoins", function()
		Collection.grantCoins(player, coins)
	end)
	if packsEarned > 0 then
		safely("grantPack", function()
			Collection.grantPack(player, "chapter", packsEarned)
		end)
		for _, milestone in milestonesHit do
			table.insert(packs, "chapter")
			Collection.toast(player, `{milestone} stars in {host}'s chapter: Chapter Pack earned!`, "reward")
		end
	end
	if bossFirstClear then
		safely("offerChoice", function()
			choiceId = Collection.offerChoice(player, `chapter:{chapterDef.id}`, "Rare", 3)
		end)
		Collection.toast(player, `You beat {host}! Pick a Rare-or-better play, plus a Hero Pack.`, "reward")
	end
	if justMastered then
		safely("grantPlay", function()
			Collection.grantPlay(player, chapterDef.signaturePlayId)
		end)
		Collection.toast(player, `Chapter mastered! {host}'s signature play is yours.`, "reward")
	end

	if #newStars > 0 then
		safely("heroStars", function()
			local heroes = forwardTo("HeroService") :: any
			if heroes and heroes.awardStars then
				heroes.awardStars(player, #newStars)
			end
		end)
	end
	if bossFirstClear then
		safely("heroPack", function()
			local heroes = forwardTo("HeroService") :: any
			if heroes and heroes.grantPack then
				heroes.grantPack(player, "hero", 1)
				table.insert(packs, "hero")
			end
		end)
	end

	local result: Types.ChallengeResult = {
		challengeId = def.id,
		completed = cleared,
		newStars = newStars,
		coins = coins,
		packs = packs,
		choiceId = choiceId,
		chapterMastered = justMastered,
		stats = table.clone(stats),
	}
	fireResult(player, result)
	return result
end

local function finishGauntlet(
	player: Player,
	attempt: Attempt,
	won: boolean,
	abandoned: boolean
): Types.ChallengeResult?
	local runCompleted = false
	local runOver = false
	local wins, losses = 0, 0

	local saved = PlayerData.update(player, function(data: Types.PlayerData)
		local run = ensureGauntlet(data)
		if not run.active then
			return
		end
		if won then
			run.wins += 1
		else
			run.losses += 1
		end
		run.bestWins = math.max(run.bestWins, run.wins)
		if run.wins >= Chapters.GAUNTLET.games then
			run.active = false
			run.completed = true
			runCompleted = true
		elseif run.losses >= Chapters.GAUNTLET.lives then
			run.active = false
			runOver = true
		end
		wins, losses = run.wins, run.losses
	end)

	if not saved then
		Collection.toast(player, "Your Gauntlet result couldn't be saved. Try again in a moment.", "error")
		return nil
	end

	local coins = if abandoned then 0 else Chapters.ATTEMPT_COINS
	local choiceId: string? = nil
	if coins > 0 then
		safely("grantCoins", function()
			Collection.grantCoins(player, coins)
		end)
	end
	if runCompleted then
		safely("offerChoice", function()
			choiceId = Collection.offerChoice(player, "gauntlet", "Epic", 3)
		end)
		Collection.toast(player, "GAUNTLET CHAMPION! Pick an Epic-or-better play.", "reward")
	elseif runOver then
		Collection.toast(player, `Gauntlet over after {wins} win{if wins == 1 then "" else "s"}. Run it back!`, "info")
	else
		local livesLeft = Chapters.GAUNTLET.lives - losses
		local winsLeft = Chapters.GAUNTLET.games - wins
		local winWord = if winsLeft == 1 then "win" else "wins"
		local lifeWord = if livesLeft == 1 then "life" else "lives"
		Collection.toast(player, `Gauntlet: {winsLeft} {winWord} to go, {livesLeft} {lifeWord} left.`, "info")
	end

	local result: Types.ChallengeResult = {
		challengeId = Chapters.GAUNTLET_ID,
		completed = runCompleted,
		newStars = {},
		coins = coins,
		packs = {},
		choiceId = choiceId,
		chapterMastered = false,
		stats = table.clone(attempt.stats),
	}
	fireResult(player, result)
	return result
end

-- Public API -------------------------------------------------------------

function ChallengeService.init()
	if initialized then
		return
	end
	initialized = true
	-- Leaving mid-challenge counts as nothing. Leaving mid-Gauntlet counts as
	-- a loss (like abandon), so a losing game can't be skipped by leaving.
	-- This runs just before the final save.
	PlayerData.onRelease(function(player)
		local attempt = active[player]
		active[player] = nil
		if attempt and attempt.kind == "Gauntlet" and os.clock() - attempt.startedAt <= STALE_SECONDS then
			PlayerData.update(player, function(data: Types.PlayerData)
				local run = ensureGauntlet(data)
				if not run.active then
					return
				end
				run.losses += 1
				if run.losses >= Chapters.GAUNTLET.lives then
					run.active = false
				end
			end)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		-- Deferred so the release callback above sees the attempt first.
		task.defer(function()
			active[player] = nil
		end)
	end)
end

function ChallengeService.start(player: Player, challengeId: any): StartResult
	if not isValidId(challengeId) then
		return { ok = false, error = "That challenge doesn't exist." }
	end
	local def = Chapters.getChallenge(challengeId)
	if not def then
		return { ok = false, error = "That challenge doesn't exist." }
	end
	local data = PlayerData.get(player)
	if not data then
		return { ok = false, error = "Your progress is still loading. Try again in a moment." }
	end
	if currentAttempt(player) then
		return { ok = false, error = "Finish or leave your current challenge first." }
	end
	if Collection.isInGame(player) then
		return { ok = false, error = "Finish your current game first." }
	end
	local unlocked, reason = Chapters.isUnlocked(data, def.id)
	if not unlocked then
		return { ok = false, error = reason or "That challenge is locked." }
	end

	local attempt = newAttempt("Challenge", def.id, def.scenario)
	active[player] = attempt
	tellMastery("beginGame", function(service)
		service.beginGame(player)
	end)
	return { ok = true, scenario = copyScenario(attempt.scenario) }
end

function ChallengeService.startGauntlet(player: Player): StartResult
	local data = PlayerData.get(player)
	if not data then
		return { ok = false, error = "Your progress is still loading. Try again in a moment." }
	end
	if currentAttempt(player) then
		return { ok = false, error = "Finish or leave your current challenge first." }
	end
	if Collection.isInGame(player) then
		return { ok = false, error = "Finish your current game first." }
	end
	local unlocked, reason = Chapters.isGauntletUnlocked(data)
	if not unlocked then
		return { ok = false, error = reason or "The Gauntlet is locked." }
	end

	local scenario: Types.Scenario? = nil
	local saved = PlayerData.update(player, function(profile: Types.PlayerData)
		local run = ensureGauntlet(profile)
		if not run.active then
			-- A new run. bestWins and completed (ever won) are kept.
			run.active = true
			run.wins = 0
			run.losses = 0
		end
		scenario = gauntletScenario(run)
	end)
	local ready = scenario
	if not saved or not ready then
		return { ok = false, error = "Couldn't start the Gauntlet. Try again in a moment." }
	end

	local attempt = newAttempt("Gauntlet", Chapters.GAUNTLET_ID, ready)
	active[player] = attempt
	tellMastery("beginGame", function(service)
		service.beginGame(player)
	end)
	return { ok = true, scenario = copyScenario(attempt.scenario) }
end

-- Leaving a challenge gives nothing. Leaving a Gauntlet game counts as a
-- loss, so a losing game can't be skipped.
function ChallengeService.abandon(player: Player): { ok: boolean }
	local attempt = active[player]
	active[player] = nil
	if attempt then
		-- A quit attempt gives no Play Mastery progress either.
		tellMastery("abandonGame", function(service)
			service.abandonGame(player)
		end)
	end
	if attempt and attempt.kind == "Gauntlet" and os.clock() - attempt.startedAt <= STALE_SECONDS then
		finishGauntlet(player, attempt, false, true)
	end
	return { ok = true }
end

-- The active attempt's id ("gauntlet" for a Gauntlet game) and a copy of its
-- scenario, for the game to set up the drive, half or game.
function ChallengeService.getActive(player: Player): (string?, Types.Scenario?)
	local attempt = currentAttempt(player)
	if not attempt then
		return nil, nil
	end
	return attempt.challengeId, copyScenario(attempt.scenario)
end

-- Called by the game for every gameplay event (during an attempt or not;
-- every event is forwarded to MasteryService first).
function ChallengeService.recordEvent(
	player: Player,
	event: Types.GameEventName,
	value: number?,
	details: Types.GameEventDetails?
)
	-- Play Mastery counts every event, in or out of a challenge.
	tellMastery("recordEvent", function(service)
		service.recordEvent(player, event, value, details)
	end)

	local attempt = currentAttempt(player)
	if not attempt or attempt.gameEnded and event ~= "GameEnd" then
		return
	end
	local stats = attempt.stats
	local amount = cleanNumber(value)
	local info: Types.GameEventDetails = if typeof(details) == "table" then details else {}
	local playType = info.playType

	if event == "PlayCalled" then
		stats.playsCalled += 1
		attempt.lastPlayType = playType
		local only = attempt.scenario.onlyPlayTypes
		if only and playType and not table.find(only, playType) then
			attempt.ruleBroken = true
		end
	elseif event == "PassComplete" then
		local kind = playType or attempt.lastPlayType
		stats.completions += 1
		stats.passYards += amount
		if kind == "Deep" then
			stats.deepCompletions += 1
		end
		if amount >= 20 then
			stats.longCompletions += 1
		end
	elseif event == "Rush" then
		stats.rushYards += amount
	elseif event == "Touchdown" then
		local kind = playType or attempt.lastPlayType
		stats.touchdowns += 1
		if kind == "Run" then
			stats.runTouchdowns += 1
		elseif kind then
			stats.passTouchdowns += 1
		end
	elseif event == "FirstDown" then
		stats.firstDowns += 1
	elseif event == "Sack" then
		stats.sacks += 1
	elseif event == "Turnover" then
		stats.turnovers += 1
	elseif event == "DefensiveStop" then
		stats.stops += 1
	elseif event == "PointsAllowed" then
		stats.pointsAllowed += math.max(0, amount)
	elseif event == "GameEnd" then
		attempt.gameEnded = true
		local won = info.won == true
		stats.wins = if won then 1 else 0
		local margin = if typeof(info.margin) == "number" then cleanNumber(info.margin) else amount
		stats.margin = if won then math.max(0, margin) else math.min(0, margin)
	end
end

-- Ends the active attempt and scores it. `won` fills in the result when the
-- game didn't send a GameEnd event (for a Gauntlet game it decides the
-- win or loss). Returns the result that was sent to the player.
function ChallengeService.finish(player: Player, won: boolean?): Types.ChallengeResult?
	local attempt = currentAttempt(player)
	active[player] = nil
	if not attempt then
		return nil
	end
	if typeof(won) == "boolean" and not attempt.gameEnded then
		attempt.stats.wins = if won then 1 else 0
	end
	if not attempt.gameEnded then
		-- The attempt is over even though the game sent no GameEnd, so its
		-- Play Mastery progress counts too.
		local didWin = attempt.stats.wins > 0
		tellMastery("recordEvent", function(service)
			service.recordEvent(player, "GameEnd", nil, { won = didWin })
		end)
	end
	if attempt.kind == "Gauntlet" then
		return finishGauntlet(player, attempt, attempt.stats.wins > 0, false)
	end
	return finishChallenge(player, attempt)
end

-- Studio only: score a challenge (or "gauntlet") with made-up stats, without
-- playing. Skips the unlock check so any challenge can be tested.
function ChallengeService.debugFinish(
	player: Player,
	challengeId: string,
	stats: { [string]: number },
	won: boolean
): Types.ChallengeResult?
	if not RunService:IsStudio() then
		return nil
	end
	local attempt: Attempt
	if challengeId == Chapters.GAUNTLET_ID then
		local scenario: Types.Scenario? = nil
		PlayerData.update(player, function(data: Types.PlayerData)
			local run = ensureGauntlet(data)
			if not run.active then
				run.active, run.wins, run.losses = true, 0, 0
			end
			scenario = gauntletScenario(run)
		end)
		local ready = scenario
		if not ready then
			warn("[ChallengeService] debugFinish: player data isn't loaded")
			return nil
		end
		attempt = newAttempt("Gauntlet", challengeId, ready)
	else
		local def = Chapters.getChallenge(challengeId)
		if not def then
			warn(`[ChallengeService] debugFinish: unknown challenge {challengeId}`)
			return nil
		end
		attempt = newAttempt("Challenge", def.id, def.scenario)
	end
	for name, value in stats do
		if isStat[name] then
			attempt.stats[name] = cleanNumber(value)
		end
	end
	attempt.gameEnded = stats.wins ~= nil
	active[player] = attempt
	return ChallengeService.finish(player, won)
end

return ChallengeService
