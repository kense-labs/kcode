local kcode = require("./kcode")("session-status")

local WORDS: { [string]: string } = {
	working = "Working",
	input = "Waiting for you",
	approval = "Needs your approval",
	failed = "Stopped",
	done = "Done",
}

kcode.place {
	at = "#page-title",
	after = function(): Node
		local id = kcode.need("session").id
		return ui.text {
			id = "session-status",
			function(): string
				return WORDS[kcode.context_of("session", id).status or ""] or ""
			end,
			text_size = "$font.size.sm",
			color = "$text.secondary",
			tabular = true,
		}
	end,
}
