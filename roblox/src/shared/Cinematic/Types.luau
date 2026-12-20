--!strict
-- Shared types for the cinematic system.
--
-- A cutscene is a Sequence: an ordered list of Steps. Steps run one after
-- another; a step with `async = true` starts and the sequence moves straight
-- on, so music, titles and camera moves can overlap like in a film edit.

export type StepKind =
	"Fade" -- fade the screen to or from black
	| "Letterbox" -- slide the black film bars in or out
	| "Look" -- film colour grade, depth of field and bloom
	| "Camera" -- move the camera along marker parts (or an automatic path)
	| "Cut" -- jump the camera to one marker instantly
	| "Title" -- big title card
	| "Subtitle" -- line of text above the bottom bar
	| "Location" -- small typed-out caption, top left ("EUGENE, OREGON")
	| "Flash" -- quick white (or coloured) flash, for big moments
	| "Punch" -- quick zoom kick and shake, like a hit on the beat
	| "Walk" -- this player's character walks or runs forward (walk-outs)
	| "Music" -- start a music track (fades out when the cutscene ends)
	| "Sound" -- one-shot sound effect
	| "Wait" -- hold for a moment

-- Automatic camera paths, used when a marker folder is missing so a cutscene
-- still looks good before any shots are placed in Studio.
export type AutoPath =
	"Orbit" -- circle around the subject
	| "PushIn" -- slow move toward the subject's face
	| "Establishing" -- high, wide shot drifting down
	| "Hero" -- low angle looking up, for big moments
	| "Flyover" -- fast high pass, like a stadium cable cam
	| "Sideline" -- low side-on shot; pair with follow = true
	| "Spin" -- fast, tight spin almost all the way round the subject
	| "WalkFront" -- low in front, looking up as the subject walks at camera
	| "Handoff" -- back to this player's normal camera

export type Step = {
	kind: StepKind,
	async: boolean?,

	-- Fade / Letterbox / Look / Camera / Title / Subtitle
	time: number?,

	-- Fade: 1 = black screen, 0 = clear
	to: number?,

	-- Letterbox / Look
	on: boolean?,

	-- Camera: folder under Cinematics, e.g. "Intro". Markers inside are parts
	-- named 1, 2, 3 ... Optional `markers` picks a subset in order.
	path: string?,
	markers: { string }?,
	auto: AutoPath?, -- used when `path` is missing or not found
	easing: Enum.EasingStyle?,
	direction: Enum.EasingDirection?,
	shake: number?, -- handheld camera feel, 0 to 1
	fov: number?,
	follow: boolean?, -- keep moving with the subject if they move

	-- Flash
	color: Color3?,

	-- Punch: how far to zoom in (field of view degrees)
	amount: number?,

	-- Walk: studs to cover and how fast (16 is normal walking speed)
	distance: number?,
	speed: number?,

	-- Cut, or Walk's destination: "Folder/MarkerName"
	marker: string?,

	-- Title / Subtitle / Location. Words in braces, like {player}, are filled
	-- in from the cutscene's vars (see Context).
	text: string?,
	subtext: string?,
	hold: number?,

	-- Music / Sound: "rbxassetid://123"
	id: string?,
	volume: number?,
}

export type Sequence = {
	name: string,
	skippable: boolean?,
	hideGameUi: boolean?,
	-- what the player sees during loading; defaults to a black screen
	startBlack: boolean?,
	steps: { Step },
}

export type Result = "Completed" | "Skipped" | "Failed"

-- Extra details a cutscene can be played with.
export type Context = {
	-- whose character the shots focus on (defaults to the local player)
	subject: Player?,
	-- where the subject was when the cutscene started (filmed there if their
	-- character isn't loaded on this device)
	subjectPosition: Vector3?,
	-- words to fill into text, e.g. { player = "Hayden" } for "{player}"
	vars: { [string]: string }?,
}

return {}
