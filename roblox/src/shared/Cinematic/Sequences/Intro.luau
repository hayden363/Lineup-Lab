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
--      A part named WalkEnd in the same folder is where the player runs to in
--      the walk-out; without it they run 22 studs straight ahead.
--   3. Paste a music id into MUSIC_ID below.
-- Until the folders exist, the camera uses automatic shots around the spawn,
-- so this already plays the moment it is dropped in.

local Types = require(script.Parent.Parent.Types)

local MUSIC_ID = "" -- e.g. "rbxassetid://1234567890"
local GAME_TITLE = "LINEUP LAB"
local TAGLINE = "Build your squad. Own the field."
-- under the player's name at the end of the walk-out
local TAGLINE_2 = "YOUR LINEUP. YOUR CALL."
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

		-- Shot 3: the walk-out. The player runs at the camera and the edit cuts
		-- on the beat: low front shot, flash to a side shot, flash to a hero
		-- shot with their name, then straight into play.
		{ kind = "Fade", to = 1, time = 0.35 },
		{ kind = "Walk", marker = "Intro/WalkEnd", distance = 22, speed = 20, async = true },
		{ kind = "Camera", auto = "WalkFront", time = 1.4, shake = 0.3, follow = true, async = true },
		{ kind = "Fade", to = 0, time = 0.25 },
		{ kind = "Wait", time = 0.8 },
		{ kind = "Flash", time = 0.35 },
		{ kind = "Punch", amount = 10, time = 0.4 },
		{
			kind = "Camera",
			auto = "Sideline",
			time = 0.9,
			shake = 0.35,
			follow = true,
			easing = Enum.EasingStyle.Quart,
			async = true,
		},
		{ kind = "Wait", time = 0.75 },
		{ kind = "Flash", time = 0.4 },
		{ kind = "Punch", amount = 12, time = 0.5 },
		{ kind = "Camera", auto = "Hero", time = 2.2, shake = 0.3, follow = true, async = true },
		{ kind = "Title", text = "{player}", subtext = TAGLINE_2, hold = 1.1, time = 0.3 },
		{ kind = "Camera", auto = "Handoff", time = 0.9, easing = Enum.EasingStyle.Quart },
	},
}

return sequence
