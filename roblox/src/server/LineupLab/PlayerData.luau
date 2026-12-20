--!strict
-- Saves and loads each player's Lineup Lab profile (Types.PlayerData).
--
-- How it stays safe:
--   * One DataStore key per player ("u_" .. UserId) holding
--     { data = PlayerData, lock = { jobId, at } }.
--   * Loading takes a session lock with UpdateAsync. If another server
--     holds a live lock (younger than LOCK_TTL), we retry with backoff. A
--     stale lock (a crashed server) is taken over.
--   * If the profile can't be loaded, the player plays on default data that
--     is never saved, so real progress is never overwritten. If the cause was
--     another server's lock, we keep trying in the background and swap the
--     real profile in when the lock frees up.
--   * Dirty profiles autosave every AUTOSAVE_SECONDS, every save refreshes
--     the lock, and the lock is released when the player leaves.
--   * game:BindToClose waits (up to ~25 s) for the final saves.
--   * Autosaves are spread over the interval and back off when the
--     UpdateAsync request budget runs low; a profile too big for one key
--     (~4 MB) is never written.
--   * Every load runs Sanitize.playerData, which repairs old or damaged
--     saves field by field.
--
-- API:
--   PlayerData.get(player) -> PlayerData?          live table, read only
--   PlayerData.waitFor(player, timeout?) -> PlayerData?
--   PlayerData.snapshot(player) -> PlayerData?     deep copy, safe to send
--   PlayerData.update(player, fn) -> boolean        the only way to change data
--   PlayerData.isSaveable(player) -> boolean
--   PlayerData.onLoaded(callback)                   (player, data)
--   PlayerData.onRelease(callback)                  (player, data), runs just
--                                                   before the final save
--   PlayerData.start()

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Net = require(Shared:WaitForChild("Net"))
local Sanitize = require(script.Parent:WaitForChild("Sanitize"))

type PlayerData = Types.PlayerData

local STORE_NAME = "LineupLabPlayer_v1"
local LOCK_TTL = 10 * 60 -- a lock older than this is from a dead server
local LOCK_REFRESH = 4 * 60 -- save at least this often to keep the lock live
local AUTOSAVE_SECONDS = 60
local LOAD_ATTEMPTS = 5 -- with backoff 1, 2, 4, 8 s
local SAVE_ATTEMPTS = 5
local BACKGROUND_RETRY_SECONDS = 30
local CLOSE_TIMEOUT = 25
-- Autosaves that only refresh the lock wait while the budget is this low,
-- leaving room for joins and leaves.
local AUTOSAVE_BUDGET_RESERVE = 10
-- A DataStore value can be at most 4,194,304 characters; stay under it.
local MAX_SAVE_CHARACTERS = 4_000_000

local JOB_ID = game.JobId

type Profile = {
	data: PlayerData,
	saveable: boolean,
	dirty: boolean,
	saving: boolean,
	released: boolean,
	releasing: boolean?,
	lastSaved: number,
}

local PlayerData = {}

local store: DataStore? = nil
local profiles: { [Player]: Profile } = {}
local loading: { [Player]: boolean } = {}
local loadedCallbacks: { (Player, PlayerData) -> () } = {}
local releaseCallbacks: { (Player, PlayerData) -> () } = {}
local pendingSaves = 0
local started = false
local closing = false

-- Helpers ----------------------------------------------------------------

local function deepCopy<T>(value: T): T
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value :: any do
		copy[deepCopy(k)] = deepCopy(v)
	end
	return copy :: any
end

local function defaultData(): PlayerData
	return Sanitize.defaultData()
end

local function reconcile(stored: any): PlayerData
	return Sanitize.playerData(stored)
end

local function toast(player: Player, text: string, kind: string)
	if player.Parent then
		Net.event(Net.EVENTS.Toast):FireClient(player, text, kind)
	end
end

local function pushProfile(player: Player, profile: Profile)
	if player.Parent then
		Net.event(Net.EVENTS.ProfileChanged):FireClient(player, deepCopy(profile.data))
	end
end

local function key(player: Player): string
	return `u_{player.UserId}`
end

-- Runs a DataStore call with pcall and exponential backoff.
local function withRetries(label: string, attempts: number, fn: () -> any): (boolean, any)
	local delaySeconds = 1
	local lastError: any = nil
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastError = result
		warn(`[PlayerData] {label} failed (attempt {attempt}/{attempts}): {result}`)
		if attempt < attempts then
			task.wait(delaySeconds)
			delaySeconds = math.min(delaySeconds * 2, 16)
		end
	end
	return false, lastError
end

local function runCallbacks(list: { (Player, PlayerData) -> () }, player: Player, data: PlayerData, label: string)
	for _, callback in list do
		local ok, err = pcall(callback, player, data)
		if not ok then
			warn(`[PlayerData] {label} callback errored: {err}`)
		end
	end
end

-- Loading ----------------------------------------------------------------

type LoadOutcome = "ok" | "locked" | "error"

-- One attempt to take the lock and read the data.
local function tryAcquire(player: Player): (LoadOutcome, PlayerData?)
	local activeStore = store
	if not activeStore then
		return "error", nil
	end
	local outcome: LoadOutcome = "error"
	local loaded: any = nil
	local ok = withRetries(`load {key(player)}`, 3, function()
		activeStore:UpdateAsync(key(player), function(old: any): any
			if old ~= nil and typeof(old) ~= "table" then
				-- Not something we wrote. Leave it alone rather than overwrite.
				outcome = "error"
				return nil
			end
			local lock = old and old.lock
			if typeof(lock) == "table" and lock.jobId ~= JOB_ID and os.time() - (tonumber(lock.at) or 0) < LOCK_TTL then
				outcome = "locked"
				return nil
			end
			local record = old or {}
			record.lock = { jobId = JOB_ID, at = os.time() }
			loaded = record.data
			outcome = "ok"
			return record
		end)
		return nil
	end)
	if not ok then
		return "error", nil
	end
	if outcome == "ok" then
		return "ok", reconcile(loaded)
	end
	return outcome, nil
end

local function load(player: Player): (LoadOutcome, PlayerData?)
	local delaySeconds = 1
	local last: LoadOutcome = "error"
	for attempt = 1, LOAD_ATTEMPTS do
		local outcome, data = tryAcquire(player)
		if outcome == "ok" then
			return outcome, data
		end
		last = outcome
		if outcome == "error" and not store then
			break
		end
		if attempt < LOAD_ATTEMPTS and player.Parent then
			task.wait(delaySeconds)
			delaySeconds *= 2
		end
		if not player.Parent then
			break
		end
	end
	return last, nil
end

-- Saving -----------------------------------------------------------------

-- Saves the profile. With `release`, also clears the session lock.
local function save(player: Player, profile: Profile, release: boolean): boolean
	local activeStore = store
	if not profile.saveable or not activeStore then
		return false
	end
	while profile.saving do
		task.wait(0.1)
	end
	if profile.released then
		return false
	end
	profile.saving = true
	pendingSaves += 1

	local snapshot = deepCopy(profile.data)
	local wasDirty = profile.dirty

	local okEncode, encoded = pcall(HttpService.JSONEncode, HttpService, snapshot)
	if not okEncode or #encoded > MAX_SAVE_CHARACTERS then
		-- Writing would fail. Keep the data in memory and keep it dirty.
		local reason = if okEncode then `{#encoded} characters` else `can't be encoded: {encoded}`
		warn(`[PlayerData] not saving {key(player)}: profile {reason}`)
		profile.saving = false
		pendingSaves -= 1
		return false
	end

	profile.dirty = false
	local stolen = false

	local ok = withRetries(`save {key(player)}`, SAVE_ATTEMPTS, function()
		activeStore:UpdateAsync(key(player), function(old: any): any
			-- This server took the lock when it loaded the profile and only
			-- clears it on the final save, so a missing or foreign lock means
			-- another server has (or had) this profile.
			local lock = if typeof(old) == "table" then old.lock else nil
			if typeof(lock) ~= "table" or lock.jobId ~= JOB_ID then
				stolen = true
				return nil
			end
			stolen = false
			return {
				data = snapshot,
				lock = if release then nil else { jobId = JOB_ID, at = os.time() },
			}
		end)
		return nil
	end)

	if ok and not stolen then
		profile.lastSaved = os.clock()
		if release then
			profile.released = true
		end
	else
		profile.dirty = profile.dirty or wasDirty
	end

	if stolen then
		-- Another server took this profile over. Stop saving here so the two
		-- servers can't overwrite each other, and send the player back.
		warn(`[PlayerData] lock for {key(player)} was taken by another server`)
		profile.saveable = false
		if player.Parent then
			player:Kick("Your Lineup Lab progress was opened on another server. Please rejoin.")
		end
	end

	profile.saving = false
	pendingSaves -= 1
	return ok and not stolen
end

local function release(player: Player)
	local profile = profiles[player]
	if not profile or profile.releasing then
		return
	end
	profile.releasing = true
	runCallbacks(releaseCallbacks, player, profile.data, "release")
	if profile.saveable then
		save(player, profile, true)
	end
	profiles[player] = nil
end

-- Player lifecycle -------------------------------------------------------

local function finishLoad(player: Player, profile: Profile)
	profiles[player] = profile
	runCallbacks(loadedCallbacks, player, profile.data, "loaded")
	pushProfile(player, profile)
end

-- Keeps trying to take a lock another server holds, then swaps the real
-- profile in for the temporary one.
local function retryInBackground(player: Player)
	task.spawn(function()
		while player.Parent and not closing do
			task.wait(BACKGROUND_RETRY_SECONDS)
			if not player.Parent or closing then
				return
			end
			local outcome, data = tryAcquire(player)
			if outcome == "ok" and data then
				if not player.Parent or closing then
					-- They left while we were taking the lock: give it back.
					local temp: Profile = {
						data = data,
						saveable = true,
						dirty = false,
						saving = false,
						released = false,
						lastSaved = os.clock(),
					}
					save(player, temp, true)
					return
				end
				local profile: Profile = {
					data = data,
					saveable = true,
					dirty = false,
					saving = false,
					released = false,
					lastSaved = os.clock(),
				}
				finishLoad(player, profile)
				toast(player, "Your saved progress has loaded.", "success")
				return
			elseif outcome == "error" then
				return
			end
		end
	end)
end

local function onPlayerAdded(player: Player)
	if profiles[player] or loading[player] then
		return
	end
	loading[player] = true
	local outcome, data = load(player)
	loading[player] = nil

	if outcome == "ok" and data then
		local profile: Profile = {
			data = data,
			saveable = true,
			dirty = false,
			saving = false,
			released = false,
			lastSaved = os.clock(),
		}
		if not player.Parent or closing then
			-- They left (or the server is closing) during the load: release
			-- the lock we just took.
			save(player, profile, true)
			return
		end
		finishLoad(player, profile)
		return
	end

	if not player.Parent then
		return
	end

	-- Couldn't load: play on default data that is never saved.
	local profile: Profile = {
		data = defaultData(),
		saveable = false,
		dirty = false,
		saving = false,
		released = false,
		lastSaved = os.clock(),
	}
	finishLoad(player, profile)
	if outcome == "locked" then
		toast(
			player,
			"Your progress is still saving from another server. We'll load it shortly; until then nothing here saves.",
			"error"
		)
		retryInBackground(player)
	else
		toast(
			player,
			"We couldn't load your saved progress, so nothing you do now will save. Rejoin to try again.",
			"error"
		)
	end
end

local function onPlayerRemoving(player: Player)
	-- If still loading, onPlayerAdded sees the player has gone and releases.
	task.spawn(release, player)
end

-- Public API -------------------------------------------------------------

function PlayerData.get(player: Player): PlayerData?
	local profile = profiles[player]
	return if profile then profile.data else nil
end

function PlayerData.waitFor(player: Player, timeout: number?): PlayerData?
	local limit = timeout or 30
	local startedAt = os.clock()
	while not profiles[player] do
		if not player.Parent or os.clock() - startedAt >= limit then
			return nil
		end
		task.wait(0.1)
	end
	local profile = profiles[player]
	return if profile then profile.data else nil
end

function PlayerData.snapshot(player: Player): PlayerData?
	local profile = profiles[player]
	return if profile then deepCopy(profile.data) else nil
end

function PlayerData.isSaveable(player: Player): boolean
	local profile = profiles[player]
	return profile ~= nil and profile.saveable
end

-- Changes the profile, marks it for saving and sends the player a copy.
-- `fn` must not yield. Returns false if the profile isn't loaded or `fn`
-- errored (the profile is still marked dirty in that case, since `fn` may
-- have changed part of it).
function PlayerData.update(player: Player, fn: (PlayerData) -> ()): boolean
	local profile = profiles[player]
	if not profile or profile.released then
		return false
	end
	local ok, err = pcall(fn, profile.data)
	profile.dirty = true
	if not ok then
		warn(`[PlayerData] update for {key(player)} errored: {err}`)
	end
	pushProfile(player, profile)
	return ok
end

function PlayerData.onLoaded(callback: (Player, PlayerData) -> ())
	table.insert(loadedCallbacks, callback)
	for player, profile in profiles do
		task.spawn(function()
			local ok, err = pcall(callback, player, profile.data)
			if not ok then
				warn(`[PlayerData] loaded callback errored: {err}`)
			end
		end)
	end
end

function PlayerData.onRelease(callback: (Player, PlayerData) -> ())
	table.insert(releaseCallbacks, callback)
end

function PlayerData.start()
	if started then
		return
	end
	started = true

	local ok, result = pcall(DataStoreService.GetDataStore, DataStoreService, STORE_NAME)
	if ok then
		store = result
	else
		warn(`[PlayerData] DataStore unavailable, progress won't save: {result}`)
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	-- Autosave dirty profiles, and refresh every lock before it goes stale.
	-- Saves are spread across the interval so a full server doesn't burst,
	-- and wait a round when the UpdateAsync budget is nearly spent (unless
	-- the lock itself is getting old).
	local function budget(): number
		local okBudget, value = pcall(
			DataStoreService.GetRequestBudgetForRequestType,
			DataStoreService,
			Enum.DataStoreRequestType.UpdateAsync
		)
		return if okBudget and typeof(value) == "number" then value else math.huge
	end

	task.spawn(function()
		while not closing do
			task.wait(AUTOSAVE_SECONDS)
			local due: { Player } = {}
			for player, profile in profiles do
				if
					profile.saveable
					and not profile.released
					and (profile.dirty or os.clock() - profile.lastSaved >= LOCK_REFRESH)
				then
					table.insert(due, player)
				end
			end
			local gap = math.min(1, (AUTOSAVE_SECONDS * 0.5) / math.max(1, #due))
			for _, player in due do
				if closing then
					break
				end
				local profile = profiles[player]
				if profile and profile.saveable and not profile.released then
					local urgent = os.clock() - profile.lastSaved >= LOCK_TTL / 2
					if urgent or budget() > AUTOSAVE_BUDGET_RESERVE then
						task.spawn(save, player, profile, false)
					end
				end
				task.wait(gap)
			end
		end
	end)

	game:BindToClose(function()
		closing = true
		for player in profiles do
			task.spawn(release, player)
		end
		local startedAt = os.clock()
		-- Give the spawned releases a moment to register as pending saves.
		task.wait(0.1)
		while
			(pendingSaves > 0 or next(profiles) ~= nil or next(loading) ~= nil)
			and os.clock() - startedAt < CLOSE_TIMEOUT
		do
			task.wait(0.25)
		end
	end)
end

return PlayerData
