-- Pure data model and fallback resolver for the Kburn-derived military command workflow.
-- Kept host-free so Settings UI, runtime dispatch, and Luau unit tests share one source of truth.

local M = {}

export type RoleId = "O" | "B" | "R" | "I" | "M" | "S" | "D"
export type WritePolicy = "orchestrate_only" | "code_ok" | "glue_ok" | "docs_ok" | "docs_only"
export type ResolutionStatus = "custom" | "fallback" | "auto" | "loading" | "unavailable"
export type FallbackReason = "harness_unavailable" | "model_missing"

export type RoleSpec = {
	id: RoleId,
	tier: number,
	avatar: string,
	write_policy: WritePolicy,
	depends_on: { RoleId },
	escalates_to: RoleId?,
	preferred_harnesses: { string },
}

export type NodeOverride = {
	harness: string?,
	model: string?,
}

export type Bindings = { [string]: NodeOverride }

export type ResolvedNode = {
	role_id: RoleId,
	status: ResolutionStatus,
	fallback_reason: FallbackReason?,
	harness_id: string?,
	harness_label: string?,
	mark: string?,
	icon: string?,
	model_value: string?,
	model_label: string?,
	model_auto: boolean,
	configured_harness: string?,
	configured_model: string?,
}

export type Summary = {
	total: number,
	ready: number,
	custom: number,
	auto: number,
	fallback: number,
	unavailable: number,
	loading: number,
}

export type SkillPhase = "setup" | "execute" | "review"

export type BuiltinSkillSpec = {
	name: string,
	phase: SkillPhase,
	roles: { RoleId },
}

M.AUTO = "auto"

M.SKILL_PHASES = { "setup", "execute", "review" } :: { SkillPhase }

M.SKILLS = {
	{ name = "k-init", phase = "setup", roles = { "O" } },
	{ name = "k-goal", phase = "setup", roles = { "O", "D" } },
	{ name = "k-plan", phase = "setup", roles = { "O" } },
	{ name = "k-task", phase = "setup", roles = { "O", "D" } },
	{ name = "k-go", phase = "execute", roles = { "B", "R" } },
	{ name = "k-loop", phase = "execute", roles = { "O", "B", "R" } },
	{ name = "k-yolo", phase = "execute", roles = { "O", "B", "R" } },
	{ name = "k-status", phase = "review", roles = { "O", "S" } },
	{ name = "k-progress", phase = "review", roles = { "S" } },
	{ name = "k-review", phase = "review", roles = { "M", "S" } },
	{ name = "k-wiki", phase = "review", roles = { "D" } },
	{ name = "k-clean", phase = "review", roles = { "M", "D" } },
} :: { BuiltinSkillSpec }

function M.skills_in_phase(phase: SkillPhase): { BuiltinSkillSpec }
	local out: { BuiltinSkillSpec } = {}
	for _, skill in M.SKILLS do
		if skill.phase == phase then
			table.insert(out, skill)
		end
	end
	return out
end

M.ROLES = {
	{
		id = "O",
		tier = 1,
		avatar = "assets/orchestration/role-o.png",
		write_policy = "orchestrate_only",
		depends_on = {},
		escalates_to = nil,
		preferred_harnesses = { "claude-code", "codex", "gemini", "cursor" },
	},
	{
		id = "B",
		tier = 2,
		avatar = "assets/orchestration/role-b.png",
		write_policy = "code_ok",
		depends_on = { "O" },
		escalates_to = "I",
		preferred_harnesses = { "codex", "claude-code", "cursor", "gemini" },
	},
	{
		id = "R",
		tier = 2,
		avatar = "assets/orchestration/role-r.png",
		write_policy = "code_ok",
		depends_on = { "O" },
		escalates_to = "I",
		preferred_harnesses = { "gemini", "antigravity", "codex", "claude-code" },
	},
	{
		id = "M",
		tier = 3,
		avatar = "assets/orchestration/role-m.png",
		write_policy = "glue_ok",
		depends_on = { "B", "R" },
		escalates_to = nil,
		preferred_harnesses = { "cursor", "codex", "claude-code", "gemini" },
	},
	{
		id = "S",
		tier = 3,
		avatar = "assets/orchestration/role-s.png",
		write_policy = "docs_ok",
		depends_on = { "B", "R" },
		escalates_to = nil,
		preferred_harnesses = { "kimi", "opencode", "claude-code", "codex" },
	},
	{
		id = "I",
		tier = 4,
		avatar = "assets/orchestration/role-i.png",
		write_policy = "code_ok",
		depends_on = { "B", "R" },
		escalates_to = nil,
		preferred_harnesses = { "claude-code", "codex", "devin", "copilot" },
	},
	{
		id = "D",
		tier = 4,
		avatar = "assets/orchestration/role-d.png",
		write_policy = "docs_only",
		depends_on = { "O", "M", "S" },
		escalates_to = nil,
		preferred_harnesses = { "qwen", "pi", "claude-code", "codex" },
	},
} :: { RoleSpec }

local BY_ID: { [string]: RoleSpec } = {}
for _, role in M.ROLES do
	BY_ID[role.id] = role
end

function M.by_id(id: string): RoleSpec?
	return BY_ID[id]
end

local function has_id(list: { RoleId }, target: RoleId): boolean
	for _, item in list do
		if item == target then
			return true
		end
	end
	return false
end

function M.is_connected(a: RoleId, b: RoleId): boolean
	if a == b then
		return false
	end
	local ra = BY_ID[a]
	local rb = BY_ID[b]
	if not ra or not rb then
		return false
	end
	return has_id(ra.depends_on, b)
		or has_id(rb.depends_on, a)
		or ra.escalates_to == b
		or rb.escalates_to == a
end

function M.downstream_of(id: RoleId): { RoleId }
	local out: { RoleId } = {}
	for _, role in M.ROLES do
		if has_id(role.depends_on, id) then
			table.insert(out, role.id)
		end
	end
	return out
end

function M.default_model_for(models: { any }, harness_id: string?): any
	local first = nil
	for _, m in models do
		if harness_id == nil or m.harness == harness_id then
			if m.default then
				return m
			end
			first = first or m
		end
	end
	return first
end

local function non_empty(s: any): string?
	if type(s) == "string" and s ~= "" then
		return s
	end
	return nil
end

local function readiness_map(agents_now: any?): { [string]: number }
	-- 2 = installed, enabled, signed-in/has accounts; 1 = neutral/unknown; 0 = disabled or uninstalled.
	local ranks: { [string]: number } = {}
	if type(agents_now) ~= "table" or type(agents_now.list) ~= "table" then
		return ranks
	end
	for _, a in agents_now.list do
		if type(a) == "table" and type(a.id) == "string" then
			if a.installed == false or a.enabled == false then
				ranks[a.id] = 0
			else
				local accounts = if type(a.accounts) == "table" then #a.accounts else 0
				local signed_in = accounts > 0 or a.login == "signed_in" or a.login == "ready"
				ranks[a.id] = if signed_in then 2 else 1
			end
		end
	end
	return ranks
end

local function index_catalog(catalog: any?): ({ any }, { [string]: any }, { [string]: { any } })
	local usable: { any } = {}
	local by_harness: { [string]: any } = {}
	local models_by: { [string]: { any } } = {}
	if type(catalog) ~= "table" then
		return usable, by_harness, models_by
	end
	local raw_models = if type(catalog.models) == "table" then catalog.models else {}
	for _, m in raw_models do
		if type(m) == "table" and type(m.harness) == "string" and m.harness ~= "" then
			local list = models_by[m.harness]
			if not list then
				list = {}
				models_by[m.harness] = list
			end
			table.insert(list, m)
		end
	end
	local raw_harnesses = if type(catalog.harnesses) == "table" then catalog.harnesses else {}
	for _, h in raw_harnesses do
		if type(h) == "table" and type(h.id) == "string" and h.id ~= "" then
			local list = models_by[h.id]
			if list and #list > 0 then
				table.insert(usable, h)
				by_harness[h.id] = h
			end
		end
	end
	return usable, by_harness, models_by
end

function M.usable_harnesses(catalog: any?): { any }
	local usable = index_catalog(catalog)
	return usable
end

function M.models_for_harness(catalog: any?, harness_id: string?): { any }
	local _, _, models_by = index_catalog(catalog)
	if harness_id and harness_id ~= "" then
		return models_by[harness_id] or {}
	end
	if type(catalog) ~= "table" or type(catalog.models) ~= "table" then
		return {}
	end
	return catalog.models
end

local function find_model(models: { any }, harness_id: string, wanted: string): any
	local prefixed = `{harness_id}/{wanted}`
	for _, m in models do
		if m.value == wanted or m.value == prefixed then
			return m
		end
		local _, tail = string.match(m.value or "", "^([^/]+)/(.+)$")
		if tail and tail == wanted then
			return m
		end
	end
	return nil
end

local function pick_auto_harness(role: RoleSpec, usable: { any }, by_harness: { [string]: any }, ranks: { [string]: number }): any
	-- 1. Role-preferred harness that is explicitly signed-in / ready.
	for _, pref_id in role.preferred_harnesses do
		local h = by_harness[pref_id]
		if h and (ranks[pref_id] or 1) == 2 then
			return h
		end
	end
	-- 2. Any signed-in / ready harness in catalog order.
	for _, h in usable do
		if (ranks[h.id] or 1) == 2 then
			return h
		end
	end
	-- 3. Role-preferred usable harness that is not disabled/uninstalled.
	for _, pref_id in role.preferred_harnesses do
		local h = by_harness[pref_id]
		if h and (ranks[pref_id] or 1) >= 1 then
			return h
		end
	end
	-- 4. Any usable harness that is not disabled/uninstalled.
	for _, h in usable do
		if (ranks[h.id] or 1) >= 1 then
			return h
		end
	end
	-- 5. Ultimate fallback: first harness with models in catalog.
	return usable[1]
end

local function make_resolved(
	role_id: RoleId,
	status: ResolutionStatus,
	harness: any?,
	model: any?,
	model_auto: boolean,
	configured_harness: string?,
	configured_model: string?,
	fallback_reason: FallbackReason?
): ResolvedNode
	return {
		role_id = role_id,
		status = status,
		fallback_reason = fallback_reason,
		harness_id = if harness then harness.id else nil,
		harness_label = if harness then (harness.label or harness.id) else nil,
		mark = if harness then harness.mark else nil,
		icon = if harness then harness.icon else nil,
		model_value = if model then model.value else nil,
		model_label = if model then (model.label or model.value) else nil,
		model_auto = model_auto,
		configured_harness = configured_harness,
		configured_model = configured_model,
	}
end

function M.resolve_node(role_id: RoleId, bindings: Bindings?, catalog: any?, agents_now: any?): ResolvedNode
	local role = BY_ID[role_id]
	local raw_override = if type(bindings) == "table" then bindings[role_id] else nil
	local cfg_harness = if type(raw_override) == "table" then non_empty(raw_override.harness) else nil
	local cfg_model = if type(raw_override) == "table" then non_empty(raw_override.model) else nil

	local usable, by_harness, models_by = index_catalog(catalog)
	local state = if type(catalog) == "table" then catalog.state else nil

	if #usable == 0 then
		local status: ResolutionStatus = if state == "ready" then "unavailable" else "loading"
		return make_resolved(role_id, status, nil, nil, cfg_model == nil, cfg_harness, cfg_model, nil)
	end

	local ranks = readiness_map(agents_now)

	if cfg_harness then
		local chosen_h = by_harness[cfg_harness]
		if chosen_h then
			local h_models = models_by[chosen_h.id] or {}
			if cfg_model then
				local chosen_m = find_model(h_models, chosen_h.id, cfg_model)
				if chosen_m then
					return make_resolved(role_id, "custom", chosen_h, chosen_m, false, cfg_harness, cfg_model, nil)
				end
				local def_m = M.default_model_for(h_models, chosen_h.id)
				return make_resolved(role_id, "fallback", chosen_h, def_m, true, cfg_harness, cfg_model, "model_missing")
			end
			local def_m = M.default_model_for(h_models, chosen_h.id)
			return make_resolved(role_id, "custom", chosen_h, def_m, true, cfg_harness, nil, nil)
		end
		-- Configured harness is not available right now: fall back to a working harness.
		local auto_h = pick_auto_harness(role or M.ROLES[1], usable, by_harness, ranks)
		local auto_m = M.default_model_for(models_by[auto_h.id] or {}, auto_h.id)
		return make_resolved(role_id, "fallback", auto_h, auto_m, true, cfg_harness, cfg_model, "harness_unavailable")
	end

	local auto_h = pick_auto_harness(role or M.ROLES[1], usable, by_harness, ranks)
	local auto_m = M.default_model_for(models_by[auto_h.id] or {}, auto_h.id)
	return make_resolved(role_id, "auto", auto_h, auto_m, true, nil, nil, nil)
end

function M.resolve_all(bindings: Bindings?, catalog: any?, agents_now: any?): { [RoleId]: ResolvedNode }
	local out: { [RoleId]: ResolvedNode } = {}
	for _, role in M.ROLES do
		out[role.id] = M.resolve_node(role.id, bindings, catalog, agents_now)
	end
	return out
end

function M.summary(resolved: { [RoleId]: ResolvedNode }): Summary
	local s: Summary = {
		total = #M.ROLES,
		ready = 0,
		custom = 0,
		auto = 0,
		fallback = 0,
		unavailable = 0,
		loading = 0,
	}
	for _, role in M.ROLES do
		local r = resolved[role.id]
		if r then
			if r.status == "custom" then
				s.custom += 1
				s.ready += 1
			elseif r.status == "auto" then
				s.auto += 1
				s.ready += 1
			elseif r.status == "fallback" then
				s.fallback += 1
				s.ready += 1
			elseif r.status == "loading" then
				s.loading += 1
			else
				s.unavailable += 1
			end
		end
	end
	return s
end

local function clone_bindings(bindings: Bindings?): Bindings
	local next: Bindings = {}
	if type(bindings) == "table" then
		for k, v in bindings do
			if type(v) == "table" then
				next[k] = { harness = non_empty(v.harness), model = non_empty(v.model) }
			end
		end
	end
	return next
end

function M.has_override(bindings: Bindings?, role_id: RoleId): boolean
	if type(bindings) ~= "table" then
		return false
	end
	local entry = bindings[role_id]
	return type(entry) == "table" and (non_empty(entry.harness) ~= nil or non_empty(entry.model) ~= nil)
end

function M.count_overrides(bindings: Bindings?): number
	local n = 0
	for _, role in M.ROLES do
		if M.has_override(bindings, role.id) then
			n += 1
		end
	end
	return n
end

function M.set_harness(bindings: Bindings?, role_id: RoleId, harness_id: string?): Bindings
	local next = clone_bindings(bindings)
	if not harness_id or harness_id == "" or harness_id == M.AUTO then
		next[role_id] = nil
		return next
	end
	local prev = next[role_id]
	if prev and prev.harness == harness_id then
		return next
	end
	-- Changing harness resets stale model selection so the new harness uses its default model.
	next[role_id] = { harness = harness_id, model = nil }
	return next
end

function M.set_model(bindings: Bindings?, role_id: RoleId, model_value: string?, catalog: any?): Bindings
	local next = clone_bindings(bindings)
	local prev = next[role_id]
	if not model_value or model_value == "" or model_value == M.AUTO then
		if prev and non_empty(prev.harness) then
			next[role_id] = { harness = prev.harness, model = nil }
		else
			next[role_id] = nil
		end
		return next
	end
	-- Find owning harness from catalog so harness + model always stay paired.
	local owner: string? = if prev then non_empty(prev.harness) else nil
	if type(catalog) == "table" and type(catalog.models) == "table" then
		for _, m in catalog.models do
			if m.value == model_value and type(m.harness) == "string" and m.harness ~= "" then
				owner = m.harness
				break
			end
		end
	end
	if not owner then
		return next
	end
	next[role_id] = { harness = owner, model = model_value }
	return next
end

function M.reset_node(bindings: Bindings?, role_id: RoleId): Bindings
	local next = clone_bindings(bindings)
	next[role_id] = nil
	return next
end

function M.reset_all(): Bindings
	return {}
end

return M
