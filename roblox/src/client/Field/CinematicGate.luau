--!strict
-- Tells the field modules when a cutscene is on screen, so receiver icons
-- and field overlays (rings, outlines, trails, camera shake) step aside
-- while it plays and come back after.
--
-- A cutscene is "on" while PlayerGui.CinematicOverlay (built by
-- Cinematic/Overlay) is enabled.
--
--   CinematicGate.isActive()                 -- true while a cutscene shows
--   local stop = CinematicGate.onChange(fn)  -- fn(active) on every change

local Players = game:GetService("Players")

local CinematicGate = {}

type Listener = (active: boolean) -> ()

local OVERLAY_NAME = "CinematicOverlay"

local listeners: { Listener } = {}
local active = false
local started = false
local watched: ScreenGui? = nil
local watchConns: { RBXScriptConnection } = {}

local function set(on: boolean)
	if on == active then
		return
	end
	active = on
	for _, listener in table.clone(listeners) do
		task.spawn(listener, on)
	end
end

local function unwatch()
	for _, c in watchConns do
		c:Disconnect()
	end
	table.clear(watchConns)
	watched = nil
end

local function watch(playerGui: Instance, child: Instance)
	if child.Name ~= OVERLAY_NAME or not child:IsA("ScreenGui") then
		return
	end
	unwatch()
	local overlay = child :: ScreenGui
	watched = overlay
	local function update()
		set(overlay.Enabled and overlay:IsDescendantOf(playerGui))
	end
	table.insert(watchConns, overlay:GetPropertyChangedSignal("Enabled"):Connect(update))
	table.insert(
		watchConns,
		overlay.AncestryChanged:Connect(function()
			if not overlay:IsDescendantOf(playerGui) then
				if watched == overlay then
					unwatch()
				end
				set(false)
			end
		end)
	)
	update()
end

local function start()
	if started then
		return
	end
	started = true
	task.spawn(function()
		local player = Players.LocalPlayer
		if not player then
			return
		end
		local playerGui = player:WaitForChild("PlayerGui")
		local existing = playerGui:FindFirstChild(OVERLAY_NAME)
		if existing then
			watch(playerGui, existing)
		end
		playerGui.ChildAdded:Connect(function(child)
			watch(playerGui, child)
		end)
	end)
end

function CinematicGate.isActive(): boolean
	start()
	return active
end

-- Calls `listener(active)` whenever a cutscene starts or ends. Returns a
-- function that stops listening.
function CinematicGate.onChange(listener: Listener): () -> ()
	start()
	table.insert(listeners, listener)
	return function()
		local index = table.find(listeners, listener)
		if index then
			table.remove(listeners, index)
		end
	end
end

return CinematicGate
