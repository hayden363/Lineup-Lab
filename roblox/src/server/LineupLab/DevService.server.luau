--!strict
-- Demo and test commands for the Lineup Lab demo panel (Client.LineupLab.DevPanel).
--
-- Lets you show every feature in Studio without playing real matches: give
-- packs, coins and plays, finish challenges with chosen stars, rank up Play
-- Mastery, build the stadiums, play cutscenes and reset your data.
--
-- WHO CAN USE IT
--   * Anyone in a Studio test session (Play, or Team Test).
--   * Outside Studio, only when DEMO_MODE below is true, and then only the
--     place's owner (for a place owned by a user) or a UserId listed in
--     ALLOWED_USER_IDS. Everyone else gets "Not allowed" and never sees the
--     panel. With DEMO_MODE false the remote isn't even created in a live
--     server.
--   * Some commands only work in Studio, whatever the flags say: finishing
--     challenges, Mastery progress (both use Studio-only debug hooks in
--     ChallengeService and MasteryService) and resetting data.
--
-- Leave DEMO_MODE false for a public game. Turn it on only for a private
-- demo server, and turn it off again afterwards.
--
-- The client calls the "DevCommand" RemoteFunction in
-- ReplicatedStorage.LineupLabRemotes with (command, args) and gets back
-- { ok, message, ... }. Every argument is checked here; the client is never
-- trusted.

-- Settings ----------------------------------------------------------------

local DEMO_MODE = false
local ALLOWED_USER_IDS: { number } = {}

-- --------------------------------------------------------------------------

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LineupLab")
local Types = require(Shared:WaitForChild("Types"))
local Net = require(Shared:WaitForChild("Net"))
local Plays = require(Shared:WaitForChild("Plays"))
local Packs = require(Shared:WaitForChild("Packs"))
local Mastery = require(Shared:WaitForChild("Mastery"))
local Chapters = require(Shared:WaitForChild("Chapters"))

local IS_STUDIO = RunService:IsStudio()

if not IS_STUDIO and not DEMO_MODE then
	-- Live server with demo mode off: no remote, nothing to call.
	return
end

local PlayerData = require(script.Parent:WaitForChild("PlayerData"))
local Collection = require(script.Parent:WaitForChild("Collection"))

-- Optional modules: a missing or broken one turns its commands off instead
-- of breaking the panel.
local function tryRequire(parent: Instance?, name: string): any
	if not parent then
		return nil
	end
	local module = parent:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if not ok then
		warn(`[DevService] {name} failed to load: {result}`)
		return nil
	end
	return result
end

type ChallengeServiceModule = {
	debugFinish: (player: Player, challengeId: string, stats: { [string]: number }, won: boolean) -> any,
	abandon: (player: Player) -> any,
}
type MasteryServiceModule = {
	debugAddProgress: (player: Player, playId: string, amount: number) -> boolean,
	abandonGame: (player: Player) -> (),
}
type GameModesModule = {
	ensureStadium: (style: "Grand" | "Lot") -> Model?,
}
type StadiumBuilderModule = {
	findField: () -> BasePart?,
	applyNightLighting: (style: "Grand" | "Lot") -> () -> (),
}
type CutsceneServiceModule = {
	playFor: (player: Player, name: string, options: any) -> (),
}

type HeroServiceModule = {
	grantPack: (player: Player, packId: string, count: number?) -> (),
	debugAddXp: (player: Player, heroId: string, amount: number) -> boolean,
	beginGame: (player: Player) -> (),
	abandonGame: (player: Player) -> (),
	recordEvent: (player: Player, event: any, value: number?, details: any) -> (),
}
local HeroService: HeroServiceModule? = tryRequire(script.Parent, "HeroService")
local Heroes = require(Shared:WaitForChild("Heroes"))

local ChallengeService: ChallengeServiceModule? = tryRequire(script.Parent, "ChallengeService")
local MasteryService: MasteryServiceModule? = tryRequire(script.Parent, "MasteryService")
local GameModes: GameModesModule? = tryRequire(script.Parent, "GameModes")
local StadiumBuilder: StadiumBuilderModule? = tryRequire(script.Parent, "StadiumBuilder")
local CutsceneService: CutsceneServiceModule? = tryRequire(script.Parent.Parent, "CutsceneService")

-- Access ------------------------------------------------------------------

local allowedIds: { [number]: boolean } = {}
for _, id in ALLOWED_USER_IDS do
	allowedIds[id] = true
end

local function isOwner(player: Player): boolean
	return game.CreatorType == Enum.CreatorType.User and game.CreatorId ~= 0 and player.UserId == game.CreatorId
end

local function isAllowed(player: Player): boolean
	if IS_STUDIO then
		return true
	end
	return DEMO_MODE and (isOwner(player) or allowedIds[player.UserId] == true)
end

-- Rate limits -------------------------------------------------------------

local MIN_INTERVAL = 0.3 -- between any two commands
local HEAVY_INTERVAL = 4 -- between two heavy commands (stadiums, bulk grants)
local BURST_WINDOW = 10
local BURST_MAX = 25 -- commands per window

type Limits = { last: number, lastHeavy: number, windowStart: number, count: number }
local limits: { [Player]: Limits } = {}

Players.PlayerRemoving:Connect(function(player)
	limits[player] = nil
end)

local HEAVY: { [string]: boolean } = {
	allPlays = true,
	chapter = true,
	stadium = true,
	reset = true,
}

local function limited(player: Player, command: string): boolean
	local now = os.clock()
	local entry = limits[player]
	if not entry then
		entry = { last = -math.huge, lastHeavy = -math.huge, windowStart = now, count = 0 }
		limits[player] = entry
	end
	if now - entry.last < MIN_INTERVAL then
		return true
	end
	if HEAVY[command] and now - entry.lastHeavy < HEAVY_INTERVAL then
		return true
	end
	if now - entry.windowStart > BURST_WINDOW then
		entry.windowStart = now
		entry.count = 0
	end
	if entry.count >= BURST_MAX then
		return true
	end
	entry.count += 1
	entry.last = now
	if HEAVY[command] then
		entry.lastHeavy = now
	end
	return false
end

-- Argument checks -----------------------------------------------------------

type Args = { [string]: any }
type Result = { ok: boolean, message: string, [string]: any }

local function done(message: string): Result
	return { ok = true, message = message }
end

local function refuse(message: string): Result
	return { ok = false, message = message }
end

local function str(args: Args, key: string, maxLength: number): string?
	local value = args[key]
	if typeof(value) ~= "string" or #value == 0 or #value > maxLength or utf8.len(value) == nil then
		return nil
	end
	return value
end

local function int(args: Args, key: string, min: number, max: number): number?
	local value = args[key]
	if typeof(value) ~= "number" or value ~= value or value % 1 ~= 0 or value < min or value > max then
		return nil
	end
	return value
end

local function bool(args: Args, key: string): boolean?
	local value = args[key]
	return if typeof(value) == "boolean" then value else nil
end

local function plural(n: number, word: string): string
	return if n == 1 then `{n} {word}` else `{n} {word}s`
end

local STUDIO_ONLY = "This only works in a Studio test session."

-- Plays -------------------------------------------------------------------

local function playName(playId: string): string
	local def = Plays.get(playId)
	return if def then def.name else playId
end

-- Same shape Collection gives a newly opened play.
local function newOwnedPlay(): Types.OwnedPlay
	return { count = 1, level = 1, xp = 0, tier = 0, progress = 0 }
end

-- Challenges --------------------------------------------------------------

-- Made-up stats that earn exactly the first `stars` objectives (clear,
-- bonus, mastery) of a challenge, as far as the objectives allow.
local function statsForStars(def: Types.ChallengeDef, stars: number): { [string]: number }
	local objectives = { def.clear, def.bonus, def.mastery }
	local lower: { [string]: number } = {}
	local upper: { [string]: number } = {}
	for i, objective in objectives do
		if i <= stars then
			if objective.atMost then
				upper[objective.stat] = math.min(upper[objective.stat] or math.huge, objective.target)
			else
				lower[objective.stat] = math.max(lower[objective.stat] or 0, objective.target)
			end
		end
	end
	local stats: { [string]: number } = { wins = 0 }
	for stat, value in lower do
		stats[stat] = value
	end
	-- Fail the objectives we don't want, where that doesn't undo a chosen one.
	for i, objective in objectives do
		if i > stars and objective.atMost then
			local wanted = objective.target + 1
			local cap = upper[objective.stat] or math.huge
			local current = stats[objective.stat] or 0
			if wanted <= cap and wanted > current then
				stats[objective.stat] = wanted
			end
		end
	end
	return stats
end

local function finishChallenge(player: Player, challengeId: string, stars: number): (boolean, string)
	local service = ChallengeService
	if not service then
		return false, "ChallengeService isn't loaded."
	end
	if not IS_STUDIO then
		return false, `Finishing challenges is Studio-only today. {STUDIO_ONLY}`
	end
	local def = Chapters.getChallenge(challengeId)
	if not def then
		return false, "Unknown challenge."
	end
	local stats = statsForStars(def, stars)
	local result = service.debugFinish(player, challengeId, stats, (stats.wins or 0) > 0)
	if typeof(result) ~= "table" then
		return false, `Couldn't score "{def.title}". Is your profile loaded?`
	end
	local newStars = if typeof(result.newStars) == "table" then #result.newStars else 0
	local coins = if typeof(result.coins) == "number" then result.coins else 0
	return true, `"{def.title}" scored {stars}/3 stars: {plural(newStars, "new star")}, +{coins} coins.`
end

-- Stadiums ----------------------------------------------------------------

local DEMO_FIELD = "LineupLabDemoField"
local FIELD_WIDTH = 160
local FIELD_LENGTH = 360 -- 120 yards at 3 studs a yard, end zones included
local restoreLighting: (() -> ())? = nil

local function groundUnder(position: Vector3, ignore: { Instance }): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	local hit = Workspace:Raycast(position + Vector3.new(0, 5, 0), Vector3.new(0, -500, 0), params)
	return if hit then hit.Position else Vector3.new(position.X, 0, position.Z)
end

-- A plain temporary field with yard lines, for places with no field yet.
local function makeDemoField(player: Player): BasePart
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local origin = if root and root:IsA("BasePart") then root.Position else Vector3.zero
	local ground = groundUnder(origin, if character then { character } else {})
	local top = ground.Y + 0.05

	local field = Instance.new("Part")
	field.Name = DEMO_FIELD
	field.Anchored = true
	field.Material = Enum.Material.Grass
	field.Color = Color3.fromRGB(46, 139, 64)
	field.Size = Vector3.new(FIELD_WIDTH, 1, FIELD_LENGTH)
	field.CFrame = CFrame.new(origin.X, top - 0.5, origin.Z)
	field.TopSurface = Enum.SurfaceType.Smooth
	field:SetAttribute("LineupLabField", true)
	field:SetAttribute("LineupLabDemo", true)

	local yard = FIELD_LENGTH / 120
	local function stripe(name: string, z: number, depth: number, color: Color3)
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.Material = Enum.Material.SmoothPlastic
		p.Color = color
		p.Size = Vector3.new(FIELD_WIDTH, 0.1, depth)
		p.CFrame = field.CFrame * CFrame.new(0, 0.55, z)
		p.Parent = field
	end
	-- end zones, then a line every 10 yards between them
	stripe("EndZoneA", -FIELD_LENGTH / 2 + 5 * yard, 10 * yard, Color3.fromRGB(28, 52, 140))
	stripe("EndZoneB", FIELD_LENGTH / 2 - 5 * yard, 10 * yard, Color3.fromRGB(180, 120, 20))
	for i = 0, 10 do
		stripe(`Line{i * 10}`, -FIELD_LENGTH / 2 + (10 + i * 10) * yard, 0.6, Color3.fromRGB(244, 246, 255))
	end
	field.Parent = Workspace
	return field
end

local function moveToWalkOut(player: Player, stadium: Model)
	local marker = stadium:FindFirstChild("WalkOutEnd")
	local character = player.Character
	if marker and marker:IsA("BasePart") and character then
		character:PivotTo(marker.CFrame + Vector3.new(0, 1, 0))
	end
end

-- The stadium the panel last built, else whichever one is standing.
local lastStadium: Model? = nil
local STADIUM_MODELS = { "LineupLabStadium", "LineupLabStadiumLot" }

local function currentStadium(): Model?
	local last = lastStadium
	if last and last.Parent then
		return last
	end
	for _, name in STADIUM_MODELS do
		local model = Workspace:FindFirstChild(name)
		if model and model:IsA("Model") then
			return model
		end
	end
	return nil
end

-- Commands ----------------------------------------------------------------

local CUTSCENES: { [string]: boolean } =
	{ Intro = true, WelcomeBack = true, Kickoff = true, Touchdown = true, FirstWin = true }

local commands: { [string]: (Player, Args) -> Result } = {}

commands.whoami = function(_player, _args)
	return {
		ok = true,
		message = if IS_STUDIO then "Studio test session" else "Live demo server",
		allowed = true,
		studio = IS_STUDIO,
		demoMode = DEMO_MODE,
	}
end

commands.pack = function(player, args)
	local packId = str(args, "packId", 40)
	local count = int(args, "count", 1, 10) or 1
	local pack = if packId then Packs.get(packId) else nil
	if not packId or not pack then
		return refuse("Unknown pack.")
	end
	Collection.grantPack(player, packId, count)
	return done(`Added {count} x {pack.name}. Open it in My Team.`)
end

-- Heroes ------------------------------------------------------------------

commands.heroPack = function(player, args)
	local packId = str(args, "packId", 40)
	local count = int(args, "count", 1, 10) or 1
	local pack = if packId then Heroes.getPack(packId) else nil
	local service = HeroService
	if not packId or not pack then
		return refuse("Unknown hero pack.")
	end
	if not service then
		return refuse("HeroService isn't loaded.")
	end
	service.grantPack(player, packId, count)
	return done(`Added {count} x {pack.name}.`)
end

commands.heroXp = function(player, args)
	local heroId = str(args, "heroId", 40)
	local amount = int(args, "amount", 1, 100000)
	local def = if heroId then Heroes.get(heroId) else nil
	local service = HeroService
	if not heroId or not def or not amount then
		return refuse("Pick a hero and an amount.")
	end
	if not service then
		return refuse("HeroService isn't loaded.")
	end
	if not IS_STUDIO then
		return refuse(`Hero XP is Studio-only. {STUDIO_ONLY}`)
	end
	if not service.debugAddXp(player, heroId, amount) then
		return refuse(`You don't have {def.nickname} yet. Open a hero pack first.`)
	end
	local data = PlayerData.get(player)
	local owned = data and data.heroes[heroId]
	return done(`{def.nickname} is now {if owned then owned.rating else "?"}.`)
end

-- A short made-up game, so the demo can show the first-win Hero pack and
-- Hero XP without wiring a real match: a long catch, a touchdown pass, a
-- 40-yard run and a win.
commands.demoWin = function(player, args)
	local service = HeroService
	if not service then
		return refuse("HeroService isn't loaded.")
	end
	if not IS_STUDIO then
		return refuse(`The demo game is Studio-only. {STUDIO_ONLY}`)
	end
	local won = bool(args, "won") ~= false
	service.beginGame(player)
	service.recordEvent(player, "PlayCalled", nil, { playType = "Deep", playId = "four_verts" })
	service.recordEvent(player, "PassComplete", 34, { playType = "Deep", receiverRole = "WR" })
	service.recordEvent(player, "Touchdown", nil, { playType = "Deep", receiverRole = "WR" })
	service.recordEvent(player, "PlayCalled", nil, { playType = "Run", playId = "hb_dive" })
	service.recordEvent(player, "Rush", 41, { playType = "Run" })
	service.recordEvent(player, "FirstDown", nil, { playType = "Run" })
	service.recordEvent(player, "GameEnd", nil, { won = won, margin = if won then 7 else -7 })
	return done(if won then "Demo game won. Heroes got their XP." else "Demo game lost. Heroes got Reps XP.")
end

commands.heroReset = function(player, _args)
	if not IS_STUDIO then
		return refuse(`Hero reset is Studio-only. {STUDIO_ONLY}`)
	end
	local service = HeroService
	if service then
		service.abandonGame(player)
	end
	PlayerData.update(player, function(data)
		data.heroes = {}
		data.heroLineup = {}
		data.heroPacks = {}
		data.firstWinHeroPack = false
	end)
	return done("Heroes cleared. The next win gives the Rookie Heroes pack again.")
end

commands.coins = function(player, args)
	local amount = int(args, "amount", -1000000, 1000000)
	if not amount then
		return refuse("Bad coin amount.")
	end
	Collection.grantCoins(player, amount)
	local data = PlayerData.get(player)
	return done(`Coins: {if data then data.coins else "?"}`)
end

commands.dailyDrive = function(player, args)
	if Collection.grantDailyDrive(player) then
		return done("Daily Drive done: Daily Drive Pack added.")
	end
	if bool(args, "bypass") ~= true then
		return refuse("Already earned today. Use Daily Drive (again) to skip the daily limit.")
	end
	-- Demo only: forget today's reward so it can be earned again.
	PlayerData.update(player, function(data)
		data.dailyDriveDay = 0
	end)
	if Collection.grantDailyDrive(player) then
		return done("Daily limit skipped: another Daily Drive Pack added.")
	end
	return refuse("Couldn't give the Daily Drive pack. Is your profile loaded?")
end

commands.play = function(player, args)
	local playId = str(args, "playId", 40)
	if not playId or not Plays.get(playId) then
		return refuse("Unknown play.")
	end
	local card = Collection.grantPlay(player, playId)
	if card.isNew then
		return done(`New play: {playName(playId)} ({card.rarity}).`)
	end
	return done(`Duplicate {playName(playId)}: +1 Film Study (or a new finish at max tier).`)
end

commands.allPlays = function(player, _args)
	local added = 0
	local ok = PlayerData.update(player, function(data)
		for _, def in Plays.LIST do
			if not data.plays[def.id] then
				data.plays[def.id] = newOwnedPlay()
				added += 1
			end
		end
	end)
	if not ok then
		return refuse("Couldn't add plays. Is your profile loaded?")
	end
	return done(`Added {plural(added, "play")}. You now own all {#Plays.LIST}.`)
end

commands.challenge = function(player, args)
	local challengeId = str(args, "challengeId", 64)
	local stars = int(args, "stars", 0, 3)
	if not challengeId or not stars then
		return refuse("Pick a challenge and 0 to 3 stars.")
	end
	local ok, message = finishChallenge(player, challengeId, stars)
	return { ok = ok, message = message }
end

commands.chapter = function(player, args)
	local chapterId = str(args, "chapterId", 64)
	local chapter = if chapterId then Chapters.get(chapterId) else nil
	if not chapter then
		return refuse("Unknown chapter.")
	end
	if not IS_STUDIO then
		return refuse(`Finishing challenges is Studio-only today. {STUDIO_ONLY}`)
	end
	for _, def in chapter.challenges do
		local ok, message = finishChallenge(player, def.id, 3)
		if not ok then
			return refuse(message)
		end
	end
	return done(`{chapter.character.name}'s chapter: all 18 stars. Watch for the rewards.`)
end

commands.gauntlet = function(player, args)
	local service = ChallengeService
	local won = bool(args, "won")
	if won == nil then
		return refuse("Say win or loss.")
	end
	if not service then
		return refuse("ChallengeService isn't loaded.")
	end
	if not IS_STUDIO then
		return refuse(`Finishing the Gauntlet is Studio-only today. {STUDIO_ONLY}`)
	end
	local result = service.debugFinish(player, Chapters.GAUNTLET_ID, { wins = if won then 1 else 0 }, won)
	if typeof(result) ~= "table" then
		return refuse("Couldn't score the Gauntlet game.")
	end
	local data = PlayerData.get(player)
	local run = data and data.gauntlet
	local record = if run then ` Run: {run.wins} won, {run.losses} lost.` else ""
	return done(`Gauntlet game {if won then "won" else "lost"}.{record}`)
end

local function ensureOwned(player: Player, playId: string)
	local data = PlayerData.get(player)
	if data and not data.plays[playId] then
		Collection.grantPlay(player, playId)
	end
end

commands.mastery = function(player, args)
	local service = MasteryService
	local playId = str(args, "playId", 40)
	local amount = int(args, "amount", 1, 1000)
	local def = if playId then Plays.get(playId) else nil
	if not playId or not def or not amount then
		return refuse("Pick a play and an amount.")
	end
	if not service then
		return refuse("MasteryService isn't loaded.")
	end
	if not IS_STUDIO then
		return refuse(`Mastery progress is Studio-only today. {STUDIO_ONLY}`)
	end
	ensureOwned(player, playId)
	if not service.debugAddProgress(player, playId, amount) then
		return refuse(`{def.name} is already at max tier (or not owned).`)
	end
	local data = PlayerData.get(player)
	local owned = data and data.plays[playId]
	local tier = Mastery.tierOf(owned)
	return done(`{def.name}: tier {tier}, progress {if owned then owned.progress or 0 else 0}.`)
end

commands.masteryTier = function(player, args)
	local service = MasteryService
	local playId = str(args, "playId", 40)
	local target = int(args, "tier", 1, Mastery.MAX_TIER)
	local def = if playId then Plays.get(playId) else nil
	if not playId or not def or not target then
		return refuse("Pick a play and a tier from 1 to 5.")
	end
	if not service then
		return refuse("MasteryService isn't loaded.")
	end
	if not IS_STUDIO then
		return refuse(`Mastery progress is Studio-only today. {STUDIO_ONLY}`)
	end
	ensureOwned(player, playId)
	for _ = 1, Mastery.MAX_TIER do
		local data = PlayerData.get(player)
		local owned = data and data.plays[playId]
		if not owned or Mastery.tierOf(owned) >= target then
			break
		end
		local goal = Mastery.nextTask(def.type, owned)
		if not goal then
			break
		end
		local needed = math.max(1, goal.target - (owned.progress or 0))
		if not service.debugAddProgress(player, playId, needed) then
			break
		end
	end
	local data = PlayerData.get(player)
	local tier = Mastery.tierOf(data and data.plays[playId])
	local tierDef = Mastery.tierDef(tier)
	local label = if tierDef then tierDef.name else "no tier"
	return done(`{def.name} is tier {tier} ({label}). The upgrade plays when the menu is open.`)
end

commands.stadium = function(player, args)
	local style = args.style
	if style ~= "Grand" and style ~= "Lot" then
		return refuse("Pick Grand or Lot.")
	end
	local modes = GameModes
	local builder = StadiumBuilder
	if not modes or not builder then
		return refuse("StadiumBuilder or GameModes isn't loaded.")
	end
	local note = ""
	if not builder.findField() then
		makeDemoField(player)
		note = " (on a temporary demo field)"
	end
	local stadium = modes.ensureStadium(style)
	if not stadium then
		return refuse("The stadium couldn't be built. Check the Output window.")
	end
	lastStadium = stadium
	if bool(args, "teleport") ~= false then
		moveToWalkOut(player, stadium)
	end
	local parts = stadium:GetAttribute("PartCount")
	local count = if typeof(parts) == "number" then `, {parts} parts` else ""
	return done(`{if style == "Grand" then "Grand stadium" else "The Lot"} built{note}{count}.`)
end

commands.lights = function(_player, _args)
	local builder = StadiumBuilder
	if not builder then
		return refuse("StadiumBuilder isn't loaded.")
	end
	local restore = restoreLighting
	if restore then
		restoreLighting = nil
		restore()
		return done("Normal lighting back.")
	end
	local stadium = currentStadium()
	local styleAttr = if stadium then stadium:GetAttribute("Style") else nil
	local style: "Grand" | "Lot" = if styleAttr == "Lot" then "Lot" else "Grand"
	restoreLighting = builder.applyNightLighting(style)
	return done(if style == "Lot" then "Dusk lighting on (The Lot)." else "Night game lighting on.")
end

commands.clearStadium = function(_player, _args)
	-- both stadiums, the Lot's copy of the field and the demo field
	local removed = 0
	for _, name in { "LineupLabStadium", "LineupLabStadiumLot", "LineupLabLotField", DEMO_FIELD } do
		local inst = Workspace:FindFirstChild(name)
		if inst then
			inst:Destroy()
			removed += 1
		end
	end
	lastStadium = nil
	if removed == 0 then
		return refuse("Nothing to remove.")
	end
	local restore = restoreLighting
	if restore then
		restoreLighting = nil
		restore()
	end
	return done("Stadium removed.")
end

commands.toField = function(player, _args)
	local stadium = currentStadium()
	if not stadium then
		return refuse("Build a stadium first.")
	end
	moveToWalkOut(player, stadium)
	return done("Moved you to the field.")
end

commands.matchView = function(player, args)
	local on = bool(args, "on")
	if on == nil then
		return refuse("Say on or off.")
	end
	-- Same switch the real game uses: hides the menu and locks the playbook.
	Collection.setInGame(player, on)
	return done(if on then "Menu hidden (match view)." else "Menu back.")
end

commands.cutscene = function(player, args)
	local name = args.name
	if typeof(name) ~= "string" or not CUTSCENES[name] then
		return refuse("Unknown cutscene.")
	end
	local service = CutsceneService
	if not service then
		return refuse("CutsceneService isn't loaded.")
	end
	local who = player.DisplayName
	local options: { [string]: any } = { vars = { player = who } }
	if name == "Kickoff" then
		options.vars = { matchup = "LAB RATS vs NIGHT OWLS", stadium = "LINEUP LAB STADIUM" }
	elseif name == "Touchdown" then
		options.subject = player
		options.vars = { player = who, score = "21 - 14" }
	end
	service.playFor(player, name, options)
	return done(`Playing {name}. (Cutscenes wait if one is already running.)`)
end

commands.reset = function(player, args)
	if not IS_STUDIO then
		return refuse(`Reset is Studio-only. {STUDIO_ONLY}`)
	end
	if args.confirm ~= "RESET" then
		return refuse("Press Reset twice to confirm.")
	end
	local challenges = ChallengeService
	if challenges then
		pcall(challenges.abandon, player)
	end
	local mastery = MasteryService
	if mastery then
		pcall(mastery.abandonGame, player)
	end
	Collection.setInGame(player, false)
	local sanitize: any = tryRequire(script.Parent, "Sanitize")
	local fresh: any = if sanitize and typeof(sanitize.defaultData) == "function" then sanitize.defaultData() else nil
	local ok = PlayerData.update(player, function(data)
		if typeof(fresh) == "table" then
			-- every field back to a new player's value (version kept)
			for key, value in fresh do
				if key ~= "version" then
					(data :: any)[key] = value
				end
			end
		else
			data.coins = 0
			data.plays = {}
			data.packs = {}
			data.playbook = {}
			data.starterGranted = false
			data.dailyDriveDay = 0
			data.challenges = {}
			data.chapters = {}
			data.gauntlet = { active = false, wins = 0, losses = 0, bestWins = 0, completed = false }
			data.pendingChoices = {}
		end
		data.retiredPlays = nil
	end)
	if not ok then
		return refuse("Couldn't reset. Is your profile loaded?")
	end
	Collection.grantStarter(player)
	return done("Data reset. You have a fresh Rookie Playbook pack.")
end

-- Remote ------------------------------------------------------------------

local remote = Net.func("DevCommand")

remote.OnServerInvoke = function(player: Player, command: any, rawArgs: any): Result
	if not isAllowed(player) then
		return { ok = false, allowed = false, message = "Not allowed." }
	end
	if typeof(command) ~= "string" or #command > 32 then
		return refuse("Bad command.")
	end
	local handler = commands[command]
	if not handler then
		return refuse(`Unknown command "{command}".`)
	end
	if rawArgs ~= nil and typeof(rawArgs) ~= "table" then
		return refuse("Bad arguments.")
	end
	if limited(player, command) then
		return refuse("Slow down a moment.")
	end
	local args: Args = if typeof(rawArgs) == "table" then rawArgs else {}
	local ok, result = pcall(handler, player, args)
	if not ok then
		warn(`[DevService] {command} from {player.UserId} errored: {result}`)
		return refuse("That command errored. Check the Output window.")
	end
	return result
end
