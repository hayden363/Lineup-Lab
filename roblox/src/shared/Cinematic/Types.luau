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
	| "Music" -- start a music track (fades out when the cutscene ends)
	| "Sound" -- one-shot sound effect
	| "Wait" -- hold for a moment

-- Automatic camera paths, used when a marker folder is missing so a cutscene
-- still looks good before any shots are placed in Studio.
export type AutoPath = "Orbit" | "PushIn" | "Establishing" | "Handoff"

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

	-- Cut: "Folder/MarkerName"
	marker: string?,

	-- Title / Subtitle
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

return {}
