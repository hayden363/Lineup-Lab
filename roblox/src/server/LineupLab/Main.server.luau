--!strict
-- Lineup Lab server bootstrap: creates the remotes, loads profiles, gives
-- the Rookie Playbook pack, and answers every client request.
--
-- Wiring the existing game in (server scripts):
--
--   Option A, require the modules directly (recommended):
--     local LL = game:GetService("ServerScriptService").Server.LineupLab
--     local Collection = require(LL.Collection)
--     Collection.grantDailyDrive(player)       -- when the Daily Drive is finished
--     Collection.setInGame(player, true)       -- when a match starts (locks the playbook)
--     local plays = Collection.getPlaybook(player)  -- read at match start
--     Collection.setInGame(player, false)      -- when the match ends (applies a pending playbook)
--     require(LL.GameModes).onSeason = function(player) ... end   -- real match start
--     require(LL.GameModes).onVersus = function(player, friend) ... end
--
--   Option B, BindableFunctions (for scripts that can't require these
--   modules). They live in ServerStorage.LineupLabAPI:
--     ServerStorage.LineupLabAPI.GrantDailyDrive:Invoke(player) -> boolean
--     ServerStorage.LineupLabAPI.SetInGame:Invoke(player, inGame)
--     ServerStorage.LineupLabAPI.GetPlaybook:Invoke(player) -> { playId }
--     ServerStorage.LineupLabAPI.GrantCoins:Invoke(player, amount)
--     ServerStorage.LineupLabAPI.GrantPack:Invoke(player, packId, count?)
--     ServerStorage.LineupLabAPI.GrantHeroPack:Invoke(player, packId, count?)
--   GetPlayBoosts now returns Play Mastery and hero lineup boosts together
--   (each stat capped at Heroes.STAT_CAP). Heroes level up from the same
--   gameplay events; pass details.receiverRole ("WR", "TE" or "RB") on
--   PassComplete and Touchdown if the game knows who caught it.
--
-- Gameplay events (Challenges and Play Mastery):
--   Report EVERY gameplay event to ChallengeService.recordEvent(player,
--   event, value, details), in every mode, not just during a challenge. It
--   counts the event for an active challenge and forwards it to
--   MasteryService (Play Mastery, the card upgrade system). Don't also call
--   MasteryService.recordEvent yourself, or events are counted twice.
--   With each play's events send:
--     details.playId     the play card that was called (needed for Mastery)
--     details.playType   "Deep" | "Medium" | "Short" | "Run"
--     details.down       1 to 4, the down the play started on
--     details.quarter    1 to 4 (5 for overtime)
--     details.twoMinute  true inside the last two minutes of a half
--   and "GameEnd" with details.won when the game is over (that commits
--   Mastery progress; an unfinished game gives nothing).
--
--   local ChallengeService = require(LL.ChallengeService)
--   local MasteryService = require(LL.MasteryService)
--   MasteryService.beginGame(player)            -- at kickoff (challenges do it for you)
--   ChallengeService.recordEvent(player, "PassComplete", 23,
--       { playId = id, playType = "Medium", down = 3, quarter = 2, twoMinute = false })
--   local boosts, trait = MasteryService.getBoosts(player, playId)  -- when a play is called
--       -- each boost: { stat, amount, situational? }; multiply that stat by
--       -- (1 + amount), only on 3rd down / in the red zone when situational
--       -- is "ThirdDown" / "RedZone". trait (tier 5): { id, name, description }.
--   ChallengeService.recordEvent(player, "GameEnd", nil, { won = true, margin = 7 })
--   MasteryService.abandonGame(player)          -- if the player quits a game
--   Challenges: read ChallengeService.getActive(player) -> (challengeId?, scenario?)
--   at match start and call ChallengeService.finish(player, won) when the
--   drive, half or game is over (Option B: .GetActiveChallenge:Invoke(player)
--   -> { challengeId, scenario } and .FinishChallenge:Invoke(player, won)).
--   Option B: ServerStorage.LineupLabAPI.RecordGameEvent:Invoke(player, event, value, details),
--     .BeginGame:Invoke(player) (SetInGame(player, true) also does this) and
--     .GetPlayBoosts:Invoke(player, playId) -> { boosts = {...}, trait = trait? }
--   The client hears every tier gained on the "MasteryUp" RemoteEvent.
--   See docs/DESIGN.md and Shared.LineupLab.Mastery.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Net = require(Shared:WaitForChild("Net"))
local PlaybookRules = require(Shared:WaitForChild("PlaybookRules"))
local Plays = require(Shared:WaitForChild("Plays"))

Net.createAll()

-- Chapters registers the signature plays, so load it before any profile.
do
	local chapters = Shared:FindFirstChild("Chapters")
	if chapters and chapters:IsA("ModuleScript") then
		local ok, err = pcall(require, chapters)
		if not ok then
			warn(`[LineupLab] Chapters failed to load: {err}`)
		end
	else
		warn("[LineupLab] Chapters module not found; signature plays are unavailable")
	end
end

local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Collection = require(script.Parent:WaitForChild("Collection"))
local GameModes = require(script.Parent:WaitForChild("GameModes"))

type ChallengeServiceModule = {
	init: (() -> ())?,
	recordEvent: (player: Player, event: any, value: number?, details: any) -> (),
	start: (player: Player, challengeId: string) -> any,
	abandon: (player: Player) -> any,
	startGauntlet: (player: Player) -> any,
	finish: (player: Player, won: boolean?) -> any,
	getActive: (player: Player) -> (string?, any),
}

local ChallengeService: ChallengeServiceModule? = nil
do
	local moduleScript = script.Parent:FindFirstChild("ChallengeService")
	if moduleScript and moduleScript:IsA("ModuleScript") then
		local ok, result = pcall(require, moduleScript)
		if ok and typeof(result) == "table" then
			ChallengeService = result :: any
		else
			warn(`[LineupLab] ChallengeService failed to load: {result}`)
		end
	end
end

type MasteryServiceModule = {
	init: () -> (),
	beginGame: (player: Player) -> (),
	abandonGame: (player: Player) -> (),
	recordEvent: (player: Player, event: any, value: number?, details: any) -> (),
	getBoosts: (player: Player, playId: string) -> (any, any),
}

local MasteryService: MasteryServiceModule? = nil
do
	local moduleScript = script.Parent:FindFirstChild("MasteryService")
	if moduleScript and moduleScript:IsA("ModuleScript") then
		local ok, result = pcall(require, moduleScript)
		if ok and typeof(result) == "table" then
			MasteryService = result :: any
		else
			warn(`[LineupLab] MasteryService failed to load: {result}`)
		end
	else
		warn("[LineupLab] MasteryService module not found; Play Mastery is off")
	end
end

type HeroServiceModule = {
	init: () -> (),
	beginGame: (player: Player) -> (),
	openPack: (player: Player, packId: string) -> any,
	setLineup: (player: Player, role: any, heroId: any) -> any,
	grantPack: (player: Player, packId: string, count: number?) -> (),
	getBoosts: (player: Player, playType: any) -> any,
	combine: (mastery: any, heroes: any) -> any,
}

local HeroService: HeroServiceModule? = nil
do
	local moduleScript = script.Parent:FindFirstChild("HeroService")
	if moduleScript and moduleScript:IsA("ModuleScript") then
		local ok, result = pcall(require, moduleScript)
		if ok and typeof(result) == "table" then
			HeroService = result :: any
		else
			warn(`[LineupLab] HeroService failed to load: {result}`)
		end
	else
		warn("[LineupLab] HeroService module not found; Heroes are off")
	end
end

local HEROES_MISSING = "Heroes aren't available right now. Try again later."
local CHALLENGES_MISSING = "Challenges aren't available right now. Try again later."
local GENERIC_ERROR = "Something went wrong. Try again."
local MIN_INTERVAL = 0.25
local MAX_ID_LENGTH = 40
local MAX_CHOICE_ID_LENGTH = 64

-- Validation -------------------------------------------------------------

local function isId(value: any, maxLength: number?): boolean
	return typeof(value) == "string"
		and #value > 0
		and #value <= (maxLength or MAX_ID_LENGTH)
		and utf8.len(value) ~= nil
end

-- A plain array of short strings, at most MAX_SIZE entries.
local function isPlayIdList(value: any): boolean
	if typeof(value) ~= "table" then
		return false
	end
	local count = 0
	for k, v in value do
		count += 1
		if count > PlaybookRules.MAX_SIZE then
			return false
		end
		if typeof(k) ~= "number" or k % 1 ~= 0 or k < 1 or not isId(v) then
			return false
		end
	end
	return count == #value
end

local function isUserId(value: any): boolean
	return typeof(value) == "number" and value == value and value % 1 == 0 and value > 0 and value < 2 ^ 53
end

-- Remotes ----------------------------------------------------------------

local lastCall: { [Player]: { [string]: number } } = {}

Players.PlayerRemoving:Connect(function(player)
	lastCall[player] = nil
end)

local function rateLimited(player: Player, name: string): boolean
	local now = os.clock()
	local calls = lastCall[player]
	if not calls then
		calls = {}
		lastCall[player] = calls
	end
	local last = calls[name]
	if last and now - last < MIN_INTERVAL then
		return true
	end
	calls[name] = now
	return false
end

-- Wraps a handler with the rate limit and pcall, so a bug answers with an
-- error table instead of erroring on the client.
local function handle(name: string, handler: (Player, ...any) -> any)
	Net.func(name).OnServerInvoke = function(player: Player, ...: any): any
		if rateLimited(player, name) then
			return { ok = false, error = "Slow down a little and try again." }
		end
		local ok, result = pcall(handler, player, ...)
		if not ok then
			warn(`[LineupLab] {name} from {player.UserId} errored: {result}`)
			return { ok = false, error = GENERIC_ERROR }
		end
		return result
	end
end

local function badRequest(): { ok: boolean, error: string }
	return { ok = false, error = "That didn't look right. Try again." }
end

handle(Net.FUNCTIONS.GetProfile, function(player)
	PlayerData.waitFor(player, 20)
	local snapshot = PlayerData.snapshot(player)
	if not snapshot then
		return { ok = false, error = "Your profile is still loading." }
	end
	return snapshot
end)

handle(Net.FUNCTIONS.OpenPack, function(player, packId: any)
	if not isId(packId) then
		return badRequest()
	end
	return Collection.openPack(player, packId)
end)

handle(Net.FUNCTIONS.OpenHeroPack, function(player, packId: any)
	if not isId(packId) then
		return badRequest()
	end
	local heroes = HeroService
	if not heroes then
		return { ok = false, error = HEROES_MISSING }
	end
	return heroes.openPack(player, packId)
end)

handle(Net.FUNCTIONS.SetHeroLineup, function(player, role: any, heroId: any)
	if not isId(role) or (heroId ~= nil and not isId(heroId)) then
		return badRequest()
	end
	local heroes = HeroService
	if not heroes then
		return { ok = false, error = HEROES_MISSING }
	end
	return heroes.setLineup(player, role, heroId)
end)

handle(Net.FUNCTIONS.BuyPack, function(player, packId: any)
	if not isId(packId) then
		return badRequest()
	end
	return Collection.buyPack(player, packId)
end)

handle(Net.FUNCTIONS.SavePlaybook, function(player, playIds: any)
	if not isPlayIdList(playIds) then
		return { ok = false, problems = { `A playbook is a list of up to {PlaybookRules.MAX_SIZE} plays.` } }
	end
	return Collection.savePlaybook(player, playIds)
end)

handle(Net.FUNCTIONS.ChooseReward, function(player, choiceId: any, playId: any)
	if not isId(choiceId, MAX_CHOICE_ID_LENGTH) or not isId(playId) then
		return badRequest()
	end
	return Collection.choose(player, choiceId, playId)
end)

handle(Net.FUNCTIONS.RequestMode, function(player, mode: any, friendUserId: any)
	if mode ~= "Season" and mode ~= "Versus" then
		return badRequest()
	end
	if friendUserId ~= nil and not isUserId(friendUserId) then
		return badRequest()
	end
	return GameModes.request(player, mode, friendUserId)
end)

handle(Net.FUNCTIONS.StartChallenge, function(player, challengeId: any)
	if not isId(challengeId, MAX_CHOICE_ID_LENGTH) then
		return badRequest()
	end
	local service = ChallengeService
	if not service then
		return { ok = false, error = CHALLENGES_MISSING }
	end
	return service.start(player, challengeId)
end)

handle(Net.FUNCTIONS.AbandonChallenge, function(player)
	local service = ChallengeService
	if not service then
		return { ok = false, error = CHALLENGES_MISSING }
	end
	return service.abandon(player)
end)

handle(Net.FUNCTIONS.StartGauntlet, function(player)
	local service = ChallengeService
	if not service then
		return { ok = false, error = CHALLENGES_MISSING }
	end
	return service.startGauntlet(player)
end)

-- Server API for the existing game (Option B above) ---------------------

do
	local api = ServerStorage:FindFirstChild("LineupLabAPI")
	if not api then
		api = Instance.new("Folder")
		api.Name = "LineupLabAPI"
		api.Parent = ServerStorage
	end
	local apiFolder = api :: Instance

	local function bind(name: string, fn: (...any) -> any)
		local existing = apiFolder:FindFirstChild(name)
		local bindable: BindableFunction = if existing and existing:IsA("BindableFunction")
			then existing
			else Instance.new("BindableFunction")
		bindable.Name = name
		bindable.OnInvoke = fn
		bindable.Parent = apiFolder
	end

	local function isPlayer(value: any): boolean
		return typeof(value) == "Instance" and value:IsA("Player")
	end

	bind("GrantDailyDrive", function(player: any): boolean
		return isPlayer(player) and Collection.grantDailyDrive(player)
	end)
	bind("SetInGame", function(player: any, inGame: any)
		if isPlayer(player) then
			Collection.setInGame(player, inGame == true)
			local mastery = MasteryService
			if inGame == true and mastery then
				mastery.beginGame(player)
			end
			local heroes = HeroService
			if inGame == true and heroes then
				heroes.beginGame(player)
			end
		end
	end)
	bind("BeginGame", function(player: any)
		local mastery = MasteryService
		if isPlayer(player) and mastery then
			mastery.beginGame(player)
		end
		local heroes = HeroService
		if isPlayer(player) and heroes then
			heroes.beginGame(player)
		end
	end)
	bind("RecordGameEvent", function(player: any, event: any, value: any, details: any)
		if not isPlayer(player) or typeof(event) ~= "string" then
			return
		end
		local amount: number? = if typeof(value) == "number" then value else nil
		local info = if typeof(details) == "table" then details else nil
		local challenges = ChallengeService
		local mastery = MasteryService
		if challenges then
			-- forwards to MasteryService and HeroService itself
			challenges.recordEvent(player, event, amount, info)
		else
			if mastery then
				mastery.recordEvent(player, event, amount, info)
			end
			local heroes = HeroService :: any
			if heroes and heroes.recordEvent then
				heroes.recordEvent(player, event, amount, info)
			end
		end
	end)
	bind("GetActiveChallenge", function(player: any): { challengeId: string?, scenario: any }
		local challenges = ChallengeService
		if not isPlayer(player) or not challenges then
			return { challengeId = nil, scenario = nil }
		end
		local challengeId, scenario = challenges.getActive(player)
		return { challengeId = challengeId, scenario = scenario }
	end)
	bind("FinishChallenge", function(player: any, won: any): any
		local challenges = ChallengeService
		if not isPlayer(player) or not challenges then
			return nil
		end
		return challenges.finish(player, if typeof(won) == "boolean" then won else nil)
	end)
	-- Play Mastery boosts plus the hero lineup's, each stat capped at
	-- Heroes.STAT_CAP. heroBoosts lists the hero part on its own.
	bind("GetPlayBoosts", function(player: any, playId: any): { boosts: any, trait: any, heroBoosts: any }
		if not isPlayer(player) or typeof(playId) ~= "string" then
			return { boosts = {}, trait = nil, heroBoosts = {} }
		end
		local boosts, trait = {}, nil
		local mastery = MasteryService
		if mastery then
			boosts, trait = mastery.getBoosts(player, playId)
		end
		local heroes = HeroService
		local def = Plays.get(playId)
		if heroes and def then
			local heroBoosts = heroes.getBoosts(player, def.type)
			return { boosts = heroes.combine(boosts, heroBoosts), trait = trait, heroBoosts = heroBoosts }
		end
		return { boosts = boosts, trait = trait, heroBoosts = {} }
	end)
	bind("GrantHeroPack", function(player: any, packId: any, count: any)
		local heroes = HeroService
		if isPlayer(player) and typeof(packId) == "string" and heroes then
			heroes.grantPack(player, packId, if typeof(count) == "number" then count else nil)
		end
	end)
	bind("GetPlaybook", function(player: any): { string }
		return if isPlayer(player) then Collection.getPlaybook(player) else {}
	end)
	bind("GrantCoins", function(player: any, amount: any)
		if isPlayer(player) and typeof(amount) == "number" then
			Collection.grantCoins(player, amount)
		end
	end)
	bind("GrantPack", function(player: any, packId: any, count: any)
		if isPlayer(player) and typeof(packId) == "string" then
			Collection.grantPack(player, packId, if typeof(count) == "number" then count else nil)
		end
	end)
end

-- Start ------------------------------------------------------------------

PlayerData.onLoaded(function(player)
	Collection.grantStarter(player)
end)

if MasteryService then
	local ok, err = pcall(MasteryService.init)
	if not ok then
		warn(`[LineupLab] MasteryService.init errored: {err}`)
	end
end

if HeroService then
	local ok, err = pcall(HeroService.init)
	if not ok then
		warn(`[LineupLab] HeroService.init errored: {err}`)
	end
end

if ChallengeService and ChallengeService.init then
	local ok, err = pcall(ChallengeService.init)
	if not ok then
		warn(`[LineupLab] ChallengeService.init errored: {err}`)
	end
end

PlayerData.start()
