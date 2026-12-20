local Syntax = require("@self/syntax")
local View = require("@self/code_view")

type Props = {
	view: View.CodeView,
	language: () -> string?,
	revision: State<number>,
	layout: () -> (),
	offset: State<number>,
	line: number,
	tail: number,
	height: () -> number,
	scroll: (number) -> (),
}

-- Sample at most one source row per pixel. Keep the viewport separate so
-- scrolling only moves the thumb, without re-tokenizing the document.
return function(p: Props): Node
	local view = p.view
	local function geometry(): (number, number, number)
		p.layout()
		local height = p.height()
		local rows = view:total_rows() + p.tail
		local extent = rows * p.line
		local track = math.min(height, rows * 3)
		local thumb = math.min(track, math.max(12, track * height / extent))
		return track - thumb, thumb, math.max(0, extent - height)
	end
	local function top(): number
		local travel, _, limit = geometry()
		if limit <= 0 then return 0 end
		return travel * math.clamp(p.offset:get() / limit, 0, 1)
	end
	local grab: number? = nil
	local function seek(y: number)
		local travel, _, limit = geometry()
		if travel > 0 then
			p.scroll(math.clamp((y - (grab or 0)) / travel, 0, 1) * limit)
		end
	end

	return ui.div {
		id = "code-minimap",
		w = 76, h_full = true, shrink = 0, relative = true,
		overflow = "hidden", cursor = "pointer",
		on_press = function(e)
			local _, thumb = geometry()
			local dy = e.local_y - top()
			grab = if dy >= 0 and dy <= thumb then dy else thumb / 2
			seek(e.local_y)
		end,
		on_pointer_move = function(e)
			if grab then
				seek(e.local_y)
			end
		end,
		on_release = function()
			grab = nil
		end,
		on_wheel = function(e): boolean?
			if e.ctrl or e.cmd then
				return nil
			end
			local _, _, limit = geometry()
			p.scroll(math.clamp(p.offset:peek() + e.dy, 0, limit))
			return true
		end,
		ui.canvas {
			w_full = true, h_full = true, pointer_events = "none", opacity = 0.65,
			draw = function(c, w, h)
				p.revision:get()
				p.layout()
				local base = Syntax.highlighter(p.language())
				local rows = view:total_rows()
				local step = math.min(3, h / (rows + p.tail))
				local samples = math.min(rows, math.floor(rows * step / 1.5))
				local last, state = 0, 0
				for i = 0, samples - 1 do
					local row = math.floor(i * rows / samples)
					local line = view:line_at(row)
					local part = row - view:row_of(line)
					local breaks = view.breaks[line]
					if part > 0 and (not breaks or not breaks[part]) then
						continue -- inline panel
					end
					local start = view:line_start(line) + (if breaks then breaks[part] or 0 else 0)
					local stop = if breaks and breaks[part + 1] then view:line_start(line) + breaks[part + 1] else view:line_end(line)
					local text = string.sub(view.text, start + 1, math.min(stop, start + 128))
					local spans: { Syntax.Span } = {}
					if base then
						spans, state = base(text, if line == last + 1 then state else 0)
					end
					last = line
					local x, pos, token = 3, 1, 1
					local y = i * rows * step / samples
					while pos <= #text and x < w - 3 do
						while spans[token] and spans[token][2] < pos do
							token += 1
						end
						local span = spans[token]
						local b = string.byte(text, pos)
						if b == 9 or b == 32 then
							x += if b == 9 then 4 else 1
							pos += 1
							continue
						end
						local painted = span and span[1] <= pos
						local edge = if painted then span[2] + 1 elseif span then span[1] else #text + 1
						local next_pos = math.min(edge, string.find(text, "%s", pos) or #text + 1)
						local width = math.max(1, next_pos - pos)
						c:rect(x, y, math.min(width, w - 3 - x), math.max(1, step * 0.65),
							if painted then span[3] else "$text.tertiary")
						x += width
						pos += width
					end
				end
			end,
		},
		ui.div {
			id = "code-minimap-viewport",
			absolute = true, left = 0, right = 0, top = top,
			h = function(): number
				local _, thumb = geometry()
				return thumb
			end,
			bg = "$text.primary", opacity = 0.14, pointer_events = "none",
		},
	}
end
