-- Settings → Orchestration: visual special-forces command workflow (Kburn 7-billet topology)
-- with 3D military avatars, animated flowing command connectors, per-node harness/model
-- overrides, and automatic fallback to a working available agent.

local ds = require("@ds")
local material = require("@ds/material")
local motion = require("@ds/motion")
local agents = require("@account/agents")
local sessions = require("@account/sessions")
local chat = require("@app/screens/chat/store")
local Invocations = require("@app/screens/chat/invocations")
local chat_shared = require("@app/screens/chat/shared")
local prefs = require("@app/screens/settings/prefs")
local search = require("@app/screens/settings/search")
local visits = require("@app/screens/settings/visits")
local route = require("@app/screens/shell/route")
local model = require("@app/screens/settings/orchestration_model")

local M = {}

M.ID = "orchestration"
M.TITLE = "Orchestration"

search.index(M.ID, ui.t("settings.orchestration.title"), ui.t("settings.orchestration.terms"), {
	{
		key = "workflow",
		title = ui.t("settings.orchestration.workflow.title"),
		terms = ui.t("settings.orchestration.workflow.terms"),
	},
	{
		key = "node_binding",
		title = ui.t("settings.orchestration.inspector.title"),
		terms = ui.t("settings.orchestration.inspector.terms"),
	},
	{
		key = "builtin_skills",
		title = ui.t("settings.orchestration.skills.title"),
		terms = ui.t("settings.orchestration.skills.terms"),
	},
})

local selected = ui.state("settings_orchestration_selected", "O" :: model.RoleId)

local POLICY_TONE: { [model.WritePolicy]: ds.Tone? } = {
	orchestrate_only = "accent",
	code_ok = "info",
	glue_ok = "warning",
	docs_ok = "neutral",
	docs_only = "neutral",
}

local function role_name_key(id: model.RoleId): string
	return `settings.orchestration.role.{id}.name`
end

local function role_duty_key(id: model.RoleId): string
	return `settings.orchestration.role.{id}.duty`
end

local function role_edge_key(id: model.RoleId): string
	return `settings.orchestration.role.{id}.edge`
end

local function policy_key(policy: model.WritePolicy): string
	return `settings.orchestration.policy.{policy}`
end

local function all_resolved(): { [model.RoleId]: model.ResolvedNode }
	return model.resolve_all(prefs.orchestration_bindings:get(), chat.catalog:get(), agents.now:get())
end

local function resolved_of(id: model.RoleId): model.ResolvedNode
	return model.resolve_node(id, prefs.orchestration_bindings:get(), chat.catalog:get(), agents.now:get())
end

local function format_binding(res: model.ResolvedNode): string
	if res.status == "loading" then
		return ui.t("common.loading"):get()
	end
	if res.status == "unavailable" or not res.harness_label then
		return ui.t("settings.orchestration.status.unavailable"):get()
	end
	if res.model_label and res.model_label ~= "" then
		return `{res.harness_label} · {res.model_label}`
	end
	return res.harness_label
end

local function status_badge(res_fn: () -> model.ResolvedNode): Node
	return ui.switch(function(): string
		return res_fn().status
	end, {
		custom = function(): Node
			return ds.Badge { ui.t("settings.orchestration.status.custom"), tone = "accent", look = "soft", size = "sm" }
		end,
		fallback = function(): Node
			return ds.Badge { ui.t("settings.orchestration.status.fallback"), tone = "warning", look = "soft", size = "sm" }
		end,
		auto = function(): Node
			return ds.Badge { ui.t("settings.orchestration.status.auto"), tone = "info", look = "soft", size = "sm" }
		end,
		loading = function(): Node
			return ds.Badge { ui.t("common.loading"), tone = "neutral", look = "soft", size = "sm" }
		end,
		unavailable = function(): Node
			return ds.Badge { ui.t("settings.orchestration.status.unavailable"), tone = "danger", look = "soft", size = "sm" }
		end,
	})
end

local function binding_mark(res_fn: () -> model.ResolvedNode): Node
	return ui.presence(function(): string
		local r = res_fn()
		return if r.harness_id then `{r.harness_id}|{r.mark or ""}|{r.icon or ""}` else `__empty:{r.status}`
	end, function(): Node
		local r = res_fn()
		if r.harness_id and r.harness_label then
			return ds.AgentMark {
				label = r.harness_label,
				seed = r.harness_id,
				mark = if r.icon then nil else r.mark,
				icon = r.icon,
				size = 14,
				bare = true,
			}
		end
		return ui.div {
			shrink = 0,
			color = "$text.tertiary",
			ds.Icon { name = "bot", size = 14 },
		}
	end)
end

local function role_avatar(role: model.RoleSpec, size: number, lit: (() -> boolean)?): Node
	return ui.div {
		w = size,
		h = size,
		shrink = 0,
		rounded = "$radius.lg",
		overflow = "hidden",
		border = 1,
		bg = "$surface.sunken",
		border_color = function(): string
			return if lit and lit() then "$kcode.tone.accent.edge" else "$border.subtle"
		end,
		aria_hidden = true,
		ui.image {
			src = role.avatar,
			w_full = true,
			h_full = true,
			fit = "cover",
			aria_hidden = true,
			fallback = ds.Avatar { seed = `kburn-role-{role.id}`, size = size },
		},
	}
end

local function vertical_flow_stem(height: number, active: () -> boolean, delay_ms: number, with_arrow: boolean): Node
	local reduced = motion.reduced_now()
	return ui.column {
		items = "center",
		gap = 0,
		aria_hidden = true,
		ui.div {
			w = 2,
			h = height,
			relative = true,
			overflow = "hidden",
			rounded = "$radius.full",
			bg = function(): string
				return if active() then "$kcode.tone.accent.edge" else "$border"
			end,
			if not reduced
				then ui.div {
					absolute = true,
					left = 0,
					top = 0,
					w = 2,
					h = 9,
					rounded = "$radius.full",
					bg = "$accent",
					opacity = function(): number
						return if active() then 1 else 0.72
					end,
					y = ui.loop {
						from = -9,
						to = height,
						duration = 1350,
						delay = delay_ms,
						yoyo = false,
						fps = 30,
					},
				}
				else nil,
		},
		if with_arrow
			then ui.div {
				mt = ui.raw(-2, "seats the chevron flush onto the vertical flow track"),
				color = function(): string
					return if active() then "$accent" else "$text.tertiary"
				end,
				opacity = if not reduced
					then ui.loop {
						from = 0.45,
						to = 1,
						duration = 1350,
						delay = delay_ms,
						yoyo = true,
						fps = 30,
					}
					else 0.85,
				ds.Icon { name = "arrow-down", size = 10 },
			}
			else nil,
	}
end

local function horizontal_flow_arm(reverse: boolean, active: () -> boolean, delay_ms: number): Node
	return ui.component(function(): Node
		local track = ui.ref()
		local sweep: any = nil
		ui.on_cleanup(function()
			if sweep then
				sweep:cancel()
				sweep = nil
			end
		end)
		return ui.div {
			grow = 1,
			basis = 0,
			h = 2,
			relative = true,
			overflow = "hidden",
			rounded = "$radius.full",
			ref = track,
			bg = function(): string
				return if active() then "$kcode.tone.accent.edge" else "$border"
			end,
			aria_hidden = true,
			ui.div {
				absolute = true,
				left = 0,
				top = 0,
				w = 26,
				h = 2,
				rounded = "$radius.full",
				bg = "$accent",
				opacity = function(): number
					if motion.reduced() then
						return 0
					end
					return if active() then 1 else 0.7
				end,
				on_resize = function(_size, el)
					local w = track.width or 0
					if sweep then
						sweep:cancel()
						sweep = nil
					end
					if motion.reduced_now() or w <= 0 then
						return
					end
					local from_x = if reverse then w else -26
					local to_x = if reverse then -26 else w
					sweep = anime.animate(el, {
						x = { from_x, to_x },
						duration = 1450,
						delay = delay_ms,
						ease = "inOutSine",
						loop = true,
					})
				end,
			},
		}
	end)()
end

local function flow_pill(label: Message, active: () -> boolean, delay_ms: number): Node
	local reduced = motion.reduced_now()
	return ui.row {
		shrink = 0,
		items = "center",
		gap = "$kcode.space.tight",
		px = "$space.2",
		py = "$kcode.space.hair",
		rounded = "$radius.full",
		bg = function(): string
			return if active() then "$kcode.tone.accent.wash" else "$surface.sunken"
		end,
		border = 1,
		border_color = function(): string
			return if active() then "$kcode.tone.accent.edge" else "$border.subtle"
		end,
		ui.div {
			w = 6,
			h = 6,
			shrink = 0,
			rounded = "$radius.full",
			bg = "$accent",
			opacity = if not reduced
				then ui.loop { from = 0.35, to = 1, duration = 1200, delay = delay_ms, yoyo = true, fps = 30 }
				else 0.85,
		},
		ui.text {
			label,
			literal = true,
			text_size = "$font.size.xs",
			weight = "$font.weight.medium",
			color = function(): string
				return if active() then "$kcode.tone.accent.ink" else "$text.secondary"
			end,
		},
		ui.div {
			color = function(): string
				return if active() then "$accent" else "$text.tertiary"
			end,
			ds.Icon { name = "arrow-down", size = 10 },
		},
	}
end

local function dispatch_connector(active: () -> boolean): Node
	return ui.column {
		w_full = true,
		items = "center",
		gap = 0,
		aria_hidden = true,
		vertical_flow_stem(14, active, 0, false),
		ui.row {
			w_full = true,
			items = "center",
			ui.div { grow = 1, basis = 0 },
			horizontal_flow_arm(true, active, 220),
			flow_pill(ui.t("settings.orchestration.flow.dispatch"), active, 120),
			horizontal_flow_arm(false, active, 220),
			ui.div { grow = 1, basis = 0 },
		},
		ui.row {
			w_full = true,
			gap = "$space.2",
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(14, active, 460, true) },
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(14, active, 560, true) },
		},
	}
end

local function converge_connector(active: () -> boolean): Node
	return ui.column {
		w_full = true,
		items = "center",
		gap = 0,
		aria_hidden = true,
		ui.row {
			w_full = true,
			gap = "$space.2",
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(12, active, 120, false) },
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(12, active, 220, false) },
		},
		ui.row {
			w_full = true,
			items = "center",
			ui.div { grow = 1, basis = 0 },
			horizontal_flow_arm(false, active, 320),
			flow_pill(ui.t("settings.orchestration.flow.converge"), active, 240),
			horizontal_flow_arm(true, active, 320),
			ui.div { grow = 1, basis = 0 },
		},
		ui.row {
			w_full = true,
			gap = "$space.2",
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(14, active, 520, true) },
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(14, active, 620, true) },
		},
	}
end

local function support_connector(active_left: () -> boolean, active_right: () -> boolean): Node
	local function any_active(): boolean
		return active_left() or active_right()
	end
	return ui.column {
		w_full = true,
		items = "center",
		gap = 0,
		aria_hidden = true,
		ui.row {
			w_full = true,
			items = "center",
			gap = "$space.2",
			pt = "$space.1",
			horizontal_flow_arm(false, active_left, 180),
			flow_pill(ui.t("settings.orchestration.flow.support"), any_active, 320),
			horizontal_flow_arm(true, active_right, 180),
		},
		ui.row {
			w_full = true,
			gap = "$space.2",
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(12, active_left, 420, true) },
			ui.row { grow = 1, basis = 0, justify = "center", vertical_flow_stem(12, active_right, 520, true) },
		},
	}
end

local function workflow_node(role: model.RoleSpec): Node
	return ui.component(function(): Node
		local hovered = ui.use_state(false)
		local function res(): model.ResolvedNode
			return resolved_of(role.id)
		end
		local function is_selected(): boolean
			return selected:get() == role.id
		end
		local function is_related(): boolean
			return model.is_connected(selected:get(), role.id)
		end
		return ui.button {
			id = `orchestration-node-{role.id}`,
			w_full = true,
			direction = "column",
			items = "stretch",
			px = "$space.3",
			py = "$space.2",
			gap = "$kcode.space.tight",
			rounded = "$radius.lg",
			border = 1,
			cursor = "pointer",
			label = function(): string
				return `{role.id} · {ui.t(role_name_key(role.id)):get()}`
			end,
			bg = function(): string
				if is_selected() then
					return "$kcode.tone.accent.wash"
				elseif hovered:get() then
					return "$hover"
				elseif is_related() then
					return "$surface.raised"
				end
				return "$surface.base"
			end,
			border_color = function(): string
				if is_selected() then
					return "$kcode.tone.accent.edge"
				elseif is_related() then
					return "$border.strong"
				elseif hovered:get() then
					return "$border"
				end
				return "$border.subtle"
			end,
			hover = {},
			active = {},
			focus = {
				outline = "$kcode.focus.width",
				outline_offset = "$kcode.focus.offset",
				outline_color = "$kcode.focus.ring",
			},
			on_hover = function(inside: boolean)
				hovered:set(inside)
			end,
			on_click = function()
				selected:set(role.id)
			end,
			ui.row {
				w_full = true,
				items = "center",
				gap = "$space.2",
				role_avatar(role, 36, is_selected),
				ui.column {
					grow = 1,
					min_w = 0,
					gap = "$kcode.space.hair",
					ui.row {
						w_full = true,
						items = "center",
						gap = "$kcode.space.tight",
						ds.Badge {
							role.id,
							mono = true,
							size = "sm",
							tone = if role.tier == 1 then "accent" else "neutral",
							look = if role.tier == 1 then "solid" else "soft",
						},
						ds.FadeText {
							ui.t(role_name_key(role.id)),
							grow = 1,
							min_w = 0,
							text_size = "$font.size.md",
							weight = "$font.weight.semibold",
							color = "$text.primary",
						},
						status_badge(res),
					},
					ui.row {
						w_full = true,
						items = "center",
						gap = "$space.2",
						ds.Badge {
							ui.t(policy_key(role.write_policy)),
							tone = (POLICY_TONE[role.write_policy] or "neutral") :: any,
							look = "soft",
							size = "sm",
						},
						ui.div { grow = 1 },
						ui.text {
							ui.t(role_edge_key(role.id)),
							literal = true,
							text_size = "$font.size.xs",
							color = "$text.tertiary",
						},
					},
				},
			},
			ui.row {
				w_full = true,
				items = "center",
				gap = "$space.2",
				px = "$space.2",
				py = "$space.1",
				rounded = "$radius.md",
				bg = "$surface.sunken",
				binding_mark(res),
				ds.FadeText {
					function(): string
						return format_binding(res())
					end,
					grow = 1,
					min_w = 0,
					text_size = "$font.size.sm",
					color = function(): string
						local s = res().status
						if s == "unavailable" then
							return "$kcode.tone.danger.ink"
						elseif s == "loading" then
							return "$text.tertiary"
						end
						return "$text.primary"
					end,
				},
			},
		}
	end)()
end

local function workflow_canvas(): Node
	local O = model.by_id("O") :: model.RoleSpec
	local B = model.by_id("B") :: model.RoleSpec
	local R = model.by_id("R") :: model.RoleSpec
	local M_role = model.by_id("M") :: model.RoleSpec
	local S = model.by_id("S") :: model.RoleSpec
	local I = model.by_id("I") :: model.RoleSpec
	local D = model.by_id("D") :: model.RoleSpec

	local function summary(): model.Summary
		return model.summary(all_resolved())
	end

	local function dispatch_active(): boolean
		local s = selected:get()
		return s == "O" or s == "B" or s == "R"
	end

	local function converge_active(): boolean
		local s = selected:get()
		return s == "B" or s == "R" or s == "M" or s == "S"
	end

	local function intel_active(): boolean
		local s = selected:get()
		return s == "I" or s == "B" or s == "R"
	end

	local function docs_active(): boolean
		local s = selected:get()
		return s == "D" or s == "O" or s == "M" or s == "S"
	end

	return search.anchor(
		"workflow",
		ui.column {
			id = "orchestration-workflow",
			w_full = true,
			p = "$space.3",
			gap = "$space.2",
			rounded = "$radius.xl",
			bg = material.pick("$kcode.settings.tint", "$kcode.settings.card"),
			border = 1,
			border_color = "$kcode.settings.edge",
			ui.row {
				w_full = true,
				items = "center",
				gap = "$space.2",
				flex_wrap = true,
				ui.switch(function(): string
					local s = summary()
					if s.loading > 0 then
						return "loading"
					elseif s.unavailable > 0 then
						return "unavailable"
					elseif s.fallback > 0 then
						return "fallback"
					end
					return "ready"
				end, {
					ready = function(): Node
						return ds.Badge {
							function(): string
								local s = summary()
								return ui.t("settings.orchestration.summary.ready", { ready = s.ready, total = s.total }):get()
							end,
							tone = "success",
							look = "soft",
							size = "md",
							dot = true,
						}
					end,
					fallback = function(): Node
						return ds.Badge {
							function(): string
								local s = summary()
								return ui.t("settings.orchestration.summary.fallback", { count = s.fallback }):get()
							end,
							tone = "warning",
							look = "soft",
							size = "md",
							dot = true,
						}
					end,
					loading = function(): Node
						return ds.Badge { ui.t("common.loading"), tone = "neutral", look = "soft", size = "md", dot = true }
					end,
					unavailable = function(): Node
						return ds.Badge {
							ui.t("settings.orchestration.summary.unavailable"),
							tone = "danger",
							look = "soft",
							size = "md",
							dot = true,
						}
					end,
				}),
				ui.text {
					function(): string
						local s = summary()
						return ui.t("settings.orchestration.summary.counts", { custom = s.custom, auto = s.auto }):get()
					end,
					literal = true,
					text_size = "$font.size.sm",
					color = "$text.secondary",
				},
				ui.div { grow = 1 },
				ui.text {
					ui.t("settings.orchestration.workflow.hint"),
					literal = true,
					text_size = "$font.size.xs",
					color = "$text.tertiary",
				},
			},
			ds.Settings.Rule(),
			ui.column {
				w_full = true,
				gap = 0,
				ui.row {
					w_full = true,
					justify = "center",
					ui.div { w_full = true, max_w = 372, workflow_node(O) },
				},
				dispatch_connector(dispatch_active),
				ui.row {
					w_full = true,
					gap = "$space.2",
					items = "stretch",
					ui.div { grow = 1, basis = 0, min_w = 0, workflow_node(B) },
					ui.div { grow = 1, basis = 0, min_w = 0, workflow_node(R) },
				},
				converge_connector(converge_active),
				ui.row {
					w_full = true,
					gap = "$space.2",
					items = "stretch",
					ui.div { grow = 1, basis = 0, min_w = 0, workflow_node(M_role) },
					ui.div { grow = 1, basis = 0, min_w = 0, workflow_node(S) },
				},
				support_connector(intel_active, docs_active),
				ui.row {
					w_full = true,
					gap = "$space.2",
					items = "stretch",
					ui.div { grow = 1, basis = 0, min_w = 0, workflow_node(I) },
					ui.div { grow = 1, basis = 0, min_w = 0, workflow_node(D) },
				},
			},
		}
	)
end

local function harness_selector(): Node
	local function current_value(): string
		local role_id = selected:get()
		local bindings = prefs.orchestration_bindings:get()
		local entry = if type(bindings) == "table" then bindings[role_id] else nil
		if type(entry) == "table" and type(entry.harness) == "string" and entry.harness ~= "" then
			return entry.harness
		end
		return model.AUTO
	end

	local function options(): { any }
		local role_id = selected:get()
		local cat = chat.catalog:get()
		local ag = agents.now:get()
		local auto_res = model.resolve_node(role_id, nil, cat, ag)
		local auto_desc = if auto_res.harness_label
			then ui.t("settings.orchestration.inspector.auto_harness_desc", { harness = auto_res.harness_label }):get()
			else ui.t("settings.orchestration.status.unavailable"):get()
		local out: { any } = {
			{
				value = model.AUTO,
				label = ui.t("settings.orchestration.inspector.auto_harness"):get(),
				icon = "magic-stick",
				description = auto_desc,
			},
		}
		local usable = model.usable_harnesses(cat)
		local seen: { [string]: boolean } = {}
		for _, h in usable do
			seen[h.id] = true
			local h_models = model.models_for_harness(cat, h.id)
			table.insert(out, {
				value = h.id,
				label = h.label or h.id,
				mark = if h.icon then nil else h.mark,
				description = ui.t("settings.orchestration.inspector.model_count", { count = #h_models }):get(),
			})
		end
		local saved = current_value()
		if saved ~= model.AUTO and not seen[saved] then
			table.insert(out, {
				value = saved,
				label = saved,
				description = ui.t("settings.orchestration.status.unavailable"):get(),
				disabled = true,
			})
		end
		return out
	end

	return ui.component(function(): Node
		local chosen = ui.use_state(current_value())
		ui.effect(function()
			local v = current_value()
			if v ~= chosen:peek() then
				chosen:set(v)
			end
		end)
		return ui.div {
			id = "orchestration-harness-select",
			ds.Select {
				value = chosen,
				name = ui.t("settings.orchestration.inspector.harness_label"),
				w = 220,
				options = options,
				on_change = function(v: string)
					local role_id = selected:peek()
					prefs.orchestration_bindings:set(model.set_harness(prefs.orchestration_bindings:peek(), role_id, v))
				end,
			},
		}
	end)()
end

local function model_selector(): Node
	local function current_value(): string
		local role_id = selected:get()
		local bindings = prefs.orchestration_bindings:get()
		local entry = if type(bindings) == "table" then bindings[role_id] else nil
		if type(entry) == "table" and type(entry.model) == "string" and entry.model ~= "" then
			return entry.model
		end
		return model.AUTO
	end

	local function options(): { any }
		local role_id = selected:get()
		local cat = chat.catalog:get()
		local ag = agents.now:get()
		local bindings = prefs.orchestration_bindings:get()
		local entry = if type(bindings) == "table" then bindings[role_id] else nil
		local pinned_harness = if type(entry) == "table" and type(entry.harness) == "string" and entry.harness ~= ""
			then entry.harness
			else nil

		local default_res = model.resolve_node(role_id, if pinned_harness then { [role_id] = { harness = pinned_harness } } else nil, cat, ag)
		local auto_desc = if default_res.model_label
			then ui.t("settings.orchestration.inspector.auto_model_desc", { model = default_res.model_label }):get()
			else ui.t("settings.orchestration.status.unavailable"):get()

		local out: { any } = {
			{
				value = model.AUTO,
				label = ui.t("settings.orchestration.inspector.auto_model"):get(),
				icon = "magic-stick",
				description = auto_desc,
			},
		}

		local harness_labels: { [string]: string } = {}
		for _, h in model.usable_harnesses(cat) do
			harness_labels[h.id] = h.label or h.id
		end

		local scoped = if pinned_harness and harness_labels[pinned_harness]
			then model.models_for_harness(cat, pinned_harness)
			else model.models_for_harness(cat, nil)
		local seen: { [string]: boolean } = {}
		for _, m in scoped do
			if type(m.value) == "string" and m.value ~= "" then
				seen[m.value] = true
				table.insert(out, {
					value = m.value,
					label = m.label or m.value,
					description = if pinned_harness then nil else harness_labels[m.harness],
				})
			end
		end

		local saved = current_value()
		if saved ~= model.AUTO and not seen[saved] then
			table.insert(out, {
				value = saved,
				label = saved,
				description = ui.t("settings.orchestration.status.unavailable"):get(),
				disabled = true,
			})
		end
		return out
	end

	return ui.component(function(): Node
		local chosen = ui.use_state(current_value())
		ui.effect(function()
			local v = current_value()
			if v ~= chosen:peek() then
				chosen:set(v)
			end
		end)
		return ui.div {
			id = "orchestration-model-select",
			ds.Select {
				value = chosen,
				name = ui.t("settings.orchestration.inspector.model_label"),
				w = 220,
				options = options,
				on_change = function(v: string)
					local role_id = selected:peek()
					prefs.orchestration_bindings:set(model.set_model(prefs.orchestration_bindings:peek(), role_id, v, chat.catalog:peek()))
				end,
			},
		}
	end)()
end

local function node_inspector(): Node
	local function current_role(): model.RoleSpec
		return (model.by_id(selected:get()) or model.ROLES[1]) :: model.RoleSpec
	end
	local function current_res(): model.ResolvedNode
		return resolved_of(selected:get())
	end
	local function has_custom(): boolean
		return model.has_override(prefs.orchestration_bindings:get(), selected:get())
	end

	return search.anchor(
		"node_binding",
		ds.Settings.Group {
			ui.row {
				id = "orchestration-inspector-header",
				w_full = true,
				px = "$space.4",
				py = "$space.3",
				gap = "$space.3",
				items = "center",
				ui.presence(function(): string
					return current_role().id
				end, function(): Node
					return role_avatar(current_role(), 48, function(): boolean
						return true
					end)
				end),
				ui.column {
					grow = 1,
					min_w = 0,
					gap = "$space.1",
					ui.row {
						items = "center",
						gap = "$space.2",
						flex_wrap = true,
						ds.Badge {
							function(): string
								return current_role().id
							end,
							mono = true,
							size = "sm",
							tone = "accent",
							look = "solid",
						},
						ui.text {
							function(): string
								return ui.t(role_name_key(current_role().id)):get()
							end,
							literal = true,
							text_size = "$font.size.md",
							weight = "$font.weight.semibold",
							color = "$text.primary",
						},
						ds.Badge {
							function(): string
								return ui.t(policy_key(current_role().write_policy)):get()
							end,
							tone = "neutral",
							look = "soft",
							size = "sm",
						},
						status_badge(current_res),
					},
					ui.text {
						function(): string
							return ui.t(role_duty_key(current_role().id)):get()
						end,
						literal = true,
						text_size = "$font.size.sm",
						color = "$text.secondary",
						wrap = true,
					},
				},
				ds.Button {
					ui.t("settings.orchestration.inspector.reset_node"),
					id = "orchestration-reset-node",
					size = "sm",
					tone = "secondary",
					disabled = function(): boolean
						return not has_custom()
					end,
					on_click = function()
						prefs.orchestration_bindings:set(model.reset_node(prefs.orchestration_bindings:peek(), selected:peek()))
					end,
				},
			},
			ds.Settings.Row {
				label = ui.t("settings.orchestration.inspector.harness_label"),
				description = function(): string
					local res = current_res()
					if res.fallback_reason == "harness_unavailable" then
						return ui.t("settings.orchestration.inspector.harness_fallback", {
							configured = res.configured_harness or "",
							active = res.harness_label or "",
						}):get()
					end
					if res.status == "unavailable" then
						return ui.t("settings.orchestration.inspector.no_harness"):get()
					end
					if res.status == "loading" then
						return ui.t("common.loading"):get()
					end
					if res.configured_harness then
						return ui.t("settings.orchestration.inspector.harness_custom", { harness = res.harness_label or res.configured_harness }):get()
					end
					return ui.t("settings.orchestration.inspector.harness_auto", { harness = res.harness_label or "" }):get()
				end,
				control = harness_selector(),
			},
			ds.Settings.Row {
				label = ui.t("settings.orchestration.inspector.model_label"),
				description = function(): string
					local res = current_res()
					if res.fallback_reason == "model_missing" then
						return ui.t("settings.orchestration.inspector.model_fallback", {
							configured = res.configured_model or "",
							active = res.model_label or "",
						}):get()
					end
					if res.status == "unavailable" then
						return ui.t("settings.orchestration.inspector.no_model"):get()
					end
					if res.status == "loading" then
						return ui.t("common.loading"):get()
					end
					if not res.model_auto and res.model_label then
						return ui.t("settings.orchestration.inspector.model_custom", { model = res.model_label }):get()
					end
					return ui.t("settings.orchestration.inspector.model_auto", {
						harness = res.harness_label or "",
						model = res.model_label or "",
					}):get()
				end,
				control = model_selector(),
			},
		}
	)
end

local function launch_builtin_skill(skill_name: string)
	local row = Invocations.builtin(skill_name)
	local link = if row then row.link else nil
	local target_chat = route.chat:peek()
	if target_chat.name ~= "session" and #sessions.projects:peek() == 0 then
		local first = (sessions.now:peek().chats or {})[1]
		if first and first.id then
			route.open_session(first.id)
		else
			route.leave_settings()
		end
	else
		route.leave_settings()
	end
	ui.after(0, function()
		chat_shared.insert_skill(skill_name, link)
	end)
end

local function skill_card(skill: model.BuiltinSkillSpec): Node
	local role_badges: { Node } = {}
	for _, role_id in skill.roles do
		table.insert(
			role_badges,
			ui.div {
				px = ui.raw(5, "compact billet tag inset"),
				py = ui.raw(1, "compact billet tag vertical inset"),
				rounded = "$radius.sm",
				bg = "$surface.sunken",
				border = 1,
				border_color = "$border.subtle",
				ui.text {
					role_id,
					literal = true,
					text_size = "$font.size.xs",
					weight = "$font.weight.semibold",
					color = "$text.secondary",
				},
			}
		)
	end

	return ui.column {
		id = `orchestration-skill-{skill.name}`,
		grow = 1,
		basis = 0,
		min_w = 0,
		p = "$space.3",
		gap = "$space.2",
		rounded = "$radius.lg",
		bg = "$surface.raised",
		border = 1,
		border_color = "$border.subtle",
		ui.row {
			w_full = true,
			items = "center",
			gap = "$space.2",
			ui.row {
				grow = 1,
				basis = 0,
				min_w = 0,
				items = "center",
				gap = "$kcode.space.tight",
				ui.div {
					shrink = 0,
					px = "$kcode.space.tight",
					py = "$kcode.space.hair",
					rounded = "$radius.sm",
					bg = "$kcode.tone.accent.wash",
					border = 1,
					border_color = "$kcode.tone.accent.edge",
					ui.text {
						`${skill.name}`,
						literal = true,
						font = "$font.mono",
						text_size = "$font.size.xs",
						weight = "$font.weight.semibold",
						color = "$accent",
					},
				},
				ui.text {
					ui.t(`settings.orchestration.skills.items.{skill.name}.title`),
					text_size = "$font.size.sm",
					weight = "$font.weight.semibold",
					color = "$text.primary",
					truncate = true,
					grow = 1,
					min_w = 0,
				},
			},
			ds.Button {
				ui.t("settings.orchestration.skills.use"),
				id = `orchestration-skill-use-{skill.name}`,
				size = "sm",
				tone = "secondary",
				on_click = function()
					launch_builtin_skill(skill.name)
				end,
			},
		},
		ui.text {
			ui.t(`settings.orchestration.skills.items.{skill.name}.summary`),
			text_size = "$font.size.xs",
			color = "$text.secondary",
			wrap = true,
		},
		ui.row {
			w_full = true,
			items = "center",
			justify = "between",
			gap = "$space.2",
			ui.row {
				items = "center",
				gap = "$kcode.space.tight",
				ui.text {
					ui.t("settings.orchestration.skills.billets"),
					text_size = "$font.size.xs",
					color = "$text.tertiary",
				},
				table.unpack(role_badges),
			},
			ui.text {
				ui.t("settings.orchestration.skills.builtin_tag"),
				text_size = "$font.size.xs",
				color = "$text.tertiary",
			},
		},
	}
end

local function builtin_skills_section(): Node
	local phase_blocks: { Node } = {}
	for _, phase in model.SKILL_PHASES do
		local skills = model.skills_in_phase(phase)
		local rows: { Node } = {}
		local i = 1
		while i <= #skills do
			local left = skill_card(skills[i])
			local right: Node = if i + 1 <= #skills
				then skill_card(skills[i + 1])
				else ui.div { grow = 1, basis = 0, min_w = 0, aria_hidden = true }
			table.insert(
				rows,
				ui.row {
					w_full = true,
					gap = "$space.2",
					items = "stretch",
					left,
					right,
				}
			)
			i += 2
		end
		table.insert(
			phase_blocks,
			ui.column {
				w_full = true,
				gap = "$space.2",
				ui.text {
					ui.t(`settings.orchestration.skills.phases.{phase}`),
					text_size = "$font.size.xs",
					weight = "$font.weight.semibold",
					color = "$text.secondary",
				},
				table.unpack(rows),
			}
		)
	end

	return ui.column {
		id = "orchestration-builtin-skills",
		w_full = true,
		gap = "$space.4",
		table.unpack(phase_blocks),
	}
end

function M.view(): Node
	visits.once("orchestration", function()
		if chat.catalog:peek().state ~= "ready" then
			chat.load_catalog()
		end
		if agents.now:peek().state == "looking" then
			agents.load()
		end
		Invocations.load_builtins()
	end)

	local function no_usable_harnesses(): boolean
		local s = model.summary(all_resolved())
		return s.loading == 0 and s.unavailable == s.total
	end

	return ds.Settings.Page {
		title = ui.t("settings.orchestration.title"),
		description = ui.t("settings.orchestration.description"),
		trail = ds.Button {
			ui.t("settings.orchestration.reset_all"),
			id = "orchestration-reset-all",
			size = "sm",
			tone = "secondary",
			disabled = function(): boolean
				return model.count_overrides(prefs.orchestration_bindings:get()) == 0
			end,
			on_click = function()
				prefs.orchestration_bindings:set(model.reset_all())
			end,
		},
		ui.show(
			no_usable_harnesses,
			ds.Callout {
				tone = "warning",
				title = ui.t("settings.orchestration.empty.title"),
				body = ui.t("settings.orchestration.empty.body"),
				action = {
					label = ui.t("settings.orchestration.empty.action"),
					primary = true,
					on_click = function()
						route.settings("providers")
					end,
				},
			}
		),
		ds.Settings.Section {
			title = ui.t("settings.orchestration.workflow.title"),
			description = ui.t("settings.orchestration.workflow.description"),
			workflow_canvas(),
		},
		ds.Settings.Section {
			title = ui.t("settings.orchestration.inspector.title"),
			description = ui.t("settings.orchestration.inspector.description"),
			node_inspector(),
		},
		ds.Settings.Section {
			title = ui.t("settings.orchestration.skills.title"),
			description = ui.t("settings.orchestration.skills.description"),
			builtin_skills_section(),
		},
		ui.div { h = 120, aria_hidden = true },
	}
end

return M
