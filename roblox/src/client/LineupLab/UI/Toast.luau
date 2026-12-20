--!strict
-- Small notices that slide in at the top centre, stack, and leave on their
-- own. Used for server messages ("Daily Drive pack earned!") and for quick
-- confirmations from screens.
--
--   Toast.show(gui, "Playbook saved", "success")
--
-- kind: "success" (green), "error" (red), "reward" (gold), anything else is
-- a neutral notice.

local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)

local Toast = {}

local MAX_VISIBLE = 3
local SHOW_SECONDS = 3.2
local TOAST_HEIGHT = 46

local KIND_COLOR: { [string]: Color3 } = {
	success = Theme.Color.Field,
	error = Theme.Color.Danger,
	reward = Theme.Color.Accent,
	info = Color3.fromHex("#5BA8FF"),
}

local KIND_GLYPH: { [string]: string } = {
	success = "✓",
	error = "!",
	reward = "★",
	info = "i",
}

local counter = 0

local function container(gui: ScreenGui): Frame
	local existing = gui:FindFirstChild("LineupLabToasts")
	if existing and existing:IsA("Frame") then
		return existing
	end
	local frame = Kit.new("Frame", {
		Name = "LineupLabToasts",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.new(0.92, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		ZIndex = 200,
		Parent = gui,
	}, {
		Kit.new("UISizeConstraint", { MaxSize = Vector2.new(460, math.huge) }),
		Kit.new("UIListLayout", {
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 6),
		}),
	}) :: Frame
	return frame
end

local function dismiss(holder: Frame, card: Frame)
	if not holder.Parent then
		return
	end
	local out = Kit.tween(card, Theme.Motion.PanelOut, { Position = UDim2.new(0, 0, -1.4, 0) })
	out.Completed:Once(function()
		local shrink = Kit.tween(holder, Theme.Motion.PanelOut, { Size = UDim2.new(1, 0, 0, 0) })
		shrink.Completed:Once(function()
			holder:Destroy()
		end)
	end)
end

function Toast.show(gui: ScreenGui, text: string, kind: string?)
	local key = if kind and KIND_COLOR[kind] then kind else "info"
	local color = KIND_COLOR[key]
	local stack = container(gui)

	-- keep the stack short: drop the oldest
	local holders: { Frame } = {}
	for _, child in stack:GetChildren() do
		if child:IsA("Frame") then
			table.insert(holders, child)
		end
	end
	table.sort(holders, function(a, b)
		return a.LayoutOrder > b.LayoutOrder
	end)
	while #holders >= MAX_VISIBLE do
		local oldest = table.remove(holders) :: Frame
		oldest:Destroy()
	end

	counter += 1
	local holder = Kit.new("Frame", {
		Name = "Toast",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, TOAST_HEIGHT),
		LayoutOrder = counter,
		ZIndex = 200,
		Parent = stack,
	}) :: Frame

	local card = Kit.panel({
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.new(0, 0, -1.4, 0),
		BackgroundColor3 = Theme.Color.Raised,
		ZIndex = 201,
		Parent = holder,
	})
	local stroke = card:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = color
		stroke.Transparency = 0.35
	end

	-- coloured edge and glyph
	Kit.new("Frame", {
		Name = "Edge",
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Size = UDim2.new(0, 6, 1, -16),
		Position = UDim2.new(0, 8, 0, 8),
		ZIndex = 202,
		Parent = card,
	}, { Kit.corner(3) })
	local badge = Kit.new("Frame", {
		Name = "Badge",
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 22, 0.5, 0),
		Size = UDim2.fromOffset(26, 26),
		ZIndex = 202,
		Parent = card,
	}, {
		Kit.corner(13),
		Kit.gradient(Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 200)),
	}) :: Frame
	Kit.label(KIND_GLYPH[key], "Heading", 16, {
		Size = UDim2.fromScale(1, 1),
		TextColor3 = Theme.Color.Background,
		ZIndex = 203,
		Parent = badge,
	})
	Kit.label(text, "BodyBold", 18, {
		Name = "Text",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 58, 0.5, 0),
		Size = UDim2.new(1, -70, 0, 30),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 202,
		Parent = card,
	})

	Kit.tween(card, Theme.Motion.Reveal, { Position = UDim2.fromScale(0, 0) })
	local seconds = SHOW_SECONDS + math.min(#text / 40, 2)
	task.delay(seconds, dismiss, holder, card)
end

return Toast
