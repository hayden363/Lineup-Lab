--!strict
-- Plays the intro when a player joins, and any cutscene the server asks for.
--
-- New players get the full "Intro". Players who have seen it get the short
-- "WelcomeBack". In Studio the full intro always plays, so it's easy to test.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CinematicPlayer = require(script.Parent:WaitForChild("Cinematic"):WaitForChild("CinematicPlayer"))
local Sequences = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Cinematic"):WaitForChild("Sequences")
local Remotes = ReplicatedStorage:WaitForChild("CinematicRemotes")
local IntroFinished = Remotes:WaitForChild("IntroFinished") :: RemoteEvent
local PlayCutscene = Remotes:WaitForChild("PlayCutscene") :: RemoteEvent

local ALWAYS_FULL_INTRO_IN_STUDIO = true
local WAIT_FOR_SERVER_SECONDS = 8
local WAIT_FOR_CHARACTER_SECONDS = 15

local player = Players.LocalPlayer

local function loadSequence(name: string): any
	local module = Sequences:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, sequence = pcall(require, module)
	return if ok then sequence else nil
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

	local result = CinematicPlayer.play(sequence)
	if sequence.name == "Intro" and result ~= "Failed" then
		IntroFinished:FireServer()
	end
end

-- Cutscenes started by the server (kickoff, touchdown, match end ...)
PlayCutscene.OnClientEvent:Connect(function(name: unknown)
	if typeof(name) ~= "string" or CinematicPlayer.isPlaying() then
		return
	end
	local sequence = loadSequence(name)
	if sequence then
		CinematicPlayer.play(sequence)
	end
end)

task.spawn(playIntro)
