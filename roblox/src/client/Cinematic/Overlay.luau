--!strict
-- The cutscene screen layer: film bars, fade to black, title card, subtitles
-- and a hold-to-skip button. Everything is sized with Scale so it fits phones
-- and monitors alike, text sits inside the picture (never under the film
-- bars), and the bars follow the screen if a phone is turned.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local Overlay = {}

local BAR_HEIGHT = 0.11 -- fallback share of screen height for each film bar
local CINEMA_ASPECT = 2.39 -- the widescreen shape of most feature films
local TYPE_SPEED = 0.035 -- seconds per letter for the location caption
local SKIP_HOLD_SECONDS = 0.8
local SKIP_ACTION = "LineupLabCinematicSkip"
-- a subtitle stays up at least long enough to read at a relaxed pace
local READ_BASE = 1.1
local READ_PER_LETTER = 0.045
local ACCENT = Color3.fromRGB(255, 200, 61) -- Lineup Lab gold

local HEAVY = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)
local MEDIUM = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)

local QUICK = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local Quality = require(script.Parent.Quality)

type Elements = {
	gui: ScreenGui,
	topBar: Frame,
	bottomBar: Frame,
	fade: Frame,
	title: CanvasGroup,
	titleScale: UIScale,
	titleText: TextLabel,
	titleSub: TextLabel,
	titleRule: Frame,
	titleShade: Frame,
	subtitle: CanvasGroup,
	subtitleText: TextLabel,
	subtitleOffset: UIPadding,
	skip: CanvasGroup,
	skipButton: TextButton,
	skipFill: Frame,
	vignetteX: Frame,
	vignetteY: Frame,
	flash: Frame,
	location: TextLabel,
	locationBar: Frame,
}

local elements: Elements? = nil
local skipGeneration = 0
local fadeTarget = 0 -- where the fade is headed: 1 black, 0 clear
local liveTweens: { [Instance]: Tween } = {}
local barsOn = false
local viewportConnection: RBXScriptConnection? = nil

local function tween(instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local previous = liveTweens[instance]
	if previous then
		previous:Cancel()
	end
	local t = TweenService:Create(instance, info, goal)
	liveTweens[instance] = t
	t:Play()
	return t
end

-- Sets properties right away, stopping any tween that would overwrite them.
local function set(instance: Instance, props: { [string]: any })
	local previous = liveTweens[instance]
	if previous then
		previous:Cancel()
		liveTweens[instance] = nil
	end
	for key, value in props do
		(instance :: any)[key] = value
	end
end

local function make<T>(className: string, props: { [string]: any }, parent: Instance?): T
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return (instance :: any) :: T
end

local function build(): Elements
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local gui = make("ScreenGui", {
		Name = "CinematicOverlay",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = 1000,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Enabled = false,
	}, playerGui) :: ScreenGui

	local topBar = make("Frame", {
		Name = "TopBar",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromScale(0, 0),
		Size = UDim2.fromScale(1, 0),
		ZIndex = 5,
	}, gui) :: Frame

	local bottomBar = make("Frame", {
		Name = "BottomBar",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		ZIndex = 5,
	}, gui) :: Frame

	-- Darkened screen edges, the way a film lens falls off. Two gradients, one
	-- across and one down, so the corners end up darkest.
	local function vignette(name: string, rotation: number): Frame
		local frame = make("Frame", {
			Name = name,
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 2,
		}, gui) :: Frame
		make("UIGradient", {
			Rotation = rotation,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.45),
				NumberSequenceKeypoint.new(0.22, 1),
				NumberSequenceKeypoint.new(0.78, 1),
				NumberSequenceKeypoint.new(1, 0.45),
			}),
		}, frame)
		return frame
	end
	local vignetteX = vignette("VignetteX", 0)
	local vignetteY = vignette("VignetteY", 90)

	local flash = make("Frame", {
		Name = "Flash",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 9,
	}, gui) :: Frame

	-- Typed-out caption, top left under the film bar, clear of subtitles,
	-- with a thin gold bar in front of it like a broadcast caption
	local locationBar = make("Frame", {
		Name = "LocationBar",
		BackgroundColor3 = ACCENT,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(0.042, BAR_HEIGHT + 0.04),
		Size = UDim2.new(0, 3, 0.045, 0),
		ZIndex = 20,
	}, gui) :: Frame
	local location = make("TextLabel", {
		Name = "Location",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromScale(0.05, BAR_HEIGHT + 0.04),
		Size = UDim2.fromScale(0.62, 0.045),
		FontFace = MEDIUM,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(235, 235, 235),
		TextTransparency = 1,
		TextStrokeColor3 = Color3.new(0, 0, 0),
		TextStrokeTransparency = 1,
		Text = "",
		ZIndex = 20,
	}, gui) :: TextLabel
	make("UITextSizeConstraint", { MaxTextSize = 24, MinTextSize = 12 }, location)

	local fade = make("Frame", {
		Name = "Fade",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 10,
	}, gui) :: Frame

	-- A soft dark band behind the title so it reads over bright stadium lights
	local titleShade = make("Frame", {
		Name = "TitleShade",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.46),
		Size = UDim2.fromScale(1, 0.42),
		ZIndex = 19,
	}, gui) :: Frame
	make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, titleShade)

	-- Title card
	local title = make("CanvasGroup", {
		Name = "Title",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.46),
		Size = UDim2.fromScale(0.8, 0.3),
		GroupTransparency = 1,
		ZIndex = 20,
	}, gui) :: CanvasGroup
	local titleScale = make("UIScale", { Scale = 1 }, title) :: UIScale
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Vertical,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0.04, 0),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, title)
	local titleText = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.55),
		FontFace = HEAVY,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
		LayoutOrder = 1,
		Text = "",
	}, title) :: TextLabel
	make("UITextSizeConstraint", { MaxTextSize = 110, MinTextSize = 28 }, titleText)
	make("UIStroke", { Thickness = 2, Transparency = 0.55, Color = Color3.new(0, 0, 0) }, titleText)
	local titleRule = make("Frame", {
		Name = "Rule",
		BackgroundColor3 = ACCENT,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0.28, 0.012),
		LayoutOrder = 2,
	}, title) :: Frame
	local titleSub = make("TextLabel", {
		Name = "Sub",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0.18),
		FontFace = MEDIUM,
		TextScaled = true,
		TextColor3 = Color3.fromRGB(225, 230, 240),
		LayoutOrder = 3,
		Text = "",
	}, title) :: TextLabel
	make("UITextSizeConstraint", { MaxTextSize = 34, MinTextSize = 14 }, titleSub)

	-- Subtitle, sits just above the bottom film bar
	local subtitle = make("CanvasGroup", {
		Name = "Subtitle",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1 - BAR_HEIGHT - 0.03),
		Size = UDim2.fromScale(0.8, 0.09),
		GroupTransparency = 1,
		ZIndex = 20,
	}, gui) :: CanvasGroup
	local subtitleShade = make("Frame", {
		Name = "Shade",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
	}, subtitle) :: Frame
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, 0.6),
			NumberSequenceKeypoint.new(0.8, 0.6),
			NumberSequenceKeypoint.new(1, 1),
		}),
	}, subtitleShade)
	-- slides the line up a few pixels as it appears
	local subtitleOffset = make("UIPadding", { PaddingTop = UDim.new(0, 6) }, subtitle) :: UIPadding
	local subtitleText = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.84),
		FontFace = MEDIUM,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "",
		ZIndex = 2,
	}, subtitle) :: TextLabel
	make("UITextSizeConstraint", { MaxTextSize = 30, MinTextSize = 14 }, subtitleText)
	make("UIStroke", { Thickness = 1.5, Transparency = 0.4, Color = Color3.new(0, 0, 0) }, subtitleText)

	-- Hold-to-skip, inside the bottom bar on the right, clear of the home bar
	local skip = make("CanvasGroup", {
		Name = "Skip",
		BackgroundColor3 = Color3.fromRGB(20, 20, 24),
		BackgroundTransparency = 0.35,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(0.97, 1 - BAR_HEIGHT / 2),
		Size = UDim2.fromScale(0.5, BAR_HEIGHT * 0.62),
		GroupTransparency = 1,
		Visible = false,
		ZIndex = 30,
	}, gui) :: CanvasGroup
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, skip)
	-- the bar sets the height; the width follows
	make("UIAspectRatioConstraint", { AspectRatio = 4, DominantAxis = Enum.DominantAxis.Height }, skip)
	make("UISizeConstraint", { MinSize = Vector2.new(88, 22), MaxSize = Vector2.new(220, 55) }, skip)
	local skipFill = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.75,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
	}, skip) :: Frame
	local skipButton = make("TextButton", {
		Name = "Button",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = MEDIUM,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "Hold to skip",
		AutoButtonColor = false,
	}, skip) :: TextButton
	make("UIPadding", {
		PaddingTop = UDim.new(0.22, 0),
		PaddingBottom = UDim.new(0.22, 0),
		PaddingLeft = UDim.new(0.1, 0),
		PaddingRight = UDim.new(0.1, 0),
	}, skipButton)

	return {
		gui = gui,
		topBar = topBar,
		bottomBar = bottomBar,
		fade = fade,
		title = title,
		titleScale = titleScale,
		titleText = titleText,
		titleSub = titleSub,
		titleRule = titleRule,
		titleShade = titleShade,
		subtitle = subtitle,
		subtitleText = subtitleText,
		subtitleOffset = subtitleOffset,
		skip = skip,
		skipButton = skipButton,
		skipFill = skipFill,
		vignetteX = vignetteX,
		vignetteY = vignetteY,
		flash = flash,
		location = location,
		locationBar = locationBar,
	}
end

-- Bar height that turns this screen into a 2.39:1 film frame. Kept within
-- limits so tall phone screens don't lose half the picture.
local function barHeight(): number
	local viewport = workspace.CurrentCamera.ViewportSize
	if viewport.X <= 0 or viewport.Y <= 0 then
		return BAR_HEIGHT
	end
	local pictureHeight = viewport.X / CINEMA_ASPECT
	local share = (1 - pictureHeight / viewport.Y) / 2
	return math.clamp(share, 0.07, 0.14)
end

local function get(): Elements
	if not elements or not elements.gui.Parent then
		elements = build()
	end
	return elements :: Elements
end

function Overlay.show(startBlack: boolean)
	local e = get()
	e.fade.BackgroundTransparency = if startBlack then 0 else 1
	fadeTarget = if startBlack then 1 else 0
	e.gui.Enabled = true
end

-- to = 1 is a black screen, 0 is clear
function Overlay.fade(to: number, time: number): number
	local e = get()
	fadeTarget = to
	if time <= 0 then
		set(e.fade, { BackgroundTransparency = 1 - to })
		return 0
	end
	tween(e.fade, TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
		BackgroundTransparency = 1 - to,
	})
	return time
end

-- Puts captions just inside the picture for bars of `height`.
local function placeForBars(e: Elements, height: number)
	e.subtitle.Position = UDim2.fromScale(0.5, 1 - height - 0.03)
	e.location.Position = UDim2.fromScale(0.05, height + 0.04)
	e.locationBar.Position = UDim2.fromScale(0.042, height + 0.04)
	e.skip.Position = UDim2.fromScale(0.97, 1 - height / 2)
	e.skip.Size = UDim2.fromScale(0.5, height * 0.62)
end

local function watchViewport(on: boolean)
	if viewportConnection then
		viewportConnection:Disconnect()
		viewportConnection = nil
	end
	if not on then
		return
	end
	-- a phone turned mid-cutscene keeps a proper film frame
	viewportConnection = workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		local e = elements
		if not e or not barsOn then
			return
		end
		local height = barHeight()
		placeForBars(e, height)
		set(e.topBar, { Size = UDim2.fromScale(1, height) })
		set(e.bottomBar, { Size = UDim2.fromScale(1, height) })
	end)
end

function Overlay.letterbox(on: boolean, time: number): number
	local e = get()
	barsOn = on
	watchViewport(on)
	local height = if on then barHeight() else 0
	local size = UDim2.fromScale(1, height)
	if on then
		-- keep captions just above the bottom bar and the skip button inside it
		placeForBars(e, height)
	end
	if time <= 0 then
		set(e.topBar, { Size = size })
		set(e.bottomBar, { Size = size })
		return 0
	end
	local info = TweenInfo.new(time, Enum.EasingStyle.Quart, Enum.EasingDirection.InOut)
	tween(e.topBar, info, { Size = size })
	tween(e.bottomBar, info, { Size = size })
	return time
end

-- Shows a title card and returns how long it stays on screen in total.
-- The title settles in, the gold rule draws out under it, then the line
-- underneath fades up, the way a film's title card is built.
function Overlay.title(text: string, subtext: string?, inTime: number, hold: number): number
	local e = get()
	local calm = Quality.reducedMotion()
	local hasSub = subtext ~= nil and subtext ~= ""
	e.titleText.Text = text
	e.titleSub.Text = subtext or ""
	e.titleSub.Visible = hasSub
	e.titleRule.Visible = hasSub
	set(e.title, { GroupTransparency = 1 })
	set(e.titleScale, { Scale = if calm then 1 else 1.08 })
	set(e.titleRule, { Size = UDim2.fromScale(0, 0.012) })
	set(e.titleSub, { TextTransparency = 1 })

	tween(e.title, TweenInfo.new(inTime, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { GroupTransparency = 0 })
	tween(e.titleShade, TweenInfo.new(inTime, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0,
	})
	if not calm then
		tween(e.titleScale, TweenInfo.new(inTime + hold, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Scale = 1,
		})
	end
	if hasSub then
		local subDelay = math.min(inTime * 0.6, 0.35)
		tween(e.titleRule, TweenInfo.new(inTime + 0.2, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(0.28, 0.012),
		})
		task.delay(subDelay, function()
			if e.titleText.Text == text then
				tween(e.titleSub, TweenInfo.new(0.4, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					TextTransparency = 0,
				})
			end
		end)
	end
	task.delay(inTime + hold, function()
		if e.titleText.Text == text then
			local out = TweenInfo.new(inTime * 0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
			tween(e.title, out, { GroupTransparency = 1 })
			tween(e.titleShade, out, { BackgroundTransparency = 1 })
		end
	end)
	return inTime * 1.8 + hold
end

-- Shows a line of dialogue. It stays up at least long enough to read.
function Overlay.subtitle(text: string, hold: number): number
	local e = get()
	local letters = utf8.len(text) or #text
	hold = math.max(hold, READ_BASE + letters * READ_PER_LETTER)
	e.subtitleText.Text = text
	set(e.subtitleOffset, { PaddingTop = UDim.new(0, if Quality.reducedMotion() then 0 else 6) })
	tween(e.subtitle, QUICK, { GroupTransparency = 0 })
	tween(e.subtitleOffset, TweenInfo.new(0.5, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		PaddingTop = UDim.new(0, 0),
	})
	task.delay(QUICK.Time + hold, function()
		if e.subtitleText.Text == text then
			tween(e.subtitle, QUICK, { GroupTransparency = 1 })
		end
	end)
	return QUICK.Time * 2 + hold
end

-- Turns on the hold-to-skip button. `onSkip` runs once when the hold
-- completes. Works by touch, mouse, Space/Enter and gamepad A. Returns a
-- function that removes the button.
function Overlay.enableSkip(onSkip: () -> ()): () -> ()
	local e = get()
	skipGeneration += 1
	local generation = skipGeneration
	e.skip.Visible = true
	e.skipFill.Size = UDim2.fromScale(0, 1)
	local lastInput = UserInputService:GetLastInputType()
	local usingGamepad = string.find(lastInput.Name, "Gamepad") ~= nil
	e.skipButton.Text = if usingGamepad
		then "Hold A to skip"
		elseif UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "Hold to skip"
		else "Hold Space to skip"
	tween(e.skip, QUICK, { GroupTransparency = 0 })

	local holding = false
	local heldFor = 0
	local fired = false
	local connections: { RBXScriptConnection } = {}

	local function setHolding(value: boolean)
		holding = value
		if not value and not fired then
			heldFor = 0
			tween(e.skipFill, QUICK, { Size = UDim2.fromScale(0, 1) })
		end
	end

	table.insert(
		connections,
		e.skipButton.InputBegan:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				setHolding(true)
			end
		end)
	)
	table.insert(
		connections,
		e.skipButton.InputEnded:Connect(function(input)
			if
				input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch
			then
				setHolding(false)
			end
		end)
	)

	ContextActionService:BindActionAtPriority(SKIP_ACTION, function(_, state)
		if state == Enum.UserInputState.Begin then
			setHolding(true)
		elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
			setHolding(false)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Space, Enum.KeyCode.Return, Enum.KeyCode.ButtonA)

	table.insert(
		connections,
		RunService.RenderStepped:Connect(function(dt)
			if not holding or fired then
				return
			end
			heldFor += dt
			local progress = math.clamp(heldFor / SKIP_HOLD_SECONDS, 0, 1)
			e.skipFill.Size = UDim2.fromScale(progress, 1)
			if progress >= 1 then
				fired = true
				onSkip()
			end
		end)
	)

	return function()
		for _, connection in connections do
			connection:Disconnect()
		end
		table.clear(connections)
		ContextActionService:UnbindAction(SKIP_ACTION)
		tween(e.skip, QUICK, { GroupTransparency = 1 })
		task.delay(QUICK.Time, function()
			if generation == skipGeneration then
				e.skip.Visible = false
			end
		end)
	end
end

function Overlay.vignette(on: boolean, time: number)
	local e = get()
	local goal = { BackgroundTransparency = if on then 0 else 1 }
	if time <= 0 then
		set(e.vignetteX, goal)
		set(e.vignetteY, goal)
		return
	end
	local info = TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	tween(e.vignetteX, info, goal)
	tween(e.vignetteY, info, goal)
end

-- A bright flash that fades out. Returns a short beat so the next step can
-- land on the flash, like a cut on impact.
function Overlay.flash(color: Color3?, time: number): number
	local e = get()
	e.flash.BackgroundColor3 = color or Color3.new(1, 1, 1)
	-- a gentler flash for players who asked for less motion
	set(e.flash, { BackgroundTransparency = if Quality.reducedMotion() then 0.55 else 0.05 })
	tween(e.flash, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
	return time * 0.35
end

-- Types a caption out letter by letter, holds it, then fades it. Returns how
-- long it stays up.
function Overlay.location(text: string, hold: number): number
	local e = get()
	local label = e.location
	label.Text = text
	label.MaxVisibleGraphemes = 0
	set(label, { TextTransparency = 0, TextStrokeTransparency = 0.65 })
	set(e.locationBar, { BackgroundTransparency = 1, Size = UDim2.new(0, 3, 0, 0) })
	tween(e.locationBar, TweenInfo.new(0.3, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0,
		Size = UDim2.new(0, 3, 0.045, 0),
	})
	local count = utf8.len(text) or #text
	task.spawn(function()
		for i = 1, count do
			if label.Text ~= text then
				return
			end
			label.MaxVisibleGraphemes = i
			task.wait(TYPE_SPEED)
		end
		label.MaxVisibleGraphemes = -1
	end)
	local typing = count * TYPE_SPEED
	task.delay(typing + hold, function()
		if label.Text == text then
			tween(label, QUICK, { TextTransparency = 1, TextStrokeTransparency = 1 })
			tween(e.locationBar, QUICK, { BackgroundTransparency = 1 })
		end
	end)
	return typing + hold + QUICK.Time
end

-- True when the screen is black or fading to black.
function Overlay.isBlack(): boolean
	return fadeTarget >= 0.5
end

-- Clears titles and subtitles right away (used when skipping).
function Overlay.clearText()
	local e = get()
	e.titleText.Text = ""
	e.subtitleText.Text = ""
	e.location.Text = ""
	set(e.location, { TextTransparency = 1, TextStrokeTransparency = 1 })
	tween(e.locationBar, QUICK, { BackgroundTransparency = 1 })
	tween(e.title, QUICK, { GroupTransparency = 1 })
	tween(e.titleShade, QUICK, { BackgroundTransparency = 1 })
	tween(e.subtitle, QUICK, { GroupTransparency = 1 })
end

function Overlay.hide()
	local e = get()
	e.gui.Enabled = false
	barsOn = false
	watchViewport(false)
	set(e.topBar, { Size = UDim2.fromScale(1, 0) })
	set(e.bottomBar, { Size = UDim2.fromScale(1, 0) })
	set(e.fade, { BackgroundTransparency = 1 })
	fadeTarget = 0
	set(e.title, { GroupTransparency = 1 })
	set(e.titleShade, { BackgroundTransparency = 1 })
	set(e.subtitle, { GroupTransparency = 1 })
	set(e.skip, { Visible = false })
	set(e.vignetteX, { BackgroundTransparency = 1 })
	set(e.vignetteY, { BackgroundTransparency = 1 })
	set(e.flash, { BackgroundTransparency = 1 })
	set(e.location, { TextTransparency = 1, TextStrokeTransparency = 1 })
	set(e.locationBar, { BackgroundTransparency = 1 })
end

return Overlay
