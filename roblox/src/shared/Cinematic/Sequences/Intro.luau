--!strict
-- First-time intro (docs/STORY.md, moment 2). Plays once per player (the
-- server remembers who has seen it); later joins get "WelcomeBack".
--
-- The story: it's night at Lineup Lab Stadium, Season 1, Week 1, and the
-- Lab is signing a new play-caller: you. We see the stadium from the air,
-- the crowd and the scoreboard welcoming you, the title over the field, then
-- you, waiting in the light at the tunnel mouth, and the walk-out, cut on
-- the beat, ending on your name. Then the menu, where the Rookie Playbook
-- pack (your first ten plays) opens.
--
-- Shots (about 33 seconds):
--   1. Aerial over the stadium          "Tonight the Lab signs a new play-caller."
--   2. The crowd, then the scoreboard   "Every play is a card. Every card is a choice."
--   3. Orbit of the field               LINEUP LAB / tagline
--   4. The tunnel, behind you           "Your first ten plays are waiting in the Lab."
--   5. The walk-out: front, side, hero  {player} / ROOKIE PLAY-CALLER
--   6. Crane up and fade to the menu
--
-- With the stadium (Workspace.LineupLabStadium) the shots use its markers
-- (CamAerial, CamCrowd, CamScoreboard, CamTunnel, WalkOutStart, WalkOutEnd)
-- and you walk out of the real tunnel. Without it, every shot is framed
-- automatically around the spawn, so the intro still plays on a baseplate.
--
-- Your own shots: a Folder Workspace.Cinematics.Intro with parts named 1, 2,
-- 3 ... replaces shots 1 and 3 (attributes Duration and Fov on each part).

local Types = require(script.Parent.Parent.Types)

-- Sounds: paste ids here (left empty on purpose; empty sounds are skipped).
local MUSIC_ID = "" -- e.g. "rbxassetid://1234567890": the intro score
local CROWD_BED_ID = "" -- a looped crowd murmur under the whole intro
local CROWD_SWELL_ID = "" -- a crowd cheer as we cut to the stands
local TUNNEL_BED_ID = "" -- low tunnel hum and distant crowd
local HIT_ID = "" -- a drum hit for each cut of the walk-out
local ROAR_ID = "" -- the crowd roaring as you step onto the field

local CAPTION = "SEASON 1  ·  WEEK 1  ·  LINEUP LAB STADIUM"
local GAME_TITLE = "LINEUP LAB"
local TAGLINE = "Call the plays. Build the playbook. Own the field."
local SCOREBOARD_MESSAGE = "WELCOME, ROOKIE"
-- under the player's name at the end of the walk-out
local NAME_LINE = "ROOKIE PLAY-CALLER"

local sequence: Types.Sequence = {
	name = "Intro",
	skippable = true,
	hideGameUi = true,
	startBlack = true,
	steps = {
		{ kind = "Look", on = true, time = 0, grade = "Night" },
		{ kind = "Letterbox", on = true, time = 0 },
		{ kind = "Music", id = MUSIC_ID, volume = 0.6, time = 2.5, async = true },
		{ kind = "Sound", id = CROWD_BED_ID, looped = true, volume = 0.35, time = 3, async = true },
		-- the board says hello before we ever see it (only on this screen)
		{ kind = "Scoreboard", text = SCOREBOARD_MESSAGE },

		-- 1. Night. High over the stadium, drifting down toward the field.
		{
			kind = "Camera",
			path = "Intro",
			markers = { "1", "2" },
			auto = "Aerial",
			time = 9,
			shake = 0.1,
			async = true,
		},
		{ kind = "Fade", to = 0, time = 2.6 },
		{ kind = "Location", text = CAPTION, hold = 2.6, async = true },
		{ kind = "Wait", time = 0.5 },
		{ kind = "Subtitle", text = "Tonight the Lab signs a new play-caller.", hold = 2.6 },
		{ kind = "Wait", time = 0.4 },

		-- 2. Down among the fans, then up to the scoreboard.
		{ kind = "Sound", id = CROWD_SWELL_ID, volume = 0.6, async = true },
		{ kind = "Camera", auto = "Crowd", time = 3.4, shake = 0.3, async = true },
		{ kind = "Wait", time = 0.5 },
		{ kind = "Subtitle", text = "Every play is a card. Every card is a choice.", hold = 3.4, async = true },
		{ kind = "Wait", time = 2.1 },
		{ kind = "Camera", auto = "Scoreboard", time = 4.4, shake = 0.12, async = true },
		{ kind = "Wait", time = 3.2 },

		-- 3. A slow orbit of the field under the lights, and the title.
		{
			kind = "Camera",
			path = "Intro",
			markers = { "3", "4" },
			auto = "FieldOrbit",
			time = 8.5,
			shake = 0.15,
			async = true,
		},
		{ kind = "Flash", color = Color3.fromRGB(255, 236, 210), time = 0.9 },
		{ kind = "Title", text = GAME_TITLE, subtext = TAGLINE, hold = 3.6, time = 0.9 },
		{ kind = "Wait", time = 0.8 },

		-- 4. Under the stands. You, waiting in the light at the tunnel mouth.
		{ kind = "Fade", to = 1, time = 0.5 },
		{ kind = "Place", marker = "Stadium/WalkOutStart" },
		{ kind = "Look", grade = "Tunnel", time = 0.3, async = true },
		{ kind = "Sound", id = TUNNEL_BED_ID, looped = true, volume = 0.4, time = 1, async = true },
		{ kind = "Camera", auto = "Tunnel", time = 6.2, shake = 0.18, async = true },
		{ kind = "Fade", to = 0, time = 0.9 },
		{ kind = "Subtitle", text = "Your first ten plays are waiting in the Lab.", hold = 2.8 },
		{ kind = "Wait", time = 0.2 },

		-- 5. The walk-out, cut on the beat: you start for the light, then a
		-- low front shot, a hit to the side, a hit to the hero shot and
		-- your name.
		{ kind = "Walk", marker = "Stadium/WalkOutEnd", distance = 44, speed = 16, async = true },
		{ kind = "Wait", time = 1.1 },
		{ kind = "Look", grade = "Night", time = 0.6, async = true },
		{ kind = "Sound", id = ROAR_ID, volume = 0.7, async = true },
		{ kind = "Sound", id = HIT_ID, volume = 0.8, async = true },
		{ kind = "Flash", time = 0.3 },
		{ kind = "Camera", auto = "WalkFront", time = 1.5, shake = 0.3, follow = true, async = true },
		{ kind = "Wait", time = 0.8 },
		{ kind = "Sound", id = HIT_ID, volume = 0.8, async = true },
		{ kind = "Flash", time = 0.35 },
		{ kind = "Punch", amount = 10, time = 0.4 },
		{
			kind = "Camera",
			auto = "Sideline",
			time = 1,
			shake = 0.35,
			follow = true,
			easing = Enum.EasingStyle.Quart,
			async = true,
		},
		{ kind = "Wait", time = 0.75 },
		{ kind = "Sound", id = HIT_ID, volume = 0.9, async = true },
		{ kind = "Flash", time = 0.4 },
		{ kind = "Punch", amount = 12, time = 0.5 },
		{ kind = "Camera", auto = "Hero", time = 2.6, shake = 0.25, follow = true, async = true },
		{ kind = "Title", text = "{player}", subtext = NAME_LINE, hold = 1.5, time = 0.35 },

		-- 6. Up and away, and into the Lab (the menu).
		{ kind = "Camera", auto = "Crane", time = 2.8, shake = 0.1, async = true },
		{ kind = "Wait", time = 1.2 },
		{ kind = "Fade", to = 1, time = 0.9 },
	},
}

return sequence
