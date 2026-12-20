--!strict
-- Plays a cutscene Sequence on this player's screen.
--
--   local CinematicPlayer = require(path.to.CinematicPlayer)
--   local result = CinematicPlayer.play(require(Sequences.Intro))
--   -- result is "Completed", "Skipped" or "Failed"
--
--   -- or by name, from ReplicatedStorage.Shared.Cinematic.Sequences:
--   local sequence = CinematicPlayer.load("FirstWin")
--
-- While it plays, the player can't move, the normal game UI is hidden and the
-- camera is scripted. Whatever happens (finish, skip or an error inside a
-- step), everything is put back: camera, controls, UI, walk speed, the
-- character's position if a Place step moved it, and any scoreboard message.
-- A broken shot can never leave a player stuck in a cutscene.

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
	-- where a Place step took the character from (put back at the end)
	placedFrom: CFrame?,
	placedCharacter: Model?,
	-- scoreboard labels a Scoreboard step changed, and what they said before
	scoreboard: { [TextLabel]: { original: string, shown: string } },
}

local savedState: SavedState? = nil -- the state of the cutscene now playing

local playing = false
local currentToken: Token? = nil
local music: Sound? = nil
local loops: { Sound } = {} -- looped Sound steps (crowd beds), stopped at the end
local lookOn = false
local vars: { [string]: string } = {}

local STADIUM_NAME = "LineupLabStadium"
local SEPARATOR = "·"
-- stadium marker each automatic stadium shot films from (to stream it in)
local AUTO_MARKERS: { [string]: string } = {
	Aerial = "CamAerial",
	Crowd = "CamCrowd",
	Scoreboard = "CamScoreboard",
	Tunnel = "CamTunnel",
	EndZone = "CamEndZone",
}

-- Removes spaces and "·" separators left at either end or doubled up after
-- a missing word was dropped: "  ·  SEASON 1" becomes "SEASON 1".
local function tidy(text: string): string
	local result = text
	local changed = true
	while changed do
		changed = false
		result = string.gsub(result, "^%s+", "")
		result = string.gsub(result, "%s+$", "")
		if string.sub(result, 1, #SEPARATOR) == SEPARATOR then
			result = string.sub(result, #SEPARATOR + 1)
			changed = true
		end
		if #result >= #SEPARATOR and string.sub(result, -#SEPARATOR) == SEPARATOR then
			result = string.sub(result, 1, #result - #SEPARATOR)
			changed = true
		end
	end
	for _ = 1, 3 do
		result = string.gsub(result, SEPARATOR .. "%s*" .. SEPARATOR, SEPARATOR)
	end
	return result
end

-- Fills {words} in braces from the cutscene's vars. Unknown words are
-- dropped so a missing name never shows up as "{player}" on screen.
local function fill(text: string?): string
	if not text then
		return ""
	end
	local filled = string.gsub(text, "{(%w+)}", function(name: string)
		return vars[name] or ""
	end)
	return tidy(filled)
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
		scoreboard = {},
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

-- Puts the character back where it was before a Place step moved it.
local function restorePlacement(state: SavedState)
	local from = state.placedFrom
	local placed = state.placedCharacter
	state.placedFrom = nil
	state.placedCharacter = nil
	if not from or not placed or placed ~= player.Character or not placed.Parent then
		return
	end
	placed:PivotTo(from)
	local humanoid = placed:FindFirstChildOfClass("Humanoid")
	local root = humanoid and humanoid.RootPart
	if humanoid and root then
		root.AssemblyLinearVelocity = Vector3.zero
		humanoid:MoveTo(root.Position) -- cancel any walk still under way
	end
end

-- Puts back what the stadium scoreboard said, unless the game has changed it
-- since (a real score always wins).
local function restoreScoreboard(state: SavedState)
	for label, entry in state.scoreboard do
		if label.Parent and label.Text == entry.shown then
			label.Text = entry.original
		end
	end
	table.clear(state.scoreboard)
end

-- Everything a cutscene changed in the world, put back. Done while the
-- screen is black so nobody sees the character jump.
local function restoreWorld(state: SavedState)
	pcall(restorePlacement, state)
	pcall(restoreScoreboard, state)
	pcall(restoreWalk, state)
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

local function fadeOutSound(sound: Sound, fadeTime: number)
	TweenService:Create(sound, TweenInfo.new(fadeTime, Enum.EasingStyle.Sine), { Volume = 0 }):Play()
	task.delay(fadeTime, function()
		sound:Destroy()
	end)
end

-- Fades out the music and any looped sound beds.
local function stopMusic(fadeTime: number)
	local track = music
	music = nil
	if track then
		fadeOutSound(track, fadeTime)
	end
	local beds = loops
	loops = {}
	for _, bed in beds do
		fadeOutSound(bed, fadeTime)
	end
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

local function streamAt(position: Vector3)
	pcall(player.RequestStreamAroundAsync, player, position, 2)
end

local function streamAround(step: Types.Step)
	if not workspace.StreamingEnabled then
		return
	end
	if step.path then
		local first = step.markers and step.markers[1] or "1"
		local marker = CameraRig.findMarker(step.path .. "/" .. first)
		if marker then
			streamAt(marker.Position)
			return
		end
	end
	local markerName = step.auto and AUTO_MARKERS[step.auto]
	local cf = markerName and CameraRig.stadiumMarker(markerName)
	if cf then
		streamAt(cf.Position)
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
			if step.kind == "Camera" then
				task.spawn(streamAround, step)
			elseif (step.kind == "Place" or step.kind == "Walk") and step.marker then
				local cf = CameraRig.markerCFrame(step.marker)
				if cf then
					task.spawn(streamAt, cf.Position)
				end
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

local function flatUnit(v: Vector3): Vector3?
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else nil
end

-- Puts this player's character on a marker (the tunnel mouth for the
-- walk-out), facing the way the marker faces. Only when there is floor to
-- stand on there; the character goes back where it was when the cutscene
-- ends.
local function placeCharacter(step: Types.Step): number
	local state = savedState
	local character = player.Character
	local humanoid = ownHumanoid()
	local root = humanoid and humanoid.RootPart
	local target = if step.marker then CameraRig.markerCFrame(step.marker) else nil
	if not state or not character or not humanoid or not root or not target then
		return 0
	end
	if humanoid.Health <= 0 or humanoid.SeatPart ~= nil then
		return 0
	end
	if workspace.StreamingEnabled then
		streamAt(target.Position)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { character }
	local floor = workspace:Raycast(target.Position + Vector3.new(0, 2, 0), Vector3.new(0, -14, 0), params)
	if not floor then
		return 0
	end
	if state.placedFrom == nil then
		state.placedFrom = character:GetPivot()
		state.placedCharacter = character
	end
	-- markers sit about root height above the floor; keep that height
	local standAt = target.Position
	if standAt.Y - floor.Position.Y > 6 or standAt.Y - floor.Position.Y < 1.5 then
		standAt = floor.Position + Vector3.new(0, 3, 0)
	end
	local heading = flatUnit(target.LookVector) or flatUnit(root.CFrame.LookVector) or Vector3.new(0, 0, -1)
	humanoid:MoveTo(standAt)
	character:PivotTo(CFrame.lookAt(standAt, standAt + heading))
	root.AssemblyLinearVelocity = Vector3.zero
	return 0.15
end

-- Shows `text` on every scoreboard in the stadium, on this screen only.
local function showOnScoreboard(text: string): number
	local state = savedState
	local model = workspace:FindFirstChild(STADIUM_NAME)
	if not state or not model or text == "" then
		return 0
	end
	for _, inst in model:GetDescendants() do
		if inst:IsA("TextLabel") and inst.Name == "ScoreLine" then
			local entry = state.scoreboard[inst]
			if entry then
				entry.shown = text
			else
				state.scoreboard[inst] = { original = inst.Text, shown = text }
			end
			inst.Text = text
		end
	end
	return 0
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
			lookOn = false
			FilmLook.off(time)
			Overlay.vignette(false, time)
			CameraRig.onFocus(nil)
		elseif lookOn then
			-- already on: blend to this scene's grade
			FilmLook.grade(step.grade, time)
		else
			lookOn = true
			FilmLook.on(time, step.grade)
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
		local text = fill(step.text)
		if text == "" then
			return 0
		end
		return Overlay.title(text, fill(step.subtext), step.time or 0.8, step.hold or 2.5)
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
		if step.id and step.id ~= "" and step.looped then
			-- a bed under the scene (crowd, tunnel hum): fades in, and out
			-- with the music at the end
			local bed = makeSound(step.id, 0, true)
			table.insert(loops, bed)
			bed:Play()
			TweenService:Create(bed, TweenInfo.new(step.time or 1, Enum.EasingStyle.Sine), {
				Volume = step.volume or 0.4,
			}):Play()
		elseif step.id and step.id ~= "" then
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
	elseif kind == "Place" then
		return placeCharacter(step)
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
		-- head for a marker if there is one close enough, else straight ahead
		local look = root.CFrame.LookVector
		local heading = flatUnit(look) or Vector3.new(0, 0, -1)
		local endCf = if step.marker then CameraRig.markerCFrame(step.marker) else nil
		if endCf then
			local toMarker = endCf.Position - root.Position
			local flatTo = Vector3.new(toMarker.X, 0, toMarker.Z)
			if flatTo.Magnitude >= 1 and flatTo.Magnitude <= 120 then
				heading = flatTo.Unit
				distance = math.min(distance, flatTo.Magnitude)
			end
		end
		humanoid:MoveTo(root.Position + heading * distance)
		return distance / speed
	elseif kind == "Scoreboard" then
		return showOnScoreboard(fill(step.text))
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

-- The sequence module of that name in Shared.Cinematic.Sequences, or nil.
function CinematicPlayer.load(name: string): Types.Sequence?
	local folder = ReplicatedStorage:FindFirstChild("Shared")
	folder = folder and folder:FindFirstChild("Cinematic")
	folder = folder and folder:FindFirstChild("Sequences")
	local module = folder and folder:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, sequence = pcall(require, module)
	if ok and typeof(sequence) == "table" and typeof((sequence :: any).steps) == "table" then
		return sequence :: Types.Sequence
	end
	return nil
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
	lookOn = false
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

	-- Hand back to the game. A skip cuts through black so the jump is hidden,
	-- and so does a character that has to be put back where it was.
	local restored = pcall(function()
		local mustHide = state.placedFrom ~= nil
		if skipped or not ok or (mustHide and not Overlay.isBlack()) then
			Overlay.clearText()
			Overlay.fade(1, 0.25)
			task.wait(0.25)
			restoreWorld(state)
			restoreCamera(state)
			FilmLook.off(0)
			Overlay.vignette(false, 0)
			Overlay.letterbox(false, 0)
			stopMusic(0.6)
			Overlay.fade(0, 0.6)
			task.wait(0.6)
		elseif Overlay.isBlack() then
			-- the sequence ended on black: switch cameras unseen, then fade up
			restoreWorld(state)
			restoreCamera(state)
			FilmLook.off(0)
			Overlay.vignette(false, 0)
			Overlay.letterbox(false, 0)
			stopMusic(0.8)
			Overlay.fade(0, 0.6)
			task.wait(0.6)
		else
			restoreWorld(state)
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
		restoreWorld(state)
		pcall(restoreCamera, state)
		pcall(stopMusic, 0.3)
	end
	lookOn = false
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
