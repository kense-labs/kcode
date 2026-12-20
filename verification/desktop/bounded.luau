local Syntax = require("@ds/syntax")
local n = 0
local function check(ok, what)
    assert(ok, what)
    n += 1
end
local function cell(v)
    local function read() return v end
    return { get = read, peek = read, set = function(_, x) v = x end }
end
local bools = {false,true}
do
    local step
    local ui = { effect = function(fn) step = fn end }
    local M = { focused=cell(nil), current=cell(nil) }
    local trees = cell({})
    --@LEAVES
    --@KEYS
    --@TABS
    -- Each of four IDs is absent, preview or kept. Include a two-chat split.
    for mask=0,80 do
        local list, kept, previews = {}, {}, 0
        for i=1,4 do
            local state = math.floor(mask / (3^(i-1))) % 3
            if state > 0 then
                local tab = leaf(tostring(i))
                tab.kept = state == 2
                if tab.kept then kept[tab.id] = true else previews += 1 end
                table.insert(list, tab)
            end
        end
        if previews > 1 then continue end
        table.insert(list, {kind="row",children={leaf("L"),leaf("R")}})
        for _,id in {"1","2","3","4","L","R"} do
            for _,double in bools do
                trees:set(list)
                local previous = M.preview_before(id)
                M.focused:set(id)
                M.current:set(nil)
                for _,tab in list do if holds(tab,id) then M.current:set(tab) end end
                step()
                if double then M.keep_tab(id,previous) end
                local seen, count = {}, 0
                for _,tab in trees:get() do
                    if preview(tab) then count += 1 end
                    for _,x in leaves(tab) do
                        check(not seen[x], "duplicate chat")
                        seen[x] = tab
                    end
                end
                check(count <= 1 and seen[id] and seen.L and seen.L == seen.R, "split or target lost")
                for x in kept do check(seen[x] and seen[x].kept, "kept chat lost") end
                if double then
                    check(not preview(seen[id]), "double click did not keep target")
                    for _,tab in list do
                        for _,x in leaves(tab) do check(seen[x], "double click lost old tab") end
                    end
                end
            end
        end
    end
    -- Compare the production transitions with a set of kept IDs and one optional preview.
    -- Each prefix is visited once, including repeat gestures and promotion of previews.
    local ids = {"A","B","C"}
    local function exploreTabs(depth, list, kept, pending)
        if depth == 0 then return end
        for _,id in ids do
            for _,double in bools do
                trees:set(list)
                local previous = M.preview_before(id)
                M.focused:set(id)
                M.current:set(nil)
                for _,tab in list do if holds(tab,id) then M.current:set(tab) end end
                step()
                if double then M.keep_tab(id,previous) end
                local nextKept, nextPending = table.clone(kept), pending
                if double then
                    nextKept[id] = true
                    if pending == id then nextPending = nil end
                elseif not kept[id] then
                    nextPending = id
                end
                local nextList, seen, keys = trees:get(), {}, {}
                for _,tab in nextList do
                    local key = key_of(tab)
                    check(not seen[tab.id] and not keys[key], "repeated chat or tab key")
                    seen[tab.id], keys[key] = tab, true
                end
                for _,x in ids do
                    local tab = seen[x]
                    if nextKept[x] then
                        check(tab and tab.kept, "lost kept tab")
                    elseif nextPending == x then
                        check(tab and preview(tab), "lost preview")
                    else
                        check(not tab, "unexpected stale tab")
                    end
                end
                exploreTabs(depth-1,nextList,nextKept,nextPending)
            end
        end
    end
    exploreTabs(5, {}, {}, nil)
end
do
    --@CHECKOUTS
    local function remove(id,chosen,group)
        local project_remove_chosen = cell(chosen)
        local function acting_checkouts() return group end
        --@REMOVE
        return going
    end
    -- Three projects. Cover absent, shared and distinct repositories and all selection masks.
    for state=0,26 do
        local projects={}
        for i=1,3 do
            local repo=math.floor(state/(3^(i-1)))%3
            projects[i]={id=tostring(i),repository=if repo==0 then nil else repo}
        end
        for _,p in projects do
            local group=checkouts_of(p,projects)
            for mask=0,7 do
                local selected={}
                for i,q in projects do selected[q.id]=bit32.btest(mask,2^(i-1)) end
                local removed=remove(p.id,selected,group)
                for _,q in projects do
                    local member=p.id==q.id or p.repository~=nil and p.repository==q.repository
                    check((table.find(group,q)~=nil)==member,"project grouping")
                    check((table.find(removed,q.id)~=nil)==(member and (#group==1 or selected[q.id])),"project selection")
                end
            end
        end
    end
end
do
    for mask=0,15 do for _,open in bools do
        local function items(bit)
            return if bit32.btest(mask,bit) then {{id="a",rank=1},{id="b",rank=2}} else {}
        end
        local list,props=items(2),{archived=items(8)}
        local shelved={working=items(1),asleep=items(4)}
        local function follow(v) return v end
        local titles={}
        local function add(t) if t.kind=="title" then table.insert(titles,t.key) end end
        local function state() return {present=open} end
        local fold={activity=state,shelf=state,shelf_open=state}
        local function sessions_rows(_,rows)
            check(open and (#rows==0 or rows[1].id=="b"),"shelf sorting")
        end
        --@ORDER
        check(titles[1]==(if #shelved.working>0 then "title:working" else "title:activity"),"first shelf")
        check(titles[if #shelved.working>0 then 2 else 1]=="title:activity","activity placement")
        if #shelved.asleep>0 then check(titles[#titles]=="title:asleep","sleep placement") end
    end end
end
do
    local M = {on=cell(false),working_shelf=cell(false)}
    local ui = {state=function(_,v) return cell(v) end}
    --@SHELF
    for _,enabled in bools do for _,show in bools do for _,sleep in bools do
        M.on:set(enabled)
        M.working_shelf:set(show)
        for _,status in {"working","waiting","connecting","approval","input","woke","limited","failed","done","unknown"} do
            local busy = status=="working" or status=="waiting" or status=="connecting"
            local expected = enabled and (sleep and "asleep" or show and busy and "working") or nil
            check(M.shelf({sleep_until=sleep},status)==expected, "shelf precedence")
        end
    end end end
end
do
    local M = {provider=cell(nil),wallpaper=cell("none"),image=cell(nil)}
    local ui = {computed=function(fn) return fn end}
    --@APPEARANCE
    for _,plugin in bools do for _,file in bools do for _,kind in {"none","image","unknown"} do
        M.provider:set(plugin and {id="A"} or nil)
        M.image:set(file)
        M.wallpaper:set(kind)
        check(M.showing()==(plugin and "plugin:A" or file and kind=="image" and "image" or "none"), "wallpaper precedence")
    end end end
end
do
    local ui = {t=function(key) return cell("translated:"..key) end}
    --@LABELS
    local options = {{value="unknown",label="U"}}
    for key in option_keys do table.insert(options,{value=key,label=key}) end
    for _,plugin in {"github","parallax-scenes","external"} do
        for _,name in {"Parallax scenes","custom"} do
            for _,id in {"scene","parallax","open_pr_links","unknown"} do
                local setting = {id=id,kind="select",options=options,label="original"}
                local entry = {plugin=plugin,name=name,settings={setting},values={[id]="off"}}
                local copy = display_entry(entry)
                local shown = copy.settings[1]
                check(copy.plugin==plugin and shown.id==id and copy.values[id]=="off","localized manifest changed identity")
                check(setting.label=="original" and shown.options[1].label=="U","overwrote literal")
                local translate = plugin=="parallax-scenes" and name=="Parallax scenes" and (id=="scene" or id=="parallax")
                for i,option in options do
                    local o = shown.options[i]
                    local key = option_keys[option.value]
                    check(o.value==option.value and o.label==(translate and key and "translated:"..key or option.label),"option identity")
                end
            end
        end
    end
end
do
    --@COUNTS
    for _,cat in categories do
        for total=0,8 do for a=-1,9 do for b=-1,9 do
            local other = if cat.key=="output" then "input" else "output"
            local rows = parts({tokens=total,breakdown={[cat.key]=a,[other]=b}})
            local sum = 0
            for _,r in rows do
                check(r.count>0,"nonpositive segment")
                sum += r.count
            end
            local valid = a>=0 and b>=0 and a+b>0 and a+b<=total
            check(if valid then sum==total else #rows==0,"context partition")
        end end end
    end
end
do
    local function accepted(text,cargo)
        local function has_cargo() return cargo end
        --@COMMAND
        return warning==nil
    end
    for _,mode in {"debug","multi","ask","goal"} do
        check(not accepted("/"..mode.." ",false),"empty task accepted")
        check(accepted("/"..mode.." test",false),"valid task rejected")
    end
    for _,cargo in bools do for _,objective in {"","ok","修复"} do
        for len=1,17 do for digit=0,9 do
            local number = string.rep(tostring(digit),len)
            check(accepted("/goal --budget "..number.." "..objective,cargo)==
                (not cargo and digit>0 and len<=15 and objective~=""),"budget validity")
        end end
    end end
    local value = cell("")
    local el = {focus=function() end}
    function el:set_selection_bytes(a,b) self.a=a self.b=b end
    function el:replace_selection(text)
        value:set(value:get():sub(1,self.a)..text..value:get():sub(self.b+1))
    end
    local field = cell(el)
    --@EDIT
    local modes = {"/ask ","/debug ","/multi ","/goal ","/goal --budget 42 "}
    for _,old in modes do for _,next in modes do for _,body in {"","a","日本語🌐","多行\n内容"} do
        value:set(old..body)
        edit(next,true)
        check(value:get()==(if old==next then body else next..body),"draft corruption")
        check(el.a==#value:get() and el.a==el.b,"byte caret")
    end end end
end
do
    local rows,height,result
    local view = {total_rows=function() return rows end}
    local p = {layout=function() end,height=function() return height end,tail=0,line=18,
        offset=cell(0),scroll=function(v) result=v end}
    --@MAP
    rows,height=10,179.5
    p.offset:set(0.25)
    grab=1
    seek(top()+grab)
    check(math.abs(result-0.25)<1e-8,"subpixel drag must not jump")
    for r=1,64 do for h=1,128,7 do
        rows,height=r,h
        local travel,thumb,limit=geometry()
        check(travel>=0 and thumb>=0 and travel+thumb<=height+1e-8, "minimap geometry")
        for i=0,4 do
            p.offset:set(i*limit/4)
            grab=thumb/2
            result=nil
            seek(top()+grab)
            check(if travel>0 then math.abs(result-p.offset:get())<1e-7 else result==nil,"seek inverse")
        end
    end end
end
do
    check(Syntax.language("src/x.k")=="klang","K alias")
    local function word(text,token,kind)
        for _,run in Syntax.lines(text,"k")[1] do
            if run.text==token then check(run.color=="$kcode.syntax."..kind,text) return end
        end
        error("token missing "..text)
    end
    for token in string.gmatch("if else while for in loop block guard defer errdefer match return break continue import namespace as struct enum type fn thread_fn let var const export extern simd recursive pad reusable root using async await pure deprecated checkfree inline", "%S+") do
        word(token,token,"keyword")
    end
    for token in string.gmatch("bool varint i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 task", "%S+") do
        word(token,token,"type")
    end
    for _,kw in {"true","false","null"} do word(kw,kw,"constant") end
    for _,kw in {"fn","thread_fn"} do word(kw.." abc()","abc","function") end
    for _,kw in {"struct","enum","type","namespace"} do word(kw.." abc","abc","type") end
    word("util::abc","util","type")
    for depth=1,16 do
        local text = string.rep("/*",depth).."中\n"..string.rep("*/",depth).." return"
        local lines=Syntax.lines(text,"k")
        check(lines[2][1].color=="$kcode.syntax.comment" and lines[2][#lines[2]].color=="$kcode.syntax.keyword","K nested comment")
    end
end
do
    -- Compare every eight-key sequence with an independent index over sent prompts.
    local history = require("@ds/composer_history")
    local prompts = {"草稿🌟", "same", "same", "older\nline"}
    local rows = {
        {id="a",role="user",text=prompts[4]},
        {id="b",role="user",text="other agent",sender={}},
        {id="c",role="user",text=prompts[3]},
        {id="d",role="assistant",text="reply"},
        {id="e",role="user",text=prompts[2]},
        {id="f",role="user",text="pending",waiting="sending"},
        {id="g",role="user",text="failed",waiting="failed"},
        {id="h",role="user",text=" "},
    }
    function rows:len() return #self end
    function rows:at(i) return self[i] end
    function rows:index_of(_,id)
        for i=1,#self do if self[i].id == id then return i end end
    end
    for mask=0,255 do
        local value, caret, position = cell(prompts[1]), #prompts[1], 1
        local field = cell({
            selection_bytes=function() return caret, caret end,
            set_selection_bytes=function(_,a,b) caret=b end,
            replace_selection=function(_,s) value:set(s) end,
            text_metrics=function() return {wrapped_height=20,line_height=20} end,
        })
        local h = history.bind(function() return "A",rows end,value,field,function() return 300 end)
        for i=0,7 do
            local up = bit32.btest(mask,2^i)
            h.move(up)
            position = math.clamp(position + (if up then 1 else -1),1,#prompts)
            check(value:get()==prompts[position] and caret==#prompts[position],"history order and caret")
        end
    end
end
do
    -- Exhaustive bounded proof of REAL production orchestration_model.luau across all 16 harness
    -- subsets, readiness ranks, 7 billets (O/B/R/M/S/I/D), overrides, fallbacks, and skill phases.
    local orch = require("@app/screens/settings/orchestration_model")
    check(#orch.ROLES == 7, "7 military command billets")
    local all_h = {
        { id = "codex", label = "Codex" },
        { id = "claude-code", label = "Claude" },
        { id = "cursor", label = "Cursor" },
        { id = "opencode", label = "OpenCode" },
    }
    -- Verify 12 built-in Kburn skills partition across 3 phases with zero duplicates or gaps.
    local seen_skills: { [string]: boolean } = {}
    local total_phase_skills = 0
    for _, phase in orch.SKILL_PHASES do
        for _, sk in orch.skills_in_phase(phase) do
            check(not seen_skills[sk.name], "duplicate skill across phases: " .. sk.name)
            seen_skills[sk.name] = true
            total_phase_skills += 1
        end
    end
    check(total_phase_skills == 12 and #orch.SKILLS == 12, "12 Kburn skills partitioned cleanly")

    for hmask = 0, 15 do
        local harnesses = {}
        local models = {}
        local usable_ids: { [string]: boolean } = {}
        for i = 1, 4 do
            if bit32.btest(hmask, 2 ^ (i - 1)) then
                local h = all_h[i]
                table.insert(harnesses, h)
                table.insert(models, { harness = h.id, value = h.id .. ":default", label = h.label .. " Default", default = true })
                table.insert(models, { harness = h.id, value = h.id .. ":pro", label = h.label .. " Pro", default = false })
                usable_ids[h.id] = true
            end
        end
        local catalog = { state = "ready", harnesses = harnesses, models = models }
        local has_any = #harnesses > 0

        -- Test across readiness configs: neutral (nil), signed-in last available, and disabled first available
        for rmode = 0, 2 do
            local agents_now = nil
            if rmode == 1 and has_any then
                local list = {}
                for idx, h in harnesses do
                    table.insert(list, { id = h.id, installed = true, enabled = true, login = if idx == #harnesses then "signed_in" else "unknown" })
                end
                agents_now = { list = list }
            elseif rmode == 2 and has_any then
                local list = { { id = harnesses[1].id, installed = false, enabled = false } }
                agents_now = { list = list }
            end

            -- Case A: all Auto -> custom == 0, every billet ready iff has_any
            local all_auto = orch.resolve_all({}, catalog, agents_now)
            local s_auto = orch.summary(all_auto)
            check(s_auto.total == 7 and s_auto.ready + s_auto.unavailable + s_auto.loading == 7, "summary total conservation")
            check(s_auto.custom == 0 and s_auto.ready == s_auto.custom + s_auto.auto + s_auto.fallback, "all auto counts")
            check(if has_any then s_auto.ready == 7 else s_auto.unavailable == 7, "auto completeness")
            for _, role in orch.ROLES do
                local r = all_auto[role.id]
                if has_any then
                    check(r.status == "auto" and usable_ids[r.harness_id] == true, "resolved harness must be in catalog")
                    check(r.model_value ~= nil and r.model_value ~= "", "resolved model non-empty")
                    if rmode == 1 then
                        check(r.harness_id == harnesses[#harnesses].id, "signed-in harness dominates neutral harnesses")
                    elseif rmode == 2 and #harnesses > 1 then
                        check(r.harness_id ~= harnesses[1].id, "uninstalled harness skipped when fallback exists")
                    end
                else
                    check(r.status == "unavailable" and r.harness_id == nil, "empty ready catalog yields unavailable")
                end
            end

            -- Case B: stale/offline override on B + valid override with stale model on O + valid exact override on M
            local first_id = if has_any then harnesses[1].id else "codex"
            local bindings = {
                B = { harness = "offline-harness", model = "ghost-model" },
                O = { harness = first_id, model = "nonexistent-model" },
                M = { harness = first_id, model = first_id .. ":pro" },
            }
            local res_b = orch.resolve_all(bindings, catalog, agents_now)
            local s_b = orch.summary(res_b)
            check(s_b.total == 7 and s_b.ready + s_b.unavailable + s_b.loading == 7, "override summary conservation")
            if has_any then
                check(res_b.B.status == "fallback" and res_b.B.fallback_reason == "harness_unavailable", "offline override falls back")
                check(res_b.B.harness_id ~= "offline-harness" and usable_ids[res_b.B.harness_id] == true, "never resolves to offline harness")
                check(res_b.O.status == "fallback" and res_b.O.fallback_reason == "model_missing" and res_b.O.harness_id == first_id, "missing model falls back on chosen harness")
                check(res_b.O.model_value == first_id .. ":default", "missing model falls back to harness default")
                check(res_b.M.status == "custom" and res_b.M.harness_id == first_id and res_b.M.model_value == first_id .. ":pro", "valid custom override honored")
                -- Verify set_harness clears stale model, reset_node clears only one billet, reset_all clears all
                local b1 = orch.set_model({}, "B", first_id .. ":pro", catalog)
                check(b1.B.harness == first_id and b1.B.model == first_id .. ":pro", "set_model pairs owning harness")
                local other_id = if #harnesses > 1 then harnesses[2].id else "other-h"
                local b2 = orch.set_harness(b1, "B", other_id)
                check(b2.B.harness == other_id and b2.B.model == nil, "switching harness clears stale model")
                local b3 = orch.reset_node(b2, "B")
                check(orch.count_overrides(b3) == 0, "reset_node clears target")
                check(orch.count_overrides(orch.reset_all()) == 0, "reset_all clears all")
            end
        end
    end
end
do
    -- Exhaustive bounded proof of REAL production localized_skill_detail in invocations.luau
    -- across all 13 built-in skills x 3 built-in path formats + custom override x EN & ZH locales.
    ui.i18n { dir = "locales", fallback = "en" }
    --@SKILL_I18N
    local all_13 = {
        "k-init", "k-goal", "k-plan", "k-task", "k-go", "k-loop",
        "k-yolo", "k-status", "k-progress", "k-review", "k-wiki", "k-clean", "klang",
    }
    for _, name in all_13 do
        check(BUILTIN_SKILL_I18N[name] ~= nil, "missing i18n map entry for " .. name)
        local builtin_details = {
            "English frontmatter — /tmp/kcode/builtin/skills/" .. name .. "/SKILL.md",
            "English frontmatter — C:\\Users\\u\\AppData\\Local\\KCode\\builtin\\skills\\" .. name .. "\\SKILL.md",
            "",
        }
        for _, raw in builtin_details do
            ui.locale:set("en")
            local en_out = localized_skill_detail({ kind = "skill", name = name, label = name, detail = raw, link = "l" })
            ui.locale:set("zh-Hans")
            local zh_out = localized_skill_detail({ kind = "skill", name = name, label = name, detail = raw, link = "l" })
            check(type(en_out) == "string" and #en_out > 0 and string.find(en_out, "builtin/skills/", 1, true) == nil, "en localized cleanly: " .. name)
            check(type(zh_out) == "string" and #zh_out > 0 and string.find(zh_out, "builtin/skills/", 1, true) == nil, "zh localized cleanly: " .. name)
            check(en_out ~= zh_out, "en and zh must differ for built-in skill: " .. name)
            check(string.find(zh_out, "English frontmatter", 1, true) == nil, "zh must not leak raw English frontmatter: " .. name)
        end
        local custom_raw = "Custom project override — /repo/.codex/skills/" .. name .. "/SKILL.md"
        ui.locale:set("zh-Hans")
        local custom_out = localized_skill_detail({ kind = "skill", name = name, label = name, detail = custom_raw, link = "l" })
        check(custom_out == custom_raw, "custom project override must be preserved verbatim: " .. name)
    end
    ui.locale:set("en")
end
return ui.text { "bounded_ok " .. tostring(n) }
