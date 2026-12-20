--!strict
-- Names of every remote the Lineup Lab systems use, in one place.
-- The server creates them in ReplicatedStorage.LineupLabRemotes; the client
-- waits for them. Clients can only ask; the server decides everything.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

-- RemoteFunctions (client asks, server answers)
Net.FUNCTIONS = {
	GetProfile = "GetProfile", -- () -> Profile
	OpenPack = "OpenPack", -- (packId) -> PackResult, opens an owned pack
	BuyPack = "BuyPack", -- (packId) -> PackResult, spends coins then opens
	SavePlaybook = "SavePlaybook", -- ({playId}) -> { ok, problems }
	ChooseReward = "ChooseReward", -- (choiceId, playId) -> { ok, error }
	StartChallenge = "StartChallenge", -- (challengeId) -> { ok, error, scenario }
	AbandonChallenge = "AbandonChallenge", -- () -> { ok }
	StartGauntlet = "StartGauntlet", -- () -> { ok, error }
	RequestMode = "RequestMode", -- ("Season" | "Versus", friendUserId?) -> { ok, error }
	OpenHeroPack = "OpenHeroPack", -- (packId) -> HeroPackResult
	SetHeroLineup = "SetHeroLineup", -- (role, heroId?) -> { ok, error }
}

-- RemoteEvents (server tells the client)
Net.EVENTS = {
	ProfileChanged = "ProfileChanged", -- (Profile)
	ChallengeResult = "ChallengeResult", -- (ChallengeResult)
	Toast = "Toast", -- (text, kind) small notifications
	MasteryUp = "MasteryUp", -- ({ { playId, newTier, boostLabel?, traitName? } })
	HeroUp = "HeroUp", -- ({ HeroUp })
	HeroPackEarned = "HeroPackEarned", -- (packId, reason) e.g. ("hero_first", "FirstWin")
}

local FOLDER = "LineupLabRemotes"

local function folder(): Instance
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER)
		if existing then
			return existing
		end
		local created = Instance.new("Folder")
		created.Name = FOLDER
		created.Parent = ReplicatedStorage
		return created
	end
	return ReplicatedStorage:WaitForChild(FOLDER)
end

function Net.func(name: string): RemoteFunction
	local parent = folder()
	if RunService:IsServer() then
		local existing = parent:FindFirstChild(name)
		if existing then
			return existing :: RemoteFunction
		end
		local remote = Instance.new("RemoteFunction")
		remote.Name = name
		remote.Parent = parent
		return remote
	end
	return parent:WaitForChild(name) :: RemoteFunction
end

function Net.event(name: string): RemoteEvent
	local parent = folder()
	if RunService:IsServer() then
		local existing = parent:FindFirstChild(name)
		if existing then
			return existing :: RemoteEvent
		end
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = parent
		return remote
	end
	return parent:WaitForChild(name) :: RemoteEvent
end

-- Server: creates every remote up front so clients never wait forever.
function Net.createAll()
	for _, name in Net.FUNCTIONS do
		Net.func(name)
	end
	for _, name in Net.EVENTS do
		Net.event(name)
	end
end

return Net
