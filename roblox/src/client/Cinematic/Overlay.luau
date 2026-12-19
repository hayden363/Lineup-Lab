--!strict
-- The cutscene screen layer: film bars, fade to black, title card, subtitles
-- and a hold-to-skip button. Everything is sized with Scale so it fits phones
-- and monitors alike.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local Overlay = {}

local BAR_HEIGHT = 0.11 -- share of screen height for each film bar
local SKIP_HOLD_SECONDS = 0.8
local SKIP_ACTION = "LineupLabCinematicSkip"

local HEAVY = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)
local MEDIUM = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)

local QUICK = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type Elements = {
	gui: ScreenGui,
	topBar: Frame,
	bottomBar: Frame,
	fade: Frame,
	title: CanvasGroup,
	titleScale: UIScale,
	titleText: TextLabel,
	titleSub: TextLabel,
	subtitle: CanvasGroup,
	subtitleText: TextLabel,
	skip: CanvasGroup,
	skipButton: TextButton,
	skipFill: Frame,
}

local elements: Elements? = nil
local skipGeneration = 0
local liveTweens: { [Instance]: Tween } = {}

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

	local fade = make("Frame", {
		Name = "Fade",
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 10,
	}, gui) :: Frame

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
	make("Frame", {
		Name = "Rule",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0.28, 0.012),
		LayoutOrder = 2,
	}, title)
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
		Size = UDim2.fromScale(0.8, 0.07),
		GroupTransparency = 1,
		ZIndex = 20,
	}, gui) :: CanvasGroup
	local subtitleText = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		FontFace = MEDIUM,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
		Text = "",
	}, subtitle) :: TextLabel
	make("UITextSizeConstraint", { MaxTextSize = 30, MinTextSize = 14 }, subtitleText)
	make("UIStroke", { Thickness = 1.5, Transparency = 0.4, Color = Color3.new(0, 0, 0) }, subtitleText)

	-- Hold-to-skip, inside the bottom bar on the right, clear of the home bar
	local skip = make("CanvasGroup", {
		Name = "Skip",
		BackgroundColor3 = Color3.fromRGB(20, 20, 24),
		BackgroundTransparency = 0.35,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(0.97, 0.955),
		Size = UDim2.fromScale(0.16, 0.06),
		GroupTransparency = 1,
		Visible = false,
		ZIndex = 30,
	}, gui) :: CanvasGroup
	make("UICorner", { CornerRadius = UDim.new(0.5, 0) }, skip)
	make("UIAspectRatioConstraint", { AspectRatio = 4 }, skip)
	make("UISizeConstraint", { MinSize = Vector2.new(120, 30), MaxSize = Vector2.new(220, 55) }, skip)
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
		subtitle = subtitle,
		subtitleText = subtitleText,
		skip = skip,
		skipButton = skipButton,
		skipFill = skipFill,
	}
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
	e.gui.Enabled = true
end

-- to = 1 is a black screen, 0 is clear
function Overlay.fade(to: number, time: number): number
	local e = get()
	if time <= 0 then
		e.fade.BackgroundTransparency = 1 - to
		return 0
	end
	tween(e.fade, TweenInfo.new(time, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
		BackgroundTransparency = 1 - to,
	})
	return time
end

function Overlay.letterbox(on: boolean, time: number): number
	local e = get()
	local size = UDim2.fromScale(1, if on then BAR_HEIGHT else 0)
	if time <= 0 then
		e.topBar.Size = size
		e.bottomBar.Size = size
		return 0
	end
	local info = TweenInfo.new(time, Enum.EasingStyle.Quart, Enum.EasingDirection.InOut)
	tween(e.topBar, info, { Size = size })
	tween(e.bottomBar, info, { Size = size })
	return time
end

-- Shows a title card and returns how long it stays on screen in total.
function Overlay.title(text: string, subtext: string?, inTime: number, hold: number): number
	local e = get()
	e.titleText.Text = text
	e.titleSub.Text = subtext or ""
	e.titleSub.Visible = subtext ~= nil and subtext ~= ""
	e.title.GroupTransparency = 1
	e.titleScale.Scale = 1.08
	-- slow settle in, like a film title
	tween(e.title, TweenInfo.new(inTime, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { GroupTransparency = 0 })
	tween(e.titleScale, TweenInfo.new(inTime + hold, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 })
	task.delay(inTime + hold, function()
		if e.titleText.Text == text then
			tween(e.title, TweenInfo.new(inTime * 0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				GroupTransparency = 1,
			})
		end
	end)
	return inTime * 1.8 + hold
end

function Overlay.subtitle(text: string, hold: number): number
	local e = get()
	e.subtitleText.Text = text
	tween(e.subtitle, QUICK, { GroupTransparency = 0 })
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
	e.skipButton.Text = if UserInputService.TouchEnabled then "Hold to skip" else "Hold Space to skip"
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

-- Clears titles and subtitles right away (used when skipping).
function Overlay.clearText()
	local e = get()
	e.titleText.Text = ""
	e.subtitleText.Text = ""
	tween(e.title, QUICK, { GroupTransparency = 1 })
	tween(e.subtitle, QUICK, { GroupTransparency = 1 })
end

function Overlay.hide()
	local e = get()
	e.gui.Enabled = false
	e.topBar.Size = UDim2.fromScale(1, 0)
	e.bottomBar.Size = UDim2.fromScale(1, 0)
	e.fade.BackgroundTransparency = 1
	e.title.GroupTransparency = 1
	e.subtitle.GroupTransparency = 1
	e.skip.Visible = false
end

return Overlay
