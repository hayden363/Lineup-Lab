--!strict
-- First-time intro. Plays once per player (the server remembers who has
-- seen it), then new joins get the short "WelcomeBack" sequence.
--
-- How to make it yours:
--   1. In Studio, add a Folder named "Cinematics" to Workspace, and inside it
--      a Folder named "Intro". Add small anchored parts named 1, 2, 3, 4 ...
--      Point each part's front face where the camera should look.
--   2. Optional attributes on each part:
--        Duration (number)  seconds to travel to this part from the previous
--        Fov      (number)  field of view at this part (default 60)
--   3. Paste a music id into MUSIC_ID below.
-- Until the folders exist, the camera uses automatic shots around the spawn,
-- so this already plays the moment it is dropped in.

local Types = require(script.Parent.Parent.Types)

local MUSIC_ID = "" -- e.g. "rbxassetid://1234567890"
local GAME_TITLE = "LINEUP LAB"
local TAGLINE = "Build your squad. Own the field."
-- typed-out caption in the corner; {player} becomes the player's name
local CAPTION = "SEASON 1  ·  ROOKIE {player}"

local sequence: Types.Sequence = {
	name = "Intro",
	skippable = true,
	hideGameUi = true,
	startBlack = true,
	steps = {
		{ kind = "Look", on = true, time = 0 },
		{ kind = "Letterbox", on = true, time = 0 },
		{ kind = "Music", id = MUSIC_ID, volume = 0.6, time = 2, async = true },

		-- Shot 1: high, wide establishing shot that drifts down over the map
		{
			kind = "Camera",
			path = "Intro",
			markers = { "1", "2" },
			auto = "Establishing",
			time = 7,
			shake = 0.15,
			async = true,
		},
		{ kind = "Fade", to = 0, time = 2.5 },
		{ kind = "Location", text = CAPTION, hold = 2.2, async = true },
		{ kind = "Subtitle", text = "Every season starts with a choice.", hold = 2.5 },
		{ kind = "Wait", time = 1.5 },

		-- Shot 2: slow orbit around the field / spawn
		{
			kind = "Camera",
			path = "Intro",
			markers = { "3", "4" },
			auto = "Orbit",
			time = 7,
			shake = 0.25,
			async = true,
		},
		{ kind = "Flash", color = Color3.fromRGB(255, 236, 210), time = 0.9 },
		{ kind = "Title", text = GAME_TITLE, subtext = TAGLINE, hold = 3.5, time = 0.9 },
		{ kind = "Wait", time = 2 },

		-- Shot 3: push in on the player, then hand control back
		{ kind = "Fade", to = 1, time = 0.6 },
		{
			kind = "Camera",
			path = "Intro",
			markers = { "5", "6" },
			auto = "PushIn",
			time = 4.5,
			shake = 0.2,
			async = true,
		},
		{ kind = "Fade", to = 0, time = 0.6 },
		{ kind = "Subtitle", text = "Your lineup. Your call.", hold = 2.2 },
		{ kind = "Camera", auto = "Handoff", time = 1.6, easing = Enum.EasingStyle.Sine },
	},
}

return sequence
