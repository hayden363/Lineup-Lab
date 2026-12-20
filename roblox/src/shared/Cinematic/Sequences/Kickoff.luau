--!strict
-- Start of a match: a fast cable-cam pass over the field, the matchup on a
-- title card, then straight into play.
--
-- From a server script:
--   CutsceneService.playForAll("Kickoff", { vars = { matchup = "Ducks vs Beavers" } })
--
-- Place shots in Workspace.Cinematics.Kickoff (parts 1, 2, 3 ...) to use your
-- own camera path; without them the camera flies over each player's spot.

local Types = require(script.Parent.Parent.Types)

local sequence: Types.Sequence = {
	name = "Kickoff",
	skippable = true,
	hideGameUi = true,
	startBlack = false,
	steps = {
		{ kind = "Letterbox", on = true, time = 0.5 },
		{ kind = "Look", on = true, time = 0.5, async = true },
		{ kind = "Camera", path = "Kickoff", auto = "Flyover", time = 4.5, shake = 0.12, async = true },
		{ kind = "Wait", time = 0.6 },
		{ kind = "Location", text = "{stadium}", hold = 1.8, async = true },
		{ kind = "Title", text = "KICKOFF", subtext = "{matchup}", hold = 1.6, time = 0.5 },
		{ kind = "Fade", to = 1, time = 0.35 },
	},
}

return sequence
