--!strict
-- Plays the intro when a player joins, and any cutscene the server asks for.
--
-- New players get the full "Intro". Players who have seen it get the short
-- "WelcomeBack". In Studio the full intro always plays, so it's easy to test.
--
-- Studio only, for previewing while you place camera shots:
--   F2  FirstWin    F6  Kickoff    F7  Intro    F8  Touchdown (you as the scorer)
-- (F2 is free in a play test: Studio only uses it to rename in the Explorer.)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local UserInputService = game:GetService("UserInputService")

local CinematicPlayer = require(script.Parent:WaitForChild("Cinematic"):WaitForChild("CinematicPlayer"))
-- make sure the sequences have replicated before the first load
ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Cinematic"):WaitForChild("Sequences")
local Remotes = ReplicatedStorage:WaitForChild("CinematicRemotes")
local IntroFinished = Remotes:WaitForChild("IntroFinished") :: RemoteEvent
local PlayCutscene = Remotes:WaitForChild("PlayCutscene") :: RemoteEvent

local ALWAYS_FULL_INTRO_IN_STUDIO = true
local WAIT_FOR_SERVER_SECONDS = 8
local WAIT_FOR_CHARACTER_SECONDS = 15
local MAX_VARS = 8
local MAX_VAR_LENGTH = 40

local player = Players.LocalPlayer
local introPending = true -- server cutscenes wait until the join intro is done

local function loadSequence(name: string)
	return CinematicPlayer.load(name)
end

local function waitForServer()
	local started = os.clock()
	while player:GetAttribute("IntroReady") ~= true and os.clock() - started < WAIT_FOR_SERVER_SECONDS do
		task.wait(0.1)
	end
end

local function playIntro()
	-- cover the screen right away so the world doesn't flash before the intro
	CinematicPlayer.holdBlack()
	if not game:IsLoaded() then
		game.Loaded:Wait()
	end
	-- games with a menu before spawning may not give a character right away
	local started = os.clock()
	while not player.Character and os.clock() - started < WAIT_FOR_CHARACTER_SECONDS do
		task.wait(0.1)
	end
	local character = player.Character
	if not character then
		CinematicPlayer.releaseBlack()
		return
	end
	character:WaitForChild("HumanoidRootPart", 10)

	-- let the Lineup Lab loading screen finish its logo first, so the intro
	-- plays in full right after it
	if ReplicatedFirst:FindFirstChild("LineupLabLoading") then
		local waitStart = os.clock()
		while player:GetAttribute("LineupLabLoadingDone") ~= true and os.clock() - waitStart < 30 do
			task.wait(0.1)
		end
	end

	local seen = false
	if not (RunService:IsStudio() and ALWAYS_FULL_INTRO_IN_STUDIO) then
		waitForServer()
		seen = player:GetAttribute("IntroSeen") == true
	end

	local sequence = loadSequence(if seen then "WelcomeBack" else "Intro")
	if not sequence then
		CinematicPlayer.releaseBlack()
		return
	end

	local result = CinematicPlayer.play(sequence, { vars = { player = player.DisplayName } })
	if sequence.name == "Intro" and result ~= "Failed" then
		IntroFinished:FireServer()
	end
end

-- Turns what the server sent into a safe Context: a known player and a few
-- short strings, nothing else.
local function readContext(raw: unknown): { subject: Player?, subjectPosition: Vector3?, vars: { [string]: string } }
	local context = {
		subject = nil :: Player?,
		subjectPosition = nil :: Vector3?,
		vars = {} :: { [string]: string },
	}
	if typeof(raw) ~= "table" then
		return context
	end
	local data = raw :: { [any]: any }
	if typeof(data.subjectUserId) == "number" then
		context.subject = Players:GetPlayerByUserId(data.subjectUserId)
	end
	if typeof(data.subjectPosition) == "Vector3" then
		context.subjectPosition = data.subjectPosition
	end
	if typeof(data.vars) == "table" then
		local count = 0
		for key, value in data.vars do
			if count >= MAX_VARS then
				break
			end
			if typeof(key) == "string" and typeof(value) == "string" then
				context.vars[key] = string.sub(value, 1, MAX_VAR_LENGTH)
				count += 1
			end
		end
	end
	return context
end

-- Cutscenes started by the server (kickoff, touchdown, match end ...)
PlayCutscene.OnClientEvent:Connect(function(name: unknown, rawContext: unknown)
	if typeof(name) ~= "string" or introPending or CinematicPlayer.isPlaying() then
		return
	end
	local sequence = loadSequence(name)
	if sequence then
		CinematicPlayer.play(sequence, readContext(rawContext))
	end
end)

if RunService:IsStudio() then
	local previews: { [Enum.KeyCode]: { name: string, vars: { [string]: string } } } = {
		[Enum.KeyCode.F2] = { name = "FirstWin", vars = { player = player.DisplayName } },
		[Enum.KeyCode.F6] = {
			name = "Kickoff",
			vars = { matchup = "LAB RATS vs NIGHT OWLS", stadium = "LINEUP LAB STADIUM" },
		},
		[Enum.KeyCode.F7] = { name = "Intro", vars = { player = player.DisplayName } },
		[Enum.KeyCode.F8] = { name = "Touchdown", vars = { player = player.DisplayName, score = "21 - 14" } },
	}
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		local preview = previews[input.KeyCode]
		if gameProcessed or not preview or CinematicPlayer.isPlaying() then
			return
		end
		local sequence = loadSequence(preview.name)
		if sequence then
			task.spawn(CinematicPlayer.play, sequence, { subject = player, vars = preview.vars })
		end
	end)
end

task.spawn(function()
	local ok, err = pcall(playIntro)
	if not ok then
		warn(`[Cinematic] intro failed: {err}`)
		CinematicPlayer.releaseBlack()
	end
	introPending = false
end)
