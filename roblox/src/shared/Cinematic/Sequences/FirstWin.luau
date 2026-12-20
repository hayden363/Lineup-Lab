--!strict
-- The first win (docs/STORY.md, moment 6). Nobody signs with a rookie who
-- hasn't won; now you have, and the phones start ringing. A short
-- celebration: the crowd, the end zone, a flash, "FIRST WIN", and then the
-- Rookie Heroes pack opens in the menu ("Three heroes signed with you.").
--
-- Played by the menu (App.client.luau) on this player's screen when the
-- server says the first-win Hero Pack was earned, before the pack opens.
-- Studio preview: F2.
--
-- Shots (about 9 seconds):
--   1. The crowd on its feet       "Word gets around fast. Three players want to sign with you."
--   2. Low from the end zone
--   3. Crane up, flash             FIRST WIN / {player}
--
-- With the stadium the shots use CamCrowd and CamEndZone; without it they
-- frame this player's character.

local Types = require(script.Parent.Parent.Types)

local CHEER_ID = "" -- e.g. "rbxassetid://1234567890": the crowd celebrating
local STING_ID = "" -- a short victory sting under the title
local HIT_ID = "" -- a drum hit on the flash

local GOLD = Color3.fromRGB(255, 214, 120)

local sequence: Types.Sequence = {
	name = "FirstWin",
	skippable = true,
	hideGameUi = true,
	startBlack = true,
	steps = {
		{ kind = "Look", on = true, time = 0, grade = "Gold" },
		{ kind = "Letterbox", on = true, time = 0 },
		{ kind = "Sound", id = CHEER_ID, looped = true, volume = 0.5, time = 0.8, async = true },

		-- 1. The crowd
		{ kind = "Camera", auto = "Crowd", time = 3.4, shake = 0.3, async = true },
		{ kind = "Fade", to = 0, time = 0.6 },
		{
			kind = "Subtitle",
			text = "Word gets around fast. Three players want to sign with you.",
			hold = 3.6,
			async = true,
		},
		{ kind = "Wait", time = 2.4 },

		-- 2. Low from the end zone (the line carries over the cut)
		{ kind = "Camera", auto = "EndZone", time = 3.2, shake = 0.2, async = true },
		{ kind = "Wait", time = 2.3 },

		-- 3. The flash and the title
		{ kind = "Sound", id = HIT_ID, volume = 0.9, async = true },
		{ kind = "Flash", color = GOLD, time = 0.6 },
		{ kind = "Punch", amount = 8, time = 0.4 },
		{ kind = "Camera", auto = "Crane", time = 3.4, shake = 0.1, async = true },
		{ kind = "Sound", id = STING_ID, volume = 0.7, async = true },
		{ kind = "Title", text = "FIRST WIN", subtext = "{player}", hold = 1.6, time = 0.45 },
		{ kind = "Fade", to = 1, time = 0.5 },
	},
}

return sequence
