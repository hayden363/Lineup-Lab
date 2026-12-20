--!strict
-- Smooth film-style camera moves.
--
-- Moves follow a Catmull-Rom spline through marker parts, so a path through
-- 3+ markers glides like a dolly instead of bending at each point. Rotation
-- and field of view blend between markers, the camera carries a little
-- inertia (it eases after its path instead of sticking to it rigidly), a
-- light handheld drift can be layered on top, and only one move runs at a
-- time: starting a new move replaces the old one, as a hard cut.
--
-- Where shots come from, in order:
--   1. step.path: marker parts in Workspace.Cinematics.<path> (1, 2, 3 ...)
--   2. step.auto: an automatic shot. The stadium shots (Aerial, Crowd,
--      Scoreboard, Tunnel, EndZone, and the field-aware FieldOrbit, Flyover,
--      Dolly, Crane) first look for the stadium's own marker parts in
--      Workspace.LineupLabStadium (CamAerial, CamCrowd, CamScoreboard,
--      CamTunnel, CamEndZone, WalkOutStart, WalkOutEnd), then for the same
--      names as CFrame attributes on the model (marker parts can stream out),
--      and otherwise frame the subject or the spawn. So every cutscene plays
--      on a bare baseplate too.
--
-- Shake and zoom kicks are dropped when the player has Reduced Motion on.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Players = game:GetService("Players")

local Types = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Cinematic"):WaitForChild("Types"))
local Quality = require(script.Parent.Quality)

local CameraRig = {}

local BIND_NAME = "LineupLabCinematicCamera"
local DEFAULT_FOV = 60
local DEFAULT_SEGMENT_TIME = 3
local STADIUM_NAME = "LineupLabStadium"
-- how tightly the camera keeps to its path; lower is floatier
local INERTIA = 16
-- how tightly a following camera keeps up with a moving subject
local FOLLOW_INERTIA = 12
local UP = Vector3.yAxis

type Key = {
	cframe: CFrame,
	fov: number,
	weight: number, -- relative time to reach this key from the previous one
}

type Field = {
	centre: Vector3, -- middle of the field, on the turf
	along: Vector3, -- down the field, away from the tunnel end
	across: Vector3, -- across the field
	length: number,
	width: number,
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

-- Called every frame with the distance from the camera to what should be in
-- focus, so the film look can pull focus.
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

-- Where the subject is (root and head), or a sensible point if nobody has
-- spawned. The third value is false when it is only that fallback point.
local function focusPoint(): (Vector3, Vector3, boolean)
	local char = character()
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		local head = char and char:FindFirstChild("Head") :: BasePart?
		return root.Position, (head and head.Position) or (root.Position + Vector3.new(0, 1.5, 0)), true
	end
	if subjectPosition then
		return subjectPosition, subjectPosition + Vector3.new(0, 1.5, 0), true
	end
	if not fallbackPoint then
		local spawnLocation = workspace:FindFirstChildWhichIsA("SpawnLocation", true) :: SpawnLocation?
		fallbackPoint = if spawnLocation then spawnLocation.Position + Vector3.new(0, 3, 0) else Vector3.new(0, 3, 0)
	end
	local base = fallbackPoint :: Vector3
	return base, base + Vector3.new(0, 1.5, 0), false
end

local function flat(v: Vector3, default: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 1e-3 then
		return default
	end
	return f.Unit
end

local function facing(): Vector3
	local char = character()
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if root then
		return flat(root.CFrame.LookVector, Vector3.new(0, 0, -1))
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

local function stadium(): Model?
	local model = workspace:FindFirstChild(STADIUM_NAME)
	if model and model:IsA("Model") then
		return model
	end
	return nil
end

-- One of the stadium's marker parts (see docs/STORY.md). Falls back to a
-- CFrame attribute of the same name on the stadium model, because the small
-- parts can be streamed out on a device far from them.
function CameraRig.stadiumMarker(name: string): CFrame?
	local model = stadium()
	if not model then
		return nil
	end
	local part = model:FindFirstChild(name) or model:FindFirstChild(name, true)
	if part and part:IsA("BasePart") then
		return part.CFrame
	end
	local attribute = model:GetAttribute(name)
	if typeof(attribute) == "CFrame" then
		return attribute
	end
	if name == "CamAerial" then
		-- the builder's own aerial view, from before CamAerial existed
		local aerial = model:GetAttribute("AerialView")
		if typeof(aerial) == "CFrame" then
			return aerial
		end
	end
	return nil
end

-- "Folder/Name" for a part in Cinematics, or "Stadium/Name" for a part in
-- the stadium model.
function CameraRig.findMarker(fullName: string): BasePart?
	local folderName, markerName = string.match(fullName, "^(.-)/(.+)$")
	if not folderName or not markerName then
		return nil
	end
	local folder: Instance? = nil
	if folderName == "Stadium" then
		folder = stadium()
	else
		folder = findFolder(folderName)
	end
	local marker = folder and (folder:FindFirstChild(markerName) or folder:FindFirstChild(markerName, true))
	if marker and marker:IsA("BasePart") then
		return marker
	end
	return nil
end

-- Like findMarker, but also finds stadium markers that only exist as
-- attributes (streamed out).
function CameraRig.markerCFrame(fullName: string): CFrame?
	local folderName, markerName = string.match(fullName, "^(.-)/(.+)$")
	if folderName == "Stadium" and markerName then
		return CameraRig.stadiumMarker(markerName)
	end
	local part = CameraRig.findMarker(fullName)
	return if part then part.CFrame else nil
end

-- The stadium's field, worked out from the walk-out marker: WalkOutEnd sits
-- on the 20-yard line, 3 studs up, facing downfield, so midfield is 30 yards
-- further on. nil without a stadium.
local function field(): Field?
	local model = stadium()
	if not model then
		return nil
	end
	local endCf = CameraRig.stadiumMarker("WalkOutEnd")
	local length = model:GetAttribute("FieldLength")
	local width = model:GetAttribute("FieldWidth")
	if not endCf or typeof(length) ~= "number" or typeof(width) ~= "number" or length <= 0 then
		return nil
	end
	local yardAttr = model:GetAttribute("StudsPerYard")
	local yard = if typeof(yardAttr) == "number" and yardAttr > 0 then yardAttr else length / 120
	local along = flat(endCf.LookVector, Vector3.new(1, 0, 0))
	return {
		centre = endCf.Position + along * (30 * yard) - Vector3.new(0, 3, 0),
		along = along,
		across = along:Cross(UP),
		length = length,
		width = width,
	}
end

local function onField(f: Field, point: Vector3): boolean
	local offset = point - f.centre
	return math.abs(offset:Dot(f.along)) <= f.length * 0.6
		and math.abs(offset:Dot(f.across)) <= f.width * 0.75
		and math.abs(offset.Y) < 40
end

local castParams = RaycastParams.new()
castParams.FilterType = Enum.RaycastFilterType.Exclude
castParams.IgnoreWater = true

-- A raycast that looks through invisible parts (markers, triggers).
local function castView(origin: Vector3, direction: Vector3): RaycastResult?
	local ignore: { Instance } = {}
	for _ = 1, 4 do
		castParams.FilterDescendantsInstances = ignore
		local hit = workspace:Raycast(origin, direction, castParams)
		if not hit then
			return nil
		end
		local part = hit.Instance
		if part:IsA("BasePart") and part.Transparency < 0.95 then
			return hit
		end
		table.insert(ignore, part)
	end
	return nil
end

-- What a marker is pointed at: where its look line meets something solid,
-- or a point part way along it if it looks at the sky.
local function aimPoint(cf: CFrame, reach: number): Vector3
	local hit = castView(cf.Position, cf.LookVector * reach)
	return if hit then hit.Position else cf.Position + cf.LookVector * (reach * 0.4)
end

-- CFrame.lookAt that never breaks when looking straight up or down.
local function lookFrom(position: Vector3, target: Vector3): CFrame
	local direction = target - position
	if direction.Magnitude < 1e-3 then
		return CFrame.new(position)
	end
	if math.abs(direction.Unit.Y) > 0.995 then
		return CFrame.lookAt(position, target, Vector3.zAxis)
	end
	return CFrame.lookAt(position, target)
end

local function key(position: Vector3, target: Vector3, fov: number): Key
	return { cframe = lookFrom(position, target), fov = fov, weight = 1 }
end

-- A slow move from a marker: from one offset to another in the marker's own
-- space (-Z is the way it faces), looking at `target`, which drifts by
-- `targetShift` over the shot.
local function drift(
	base: CFrame,
	fromLocal: Vector3,
	toLocal: Vector3,
	target: Vector3,
	targetShift: Vector3,
	fovA: number,
	fovB: number
): { Key }
	local a = (base * CFrame.new(fromLocal)).Position
	local b = (base * CFrame.new(toLocal)).Position
	return { key(a, target, fovA), key(b, target + targetShift, fovB) }
end

-- Shots that need no setup in Studio. Returns the keys and whether focus
-- should follow the subject (true) or whatever is in the middle of frame.
local function autoKeys(kind: Types.AutoPath): ({ Key }, boolean)
	local root, head, known = focusPoint()
	local forward = facing()
	local right = forward:Cross(UP)
	local f = field()
	local subjectOnField = known and f ~= nil and onField(f, root)

	if kind == "Establishing" then
		-- high and wide in front of the player, drifting down and closer
		local a = root + forward * 70 + right * 30 + Vector3.new(0, 45, 0)
		local b = root + forward * 45 + right * 10 + Vector3.new(0, 22, 0)
		return { key(a, root, 55), key(b, root, 50) }, false
	elseif kind == "Aerial" then
		local marker = CameraRig.stadiumMarker("CamAerial")
		if marker then
			-- glide forward and down along the marker's line, panning a touch
			local target = aimPoint(marker, 900)
			return drift(
				marker,
				Vector3.new(-8, 8, 16),
				Vector3.new(8, -10, -30),
				target,
				marker.RightVector * 10,
				50,
				44
			),
				false
		end
		if f then
			local length = f.length
			local a = f.centre - f.along * (length * 0.7) + f.across * (f.width * 0.35) + UP * (length * 0.4)
			local b = f.centre - f.along * (length * 0.5) + f.across * (f.width * 0.15) + UP * (length * 0.28)
			return { key(a, f.centre, 52), key(b, f.centre + f.along * (length * 0.05), 46) }, false
		end
		local a = root + forward * 95 + right * 45 + Vector3.new(0, 65, 0)
		local b = root + forward * 60 + right * 18 + Vector3.new(0, 34, 0)
		return { key(a, root, 55), key(b, root, 48) }, false
	elseif kind == "Crowd" then
		local marker = CameraRig.stadiumMarker("CamCrowd")
		if marker then
			-- a slow sideways track that tilts up into the stands
			local target = aimPoint(marker, 300)
			return drift(marker, Vector3.new(-4, -0.5, 1), Vector3.new(4, 0.8, -2), target, UP * 4, 50, 45), false
		end
		if f then
			local base = f.centre + f.across * (f.width * 0.5 + 6) + UP * 4
			local look = f.centre + f.across * (f.width * 0.5 + 90) + UP * 40
			return {
				key(base - f.along * 12, look - f.along * 6, 50),
				key(base + f.along * 12, look + f.along * 10 + UP * 6, 45),
			},
				false
		end
		-- no stands: low beside the subject, looking up past them
		local a = root + right * 6 - forward * 3 + Vector3.new(0, -2.2, 0)
		local b = root + right * 4 - forward * 5 + Vector3.new(0, -2.5, 0)
		return { key(a, head + UP * 3, 55), key(b, head + UP * 4, 50) }, true
	elseif kind == "Scoreboard" then
		local marker = CameraRig.stadiumMarker("CamScoreboard")
		if marker then
			local target = aimPoint(marker, 500)
			-- a level push: the marker sits high in the bowl, near the roof
			return drift(marker, Vector3.new(0, -0.6, 6), Vector3.new(0, -0.4, -6), target, Vector3.zero, 40, 34), false
		end
		if f then
			-- the board isn't marked: look up at the stands at the far end
			local look = f.centre + f.along * (f.length * 0.7) + UP * (f.length * 0.12)
			local a = f.centre - f.along * (f.length * 0.15) + UP * 12
			local b = f.centre + UP * 16
			return { key(a, look, 42), key(b, look, 36) }, false
		end
		local a = root + right * 6 - forward * 3 + Vector3.new(0, -2.2, 0)
		local b = root + right * 4 - forward * 5 + Vector3.new(0, -2.5, 0)
		return { key(a, head + UP * 3, 52), key(b, head + UP * 4, 46) }, true
	elseif kind == "Tunnel" then
		local marker = CameraRig.stadiumMarker("CamTunnel")
		local start = CameraRig.stadiumMarker("WalkOutStart")
		if marker and known and (marker.Position - root).Magnitude < 45 then
			-- behind the subject, looking out past them into the light
			local out = flat(marker.LookVector, forward)
			local target = head + out * 40 + UP * 1.5
			return drift(marker, Vector3.new(0.6, 0, 2), Vector3.new(-0.4, -0.3, -3), target, Vector3.zero, 55, 48),
				true
		end
		if start and known and (start.Position - root).Magnitude < 12 then
			local out = flat(start.LookVector, forward)
			local side = out:Cross(UP)
			local target = head + out * 40 + UP * 1.5
			local a = head - out * 10 + side * 1.4 + UP * 0.4
			local b = head - out * 6.5 + side * 1.0 + UP * 0.2
			return { key(a, target, 55), key(b, target + side * 2, 48) }, true
		end
		if marker then
			local target = aimPoint(marker, 200)
			return drift(marker, Vector3.new(0, 0, 2), Vector3.new(0, -0.2, -4), target, Vector3.zero, 55, 48), false
		end
		-- over the subject's shoulder, looking where they face
		local target = head + forward * 40 + UP * 1.5
		local a = head - forward * 8 + right * 1.6 + UP * 0.4
		local b = head - forward * 5.5 + right * 1.1 + UP * 0.2
		return { key(a, target, 55), key(b, target + right * 2, 48) }, true
	elseif kind == "EndZone" then
		local marker = CameraRig.stadiumMarker("CamEndZone")
		if marker then
			local reach = if f then f.length * 0.4 else 120
			if known and (marker.Position - root).Magnitude < reach then
				-- low at the back of the end zone, on the subject
				return drift(
					marker,
					Vector3.new(-2, 0, 0),
					Vector3.new(2, 0.8, -3),
					head + UP * 0.6,
					Vector3.zero,
					40,
					33
				),
					true
			end
			if not subjectOnField then
				-- nobody to film here: the end zone itself, looking upfield
				local target = aimPoint(marker, 300)
				return drift(marker, Vector3.new(-3, -0.3, 1), Vector3.new(3, 0.6, -4), target, UP * 2, 50, 44), false
			end
		end
		-- turf level in front of the subject, looking up at them
		local a = root + forward * 12 + right * 3 + Vector3.new(0, -2.3, 0)
		local b = root + forward * 9 + right * 1 + Vector3.new(0, -2.5, 0)
		return { key(a, head + UP * 0.6, 46), key(b, head + UP * 0.8, 38) }, true
	elseif kind == "FieldOrbit" then
		if f then
			-- along an ellipse just past the field's edge, inside the bowl,
			-- sweeping round one sideline while looking at midfield
			local keys: { Key } = {}
			local steps = 6
			local rx = f.width * 0.5 + 8
			local rz = f.length * 0.5 + 8
			local height = math.max(f.length * 0.12, 24)
			for i = 0, steps do
				local angle = math.rad(-55 + 110 * i / steps)
				local position = f.centre
					+ f.across * (math.cos(angle) * rx)
					+ f.along * (math.sin(angle) * rz)
					+ UP * height
				table.insert(keys, key(position, f.centre + UP * 4, 50))
			end
			return keys, false
		end
		local keys: { Key } = {}
		local steps = 6
		for i = 0, steps do
			local angle = math.rad(-70 + (140 * i / steps))
			local offset = (forward * math.cos(angle) + right * math.sin(angle)) * 24
			table.insert(keys, key(head + offset + UP * 6, head, 48))
		end
		return keys, true
	elseif kind == "Orbit" then
		local keys: { Key } = {}
		local steps = 4
		for i = 0, steps do
			local angle = math.rad(-60 + (120 * i / steps))
			local offset = (forward * math.cos(angle) + right * math.sin(angle)) * 16
			table.insert(keys, key(head + offset + UP * 3, head, 45))
		end
		return keys, true
	elseif kind == "PushIn" then
		local a = head + forward * 14 + right * 4 + UP * 1
		local b = head + forward * 6 + right * 1.5 + UP * 0.3
		return { key(a, head, 50), key(b, head, 38) }, true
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
			table.insert(keys, key(position, head, 52 - 12 * t))
		end
		return keys, true
	elseif kind == "WalkFront" then
		-- knee height in front of the subject, looking up as they come on
		local a = root + forward * 7 + right * 1.2 + Vector3.new(0, -1.6, 0)
		local b = root + forward * 9 - right * 1.2 + Vector3.new(0, -1.2, 0)
		return { key(a, head + UP * 0.5, 62), key(b, head + UP * 0.5, 52) }, true
	elseif kind == "Hero" then
		-- low angle looking up at the subject, slowly circling: the "big
		-- moment" shot
		local keys: { Key } = {}
		local steps = 3
		for i = 0, steps do
			local angle = math.rad(-35 + (70 * i / steps))
			local offset = (forward * math.cos(angle) + right * math.sin(angle)) * 9
			table.insert(keys, key(root + offset + Vector3.new(0, -1.2, 0), head + UP * 0.8, 42))
		end
		return keys, true
	elseif kind == "Flyover" then
		if f then
			-- a cable-cam run down the field, inside the bowl, on the subject
			-- if they are on the field or else on midfield
			local length, width = f.length, f.width
			local target = if subjectOnField then root else f.centre
			local a = f.centre - f.along * (length * 0.42) + f.across * (width * 0.18) + UP * (length * 0.16)
			local b = f.centre - f.along * (length * 0.05) + UP * (length * 0.11)
			local c = f.centre + f.along * (length * 0.2) - f.across * (width * 0.12) + UP * (length * 0.06)
			return {
				key(a, target, 58),
				key(b, target + f.along * (length * 0.04), 54),
				key(c, target, 48),
			},
				subjectOnField
		end
		-- fast, high pass over the subject
		local a = root - forward * 60 - right * 25 + Vector3.new(0, 30, 0)
		local b = root + right * 10 + Vector3.new(0, 24, 0)
		local c = root + forward * 40 + right * 35 + Vector3.new(0, 16, 0)
		return { key(a, root, 60), key(b, root + forward * 10, 58), key(c, root, 52) }, false
	elseif kind == "Dolly" then
		-- slow push in from the sideline at chest height
		local target = head
		local side = right
		local room = 45
		if f then
			if not subjectOnField then
				target = f.centre + UP * 4
			end
			-- push in from the sideline with more room behind the camera
			local acrossOffset = (target - f.centre):Dot(f.across)
			local sign = if acrossOffset > 0 then -1 else 1
			side = f.across * sign
			room = math.clamp(f.width * 0.5 + 8 + math.abs(acrossOffset), 30, 60)
		end
		local along = side:Cross(UP)
		local a = target + side * room + along * 6 + UP * 1.5
		local b = target + side * (room * 0.58) + along * 2 + UP * 0.8
		return { key(a, target, 42), key(b, target, 36) }, true
	elseif kind == "Crane" then
		if f and not subjectOnField then
			-- up from the sideline until the whole field is in view
			local a = f.centre + f.across * (f.width * 0.5 + 4) - f.along * 20 + UP * 3
			local b = f.centre + f.across * (f.width * 0.5 + 20) - f.along * 8 + UP * (f.length * 0.22)
			return { key(a, f.centre + UP * 6, 46), key(b, f.centre, 54) }, false
		end
		local a = root + forward * 9 + right * 3 + Vector3.new(0, -1.5, 0)
		local b = root + forward * 16 + right * 7 + Vector3.new(0, 12, 0)
		return { key(a, head, 48), key(b, head - UP * 0.5, 56) }, true
	elseif kind == "Ground" then
		-- right down on the turf, a slow drift in
		local a = root + forward * 16 + right * 4 + Vector3.new(0, -2.6, 0)
		local b = root + forward * 12 + right * 2 + Vector3.new(0, -2.2, 0)
		return { key(a, head + UP * 1, 40), key(b, head + UP * 1, 36) }, true
	elseif kind == "Sideline" then
		-- low tracking shot from the side; pair with follow = true
		local a = head + right * 14 - forward * 6 + Vector3.new(0, -0.5, 0)
		local b = head + right * 12 + forward * 4 + Vector3.new(0, -0.3, 0)
		return { key(a, head, 48), key(b, head, 44) }, true
	end

	-- "Handoff": from wherever the camera is to this player's play camera
	local own = rootOf(ownCharacter())
	if own then
		forward = flat(own.CFrame.LookVector, forward)
		head = own.Position + Vector3.new(0, 1.5, 0)
	end
	local behind = head - forward * 12 + UP * 3
	local cam = camera()
	return {
		{ cframe = cam.CFrame, fov = cam.FieldOfView, weight = 1 },
		key(behind, head, 70),
	}, true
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
	-- two-key shots already ease as a whole; longer paths blend each turn
	local blend = if count == 2 then localT else smoothstep(localT)
	local rotation = k1.cframe.Rotation:Lerp(k2.cframe.Rotation, blend)
	local fov = k1.fov + (k2.fov - k1.fov) * blend
	return CFrame.new(position) * rotation, fov
end

-- A camera operator's hands: a slow drift with a finer tremor on top, and a
-- few hundredths of a stud of sway. Kept small so it never feels seasick.
local function handheld(clock: number, intensity: number): CFrame
	if intensity <= 0 then
		return CFrame.identity
	end
	local amount = math.rad(0.5) * intensity
	local pitch = (math.noise(clock * 0.32, 11.3) + math.noise(clock * 1.7, 3.1) * 0.25) * amount
	local yaw = (math.noise(clock * 0.27, 47.1) + math.noise(clock * 1.5, 9.7) * 0.25) * amount
	local roll = math.noise(clock * 0.21, 83.7) * amount * 0.5
	local sway = Vector3.new(math.noise(clock * 0.4, 5.5), math.noise(clock * 0.35, 21.9), 0) * (0.06 * intensity)
	return CFrame.new(sway) * CFrame.Angles(pitch, yaw, roll)
end

-- A quick zoom-in that springs back, with extra shake, for a hit on the beat.
local punchStarted = 0
local punchAmount = 0
local punchTime = 0

function CameraRig.punch(amount: number, time: number)
	-- with Reduced Motion on, a much smaller kick and no jolt
	local scale = if Quality.reducedMotion() then 0.3 else 1
	punchStarted = os.clock()
	punchAmount = amount * scale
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
	local cf = CameraRig.markerCFrame(fullName)
	if not cf then
		return
	end
	activeMoveId += 1
	CameraRig.stop()
	local cam = camera()
	cam.CFrame = cf
	local marker = CameraRig.findMarker(fullName)
	local fov = marker and marker:GetAttribute("Fov")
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
	local subjectFocus = false
	if step.path then
		keys = markerKeys(step.path, step.markers)
	end
	if not keys then
		local autoResult, focusSubject = autoKeys(step.auto or "Orbit")
		keys = autoResult
		subjectFocus = focusSubject
	end
	local path = keys :: { Key }
	assert(#path > 0, "camera keys")

	if step.fov then
		for _, k in path do
			k.fov = step.fov
		end
	end

	local duration = math.max(step.time or 4, 0.05)
	-- long shots glide (Sine), short ones move with more snap (Quad)
	local style = step.easing or (if duration >= 3 then Enum.EasingStyle.Sine else Enum.EasingStyle.Quad)
	local direction = step.direction or Enum.EasingDirection.InOut
	local shake = math.clamp(step.shake or 0, 0, 1) * Quality.motionScale()
	local jolt = 1.5 * Quality.motionScale()

	activeMoveId += 1
	local moveId = activeMoveId
	local started = os.clock()
	local followRoot = if step.follow then rootOf(character()) else nil
	local followStart = followRoot and followRoot.Position
	local followOffset = Vector3.zero
	local shown: CFrame? = nil -- what the camera showed last frame (inertia)

	if bound then
		RunService:UnbindFromRenderStep(BIND_NAME)
	end
	bound = true
	RunService:BindToRenderStep(BIND_NAME, Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		if moveId ~= activeMoveId then
			return
		end
		local t = math.clamp((os.clock() - started) / duration, 0, 1)
		local eased = TweenService:GetValue(t, style, direction)
		local cframe, fov = sample(path, eased)
		if followRoot and followStart and followRoot.Parent then
			local wanted = followRoot.Position - followStart
			followOffset = followOffset:Lerp(wanted, 1 - math.exp(-dt * FOLLOW_INERTIA))
			cframe += followOffset
		end
		-- the first frame of a move is a hard cut; after that a little lag
		local previous = shown
		local current = if previous then previous:Lerp(cframe, 1 - math.exp(-dt * INERTIA)) else cframe
		shown = current

		local kick = punchFactor()
		local cam = camera()
		local clock = os.clock()
		-- slow handheld drift, plus a fast jolt while a punch is fading out
		local final = current * handheld(clock, shake) * handheld(clock * 9, kick * jolt)
		cam.CFrame = final
		cam.FieldOfView = math.clamp(fov - punchAmount * kick, 10, 110)
		local listener = focusListener
		if listener then
			if subjectFocus then
				local _, head = focusPoint()
				listener((head - final.Position).Magnitude)
			else
				local hit = castView(final.Position, final.LookVector * 400)
				listener(if hit then hit.Distance else 120)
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
	punchAmount = 0
end

return CameraRig
