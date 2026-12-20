ui.theme.strict("warn")
local ds = require("@ds")
local Composer = require("@ds/composer")
local Cargo = require("@ds/composer_cargo")
local Ask = require("@ds/composer_ask")
ds.setup()

local history = ui.state("test_history", {} :: { any })
local chat = ui.state("test_history_chat", "a")
local agent = ui.state("test_actions_agent", "codex")
local goal = ui.state("test_thread_goal", nil :: any)
ui.command {
	id = "test_actions_chinese",
	title = "Chinese composer",
	run = function() ui.locale:set("zh-Hans") end,
}

local HARNESSES: { ds.Harness } = { { id = "claude", label = "Claude", mark = "claude" } }
local MODELS: { ds.Model } = { { value = "sonnet", label = "Sonnet", harness = "claude" } }
local PROJECTS: { Composer.Project } = {
	{ value = "atlas", label = "Atlas", hue = "violet" },
	{ value = "borealis", label = "Borealis", hue = "blue" },
	{ value = "none", label = "No project" },
}

return ui.column {
	w_full = true,
	h_full = true,
	p = "$space.4",
	justify = "end",
	ds.Composer {
		history = function() return chat:get(), history end,
		goal = function() return goal:get() end,
		actions_agent = function() return agent:get() end,
		plan = ui.state("test_composer_plan", false),
		value = ui.state("test_composer_draft", ""),
		model = ui.state("test_composer_model", "sonnet" :: string?),
		effort = ui.state("test_composer_effort", "medium" :: string?),
		harnesses = HARNESSES,
		models = MODELS,
		notice = ui.state("test_composer_notice", nil :: Composer.Notice?),
		dictating = ui.state("test_composer_dictating", false),
		cargo = ui.state("test_composer_cargo", {} :: { Cargo.Item }),
		question = ui.state("test_composer_question", nil :: Ask.Question?),
		project = ui.state("test_composer_project", "atlas" :: string?),
		projects = PROJECTS,
	},
}
