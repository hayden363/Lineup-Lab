--!strict
-- Start of a match (docs/STORY.md, moment 4): a cable-cam flyover of the
-- stadium, the crowd on its feet, a slow push in from the sideline with
-- "KICKOFF" and the matchup, then a low shot on the turf and into play.
--
-- From a server script:
--   CutsceneService.playForAll("Kickoff", {
--       vars = { matchup = "LAB RATS vs NIGHT OWLS", stadium = "LINEUP LAB STADIUM" },
--   })
--
-- Shots (about 9 seconds):
--   1. Flyover down the field           {stadium} caption
--   2. The crowd, with a little rumble
--   3. Slow push in from the sideline   KICKOFF / {matchup}
--   4. Turf-level shot, fade into play
--
-- Place shots in Workspace.Cinematics.Kickoff (parts 1, 2, 3 ...) to replace
-- the flyover with your own path. With the stadium the shots use its markers
-- (CamAerial, CamCrowd, WalkOutEnd); without it they frame this player.

local Types = require(script.Parent.Parent.Types)

local CROWD_BED_ID = "" -- e.g. "rbxassetid://1234567890": looped crowd noise
local WHOOSH_ID = "" -- the cable cam rushing past
local CROWD_SWELL_ID = "" -- the crowd rising as we cut to the stands
local HIT_ID = "" -- a drum hit under the title
local WHISTLE_ID = "" -- the referee's whistle before play

local sequence: Types.Sequence = {
	name = "Kickoff",
	skippable = true,
	hideGameUi = true,
	startBlack = false,
	steps = {
		{ kind = "Letterbox", on = true, time = 0.5, async = true },
		{ kind = "Look", on = true, time = 0.5, grade = "Electric", async = true },
		{ kind = "Sound", id = CROWD_BED_ID, looped = true, volume = 0.4, time = 1, async = true },
		{ kind = "Sound", id = WHOOSH_ID, volume = 0.5, async = true },

		-- 1. Flyover
		{ kind = "Camera", path = "Kickoff", auto = "Flyover", time = 4, shake = 0.1, async = true },
		{ kind = "Wait", time = 0.6 },
		{ kind = "Location", text = "{stadium}", hold = 1.6, async = true },
		{ kind = "Wait", time = 2.2 },

		-- 2. The crowd
		{ kind = "Sound", id = CROWD_SWELL_ID, volume = 0.6, async = true },
		{ kind = "Camera", auto = "Crowd", time = 2.4, shake = 0.4, async = true },
		{ kind = "Wait", time = 1.7 },

		-- 3. Slow push from the sideline, and the title
		{ kind = "Camera", auto = "Dolly", time = 3.4, shake = 0.15, async = true },
		{ kind = "Wait", time = 0.3 },
		{ kind = "Sound", id = HIT_ID, volume = 0.8, async = true },
		{ kind = "Title", text = "KICKOFF", subtext = "{matchup}", hold = 1.5, time = 0.5 },

		-- 4. Low on the turf, then into play
		{ kind = "Flash", time = 0.3 },
		{ kind = "Camera", auto = "Ground", time = 2, shake = 0.2, async = true },
		{ kind = "Sound", id = WHISTLE_ID, volume = 0.7, async = true },
		{ kind = "Wait", time = 1.3 },
		{ kind = "Fade", to = 1, time = 0.35 },
	},
}

return sequence
