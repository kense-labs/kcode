-- The composer "+" opens actions above the draft. Keep command prefixes editable.
local Menu = require("@self/menu")
local Icon = require("@self/icon")
local TextField = require("@self/text_field")
local Search = require("@self/search_field")
local locale = require("@self/locale")

return function(props: any, field: any, width: State<number>, trigger: (toggle: () -> ()) -> Node): Node
	local open = ui.use_state(false)
	local value = props.value
	local function mode_prefix(text: string): string?
		local name = string.match(text, "^/(%a+)%s+")
		if name == "goal" then
			return string.match(text, "^/goal%s+%-%-budget%s+%d+%s+") or string.match(text, "^/goal%s+")
		end
		return if name == "multi" or name == "ask" or name == "debug" then string.match(text, "^/%a+%s+") else nil
	end
	local function edit(prefix: string, mode: boolean)
		local el = field:peek()
		if not el then
			return
		end
		local text = value:peek()
		local n = #text
		local current = mode_prefix(text)
		if mode then
			el:set_selection_bytes(0, if current then #current else 0)
			el:replace_selection(if current == prefix then "" else prefix)
		else
			el:set_selection_bytes(n, n)
			el:replace_selection((if n > 0 and not string.match(text, "%s$") then " " else "") .. prefix)
		end
		el:focus()
		local last = #value:peek()
		el:set_selection_bytes(last, last)
	end
	return ui.popover(Menu.panel {
		id = "composer-actions",
		open = open,
		anchor = trigger(function() open:toggle() end),
		placement = { side = "top", align = "start", offset = 10 },
		w = function(): number
			return math.clamp(width:get() - 16, 250, 720)
		end,
		build = function(): Node
			local query = ui.use_state("")
			local items = {}
			local function add(key: string, icon: string, color: string, run: () -> (), active: boolean?)
				table.insert(items, { key = key, icon = icon, color = color, run = run, active = active })
			end
			local plan = props.plan
			local codex = props.actions_agent() == "codex"
			local current = if codex then mode_prefix(value:peek()) else nil
			local budget = ui.use_state(string.match(current or "", "%-%-budget%s+(%d+)") or "")
			if plan then
				add("plan", "checklist", "$warning", function()
					if current then edit("", true) end
					plan:toggle()
					local el = field:peek()
					if el then el:focus() end
				end, plan:peek())
			end
			if codex then
				local function mode(name: string, icon: string, ink: string)
					add(name, icon, ink, function()
						if plan then plan:set(false) end
						local prefix = "/" .. name .. " "
						if name == "goal" and budget:peek() ~= "" then
							prefix ..= "--budget " .. budget:peek() .. " "
						end
						edit(prefix, true)
					end, current ~= nil and string.match(current, "^/(%a+)") == name)
				end
				mode("debug", "action-debug", "$danger")
				mode("multi", "users-group-rounded", "$accent")
				mode("ask", "chat-round-line", "$success")
				mode("goal", "flag", "$accent")
			end
			add("skills", "magic-stick", "$accent", function() edit("/", false) end)
			add("context", "chat-round-line", "$text.secondary", function() edit("@", false) end)
			if props.on_attach then
				add("files", "paperclip", "$text.secondary", props.on_attach)
			end
			if props.on_mcp then
				add("mcp", "widget", "$text.secondary", props.on_mcp)
			end
			local function matches(item: any): boolean
				local k = "ds.composer.actions." .. item.key
				local text = item.key .. " " .. locale.s(k) .. " " .. locale.s(k .. "_hint")
				return string.find(string.lower(text), string.lower(query:get()), 1, true) ~= nil
			end
			local function choose(item: any)
				if item.key == "goal" and budget:peek() ~= "" and
					(not string.match(budget:peek(), "^[1-9]%d*$") or #budget:peek() > 15) then
					require("@self/toast").show { title = locale.t("ds.composer.actions.invalid"), tone = "warning" }
					return
				end
				open:set(false)
				ui.after(0, item.run)
			end
			local function first(): any
				for _, item in items do
					if matches(item) then return item end
				end
				return nil
			end
			local rows: { Node } = {
				Search {
					value = query, w_full = true, quiet = true, autofocus = true,
					placeholder = locale.t("ds.composer.actions.search"),
					on_commit = function()
						local item = first()
						if item then choose(item) end
					end,
				},
				ui.div { w_full = true, h = 1, bg = "$border", my = "$space.1" },
			}
			for _, item in items do
				local k = "ds.composer.actions." .. item.key
				if item.key == "files" then
					table.insert(rows, ui.show(function() return query:get() == "" end, ui.div { w_full = true, h = 1, bg = "$border", my = "$space.1" }))
				end
				table.insert(rows, ui.show(function() return matches(item) end, ui.row(Menu.look {
					role = "button", label = locale.t(k), focusable = true, h = 34,
					on_click = function() choose(item) end,
					ui.div { color = item.color, shrink = 0, Icon { name = item.icon, size = 16 } },
					ui.text { locale.t(k), color = "$text.primary", weight = "$font.weight.medium", shrink = 0 },
					ui.text { locale.t(k .. "_hint"), color = "$text.secondary", truncate = true, grow = 1, min_w = 0 },
					if item.key == "goal" then ui.div {
						w = 152, shrink = 0, on_click = function() end,
						TextField { value = budget, size = "sm", inputmode = "numeric", w_full = true,
							name = locale.t("ds.composer.actions.budget"), placeholder = locale.t("ds.composer.actions.budget"),
							on_commit = function() choose(item) end },
					} else nil,
					if item.active then Icon { name = "check", size = 14 } else nil,
				})))
			end
			table.insert(rows, ui.show(function() return first() == nil end, ui.text {
				locale.t("ds.composer.actions.empty"), color = "$text.secondary", p = "$space.2",
			}))
			return ui.column { w_full = true, p = "$space.2", table.unpack(rows) }
		end,
	})
end
