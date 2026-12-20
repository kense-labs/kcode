local kcode = require("./kcode")("account-rotate")

local service = kcode.service()

service:on("rotating", function(e)
	if e.status == "waiting" then
		kcode.toast(`Claude Code is at {e.remaining}% ({e.window}). Switching to {e.to} when its chats finish.`)
	end
end)

service:on("rotated", function(e)
	kcode.toast(`Claude Code switched to {e.to}.`)
end)

service:on("stuck", function(e)
	kcode.toast(`Claude Code is at {e.remaining}% ({e.window}), and no other saved account has more left.`)
end)
