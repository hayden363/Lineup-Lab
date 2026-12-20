--!strict
-- Small building blocks every Lineup Lab screen uses: instance creation,
-- panels, labels, buttons with press feel, and tweens that never fight.

local TweenService = game:GetService("TweenService")

local Theme = require(script.Parent.Theme)

local Kit = {}

local liveTweens: { [Instance]: Tween } = {}

-- Tweens `instance` to `goal`, cancelling any tween already running on it.
function Kit.tween(instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local previous = liveTweens[instance]
	if previous then
		previous:Cancel()
	end
	local tween = TweenService:Create(instance, info, goal)
	liveTweens[instance] = tween
	tween.Completed:Once(function()
		if liveTweens[instance] == tween then
			liveTweens[instance] = nil
		end
	end)
	tween:Play()
	return tween
end

-- Creates an instance with properties. Children can be passed in `children`.
function Kit.new<T>(className: string, props: { [string]: any }?, children: { Instance }?): T
	local instance = Instance.new(className)
	local parent: Instance? = nil
	if props then
		for key, value in props do
			if key == "Parent" then
				parent = value
			else
				(instance :: any)[key] = value
			end
		end
	end
	if children then
		for _, child in children do
			child.Parent = instance
		end
	end
	if parent then
		instance.Parent = parent
	end
	return (instance :: any) :: T
end

function Kit.corner(radius: number): UICorner
	return Kit.new("UICorner", { CornerRadius = UDim.new(0, radius) })
end

function Kit.stroke(color: Color3, thickness: number, transparency: number?): UIStroke
	return Kit.new("UIStroke", {
		Color = color,
		Thickness = thickness,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

function Kit.padding(scale: number): UIPadding
	local pad = UDim.new(scale, 0)
	return Kit.new("UIPadding", { PaddingTop = pad, PaddingBottom = pad, PaddingLeft = pad, PaddingRight = pad })
end

function Kit.gradient(top: Color3, bottom: Color3, rotation: number?): UIGradient
	return Kit.new("UIGradient", {
		Color = ColorSequence.new(top, bottom),
		Rotation = rotation or 90,
	})
end

-- An opaque panel with the theme's corner, stroke and a subtle top-to-bottom
-- shade. Opaque on purpose: see-through stacked panels are hard to read.
function Kit.panel(props: { [string]: any }?): Frame
	local frame = Kit.new("Frame", {
		BackgroundColor3 = Theme.Color.Panel,
		BorderSizePixel = 0,
	}, {
		Kit.corner(Theme.Radius.Panel),
		Kit.stroke(Theme.Color.Divider, Theme.Stroke.Panel),
		Kit.gradient(Color3.new(1, 1, 1), Color3.fromRGB(235, 235, 235)),
	}) :: Frame
	if props then
		for key, value in props do
			(frame :: any)[key] = value
		end
	end
	return frame
end

export type LabelStyle = "Display" | "Heading" | "Body" | "BodyBold"

function Kit.label(text: string, style: LabelStyle, maxSize: number, props: { [string]: any }?): TextLabel
	local label = Kit.new("TextLabel", {
		BackgroundTransparency = 1,
		Text = text,
		FontFace = Theme.Font[style],
		TextColor3 = Theme.Color.Text,
		TextScaled = true,
		TextWrapped = true,
	}, {
		Kit.new("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = math.min(12, maxSize) }),
	}) :: TextLabel
	if props then
		for key, value in props do
			(label :: any)[key] = value
		end
	end
	return label
end

export type ButtonStyle = "Primary" | "Secondary" | "Ghost" | "Danger"

local BUTTON_COLORS: { [ButtonStyle]: { Color3 } } = {
	Primary = { Theme.Color.Accent, Color3.fromHex("#F59E0B"), Color3.fromHex("#1A1200") },
	Secondary = { Theme.Color.Raised, Theme.Color.Panel, Theme.Color.Text },
	Ghost = { Theme.Color.Panel, Theme.Color.Panel, Theme.Color.TextDim },
	Danger = { Theme.Color.Danger, Color3.fromHex("#C81E3A"), Theme.Color.White },
}

-- A button that pops when pressed. Returns the button; connect to
-- `.Activated` for clicks. Disabled buttons fade and ignore presses.
function Kit.button(text: string, style: ButtonStyle, props: { [string]: any }?): TextButton
	local colors = BUTTON_COLORS[style]
	local scale = Kit.new("UIScale", { Scale = 1 }) :: UIScale
	local button = Kit.new("TextButton", {
		AutoButtonColor = false,
		BackgroundColor3 = colors[1],
		BorderSizePixel = 0,
		Text = text,
		FontFace = Theme.Font.Heading,
		TextColor3 = colors[3],
		TextScaled = true,
		Size = UDim2.new(0.4, 0, 0, Theme.ButtonHeight),
	}, {
		Kit.corner(Theme.Radius.Button),
		Kit.gradient(Color3.new(1, 1, 1), Color3.fromRGB(215, 215, 215)),
		Kit.new("UITextSizeConstraint", { MaxTextSize = 22, MinTextSize = 14 }),
		Kit.new("UIPadding", {
			PaddingTop = UDim.new(0.22, 0),
			PaddingBottom = UDim.new(0.22, 0),
			PaddingLeft = UDim.new(0.06, 0),
			PaddingRight = UDim.new(0.06, 0),
		}),
		Kit.new("UISizeConstraint", { MinSize = Vector2.new(Theme.MinTouch, Theme.MinTouch) }),
		scale,
	}) :: TextButton
	if style == "Secondary" or style == "Ghost" then
		Kit.stroke(Theme.Color.Divider, Theme.Stroke.Panel).Parent = button
	end
	if props then
		for key, value in props do
			(button :: any)[key] = value
		end
	end

	button.MouseButton1Down:Connect(function()
		if button.Active then
			Kit.tween(scale, Theme.Motion.Press, { Scale = 0.94 })
		end
	end)
	local function release()
		Kit.tween(scale, Theme.Motion.Release, { Scale = 1 })
	end
	button.MouseButton1Up:Connect(release)
	button.MouseLeave:Connect(release)
	return button
end

function Kit.setEnabled(button: GuiButton, enabled: boolean)
	button.Active = enabled
	button.AutoButtonColor = false
	button.BackgroundTransparency = if enabled then 0 else 0.5
	if button:IsA("TextButton") then
		button.TextTransparency = if enabled then 0 else 0.45
	end
end

-- A scale pop for rewards and confirmations.
function Kit.pop(guiObject: GuiObject)
	local scale = guiObject:FindFirstChildOfClass("UIScale")
	if not scale then
		scale = Kit.new("UIScale", { Scale = 1, Parent = guiObject })
	end
	local s = scale :: UIScale
	s.Scale = 1
	local up = Kit.tween(s, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.1 })
	up.Completed:Once(function()
		Kit.tween(s, TweenInfo.new(0.15, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	end)
end

return Kit
