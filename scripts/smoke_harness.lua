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
TEXT.UI_btn_back, TEXT.UI_mainscreen_mods = "Back", "Mods" -- 原版的
local function text(id, a) return (TEXT["UI_MinidoracatCarCheck_" .. id]:gsub("%%1", a or "")) end

-- 上下車區：x 正＝車左、y 正＝車頭、寬、長（公尺）
local AREAS = {
    DoorFrontLeft = { 1.1, 0.2, 0.6, 0.6 }, DoorFrontRight = { -1.1, 0.2, 0.6, 0.6 }, DoorRearLeft = { 1.1, -0.6, 0.6, 0.6 }, DoorRearRight = { -1.1, -0.6, 0.6, 0.6 },
    Engine = { 0, 2.6, 0.9, 0.5 }, HeadlightRearLeft = { 0.4, -2.6, 0.9, 0.5 }, -- 原版的引擎蓋、前燈、前擋風玻璃都寫同一塊
    TrunkDoor = { 0, -2.6, 0.9, 0.5 }, DoorRear = { 0, -7.4, 0.9, 0.5 }, RKCBRTroopHatch = { 0, -2.6, 0.9, 0.5 }, R32DoorFrontLeftArmor = { 1.1, 0.2, 0.6, 0.6 },
    TireRearLeft = { 1.1, -1.3, 0.6, 0.6 }, TireRearRight = { -1.1, -1.3, 0.6, 0.6 },
}
-- 照原版 SmallCar：只有兩扇前門，後側窗不掛在門上、位置寫在後輪旁
local SMALL = { name = "Base.SmallCar", doors = { "DoorFrontLeft", "DoorFrontRight" }, loose = { WindowRearLeft = "TireRearLeft", WindowRearRight = "TireRearRight" } }
-- 照原版 OffRoad：車短，後側窗緊接在前門後面，牌子最容易擠在一起
local OFFROAD = { name = "Base.OffRoad", doors = SMALL.doors, loose = SMALL.loose, areas = { DoorFrontLeft = { 1.19, -0.12, 0.86, 0.86 }, DoorFrontRight = { -1.19, -0.12, 0.86, 0.86 },
    TireRearLeft = { 1.19, -0.98, 0.86, 0.86 }, TireRearRight = { -1.19, -0.98, 0.86, 0.86 }, TrunkDoor = { 0, -2.09, 1.52, 0.86 } } }

local function boot(opt)
    local G = { now = 5000000, events = {}, ui = {}, draws = {}, polys = {}, halos = {}, sounds = {}, cars = {}, players = {}, data = {}, jobs = {}, menus = {}, keyChecks = 0,
        zoom = 1, font = opt.font or 19, speed = 1, menuOpen = false, menuKey = 1, visible = function() return true end }
    local env = setmetatable({}, { __index = _G })
    env.next, env.xpcall = false, false -- Kahlua 沒有
    env.Events = setmetatable({}, { __index = function(_, n)
        G.events[n] = G.events[n] or {}
        return { Add = function(f) table.insert(G.events[n], f) end,
            Remove = function(f) for i, g in ipairs(G.events[n]) do if g == f then table.remove(G.events[n], i); return end end end }
    end })
    local function fire(n, ...) -- 執行到一半把自己拿掉也不會漏掉下一個（照原版 Event.trigger）
        local list, i = G.events[n] or {}, 1
        while list[i] do
            local f = list[i]
            f(...)
            if list[i] == f then i = i + 1 end
        end
    end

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
        getPhysicsShapeCount = function(s) return #s.shapes end, getPhysicsShape = function(s, i) return Shape{ mid = s.shapes[i + 1].mid, tall = s.shapes[i + 1].tall } end, getName = function(s) return s.name end })
    local Vehicle = class("BaseVehicle", {
        getX = function(s) return s.x end, getY = function(s) return s.y end, getZ = function(s) return s.z end, getScript = function(s) return s.script or nil end, getScriptName = function(s) return s.name end,
        getMaxPassengers = function(s) return #s.doors end, getPassengerDoor = function(s, i) return s.part[s.doors[i + 1]] end, getPartById = function(s, id) return s.part[id] end,
        getPartCount = function(s) return #s.order end, getPartByIndex = function(s, i) return s.order[i + 1] end,
        getLightCount = function(s) return #s.lamps end, getLightByIndex = function(s, i) return s.lamps[i + 1] end, getHeadlightsOn = function(s) return s.switch end,
        isEngineRunning = function(s) return s.engine end, isAlarmActive = function(s) return s.alarm end, getKeyId = function(s) return s.key end,
        isBurntOrSmashed = function(s) return s.name:find("Burnt") ~= nil or s.name:find("Smashed") ~= nil end,
        isRemovedFromWorld = function(s) return s.gone end, getDriver = function(s) return s.seats[0] end, getSeat = function(s, p) for i, who in pairs(s.seats) do if who == p then return i end end return -1 end,
        getCurrentAbsoluteSpeedKmHour = function(s) return s.speed end, getWorldPos = function(s, x, _, y, out) out.a, out.b = s.x + x * s.hy + y * s.hx, s.y - x * s.hx + y * s.hy; return out end,
    })
    function G.car(o) -- 車頭朝北
        local v = Vehicle{ x = o.x or 100, y = o.y or 100, z = 0, hx = 0, hy = -1, speed = 0, key = 7000 + #G.cars, switch = false, engine = false, alarm = false, gone = false, seats = {}, order = {}, part = {}, lamps = {},
            name = o.name or "Base.CarNormal", script = Script{ name = (o.name or "Base.CarNormal"):gsub("^Base%.", ""), areas = setmetatable(o.areas or {}, { __index = AREAS }), long = 4.8, shapes = o.shapes or {} },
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
            local glass = add(id, { area = "Engine" })
            glass.window = Window{ open = false, hp = 100, part = glass }
        end
        for _, id in ipairs({ "TrunkDoor", "EngineDoor", table.unpack(o.extra or {}) }) do add(id, { door = Door{ open = false }, area = id == "EngineDoor" and "Engine" }) end
        for _, id in ipairs(o.sham or {}) do -- 戰車 MOD 拿「窗」做動畫的零件，沒寫位置
            local part = add(id, { area = "none" })
            part.window = Window{ open = false, hp = 0, part = part }
        end
        for _, id in ipairs({ "HeadlightLeft", "HeadlightRight", "HeadlightRearLeft" }) do v.lamps[#v.lamps + 1] = add(id, { light = Light{ on = false }, area = id ~= "HeadlightRearLeft" and "Engine" }) end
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
        getVehicle = function(s) return s.vehicle or nil end, isDead = function(s) return s.dead end, isAsleep = function(s) return s.asleep end, getInventory = function(s) return s.bag end,
        setJoypadIgnoreAimUntilCentered = function() end })
    function G.join(n, x, y)
        G.players[n] = Player{ n = n, x = x or 102, y = y or 100, z = 0, vehicle = false, dead = false, asleep = false, bag = Bag{ items = {} } }
        G.data[n] = { mechanicsUI = { up = false, isReallyVisible = function(s) return s.up end } } -- 原版一進遊戲就先建好這個視窗，藏著
        G.jobs[n] = { queue = {} }
        return G.players[n]
    end
    function G.enter(p, v, seat) p.vehicle, v.seats[seat or 0], p.x, p.y = v, p, v.x, v.y end
    function G.leave(p)
        local v = p.vehicle
        v.seats[v:getSeat(p)], p.vehicle, p.x = nil, false, v.x + 2
    end
    env.isGamePaused = function() return G.speed == 0 end
    env.getSpecificPlayer = function(n) return G.players[n] end
    env.getNumActivePlayers = function() local n = 0; while G.players[n] do n = n + 1 end; return n end
    env.getPlayerData = function(n) return G.data[n] end
    env.getPlayerMechanicsUI = function(n) return not G.players[n].dead and G.data[n].mechanicsUI or nil end
    env.ISTimedActionQueue = { getTimedActionQueue = function(p) return G.jobs[p.n] end }
    function G.mechanics(v, n) local ui = G.data[n or 0].mechanicsUI; ui.up, ui.vehicle = v ~= nil, v or ui.vehicle end -- 開保養視窗；不給車就是關掉，原版關掉後還記著是哪台
    function G.job(v, n) G.jobs[n or 0].queue = v and { { Type = "ISRepairEngine", vehicle = v } } or {} end -- 手上正在對哪台車做事
    function G.walk(...) G.jobs[0].queue = { { Type = "ISPathFindAction", goal = { ... } } } end -- 正走去哪：原版只寫在 goal 裡
    local Square = class("IsoGridSquare", { isCouldSee = function(s, n) return G.visible(s.x, s.y, n) end })
    env.getCell = function()
        return class("IsoCell", { getGridSquare = function(_, x, y) return Square{ x = math.floor(x), y = math.floor(y) } end,
            getVehicles = function() return class("Set", { iterator = function()
                local i = 0
                return { hasNext = function() return i < #G.cars end, next = function() i = i + 1; return G.cars[i] end }
            end })({}) end })({})
    end

    -- ------------------------------------------------------------ 畫面與介面
    env.UIFont = { Small = "small", Medium = "medium" }
    env.getTextManager = function() return class("TextManager", { getFontHeight = function() return G.font end })({}) end
    env.getCore = function() return class("Core", { getZoom = function() return G.zoom end, getKey = function(_, id) assert(id == "Main Menu"); return G.menuKey end })({}) end
    env.getPlayerScreenLeft = function(n) return n * 960 end
    env.getPlayerScreenTop = function() return 0 end
    env.isoToScreenX = function(n, x, y) return n * 960 + 480 + ((x - 100) - (y - 100)) * 64 / G.zoom end
    env.isoToScreenY = function(_, x, y, z) return 540 + ((x - 100) + (y - 100)) * 32 / G.zoom - z * 192 / G.zoom end
    env.getTexture = function(f)
        if f ~= "media/ui/emotes/back.png" then assert(io.open(ROOT:gsub("media/$", "") .. f, "rb"), "沒有這張圖：" .. f):close() end -- 這張是原版的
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

    -- 照原版 ISRadialMenu 與 ISVehicleMenu：加進畫面、收掉都要到下一次更新才算數
    local pads = {}
    env.JoypadState = { players = pads }
    env.setJoypadFocus = function(n, ui) if pads[n + 1] then pads[n + 1].focus = ui end end
    env.getPlayerRadialMenu = function(n)
        if G.players[n].dead then return nil end -- 人一死，原版就把他的介面整組收掉
        G.menus[n] = G.menus[n] or { slices = {}, visible = true, shown = false, added = false, isEmpty = function(s) return #s.slices == 0 end, clear = function(s) s.slices = {} end,
            isReallyVisible = function(s) return s.visible and s.shown end, undisplay = function(s) s.added = false; env.setJoypadFocus(n, nil) end, addToUIManager = function(s) s.added = true end,
            addSlice = function(s, t, icon, ...) assert(icon, "這一格沒有圖"); s.slices[#s.slices + 1] = { text = t, command = { ... } } end }
        return G.menus[n]
    end
    local Menu = {}
    env.ISVehicleMenu = Menu
    local function display(menu, p, name)
        menu:addSlice(name, "icon", function() G.acted = name end)
        menu:addToUIManager()
        env.setJoypadFocus(p.n, menu)
    end
    function Menu.showRadialMenuOutside(p)
        local menu = env.getPlayerRadialMenu(p.n)
        if menu:isReallyVisible() then menu:undisplay(); return end
        menu:clear()
        for _, v in ipairs(G.cars) do
            if math.abs(v.x - p.x) < 3 and math.abs(v.y - p.y) < 3 then display(menu, p, "Mechanics"); return end
        end
    end
    function Menu.showRadialMenu(p)
        if G.speed == 0 then return end
        if not p.vehicle then Menu.showRadialMenuOutside(p); return end
        local menu = env.getPlayerRadialMenu(p.n)
        menu:clear()
        if menu:isReallyVisible() then menu:undisplay(); return end
        display(menu, p, "Seats")
    end
    local function context()
        return { options = {}, addSubMenu = function(_, option, sub) option.sub = sub end, addOption = function(s, name, target, onSelect)
            assert(not name:find("\n"), "選單的一列只能一行：" .. name)
            s.options[#s.options + 1] = { name = name, target = target, onSelect = onSelect }
            return s.options[#s.options]
        end }
    end
    env.ISContextMenu = { getNew = function(_, parent) assert(parent.options); return context() end }
    function Menu.FillMenuOutsideVehicle(_, c, _, test)
        if not test then c:addOption("Mechanics", nil, nil) end
        return "原版的回傳值"
    end
    function Menu.onSleep(p, v)
        if v.speed >= 0.8 then return end
        if not G.data[p.n].vehicleSleepModal then G.data[p.n].vehicleSleepModal = newModal("Sleep?") end
    end

    -- 照原版 MainScreen 與 MainOptions。看得見的介面在打開時記下來藏起，關掉時只把還在的叫回來
    local screen, page = { optionsOption = {} }, {}
    env.KeybindId = { MAIN_MENU = "Main Menu" }
    env.MainOptions = { close = function(s) s.visible = false end }
    G.MainOptions = env.MainOptions
    G.main, screen.isVisible = screen, function() return G.menuOpen end
    screen.mainOptions = setmetatable(page, { __index = env.MainOptions })
    page.tabs = { activateView = function(_, name) G.tab = name end }
    env.MainScreen = { instance = screen, onMenuItemMouseDownMainMenu = function(item) -- 每次打開都從存好的值重填，改到一半的就沒了
        assert(item == screen.optionsOption and G.menuOpen)
        page.visible, G.tab, G.filled = true, "Display", (G.filled or 0) + 1
    end }
    env.ToggleEscapeMenu = function(key)
        if G.combo or not (key == G.menuKey and key ~= 0 or G.menuKey == 0 and key == 1) then return end
        if G.drag then G.drag = false; return end
        G.menuOpen = not G.menuOpen
        G.speed = G.menuOpen and 0 or 1
        for _, m in pairs(G.menus) do
            if G.menuOpen then
                m.caught = m:isReallyVisible()
                m.visible = m.visible and not m.caught
            elseif m.caught and m.shown then
                m.visible = true
            end
        end
        if not G.menuOpen and page.onReturnToGame then page:onReturnToGame() end
        local freed = false
        for i = 1, 4 do
            local d = pads[i]
            if d and G.menuOpen then
                d.saved = d.focus
            elseif d then
                d.focus = d.saved
                if d.inMainMenu and not freed then d.inMainMenu, freed = false, true end -- 原版只收回第一支
            end
        end
    end
    function G.screen() -- 玩家現在看到哪一頁
        return not G.menuOpen and "遊戲" or page.visible and "選項：" .. G.tab or "暫停選單"
    end
    function G.back() page:close() end -- 按同意或返回，最後都走這裡
    function G.usual() env.MainScreen.onMenuItemMouseDownMainMenu(screen.optionsOption) end -- 在暫停選單上點「選項」
    function G.esc() env.ToggleEscapeMenu(G.menuKey == 0 and 1 or G.menuKey) end

    env.HaloTextHelper = class("HaloTextHelper", { addBadText = function(p, s) G.halos[#G.halos + 1] = { p = p, text = s } end, addText = function(p, s) G.halos[#G.halos + 1] = { p = p, text = s } end })({})
    env.getSoundManager = function() return class("SoundManager", { playUISound = function(_, s) G.sounds[#G.sounds + 1] = s end })({}) end
    env.getTimestampMs = function() return G.now end
    env.getTextOrNull = function(k) return TEXT[k] end
    env.getText = function(k, a) return (assert((opt.text or {})[k] or TEXT[k], "沒有翻譯 key：" .. k):gsub("%%1", a or "")) end

    -- 照原版 PZAPI.ModOptions：說明是翻譯 key，綁鍵的名稱要先翻好
    env.Keyboard = { KEY_NONE = 0, KEY_ESCAPE = 1 }
    local options, rows = {}, 40 -- 前面還有別的 MOD 的選項
    local list = { getChildJoypadIndexY = function(_, e) return e.row end, restoreJoypadState = function(_, s) G.row = s.indexY end, setYScroll = function(_, y) G.scroll = y end }
    local function option(_, id, name, value, tip)
        assert(TEXT[name] and TEXT[tip], "設定頁少了翻譯：" .. id)
        rows = rows + 1
        local row = rows
        options[id] = { value = value, getValue = function(s) return s.value end, element = { row = row, parent = list, getY = function() return row * 40 end } }
        return options[id]
    end
    env.PZAPI = { ModOptions = { create = function(_, _, name)
        assert(TEXT[name])
        G.layout, G.limits = {}, {}
        local function put(s) G.layout[#G.layout + 1] = s end
        G.page = { addTickBox = function(s, id, ...) put(id); return option(s, id, ...) end,
            addSlider = function(s, id, name2, low, high, step, value)
                assert(low <= value and value <= high)
                put(id)
                G.limits[#G.limits + 1] = id .. " " .. low .. "-" .. high .. "/" .. step
                return option(s, id, name2, value, name2)
            end,
            addKeyBind = function(s, id, name2, value, tip) assert(not TEXT[name2], "綁鍵的名稱要先翻好"); put(id); return option(s, id, tip, value, tip) end,
            addTitle = function(_, name2) put("【" .. assert(TEXT[name2], "小標題少了翻譯") .. "】") end }
        return G.page
    end } }
    if opt.early then opt.early(env) end -- 比我們早載入的 MOD
    for id, v in pairs(opt.options or {}) do G.preset = G.preset or {}; G.preset[id] = v end

    -- ------------------------------------------------------------ 載入與操作
    local loaded = { ["ISUI/ISUIElement"] = true, ["Vehicles/ISUI/ISVehicleMenu"] = true, ["OptionScreens/MainOptions"] = true }
    env.require = function(name)
        if loaded[name] then return end
        loaded[name] = true
        assert(loadfile(ROOT .. "lua/client/" .. name .. ".lua", "t", env))()
    end
    for _, f in ipairs({ "Faults", "Icons", "Menus", "Options", "Watch" }) do env.require("MinidoracatCarCheck/" .. f) end -- 遊戲照字母順序載入
    for id, v in pairs(G.preset or {}) do assert(options[id], id).value = v end
    G.options, G.menu, G.toggle = options, Menu, env.MinidoracatCarCheck.toggle
    env.MinidoracatUI = opt.ui -- 沒有寫 require=，框架可能排在我們後面才載入
    fire("OnGameBoot")

    function G.frame() -- 一個畫面：先更新介面，再發事件；暫停時沒有 OnTick
        for _, m in pairs(G.menus) do m.shown = m.added end
        fire("OnTickEvenPaused")
        if G.speed > 0 then fire("OnTick") end
    end
    function G.run(ms) -- 跑幾毫秒，每 50 毫秒一個畫面
        for _ = 1, ms / 50 do
            G.now = G.now + 50
            if G.each then G.each() end
            G.frame()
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
    local function wheel(n) -- 現在畫面上的轉盤有哪些字，沒開著是空的
        local menu, out = env.getPlayerRadialMenu(n or 0), {}
        if not menu:isReallyVisible() then return "" end
        for i, s in ipairs(menu.slices) do out[i] = s.text end
        return table.concat(out, "|")
    end
    local function choose(menu, s) -- 原版先收掉轉盤才執行
        menu:undisplay()
        s.command[1](table.unpack(s.command, 2, 7))
    end
    function G.v(n) -- 按 V，回傳接著看到的轉盤
        env.ISVehicleMenu.showRadialMenu(G.players[n or 0])
        G.frame()
        return wheel(n)
    end
    function G.click(want, n) -- 用滑鼠點轉盤上的一格。同一個畫面裡，轉盤還沒真的收掉
        local menu = env.getPlayerRadialMenu(n or 0)
        assert(menu:isReallyVisible(), "轉盤沒開著")
        for _, s in ipairs(menu.slices) do
            if s.text:find(want, 1, true) == 1 then
                choose(menu, s)
                fire("OnTickEvenPaused")
                return menu
            end
        end
        error("選單上沒有：" .. want)
    end
    function G.pick(want, n) -- 點一格，回傳接著看到的轉盤
        G.click(want, n)
        G.frame()
        G.frame()
        return wheel(n)
    end
    function G.deep(want, n) -- 按 V、點進第二層、再點一格
        G.v(n)
        G.pick(text("Title"), n)
        return G.pick(want, n)
    end
    function G.pad(n) pads[(n or 0) + 1] = { inMainMenu = false }; return pads[(n or 0) + 1] end
    function G.flick(turn, n) -- 手把：搖桿推向 turn（0 是正上方，順時針一圈是 1）再放開方向鍵。原版同一刻會送兩次
        local menu = env.getPlayerRadialMenu(n or 0)
        for _ = 1, 2 do
            if pads[(n or 0) + 1].focus == menu then choose(menu, menu.slices[math.floor(turn * #menu.slices + 0.5) % #menu.slices + 1]) end
        end
        G.frame()
        G.frame()
        return wheel(n)
    end
    function G.right(v, test, n) -- 對車按右鍵，回傳看到的字、原版的回傳值
        local c, out = context(), {}
        local result = env.ISVehicleMenu.FillMenuOutsideVehicle(n or 0, c, v, test)
        for i, o in ipairs(c.options) do
            out[i] = o.name
            if o.sub then
                G.sub = o.sub.options
                for _, s in ipairs(G.sub) do out[i] = out[i] .. " > " .. s.name end
            end
        end
        return table.concat(out, "|"), result
    end
    function G.under(i) G.sub[i].onSelect(G.sub[i].target) end -- 點右鍵選單展開的第幾行；原版會先把整個選單藏起來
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
local TITLE, HIDE, SHOW, SET, BACK = text("Title"), text("hide"), text("show"), text("settings"), TEXT.UI_btn_back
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
same(icons(open("EngineDoor")), "hood", "引擎蓋開著")
same(icons(function(v) open("EngineDoor")(v); open("TrunkDoor")(v) end), "hood rear", "引擎蓋和後車廂都開著：兩張不同的圖")
same(icons(function(v) open("EngineDoor")(v); v.part.EngineDoor.item = false end), "", "引擎蓋被拆掉不標")
same(icons(function(v) open("EngineDoor")(v); v.part.EngineDoor.item, v.part.EngineDoor.itemType = false, false end), "hood", "本來就拆不下來的引擎蓋（沒有對應物品）開著要標")
same(icons(function(v) v.part.EngineDoor = nil end), "", "沒有引擎蓋的車：不出錯")
same(icons(function(v) v.part.EngineDoor.door = false end), "", "引擎蓋不是門的車：不出錯")
same(icons(function(v) open("EngineDoor")(v); v.part.EngineDoor.area = "沒寫" end), "", "引擎蓋沒寫位置的車（原版郵務車）：畫不出來，不出錯")
for _, name in ipairs({ "Base.CarNormalSmashedFront", "Base.CarNormalBurnt" }) do same(icons(open("EngineDoor"), { car = { name = name, doors = {} } }), "", "廢車的引擎蓋不標：" .. name) end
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
same(icons(open("EngineDoor"), { options = { doors = false } }), "hood", "關掉車門選項，引擎蓋照樣標")
same(icons(function(v) open("EngineDoor")(v); open("TrunkDoor")(v); open("DoorFrontRight")(v) end, { options = { hood = false } }), "open rear", "關掉引擎蓋選項：只少引擎蓋")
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
    same(G.see(), "", "走出範圍當下就不畫，不用等下一次看附近")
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

    G = scene(open("DoorFrontRight"), { options = { fade = 100 } })
    G.run(9000)
    same(G.alpha("open"), 1, "設成 100：看多久都是清楚的")
    G, v = scene(open("DoorFrontRight"), { options = { fade = 0 } })
    G.run(5200)
    check(G.alpha("open") > 0 and G.alpha("open") < 1, "設成 0：過了 5 秒慢慢消失，不是突然不見")
    G.run(2000)
    same(G.see(), "", "設成 0：最後整個消失")
    same(G.v(), "Mechanics|" .. TITLE, "設成 0、圖示消失了：V 選單那格還在，才找得到設定")
    G.v()
    v.part.WindowFrontRight.window.hp = 0
    G.run(300)
    same(G.see(), "broken", "設成 0、門的圖示消失後同一扇的窗破了：只標窗")
    local lone = scene(function(w) w.part.WindowFrontRight.window.hp = 0 end)
    lone.see()
    check(#G.polys == 2 and G.draws[1].y == lone.draws[1].y, "設成 0：窗的牌子補上空位、自己有尖角，不會浮在上面")
end

print("只提醒自己的車")
do
    local function strange(w, _, g) open("DoorFrontRight")(w); w.part.WindowRearRight.window.hp = 0; g.other = g.car({ x = 104 }) end
    same(icons(strange), "broken open", "（對照）預設：別人的車也標")
    local G, v, p = scene(strange, { options = { mine = true } })
    same(G.see(), "", "打開後，別人的車不標")
    same(G.v(), "Mechanics", "打開後，旁邊只有別人的車：V 選單不多加")
    G.v()
    p.bag.items = { { key = v.key } }
    G.run(300)
    same(G.see(), "broken open", "撿到那台車的鑰匙：開始標")
    v.lit(true)
    G.run(3500)
    same(G.see(), "broken lamp open", "自己的車亮著燈照樣標")
    G.keyChecks = 0
    G.run(150)
    same(G.keyChecks, 1, "看一次附近的車，只翻一遍背包找鑰匙")
    G, v, p = scene(strange, { options = { mine = true } })
    G.enter(p, v)
    G.run(300)
    G.leave(p)
    G.run(300)
    same(G.see(), "broken open", "坐過的車算自己的")
    G, v, p = scene(nil, { options = { mine = true } })
    open("DoorFrontRight")(v)
    G.run(2000)
    p.bag.items = { { key = v.key } }
    G.run(500)
    same(G.see(), "", "門才開 2.5 秒就拿到鑰匙：還是等滿 3 秒")
    G.run(800)
    same(G.see(), "open", "門開滿 3 秒就標，不從拿到鑰匙重新算")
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

print("引擎蓋：自己在弄的車先不提醒")
do
    -- 從現在起過多久才出現（每 50 毫秒看一次，最多 8 秒）
    local function wait(G, n)
        for t = 50, 8000, 50 do
            G.run(50)
            if G.see(n) == "hood" then return t end
        end
    end
    local function three(ms, label) check(ms and ms >= 2850 and ms <= 3300, label .. "（" .. tostring(ms) .. " 毫秒）") end
    local G, v = scene()
    open("EngineDoor")(v)
    three(wait(G), "沒在弄車，看著引擎蓋被打開：3 秒後標")
    same(G.alpha("hood"), 1, "出現時是清楚的")

    -- 原版的順序：動作掀開引擎蓋 → 開保養視窗 → 關視窗
    G, v = scene()
    G.job(v)
    open("EngineDoor")(v)
    G.run(4200)
    same(G.see(), "", "正在開引擎蓋、修引擎：不標")
    G.mechanics(v)
    G.job()
    G.run(60000)
    same(G.see(), "", "保養視窗開著 1 分鐘：不標")
    G.mechanics()
    three(wait(G), "關掉視窗、引擎蓋還開著：3 秒後標")
    G.run(7000)
    same(G.alpha("hood"), 0.4, "（對照）看久了變淡")
    G.job(v)
    G.run(300)
    same(G.see(), "", "又開始弄這台車：馬上收起來")
    G.job()
    three(wait(G), "弄完還開著：再等 3 秒")
    same(G.alpha("hood"), 1, "再出現時是清楚的")
    G.walk("VehicleArea", v, "Engine")
    G.run(300)
    same(G.see(), "", "正走去車頭要打開保養視窗：馬上收起來")
    G.job()
    three(wait(G), "走到一半不弄了：3 秒後標")
    G.walk("LocationF", 1, 2, 0)
    G.run(300)
    same(G.see(), "hood", "走去別的地方：照樣標")
    G.mechanics(v)
    G.run(300)
    same(G.see(), "", "再打開保養視窗：馬上收起來")
    v.part.EngineDoor.door.open = false
    G.mechanics()
    same(wait(G), nil, "關視窗時引擎蓋也蓋回去：不標")

    local other
    G, v = scene(open("EngineDoor"))
    other = G.car({ x = 140 })
    G.mechanics(other)
    G.job(other)
    G.run(300)
    same(G.see(), "hood", "在弄的是別台車：這台照樣標")
    G.jobs[0].queue = { {} }
    G.mechanics()
    G.run(300)
    same(G.see(), "hood", "手上的動作和車無關：照樣標")
    G, v = scene(function(w) open("EngineDoor")(w); open("DoorFrontRight")(w); open("TrunkDoor")(w) end)
    G.mechanics(v)
    G.run(300)
    same(G.see(), "open rear", "只有引擎蓋收起來，車門和後車廂照標")

    local p
    G, v, p = scene(function(w) open("EngineDoor")(w); open("DoorFrontRight")(w) end)
    G.mechanics(v)
    G.run(300)
    G.toggle(p)
    G.walk("LocationF", 1, 2, 0) -- 藏著時手上的動作和車無關：不出錯
    G.run(300)
    G.job()
    G.run(5000)
    G.mechanics()
    G.toggle(p)
    G.run(300)
    same(G.see(), "open", "藏著圖示修車，一關視窗就叫回來：開著的車門馬上標，引擎蓋還沒")
    local late
    for t = 350, 8000, 50 do
        G.run(50)
        if G.see() == "hood open" then late = t; break end
    end
    three(late, "藏著圖示修車，叫回來後引擎蓋照樣等 3 秒")

    G = scene(open("EngineDoor"), { options = { sound = true } })
    G.run(8000)
    check(G.see() == "hood" and #G.halos == 0 and #G.sounds == 0, "引擎蓋開著：只有圖示，不飄字、不響聲")

    G = boot({})
    v = G.car({})
    G.join(0)
    G.join(1)
    G.run(300)
    open("EngineDoor")(v)
    G.job(v, 1)
    three(wait(G), "隊友在弄這台車：自己的畫面照樣 3 秒後標")
    same(G.see(1), "", "隊友自己的畫面不標")

    G, v, p = scene(open("EngineDoor"), { options = { mine = true } })
    same(G.see(), "", "只提醒自己的車：別人的引擎蓋不標")
    p.bag.items = { { key = v.key } }
    G.run(300)
    same(G.see(), "hood", "只提醒自己的車：自己的照標")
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
    same(G.v(), "Mechanics|" .. TITLE, "站在車外按 V：多一格，寫 MOD 名稱")
    same(G.pick(TITLE), HIDE .. "\n" .. text("hide_until") .. "|" .. SET .. "|" .. BACK, "點那格：換成第二層三格，隱藏那格第二行寫下次下車會恢復")
    same(G.pick(BACK), "Mechanics|" .. TITLE, "返回：回到第一層")
    G.pick(TITLE)
    same(G.pick(HIDE), "", "點隱藏：選單收掉")
    G.run(300)
    same(G.see(), "", "圖示全部不見")
    same(G.halos[1].text, text("hidden"), "頭上寫已隱藏")
    same(G.v(), "Mechanics|" .. TITLE, "藏著時再按 V：那格還在")
    same(G.pick(TITLE), SHOW .. "|" .. SET .. "|" .. BACK, "藏著時的第二層：變成「顯示」")
    G.run(7000)
    G.pick(SHOW)
    G.run(300)
    same(G.alpha("open"), 1, "再打開：從清楚開始")
    same(G.halos[2].text, text("shown"), "頭上寫已顯示")
    G.run(8000)
    same(G.alpha("open"), 0.4, "看久了變淡")
    G.deep(HIDE)
    G.run(300)
    G.deep(SHOW)
    G.run(300)
    same(G.alpha("open"), 1, "變淡以後，藏起來馬上又打開：一樣從清楚開始")
    G.v()
    local slices = #G.menus[0].slices
    same(G.v(), "", "選單開著時再按一次 V 是關掉")
    same(#G.menus[0].slices, slices, "關掉時不會又多加一格")

    G.deep(HIDE)
    G.enter(p, v)
    G.run(300)
    same(G.see(), "", "隱藏後上車：還是藏著")
    same(G.v(), "Seats|" .. TITLE, "坐在車裡按 V：也有那格")
    same(G.pick(TITLE), SHOW .. "|" .. SET .. "|" .. BACK, "坐在車裡的第二層：可以叫回來")
    same(G.pick(BACK), "Seats|" .. TITLE, "坐在車裡按返回：回到第一層")
    G.v()
    v.part.WindowRearRight.window.hp = 0
    G.leave(p)
    G.run(300)
    same(G.see(), "broken open", "下車：自動恢復，隱藏前就開著的門和破窗馬上標")
    G.deep(HIDE)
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
        g.deep(HIDE)
        return g, w, q
    end
    G, v, p = scene(open("DoorFrontRight"), { options = { reopen = false } })
    G.v()
    same(G.pick(TITLE), HIDE .. "|" .. SET .. "|" .. BACK, "關掉自動恢復：不寫第二行")
    G.pick(HIDE)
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
    G.v()
    same(#G.menus[0].slices, 0, "附近沒有車、選單不會打開：不多加")
    G = hidden()
    G.speed = 0
    local n = #G.menus[0].slices
    G.v()
    same(#G.menus[0].slices, n, "遊戲暫停時選單不會打開：不多加")
    G, v, p = scene(open("DoorFrontRight"))
    G.v()
    G.pick(TITLE)
    p.x = 120
    same(G.pick(BACK), "", "開著第二層走遠了才按返回：沒有車可以打開，直接關掉")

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

print("對車按右鍵")
do
    local G, v, p = scene()
    local seen, result = G.right(v)
    check(seen == "Mechanics|" .. TITLE .. " > " .. HIDE .. " > " .. SET and result == "原版的回傳值", "都關好的車也有：多一行 MOD 名稱，展開是隱藏和設定，不動原版的回傳值")
    seen, result = G.right(v, true)
    check(seen == "" and result == "原版的回傳值", "原版只是先問有沒有選單可開：不多加")
    for _, name in ipairs({ "Base.CarNormalBurnt", "Base.CarNormalSmashedFront" }) do same(G.right(G.car({ name = name })), "Mechanics", "廢車不加：" .. name) end
    same(G.right(G.car({ name = "Base.Trailer", doors = {} })), "Mechanics|" .. TITLE .. " > " .. HIDE .. " > " .. SET, "拖車（沒有座位）照樣有")
    G, v, p = scene(open("DoorFrontRight"))
    p.y = 105.5 -- 離車遠，V 選單打不開
    G.run(300)
    check(G.see() == "open" and G.v() == "", "（對照）離車 5 格：看得到圖示，V 沒有選單")
    G.right(v)
    G.under(1)
    G.run(300)
    same(G.see(), "", "右鍵的隱藏：圖示不見")
    same(G.right(v), "Mechanics|" .. TITLE .. " > " .. SHOW .. " > " .. SET, "藏著時右鍵變成「顯示」")
    G.under(1)
    G.run(300)
    same(G.see(), "open", "右鍵的顯示：叫回來")
    G, v = scene(nil, { text = { UI_MinidoracatCarCheck_hide = "Tout\nmasquer" } })
    same(G.right(v), "Mechanics|" .. TITLE .. " > Tout masquer > " .. SET, "字裡有換行的語言：右鍵改成一行")
    G, v = boot({}), nil
    v = G.car({})
    G.join(0)
    G.join(1)
    G.right(v, false, 1)
    G.under(1)
    check(G.right(v, false, 0):find(HIDE, 1, true) and G.right(v, false, 1):find(SHOW, 1, true), "兩位玩家各藏各的")
end

print("從遊戲裡打開設定頁")
do
    local OPTIONS = "選項：Mods"
    local G, v
    local function ways(label, enter, setup) -- 進去看到哪一頁，三種離開方式都直接回遊戲、轉盤還叫得出來
        for _, leave in ipairs({ "back", "esc" }) do
            G, v = scene(open("DoorFrontRight"))
            if setup then setup(G) end
            enter()
            same(G.screen(), OPTIONS, label .. "：打開選項的模組頁")
            G[leave]()
            local after = G.screen()
            G.frame()
            check(after == "遊戲" and G.speed == 1 and G.v() == "Mechanics|" .. TITLE, label .. (leave == "back" and "，按同意或返回" or "，按 ESC") .. "：直接回遊戲，V 選單照樣叫得出來")
            G.v()
            G.esc()
            same(G.screen(), "暫停選單", label .. "：之後按 ESC 是平常的暫停選單")
        end
    end
    ways("V 選單", function() G.deep(SET) end)
    ways("右鍵選單", function() G.right(v); G.under(2) end)
    ways("手上正拿著要放的東西", function() G.deep(SET) end, function(g) g.drag = true end)
    ways("玩家清掉了暫停選單的鍵", function() G.deep(SET) end, function(g) g.menuKey = 0 end)
    ways("轉盤開著才按暫停", function() G.v(); G.speed = 0; G.pick(TITLE); G.pick(SET) end)
    for _, font in ipairs({ 19, 40 }) do
        G = scene(open("DoorFrontRight"), { font = font })
        G.deep(SET)
        local gap = (font + 6) / 10 -- 原版一列之間的空隙；第一項上面是 MOD 名稱（字高＋2 空隙）和小標題（字高＋6＋1 空隙）
        local name = G.options.doors.element.getY() - (2 * font + 6 + 3 * gap) + G.scroll
        check(name >= 0 and name <= font, "字高 " .. font .. "：我們的名稱捲到最上面（離頂端 " .. math.floor(name + 0.5) .. "）")
    end
    G = scene(open("DoorFrontRight"))
    G.esc()
    local paused = G.screen()
    G.esc()
    check(paused == "暫停選單" and G.screen() == "遊戲", "（對照）平常的 ESC 開、關")
    G.esc()
    G.usual()
    G.esc()
    G.esc()
    same(G.screen(), "選項：Display", "平常從 ESC 進選項，按 ESC 離開：照原版，下次按 ESC 還在選項頁")
    for _, leave in ipairs({ "back", "esc" }) do
        G = scene(open("DoorFrontRight"))
        G.esc()
        G.usual()
        G.back()
        same(G.screen(), "暫停選單", "平常從 ESC 進選項，按返回：照原版停在暫停選單")
        G.esc()
        G.deep(SET)
        G[leave]()
        G.esc()
        G.usual()
        G.back()
        same(G.screen(), "暫停選單", "用過我們的入口（" .. (leave == "back" and "按返回" or "按 ESC") .. "離開）之後，平常那條也照舊")
        G.esc()
    end
    -- 點下去到轉盤真的收掉，中間隔一個畫面
    G = scene(open("DoorFrontRight"))
    G.v()
    G.pick(TITLE)
    local waiting, taken = #G.events.OnTickEvenPaused, G.click(SET)
    taken:clear()
    taken:addSlice("別的選單", "icon", function() end)
    taken:addToUIManager()
    G.run(500)
    taken:undisplay()
    G.run(500)
    check(G.screen() == "遊戲" and #G.events.OnTickEvenPaused == waiting, "剛點設定，轉盤就被別的選單拿去用：關掉那個選單後，設定頁不會自己跳出來")
    for _, want in ipairs({ TITLE, SET, BACK }) do
        local p
        G, v, p = scene(open("DoorFrontRight"))
        G.v()
        if want ~= TITLE then G.pick(TITLE) end
        local wheel = G.click(want)
        p.dead = true
        G.run(500)
        check(not wheel.added and G.screen() == "遊戲", "剛點「" .. want .. "」人就死了：不再打開東西，也不出錯")
    end
    G = scene(open("DoorFrontRight"))
    G.v()
    G.pick(TITLE)
    G.click(SET)
    G.esc()
    G.run(500)
    same(G.screen(), "暫停選單", "剛點設定就按了 ESC：停在平常的暫停選單")
    -- 別的 MOD 也包了選項頁的關閉動作
    local ran = 0
    G = scene(open("DoorFrontRight"))
    local ourClose = G.MainOptions.close
    function G.MainOptions:close() ran = ran + 1; ourClose(self) end
    for _, leave in ipairs({ "back", "esc" }) do
        ran = 0
        G.deep(SET)
        G[leave]()
        check(ran == 1 and G.screen() == "遊戲", "比我們晚載入的 MOD 包了關閉動作：" .. (leave == "back" and "按返回" or "按 ESC") .. "離開也會跑到它")
    end
    G = scene(open("DoorFrontRight"), { early = function(env) function env.MainOptions:onReturnToGame() self:close() end end })
    G.deep(SET)
    G.esc()
    same(G.screen(), "遊戲", "比我們早載入的 MOD 自己先把選項頁關掉：照樣回到遊戲")
    G = scene(open("DoorFrontRight"))
    G.combo = true
    G.deep(SET)
    same(G.screen(), "遊戲", "暫停選單的鍵要配 Ctrl 之類：沒反應，也不出錯")
    G.combo = false
    G.esc()
    same(G.screen(), "暫停選單", "之後按 ESC 還是平常的暫停選單")
    G = scene(open("DoorFrontRight"))
    G.deep(SET)
    G.combo = true
    G.back()
    same(G.screen(), "暫停選單", "就在這頁把暫停選單的鍵改成要配 Ctrl 之類：按返回停在暫停選單")
    G.combo = false
    G.usual()
    G.back()
    same(G.screen(), "暫停選單", "再從那裡進選項、按返回：照原版停在暫停選單")
end

print("手把")
do
    local G, v, p = scene(open("DoorFrontRight"))
    local pad = G.pad()
    same(G.v(), "Mechanics|" .. TITLE, "（對照）第一層兩格：我們那格在正下方")
    check(G.flick(0.5) == HIDE .. "\n" .. text("hide_until") .. "|" .. SET .. "|" .. BACK and pad.focus == G.menus[0], "選我們那格：停在第二層，不會連第二層一起選掉")
    G.flick(0)
    G.run(300)
    same(G.see(), "", "再推向正上方放開：選到隱藏")
    G.v()
    G.flick(0.5)
    G.acted = nil
    check(G.flick(0.67) == "Mechanics|" .. TITLE and G.acted == nil, "返回：停在第一層，不會連第一層的動作一起做掉")
    G.flick(0.5)
    G.flick(0.33)
    check(G.screen() == "選項：Mods" and pad.inMainMenu and pad.focus == G.main, "設定：這支手把接手操作選單")
    same(G.row, G.options.doors.element.row, "游標停在我們的第一項，不是別的 MOD 的")
    G.back()
    check(G.screen() == "遊戲" and not pad.inMainMenu and pad.focus == nil, "離開後手把回到角色身上")
    G = boot({})
    v = G.car({})
    open("DoorFrontRight")(v)
    G.join(0)
    G.join(1)
    pad = G.pad(1)
    G.run(300)
    G.v(1)
    G.flick(0.5, 1)
    G.flick(0.33, 1)
    check(G.screen() == "選項：Mods" and pad.inMainMenu, "第二位玩家用手把打開設定：由他那支操作")
    G.back()
    G.right(v, false, 1)
    G.under(2)
    check(G.screen() == "選項：Mods" and pad.inMainMenu, "第二位玩家從右鍵選單打開設定：一樣由他那支操作")
    G.back()
    local other = G.pad(0)
    G.filled = 0
    for n = 0, 1 do G.v(n); G.pick(TITLE, n) end
    for n = 0, 1 do G.click(SET, n) end
    G.run(200)
    check(G.screen() == "選項：Mods" and G.filled == 1 and other.inMainMenu and not pad.inMainMenu, "兩個人同一刻選設定：只有先到的那支操作，後到的不會洗掉他改到一半的")
    G.back()
    check(G.screen() == "遊戲" and not other.inMainMenu and not pad.inMainMenu, "離開後兩支手把都回到角色身上")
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
        open("EngineDoor")(v)
        v.part.WindowFrontRight.window.hp = 0
        v.part.DoorRearLeft.item = false
        v.part.WindowRearRight.window.open = true
        v.lit(true)
    end
    local modal = bed()
    check(modal.text == "Sleep?" and modal.width == 250 and modal.height == 150, "都關好：視窗和原版一樣")
    modal = bed(messy)
    same(modal.text, table.concat({ "Sleep?", text("own", text("broken", "Window Front Right")), text("open", "Door Front Left"), text("missing", "Door Rear Left"), text("down", "Window Rear Right"),
        text("lamp") }, "\n"), "自己旁邊的排最前面，再列其他車門、車窗、車燈；後車廂和引擎蓋不列")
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
    modal = bed(function(v) open("EngineDoor")(v) end)
    check(modal.text == "Sleep?" and modal.width == 250 and modal.height == 150, "只有引擎蓋開著：不寫，視窗和原版一樣")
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
    G.deep(HIDE, 1)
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
    G.deep(SHOW, 1)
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
    G.deep(HIDE)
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
    local function sized(size, zoom)
        local g = scene(open("DoorFrontRight"), { options = { size = size } })
        g.zoom = zoom
        g.see()
        return g.draws[1].w
    end
    check(sized(150, 1) == 42 and sized(70, 1) == 18, "大小調成 150 是 42 像素，70 是 18 像素")
    check(sized(150, 2.5) > sized(100, 2.5), "鏡頭拉到最遠，調大還是有效")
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
    do -- 門和它的窗一起沒關好，車子轉一圈：第二張不能蓋住尖角；正上方不空時，挪去離別扇門最遠的一邊
        local g, w = scene(function(t)
            open("DoorFrontLeft")(t)
            open("TrunkDoor")(t)
            t.part.WindowFrontLeft.window.hp, t.part.WindowRearLeft.window.open = 0, true
        end)
        local hidden, moved, worse = 0, 0, 0
        for deg = 0, 355, 5 do
            w.hx, w.hy = math.cos(math.rad(deg)), math.sin(math.rad(deg))
            g.run(150)
            g.see()
            local at = {}
            for _, d in ipairs(g.draws) do at[d.icon] = { x = d.x + d.w / 2, y = d.y + d.h / 2 } end
            local a, b, half, tip = at.open, at.broken, g.draws[1].w / 2, nil
            for _, q in ipairs(g.polys) do -- 哪個尖角是這扇門的：底邊離牌子最近的那個
                if not tip or math.max(math.abs(q.x - a.x), math.abs(q.y - a.y)) < math.max(math.abs(tip.x - a.x), math.abs(tip.y - a.y)) then tip = q end
            end
            if math.abs(tip.tx - b.x) < half and math.abs(tip.ty - b.y) < half then hidden = hidden + 1 end
            local function room(x, y)
                local least = 9999
                for _, o in ipairs({ at.down, at.rear }) do least = math.min(least, math.max(math.abs(o.x - x), math.abs(o.y - y))) end
                return least
            end
            if b.y >= a.y - half then
                moved = moved + 1
                for _, s in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 } }) do
                    local x, y = a.x + s[1] * 30, a.y + s[2] * 30
                    local arrow = math.abs(tip.tx - x) < half and math.abs(tip.ty - y) < half or (tip.tx - a.x) * s[1] + (tip.ty - a.y) * s[2] > 0.75 * math.sqrt((tip.tx - a.x) ^ 2 + (tip.ty - a.y) ^ 2)
                    if not arrow and room(x, y) > room(b.x, b.y) + 2 then worse = worse + 1 end
                end
            end
        end
        same(hidden, 0, "門和窗的兩張牌：第二張不會蓋住尖角")
        check(moved > 0 and worse == 0, "正上方不空時，第二張挪去最空的一邊（" .. moved .. " 個角度挪開，" .. worse .. " 個旁邊還有更空的）")
    end
    local v
    G, v = scene(function(w) w.part.WindowFrontRight.window.hp = 0 end)
    open("DoorFrontRight")(v)
    G.run(1000)
    G.see()
    check(#G.draws == 1 and #G.polys == 2, "門剛打開、還在等：不佔窗的位置，窗的牌子自己有尖角")

    for _, side in ipairs({ { -1, "被車身擋住" }, { 1, "看得到" } }) do -- 車頭朝北是被擋住那側，朝南是看得到那側
        local function tip(id, hy) local g = scene(function(w) w.hy = hy; open(id)(w) end); g.see(); return math.floor(g.polys[1].tx), math.floor(g.polys[1].ty) end
        local hx, hy = tip("EngineDoor", side[1])
        local rx, ry = tip("TrunkDoor", -side[1])
        check(hx == rx and hy == ry, "引擎蓋在" .. side[2] .. "的那側：尖角和後車廂蓋一樣高")
    end
    -- 引擎不在車頭的 MOD 車：車尾（金龜車）、左右兩側（軍用卡車）。尖角要指到腳本寫的那一側，和車燈共用時也是
    for _, at in ipairs({ { "車尾", 0, -2.6, 0, -1 }, { "左側", 1.6, 0.4, 1, 0 }, { "右側", -1.6, 0.4, -1, 0 } }) do
        for _, deg in ipairs({ 10, 100, 190, 280 }) do
            local g = scene(function(w, p)
                w.hx, w.hy = math.cos(math.rad(deg)), math.sin(math.rad(deg))
                open("EngineDoor")(w)
                w.lit(true)
                p.bag.items = { { key = w.key } }
            end, { car = { name = "Base.Engine" .. at[1], areas = { Engine = { at[2], at[3], 0.6, 0.6 } } } })
            local w = g.cars[1]
            g.see()
            local tip, d = g.polys[1], g.draws[1]
            -- 車左＝車頭轉 90 度；往那一側走，畫面上該往哪邊
            local ex, ey = at[4] * w.hy + at[5] * w.hx, -at[4] * w.hx + at[5] * w.hy
            local right = (ex - ey) * 64
            check(#g.draws == 2 and #g.polys == 2 and d.icon == "hood" and (tip.tx - 480) * right > 0, "引擎在" .. at[1] .. "、車頭朝 " .. deg .. " 度：尖角指到那一側，車燈共用同一個尖角")
        end
    end
    G = scene(function(w, p) open("EngineDoor")(w); w.lit(true); p.bag.items = { { key = w.key } } end)
    G.see()
    do
        local a, b = G.draws[1], G.draws[2]
        check(#G.draws == 2 and #G.polys == 2 and a.icon == "hood" and b.icon == "lamp" and math.abs(a.x - b.x) <= 1 and a.y - b.y >= a.h, "引擎蓋開著、車燈也亮著：車燈的牌疊在引擎蓋正上方，共用一個尖角")
    end

    -- 車停得正時看不出來：斜停、車小、鏡頭拉遠，幾扇門在畫面上會擠在一起
    local function covered(change, wide, want, label, car)
        local g, w = scene(change, { car = car or { name = "Base.Slant" } })
        local worst, odd = { [1] = 0, [1.5] = 0, [2] = 0, [2.5] = 0 }, 0
        for deg = 0, 355, 5 do
            w.hx, w.hy = math.cos(math.rad(deg)), math.sin(math.rad(deg))
            for zoom, was in pairs(worst) do
                g.zoom = zoom
                g.run(150)
                if g.see() ~= want then odd = odd + 1 end
                for i = 1, #g.draws do for j = i + 1, #g.draws do
                    local p, q = g.draws[i], g.draws[j]
                    was = math.max(was, math.max(0, p.w - math.abs(p.x - q.x)) * math.max(0, p.h - math.abs(p.y - q.y)) / (p.w * p.h))
                end end
                worst[zoom] = was
            end
        end
        same(odd, 0, label .. "：每個角度、每種遠近都是 " .. want)
        check(worst[1] == 0 and math.max(worst[1.5], worst[2], worst[2.5]) <= wide,
            label .. string.format("（最多被蓋住：鏡頭 1 倍 %.0f%%、1.5 倍 %.0f%%、2 倍 %.0f%%、2.5 倍 %.0f%%）", worst[1] * 100, worst[1.5] * 100, worst[2] * 100, worst[2.5] * 100))
    end
    covered(function(w)
        for _, id in ipairs({ "DoorFrontLeft", "DoorRearLeft", "TrunkDoor", "EngineDoor" }) do open(id)(w) end
        w.part.WindowFrontLeft.window.hp = 0
    end, 0.25, "broken hood open open rear", "斜停，左側三處加後車廂、引擎蓋")
    local function lit(w, p) w.lit(true); p.bag.items = { { key = w.key } } end
    covered(function(w, p)
        for _, id in ipairs({ "DoorFrontLeft", "DoorFrontRight", "DoorRearLeft", "DoorRearRight", "TrunkDoor", "EngineDoor" }) do open(id)(w) end
        for _, id in ipairs({ "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight" }) do w.part[id].window.hp = 0 end
        lit(w, p)
    end, 0.5, "broken broken broken broken hood lamp open open open open rear", "斜停，十一處全都沒關好（含引擎蓋、車燈）")
    covered(function(w, p)
        for _, id in ipairs({ "DoorFrontLeft", "DoorFrontRight", "TrunkDoor", "EngineDoor" }) do open(id)(w) end
        for _, id in ipairs({ "WindowFrontLeft", "WindowFrontRight", "WindowRearLeft", "WindowRearRight" }) do w.part[id].window.hp = 0 end
        lit(w, p)
    end, 0.6, "broken broken broken broken hood lamp open open rear", "斜停，越野車的側窗也全破、引擎蓋開著、車燈亮著", OFFROAD) -- 2.5 倍要玩家自己到選項勾才有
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

print("設定頁的排列")
do
    local G = boot({})
    same(table.concat(G.layout, " "), "【" .. text("part_remind") .. "】 doors hood windows mine lights sound sleep 【" .. text("part_look") .. "】 range size fade 【" .. text("part_hide") .. "】 reopen key", "三段小標題、十二項")
    same(table.concat(G.limits, "、"), "range 3-12/1、size 70-150/10、fade 0-100/10", "滑桿能調的範圍和指南寫的一樣")
end

print("設定備份")
do
    local kept
    local function frame(rev) return { v1 = { API_MAJOR = 1, CAPABILITIES = { modOptionsBackup = rev }, ModOptionsBackup = rev and { protect = function(page) kept = page end } } } end
    local G = boot({ ui = frame(true) })
    check(kept ~= nil and kept == G.page, "有裝家族 UI 框架：請它備份我們的設定頁")
    kept = nil
    boot({ ui = frame(nil) })
    same(kept, nil, "框架版本太舊、沒有備份功能：不出錯")
end

print()
if failures > 0 then
    print(failures .. " 項失敗")
    os.exit(1)
end
print("全部通過")
