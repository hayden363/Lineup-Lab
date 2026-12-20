--!strict
-- Lineup Lab's look: a "night game broadcast" style that reads well on
-- phones. Every screen takes its colours, fonts, sizes and motion from here
-- so the whole game feels like one product.

local Theme = {}

Theme.Color = {
	Background = Color3.fromHex("#0A0F1E"),
	Panel = Color3.fromHex("#141B2E"),
	Raised = Color3.fromHex("#1E2742"),
	Divider = Color3.fromHex("#2A3555"),
	Text = Color3.fromHex("#F4F6FF"),
	TextDim = Color3.fromHex("#9AA6C4"),
	Accent = Color3.fromHex("#FFC83D"), -- main action buttons
	Field = Color3.fromHex("#1ED760"), -- success, field green
	Danger = Color3.fromHex("#FF4D5E"),
	Black = Color3.new(0, 0, 0),
	White = Color3.new(1, 1, 1),
}

-- Colours for the four play types, used on card corners and the balance meter.
Theme.PlayTypeColor = {
	Deep = Color3.fromHex("#FF6B6B"),
	Medium = Color3.fromHex("#FFC83D"),
	Short = Color3.fromHex("#4FD1C5"),
	Run = Color3.fromHex("#1ED760"),
}

Theme.Font = {
	Display = Font.new("rbxasset://fonts/families/Montserrat.json", Enum.FontWeight.Black),
	Heading = Font.new("rbxasset://fonts/families/Montserrat.json", Enum.FontWeight.ExtraBold),
	Body = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Medium),
	BodyBold = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold),
}

-- Corner radii in pixels
Theme.Radius = {
	Button = 10,
	Card = 12,
	Panel = 16,
}

Theme.Stroke = {
	Panel = 1.5,
	Card = 2.5,
}

-- Smallest comfortable tap target, in pixels
Theme.MinTouch = 44
Theme.ButtonHeight = 48

-- Trading-card shape (5:7)
Theme.CardAspect = 5 / 7

Theme.Motion = {
	Press = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	Release = TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
	PanelIn = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	PanelOut = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
	Lift = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	Reveal = TweenInfo.new(0.55, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
	Shine = TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
}

Theme.ShineEverySeconds = 2.5

return Theme
