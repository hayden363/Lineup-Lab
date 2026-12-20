--!strict
-- Smooth film-style camera moves.
--
-- Moves follow a Catmull-Rom spline through marker parts, so a path through
-- 3+ markers glides like a dolly instead of bending at each point. Rotation
-- and field of view blend between markers, a light handheld shake can be
-- layered on top, and only one move runs at a time: starting a new move
-- replaces the old one.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Players = game:GetService("Players")

local Types = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Cinematic"):WaitForChild("Types"))

local CameraRig = {}

local BIND_NAME = "LineupLabCinematicCamera"
local DEFAULT_FOV = 60
local DEFAULT_SEGMENT_TIME = 3

type Key = {
	cframe: CFrame,
	fov: number,
	weight: number, -- relative time to reach this key from the previous one
}

local activeMoveId = 0
local bound = false
local active = false -- true between take() and release()

local function camera(): Camera
	return workspace.CurrentCamera
end

-- The character the shots are about. Defaults to this player's own character;
-- a touchdown cutscene sets it to the scorer.
local subjectModel: Model? = nil

-- Called every frame with the camera's distance to the subject, so the film
-- look can keep the subject in focus.
local focusListener: ((number) -> ())? = nil

local function ownCharacter(): Model?
	return Players.LocalPlayer.Character
end

-- Where the subject was when the server started the cutscene. Used when
-- their character hasn't streamed in on this player's device.
local subjectPosition: Vector3? = nil

local function rootOf(model: Model?): BasePart?
	return model and model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- The subject's character, but only if it is actually loaded here.
local function character(): Model?
	if subjectModel and subjectModel.Parent and rootOf(subjectModel) then
		return subjectModel
	end
	if subjectModel or subjectPosition then
		return nil -- someone else is the subject; never film ourselves instead
	end
	return ownCharacter()
end

local fallbackPoint: Vector3? = nil

local focusParams = RaycastParams.new()
focusParams.FilterType = Enum.RaycastFilterType.Exclude
focusParams.IgnoreWater = true

-- Where the subject is, or a sensible point if it hasn't spawned.
local function focusPoint(): (Vector3, Vector3)
	local char = character()
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		local head = char and char:FindFirstChild("Head") :: BasePart?
		return root.Position, (head and head.Position) or (root.Position + Vector3.new(0, 1.5, 0))
	end
	if subjectPosition then
		return subjectPosition, subjectPosition + Vector3.new(0, 1.5, 0)
	end
	if not fallbackPoint then
		local spawnLocation = workspace:FindFirstChildWhichIsA("SpawnLocation", true) :: SpawnLocation?
		fallbackPoint = if spawnLocation then spawnLocation.Position else Vector3.zero
	end
	local base = fallbackPoint :: Vector3
	return base, base + Vector3.new(0, 3, 0)
end

local function facing(): Vector3
	local char = character()
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		local look = root.CFrame.LookVector
		return Vector3.new(look.X, 0, look.Z).Unit
	end
	return Vector3.new(0, 0, -1)
end

-- Marker folders live in ReplicatedStorage.Cinematics at runtime (the server
-- moves them out of Workspace so they always replicate and stay invisible),
-- or in Workspace.Cinematics while editing in Studio.
local function findFolder(path: string): Instance?
	local root = ReplicatedStorage:FindFirstChild("Cinematics") or workspace:FindFirstChild("Cinematics")
	return root and root:FindFirstChild(path)
end

function CameraRig.findMarker(fullName: string): BasePart?
	local folderName, markerName = string.match(fullName, "^(.-)/(.+)$")
	if not folderName or not markerName then
		return nil
	end
	local folder = findFolder(folderName)
	local marker = folder and folder:FindFirstChild(markerName)
	if marker and marker:IsA("BasePart") then
		return marker
	end
	return nil
end

local function markerKeys(path: string, names: { string }?): { Key }?
	local folder = findFolder(path)
	if not folder then
		return nil
	end

	local parts: { BasePart } = {}
	if names then
		for _, name in names do
			local part = folder:FindFirstChild(name)
			if part and part:IsA("BasePart") then
				table.insert(parts, part)
			end
		end
	else
		for _, child in folder:GetChildren() do
			if child:IsA("BasePart") and tonumber(child.Name) then
				table.insert(parts, child)
			end
		end
		table.sort(parts, function(a, b)
			return (tonumber(a.Name) or 0) < (tonumber(b.Name) or 0)
		end)
	end

	if #parts == 0 then
		return nil
	end

	local keys: { Key } = {}
	for _, part in parts do
		local fov = part:GetAttribute("Fov")
		local duration = part:GetAttribute("Duration")
		table.insert(keys, {
			cframe = part.CFrame,
			fov = if typeof(fov) == "number" then fov else DEFAULT_FOV,
			weight = if typeof(duration) == "number" and duration > 0 then duration else DEFAULT_SEGMENT_TIME,
		})
	end
	return keys
end

local function lookFrom(position: Vector3, target: Vector3): CFrame
	return CFrame.lookAt(position, target)
end

-- Shots that need no setup in Studio. They frame the player's character.
local function autoKeys(kind: Types.AutoPath): { Key }
	local root, head = focusPoint()
	local forward = facing()
	local right = forward:Cross(Vector3.yAxis)

	if kind == "Establishing" then
		-- high and wide in front of the player, drifting down and closer
		local a = root + forward * 70 + right * 30 + Vector3.new(0, 45, 0)
		local b = root + forward * 45 + right * 10 + Vector3.new(0, 22, 0)
		return {
			{ cframe = lookFrom(a, root), fov = 55, weight = 1 },
			{ cframe = lookFrom(b, root), fov = 50, weight = 1 },
		}
	elseif kind == "Orbit" then
		local keys: { Key } = {}
		local steps = 4
		for i = 0, steps do
			local angle = math.rad(-60 + (120 * i / steps))
			local offset = (forward * math.cos(angle) + right * math.sin(angle)) * 16
			local position = head + offset + Vector3.new(0, 3, 0)
			table.insert(keys, { cframe = lookFrom(position, head), fov = 45, weight = 1 })
		end
		return keys
	elseif kind == "PushIn" then
		local a = head + forward * 14 + right * 4 + Vector3.new(0, 1, 0)
		local b = head + forward * 6 + right * 1.5 + Vector3.new(0, 0.3, 0)
		return {
			{ cframe = lookFrom(a, head), fov = 50, weight = 1 },
			{ cframe = lookFrom(b, head), fov = 38, weight = 1 },
		}
	elseif kind == "Spin" then
		-- tight spin round the subject, rising as it goes; use a strong
		-- InOut easing so it whips through the middle and lands softly
		local keys: { Key } = {}
		local steps = 8
		for i = 0, steps do
			local t = i / steps
			local angle = math.rad(-150 + 300 * t)
			local offset = (forward * math.cos(angle) + right * math.sin(angle)) * (8 - 2 * t)
			local position = head + offset + Vector3.new(0, -0.8 + 1.6 * t, 0)
			table.insert(keys, { cframe = lookFrom(position, head), fov = 52 - 12 * t, weight = 1 })
		end
		return keys
	elseif kind == "WalkFront" then
		-- knee height in front of the subject, looking up as they come on
		local a = root + forward * 7 + right * 1.2 + Vector3.new(0, -1.6, 0)
		local b = root + forward * 9 - right * 1.2 + Vector3.new(0, -1.2, 0)
		return {
			{ cframe = lookFrom(a, head + Vector3.new(0, 0.5, 0)), fov = 62, weight = 1 },
			{ cframe = lookFrom(b, head + Vector3.new(0, 0.5, 0)), fov = 52, weight = 1 },
		}
	elseif kind == "Hero" then
		-- low angle looking up at the subject, slowly circling: the "big
		-- moment" shot
		local keys: { Key } = {}
		local steps = 3
		for i = 0, steps do
			local angle = math.rad(-35 + (70 * i / steps))
			local offset = (forward * math.cos(angle) + right * math.sin(angle)) * 9
			local position = root + offset + Vector3.new(0, -1.2, 0)
			table.insert(keys, { cframe = lookFrom(position, head + Vector3.new(0, 0.8, 0)), fov = 42, weight = 1 })
		end
		return keys
	elseif kind == "Flyover" then
		-- fast, high pass over the subject, like a stadium cable cam
		local a = root - forward * 60 - right * 25 + Vector3.new(0, 30, 0)
		local b = root + right * 10 + Vector3.new(0, 24, 0)
		local c = root + forward * 40 + right * 35 + Vector3.new(0, 16, 0)
		return {
			{ cframe = lookFrom(a, root), fov = 60, weight = 1 },
			{ cframe = lookFrom(b, root + forward * 10), fov = 58, weight = 1 },
			{ cframe = lookFrom(c, root), fov = 52, weight = 1 },
		}
	elseif kind == "Sideline" then
		-- low tracking shot from the side; pair with follow = true
		local a = head + right * 14 - forward * 6 + Vector3.new(0, -0.5, 0)
		local b = head + right * 12 + forward * 4 + Vector3.new(0, -0.3, 0)
		return {
			{ cframe = lookFrom(a, head), fov = 48, weight = 1 },
			{ cframe = lookFrom(b, head), fov = 44, weight = 1 },
		}
	else -- "Handoff": from wherever the camera is to this player's play camera
		local own = rootOf(ownCharacter())
		if own then
			local ownLook = own.CFrame.LookVector
			forward = Vector3.new(ownLook.X, 0, ownLook.Z).Unit
			head = own.Position + Vector3.new(0, 1.5, 0)
		end
		local behind = head - forward * 12 + Vector3.new(0, 3, 0)
		local cam = camera()
		return {
			{ cframe = cam.CFrame, fov = cam.FieldOfView, weight = 1 },
			{ cframe = lookFrom(behind, head), fov = 70, weight = 1 },
		}
	end
end

local function catmullRom(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	local t2 = t * t
	local t3 = t2 * t
	return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
end

local function smoothstep(t: number): number
	return t * t * (3 - 2 * t)
end

-- Position on the whole path at eased progress u (0 to 1).
local function sample(keys: { Key }, u: number): (CFrame, number)
	local count = #keys
	if count == 1 then
		return keys[1].cframe, keys[1].fov
	end

	local total = 0
	for i = 2, count do
		total += keys[i].weight
	end

	local target = u * total
	local index = count - 1
	local localT = 1
	local acc = 0
	for i = 2, count do
		local w = keys[i].weight
		if target <= acc + w then
			index = i - 1
			localT = if w > 0 then (target - acc) / w else 1
			break
		end
		acc += w
	end

	local k1, k2 = keys[index], keys[index + 1]
	local k0 = keys[math.max(index - 1, 1)]
	local k3 = keys[math.min(index + 2, count)]

	local position = catmullRom(k0.cframe.Position, k1.cframe.Position, k2.cframe.Position, k3.cframe.Position, localT)
	local blend = smoothstep(localT)
	local rotation = k1.cframe.Rotation:Lerp(k2.cframe.Rotation, blend)
	local fov = k1.fov + (k2.fov - k1.fov) * blend
	return CFrame.new(position) * rotation, fov
end

local function handheld(clock: number, intensity: number): CFrame
	if intensity <= 0 then
		return CFrame.identity
	end
	local amount = math.rad(0.6) * intensity
	local pitch = math.noise(clock * 0.45, 11.3) * amount
	local yaw = math.noise(clock * 0.37, 47.1) * amount
	local roll = math.noise(clock * 0.29, 83.7) * amount * 0.6
	return CFrame.Angles(pitch, yaw, roll)
end

-- A quick zoom-in that springs back, with extra shake, for a hit on the beat.
local punchStarted = 0
local punchAmount = 0
local punchTime = 0

function CameraRig.punch(amount: number, time: number)
	punchStarted = os.clock()
	punchAmount = amount
	punchTime = math.max(time, 0.05)
end

local function punchFactor(): number
	if punchAmount == 0 then
		return 0
	end
	local t = (os.clock() - punchStarted) / punchTime
	if t >= 1 then
		punchAmount = 0
		return 0
	end
	return (1 - t) * (1 - t)
end

function CameraRig.setSubject(model: Model?, position: Vector3?)
	subjectModel = model
	subjectPosition = position
end

function CameraRig.onFocus(listener: ((number) -> ())?)
	focusListener = listener
end

function CameraRig.take()
	active = true
	local cam = camera()
	cam.CameraType = Enum.CameraType.Scriptable
end

function CameraRig.cut(fullName: string)
	if not active then
		return
	end
	local marker = CameraRig.findMarker(fullName)
	if not marker then
		return
	end
	activeMoveId += 1
	CameraRig.stop()
	local cam = camera()
	cam.CFrame = marker.CFrame
	local fov = marker:GetAttribute("Fov")
	cam.FieldOfView = if typeof(fov) == "number" then fov else DEFAULT_FOV
end

-- Starts a move and returns how long it lasts. The move keeps running until
-- it finishes, a new move starts, or stop() is called.
function CameraRig.move(step: Types.Step): number
	if not active then
		return 0
	end
	fallbackPoint = nil
	local keys: { Key }? = nil
	if step.path then
		keys = markerKeys(step.path, step.markers)
	end
	-- marker shots may not show the subject at all, so they focus on whatever
	-- is in the middle of the frame instead
	local focusOnFrameCentre = keys ~= nil
	if not keys then
		keys = autoKeys(step.auto or "Orbit")
	end
	assert(keys, "camera keys")

	if step.fov then
		for _, key in keys do
			key.fov = step.fov
		end
	end

	local duration = math.max(step.time or 4, 0.05)
	local style = step.easing or Enum.EasingStyle.Quad
	local direction = step.direction or Enum.EasingDirection.InOut
	local shake = math.clamp(step.shake or 0, 0, 1)

	activeMoveId += 1
	local moveId = activeMoveId
	local started = os.clock()
	local followRoot = if step.follow then rootOf(character()) else nil
	local followStart = followRoot and followRoot.Position

	if bound then
		RunService:UnbindFromRenderStep(BIND_NAME)
	end
	bound = true
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, function()
		if moveId ~= activeMoveId then
			return
		end
		local t = math.clamp((os.clock() - started) / duration, 0, 1)
		local eased = TweenService:GetValue(t, style, direction)
		local cframe, fov = sample(keys :: { Key }, eased)
		if followRoot and followStart and followRoot.Parent then
			cframe += followRoot.Position - followStart
		end
		local kick = punchFactor()
		local cam = camera()
		local clock = os.clock()
		-- slow handheld drift, plus a fast jolt while a punch is fading out
		cam.CFrame = cframe * handheld(clock, shake) * handheld(clock * 9, kick * 1.5)
		cam.FieldOfView = fov - punchAmount * kick
		if focusListener then
			if focusOnFrameCentre then
				local hit = workspace:Raycast(cframe.Position, cframe.LookVector * 300, focusParams)
				focusListener(if hit then hit.Distance else 60)
			else
				local _, head = focusPoint()
				focusListener((head - cframe.Position).Magnitude)
			end
		end
	end)

	return duration
end

function CameraRig.stop()
	if bound then
		RunService:UnbindFromRenderStep(BIND_NAME)
		bound = false
	end
end

-- Ends scripted control. Any move that starts late (after a skip) is ignored.
function CameraRig.release()
	active = false
	activeMoveId += 1
	CameraRig.stop()
	subjectModel = nil
	subjectPosition = nil
	focusListener = nil
end

return CameraRig
