--!strict
-- Remembers which players have seen the full intro, so returning players get
-- the short "WelcomeBack" version instead.
--
-- Each player gets two attributes the client reads:
--   IntroReady  true once the server has checked
--   IntroSeen   true if they've seen the full intro before
--
-- If the DataStore can't be reached (for example in Studio without API
-- access), the player simply sees the full intro again. Nothing else in the
-- game depends on this data.

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")

local CutsceneService = require(script.Parent.CutsceneService)

local STORE_NAME = "LineupLabIntro_v1"
local LOAD_ATTEMPTS = 2 -- the player is waiting, so give up quickly
local SAVE_ATTEMPTS = 4

local store: DataStore? = nil
do
	local ok, result = pcall(DataStoreService.GetDataStore, DataStoreService, STORE_NAME)
	if ok then
		store = result
	else
		warn(`[Intro] DataStore unavailable: {result}`)
	end
end

local savedThisSession: { [Player]: boolean } = {}
local pendingSaves = 0

local function key(player: Player): string
	return `u_{player.UserId}`
end

local function withRetries<T>(label: string, attempts: number, fn: () -> T): (boolean, T?)
	local delaySeconds = 1
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		if attempt == attempts then
			warn(`[Intro] {label} failed after {attempts} tries: {result}`)
		else
			task.wait(delaySeconds)
			delaySeconds *= 2
		end
	end
	return false, nil
end

local function load(player: Player)
	local seen = false
	local activeStore = store
	if activeStore then
		local ok, data = withRetries("load", LOAD_ATTEMPTS, function()
			return activeStore:GetAsync(key(player))
		end)
		if ok and typeof(data) == "table" and (data :: any).seen == true then
			seen = true
		end
	end
	if player.Parent then
		player:SetAttribute("IntroSeen", seen)
		player:SetAttribute("IntroReady", true)
	end
end

local function markSeen(player: Player)
	if savedThisSession[player] or player:GetAttribute("IntroSeen") == true then
		return
	end
	savedThisSession[player] = true
	player:SetAttribute("IntroSeen", true)

	local activeStore = store
	if not activeStore then
		return
	end
	pendingSaves += 1
	task.spawn(function()
		withRetries("save", SAVE_ATTEMPTS, function()
			return activeStore:UpdateAsync(key(player), function(old)
				local data = if typeof(old) == "table" then old else {}
				data.seen = true
				data.firstSeenAt = data.firstSeenAt or os.time()
				return data
			end)
		end)
		pendingSaves -= 1
	end)
end

CutsceneService.collectMarkers()
CutsceneService.watchStadiumMarkers()

-- The client says "I finished or skipped the intro". It carries no data and
-- only ever sets one flag once, so a spammed or forged call can't do harm.
CutsceneService.remote("IntroFinished").OnServerEvent:Connect(function(player)
	markSeen(player)
end)
CutsceneService.remote("PlayCutscene") -- created up front so clients can listen

Players.PlayerAdded:Connect(load)
for _, player in Players:GetPlayers() do
	task.spawn(load, player)
end

Players.PlayerRemoving:Connect(function(player)
	savedThisSession[player] = nil
end)

-- Give saves that are still running a chance to finish when the server closes.
game:BindToClose(function()
	local started = os.clock()
	while pendingSaves > 0 and os.clock() - started < 25 do
		task.wait(0.2)
	end
end)
