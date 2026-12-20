--!strict

local kcode = require("./kcode")("github")
local Badge = require("./badge")
local CardRow = require("./card_row")
local pulls = require("./pulls")(kcode)
local watch = require("./watch")(kcode, pulls)
local Viewer = require("./viewer")(kcode, pulls)
local Board = require("./board")(kcode, pulls, Viewer)
require("./notices")(kcode, watch)

kcode.place {
	at = ".session-title",
	after = function(): Node
		local id = kcode.need("session").id
		local show_pr = kcode.live("sidebar_show_pr")
		local pr = watch.pr(id)
		local panel = kcode.context("panel")
		return ui.show(function(): boolean
			return show_pr() ~= false and pr() ~= nil
		end, Badge {
			words = kcode,
			pr = pr,
			on_open = function()
				local now = pr()
				if now and panel then
					kcode.open({ session = id })
					panel.open_tab {
						kind = "github-pr",
						title = if now.title and now.title ~= "" then now.title else `#{now.number}`,
						icon = "pull-request",
						data = { url = now.url, number = now.number, session = id },
					}
				end
			end,
		})
	end,
}

kcode.place {
	at = ".session-card-end",
	after = function(): Node
		local pr = watch.pr(kcode.need("session").id)
		return ui.show(function(): boolean
			return pr() ~= nil
		end, CardRow(pr))
	end,
}

local GitSlot = require("./git_slot")(kcode, watch)
kcode.place {
	at = "slot:git.branch",
	after = GitSlot.build,
}

require("./git_history")(kcode, pulls)

kcode.place {
	at = "slot:kcode.panel.details",
	after = require("./panel_row")(kcode, watch),
}

kcode.tab("github-pr", function(tab: any): Node
	return Viewer { tab = tab }
end)

kcode.page {
	id = "pulls",
	title = kcode.t("page.pulls"),
	icon = "pull-request",
	build = function(page: any): Node
		return Board { page = page, panel = kcode.context("panel") }
	end,
}
