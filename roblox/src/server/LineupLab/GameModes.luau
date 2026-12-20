--!strict
-- Starts the two match modes from the menu.
--
--   Next Game (mode "Season"): the big "Grand" stadium.
--   Play a Friend (mode "Versus"): the smaller "Lot" stadium, same size field.
--   Each has its own field and model, so both can be in use at once.
--
-- GameModes.onSeason and GameModes.onVersus are hooks. Their defaults only
-- build the stadium and say that match start still needs wiring. Point them
-- at the game's real match start, for example:
--
--   local GameModes = require(ServerScriptService.Server.LineupLab.GameModes)
--   GameModes.onSeason = function(player) MatchService.startSeasonGame(player) end
--   GameModes.onVersus = function(player, friend) MatchService.startVersus(player, friend) end

local Players = game:GetService("Players")

local Collection = require(script.Parent:WaitForChild("Collection"))

type StadiumStyle = "Grand" | "Lot"
type StadiumBuilderModule = {
	findField: () -> BasePart?,
	findLotField: (mainField: BasePart) -> BasePart,
	build: (field: BasePart, style: StadiumStyle) -> Model,
}

local GameModes = {}

-- StadiumBuilder is written separately; a missing module mustn't break us.
local StadiumBuilder: StadiumBuilderModule? = nil
do
	local moduleScript = script.Parent:FindFirstChild("StadiumBuilder")
	if moduleScript and moduleScript:IsA("ModuleScript") then
		local ok, result = pcall(require, moduleScript)
		if ok and typeof(result) == "table" then
			StadiumBuilder = result :: any
		else
			warn(`[GameModes] StadiumBuilder failed to load: {result}`)
		end
	end
end

-- One stadium per style, each around its own field, so a Play a Friend game
-- in the Lot never pulls down the Grand stadium (or the other way round).
local stadiums: { [StadiumStyle]: Model } = {}
local building = false

-- Each request can rebuild a whole stadium (thousands of parts) and toast a
-- friend, so a player may only ask this often.
local REQUEST_COOLDOWN = 5
local lastRequest: { [Player]: number } = {}

Players.PlayerRemoving:Connect(function(player)
	lastRequest[player] = nil
end)

-- Builds (or reuses) the stadium of `style`: Grand around the main field,
-- Lot around its own field beside it. Returns the model, or nil if there is
-- no builder or no field.
function GameModes.ensureStadium(style: StadiumStyle): Model?
	-- build() yields across frames, so let one build finish before another
	-- starts (two at once would both end up in Workspace).
	while building do
		task.wait(0.1)
	end
	local existing = stadiums[style]
	if existing and existing.Parent then
		return existing
	end
	local builder = StadiumBuilder
	if not builder then
		return nil
	end
	building = true
	local okField, field = pcall(builder.findField)
	if not okField or not field then
		building = false
		warn("[GameModes] no field found for the stadium")
		return nil
	end
	if style == "Lot" then
		local okLot, lotField = pcall(builder.findLotField, field)
		if not okLot or not lotField then
			building = false
			warn(`[GameModes] couldn't set up the Lot's field: {lotField}`)
			return nil
		end
		field = lotField
	end
	local okBuild, model = pcall(builder.build, field, style)
	building = false
	if not okBuild or typeof(model) ~= "Instance" then
		warn(`[GameModes] stadium build failed: {model}`)
		return nil
	end
	stadiums[style] = model
	return model
end

local function defaultSeason(player: Player)
	local stadium = GameModes.ensureStadium("Grand")
	Collection.toast(
		player,
		if stadium
			then "Lineup Lab Stadium is ready. Kickoff isn't hooked up yet."
			else "Next Game isn't hooked up yet.",
		"info"
	)
end

local function defaultVersus(player: Player, friend: Player)
	local stadium = GameModes.ensureStadium("Lot")
	local text = if stadium
		then "The Lot is ready. Kickoff isn't hooked up yet."
		else "Play a Friend isn't hooked up yet."
	Collection.toast(player, text, "info")
	Collection.toast(friend, `{player.DisplayName} wants to play you. {text}`, "info")
end

-- Replace these with the game's real match start.
GameModes.onSeason = defaultSeason :: (player: Player) -> ()
GameModes.onVersus = defaultVersus :: (player: Player, friend: Player) -> ()

local function runHook(label: string, fn: (...any) -> (), ...: any)
	local args = table.pack(...)
	task.spawn(function()
		local ok, err = pcall(fn, table.unpack(args, 1, args.n))
		if not ok then
			warn(`[GameModes] {label} hook errored: {err}`)
		end
	end)
end

function GameModes.request(player: Player, mode: string, friendUserId: number?): { ok: boolean, error: string? }
	if mode ~= "Season" and mode ~= "Versus" then
		return { ok = false, error = "Unknown game mode." }
	end
	if Collection.isInGame(player) then
		return { ok = false, error = "You're already in a game." }
	end
	local now = os.clock()
	local last = lastRequest[player]
	if last and now - last < REQUEST_COOLDOWN then
		return { ok = false, error = "Hang on, your game is getting ready." }
	end

	if mode == "Season" then
		lastRequest[player] = now
		runHook("onSeason", GameModes.onSeason, player)
		return { ok = true }
	end

	if typeof(friendUserId) ~= "number" then
		return { ok = false, error = "Pick a friend to play." }
	end
	if friendUserId == player.UserId then
		return { ok = false, error = "You can't play yourself. Pick a friend." }
	end
	local friend = Players:GetPlayerByUserId(friendUserId)
	if not friend or friend == player then
		return { ok = false, error = "That friend isn't in this server." }
	end
	if Collection.isInGame(friend) then
		return { ok = false, error = `{friend.DisplayName} is in a game right now.` }
	end
	lastRequest[player] = now
	runHook("onVersus", GameModes.onVersus, player, friend)
	return { ok = true }
end

return GameModes
