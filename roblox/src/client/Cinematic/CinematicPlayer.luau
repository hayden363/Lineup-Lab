--!strict
-- Plays a cutscene Sequence on this player's screen.
--
--   local CinematicPlayer = require(path.to.CinematicPlayer)
--   local result = CinematicPlayer.play(require(Sequences.Intro))
--   -- result is "Completed", "Skipped" or "Failed"
--
-- While it plays, the player can't move, the normal game UI is hidden and the
-- camera is scripted. Whatever happens (finish, skip or an error inside a
-- step), everything is put back, so a broken shot can never leave a player
-- stuck in a cutscene.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local SoundService = game:GetService("SoundService")
local ContentProvider = game:GetService("ContentProvider")
local TweenService = game:GetService("TweenService")

local Types = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Cinematic"):WaitForChild("Types"))
local CameraRig = require(script.Parent.CameraRig)
local Overlay = require(script.Parent.Overlay)
local FilmLook = require(script.Parent.FilmLook)

local CinematicPlayer = {}

local player = Players.LocalPlayer

type Token = {
	cancelled: boolean,
	waiters: { () -> () },
}

type SavedState = {
	cameraType: Enum.CameraType,
	cameraSubject: Instance?,
	fov: number,
	coreGui: { [Enum.CoreGuiType]: boolean },
	hiddenGuis: { ScreenGui },
	controlsDisabled: boolean,
	walkSpeed: number?, -- set while a Walk step has changed it
}

local savedState: SavedState? = nil -- the state of the cutscene now playing

local playing = false
local currentToken: Token? = nil
local music: Sound? = nil
local vars: { [string]: string } = {}

-- Fills {words} in braces from the cutscene's vars. Unknown words are
-- dropped so a missing name never shows up as "{player}" on screen.
local function fill(text: string?): string
	if not text then
		return ""
	end
	local filled = string.gsub(text, "{(%w+)}", function(name: string)
		return vars[name] or ""
	end)
	-- tidy up spacing or separators left behind by a dropped word
	filled = string.gsub(filled, "^%s+", "")
	filled = string.gsub(filled, "%s+$", "")
	return filled
end

-- Waits `seconds`, or less if the cutscene is skipped. Returns false when
-- the wait was cut short.
local function sleep(token: Token, seconds: number): boolean
	if token.cancelled then
		return false
	end
	if seconds <= 0 then
		return true
	end
	local thread = coroutine.running()
	local done = false
	local timer = task.delay(seconds, function()
		if not done then
			done = true
			task.spawn(thread, true)
		end
	end)
	table.insert(token.waiters, function()
		if not done then
			done = true
			task.cancel(timer)
			task.spawn(thread, false)
		end
	end)
	return coroutine.yield()
end

local function cancel(token: Token)
	if token.cancelled then
		return
	end
	token.cancelled = true
	local waiters = token.waiters
	token.waiters = {}
	for _, wake in waiters do
		wake()
	end
end

local function getControls(): any
	local ok, controls = pcall(function()
		local playerScripts = player:WaitForChild("PlayerScripts", 5)
		local module = playerScripts and playerScripts:WaitForChild("PlayerModule", 5)
		if not module then
			return nil
		end
		return (require(module :: ModuleScript) :: any):GetControls()
	end)
	return if ok then controls else nil
end

local function newState(): SavedState
	local cam = workspace.CurrentCamera
	return {
		cameraType = cam.CameraType,
		cameraSubject = cam.CameraSubject,
		fov = cam.FieldOfView,
		coreGui = {},
		hiddenGuis = {},
		controlsDisabled = false,
	}
end

-- Records what it changes in `state` as it goes, so a failure part way
-- through can still be undone.
local function save(sequence: Types.Sequence, state: SavedState)
	local controls = getControls()
	if controls then
		controls:Disable()
		state.controlsDisabled = true
	end

	if sequence.hideGameUi ~= false then
		for _, coreType in Enum.CoreGuiType:GetEnumItems() do
			if coreType ~= Enum.CoreGuiType.All then
				state.coreGui[coreType] = StarterGui:GetCoreGuiEnabled(coreType)
			end
		end
		pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.All, false)

		local playerGui = player:FindFirstChildOfClass("PlayerGui")
		if playerGui then
			for _, gui in playerGui:GetChildren() do
				if gui:IsA("ScreenGui") and gui.Enabled and gui.Name ~= "CinematicOverlay" then
					gui.Enabled = false
					table.insert(state.hiddenGuis, gui)
				end
			end
		end
	end
end

local function restoreCamera(state: SavedState)
	CameraRig.release()
	local cam = workspace.CurrentCamera
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	cam.CameraSubject = humanoid or state.cameraSubject
	cam.CameraType = if state.cameraType == Enum.CameraType.Scriptable then Enum.CameraType.Custom else state.cameraType
	cam.FieldOfView = state.fov
end

local function ownHumanoid(): Humanoid?
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end

local function restoreWalk(state: SavedState)
	local speed = state.walkSpeed
	if speed then
		state.walkSpeed = nil
		local humanoid = ownHumanoid()
		if humanoid then
			humanoid.WalkSpeed = speed
			local root = humanoid.RootPart
			if root then
				humanoid:MoveTo(root.Position) -- stop where they are
			end
		end
	end
end

local function restoreControlsAndUi(state: SavedState)
	restoreWalk(state)
	if state.controlsDisabled then
		local controls = getControls()
		if controls then
			controls:Enable()
		end
	end
	for coreType, enabled in state.coreGui do
		pcall(StarterGui.SetCoreGuiEnabled, StarterGui, coreType, enabled)
	end
	for _, gui in state.hiddenGuis do
		if gui.Parent then
			gui.Enabled = true
		end
	end
end

local function stopMusic(fadeTime: number)
	local track = music
	music = nil
	if not track then
		return
	end
	TweenService:Create(track, TweenInfo.new(fadeTime, Enum.EasingStyle.Sine), { Volume = 0 }):Play()
	task.delay(fadeTime, function()
		track:Destroy()
	end)
end

local function makeSound(id: string, volume: number, looped: boolean): Sound
	local sound = Instance.new("Sound")
	sound.Name = "CinematicSound"
	sound.SoundId = id
	sound.Volume = volume
	sound.Looped = looped
	sound.Parent = SoundService
	return sound
end

local function streamAround(step: Types.Step)
	if not workspace.StreamingEnabled or not step.path then
		return
	end
	local first = step.markers and step.markers[1] or "1"
	local marker = CameraRig.findMarker(step.path .. "/" .. first)
	if marker then
		pcall(player.RequestStreamAroundAsync, player, marker.Position, 2)
	end
end

local function preload(sequence: Types.Sequence)
	local assets: { Instance } = {}
	for _, step in sequence.steps do
		if (step.kind == "Music" or step.kind == "Sound") and step.id and step.id ~= "" then
			local sound = Instance.new("Sound")
			sound.SoundId = step.id
			table.insert(assets, sound)
		end
	end
	-- with streaming on, load the area around each shot before it plays
	if workspace.StreamingEnabled then
		for _, step in sequence.steps do
			if step.kind == "Camera" and step.path then
				task.spawn(streamAround, step)
			end
		end
	end
	if #assets == 0 then
		return
	end
	-- don't hold the player on a black screen for more than a few seconds
	local finished = false
	task.spawn(function()
		pcall(ContentProvider.PreloadAsync, ContentProvider, assets)
		finished = true
	end)
	local started = os.clock()
	while not finished and os.clock() - started < 4 do
		task.wait(0.1)
	end
	for _, asset in assets do
		asset:Destroy()
	end
end

-- Starts one step and returns how long the sequence should wait for it.
local function startStep(step: Types.Step): number
	local kind = step.kind
	if kind == "Fade" then
		return Overlay.fade(step.to or 1, step.time or 1)
	elseif kind == "Letterbox" then
		return Overlay.letterbox(step.on ~= false, step.time or 0.8)
	elseif kind == "Look" then
		local time = step.time or 1
		if step.on == false then
			FilmLook.off(time)
			Overlay.vignette(false, time)
			CameraRig.onFocus(nil)
		else
			FilmLook.on(time)
			Overlay.vignette(true, time)
			CameraRig.onFocus(FilmLook.setFocusDistance)
		end
		return time
	elseif kind == "Camera" then
		-- never wait on streaming here: a late move would fight the next shot
		task.spawn(streamAround, step)
		return CameraRig.move(step)
	elseif kind == "Cut" then
		if step.marker then
			CameraRig.cut(step.marker)
		end
		return 0
	elseif kind == "Title" then
		return Overlay.title(fill(step.text), fill(step.subtext), step.time or 0.8, step.hold or 2.5)
	elseif kind == "Subtitle" or kind == "Location" then
		-- a caption whose words all came from missing vars is simply skipped
		local text = fill(step.text)
		if text == "" then
			return 0
		end
		if kind == "Subtitle" then
			return Overlay.subtitle(text, step.hold or 2.5)
		end
		return Overlay.location(text, step.hold or 2.5)
	elseif kind == "Flash" then
		return Overlay.flash(step.color, step.time or 0.6)
	elseif kind == "Music" then
		if step.id and step.id ~= "" then
			stopMusic(0.5)
			local track = makeSound(step.id, 0, true)
			music = track
			track:Play()
			TweenService:Create(track, TweenInfo.new(step.time or 2, Enum.EasingStyle.Sine), {
				Volume = step.volume or 0.5,
			}):Play()
		end
		return 0
	elseif kind == "Sound" then
		if step.id and step.id ~= "" then
			local sound = makeSound(step.id, step.volume or 0.7, false)
			sound.Ended:Once(function()
				sound:Destroy()
			end)
			sound:Play()
			task.delay(30, function()
				if sound.Parent then
					sound:Destroy()
				end
			end)
		end
		return 0
	elseif kind == "Punch" then
		CameraRig.punch(step.amount or 8, step.time or 0.35)
		return 0
	elseif kind == "Walk" then
		local humanoid = ownHumanoid()
		local state = savedState
		local root = humanoid and humanoid.RootPart
		if not humanoid or not root or not state then
			return 0
		end
		local speed = math.clamp(step.speed or 22, 4, 60)
		local distance = math.clamp(step.distance or 14, 1, 80)
		if state.walkSpeed == nil then
			state.walkSpeed = humanoid.WalkSpeed
		end
		humanoid.WalkSpeed = speed
		-- walk to a placed marker part if there is one, else straight ahead
		local target: Vector3
		local endMarker = if step.marker then CameraRig.findMarker(step.marker) else nil
		if endMarker then
			target = endMarker.Position
			distance = math.min((target - root.Position).Magnitude, 80)
		else
			local look = root.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z).Unit
			target = root.Position + flat * distance
		end
		humanoid:MoveTo(target)
		return distance / speed
	elseif kind == "Wait" then
		return step.time or 1
	end
	warn(`[Cinematic] unknown step kind "{kind}"`)
	return 0
end

local function runSteps(sequence: Types.Sequence, token: Token)
	for _, step in sequence.steps do
		if token.cancelled then
			return
		end
		if step.async then
			task.spawn(function()
				local ok, err = pcall(startStep, step)
				if not ok then
					warn(`[Cinematic] {sequence.name}: {step.kind} step failed: {err}`)
				end
			end)
		else
			local ok, result = pcall(startStep, step)
			if not ok then
				warn(`[Cinematic] {sequence.name}: {step.kind} step failed: {result}`)
			elseif not sleep(token, result :: number) then
				return
			end
		end
	end
end

-- Puts up a black screen before a cutscene is ready to start (for example
-- while the game loads). play() takes over from it.
function CinematicPlayer.holdBlack()
	if not playing then
		Overlay.show(true)
	end
end

-- Removes the black screen from holdBlack() if no cutscene ended up playing.
function CinematicPlayer.releaseBlack()
	if not playing then
		Overlay.fade(0, 0.5)
		task.delay(0.5, function()
			if not playing then
				Overlay.hide()
			end
		end)
	end
end

function CinematicPlayer.isPlaying(): boolean
	return playing
end

-- Ends the current cutscene early, as if the player skipped it.
function CinematicPlayer.skip()
	local token = currentToken
	if token then
		cancel(token)
	end
end

function CinematicPlayer.play(sequence: Types.Sequence, context: Types.Context?): Types.Result
	if playing then
		warn(`[Cinematic] {sequence.name} asked to play while another cutscene is running`)
		return "Failed"
	end
	playing = true

	local token: Token = { cancelled = false, waiters = {} }
	currentToken = token
	vars = if context and context.vars then context.vars else {}

	local state = newState()
	savedState = state
	local removeSkip: (() -> ())? = nil

	local ok, err = pcall(function()
		Overlay.show(sequence.startBlack ~= false)
		save(sequence, state)
		CameraRig.take()
		local subject = context and context.subject
		local subjectPosition = context and context.subjectPosition
		if subject and subject ~= player then
			-- load the scorer's surroundings if they're far away
			if subjectPosition and workspace.StreamingEnabled then
				pcall(player.RequestStreamAroundAsync, player, subjectPosition, 2)
			end
			CameraRig.setSubject(subject.Character, subjectPosition)
		end
		if sequence.skippable ~= false then
			removeSkip = Overlay.enableSkip(function()
				cancel(token)
			end)
		end
		preload(sequence)
		runSteps(sequence, token)
	end)
	if not ok then
		warn(`[Cinematic] {sequence.name} stopped: {err}`)
	end
	local skipped = token.cancelled
	cancel(token) -- releases any waits still pending

	if removeSkip then
		pcall(removeSkip)
	end

	-- Hand back to the game. A skip cuts through black so the jump is hidden.
	local restored = pcall(function()
		if skipped or not ok then
			Overlay.clearText()
			Overlay.fade(1, 0.25)
			task.wait(0.25)
			restoreCamera(state)
			FilmLook.off(0)
			Overlay.vignette(false, 0)
			Overlay.letterbox(false, 0)
			stopMusic(0.6)
			Overlay.fade(0, 0.6)
			task.wait(0.6)
		elseif Overlay.isBlack() then
			-- the sequence ended on black: switch cameras unseen, then fade up
			restoreCamera(state)
			FilmLook.off(0)
			Overlay.vignette(false, 0)
			Overlay.letterbox(false, 0)
			stopMusic(0.8)
			Overlay.fade(0, 0.6)
			task.wait(0.6)
		else
			restoreCamera(state)
			FilmLook.off(0.8)
			Overlay.vignette(false, 0.8)
			Overlay.letterbox(false, 0.6)
			stopMusic(1.5)
			task.wait(0.8)
		end
	end)
	if not restored then
		-- last resort: make sure the player can always play again
		pcall(restoreCamera, state)
	end
	pcall(restoreControlsAndUi, state)
	pcall(Overlay.hide)

	currentToken = nil
	savedState = nil
	playing = false

	if not ok then
		return "Failed"
	end
	return if skipped then "Skipped" else "Completed"
end

return CinematicPlayer
