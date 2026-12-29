-- 每位本機玩家的狀態：坐在哪台車、有沒有把圖示藏起來、現在要畫哪些
require "MinidoracatCarCheck/Faults"
require "MinidoracatCarCheck/Icons"
local M = MinidoracatCarCheck

-- 都是毫秒
local EVERY = 150 -- 多久看一次附近的車
local SETTLE = 2000 -- 自己坐的車停穩多久，圖示才回來
local KEEP = 2000 -- 離開多久以上，再回來才算重新走近
local WAIT = 3000 -- 看著它打開的門，開多久才算忘了關：正常上下車也會開一兩秒
local GLOW, PATIENCE = 1500, 5000 -- 下車後車燈要連續亮多久才說、最多等多久
local STILL = 0.8 -- 時速低於這個算停著，沿用 BaseVehicle.isStopped 的車速門檻

local SWITCH = { open = "doors", missing = "doors", rear = "doors", hood = "hood", down = "windows", broken = "windows", lamp = "lights" }
local BRIEF = { open = true, rear = true, hood = true, lamp = true } -- 正常使用也會短暫出現的，要等 WAIT（有些 MOD 車上鎖會閃頭燈）

M.clock = 0 -- 遊戲沒有暫停的時間
M.players = {}

local function state(n, p)
    local st = M.players[n]
    if not st or st.p ~= p then -- 第一次，或死了換新角色
        st = { p = p, rode = {}, cars = {}, hidden = false, movedAt = -SETTLE }
        M.players[n] = st
    end
    return st
end

local function touch(st, v)
    local car = st.cars[v] or { faults = {} }
    st.cars[v] = car
    car.last = M.clock
    return car
end

local function ride(st)
    local v = st.p:getVehicle()
    if v == st.riding then return end
    touch(st, v or st.riding).known = true -- 上下車時門本來就會開一下，不能一打開就畫
    if v then
        st.rode[v:getKeyId()] = true
        st.left = nil
    else
        st.left = { car = st.riding, at = M.clock }
        if M.option("reopen") then st.hidden = false end
    end
    st.riding = v
end

-- 剛下車、車燈一直亮著：頭上飄一行字，一次下車說一次
local function remind(st)
    local left = st.left
    if not left then return end
    -- 被刪掉或撞毀的車，燈的狀態會停在亮著
    if M.clock - left.at > PATIENCE or left.car:getDriver() or left.car:isRemovedFromWorld() or not M.option("lights") then
        st.left = nil
    elseif not M.lamp(left.car) then
        left.since = nil
    else
        left.since = left.since or M.clock
        if M.clock - left.since >= GLOW then
            st.left = nil
            HaloTextHelper.addBadText(st.p, M.text("lamp"))
            if M.option("sound") then getSoundManager():playUISound("MicrowaveTimerExpired") end
        end
    end
end

local function isKey(item, id) return item:getKeyId() == id end
local function mine(st, v) -- 這次上線坐過，或身上（含背包、鑰匙圈）有鑰匙
    local id = v:getKeyId()
    return st.rode[id] or st.p:getInventory():containsTagEvalArgRecurse(ItemTag.CAR_KEY, isKey, id)
end

local function couldSee(n, x, y, z)
    local sq = getCell():getGridSquare(x, y, z)
    return sq and sq:isCouldSee(n)
end

-- 自己正在弄哪台車：手上的動作對著的那台（原版開關引擎蓋、修引擎、拆裝零件的動作都記著），正走過去的那台，或保養視窗在看的那台
local function working(p)
    local job, ui = ISTimedActionQueue.getTimedActionQueue(p).queue[1], getPlayerMechanicsUI(p:getPlayerNum())
    if job and job.vehicle then return job.vehicle end
    if job and job.Type == "ISPathFindAction" and job.goal[1] == "VehicleArea" then return job.goal[2] end
    return ui and ui:isReallyVisible() and ui.vehicle
end

-- 記住這台車每一處是什麼時候開始沒關好的，回 { { part, kind, since = 那筆紀錄 }, ... }
local function track(st, v)
    local car, list = touch(st, v), M.faults(v)
    local lamp = v ~= st.riding and not v:getDriver() and M.lamp(v) -- 坐在車上看儀表板就知道，不用畫
    if lamp then list[#list + 1] = { part = lamp, kind = "lamp" } end
    local old = car.faults
    car.faults = {} -- 關好的就此忘掉，再打開從頭算
    for _, f in ipairs(list) do
        local id = f.part:getId() .. f.kind
        f.since = old[id] or { after = car.known and BRIEF[f.kind] and M.clock + WAIT or M.clock }
        car.faults[id] = f.since
        if f.kind == "hood" and v == st.busy then -- 修車時引擎蓋本來就要開著：弄完才開始算，也從清楚開始
            f.since.after, f.since.near = M.clock + WAIT, nil
        end
    end
    car.known = true
    return list
end

local function inspect(n, st, v, marks, range)
    local list, onlyMine = track(st, v), M.option("mine")
    if #list == 0 or onlyMine and not mine(st, v) then return end
    local now, z, own = M.clock, v:getZ(), {}
    local px, py, seen = st.p:getX(), st.p:getY(), couldSee(n, v:getX(), v:getY(), z)
    for _, f in ipairs(list) do
        local e, m = f.since, M.option(SWITCH[f.kind]) and M.place(v, f)
        if m and (seen or couldSee(n, m.x, m.y, z)) then
            local dx, dy = m.x - px, m.y - py
            if dx * dx + dy * dy < range * range and (f.kind ~= "lamp" or onlyMine or mine(st, v)) then
                if not e.near or now - e.near > KEEP then e.from = math.max(now, e.after) end
                e.near, m.from = now, e.from
                if m.from <= now then -- 還在等的、已經消失的不畫，也不佔別張的位置
                    marks.any = true
                    if not M.gone(m.from) then own[#own + 1] = m end
                end
            end
        end
    end
    if #own > 0 then M.arrange(n, own) end
    for _, m in ipairs(own) do marks[#marks + 1] = m end
end

local function scan(n, st)
    local marks, range = {}, M.option("range")
    local px, py, pz = st.p:getX(), st.p:getY(), math.floor(st.p:getZ())
    local it = getCell():getVehicles():iterator() -- 是集合，沒有 get(i)
    while it:hasNext() do
        local v = it:next()
        local script = v:getScript()
        if script and math.floor(v:getZ()) == pz and v:getCurrentAbsoluteSpeedKmHour() < STILL then
            local dx, dy = v:getX() - px, v:getY() - py
            local r = range + 1 + script:getExtents():z() / 2 -- 距離從門量，先把半個車長加回來
            if dx * dx + dy * dy <= r * r then inspect(n, st, v, marks, range) end
        end
    end
    return marks
end

local function watch(n, p, look)
    local st, layer = state(n, p), M.layer(n)
    if p:isDead() then
        layer.marks = {}
        return
    end
    ride(st)
    if not look then return end
    remind(st)
    local now = M.clock
    if st.riding and st.riding:getCurrentAbsoluteSpeedKmHour() >= STILL then st.movedAt = now end
    st.busy = working(p)
    if st.hidden or p:isAsleep() or (st.riding and now - st.movedAt < SETTLE) then
        layer.marks = {}
        if st.riding then track(st, st.riding) end -- 不畫也要記：途中開關過的門，才不會沿用舊的時間
        if st.busy and st.busy ~= st.riding then track(st, st.busy) end -- 藏著圖示修車，弄完馬上叫回來，引擎蓋一樣要等
    else
        layer.marks = scan(n, st)
    end
    for v, car in pairs(st.cars) do
        if now - car.last > WAIT then st.cars[v] = nil end -- 藏起來時不看附近的車：要記到滿 WAIT，叫回來才知道剛打開的門還差多久
    end
end

local ticked, due = getTimestampMs(), 0
Events.OnTick.Add(function()
    local now = getTimestampMs()
    M.clock = M.clock + math.max(0, math.min(250, now - ticked)) -- 暫停時沒有 OnTick，暫停多久都最多算 250；電腦時間往回調也不會卡住
    ticked = now
    local look = M.clock >= due
    if look then due = M.clock + EVERY end
    for n = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(n)
        if p then watch(n, p, look) end
    end
end)

function M.showing(n) return M.layer(n).marks.any == true end -- 現在附近有沒有要標的，淡到看不見的也算
function M.hiding(n) return M.players[n] ~= nil and M.players[n].hidden end -- 是不是正藏著

-- 隱藏或重新顯示全部圖示。只影響圖示，下車飄字與睡前提醒照常
function M.toggle(p)
    local n = p:getPlayerNum()
    local st = state(n, p)
    st.hidden = not st.hidden
    M.layer(n).marks = {}
    for _, car in pairs(st.cars) do -- 再打開時從頭清楚一次。門開多久照樣記著：正在下車時按的，門關上前不會閃
        for _, e in pairs(car.faults) do e.near = nil end
    end
    HaloTextHelper.addText(p, M.text(st.hidden and "hidden" or "shown"))
end
