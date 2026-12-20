--!strict
-- Short intro for players who have already seen the full one.
-- Uses markers in Workspace.Cinematics.WelcomeBack if they exist.

local Types = require(script.Parent.Parent.Types)

local sequence: Types.Sequence = {
	name = "WelcomeBack",
	skippable = true,
	hideGameUi = true,
	startBlack = true,
	steps = {
		{ kind = "Look", on = true, time = 0 },
		{ kind = "Letterbox", on = true, time = 0 },
		{ kind = "Camera", path = "WelcomeBack", auto = "PushIn", time = 4, shake = 0.2, async = true },
		{ kind = "Fade", to = 0, time = 1.2 },
		{ kind = "Title", text = "WELCOME BACK", subtext = "{player}", hold = 1.6, time = 0.6 },
		{ kind = "Camera", auto = "Handoff", time = 1.2, easing = Enum.EasingStyle.Sine },
	},
}

return sequence
