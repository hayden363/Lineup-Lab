--!strict
-- Play Mastery on the server: counts what each play card does in a game and,
-- when the game is finished, moves that play along its Mastery task (see
-- Shared.LineupLab.Mastery for tiers, tasks, boosts, traits and finishes).
--
-- How the game uses it:
--   * MasteryService.beginGame(player) at kickoff (a game also starts lazily
--     on the first event, and ChallengeService starts one per attempt).
--   * Every gameplay event goes to ChallengeService.recordEvent, which
--     forwards it here. Send details.playId (the play card called) with each
--     play's events, plus details.down, details.quarter and
--     details.twoMinute. Don't also call MasteryService.recordEvent directly,
--     or the game is counted twice.
--   * A "GameEnd" event (details.won) commits the game. A game that never
--     ends (quit, crash, leaving) gives nothing: call
--     MasteryService.abandonGame(player) when a game is quit.
--   * MasteryService.getBoosts(player, playId) when a play is called: the
--     game multiplies each boost's stat by (1 + amount), only in its
--     situation ("ThirdDown" / "RedZone") when one is set, and applies the
--     tier 5 trait.
--
-- After a commit, every tier gained is sent to the player on the
-- "MasteryUp" RemoteEvent as { { playId, newTier, boostLabel?, traitName? } }
-- and summed up in a toast.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Mastery = require(Shared:WaitForChild("Mastery"))
local Plays = require(Shared:WaitForChild("Plays"))
local Net = require(Shared:WaitForChild("Net"))

local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Collection = require(script.Parent:WaitForChild("Collection"))

local MasteryService = {}

export type MasteryUp = {
	playId: string,
	newTier: number,
	boostLabel: string?,
	traitName: string?,
}

export type BoostList = { { stat: string, amount: number, situational: string? } }

type Counters = { [string]: number } -- Mastery.MasteryStat -> value this game

type GameState = {
	plays: { [string]: Counters },
	playCount: number,
	lateTouchdowns: { [string]: number }, -- 4th quarter or overtime
	startedAt: number,
}

local REMOTE_NAME = "MasteryUp"
local MAX_ID_LENGTH = 64
-- More distinct plays than a playbook can hold means junk ids.
local MAX_PLAYS_PER_GAME = 32
-- Longest single gain or loss a real play can have.
local MAX_YARDS = 110
-- A game nobody ended is dropped after this.
local STALE_SECONDS = 3 * 60 * 60
local BIG_PLAY_YARDS = 40

local STATS: { Mastery.MasteryStat } = {
	"completions",
	"carries",
	"yards",
	"bigPlays",
	"thirdDowns",
	"firstDowns",
	"touchdowns",
	"twoMinute",
	"clutchTouchdowns",
}

local games: { [Player]: GameState } = {}
local initialized = false

-- Helpers ----------------------------------------------------------------

local function finite(n: any): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function wholeAtLeastZero(n: any): number
	return if finite(n) then math.max(0, math.floor(n)) else 0
end

local function cleanYards(value: any): number
	if not finite(value) then
		return 0
	end
	return math.clamp(math.floor(value + 0.5), -MAX_YARDS, MAX_YARDS)
end

local function isPlayer(value: any): boolean
	return typeof(value) == "Instance" and value:IsA("Player")
end

local function newGame(): GameState
	return { plays = {}, playCount = 0, lateTouchdowns = {}, startedAt = os.clock() }
end

-- The current game, dropping one that has gone stale.
local function currentGame(player: Player): GameState?
	local state = games[player]
	if state and os.clock() - state.startedAt > STALE_SECONDS then
		games[player] = nil
		return nil
	end
	return state
end

local function countersFor(state: GameState, playId: string): Counters?
	local counters = state.plays[playId]
	if counters then
		return counters
	end
	if state.playCount >= MAX_PLAYS_PER_GAME then
		return nil
	end
	local fresh: Counters = {}
	for _, stat in STATS do
		fresh[stat] = 0
	end
	state.plays[playId] = fresh
	state.playCount += 1
	return fresh
end

-- The saved tier, clamped so bad saved data can't break anything.
local function savedTier(owned: Types.OwnedPlay): number
	return math.clamp(wholeAtLeastZero(owned.tier), 0, Mastery.MAX_TIER)
end

local function describeGain(playType: Types.PlayType, playId: string, newTier: number): MasteryUp
	local boost = if newTier <= #Mastery.BOOSTS[playType] then Mastery.BOOSTS[playType][newTier] else nil
	local trait = if newTier >= Mastery.MAX_TIER then Mastery.TRAITS[playType] else nil
	return {
		playId = playId,
		newTier = newTier,
		boostLabel = if boost then boost.label else nil,
		traitName = if trait then trait.name else nil,
	}
end

local function announce(player: Player, gains: { MasteryUp })
	if #gains == 0 or not player.Parent then
		return
	end
	Net.event(REMOTE_NAME):FireClient(player, gains)

	if #gains == 1 then
		local gain = gains[1]
		local def = Plays.get(gain.playId)
		local tierDef = Mastery.tierDef(gain.newTier)
		local name = if def then def.name else "Your play"
		local tierName = if tierDef then tierDef.name else `Tier {gain.newTier}`
		local extra = if gain.traitName
			then ` Trait unlocked: {gain.traitName}.`
			elseif gain.boostLabel then ` {gain.boostLabel}.`
			else ""
		Collection.toast(player, `{name} is now {tierName}!{extra}`, "reward")
	else
		Collection.toast(player, `{#gains} plays ranked up this game! Check My Team.`, "reward")
	end
end

-- Applies one finished game to the saved data. No yields.
local function applyGame(data: Types.PlayerData, state: GameState): { MasteryUp }
	local gains: { MasteryUp } = {}
	for playId, counters in state.plays do
		local owned = data.plays[playId]
		local def = Plays.get(playId)
		if not owned or not def then
			continue
		end
		local tier = savedTier(owned)
		if tier >= Mastery.MAX_TIER then
			owned.tier = Mastery.MAX_TIER
			continue
		end
		owned.tier = tier
		local goal = Mastery.nextTask(def.type, owned)
		if not goal then
			continue
		end

		local amount = math.max(0, counters[goal.stat] or 0)
		-- Film Study doubles this game's progress. A token is only spent on a
		-- game that actually moved the task.
		local film = wholeAtLeastZero(owned.filmStudy)
		if amount > 0 and film > 0 then
			amount *= 2
			film -= 1
		end
		owned.filmStudy = if film > 0 then film else nil
		amount = math.min(amount, Mastery.MAX_PROGRESS_PER_GAME * goal.target)

		local progress = math.min(wholeAtLeastZero(owned.progress) + amount, goal.target)
		-- A second requirement (Short tier 4) must be met within one game.
		local alsoMet = true
		local alsoStat = goal.alsoStat
		if alsoStat then
			alsoMet = (counters[alsoStat] or 0) >= (goal.alsoTarget or 1)
		end

		if progress >= goal.target and alsoMet then
			owned.tier = tier + 1
			owned.progress = 0
			table.insert(gains, describeGain(def.type, playId, tier + 1))
		else
			owned.progress = progress
		end
	end
	return gains
end

local function commit(player: Player, state: GameState, won: boolean)
	games[player] = nil
	if won then
		for playId, count in state.lateTouchdowns do
			local counters = state.plays[playId]
			if counters then
				counters.clutchTouchdowns += count
			end
		end
	end

	local gains: { MasteryUp } = {}
	local saved = PlayerData.update(player, function(data: Types.PlayerData)
		gains = applyGame(data, state)
	end)
	if saved then
		announce(player, gains)
	end
end

-- Public API -------------------------------------------------------------

function MasteryService.init()
	if initialized then
		return
	end
	initialized = true
	Net.event(REMOTE_NAME)
	Players.PlayerRemoving:Connect(function(player)
		-- Leaving mid-game gives nothing.
		games[player] = nil
	end)
end

-- Starts counting a new game for `player`, dropping any unfinished one.
function MasteryService.beginGame(player: Player)
	if isPlayer(player) then
		games[player] = newGame()
	end
end

-- Drops the current game without giving anything (the player quit).
function MasteryService.abandonGame(player: Player)
	games[player] = nil
end

-- Counts one gameplay event. Events without details.playId are ignored,
-- except GameEnd, which commits the game.
function MasteryService.recordEvent(
	player: Player,
	event: Types.GameEventName,
	value: number?,
	details: Types.GameEventDetails?
)
	if not isPlayer(player) then
		return
	end
	local info: Types.GameEventDetails = if typeof(details) == "table" then details else {}

	if event == "GameEnd" then
		local state = currentGame(player)
		if state then
			commit(player, state, info.won == true)
		end
		return
	end

	local playId = info.playId
	if typeof(playId) ~= "string" or #playId == 0 or #playId > MAX_ID_LENGTH then
		return
	end
	if event ~= "PassComplete" and event ~= "Rush" and event ~= "FirstDown" and event ~= "Touchdown" then
		return
	end

	local state = currentGame(player)
	if not state then
		state = newGame()
		games[player] = state
	end
	local current = state :: GameState
	local counters = countersFor(current, playId)
	if not counters then
		return
	end

	if event == "PassComplete" then
		local yards = cleanYards(value)
		counters.completions += 1
		counters.yards += yards
		if yards >= BIG_PLAY_YARDS then
			counters.bigPlays += 1
		end
		if info.twoMinute == true then
			counters.twoMinute += 1
		end
	elseif event == "Rush" then
		local yards = cleanYards(value)
		counters.carries += 1
		counters.yards += yards
		if yards >= BIG_PLAY_YARDS then
			counters.bigPlays += 1
		end
	elseif event == "FirstDown" then
		counters.firstDowns += 1
		if info.down == 3 then
			counters.thirdDowns += 1
		end
	elseif event == "Touchdown" then
		counters.touchdowns += 1
		local quarter = info.quarter
		if finite(quarter) and (quarter :: number) >= 4 then
			current.lateTouchdowns[playId] = (current.lateTouchdowns[playId] or 0) + 1
		end
	end
end

-- Every boost the player's copy of `playId` has earned, plus its tier 5
-- trait. Empty for a play they don't own.
function MasteryService.getBoosts(player: Player, playId: string): (BoostList, Mastery.Trait?)
	if not isPlayer(player) or typeof(playId) ~= "string" then
		return {}, nil
	end
	local data = PlayerData.get(player)
	local owned = if data then data.plays[playId] else nil
	local def = Plays.get(playId)
	if not owned or not def then
		return {}, nil
	end
	local clean: Types.OwnedPlay = {
		count = owned.count,
		level = owned.level,
		xp = owned.xp,
		tier = savedTier(owned),
	}
	return Mastery.boostsFor(def.type, clean)
end

-- Studio only: adds progress to a play's current task (ignoring a second
-- requirement) and ranks it up if that finishes the task. Returns true if
-- anything changed.
function MasteryService.debugAddProgress(player: Player, playId: string, amount: number): boolean
	if not RunService:IsStudio() then
		return false
	end
	local def = Plays.get(playId)
	if not def or not finite(amount) or amount <= 0 then
		return false
	end
	local gains: { MasteryUp } = {}
	local changed = false
	PlayerData.update(player, function(data: Types.PlayerData)
		local owned = data.plays[playId]
		if not owned then
			return
		end
		local tier = savedTier(owned)
		owned.tier = tier
		local goal = Mastery.nextTask(def.type, owned)
		if not goal then
			return
		end
		changed = true
		local progress = wholeAtLeastZero(owned.progress) + math.floor(amount)
		if progress >= goal.target then
			owned.tier = tier + 1
			owned.progress = 0
			table.insert(gains, describeGain(def.type, playId, tier + 1))
		else
			owned.progress = progress
		end
	end)
	announce(player, gains)
	return changed
end

return MasteryService
