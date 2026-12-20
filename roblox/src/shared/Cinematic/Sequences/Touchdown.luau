--!strict
-- Celebration when someone scores: a flash and zoom kick on the moment, a
-- fast spin round the scorer that lands on their name, then a flash cut to a
-- low hero shot with the score.
--
-- From a server script:
--   CutsceneService.playForAll("Touchdown", {
--       subject = scoringPlayer,
--       vars = { player = scoringPlayer.DisplayName, score = "21 - 14" },
--   })

local Types = require(script.Parent.Parent.Types)

local sequence: Types.Sequence = {
	name = "Touchdown",
	skippable = true,
	hideGameUi = true,
	startBlack = false,
	steps = {
		{ kind = "Flash", time = 0.6 },
		{ kind = "Punch", amount = 12, time = 0.45 },
		{ kind = "Letterbox", on = true, time = 0.25, async = true },
		{ kind = "Look", on = true, time = 0.25, async = true },
		{
			kind = "Camera",
			path = "Touchdown",
			auto = "Spin",
			time = 2.3,
			shake = 0.2,
			follow = true,
			easing = Enum.EasingStyle.Quart,
			direction = Enum.EasingDirection.InOut,
			async = true,
		},
		{ kind = "Wait", time = 0.9 },
		{ kind = "Title", text = "TOUCHDOWN", subtext = "{player}", hold = 1.2, time = 0.3 },
		{ kind = "Flash", time = 0.35 },
		{ kind = "Punch", amount = 8, time = 0.35 },
		{ kind = "Camera", auto = "Hero", time = 2, shake = 0.3, follow = true, async = true },
		{ kind = "Location", text = "{score}", hold = 0.9 },
		{ kind = "Fade", to = 1, time = 0.3 },
	},
}

return sequence
