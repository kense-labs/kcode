local model = require("../screens/settings/orchestration_model")

local function shows(app: any, scope: string, text: string): boolean
	return app:tree(scope):find(text, 1, true) ~= nil
end

local PAGE = "#settings-page"
local NAV = "#settings-nav"

local function open(): any
	local app = mount("shell_fixture.luau")
	app:resize(1200, 900)
	app:frames(30)
	app:command("settings_stub.sign_in")
	app:command("shell.settings")
	app:frames(20)
	app:click(`{NAV} >> role:tab "Orchestration"`)
	app:frames(25)
	return app
end

local MULTI_CATALOG = {
	state = "ready",
	harnesses = {
		{ id = "claude-code", label = "Claude", mark = "claude" },
		{ id = "codex", label = "Codex", mark = "openai" },
		{ id = "gemini", label = "Gemini", mark = "gemini" },
	},
	models = {
		{ value = "claude-code/sonnet", label = "Sonnet", harness = "claude-code", default = true },
		{ value = "claude-code/opus", label = "Opus", harness = "claude-code" },
		{ value = "codex/gpt-5.4", label = "GPT-5.4", harness = "codex", default = true },
		{ value = "codex/gpt-5.4-mini", label = "GPT-5.4 Mini", harness = "codex" },
		{ value = "gemini/gemini-3-pro", label = "Gemini 3 Pro", harness = "gemini", default = true },
	},
}

test("auto resolution assigns role-preferred signed-in harnesses and default models", function()
	local agents_now = {
		state = "found",
		list = {
			{ id = "claude-code", installed = true, enabled = true, login = "signed_in", accounts = { { id = "a1" } } },
			{ id = "codex", installed = true, enabled = true, login = "signed_in", accounts = { { id = "a2" } } },
			{ id = "gemini", installed = true, enabled = true, login = "none", accounts = {} },
		},
	}
	local o = model.resolve_node("O", {}, MULTI_CATALOG, agents_now)
	expect(o.status).to_be("auto")
	expect(o.harness_id).to_be("claude-code")
	expect(o.model_value).to_be("claude-code/sonnet")

	local b = model.resolve_node("B", {}, MULTI_CATALOG, agents_now)
	expect(b.status).to_be("auto")
	expect(b.harness_id).to_be("codex")
	expect(b.model_value).to_be("codex/gpt-5.4")

	-- R prefers gemini, but gemini is not signed in while codex/claude are -> picks a signed-in usable harness.
	local r = model.resolve_node("R", {}, MULTI_CATALOG, agents_now)
	expect(r.status).to_be("auto")
	expect(r.harness_id).to_be("codex")
	expect(r.model_value).to_be("codex/gpt-5.4")
end)

test("single available harness cleanly covers all 7 command roles", function()
	local single = {
		state = "ready",
		harnesses = { { id = "codex", label = "Codex", mark = "openai" } },
		models = { { value = "codex/gpt-5.4", label = "GPT-5.4", harness = "codex", default = true } },
	}
	local all = model.resolve_all({}, single)
	local s = model.summary(all)
	expect(s.total).to_be(7)
	expect(s.ready).to_be(7)
	expect(s.auto).to_be(7)
	expect(s.unavailable).to_be(0)
	for _, role in model.ROLES do
		expect(all[role.id].harness_id).to_be("codex")
		expect(all[role.id].model_value).to_be("codex/gpt-5.4")
	end
end)

test("custom overrides and fallbacks handle missing models, offline harnesses, and resets", function()
	local b1 = model.set_harness({}, "B", "claude-code")
	b1 = model.set_model(b1, "B", "claude-code/opus", MULTI_CATALOG)
	local res = model.resolve_node("B", b1, MULTI_CATALOG)
	expect(res.status).to_be("custom")
	expect(res.harness_id).to_be("claude-code")
	expect(res.model_value).to_be("claude-code/opus")
	expect(res.model_auto).to_be(false)

	-- Switching harness clears stale model override.
	local b2 = model.set_harness(b1, "B", "codex")
	local res2 = model.resolve_node("B", b2, MULTI_CATALOG)
	expect(res2.status).to_be("custom")
	expect(res2.harness_id).to_be("codex")
	expect(res2.model_value).to_be("codex/gpt-5.4")
	expect(res2.model_auto).to_be(true)

	-- Missing model falls back to same harness's default model.
	local missing_model = { B = { harness = "codex", model = "codex/retired-model" } }
	local res3 = model.resolve_node("B", missing_model, MULTI_CATALOG)
	expect(res3.status).to_be("fallback")
	expect(res3.fallback_reason).to_be("model_missing")
	expect(res3.harness_id).to_be("codex")
	expect(res3.model_value).to_be("codex/gpt-5.4")

	-- Unavailable harness falls back to a working available harness.
	local offline_harness = { M = { harness = "cursor", model = "cursor/auto" } }
	local res4 = model.resolve_node("M", offline_harness, MULTI_CATALOG)
	expect(res4.status).to_be("fallback")
	expect(res4.fallback_reason).to_be("harness_unavailable")
	expect(res4.harness_id).to_be("codex")
	expect(res4.model_value).to_be("codex/gpt-5.4")

	-- Empty catalog differentiates loading vs unavailable.
	expect(model.resolve_node("O", {}, { state = "looking", harnesses = {}, models = {} }).status).to_be("loading")
	expect(model.resolve_node("O", {}, { state = "ready", harnesses = {}, models = {} }).status).to_be("unavailable")

	-- Reset node and reset all.
	expect(model.count_overrides(b1)).to_be(1)
	expect(model.count_overrides(model.reset_node(b1, "B"))).to_be(0)
	expect(model.count_overrides(model.reset_all())).to_be(0)
end)

test("Orchestration settings page renders the 7-billet workflow and configures nodes via a modal form dialog", function()
	local app = open()
	expect(app:state("shell_route_path")).to_be("/settings/orchestration")
	expect(shows(app, PAGE, "Orchestration")).to_be(true)
	-- Red-boxed section headers are removed from the page layout.
	expect(shows(app, PAGE, "Tactical command workflow")).to_be(false)
	expect(shows(app, PAGE, "Selected node")).to_be(false)
	expect(shows(app, PAGE, "Built-in Kburn skills")).to_be(false)
	expect(app:has("#orchestration-node-dialog")).to_be(false)
	for _, label in { "Task Force Commander", "Assault Leader", "Flank Recon", "Tactical Integrator", "Chief of Staff", "Tech Intel Specialist", "Field Archivist" } do
		expect(shows(app, "#orchestration-workflow", label)).to_be(true)
	end
	expect(shows(app, "#orchestration-workflow", "7/7 ready")).to_be(true)
	expect(shows(app, "#orchestration-workflow", "Claude · Opus")).to_be(true)

	-- Clicking Assault Leader opens its modal config dialog; Cancel discards draft edits.
	app:click("#orchestration-node-B")
	app:frames(20)
	expect(app:state("settings_orchestration_selected")).to_be("B")
	expect(app:state("settings_orchestration_dialog")).to_be(true)
	expect(app:has('role:dialog "B · Assault Leader"')).to_be(true)
	expect(app:has("#orchestration-node-dialog")).to_be(true)

	app:click("#orchestration-harness-select >> role:button")
	app:frames(10)
	app:click('role:menuitem "Claude"')
	app:frames(15)
	app:click('role:dialog "B · Assault Leader" >> role:button "Cancel"')
	app:frames(20)
	expect(app:state("settings_orchestration_dialog")).to_be(false)
	local bindings = app:state("settings_orchestration_bindings") :: any
	expect(if bindings then bindings.B else nil).to_be(nil)

	-- Re-open, pin Claude + Opus, and Save.
	app:click("#orchestration-node-B")
	app:frames(20)
	app:click("#orchestration-harness-select >> role:button")
	app:frames(10)
	app:click('role:menuitem "Claude"')
	app:frames(15)
	app:click("#orchestration-model-select >> role:button")
	app:frames(10)
	app:click('role:menuitem "Opus"')
	app:frames(15)
	app:click('role:dialog "B · Assault Leader" >> role:button "Save"')
	app:frames(20)
	expect(app:state("settings_orchestration_dialog")).to_be(false)
	bindings = app:state("settings_orchestration_bindings") :: any
	expect(bindings.B.harness).to_be("claude-code")
	expect(bindings.B.model).to_be("opus")
	expect(shows(app, "#orchestration-workflow", "1 custom · 6 auto")).to_be(true)

	-- Re-open and reset the node to Auto inside the dialog, then Save.
	app:click("#orchestration-node-B")
	app:frames(20)
	app:click("#orchestration-reset-node")
	app:frames(15)
	app:click('role:dialog "B · Assault Leader" >> role:button "Save"')
	app:frames(20)
	bindings = app:state("settings_orchestration_bindings") :: any
	expect(bindings.B).to_be(nil)
	expect(shows(app, "#orchestration-workflow", "0 custom · 7 auto")).to_be(true)

	-- Pin again and verify top-level Reset all clears every override.
	app:click("#orchestration-node-B")
	app:frames(20)
	app:click("#orchestration-harness-select >> role:button")
	app:frames(10)
	app:click('role:menuitem "Claude"')
	app:frames(15)
	app:click('role:dialog "B · Assault Leader" >> role:button "Save"')
	app:frames(20)
	expect(shows(app, "#orchestration-workflow", "1 custom · 6 auto")).to_be(true)
	app:click("#orchestration-reset-all")
	app:frames(15)
	bindings = app:state("settings_orchestration_bindings") :: any
	expect(bindings.B).to_be(nil)
	expect(shows(app, "#orchestration-workflow", "0 custom · 7 auto")).to_be(true)
end)

test("Settings search finds Orchestration in English and Chinese and localization uses 智能体 without Harness", function()
	local app = open()
	app:type(`{NAV} >> #settings-search`, "编排")
	app:frames(10)
	expect(app:has(`#settings-search-results >> "Orchestration"`)).to_be(true)

	app:fill(`{NAV} >> "Search settings"`, "")
	app:frames(10)
	app:click(`{NAV} >> role:tab "General"`)
	app:frames(20)
	app:click("#settings-language >> role:button")
	app:frames(10)
	app:click('role:menuitem "简体中文"')
	app:frames(20)
	app:click(`{NAV} >> role:tab "编排"`)
	app:frames(20)
	expect(shows(app, "#orchestration-workflow", "行动指挥官")).to_be(true)
	expect(shows(app, "#orchestration-workflow", "突击队长")).to_be(true)
	expect(shows(app, "#orchestration-workflow", "作战参谋长")).to_be(true)
	expect(shows(app, PAGE, "特种作战指挥流")).to_be(false)
	expect(shows(app, PAGE, "选中节点配置")).to_be(false)
	expect(shows(app, PAGE, "内置 Kburn 作战技能")).to_be(false)
	expect(shows(app, PAGE, "Harness")).to_be(false)
	expect(shows(app, "#orchestration-builtin-skills", "项目建制初始化")).to_be(true)

	-- Open a node dialog in Chinese and verify Harness is translated to 智能体 with no (Harness) suffix.
	app:click("#orchestration-node-M")
	app:frames(20)
	expect(app:has('role:dialog "M · 战术集结官"')).to_be(true)
	expect(shows(app, "#orchestration-node-dialog", "智能体")).to_be(true)
	expect(shows(app, "#orchestration-node-dialog", "Harness")).to_be(false)
	app:click('role:dialog "M · 战术集结官" >> role:button "取消"')
	app:frames(20)
	expect(app:state("settings_orchestration_dialog")).to_be(false)
end)

test("Built-in Kburn skills catalog covers all 12 skills and one-click Use inserts the skill into chat", function()
	expect(#model.SKILLS).to_be(12)
	local seen: { [string]: boolean } = {}
	for _, phase in model.SKILL_PHASES do
		for _, skill in model.skills_in_phase(phase) do
			seen[skill.name] = true
		end
	end
	for _, name in { "k-init", "k-goal", "k-plan", "k-task", "k-go", "k-loop", "k-yolo", "k-status", "k-progress", "k-review", "k-wiki", "k-clean" } do
		expect(seen[name]).to_be(true)
	end

	local app = open()
	for _, name in { "k-init", "k-goal", "k-plan", "k-task", "k-go", "k-loop", "k-yolo", "k-status", "k-progress", "k-review", "k-wiki", "k-clean" } do
		expect(shows(app, "#orchestration-builtin-skills", `${name}`)).to_be(true)
	end

	app:scroll("#settings", 500)
	app:frames(10)
	app:click("#orchestration-skill-use-k-init")
	app:frames(20)
	expect(app:state("shell_route_path")).to_be("/")
	expect(app:state("chat.composer.text")).to_contain("$k-init")
end)

test("Built-in skills in composer completion localize cleanly in English and Simplified Chinese while preserving custom overrides", function()
	local app = open()
	app:scroll("#settings", 500)
	app:frames(10)
	app:click("#orchestration-skill-use-k-init")
	app:frames(20)
	app:fill("role:textbox", "$")
	app:frames(25)
	local cur = app:state("screens/chat/invocations.luau::chat_invocations") :: any
	local sample = {
		state = "ready",
		rows = {
			{ kind = "skill", name = "k-review", label = "K Review", detail = "Review a requested change — /tmp/kcode/builtin/skills/k-review/SKILL.md", link = "link1" },
			{ kind = "skill", name = "k-status", label = "K Status", detail = "Summarizes progress — C:\\Users\\me\\AppData\\Local\\KCode\\builtin\\skills\\k-status\\SKILL.md", link = "link2" },
			{ kind = "skill", name = "klang", label = "Klang", detail = "Write K programs — /tmp/kcode/builtin/skills/klang/SKILL.md", link = "link3" },
			{ kind = "skill", name = "k-task", label = "K Task", detail = "My custom project task skill — /repo/.codex/skills/k-task/SKILL.md", link = "link4" },
		},
	}
	local patched: { [string]: any } = {}
	local count = 0
	if type(cur) == "table" then
		for k in cur do
			patched[k] = sample
			count += 1
		end
	end
	expect(count > 0).to_be(true)
	app:set_state("screens/chat/invocations.luau::chat_invocations", patched)
	app:frames(20)
	expect(app:has('~"Evidence review"')).to_be(true)
	expect(app:has('~"Tactical sitrep"')).to_be(true)
	expect(app:has('~"K language"')).to_be(true)
	expect(app:has('~"My custom project task skill"')).to_be(true)

	-- Switch locale to Simplified Chinese while the composer completion list is live.
	app:set_state("settings_language", "zh-Hans")
	app:frames(25)
	expect(app:has('~"证据审查验收"')).to_be(true)
	expect(app:has('~"战局态势简报"')).to_be(true)
	expect(app:has('~"K 语言开发"')).to_be(true)
	expect(app:has('~"My custom project task skill"')).to_be(true)
	app:set_state("settings_language", "en")
end)
