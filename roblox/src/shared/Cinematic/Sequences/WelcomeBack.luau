--!strict
-- Short intro for players who have already seen the full one (docs/STORY.md,
-- moment 3): a slow push-in on you, "WELCOME BACK", your name and the
-- season, then the camera settles behind you and the menu comes up.
--
-- Uses markers in Workspace.Cinematics.WelcomeBack (parts 1, 2 ...) if they
-- exist; otherwise the push-in frames your character.

local Types = require(script.Parent.Parent.Types)

local STING_ID = "" -- e.g. "rbxassetid://1234567890": a short welcome sting
local CROWD_BED_ID = "" -- a looped crowd murmur

local sequence: Types.Sequence = {
	name = "WelcomeBack",
	skippable = true,
	hideGameUi = true,
	startBlack = true,
	steps = {
		{ kind = "Look", on = true, time = 0, grade = "Night" },
		{ kind = "Letterbox", on = true, time = 0 },
		{ kind = "Sound", id = CROWD_BED_ID, looped = true, volume = 0.3, time = 1.5, async = true },
		{
			kind = "Camera",
			path = "WelcomeBack",
			auto = "PushIn",
			time = 4.6,
			shake = 0.15,
			easing = Enum.EasingStyle.Sine,
			direction = Enum.EasingDirection.Out,
			async = true,
		},
		{ kind = "Fade", to = 0, time = 1.2 },
		{ kind = "Sound", id = STING_ID, volume = 0.6, async = true },
		{ kind = "Title", text = "WELCOME BACK", subtext = "{player}  ·  SEASON 1", hold = 1.7, time = 0.6 },
		{ kind = "Camera", auto = "Handoff", time = 1.2, easing = Enum.EasingStyle.Sine },
	},
}

return sequence
