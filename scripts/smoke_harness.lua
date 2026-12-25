--[[
煙霧測試：用假的 PZ 引擎載入**真正的** MOD Lua，跑行為情境並斷言結果。

    lua scripts/smoke_harness.lua [media 資料夾]     （repo 根目錄執行；Lua 5.4）

假引擎只給 MOD 用到、反編譯確認過存在的方法，叫到別的就停。
限制：這是標準 Lua，不是遊戲的 Kahlua；誤用 next、xpcall 之類由 scripts/verify_mod.py 掃，畫面與真的同步要實機測。
]]
local ROOT = arg[1] or "MOD/MinidoracatCarCheckFor42/Contents/mods/MinidoracatCarCheckFor42/42/media/"

local failures = 0
local function check(ok, label)
    if not ok then failures = failures + 1 end
    print((ok and "  PASS  " or "  FAIL  ") .. label)
end
local function same(got, want, label)
    check(got == want, label .. (got == want and "" or "（要「" .. tostring(want) .. "」，得到「" .. tostring(got) .. "」）"))
end

local function class(name, m)
    return function(o)
        return setmetatable(o, { __name = name, __index = function(_, k)
            local v = m[k]
            if v == nil then error("[假引擎] " .. name .. " 沒有 " .. tostring(k), 2) end
            return v
        end })
    end
end

local TEXT = {}
for key, s in io.open(ROOT .. "lua/shared/Translate/EN/UI.json"):read("a"):gmatch('"([%w_]+)": "(.-)",?\n') do
    TEXT[key] = s:gsub("\\n", "\n"):gsub('\\"', '"')
end
for _, id in ipairs({ "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight" }) do
    TEXT["IGUI_VehiclePart" .. id] = id:gsub("(%u)", " %1"):sub(2)
end
local function text(id, a) return (TEXT["UI_MinidoracatCarCheck_" .. id]:gsub("%%1", a or "")) end

-- 上下車區：x 正＝車左、y 正＝車頭、寬、長（公尺）
local AREAS = {
    DoorFrontLeft = { 1.1, 0.2, 0.6, 0.6 }, DoorFrontRight = { -1.1, 0.2, 0.6, 0.6 }, DoorRearLeft = { 1.1, -0.6, 0.6, 0.6 }, DoorRearRight = { -1.1, -0.6, 0.6, 0.6 },
    EngineDoor = { 0, 2.6, 0.9, 0.5 }, HeadlightLeft = { 0.4, 2.6, 0.9, 0.5 }, HeadlightRight = { -0.4, 2.6, 0.9, 0.5 }, HeadlightRearLeft = { 0.4, -2.6, 0.9, 0.5 },
    TrunkDoor = { 0, -2.6, 0.9, 0.5 }, DoorRear = { 0, -7.4, 0.9, 0.5 }, RKCBRTroopHatch = { 0, -2.6, 0.9, 0.5 }, R32DoorFrontLeftArmor = { 1.1, 0.2, 0.6, 0.6 },
    TireRearLeft = { 1.1, -1.3, 0.6, 0.6 }, TireRearRight = { -1.1, -1.3, 0.6, 0.6 },
}
-- 照原版 SmallCar：只有兩扇前門，後側窗不掛在門上、位置寫在後輪旁
local SMALL = { name = "Base.SmallCar", doors = { "DoorFrontLeft", "DoorFrontRight" }, loose = { WindowRearLeft = "TireRearLeft", WindowRearRight = "TireRearRight" } }
-- 照原版 OffRoad：車短，後側窗緊接在前門後面，牌子最容易擠在一起
local OFFROAD = { name = "Base.OffRoad", doors = SMALL.doors, loose = SMALL.loose, areas = { DoorFrontLeft = { 1.19, -0.12, 0.86, 0.86 }, DoorFrontRight = { -1.19, -0.12, 0.86, 0.86 },
    TireRearLeft = { 1.19, -0.98, 0.86, 0.86 }, TireRearRight = { -1.19, -0.98, 0.86, 0.86 }, TrunkDoor = { 0, -2.09, 1.52, 0.86 } } }

local function boot(opt)
    local G = { now = 5000000, events = {}, ui = {}, draws = {}, polys = {}, halos = {}, sounds = {}, cars = {}, players = {}, data = {}, menus = {}, keyChecks = 0,
        zoom = 1, font = opt.font or 19, speed = 1, menuOpen = false, visible = function() return true end }
    local env = setmetatable({}, { __index = _G })
    env.next, env.xpcall = false, false -- Kahlua 沒有
    env.Events = setmetatable({}, { __index = function(_, n)
        G.events[n] = G.events[n] or {}
        return { Add = function(f) table.insert(G.events[n], f) end }
    end })
    local function fire(n, ...) for _, f in ipairs(G.events[n] or {}) do f(...) end end

    -- ------------------------------------------------------------ 車
    local Door = class("VehicleDoor", { isOpen = function(s) return s.open end })
    local Window = class("VehicleWindow", { isOpen = function(s) return s.open end, isDestroyed = function(s) return s.hp == 0 end,
        isHittable = function(s) return s.hp > 0 and not s.open and (not s.part.itemType or s.part.item) end })
    local Light = class("VehicleLight", { getActive = function(s) return s.on end })
    local Part = class("VehiclePart", { getId = function(s) return s.id end, getArea = function(s) return s.area or s.id end, getInventoryItem = function(s) return s.item and {} or nil end, getParent = function(s) return s.parent or nil end,
        isInventoryItemUninstalled = function(s) return s.itemType and not s.item end, getDoor = function(s) return s.door or nil end, getWindow = function(s) return s.window or nil end,
        getChildWindow = function(s) return s.child or nil end, getLight = function(s) return s.light or nil end })
    local Vec = class("Vector3f", { x = function(s) return s.a end, y = function(s) return s.b end, z = function(s) return s.c end })
    env.Vector3f = { new = function() return Vec{ a = 0, b = 0, c = 0 } end }
    local Area = class("Area", { getX = function(s) return s[1] end, getY = function(s) return s[2] end, getW = function(s) return s[3] end, getH = function(s) return s[4] end })
    local Shape = class("PhysicsShape", { getTypeString = function() return "box" end, getRotate = function() return Vec{ a = 0, b = 0, c = 0 } end,
        getOffset = function(s) return Vec{ a = 0, b = s.mid, c = 0 } end, getExtents = function(s) return Vec{ a = 1, b = s.tall, c = 1 } end })
    local Script = class("VehicleScript", { getAreaById = function(s, id) return s.areas[id] and Area{ table.unpack(s.areas[id]) } or nil end, getExtents = function(s) return Vec{ a = 1.8, b = 1.1, c = s.long } end,
        getPhysicsShapeCount = function(s) return #s.shapes end, getPhysicsShape = function(s, i) return Shape{ mid = s.shapes[i + 1].mid, tall = s.shapes[i + 1].tall } end })
    local Vehicle = class("BaseVehicle", {
        getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function(s) return s.z end, getScript = function(s) return s.script or nil end, getScriptName = function(s) return s.name end,
        getMaxPassengers = function(s) return #s.doors end, getPassengerDoor = function(s, i) return s.part[s.doors[i + 1]] end, getPartById = function(s, id) return s.part[id] end,
        getPartCount = function(s) return #s.order end, getPartByIndex = function(s, i) return s.order[i + 1] end,
        getLightCount = function(s) return #s.lamps end, getLightByIndex = function(s, i) return s.lamps[i + 1] end, getHeadlightsOn = function(s) return s.switch end,
        isEngineRunning = function(s) return s.engine end, isAlarmActive = function(s) return s.alarm end, getKeyId = function(s) return s.key end,
        isRemovedFromWorld = function(s) return s.gone end, getDriver = function(s) return s.seats[0] end, getSeat = function(s, p) for i, who in pairs(s.seats) do if who == p then return i end end return -1 end,
        getCurrentAbsoluteSpeedKmHour = function(s) return s.speed end, getWorldPos = function(s, x, _, y, out) out.a, out.b = s.x + x * s.hy + y * s.hx, s.y - x * s.hx + y * s.hy; return out end,
    })
    function G.car(o) -- 車頭朝北
        local v = Vehicle{ x = o.x or 100, y = o.y or 100, z = 0, hx = 0, hy = -1, speed = 0, key = 7000 + #G.cars, switch = false, engine = false, alarm = false, gone = false, seats = {}, order = {}, part = {}, lamps = {},
            name = o.name or "Base.CarNormal", script = Script{ areas = setmetatable(o.areas or {}, { __index = AREAS }), long = 4.8, shapes = o.shapes or {} },
            doors = o.doors or { "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight" } }
        local function add(id, f)
            local p = Part{ id = id, area = false, parent = false, item = true, itemType = true, door = false, window = false, child = false, light = false }
            for k, val in pairs(f) do rawset(p, k, val) end
            v.part[id], v.order[#v.order + 1] = p, p
            return p
        end
        for _, id in ipairs({ "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight" }) do
            local name = id:gsub("Door", "Window")
            local alone = (o.loose or {})[name]
            local glass = add(name, { area = alone or id })
            glass.window = Window{ open = false, hp = 100, part = glass }
            if not alone then glass.parent = add(id, { door = Door{ open = false }, child = glass }) end
        end
        for _, id in ipairs({ "Windshield", "WindshieldRear" }) do
            local glass = add(id, { area = "EngineDoor" })
            glass.window = Window{ open = false, hp = 100, part = glass }
        end
        for _, id in ipairs({ "TrunkDoor", "EngineDoor", table.unpack(o.extra or {}) }) do add(id, { door = Door{ open = false } }) end
        for _, id in ipairs(o.sham or {}) do -- 戰車 MOD 拿「窗」做動畫的零件，沒寫位置
            local part = add(id, { area = "none" })
            part.window = Window{ open = false, hp = 0, part = part }
        end
        for _, id in ipairs({ "HeadlightLeft", "HeadlightRight", "HeadlightRearLeft" }) do v.lamps[#v.lamps + 1] = add(id, { light = Light{ on = false } }) end
        function v.lit(on) -- 坐過駕駛座的車，燈泡會跟著開關走
            v.switch = on
            for _, p in ipairs(v.lamps) do p.light.on = on end
        end
        G.cars[#G.cars + 1] = v
        return v
    end

    -- ------------------------------------------------------------ 玩家
    local Item = class("InventoryItem", { getKeyId = function(s) return s.key end })
    local function holds(items, fn, a) -- 有 key 的就是車鑰匙；引擎先篩標籤才叫 Lua
        for _, i in ipairs(items) do if i.key and fn(Item{ key = i.key }, a) or holds(i.items or {}, fn, a) then return true end end
        return false
    end
    env.ItemTag = { CAR_KEY = "carkey" }
    local Bag = class("ItemContainer", { containsTagEvalArgRecurse = function(s, tag, fn, a) assert(tag == "carkey"); G.keyChecks = G.keyChecks + 1; return holds(s.items, fn, a) end })
    local Player = class("IsoPlayer", { getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function(s) return s.z end, getPlayerNum = function(s) return s.n end,
        getVehicle = function(s) return s.vehicle or nil end, isDead = function(s) return s.dead end, isAsleep = function(s) return s.asleep end, getInventory = function(s) return s.bag end })
    function G.join(n, x, y)
        G.players[n] = Player{ n = n, x = x or 102, y = y or 100, z = 0, vehicle = false, dead = false, asleep = false, bag = Bag{ items = {} } }
        G.data[n] = {}
        return G.players[n]
    end
    function G.enter(p, v, seat) p.vehicle, v.seats[seat or 0], p.x, p.y = v, p, v.x, v.y end
    function G.leave(p)
        local v = p.vehicle
        v.seats[v:getSeat(p)], p.vehicle, p.x = nil, false, v.x + 2
    end
    env.isGamePaused = function() return G.speed == 0 end
    env.MainScreen = { instance = { isVisible = function() return G.menuOpen end } }
    env.getSpecificPlayer = function(n) return G.players[n] end
    env.getNumActivePlayers = function() local n = 0; while G.players[n] do n = n + 1 end; return n end
    env.getPlayerData = function(n) return G.data[n] end
    local Square = class("IsoGridSquare", { isCouldSee = function(s, n) return G.visible(s.x, s.y, n) end })
    env.getCell = function()
        return class("IsoCell", { getGridSquare = function(_, x, y) return Square{ x = math.floor(x), y = math.floor(y) } end,
            getVehicles = function() return class("Set", { iterator = function()
                local i = 0
                return { hasNext = function() return i < #G.cars end, next = function() i = i + 1; return G.cars[i] end }
            end })({}) end })({})
    end

    -- ------------------------------------------------------------ 畫面與介面
    env.UIFont = { Small = "small" }
    env.getTextManager = function() return class("TextManager", { getFontHeight = function() return G.font end })({}) end
    env.getCore = function() return class("Core", { getZoom = function() return G.zoom end })({}) end
    env.getPlayerScreenLeft = function(n) return n * 960 end
    env.getPlayerScreenTop = function() return 0 end
    env.isoToScreenX = function(n, x, y) return n * 960 + 480 + ((x - 100) - (y - 100)) * 64 / G.zoom end
    env.isoToScreenY = function(_, x, y, z) return 540 + ((x - 100) + (y - 100)) * 32 / G.zoom - z * 192 / G.zoom end
    env.getTexture = function(f)
        assert(io.open(ROOT:gsub("media/$", "") .. f, "rb"), "沒有這張圖：" .. f):close()
        return f
    end
    env.getRenderer = function() return class("SpriteRenderer", { renderPoly = function(_, ax, ay, bx, by, cx, cy, _, _, _, _, _, a)
        G.polys[#G.polys + 1] = { x = (ax + bx) / 2, y = (ay + by) / 2, tx = cx, ty = cy, a = a }
    end })({}) end
    local Element = {}
    env.ISUIElement = Element
    function Element:derive() return setmetatable({}, { __index = self }) end
    function Element:new(x, y, w, h) return setmetatable({ x = x, y = y, width = w, height = h }, { __index = self }) end
    function Element:initialise() end
    function Element:addToUIManager() G.ui[#G.ui + 1] = self end
    function Element:setFollowGameWorld(b) self.follow = b end
    function Element:setRenderThisPlayerOnly(n) self.only = n end
    function Element:backMost() end
    function Element:drawTextureScaled(f, x, y, w, h, a) G.draws[#G.draws + 1] = { icon = f:match("([%w_]+)%.png"), x = x, y = y, w = w, h = h, a = a } end

    local function width(s) return #s * 7 end
    -- 照原版 ISModalDialog：建立時依文字算大小；改高度時下緣錨點把按鈕一起帶下去，左右不動
    local Modal = {}
    env.ISModalDialog = Modal
    function Modal.CalcSize(w, h, s)
        local wide, lines = 0, 0
        for line in (s .. "\n"):gmatch("(.-)\n") do wide, lines = math.max(wide, width(line)), lines + 1 end
        return math.max(w, wide + 10, 232), math.max(h, 20 + lines * G.font + 20 + 25 + 10)
    end
    local function button(x, y, h) return { x = x, y = y, width = 100, height = h, setX = function(s, v) s.x = v end } end
    local function newModal(s)
        local w, h = Modal.CalcSize(250, 150, s)
        local m = { x = 900, y = 500, width = w, height = h, text = s, setWidth = function(o, v) o.width = v end, setX = function(o, v) o.x = v end, setY = function(o, v) o.y = v end,
            setHeight = function(o, v)
                o.yes.y, o.no.y = o.yes.y + v - o.height, o.no.y + v - o.height
                o.height = v
            end }
        local bh = G.font + 6
        m.yes, m.no = button((w - 10) / 2 - 100, h - 10 - bh - 1, bh), button((w + 10) / 2, h - 10 - bh - 1, bh)
        return m
    end

    -- 照原版 ISRadialMenu 與 ISVehicleMenu：加進畫面後要到下一次更新才算真的看得見
    env.getPlayerRadialMenu = function(n)
        G.menus[n] = G.menus[n] or { slices = {}, shown = false, added = false, isEmpty = function(s) return #s.slices == 0 end, clear = function(s) s.slices = {} end,
            isReallyVisible = function(s) return s.shown end, undisplay = function(s) s.shown, s.added = false, false end,
            addSlice = function(s, t, icon, ...) assert(icon, "這一格沒有圖"); s.slices[#s.slices + 1] = { text = t, command = { ... } } end }
        return G.menus[n]
    end
    local Menu = {}
    env.ISVehicleMenu = Menu
    function Menu.showRadialMenuOutside(p)
        local menu = env.getPlayerRadialMenu(p.n)
        if menu:isReallyVisible() then menu:undisplay(); return end
        menu:clear()
        for _, v in ipairs(G.cars) do
            if math.abs(v.x - p.x) < 3 and math.abs(v.y - p.y) < 3 then menu:addSlice("Mechanics", "icon"); menu.added = true; return end
        end
    end
    function Menu.showRadialMenu(p)
        if G.speed == 0 then return end
        if not p.vehicle then Menu.showRadialMenuOutside(p); return end
        local menu = env.getPlayerRadialMenu(p.n)
        menu:clear()
        if menu:isReallyVisible() then menu:undisplay(); return end
        menu:addSlice("Seats", "icon")
        menu.added = true
    end
    function Menu.onSleep(p, v)
        if v.speed >= 0.8 then return end
        if not G.data[p.n].vehicleSleepModal then G.data[p.n].vehicleSleepModal = newModal("Sleep?") end
    end

    env.HaloTextHelper = class("HaloTextHelper", { addBadText = function(p, s) G.halos[#G.halos + 1] = { p = p, text = s } end, addText = function(p, s) G.halos[#G.halos + 1] = { p = p, text = s } end })({})
    env.getSoundManager = function() return class("SoundManager", { playUISound = function(_, s) G.sounds[#G.sounds + 1] = s end })({}) end
    env.getTimestampMs = function() return G.now end
    env.getTextOrNull = function(k) return TEXT[k] end
    env.getText = function(k, a) return (assert(TEXT[k], "沒有翻譯 key：" .. k):gsub("%%1", a or "")) end

    -- 照原版 PZAPI.ModOptions：說明是翻譯 key，綁鍵的名稱要先翻好
    env.Keyboard = { KEY_NONE = 0 }
    local options = {}
    local function option(_, id, name, value, tip)
        assert(TEXT[name] and TEXT[tip], "設定頁少了翻譯：" .. id)
        options[id] = { value = value, getValue = function(s) return s.value end }
        return options[id]
    end
    env.PZAPI = { ModOptions = { create = function(_, _, name)
        assert(TEXT[name])
        return { addTickBox = option, addSlider = function(s, id, name2, low, high, _, value) assert(low <= value and value <= high); return option(s, id, name2, value, name2) end,
            addKeyBind = function(s, id, name2, value, tip) assert(not TEXT[name2], "綁鍵的名稱要先翻好"); return option(s, id, tip, value, tip) end }
    end } }
    for id, v in pairs(opt.options or {}) do G.preset = G.preset or {}; G.preset[id] = v end

    -- ------------------------------------------------------------ 載入與操作
    local loaded = { ["ISUI/ISUIElement"] = true, ["Vehicles/ISUI/ISVehicleMenu"] = true }
    env.require = function(name)
        if loaded[name] then return end
        loaded[name] = true
        assert(loadfile(ROOT .. "lua/client/" .. name .. ".lua", "t", env))()
    end
    for _, f in ipairs({ "Faults", "Icons", "Menus", "Options", "Watch" }) do env.require("MinidoracatCarCheck/" .. f) end -- 遊戲照字母順序載入
    for id, v in pairs(G.preset or {}) do assert(options[id], id).value = v end
    G.options, G.menu = options, Menu

    function G.run(ms) -- 跑幾毫秒，每 50 毫秒一個 tick
        for _ = 1, ms / 50 do
            G.now = G.now + 50
            if G.each then G.each() end
            fire("OnTick")
        end
    end
    function G.see(n) -- 這位玩家畫面上的圖示，照名稱排好
        G.draws, G.polys = {}, {}
        for _, e in ipairs(G.ui) do if e.only == (n or 0) then assert(e.follow); e:render() end end
        local names = {}
        for i, d in ipairs(G.draws) do names[i] = d.icon end
        table.sort(names)
        return table.concat(names, " ")
    end
    function G.alpha(icon, n)
        G.see(n)
        for _, d in ipairs(G.draws) do if d.icon == icon then return math.floor(d.a * 100 + 0.5) / 100 end end
        return 0
    end
    function G.key(k) fire("OnKeyPressed", k) end
    function G.v(n) -- 按 V，回傳選單上有哪些字
        local menu = env.getPlayerRadialMenu(n or 0)
        env.ISVehicleMenu.showRadialMenu(G.players[n or 0])
        menu.shown = menu.added
        local out = {}
        for i, s in ipairs(menu.slices) do out[i] = s.text end
        return table.concat(out, "|")
    end
    function G.pick(want, n) -- 點選單上的一格
        local menu = env.getPlayerRadialMenu(n or 0)
        for _, s in ipairs(menu.slices) do
            if s.text:find(want, 1, true) == 1 then menu:undisplay(); s.command[1](table.unpack(s.command, 2)); return end
        end
        error("選單上沒有：" .. want)
    end
    function G.sleep(p) env.ISVehicleMenu.onSleep(p, p.vehicle); return G.data[p.n].vehicleSleepModal end
    return G
end

-- 一台都關好的車（車頭朝北）、一個人站在車右邊 1.2 格；setup 在第一個 tick 之前改狀態，等於「走過來就已經這樣」
local function scene(setup, opt)
    local G = boot(opt or {})
    local v, p = G.car((opt or {}).car or {}), G.join(0)
    if setup then setup(v, p, G) end
    G.run(300)
    return G, v, p
end
local function icons(setup, opt) return (scene(setup, opt)).see() end
local function open(id) return function(v) v.part[id].door.open = true end end

print("哪裡沒關好")
same(icons(), "", "都關好：沒有圖示")
same(icons(open("DoorFrontRight")), "open", "車門開著")
same(icons(function(v) v.part.DoorFrontRight.item = false end), "open", "整扇車門不見")
same(icons(function(v) v.part.DoorFrontRight.item, v.part.DoorFrontRight.itemType = false, false end), "", "本來就拆不下來的門（沒有對應物品）不算不見")
same(icons(function(v) v.part.WindowFrontRight.window.open = true end), "down", "窗沒搖上")
same(icons(function(v) v.part.WindowFrontRight.window.hp = 0; v.part.WindowFrontRight.item = false end), "broken", "窗破了")
same(icons(function(v) v.part.WindowFrontRight.item = false end), "broken", "窗拆掉了")
same(icons(function(v) v.part.WindowFrontRight.item = false; v.part.WindowFrontRight.window.open = true end), "broken", "搖下後才拆掉的窗，算沒有玻璃")
same(icons(function(v) v.part.WindowFrontRight.item, v.part.WindowFrontRight.itemType = false, false end), "", "本來就拆不下來的窗關著，不算破")
same(icons(function(v) v.part.DoorFrontRight.door.open = true; v.part.WindowFrontRight.window.hp = 0 end), "broken open", "門開著、窗也破：兩個都標")
same(icons(function(v) v.part.DoorFrontRight.item = false; v.part.WindowFrontRight.window.hp = 0 end), "open", "整扇門不見：不再多標它的窗")
do
    local function glass(id, change) return icons(function(v, p) p.y = 101.3; change(v.part[id], v.part[id].window) end, { car = SMALL }) end
    same(icons(nil, { car = SMALL }), "", "沒有門的後側窗：好好的不標")
    same(glass("WindowRearRight", function(_, w) w.hp = 0 end), "broken", "沒有門的後側窗：破了要標")
    same(glass("WindowRearLeft", function(q) q.item = false end), "broken", "沒有門的後側窗：拆掉要標")
    same(glass("WindowRearLeft", function(_, w) w.open = true end), "down", "沒有門的後側窗：沒搖上要標")
    same(glass("Windshield", function(_, w) w.hp = 0 end), "", "擋風玻璃破了不標")
    same(glass("WindshieldRear", function(_, w) w.hp = 0 end), "", "後擋風玻璃破了不標")
    same(icons(function(v) for _, q in ipairs(v.order) do if q.window then q.window.hp = 0 end end end, { car = { name = "Base.CarNormalSmashedFront", doors = {} } }), "", "撞爛的廢車（沒有座位）：窗全破也不標")
end
same(icons(open("TrunkDoor")), "rear", "後車廂開著")
same(icons(function(v) open("TrunkDoor")(v); v.part.TrunkDoor.item = false end), "", "後車廂蓋拆掉不標")
same(icons(function(v) open("TrunkDoor")(v); v.part.TrunkDoor.item, v.part.TrunkDoor.itemType = false, false end), "rear", "本來就拆不下來的貨廂門（沒有對應物品）開著要標")
same(icons(open("EngineDoor")), "", "引擎蓋不標")
same(icons(open("RKCBRTroopHatch"), { car = { name = "Base.Bradley", extra = { "RKCBRTroopHatch" } } }), "rear", "MOD 車的艙門（名字有 Hatch）")
same(icons(open("R32DoorFrontLeftArmor"), { car = { name = "Base.Gtr", extra = { "R32DoorFrontLeftArmor" } } }), "", "MOD 車拿門做的裝甲片不標")
same(icons(open("DoorFrontRight"), { car = { doors = { "DoorFrontLeft", "DoorFrontRight", "DoorFrontRight" } } }), "open", "兩個座位共用一扇門：只標一次")
same(icons(function(v) open("DoorFrontRight")(v); v.script = false end), "", "車種已經不存在（MOD 被移除）：跳過、不出錯")
same(icons(function(v)
    open("DoorFrontRight")(v)
    open("DoorFrontLeft")(v)
    v.script.areas = { DoorFrontLeft = AREAS.DoorFrontLeft }
end), "open", "找不到上下車區的門：只少那一個")
same(icons(open("DoorFrontRight"), { options = { doors = false } }), "", "關掉車門選項")
same(icons(open("TrunkDoor"), { options = { doors = false } }), "", "關掉車門選項，後車廂也不標")
same(icons(function(v) v.part.WindowFrontRight.window.open = true end, { options = { windows = false } }), "", "關掉車窗選項")

print("距離與視線")
do
    local function both(v, p) open("DoorFrontRight")(v); open("DoorFrontLeft")(v); p.x, p.y = 106.5, 99.8 end -- 離右前門 5.7 格、左前門 7.3 格
    local G = scene(both)
    same(G.see(), "open", "6 格內只看得到近的那扇")
    same(G.alpha("open"), 0.3, "最後一格逐漸淡出（剩 0.3 格）")
    same(icons(both, { options = { range = 3 } }), "", "距離調成 3 格")
    same(icons(both, { options = { range = 12 } }), "open open", "距離調成 12 格")
    same(icons(function(v, p) v.script.long = 15; open("DoorRear")(v); p.x, p.y = 100, 108.5 end, { car = { name = "Base.Trailer", extra = { "DoorRear" } } }), "rear", "從門量距離：長拖車的尾門離車中心 7 格，站在門旁看得到")
    same(icons(function(v, p) open("DoorFrontRight")(v); p.z = 1 end), "", "不同樓層不畫")
    same(icons(function(v, _, g) open("DoorFrontRight")(v); g.visible = function() return false end end), "", "看不到的車不畫")
    same(icons(function(v, _, g)
        open("DoorFrontRight")(v)
        open("DoorFrontLeft")(v)
        v.x = 99.5 -- 右前門（100.3）和車中心（99.5）不同格
        g.visible = function(x) return x == 100 end
    end), "open", "車中心看不到，只畫看得到的那扇門")
end

print("清楚 5 秒後變淡")
do
    local G, v, p = scene(open("DoorFrontRight"))
    same(G.alpha("open"), 1, "剛走近是清楚的")
    G.run(4500)
    same(G.alpha("open"), 1, "快 5 秒還是清楚的")
    G.run(2000)
    same(G.alpha("open"), 0.4, "6 秒後剩四成")
    p.x = 120
    G.run(1000)
    same(G.see(), "", "走遠就不見")
    p.x = 102
    G.run(300)
    same(G.alpha("open"), 0.4, "離開 1 秒就回來：不重新變清楚")
    p.x = 120
    G.run(3000)
    p.x = 102
    G.run(300)
    same(G.alpha("open"), 1, "離開 3 秒再回來：重新變清楚")
    G.run(7000)
    v.part.WindowRearRight.window.hp = 0
    G.run(300)
    check(G.alpha("broken") == 1 and G.alpha("open") == 0.4, "又多一處：新的清楚、舊的維持變淡")
    v.part.DoorFrontRight.door.open, v.part.WindowRearRight.window.hp = false, 100
    G.run(300)
    same(G.see(), "", "關好、修好就消失")

    G = scene(open("DoorFrontRight"))
    G.now = G.now + 60000 -- 暫停時沒有 OnTick，但電腦的時鐘照走
    G.run(300)
    same(G.alpha("open"), 1, "暫停一分鐘不算在 5 秒內")
    G.now = G.now - 3600000
    G.run(7000)
    same(G.alpha("open"), 0.4, "電腦時間往回調也照常變淡")
end

print("看著它打開")
do
    local G, v = scene()
    local shown = 0
    local function count() if G.see() ~= "" then shown = shown + 1 end end
    v.part.DoorFrontRight.door.open = true
    for _ = 1, 27 do G.run(100); count() end
    v.part.DoorFrontRight.door.open = false
    for _ = 1, 10 do G.run(100); count() end
    v.part.DoorFrontRight.door.open = true
    for _ = 1, 27 do G.run(100); count() end
    same(shown, 0, "門開 2.7 秒就關、再開 2.7 秒：都不出圖示")
    G.run(700)
    same(G.alpha("open"), 1, "開超過 3 秒：出現，而且從清楚開始")
    v.part.WindowFrontRight.window.open = true
    G.run(300)
    same(G.see(), "down open", "窗搖下馬上標，不用等")
end

print("上下車與開車")
do
    local G, v, p = scene()
    G.enter(p, v)
    G.run(20000) -- 夠久，只有下車那一刻才知道這台車
    local shown = 0
    G.each = function() if G.see() ~= "" then shown = shown + 1 end end
    v.part.DoorFrontLeft.door.open = true
    G.run(600)
    G.leave(p)
    G.run(1000)
    v.part.DoorFrontLeft.door.open = false
    G.run(3000)
    same(shown, 0, "正常下車：開門、下車、關門，圖示不閃")
    G.enter(p, v)
    G.run(1000)
    G.leave(p)
    v.part.DoorFrontLeft.door.open = true
    G.run(2500)
    same(shown, 0, "下車沒關門：3 秒內還不標")
    G.run(1000)
    same(G.see(), "open", "超過 3 秒就標出來")
    G.each = nil

    G, v, p = scene(function(w) w.x = 97; open("DoorFrontRight")(w) end)
    local mine = G.car({ x = 101 })
    same(G.see(), "open", "（對照）旁邊那台車的門開著")
    G.enter(p, mine)
    mine.speed = 30
    G.run(300)
    same(G.see(), "", "自己坐的車在動：全部不畫")
    mine.speed = 0
    G.run(1700)
    same(G.see(), "", "停下 1.7 秒：還不畫")
    G.run(600)
    same(G.see(), "open", "停穩 2 秒：恢復")
    mine.part.DoorFrontLeft.item = false
    G.run(300)
    same(G.see(), "open open", "坐在停著的車裡，自己這台也標")
    p.asleep = true
    G.run(300)
    same(G.see(), "", "睡著時不畫")
    p.asleep, v.speed = false, 30
    G.run(300)
    same(G.see(), "open", "別人開走的那台不畫")
end

do
    -- 每 50 毫秒看一次畫面：圖示出現過幾次、從門打開算多久才出現
    local function watch(G, v)
        local s = { frames = 0 }
        G.each = function()
            local isOpen = v.part.DoorFrontLeft.door.open
            if isOpen and not s.was then s.at = G.now end
            s.was = isOpen
            if G.see() ~= "" then s.frames, s.after = s.frames + 1, s.after or G.now - s.at end
        end
        return s
    end
    local function step(G, v, ms, isOpen, speed)
        v.part.DoorFrontLeft.door.open, v.speed = isOpen, speed or 0
        G.run(ms)
    end
    for _, case in ipairs({ { 0, 450 }, { 0, 300 }, { 800, 650 }, { 0, 5000 } }) do -- 上車後幾毫秒開始動、動多久
        local name = "上車 " .. case[1] / 1000 .. " 秒後挪 " .. case[2] / 1000 .. " 秒"
        for _, forget in ipairs({ false, true }) do
            local G, v, p = scene()
            local s = watch(G, v)
            step(G, v, 500, true) -- 開門、坐進去、關門
            G.enter(p, v)
            if case[1] > 0 then step(G, v, 400, true); step(G, v, case[1] - 400, false) end
            step(G, v, case[2] / 2, case[1] == 0, 1) -- 門還沒關好車就動了
            step(G, v, case[2] / 2, false, 1)
            step(G, v, 300, false)
            step(G, v, 600, true) -- 停下馬上開門下車
            G.leave(p)
            step(G, v, 900, true)
            if not forget then
                step(G, v, 4000, false)
                same(s.frames, 0, name .. "，停下馬上正常下車：圖示不閃")
            else
                step(G, v, 4000, true)
                check(s.after and s.after >= 3000 and s.after <= 3300, name .. "，下車忘了關門：從打開算 3 秒出現（" .. tostring(s.after) .. " 毫秒）")
            end
        end
    end
    local G, v, p = scene(function(w) w.x = 97; open("DoorFrontRight")(w) end)
    local mine = G.car({ x = 101 })
    G.enter(p, mine)
    mine.speed = 30
    G.run(3000)
    mine.speed = 0
    G.run(300)
    G.leave(p)
    G.run(300)
    same(G.see(), "open", "剛停下就下車：旁邊那台車的圖示馬上回來，不用等停穩 2 秒")
end

print("車燈：圖示")
do
    local function lit(v) v.lit(true) end
    local G, v, p = scene(lit)
    same(G.see(), "", "別人的車亮著燈：不提醒")
    p.bag.items = { {}, { items = { { key = 1 }, { key = v.key } } } }
    G.run(300)
    same(G.see(), "lamp", "背包裡有這台車的鑰匙：提醒")
    same(icons(function(w, q) lit(w); q.bag.items = { { key = w.key } } end, { options = { lights = false } }), "", "關掉車燈選項")
    local function keyed(change) return icons(function(w, q, g) lit(w); q.bag.items = { { key = w.key } }; change(w, q, g) end) end
    same(keyed(function(w) w.engine = true end), "", "引擎開著不算")
    same(keyed(function(w) w.alarm = true end), "", "防盜警報在閃不算")
    same(keyed(function(w) for _, l in ipairs(w.lamps) do l.light.on = false end end), "", "只有開關、燈泡沒亮不算")
    same(keyed(function(w) w.lamps[1].light.on, w.lamps[2].light.on = false, false end), "lamp", "前燈壞了只剩後燈亮，一樣在耗電")
    same(keyed(function(w, _, g) w.seats[0] = g.join(1) end), "", "駕駛座上有人不算")
    G, v, p = scene(function(w, q) lit(w); q.bag.items = { { key = w.key } } end)
    G.enter(p, v, 1)
    G.run(4000)
    same(G.see(), "", "自己坐在裡面不畫（儀表板就看得到）")
    G, v, p = scene()
    G.enter(p, v)
    G.run(500)
    v.lit(true)
    G.leave(p)
    G.run(2500)
    same(G.see(), "", "剛下車 2.5 秒：先不畫")
    G.run(1000)
    same(G.see(), "lamp", "坐過的車，下車 3 秒後畫在車頭")
    G = scene()
    G.run(3000)
    same(G.keyChecks, 0, "沒有車亮著燈時，不去翻玩家的背包")
end

print("車燈：下車飄字")
do
    -- 坐在駕駛座開著燈，熄火下車；after 在下車那一刻改狀態
    local function drive(after, options)
        local G, v, p = scene(nil, { options = options })
        G.enter(p, v)
        v.lit(true)
        G.run(1000)
        G.leave(p)
        if after then after(v, p, G) end
        return G, v, p
    end
    local G, v, p = drive()
    G.run(1200)
    same(#G.halos, 0, "下車 1.2 秒：還沒說")
    G.run(800)
    check(#G.halos == 1 and G.halos[1].text == text("lamp") and G.halos[1].p == p, "亮滿 1.5 秒：說一次")
    G.run(20000)
    same(#G.halos, 1, "之後不再重複")
    same(#G.sounds, 0, "預設沒有聲音")
    G.enter(p, v)
    G.run(500)
    G.leave(p)
    G.run(2000)
    same(#G.halos, 2, "再上車、再下車：再說一次")
    local function says(after, options, ms) local g = drive(after, options); g.run(ms or 10000); return #g.halos end
    same(says(function(w) w.engine = true end), 0, "引擎開著下車")
    same(says(function(w) w.lit(false) end), 0, "燈關了才下車")
    same(says(function(w, _, g) w.seats[0] = g.join(1) end), 0, "下車後換別人坐上駕駛座")
    same(says(nil, { lights = false }), 0, "關掉車燈選項")
    same(says(function(w, _, g)
        local t = 0
        g.each = function() t = t + 50; w.lit(t < 2400 and t // 400 % 2 == 0) end
    end), 0, "上鎖閃燈（每 0.4 秒變一次、共 2.4 秒）不會誤報")
    same(says(function(w, q, g)
        local t = 0
        g.each = function() t = t + 50; if t == 1000 then g.enter(q, w, 1) end end
    end), 0, "1 秒內又上車，坐在旁邊的座位")
    same(says(function(_, q) q.dead = true end), 0, "死在車上不算下車")
    same(says(function(w, _, g) w.gone = true; table.remove(g.cars, 1) end), 0, "坐著的車被刪掉（燈的狀態還是亮著）：不說")
    G = drive(nil, { sound = true })
    G.run(10000)
    same(#G.sounds, 1, "打開提示音：響一次")
    G, v, p = scene()
    G.enter(p, v, 1)
    v.seats[0] = G.join(1)
    v.lit(true)
    G.run(1000)
    G.leave(p)
    G.run(10000)
    same(#G.halos, 0, "乘客先下車、駕駛還在：不說")
end

print("隱藏與恢復")
do
    local G, v, p = scene(function(w) open("DoorFrontRight")(w) end)
    local hide, show = text("hide"), text("show")
    same(G.v(), "Mechanics|" .. hide .. "\n" .. text("hide_until"), "站在車外按 V：多一格「隱藏」，第二行寫下次下車會恢復")
    G.pick(hide)
    G.run(300)
    same(G.see(), "", "點了就全部不見")
    same(G.halos[1].text, text("hidden"), "頭上寫已隱藏")
    same(G.v(), "Mechanics|" .. show, "再按 V：變成「顯示」")
    same(G.v(), "Mechanics|" .. show, "選單開著時再按一次是關掉，不會多加一格")
    G.v()
    G.run(7000)
    G.pick(show)
    G.run(300)
    same(G.alpha("open"), 1, "再打開：從清楚開始")
    same(G.halos[2].text, text("shown"), "頭上寫已顯示")
    G.run(8000)
    same(G.alpha("open"), 0.4, "看久了變淡")
    G.v()
    G.pick(hide)
    G.run(300)
    G.v()
    G.pick(show)
    G.run(300)
    same(G.alpha("open"), 1, "變淡以後，藏起來馬上又打開：一樣從清楚開始")

    G.v()
    G.pick(hide)
    G.enter(p, v)
    G.run(300)
    same(G.see(), "", "隱藏後上車：還是藏著")
    same(G.v(), "Seats|" .. show, "坐在車裡按 V：可以叫回來")
    G.menus[0]:undisplay()
    v.part.WindowRearRight.window.hp = 0
    G.leave(p)
    G.run(300)
    same(G.see(), "broken open", "下車：自動恢復，隱藏前就開著的門和破窗馬上標")
    G.v()
    G.pick(hide)
    G.enter(p, v)
    G.run(4000)
    v.part.DoorFrontLeft.door.open = true
    G.run(500)
    G.leave(p)
    G.run(300)
    same(G.see(), "broken open", "隱藏著坐了 4 秒才下車：原本就開著的門馬上標，剛打開的那扇還要等")

    G, v, p = scene()
    G.options.key.value = 34
    G.enter(p, v)
    G.run(4000)
    open("DoorFrontLeft")(v)
    G.run(200)
    G.key(34)
    G.run(200)
    G.leave(p)
    G.run(300)
    same(G.see(), "", "下車途中（門開了、人還在車裡）按隱藏鍵：正常下車不會閃一下")
    G.run(3000)
    same(G.see(), "open", "下車途中按隱藏鍵：真的忘了關，照樣開滿 3 秒標出來")

    G, v, p = scene()
    G.options.key.value = 34
    G.key(34)
    G.run(5000)
    open("DoorFrontLeft")(v)
    G.enter(p, v)
    G.key(34)
    G.run(300)
    same(G.see(), "", "藏著上車、門還沒關上就叫回圖示：不會閃一下")

    local function hidden(options)
        local g, w, q = scene(open("DoorFrontRight"), { options = options })
        g.v()
        g.pick(text("hide"))
        return g, w, q
    end
    G, v, p = scene(open("DoorFrontRight"), { options = { reopen = false } })
    same(G.v(), "Mechanics|" .. hide, "關掉自動恢復：不寫第二行")
    G.pick(hide)
    G.enter(p, v)
    G.run(300)
    G.leave(p)
    G.run(10000)
    same(G.see(), "", "關掉自動恢復：下車也不會回來")
    G, v, p = scene(nil, { options = { reopen = false } })
    G.options.key.value = 34
    G.enter(p, v)
    G.run(3000)
    open("DoorFrontLeft")(v)
    G.run(150)
    G.key(34)
    G.leave(p)
    G.run(2250)
    G.key(34)
    G.run(300)
    same(G.see(), "", "關掉自動恢復，下車途中藏起來、下車後自己叫回：門開不到 3 秒還不標")
    G.run(600)
    same(G.see(), "open", "關掉自動恢復，自己叫回後：門開滿 3 秒就標")

    G, v, p = hidden()
    G.enter(p, v)
    v.lit(true)
    G.run(500)
    G.leave(p)
    G.run(2000)
    same(G.halos[2] and G.halos[2].text, text("lamp"), "隱藏圖示不影響車燈飄字")

    G = scene()
    same(G.v(), "Mechanics", "都關好：不多加")
    G, v = scene()
    v.part.DoorFrontRight.door.open = true
    G.run(1000)
    same(G.v(), "Mechanics", "門剛打開、圖示還沒出來：不多加")
    G, v, p = hidden()
    p.x = 120
    same(G.v(), "", "附近沒有車、選單不會打開：不多加")
    G = hidden()
    G.speed = 0
    local n = #G.menus[0].slices
    G.v()
    same(#G.menus[0].slices, n, "遊戲暫停時選單不會打開：不多加")

    G = scene(open("DoorFrontRight"))
    G.key(0)
    G.run(300)
    same(G.see(), "open", "沒設快捷鍵時，按什麼都沒反應")
    G.options.key.value = 34
    G.key(35)
    G.run(300)
    same(G.see(), "open", "按別的鍵沒反應")
    G.key(34)
    G.run(300)
    same(G.see(), "", "按快捷鍵：隱藏")
    G.key(34)
    G.run(300)
    same(G.see(), "open", "再按一次：恢復")
    G.speed = 0
    G.key(34)
    G.speed, G.menuOpen = 1, true
    G.key(34)
    G.menuOpen = false
    G.run(300)
    same(G.see(), "open", "暫停中、ESC 選單開著時按快捷鍵：沒反應")
end

print("睡在車上")
do
    local function bed(setup, options, font)
        local G, v, p = scene(nil, { options = options, font = font })
        G.enter(p, v, 1) -- 坐右前座
        if setup then setup(v) end
        G.run(300)
        return G.sleep(p), G, v, p
    end
    local function messy(v)
        open("DoorFrontLeft")(v)
        open("TrunkDoor")(v)
        v.part.WindowFrontRight.window.hp = 0
        v.part.DoorRearLeft.item = false
        v.part.WindowRearRight.window.open = true
        v.lit(true)
    end
    local modal = bed()
    check(modal.text == "Sleep?" and modal.width == 250 and modal.height == 150, "都關好：視窗和原版一樣")
    modal = bed(messy)
    same(modal.text, table.concat({ "Sleep?", text("own", text("broken", "Window Front Right")), text("open", "Door Front Left"), text("missing", "Door Rear Left"), text("down", "Window Rear Right"),
        text("lamp") }, "\n"), "自己旁邊的排最前面，再列其他車門、車窗、車燈；後車廂不列")
    for _, font in ipairs({ 19, 40 }) do
        modal = bed(messy, nil, font)
        local wide, lines = 0, 0
        for line in (modal.text .. "\n"):gmatch("(.-)\n") do wide, lines = math.max(wide, #line * 7), lines + 1 end
        check(modal.width >= wide + 30 and modal.yes.y >= 20 + lines * font and modal.yes.y + modal.yes.height <= modal.height, "字高 " .. font .. "：文字和按鈕都在框內、左右各留 15、不重疊")
        same((modal.yes.x + modal.no.x + 100) / 2, modal.width / 2, "字高 " .. font .. "：兩顆按鈕還在正中間")
        check(math.abs(modal.x + modal.width / 2 - 1025) < 1, "字高 " .. font .. "：視窗中心沒跑掉")
    end
    same(bed(messy, { sleep = false }).text, "Sleep?", "關掉睡前選項")
    same(bed(function(v) open("TrunkDoor")(v) end).text, "Sleep?", "只有後車廂開著：不寫")
    do
        local G, v, p = scene(nil, { car = { name = SMALL.name, loose = SMALL.loose, doors = { "DoorFrontLeft", "DoorFrontRight", "無", "無" } } })
        G.enter(p, v, 2) -- 坐後座，旁邊只有側窗、沒有門
        v.part.WindowRearLeft.window.hp = 0
        G.run(300)
        same(G.sleep(p).text, "Sleep?\n" .. text("broken", "Window Rear Left"), "沒有門的後側窗破了：列出來，但不說是自己旁邊那扇（咬不到）")
    end
    do
        local G, v, p = scene(nil, { car = { sham = { "RKCABTur" } } })
        G.enter(p, v, 0)
        G.run(300)
        same(G.sleep(p).text, "Sleep?", "戰車 MOD 拿「窗」做砲塔動畫：壞了也不列")
    end
    local _, G, v, p = bed(messy)
    local before = G.data[0].vehicleSleepModal.text
    same(G.sleep(p).text, before, "視窗開著時再按一次：不會重複加")
    G.data[0].vehicleSleepModal, v.speed = nil, 20
    same(G.sleep(p), nil, "車在動、原版不讓睡：不出錯")
end

print("兩位玩家")
do
    local G = boot({})
    local v, a, b = G.car({}), G.join(0), G.join(1)
    open("DoorFrontRight")(v)
    G.run(300)
    check(G.see(0) == "open" and G.see(1) == "open", "兩個人都看得到")
    G.see(0)
    local x = G.draws[1].x
    G.see(1)
    same(G.draws[1].x, x, "右邊那格的圖示畫在自己那格的同一個位置")
    G.v(1)
    G.pick(text("hide"), 1)
    G.run(300)
    check(G.see(0) == "open" and G.see(1) == "", "一個人隱藏，另一個照常")
    G.enter(a, v)
    G.run(300)
    v.lit(true)
    G.leave(a)
    G.run(4000)
    check(G.see(0) == "lamp open" and G.see(1) == "", "甲下車：不會把乙的叫回來；甲坐過的車只提醒甲")
    check(#G.halos == 2 and G.halos[2].p == a, "車燈的字只飄在甲頭上")
    b.x = 101.9
    G.v(1)
    G.pick(text("show"), 1)
    G.run(300)
    same(G.see(1), "open", "乙叫回來：看得到門，沒有甲的車燈")
    same(#G.ui, 2, "每位玩家只建一層畫布")
end

print("換角色")
do
    local G, v, p = scene(open("DoorFrontRight"))
    G.enter(p, v)
    v.lit(true)
    G.run(300)
    same(G.see(), "open", "（對照）活著時看得到")
    p.dead = true
    G.run(300)
    same(G.see(), "", "死了：不畫")
    p.dead = false
    G.run(300)
    G.v()
    G.pick(text("hide"))
    p.dead = true
    G.run(300)
    v.seats = {}
    G.join(0)
    G.run(300)
    same(G.see(), "open", "新角色：從沒有隱藏開始，也不認得上一位坐過的車")
    same(#G.halos, 1, "沒有多飄字")
end

print("畫法")
do
    local G = scene(open("DoorFrontRight"))
    G.see()
    local d, tip = G.draws[1], G.polys[1]
    check(tip.ty > d.y + d.h and math.abs(tip.tx - (d.x + d.w / 2)) <= 1, "看得到的那側：牌子在門上方，尖角往下指")
    same(d.w, 28, "牌子 28 像素")
    G.zoom = 2
    G.see()
    same(G.draws[1].w, 18, "鏡頭拉遠：縮到最小 18 像素")
    G = scene(open("DoorFrontLeft"))
    G.see()
    d, tip = G.draws[1], G.polys[1]
    check(tip.tx < d.x and tip.ty < d.y + d.h / 2, "被車身擋住的那側：尖角從車頂往那一側伸出去")
    check(d.x + d.w / 2 > 480 - 0.8 * 64, "被車身擋住的那側：牌子留在自己車上")
    for _, id in ipairs({ "Left", "Right" }) do
        for _, zoom in ipairs({ 1, 2 }) do
            G = scene(function(v) open("DoorFront" .. id)(v); v.part["WindowFront" .. id].window.hp = 0 end)
            G.zoom = zoom
            G.see()
            local p, q = G.draws[1], G.draws[2]
            check(#G.draws == 2 and #G.polys == 2 and math.abs(p.x - q.x) <= 1 and p.y - q.y >= p.h, "同一扇門的門與窗（" .. id .. "，鏡頭 " .. zoom .. " 倍）：窗的牌疊在門的正上方、不重疊、共用一個尖角")
        end
    end
    G = scene(function(v)
        open("DoorFrontRight")(v)
        v.part.WindowFrontRight.window.hp, v.part.WindowRearRight.window.hp = 0, 0
    end, { car = { name = "Base.Coupe", doors = SMALL.doors, loose = { WindowRearLeft = "DoorFrontLeft", WindowRearRight = "DoorFrontRight" } } })
    G.see()
    do
        local apart = #G.draws == 3 and #G.polys == 2
        for i = 1, #G.draws do for j = i + 1, #G.draws do
            local p, q = G.draws[i], G.draws[j]
            apart = apart and (math.abs(p.x - q.x) >= p.w or math.abs(p.y - q.y) >= p.h)
        end end
        check(apart, "MOD 車把後側窗的位置寫成前門那一塊：三張牌互不蓋住、共用一個尖角")
    end
    local v
    G, v = scene(function(w) w.part.WindowFrontRight.window.hp = 0 end)
    open("DoorFrontRight")(v)
    G.run(1000)
    G.see()
    check(#G.draws == 1 and #G.polys == 2, "門剛打開、還在等：不佔窗的位置，窗的牌子自己有尖角")

    -- 車停得正時看不出來：斜停、車小、鏡頭拉遠，幾扇門在畫面上會擠在一起
    local function covered(change, wide, label, car)
        local g, w = scene(change, { car = car or { name = "Base.Slant" } })
        local worst = { [1] = 0, [1.5] = 0, [2] = 0, [2.5] = 0 }
        for deg = 0, 355, 5 do
            w.hx, w.hy = math.cos(math.rad(deg)), math.sin(math.rad(deg))
            for zoom, was in pairs(worst) do
                g.zoom = zoom
                g.run(150)
                g.see()
                for i = 1, #g.draws do for j = i + 1, #g.draws do
                    local p, q = g.draws[i], g.draws[j]
                    was = math.max(was, math.max(0, p.w - math.abs(p.x - q.x)) * math.max(0, p.h - math.abs(p.y - q.y)) / (p.w * p.h))
                end end
                worst[zoom] = was
            end
        end
        check(worst[1] == 0 and math.max(worst[1.5], worst[2], worst[2.5]) <= wide,
            label .. string.format("（最多被蓋住：鏡頭 1 倍 %.0f%%、1.5 倍 %.0f%%、2 倍 %.0f%%、2.5 倍 %.0f%%）", worst[1] * 100, worst[1.5] * 100, worst[2] * 100, worst[2.5] * 100))
    end
    covered(function(w)
        for _, id in ipairs({ "DoorFrontLeft", "DoorRearLeft", "TrunkDoor" }) do open(id)(w) end
        w.part.WindowFrontLeft.window.hp = 0
    end, 0.25, "斜停，左側三處加後車廂")
    covered(function(w)
        for _, id in ipairs({ "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor" }) do open(id)(w) end
        for _, id in ipairs({ "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight" }) do w.part[id].window.hp = 0 end
    end, 0.5, "斜停，九處全都沒關好")
    covered(function(w)
        for _, id in ipairs({ "DoorFrontLeft", "DoorFrontRight", "TrunkDoor" }) do open(id)(w) end
        for _, id in ipairs({ "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight" }) do w.part[id].window.hp = 0 end
    end, 0.5, "斜停，越野車的側窗也全破", OFFROAD)
    do -- 尖的位置要和「只有它一處沒關好」時相同
        local function glass(w) w.part.WindowRearLeft.window.hp = 0 end
        local g1, w1 = scene(glass, { car = OFFROAD })
        local g2, w2 = scene(function(w) glass(w); open("DoorFrontLeft")(w) end, { car = OFFROAD })
        local moved, astray = 0, 0
        for deg = 0, 355, 5 do
            for g, w in pairs({ [g1] = w1, [g2] = w2 }) do
                w.hx, w.hy = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                g.run(150)
                g.see()
            end
            local d, tip = g1.draws[1], g1.polys[1]
            if tip.ty > d.y + d.h then -- 靠鏡頭那側
                local home, hit = false, false
                for _, q in ipairs(g2.draws) do home = home or q.icon == "broken" and q.x == d.x and q.y == d.y end
                for _, q in ipairs(g2.polys) do hit = hit or math.abs(q.tx - tip.tx) <= 1 and math.abs(q.ty - tip.ty) <= 1 end
                if not home then moved = moved + 1 end
                if not hit then astray = astray + 1 end
            end
        end
        check(moved > 0 and astray == 0, "讓到旁邊的牌子，尖角照樣指著自己那扇窗（" .. moved .. " 個角度讓開，" .. astray .. " 個指錯）")
    end
    G = scene(function(v) open("DoorFrontRight")(v); v.part.WindowFrontRight.window.hp = 0 end, { options = { doors = false } })
    G.see()
    check(#G.draws == 1 and #G.polys == 2, "關掉車門選項時，窗的牌子自己有尖角")
    local function top(shapes) local g = scene(open("DoorFrontLeft"), { car = { name = "Base.Box" .. #shapes, shapes = shapes } }); g.see(); return g.polys[1].ty end
    check(top({}) - top({ { mid = 1.5, tall = 3 } }) > 50, "貨廂另外寫成碰撞方塊的高車：尖角跟著升到車頂")
end

print()
if failures > 0 then
    print(failures .. " 項失敗")
    os.exit(1)
end
print("全部通過")
