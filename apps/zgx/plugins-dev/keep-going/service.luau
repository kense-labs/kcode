local kcode = require("./kcode")("keep-going")

local MARKER = "[continue]"

local function asks(reply: string?): boolean
	if type(reply) ~= "string" then
		return false
	end
	local last = ""
	for line in string.gmatch(reply, "[^\n]+") do
		if string.match(line, "%S") then
			last = line
		end
	end
	return string.match(last, "^%s*(.-)%s*$") == MARKER
end

kcode.on("turn.finished", function(e)
	if e.outcome ~= "completed" or not asks(e.reply) then
		return
	end
	local sent = kcode.send_message({ chat = e.chat, text = "continue" }):await()
	kcode.emit("continued", { chat = e.chat, delivery = sent.delivery })
end)
