local locale = require("@self/locale")
local HoverCard = require("@self/hover_card")
local IconButton = require("@self/icon_button").IconButton

export type Usage = { tokens: number?, window: number?, breakdown: { [string]: number }? }

local M = {}

function M.grouped(n: number): string
	local digits = string.format("%d", math.max(0, math.floor(n + 0.5)))
	local out = string.reverse((string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")))
	return (string.gsub(out, "^,", ""))
end

function M.fraction(u: Usage?): number?
	if u and u.tokens and u.window and u.window > 0 then
		return math.clamp(u.tokens / u.window, 0, 1)
	end
	return nil
end

function M.lines(u: Usage?): (string, string?)
	local tokens = if u then u.tokens else nil
	local window = if u then u.window else nil
	if tokens and window and window > 0 then
		return locale.s("ds.composer.context.of", { used = M.grouped(tokens), window = M.grouped(window) }),
			locale.s("ds.composer.context.left", { n = M.grouped(math.max(window - tokens, 0)) })
	elseif tokens then
		return locale.s("ds.composer.context.used_only", { n = M.grouped(tokens) }), locale.s("ds.composer.context.no_limit")
	elseif window and window > 0 then
		return locale.s("ds.composer.context.capacity", { n = M.grouped(window) }), locale.s("ds.composer.context.waiting")
	end
	return locale.s("ds.composer.context.unreported"), nil
end

function M.ink(f: number): string
	return if f >= 0.9 then "$danger" elseif f >= 0.75 then "$warning" else "$text.secondary"
end

function M.Ring(props: { fraction: () -> number, ink: ((f: number) -> string)? }): Node
	local ink = props.ink or M.ink
	return ui.canvas {
		w = 12,
		h = 12,
		shrink = 0,
		draw = function(c, w, h)
			local f = props.fraction()
			c:stroke(ui.path():arc(w / 2, h / 2, 5.25, 0, 360), "$border.strong", 1.5)
			if f > 0 then
				c:stroke(ui.path():arc(w / 2, h / 2, 5.25, -90, 360 * f), ink(f), 1.5, { cap = "round" })
			end
		end,
	}
end

function M.usage_ink(f: number): string
	return if f >= 0.95 then "$danger" elseif f >= 0.8 then "$warning" else "$accent"
end

type Part = { key: string, color: string, count: number }
local categories = {
	{ key = "systemPrompt", color = "$palette.gray.400" },
	{ key = "toolDefinitions", color = "$palette.violet.400" },
	{ key = "rules", color = "$palette.green.400" },
	{ key = "skills", color = "$palette.amber.400" },
	{ key = "dynamicTools", color = "$palette.pink.400" },
	{ key = "subagents", color = "$palette.blue.400" },
	{ key = "summary", color = "$palette.red.400" },
	{ key = "conversation", color = "$palette.orange.400" },
	{ key = "cachedInput", color = "$palette.violet.400" },
	{ key = "input", color = "$palette.orange.400" },
	{ key = "reasoning", color = "$palette.green.400" },
	{ key = "output", color = "$palette.blue.400" },
}

-- Keep provider totals authoritative. Overlapping counters cannot form a stack.
local function parts(u: Usage?): { Part }
	local out: { Part } = {}
	if not u or not u.tokens or u.tokens <= 0 then
		return out
	end
	local left = u.tokens
	if u.breakdown then
		for _, category in categories do
			local n = u.breakdown[category.key] or 0
			if n < 0 or n > left then
				table.clear(out)
				left = u.tokens
				break
			elseif n > 0 then
				table.insert(out, { key = category.key, color = category.color, count = n })
				left -= n
			end
		end
	end
	if left > 0 and #out > 0 then
		table.insert(out, { key = "other", color = "$palette.gray.400", count = left })
	end
	return out
end

function M.Card(props: { usage: () -> Usage?, collapse: (() -> ())? }): Node
	local usage = props.usage
	local rows = ui.computed(function(): { Part }
		return parts(usage())
	end)
	local function fraction(): number?
		return M.fraction(usage())
	end
	local function known(): boolean
		return fraction() ~= nil
	end
	local function percent(): string
		return locale.s("ds.composer.context.percent", { n = math.floor((fraction() or 0) * 100 + 0.5) })
	end
	local content = {
		id = "composer-context-card",
		w = if props.collapse then nil else 332,
		w_full = props.collapse ~= nil,
		p = "$space.3",
		gap = "$space.2",
		ui.row {
			items = "center", gap = "$space.2",
			ui.text {
				locale.t("ds.composer.context.heading"),
				grow = 1, text_size = "$font.size.sm", weight = "$font.weight.medium",
			},
			ui.show(known, ui.text {
				percent, tabular = true, text_size = "$font.size.sm", weight = "$font.weight.medium",
				color = function(): string
					return M.ink(fraction() or 0)
				end,
			}),
			if props.collapse then IconButton {
				id = "composer-context-collapse", icon = "minus", size = "sm",
				label = locale.t("ds.composer.context.collapse"), on_click = props.collapse,
			} else nil,
		},
		ui.text {
			function(): string
				return (M.lines(usage()))
			end,
			id = "composer-context-used", tabular = true, text_size = "$font.size.sm", color = "$text.secondary",
		},
		ui.show(known, ui.canvas {
			id = "composer-context-bar", role = "status", label = percent,
			w_full = true, h = 6, rounded = "$radius.full", overflow = "hidden",
			draw = function(c, w, h)
				local u = usage()
				c:rect(0, 0, w, h, "$kcode.switch.track", h / 2)
				if not u or not u.tokens or not u.window or u.window <= 0 then
					return
				end
				local scale = w / math.max(u.tokens, u.window)
				local sections = rows:get()
				if #sections == 0 and u.tokens > 0 then
					c:rect(0, 0, u.tokens * scale, h, M.ink(fraction() or 0), h / 2)
				end
				local x = 0
				for _, row in sections do
					local width = row.count * scale
					local gap = if width >= 4 then 1 else 0
					c:rect(x, 0, width - gap, h, row.color, math.min(2, width / 3))
					x += width
				end
			end,
		}),
		ui.show(function(): boolean
			local u = usage()
			return u ~= nil and (u.tokens or 0) > 0 and #rows:get() == 0
		end, ui.text {
			id = "composer-context-no-details",
			locale.t("ds.composer.context.no_details"),
			text_size = "$font.size.xs", color = "$text.secondary",
		}),
		ui.each(rows, function(part: Part): Node
			return ui.row {
				w_full = true, items = "center", gap = "$space.2",
				ui.div { w = 10, h = 10, rounded = "$radius.sm", bg = part.color, shrink = 0 },
				ui.text {
					locale.t(`ds.composer.context.{part.key}`), grow = 1, text_size = "$font.size.sm",
					color = "$text.primary",
				},
				ui.text {
					M.grouped(part.count), id = `composer-context-{part.key}`,
					tabular = true, text_size = "$font.size.sm", color = "$text.secondary",
				},
			}
		end, {
			key = function(part: Part): string
				return `{part.key}:{part.count}`
			end,
			w_full = true, gap = "$space.1",
		}),
		ui.show(function(): boolean
			local _, second = M.lines(usage())
			return second ~= nil
		end, ui.text {
			function(): string
				local _, second = M.lines(usage())
				return second or ""
			end,
			id = "composer-context-left", tabular = true, text_size = "$font.size.xs", color = "$text.tertiary",
		}),
	}
	return if props.collapse then ui.column(content) else HoverCard.Card(content)
end

return M
