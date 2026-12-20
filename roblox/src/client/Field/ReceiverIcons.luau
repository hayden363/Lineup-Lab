--!strict
-- Madden-style receiver icons: a small button badge floats above each
-- eligible receiver's head while you are picking who to throw to.
--
--   ReceiverIcons.show(receivers, { primary = "Y", onPick = function(key, receiver) ... end })
--   ReceiverIcons.setPrimary("X")         -- the primary read pulses
--   ReceiverIcons.setCovered("RB", true)  -- dims a covered receiver
--   ReceiverIcons.hide()
--
-- Icons are about 30 px on screen (a touch bigger up close, a touch smaller
-- far away, eased so they never jump), sit 2.6 studs above the head and are
-- lifted by their own height so they never cover the player. They bob gently
-- upward only (still when Reduced Motion is on) and carry a small drop shadow
-- that stays inside the icon's own box. Xbox badges by default, PlayStation
-- glyphs when the last input was a PlayStation pad, number keys 1-5 for
-- keyboard players, and tappable badges on touch.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Theme = require(script.Parent.Parent.LineupLab.UI.Theme)
local CinematicGate = require(script.Parent.CinematicGate)

local ReceiverIcons = {}

export type PickHandler = (key: string, receiver: Model) -> ()
export type Options = {
	keys: { string }?,
	primary: string?,
	onPick: PickHandler?,
}
export type Style = "Xbox" | "PlayStation" | "Keyboard" | "Touch"

type Look = {
	color: Color3, -- Xbox badge colour
	text: Color3, -- letter colour on the Xbox badge
	glyph: string, -- PlayStation glyph
	glyphColor: Color3,
	pill: boolean, -- shoulder buttons are pill shaped
	keyCode: Enum.KeyCode?,
}

type Icon = {
	key: string,
	index: number,
	receiver: Model,
	anchor: BasePart,
	gui: BillboardGui,
	button: TextButton,
	pop: UIScale,
	holder: Frame, -- bobs, and scales with distance
	depth: UIScale,
	shadow: Frame,
	shadowCorner: UICorner,
	badge: Frame,
	corner: UICorner,
	stroke: UIStroke,
	gloss: UIGradient,
	pulse: UIScale,
	label: TextLabel,
	ring: Frame,
	ringCorner: UICorner,
	ringStroke: UIStroke,
	covered: boolean,
	primary: boolean,
	tweens: { Tween },
}

local DEFAULT_KEYS = { "X", "Y", "RB", "A", "B" }
local MAX_ICONS = 5
local ACTION = "LineupLabReceiverPick"
local PRIORITY = Enum.ContextActionPriority.High.Value + 100

local HEAD_OFFSET = 2.6 -- studs above the head
local ROOT_OFFSET = 4.1 -- studs above the HumanoidRootPart when there is no head
local BADGE = 30 -- badge size in pixels
local PILL = Vector2.new(42, 26)
local HIT = 46 -- tap area in pixels (at least Theme.MinTouch)
local SHADOW_DROP = 2.5 -- pixels the drop shadow sits below the badge

-- Distance scale and bob. The largest badge (pill, primary pulse, nearest
-- scale) plus its shadow still fits inside the HIT box, whose bottom edge is
-- the anchor point, so nothing ever reaches down over the player.
local NEAR, FAR = 18, 140 -- studs from the camera
local SCALE_NEAR, SCALE_FAR = 1.08, 0.86
local SCALE_EASE = 10 -- per second
local BOB_PX = 2.4 -- upward only
local BOB_PERIOD = 1.7 -- seconds

local DARK = Theme.Color.Background
local PS_BODY = Color3.fromHex("#16181F")

local LOOKS: { [string]: Look } = {
	A = {
		color = Color3.fromHex("#3DBE3F"),
		text = Theme.Color.White,
		glyph = "✕",
		glyphColor = Color3.fromHex("#7CB2E8"),
		pill = false,
		keyCode = Enum.KeyCode.ButtonA,
	},
	B = {
		color = Color3.fromHex("#E5323B"),
		text = Theme.Color.White,
		glyph = "◯",
		glyphColor = Color3.fromHex("#FF6B6B"),
		pill = false,
		keyCode = Enum.KeyCode.ButtonB,
	},
	X = {
		color = Color3.fromHex("#1F7FE0"),
		text = Theme.Color.White,
		glyph = "▢",
		glyphColor = Color3.fromHex("#E89BD0"),
		pill = false,
		keyCode = Enum.KeyCode.ButtonX,
	},
	Y = {
		color = Color3.fromHex("#F5C400"),
		text = DARK,
		glyph = "△",
		glyphColor = Color3.fromHex("#3EDDB0"),
		pill = false,
		keyCode = Enum.KeyCode.ButtonY,
	},
	RB = {
		color = Color3.fromHex("#D8DDE6"),
		text = DARK,
		glyph = "R1",
		glyphColor = Color3.fromHex("#D8DDE6"),
		pill = true,
		keyCode = Enum.KeyCode.ButtonR1,
	},
}

local FALLBACK_LOOK: Look = {
	color = Theme.Color.Raised,
	text = Theme.Color.Text,
	glyph = "?",
	glyphColor = Theme.Color.Text,
	pill = false,
	keyCode = nil,
}

local NUMBER_KEYS = {
	{ Enum.KeyCode.One, Enum.KeyCode.KeypadOne },
	{ Enum.KeyCode.Two, Enum.KeyCode.KeypadTwo },
	{ Enum.KeyCode.Three, Enum.KeyCode.KeypadThree },
	{ Enum.KeyCode.Four, Enum.KeyCode.KeypadFour },
	{ Enum.KeyCode.Five, Enum.KeyCode.KeypadFive },
}

local LETTER_FONT = Font.new("rbxasset://fonts/families/Montserrat.json", Enum.FontWeight.Black)
local GLYPH_FONT = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)

local POP_IN = TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FADE_OUT = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local DIM = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PULSE = TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
local RIPPLE = TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.Out, -1)
local PUNCH = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, true)

-- State ---------------------------------------------------------------------

local icons: { Icon } = {}
local byKey: { [string]: Icon } = {}
local keyToIndex: { [Enum.KeyCode]: string } = {}
local currentPick: PickHandler? = nil
local style: Style = "Xbox"
local styleConn: RBXScriptConnection? = nil
local motionConn: RBXScriptConnection? = nil
local still = false -- Reduced Motion: no bob
local bound = false

-- Input style ---------------------------------------------------------------

local function isPlayStationPad(): boolean
	-- On a PlayStation controller Roblox names the bottom face button "ButtonCross".
	local ok, name = pcall(function()
		return UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA)
	end)
	return ok and (name == "ButtonCross" or name == "Cross")
end

local function styleFor(inputType: Enum.UserInputType): Style?
	local name = inputType.Name
	if string.sub(name, 1, 7) == "Gamepad" then
		return if isPlayStationPad() then "PlayStation" else "Xbox"
	elseif inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif
		inputType == Enum.UserInputType.Keyboard
		or inputType == Enum.UserInputType.TextInput
		or string.sub(name, 1, 5) == "Mouse"
	then
		return "Keyboard"
	end
	return nil
end

local function detectStyle(): Style
	local fromLast = styleFor(UserInputService:GetLastInputType())
	if fromLast then
		return fromLast
	end
	if UserInputService.GamepadEnabled then
		return if isPlayStationPad() then "PlayStation" else "Xbox"
	end
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	end
	return "Keyboard"
end

-- Building icons ------------------------------------------------------------

local function lookFor(key: string): Look
	return LOOKS[key] or FALLBACK_LOOK
end

local function anchorFor(receiver: Model): (BasePart?, number)
	local head = receiver:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		return head, HEAD_OFFSET
	end
	local root = receiver:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root, ROOT_OFFSET
	end
	if receiver.PrimaryPart then
		return receiver.PrimaryPart, ROOT_OFFSET
	end
	return nil, 0
end

local function stopTweens(icon: Icon)
	for _, tween in icon.tweens do
		tween:Cancel()
	end
	table.clear(icon.tweens)
end

local function badgeSize(look: Look): Vector2
	if style == "Keyboard" then
		return Vector2.new(BADGE, BADGE)
	end
	return if look.pill then PILL else Vector2.new(BADGE, BADGE)
end

-- Colours, text and shape for the current input style and covered state.
local function applyLook(icon: Icon)
	local look = lookFor(icon.key)
	local size = badgeSize(look)
	icon.badge.Size = UDim2.fromOffset(size.X, size.Y)
	icon.ring.Size = icon.badge.Size
	icon.shadow.Size = icon.badge.Size

	local body: Color3
	local textColor: Color3
	local text: string
	local strokeColor = DARK

	if style == "PlayStation" then
		body = PS_BODY
		textColor = look.glyphColor
		text = look.glyph
		icon.label.FontFace = GLYPH_FONT
		icon.label.TextSize = if look.pill then 15 else 19
		strokeColor = look.glyphColor
	elseif style == "Keyboard" then
		body = Theme.Color.Raised
		textColor = Theme.Color.Text
		text = tostring(icon.index)
		icon.label.FontFace = LETTER_FONT
		icon.label.TextSize = 17
		strokeColor = look.color
	else
		body = look.color
		textColor = look.text
		text = icon.key
		icon.label.FontFace = LETTER_FONT
		icon.label.TextSize = if look.pill or #icon.key > 1 then 14 else 18
	end

	local corner = if style == "Keyboard" then UDim.new(0, 7) else UDim.new(0.5, 0)
	icon.corner.CornerRadius = corner
	icon.ringCorner.CornerRadius = corner
	icon.shadowCorner.CornerRadius = corner

	if icon.covered then
		body = body:Lerp(Color3.fromRGB(90, 96, 110), 0.55)
	end
	icon.badge.BackgroundColor3 = body
	icon.label.Text = text
	icon.label.TextColor3 = textColor
	icon.stroke.Color = strokeColor
	icon.stroke.Thickness = if style == "PlayStation" or style == "Keyboard" then 2 else 1.5

	local fade = if icon.covered then 0.45 else 0
	TweenService:Create(icon.badge, DIM, { BackgroundTransparency = fade }):Play()
	TweenService:Create(icon.label, DIM, { TextTransparency = fade }):Play()
	TweenService:Create(icon.stroke, DIM, { Transparency = if icon.covered then 0.6 else 0.15 }):Play()
	TweenService:Create(icon.shadow, DIM, { BackgroundTransparency = if icon.covered then 0.85 else 0.6 }):Play()
end

local function applyPrimary(icon: Icon)
	stopTweens(icon)
	icon.pulse.Scale = 1
	icon.ring.Visible = icon.primary and not icon.covered
	if not icon.ring.Visible then
		return
	end
	local base = icon.badge.Size
	icon.ring.Size = base
	icon.ringStroke.Transparency = 0
	local ripple = TweenService:Create(icon.ring, RIPPLE, {
		Size = UDim2.fromOffset(base.X.Offset + 16, base.Y.Offset + 16),
	})
	local rippleFade = TweenService:Create(icon.ringStroke, RIPPLE, { Transparency = 1 })
	local pulse = TweenService:Create(icon.pulse, PULSE, { Scale = 1.14 })
	table.insert(icon.tweens, ripple)
	table.insert(icon.tweens, rippleFade)
	table.insert(icon.tweens, pulse)
	ripple:Play()
	rippleFade:Play()
	pulse:Play()
end

local function firePick(key: string)
	local icon = byKey[key]
	local handler = currentPick
	if not icon then
		return
	end
	TweenService:Create(icon.pop, PUNCH, { Scale = 1.3 }):Play()
	if handler then
		local receiver = icon.receiver
		task.spawn(handler, key, receiver)
	end
end

local function buildIcon(key: string, index: number, receiver: Model, anchor: BasePart, offset: number): Icon
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = Instance.new("BillboardGui")
	gui.Name = "ReceiverIcon_" .. key
	gui.Adornee = anchor
	gui.Size = UDim2.fromOffset(HIT, HIT)
	-- Lift the icon by half its own height so its bottom edge sits at the
	-- anchor point: it can never overlap the player, even far away.
	gui.SizeOffset = Vector2.new(0, 0.5)
	gui.StudsOffsetWorldSpace = Vector3.new(0, offset, 0)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.MaxDistance = 400
	gui.ResetOnSpawn = false
	gui.Active = true
	gui.ClipsDescendants = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local button = Instance.new("TextButton")
	button.Name = "Hit"
	button.AnchorPoint = Vector2.new(0.5, 0.5)
	button.Position = UDim2.fromScale(0.5, 0.5)
	button.Size = UDim2.fromScale(1, 1)
	button.BackgroundTransparency = 1
	button.Text = ""
	button.AutoButtonColor = false
	button.Selectable = false
	button.Parent = gui

	local pop = Instance.new("UIScale")
	pop.Scale = 0
	pop.Parent = button

	-- Everything you see sits in a holder that bobs and scales with distance.
	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromScale(1, 1)
	holder.BackgroundTransparency = 1
	holder.Parent = button
	local depth = Instance.new("UIScale")
	depth.Parent = holder

	-- A small, soft drop shadow just under the badge.
	local shadow = Instance.new("Frame")
	shadow.Name = "Shadow"
	shadow.AnchorPoint = Vector2.new(0.5, 0.5)
	shadow.Position = UDim2.new(0.5, 0, 0.5, SHADOW_DROP)
	shadow.BackgroundColor3 = Color3.new(0, 0, 0)
	shadow.BackgroundTransparency = 0.6
	shadow.BorderSizePixel = 0
	shadow.ZIndex = 1
	shadow.Parent = holder
	local shadowCorner = Instance.new("UICorner")
	shadowCorner.Parent = shadow

	local ring = Instance.new("Frame")
	ring.Name = "Ring"
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale(0.5, 0.5)
	ring.BackgroundTransparency = 1
	ring.Visible = false
	ring.ZIndex = 2
	ring.Parent = holder
	local ringCorner = Instance.new("UICorner")
	ringCorner.Parent = ring
	local ringStroke = Instance.new("UIStroke")
	ringStroke.Color = Theme.Color.Accent
	ringStroke.Thickness = 2.5
	ringStroke.Parent = ring

	local badge = Instance.new("Frame")
	badge.Name = "Badge"
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.Position = UDim2.fromScale(0.5, 0.5)
	badge.BorderSizePixel = 0
	badge.ZIndex = 3
	badge.Parent = holder
	local corner = Instance.new("UICorner")
	corner.Parent = badge
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = badge
	-- Soft top gloss so the badge reads as a button, not a flat dot.
	local gloss = Instance.new("UIGradient")
	gloss.Rotation = 90
	gloss.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(190, 190, 190))
	gloss.Parent = badge
	local pulse = Instance.new("UIScale")
	pulse.Parent = badge

	local label = Instance.new("TextLabel")
	label.Name = "Key"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.ZIndex = 4
	label.Parent = badge

	local icon: Icon = {
		key = key,
		index = index,
		receiver = receiver,
		anchor = anchor,
		gui = gui,
		button = button,
		pop = pop,
		holder = holder,
		depth = depth,
		shadow = shadow,
		shadowCorner = shadowCorner,
		badge = badge,
		corner = corner,
		stroke = stroke,
		gloss = gloss,
		pulse = pulse,
		label = label,
		ring = ring,
		ringCorner = ringCorner,
		ringStroke = ringStroke,
		covered = false,
		primary = false,
		tweens = {},
	}

	button.Activated:Connect(function()
		firePick(key)
	end)

	applyLook(icon)
	-- hidden while a cutscene is on screen (see CinematicGate below)
	gui.Enabled = not CinematicGate.isActive()
	gui.Parent = playerGui
	return icon
end

-- Motion -------------------------------------------------------------------

local function reducedMotion(): boolean
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

-- Eases each icon's scale toward its distance target and bobs it upward.
-- Skipped while a cutscene hides the icons.
local function stepMotion(dt: number)
	if CinematicGate.isActive() then
		return
	end
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local eye = camera.CFrame.Position
	local ease = math.min(1, dt * SCALE_EASE)
	local now = os.clock()
	for _, icon in icons do
		if icon.anchor.Parent then
			local far = math.clamp(((icon.anchor.Position - eye).Magnitude - NEAR) / (FAR - NEAR), 0, 1)
			local target = SCALE_NEAR + (SCALE_FAR - SCALE_NEAR) * far
			icon.depth.Scale += (target - icon.depth.Scale) * ease
		end
		local bob = 0
		if not still then
			local phase = (now / BOB_PERIOD + icon.index * 0.17) * 2 * math.pi
			bob = BOB_PX * 0.5 * (1 - math.cos(phase))
		end
		icon.holder.Position = UDim2.new(0.5, 0, 0.5, -bob)
	end
end

local function startMotion()
	still = reducedMotion()
	stepMotion(1) -- start at the right size, no zoom on the first frame
	if not motionConn then
		motionConn = RunService.RenderStepped:Connect(stepMotion)
	end
end

local function stopMotion()
	if motionConn then
		motionConn:Disconnect()
		motionConn = nil
	end
end

-- Input binding -------------------------------------------------------------

local function onAction(_name: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	local key = keyToIndex[input.KeyCode]
	if key and byKey[key] then
		firePick(key)
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end

local function bind()
	table.clear(keyToIndex)
	local codes: { Enum.KeyCode } = {}
	for _, icon in icons do
		local look = lookFor(icon.key)
		if look.keyCode then
			keyToIndex[look.keyCode] = icon.key
			table.insert(codes, look.keyCode)
		end
		local numbers = NUMBER_KEYS[icon.index]
		if numbers then
			for _, code in numbers do
				keyToIndex[code] = icon.key
				table.insert(codes, code)
			end
		end
	end
	if #codes > 0 then
		ContextActionService:BindActionAtPriority(ACTION, onAction, false, PRIORITY, table.unpack(codes))
		bound = true
	end
end

local function unbind()
	if bound then
		ContextActionService:UnbindAction(ACTION)
		bound = false
	end
	table.clear(keyToIndex)
end

local function refreshStyle()
	local newStyle = detectStyle()
	if newStyle == style then
		return
	end
	style = newStyle
	for _, icon in icons do
		applyLook(icon)
		applyPrimary(icon)
	end
end

-- Public API ----------------------------------------------------------------

local function destroyIcon(icon: Icon, fade: boolean)
	stopTweens(icon)
	if not fade then
		icon.gui:Destroy()
		return
	end
	TweenService:Create(icon.pop, FADE_OUT, { Scale = 0.6 }):Play()
	TweenService:Create(icon.badge, FADE_OUT, { BackgroundTransparency = 1 }):Play()
	TweenService:Create(icon.label, FADE_OUT, { TextTransparency = 1 }):Play()
	TweenService:Create(icon.stroke, FADE_OUT, { Transparency = 1 }):Play()
	TweenService:Create(icon.shadow, FADE_OUT, { BackgroundTransparency = 1 }):Play()
	icon.ring.Visible = false
	task.delay(FADE_OUT.Time + 0.02, function()
		icon.gui:Destroy()
	end)
end

-- Hides every icon (fading out) and releases the controls.
function ReceiverIcons.hide()
	unbind()
	stopMotion()
	if styleConn then
		styleConn:Disconnect()
		styleConn = nil
	end
	for _, icon in icons do
		destroyIcon(icon, true)
	end
	table.clear(icons)
	table.clear(byKey)
	currentPick = nil
end

-- Shows one icon per receiver, in order, up to 5. Receivers without a Head,
-- HumanoidRootPart or PrimaryPart are skipped but still use up their key, so
-- the mapping stays the same as the play art.
function ReceiverIcons.show(receivers: { Model }, opts: Options?)
	ReceiverIcons.hide()
	local options: Options = opts or {}
	local keys = options.keys or DEFAULT_KEYS
	currentPick = options.onPick
	style = detectStyle()

	local count = math.min(#receivers, #keys, MAX_ICONS)
	for index = 1, count do
		local receiver = receivers[index]
		local key = keys[index]
		local anchor, offset = anchorFor(receiver)
		if anchor and not byKey[key] then
			local icon = buildIcon(key, index, receiver, anchor, offset)
			table.insert(icons, icon)
			byKey[key] = icon
			task.delay((index - 1) * 0.04, function()
				if byKey[key] == icon then
					TweenService:Create(icon.pop, POP_IN, { Scale = 1 }):Play()
				end
			end)
		end
	end

	if #icons == 0 then
		return
	end
	if not CinematicGate.isActive() then
		bind()
	end
	styleConn = UserInputService.LastInputTypeChanged:Connect(refreshStyle)
	startMotion()
	if options.primary then
		ReceiverIcons.setPrimary(options.primary)
	end
end

-- Marks the primary read: it pulses with a gold ripple. Pass nil to clear.
function ReceiverIcons.setPrimary(key: string?)
	for _, icon in icons do
		local isPrimary = icon.key == key
		if icon.primary ~= isPrimary then
			icon.primary = isPrimary
			applyPrimary(icon)
		end
	end
end

-- Dims a receiver's icon when they are covered, if the game knows.
function ReceiverIcons.setCovered(key: string, covered: boolean)
	local icon = byKey[key]
	if not icon or icon.covered == covered then
		return
	end
	icon.covered = covered
	applyLook(icon)
	applyPrimary(icon)
end

-- Cutscenes: while PlayerGui.CinematicOverlay is up the icons are hidden
-- and their buttons released (so a press doesn't throw mid-cutscene); they
-- come back, still bound to the same receivers, when it closes.
CinematicGate.onChange(function(cutscene: boolean)
	for _, icon in icons do
		icon.gui.Enabled = not cutscene
	end
	if cutscene then
		unbind()
	elseif #icons > 0 and not bound then
		bind()
	end
end)

-- True while icons are on screen.
function ReceiverIcons.isShown(): boolean
	return #icons > 0
end

-- The input style the icons are drawn in right now.
function ReceiverIcons.getStyle(): Style
	return style
end

return ReceiverIcons
