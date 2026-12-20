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
-- The name must match a module in ReplicatedStorage.Shared.Cinematic.Sequences.
-- Cutscenes only ever start from the server; clients can't trigger them for
-- other players.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CutsceneService = {}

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
	local packed: { [string]: any } = { vars = options.vars }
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

return CutsceneService
