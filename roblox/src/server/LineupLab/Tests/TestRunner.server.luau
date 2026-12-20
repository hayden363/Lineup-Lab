--!strict
-- Tiny Studio-only test runner for Lineup Lab. No packages needed.
--
-- To run: in Studio, give Workspace a boolean attribute LineupLabRunTests =
-- true, then press Play (or Run). Turning the attribute on while the game is
-- running also starts a run. It never runs outside Studio.
--
-- Every ModuleScript in this folder whose name ends in ".spec" returns
--   function(t) ... end
-- and checks things with
--   t.ok(condition, message)
--   t.eq(actual, expected, message)
-- A spec that errors counts as one failure; the others still run.

local RunService = game:GetService("RunService")

if not RunService:IsStudio() then
	return
end

export type T = {
	ok: (condition: any, message: string?) -> (),
	eq: (actual: any, expected: any, message: string?) -> (),
}

local running = false

local function runAll()
	if running then
		return
	end
	running = true
	local passed, failed = 0, 0
	local failures: { string } = {}

	local specs: { ModuleScript } = {}
	for _, child in script.Parent:GetChildren() do
		if child:IsA("ModuleScript") and string.sub(child.Name, -5) == ".spec" then
			table.insert(specs, child)
		end
	end
	table.sort(specs, function(a, b)
		return a.Name < b.Name
	end)

	for _, spec in specs do
		local specName = string.sub(spec.Name, 1, -6)
		local t: T = {
			ok = function(condition: any, message: string?)
				if condition then
					passed += 1
				else
					failed += 1
					table.insert(failures, `{specName}: {message or "expected a true value"}`)
				end
			end,
			eq = function(actual: any, expected: any, message: string?)
				if actual == expected then
					passed += 1
				else
					failed += 1
					table.insert(
						failures,
						`{specName}: {message or "values differ"} (got {tostring(actual)}, want {tostring(expected)})`
					)
				end
			end,
		}
		local ok, err = pcall(function()
			local fn = require(spec) :: any
			assert(typeof(fn) == "function", "spec must return a function")
			fn(t)
		end)
		if not ok then
			failed += 1
			table.insert(failures, `{specName}: errored: {err}`)
		end
	end

	for _, line in failures do
		warn(`[LineupLab tests] FAIL {line}`)
	end
	local summary = `[LineupLab tests] {#specs} specs, {passed} passed, {failed} failed`
	if failed == 0 then
		print(`{summary}. All good.`)
	else
		warn(summary)
	end
	running = false
end

if workspace:GetAttribute("LineupLabRunTests") == true then
	task.defer(runAll)
end
workspace:GetAttributeChangedSignal("LineupLabRunTests"):Connect(function()
	if workspace:GetAttribute("LineupLabRunTests") == true then
		task.defer(runAll)
	end
end)
