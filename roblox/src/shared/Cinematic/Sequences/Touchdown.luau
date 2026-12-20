--!strict
-- Celebration when someone scores: white flash on the moment, a low hero
-- shot circling the scorer, and their name on a title card.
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
		{ kind = "Flash", time = 0.7 },
		{ kind = "Letterbox", on = true, time = 0.25, async = true },
		{ kind = "Look", on = true, time = 0.25, async = true },
		{ kind = "Camera", path = "Touchdown", auto = "Hero", time = 4.2, shake = 0.35, follow = true, async = true },
		{ kind = "Wait", time = 0.4 },
		{ kind = "Title", text = "TOUCHDOWN", subtext = "{player}", hold = 1.5, time = 0.35 },
		{ kind = "Location", text = "{score}", hold = 0.8 },
		{ kind = "Fade", to = 1, time = 0.3 },
	},
}

return sequence
