-- A snapshot from thread/goal/updated. Never infer goal completion from a turn ending.
local locale = require("@self/locale")
local Icon = require("@self/icon")
local statuses = { active = true, paused = true, blocked = true, usageLimited = true, budgetLimited = true, complete = true }

return function(read: () -> any): Node
	local function budgeted(): boolean
		local g = read()
		return g ~= nil and type(g.tokenBudget) == "number" and g.tokenBudget > 0
	end
	local function usage(): string
		local g = read()
		if not g then return "" end
		local elapsed = locale.elapsed(g.timeUsedSeconds)
		if budgeted() then
			return locale.s("ds.composer.goal.budgeted", { used = g.tokensUsed, budget = g.tokenBudget, elapsed = elapsed })
		end
		return locale.s("ds.composer.goal.used", { used = g.tokensUsed, elapsed = elapsed })
	end
	local function ink(): string
		local g = read()
		if g and g.status == "complete" then return "$success" end
		return if g and g.status == "active" then "$accent" else "$warning"
	end
	return ui.show(function() return read() ~= nil end, ui.column {
		id = "composer-goal", w_full = true, px = "$space.4", pt = "$space.3", gap = "$space.1",
		ui.row {
			w_full = true, items = "center", gap = "$space.2",
			ui.div { color = ink, Icon { name = "flag", size = 14 } },
			ui.text {
				function()
					local g = read()
					return if g then g.objective else ""
				end,
				color = "$text.primary", weight = "$font.weight.medium", grow = 1, min_w = 0, truncate = true,
			},
			ui.text {
				function()
					local g = read()
					if not g then return "" end
					return if statuses[g.status] then locale.s(`ds.composer.goal.{g.status}`) else g.status
				end,
				color = ink, shrink = 0, text_size = "$font.size.sm",
			},
		},
		ui.text { usage, color = "$text.secondary", text_size = "$font.size.sm", tabular = true },
		ui.show(budgeted, ui.canvas {
			id = "composer-goal-budget", role = "status", label = usage, h = 5, w_full = true,
			draw = function(c, w, h)
				if not budgeted() then return end
				local g = read()
				c:rect(0, 0, w, h, "$kcode.switch.track", h / 2)
				local used = w * math.clamp(g.tokensUsed / g.tokenBudget, 0, 1)
				if used > 0 then c:rect(0, 0, used, h, ink(), h / 2) end
			end,
		}),
	})
end
