--!strict
-- Celebration when someone scores (docs/STORY.md, moment 5): a flash and
-- zoom kick on the moment, a fast spin round the scorer that lands on
-- "TOUCHDOWN" and their name, a cut to a low angle from the end zone, then a
-- flash cut to a hero shot with the score.
--
-- From a server script:
--   CutsceneService.playForAll("Touchdown", {
--       subject = scoringPlayer,
--       vars = { player = scoringPlayer.DisplayName, score = "21 - 14" },
--   })
--
-- Shots (about 7 seconds):
--   1. Spin round the scorer        TOUCHDOWN / {player}
--   2. Low from the end zone
--   3. Hero shot                    {score}

local Types = require(script.Parent.Parent.Types)

local HORN_ID = "" -- e.g. "rbxassetid://1234567890": the stadium horn
local ROAR_ID = "" -- the crowd going up
local HIT_ID = "" -- a drum hit on each cut

local sequence: Types.Sequence = {
	name = "Touchdown",
	skippable = true,
	hideGameUi = true,
	startBlack = false,
	steps = {
		{ kind = "Sound", id = HORN_ID, volume = 0.8, async = true },
		{ kind = "Sound", id = ROAR_ID, volume = 0.6, async = true },
		{ kind = "Flash", time = 0.6 },
		{ kind = "Punch", amount = 12, time = 0.45 },
		{ kind = "Letterbox", on = true, time = 0.25, async = true },
		{ kind = "Look", on = true, time = 0.25, grade = "Gold", async = true },

		-- 1. The spin, landing on the title
		{
			kind = "Camera",
			path = "Touchdown",
			auto = "Spin",
			time = 2.4,
			shake = 0.2,
			follow = true,
			easing = Enum.EasingStyle.Quart,
			direction = Enum.EasingDirection.InOut,
			async = true,
		},
		{ kind = "Wait", time = 1.05 },
		{ kind = "Title", text = "TOUCHDOWN", subtext = "{player}", hold = 1.1, time = 0.3 },

		-- 2. Low angle from the back of the end zone
		{ kind = "Sound", id = HIT_ID, volume = 0.8, async = true },
		{ kind = "Flash", time = 0.3 },
		{ kind = "Punch", amount = 6, time = 0.3 },
		{ kind = "Camera", auto = "EndZone", time = 1.8, shake = 0.25, follow = true, async = true },
		{ kind = "Wait", time = 1.3 },

		-- 3. Hero shot with the score
		{ kind = "Sound", id = HIT_ID, volume = 0.9, async = true },
		{ kind = "Flash", time = 0.35 },
		{ kind = "Punch", amount = 8, time = 0.35 },
		{ kind = "Camera", auto = "Hero", time = 2.1, shake = 0.3, follow = true, async = true },
		{ kind = "Wait", time = 0.2 },
		{ kind = "Location", text = "{score}", hold = 1 },
		{ kind = "Fade", to = 1, time = 0.3 },
	},
}

return sequence
