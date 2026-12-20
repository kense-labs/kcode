local kcode = require("./kcode")("keep-going")

kcode.service():on("continued", function(e)
	local title = e.chat
	local session = kcode.sessions()[e.chat]
	if session and session.title then
		title = session.title
	end
	kcode.toast(`Sent "continue" to {title}.`)
end)
