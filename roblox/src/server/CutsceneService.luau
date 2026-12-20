--!strict
-- Server side of the cinematic system.
--
-- Other server scripts can start a cutscene on players' screens:
--
--   local CutsceneService = require(game.ServerScriptService.Server.CutsceneService)
--   CutsceneService.playFor(player, "Kickoff")
--   CutsceneService.playForAll("Touchdown", {
--       subject = scoringPlayer, -- whose character the camera films
--       vars = { player = scoringPlayer.DisplayName, score = "21 - 14" },
--   })
--
-- The name must match a module in ReplicatedStorage.Shared.Cinematic.Sequences
-- (Intro, WelcomeBack, Kickoff, Touchdown, FirstWin). Cutscenes only ever
-- start from the server or on a player's own screen; clients can't trigger
-- them for other players. FirstWin is played by the menu itself when the
-- first-win Hero Pack arrives, so there is nothing to call for it.
--
-- The stadium's camera markers (docs/STORY.md) are also copied onto the
-- stadium model as CFrame attributes, so a player whose device has streamed
-- the small marker parts out still gets the right shots.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CutsceneService = {}

local MAX_VARS = 8
local MAX_VAR_LENGTH = 40
local STADIUM_NAME = "LineupLabStadium"
-- marker parts the cutscenes look for inside the stadium model
local STADIUM_MARKERS = {
	"WalkOutStart",
	"WalkOutEnd",
	"WalkOutTunnelBack",
	"CamAerial",
	"CamScoreboard",
	"CamCrowd",
	"CamTunnel",
	"CamEndZone",
}

export type Options = {
	subject: Player?,
	-- Shown on every player's screen. Player names are fine. Anything a player
	-- typed (team names, chat) must go through TextService filtering first.
	vars: { [string]: string }?,
}

-- What goes over the network: a user id instead of the Player object, so
-- the client can look the player up itself.
local function pack(options: Options?): { [string]: any }
	if not options then
		return {}
	end
	-- the same limits the client applies, so nothing is cut differently
	local vars: { [string]: string } = {}
	local count = 0
	for key, value in options.vars or {} do
		if count >= MAX_VARS then
			break
		end
		if typeof(key) == "string" and typeof(value) == "string" then
			vars[key] = string.sub(value, 1, MAX_VAR_LENGTH)
			count += 1
		end
	end
	local packed: { [string]: any } = { vars = vars }
	local subject = options.subject
	if subject then
		packed.subjectUserId = subject.UserId
		local character = subject.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			packed.subjectPosition = root.Position
		end
	end
	return packed
end

local function remotes(): Folder
	local folder = ReplicatedStorage:FindFirstChild("CinematicRemotes")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "CinematicRemotes"
		folder.Parent = ReplicatedStorage
	end
	return folder :: Folder
end

function CutsceneService.remote(name: string): RemoteEvent
	local folder = remotes()
	local remote = folder:FindFirstChild(name)
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
	end
	return remote :: RemoteEvent
end

local function sequenceExists(name: string): boolean
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local cinematic = shared and shared:FindFirstChild("Cinematic")
	local sequences = cinematic and cinematic:FindFirstChild("Sequences")
	local module = sequences and sequences:FindFirstChild(name)
	return module ~= nil and module:IsA("ModuleScript")
end

function CutsceneService.playFor(player: Player, name: string, options: Options?)
	if not sequenceExists(name) then
		warn(`[Cinematic] no sequence named "{name}"`)
		return
	end
	CutsceneService.remote("PlayCutscene"):FireClient(player, name, pack(options))
end

function CutsceneService.playForAll(name: string, options: Options?)
	if not sequenceExists(name) then
		warn(`[Cinematic] no sequence named "{name}"`)
		return
	end
	CutsceneService.remote("PlayCutscene"):FireAllClients(name, pack(options))
end

-- Camera marker parts are authored in Workspace.Cinematics. Moving them to
-- ReplicatedStorage keeps them invisible to players and makes sure every
-- client has them even with streaming on.
function CutsceneService.collectMarkers()
	local source = workspace:FindFirstChild("Cinematics")
	if not source then
		return
	end
	for _, descendant in source:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
			descendant.CanTouch = false
			descendant.CanQuery = false
			descendant.Transparency = 1
		end
	end
	local existing = ReplicatedStorage:FindFirstChild("Cinematics")
	if existing then
		existing:Destroy()
	end
	source.Parent = ReplicatedStorage
end

-- Copies the stadium's marker parts onto the model as CFrame attributes of
-- the same name (the model itself always reaches every client, its small
-- parts may not). Leaves attributes the builder already set alone.
local function publishMarkers(model: Instance)
	if not model:IsA("Model") then
		return
	end
	for _, name in STADIUM_MARKERS do
		local part = model:FindFirstChild(name) or model:FindFirstChild(name, true)
		if part and part:IsA("BasePart") and model:GetAttribute(name) == nil then
			model:SetAttribute(name, part.CFrame)
		end
	end
end

local watchingStadium = false

-- Publishes the markers of the stadium now and of every stadium built later.
function CutsceneService.watchStadiumMarkers()
	if watchingStadium then
		return
	end
	watchingStadium = true
	local function consider(child: Instance)
		if child.Name == STADIUM_NAME then
			-- the builder parents the finished model in one go; give it a
			-- moment in case markers are added right after
			task.delay(1, function()
				if child.Parent then
					publishMarkers(child)
				end
			end)
		end
	end
	for _, child in workspace:GetChildren() do
		consider(child)
	end
	workspace.ChildAdded:Connect(consider)
end

return CutsceneService
