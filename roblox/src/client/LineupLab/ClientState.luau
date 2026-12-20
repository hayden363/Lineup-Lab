--!strict
-- The client's copy of its own profile, kept in sync by the server, plus
-- thin wrappers around each remote. Screens read from here and subscribe to
-- changes; they never change the profile themselves.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LineupLab = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(LineupLab:WaitForChild("Types"))
local Net = require(LineupLab:WaitForChild("Net"))

local ClientState = {}

local profile: Types.Profile? = nil
local listeners: { [number]: (Types.Profile) -> () } = {}
local nextListenerId = 0

local function notify()
	local current = profile
	if not current then
		return
	end
	for _, listener in listeners do
		task.spawn(listener, current)
	end
end

function ClientState.get(): Types.Profile?
	return profile
end

-- Calls `listener` now (if the profile has loaded) and on every change.
-- Returns a function that unsubscribes.
function ClientState.subscribe(listener: (Types.Profile) -> ()): () -> ()
	nextListenerId += 1
	local id = nextListenerId
	listeners[id] = listener
	if profile then
		task.spawn(listener, profile)
	end
	return function()
		listeners[id] = nil
	end
end

local function call(name: string, ...: any): any
	local ok, result = pcall(Net.func(name).InvokeServer, Net.func(name), ...)
	if not ok then
		warn(`[LineupLab] {name} failed: {result}`)
		return { ok = false, error = "Couldn't reach the server. Try again." }
	end
	return result
end

function ClientState.openPack(packId: string): Types.PackResult
	return call(Net.FUNCTIONS.OpenPack, packId)
end

function ClientState.buyPack(packId: string): Types.PackResult
	return call(Net.FUNCTIONS.BuyPack, packId)
end

function ClientState.savePlaybook(playIds: { string }): { ok: boolean, problems: { string }? }
	return call(Net.FUNCTIONS.SavePlaybook, playIds)
end

function ClientState.chooseReward(choiceId: string, playId: string): { ok: boolean, error: string? }
	return call(Net.FUNCTIONS.ChooseReward, choiceId, playId)
end

function ClientState.startChallenge(challengeId: string): { ok: boolean, error: string?, scenario: Types.Scenario? }
	return call(Net.FUNCTIONS.StartChallenge, challengeId)
end

function ClientState.abandonChallenge(): { ok: boolean }
	return call(Net.FUNCTIONS.AbandonChallenge)
end

function ClientState.startGauntlet(): { ok: boolean, error: string? }
	return call(Net.FUNCTIONS.StartGauntlet)
end

function ClientState.requestMode(mode: "Season" | "Versus", friendUserId: number?): { ok: boolean, error: string? }
	return call(Net.FUNCTIONS.RequestMode, mode, friendUserId)
end

function ClientState.openHeroPack(packId: string): Types.HeroPackResult
	return call(Net.FUNCTIONS.OpenHeroPack, packId)
end

function ClientState.setHeroLineup(role: string, heroId: string?): { ok: boolean, error: string? }
	return call(Net.FUNCTIONS.SetHeroLineup, role, heroId)
end

-- Server pushes: challenge results and small notifications.
function ClientState.onChallengeResult(handler: (Types.ChallengeResult) -> ()): RBXScriptConnection
	return Net.event(Net.EVENTS.ChallengeResult).OnClientEvent:Connect(handler)
end

function ClientState.onToast(handler: (string, string?) -> ()): RBXScriptConnection
	return Net.event(Net.EVENTS.Toast).OnClientEvent:Connect(handler)
end

-- Heroes whose rating went up (after a game, new challenge stars ...).
function ClientState.onHeroUp(handler: ({ Types.HeroUp }) -> ()): RBXScriptConnection
	return Net.event(Net.EVENTS.HeroUp).OnClientEvent:Connect(handler)
end

-- A hero pack was earned: (packId, reason), e.g. ("hero_first", "FirstWin").
function ClientState.onHeroPackEarned(handler: (string, string?) -> ()): RBXScriptConnection
	return Net.event(Net.EVENTS.HeroPackEarned).OnClientEvent:Connect(handler)
end

function ClientState.start()
	Net.event(Net.EVENTS.ProfileChanged).OnClientEvent:Connect(function(newProfile: Types.Profile)
		profile = newProfile
		notify()
	end)
	task.spawn(function()
		local loaded = call(Net.FUNCTIONS.GetProfile)
		if typeof(loaded) == "table" and loaded.version ~= nil and not profile then
			profile = loaded
			notify()
		end
	end)
end

return ClientState
