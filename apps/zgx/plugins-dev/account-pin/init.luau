local kcode = require("./kcode")("account-pin")

local service = kcode.service()

service:on("pinned", function(e)
	kcode.toast(`A new Claude Code chat is running on {e.to}.`)
end)

service:on("lost", function(e)
	kcode.toast(`A saved account was removed; its chats run on the active account now.`)
end)
