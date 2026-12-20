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
return ui.text { "bounded_ok " .. tostring(n) }
