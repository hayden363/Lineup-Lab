--!strict
-- Moves between full screens (Hub, My Team, Challenges ...) and shows
-- overlays on top (pack opening, reward choice, results).
--
-- A screen module returns a function:
--   return function(root: Frame, params: any?): () -> ()
-- It builds its UI inside `root` and returns a cleanup function that
-- disconnects anything it connected. The Router destroys `root` afterwards.

local Theme = require(script.Parent.UI.Theme)
local Kit = require(script.Parent.UI.Kit)

export type Mount = (root: Frame, params: any?) -> () -> ()

local Router = {}

local screens: { [string]: Mount } = {}
local gui: ScreenGui? = nil
local current: { name: string, root: Frame, cleanup: () -> () }? = nil
local history: { { name: string, params: any? } } = {}
local overlays: { { root: Frame, cleanup: () -> () } } = {}

function Router.init(screenGui: ScreenGui)
	gui = screenGui
end

function Router.register(name: string, mount: Mount)
	screens[name] = mount
end

local function makeRoot(name: string, zIndex: number): Frame
	local root = Kit.new("Frame", {
		Name = name,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = zIndex,
	}) :: Frame
	-- A plain frame that slides up into place. (A CanvasGroup fade would cost
	-- a full-screen texture and soften text on phones, so it's avoided.)
	local slide = Kit.new("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromScale(0, 0.03),
		Parent = root,
	}) :: Frame
	root.Parent = gui
	Kit.tween(slide, Theme.Motion.PanelIn, { Position = UDim2.fromScale(0, 0) })
	return root
end

-- The frame a screen should build into.
local function content(root: Frame): Frame
	return (root:FindFirstChild("Content") :: any) :: Frame
end

local function unmount(entry: { root: Frame, cleanup: () -> () })
	local ok, err = pcall(entry.cleanup)
	if not ok then
		warn(`[LineupLab] screen cleanup failed: {err}`)
	end
	entry.root:Destroy()
end

function Router.show(name: string, params: any?, keepHistory: boolean?)
	local mount = screens[name]
	assert(mount, `no screen named {name}`)
	Router.closeOverlays()
	if current then
		if keepHistory ~= false then
			table.insert(history, { name = current.name, params = nil })
		end
		unmount(current)
		current = nil
	end
	local root = makeRoot(name, 1)
	local ok, cleanup = pcall(mount, content(root), params)
	if not ok then
		warn(`[LineupLab] screen {name} failed to open: {cleanup}`)
		cleanup = function() end
	end
	current = { name = name, root = root, cleanup = cleanup :: () -> () }
end

function Router.back()
	local previous = table.remove(history)
	if previous then
		Router.show(previous.name, previous.params, false)
	else
		Router.show("Hub", nil, false)
	end
end

-- Unmounts everything (screen and overlays) without opening anything, so
-- no menu loops keep running while the menu is hidden for a match.
function Router.clear()
	Router.closeOverlays()
	if current then
		unmount(current)
		current = nil
	end
	table.clear(history)
end

function Router.currentName(): string?
	return if current then current.name else nil
end

-- Shows a screen on top of the current one. Returns a function to close it.
function Router.overlay(name: string, params: any?): () -> ()
	local mount = screens[name]
	assert(mount, `no screen named {name}`)
	local root = makeRoot(name, 10 + #overlays)
	local ok, cleanup = pcall(mount, content(root), params)
	if not ok then
		warn(`[LineupLab] overlay {name} failed to open: {cleanup}`)
		cleanup = function() end
	end
	local entry = { root = root, cleanup = cleanup :: () -> () }
	table.insert(overlays, entry)
	return function()
		local index = table.find(overlays, entry)
		if index then
			table.remove(overlays, index)
			unmount(entry)
		end
	end
end

-- Is an overlay with this screen name open?
function Router.isOverlayOpen(name: string): boolean
	for _, entry in overlays do
		if entry.root.Name == name and entry.root.Parent then
			return true
		end
	end
	return false
end

-- Closes just the overlay that `from` (usually the screen's own root) is
-- inside, leaving any others open.
function Router.closeOverlay(from: Instance)
	for i = #overlays, 1, -1 do
		local entry = overlays[i]
		if from == entry.root or from:IsDescendantOf(entry.root) then
			table.remove(overlays, i)
			unmount(entry)
			return
		end
	end
	-- already closed (a second tap on Done): nothing to do
	if from:IsDescendantOf(game) then
		Router.closeOverlays()
	end
end

function Router.closeOverlays()
	while #overlays > 0 do
		unmount(table.remove(overlays) :: any)
	end
end

return Router
