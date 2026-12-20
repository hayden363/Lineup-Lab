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
	| "Location" -- small typed-out caption, top left ("LINEUP LAB STADIUM")
	| "Flash" -- quick white (or coloured) flash, for big moments
	| "Punch" -- quick zoom kick and shake, like a hit on the beat
	| "Place" -- put this player's character on a marker (put back at the end)
	| "Walk" -- this player's character walks or runs forward (walk-outs)
	| "Scoreboard" -- show a message on the stadium scoreboard (this player only)
	| "Music" -- start a music track (fades out when the cutscene ends)
	| "Sound" -- one-shot sound effect, or a looped bed with `looped = true`
	| "Wait" -- hold for a moment

-- Automatic camera paths. The stadium ones look for the marker parts in
-- Workspace.LineupLabStadium first (see docs/STORY.md) and fall back to a
-- shot around the subject, so every cutscene also plays on a bare baseplate.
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
	| "Aerial" -- night aerial over the stadium (marker CamAerial)
	| "Crowd" -- low on the sideline looking up into the stands (CamCrowd)
	| "Scoreboard" -- slow push toward the main scoreboard (CamScoreboard)
	| "Tunnel" -- behind the subject in the tunnel, looking out (CamTunnel)
	| "EndZone" -- low at the back of the end zone, looking upfield (CamEndZone)
	| "FieldOrbit" -- wide orbit of the whole field (or round the subject)
	| "Dolly" -- slow push in on the subject from the sideline
	| "Crane" -- rises and pulls back from the subject, like a crane arm
	| "Ground" -- turf-level shot of the subject, for an ending

export type GradeName = "Warm" | "Night" | "Tunnel" | "Electric" | "Gold"

export type Step = {
	kind: StepKind,
	async: boolean?,

	-- Fade / Letterbox / Look / Camera / Title / Subtitle
	time: number?,

	-- Fade: 1 = black screen, 0 = clear
	to: number?,

	-- Letterbox / Look
	on: boolean?,

	-- Look: colour grade for the scene (see FilmLook). A Look step with a
	-- grade while the look is already on blends to the new grade.
	grade: GradeName?,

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

	-- Walk: studs to cover and how fast (16 is normal walking speed). With a
	-- marker the character heads toward it and stops there or after
	-- `distance` studs, whichever comes first.
	distance: number?,
	speed: number?,

	-- Cut / Place, or Walk's destination: "Folder/MarkerName" for markers in
	-- Workspace.Cinematics, or "Stadium/MarkerName" for the stadium's own
	-- markers (WalkOutStart, WalkOutEnd ...).
	marker: string?,

	-- Title / Subtitle / Location / Scoreboard. Words in braces, like
	-- {player}, are filled in from the cutscene's vars (see Context).
	text: string?,
	subtext: string?,
	hold: number?,

	-- Music / Sound: "rbxassetid://123". An empty id does nothing, so steps
	-- can stay in a sequence until a sound is chosen.
	id: string?,
	volume: number?,
	looped: boolean?, -- Sound: keep playing until the cutscene ends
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
