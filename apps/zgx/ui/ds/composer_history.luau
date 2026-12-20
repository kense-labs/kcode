-- Traverse the loaded transcript lazily. IDs survive prepending older pages.
local M = {}
export type Source = () -> (string?, any)
type Cursor = { id: string, shown: string, draft: string, caret: number }

function M.bind(source: Source, value: State<string>, field: any, width: () -> number)
	-- The main composer follows the selected chat. Keep each draft with its own cursor.
	local cursors: { [string]: Cursor } = {}
	local function reset()
		local chat = source()
		if chat then cursors[chat] = nil end
	end

	local function move(up: boolean): boolean
		local chat, rows = source()
		local el = field:peek()
		if not chat or not rows or not el then return false end
		local text = value:peek()
		local current = cursors[chat]
		if current and current.shown ~= text then
			reset()
			current = nil
		end
		if not up and not current then return false end
		local a, b = el:selection_bytes()
		if not a or a ~= b then return false end
		-- Leave vertical movement in multiline and soft-wrapped drafts to the editor.
		if up and a ~= 0 then
			if a ~= #text then return false end
			if not current then
				local size = el:text_metrics(width())
				if string.find(text, "\n") or not size or size.wrapped_height > size.line_height + 0.5 then
					return false
				end
			end
		elseif not up and a ~= #text then
			return false
		end
		local n = rows:len()
		local index = if current then rows:index_of("id", current.id) else n + 1
		if not index then
			reset()
			return false
		end
		local step = if up then -1 else 1
		local nextText, caret
		for i = index + step, if up then 1 else n, step do
			local row = rows:at(i)
			if row and row.role == "user" and not row.sender and row.waiting ~= "failed"
				and row.waiting ~= "sending" and type(row.text) == "string" and string.find(row.text, "%S") then
				nextText = row.text
				caret = #nextText
				cursors[chat] = { id = row.id, shown = nextText,
					draft = if current then current.draft else text,
					caret = if current then current.caret else a }
				break
			end
		end
		if not nextText then
			if up or not current then return current ~= nil end
			nextText, caret = current.draft, current.caret
			reset()
		end
		if nextText ~= text then
			el:set_selection_bytes(0, #text)
			el:replace_selection(nextText)
		end
		el:set_selection_bytes(caret, caret)
		return true
	end
	return { move = move, reset = reset }
end
return M
