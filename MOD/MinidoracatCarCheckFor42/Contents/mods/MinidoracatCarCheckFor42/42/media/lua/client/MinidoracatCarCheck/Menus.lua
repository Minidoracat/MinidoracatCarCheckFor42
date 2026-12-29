-- 接到原版的地方：車輛環狀選單（V）多一格、對車按右鍵多一行、快捷鍵、睡在車上前的確認視窗
require "Vehicles/ISUI/ISVehicleMenu"
require "MinidoracatCarCheck/Watch"
local M = MinidoracatCarCheck

-- 點了轉盤的一格，等原版真的把它收掉（下一次更新）才做下一步。
-- 太早的話，原版以為它還開著；手把放開方向鍵時同一刻還會送兩次，會連下一層一起選掉。
-- 等的時候轉盤被別的選單拿去用，或人死了，就不做
local function after(menu, fn, p)
    local slices = menu.slices
    local function run()
        local same = menu.slices == slices
        if same and menu:isReallyVisible() then return end
        Events.OnTickEvenPaused.Remove(run)
        if same and not p:isDead() then fn(p) end
    end
    Events.OnTickEvenPaused.Add(run)
end

-- 第二層：同一個轉盤換上三格再打開，和原版的表情轉盤同一種做法
local function second(p)
    local n = p:getPlayerNum()
    local menu = getPlayerRadialMenu(n)
    menu:clear()
    if M.hiding(n) then
        menu:addSlice(M.text("show"), M.texture("show"), M.toggle, p)
    else
        local text = M.text("hide")
        if M.option("reopen") then text = text .. "\n" .. M.text("hide_until") end
        menu:addSlice(text, M.texture("hide"), M.toggle, p)
    end
    menu:addSlice(M.text("settings"), M.texture("settings"), after, menu, M.openSettings, p)
    menu:addSlice(getText("UI_btn_back"), getTexture("media/ui/emotes/back.png"), after, menu, ISVehicleMenu.showRadialMenu, p)
    menu:addToUIManager()
    if JoypadState.players[n + 1] then
        setJoypadFocus(n, menu)
        p:setJoypadIgnoreAimUntilCentered(true)
    end
end

-- 站在車外按 V 也從這裡進去，再轉去車外那一個，所以只包這個，免得多加一格
local showRadialMenu = ISVehicleMenu.showRadialMenu
function ISVehicleMenu.showRadialMenu(playerObj)
    local n = playerObj:getPlayerNum()
    local menu = getPlayerRadialMenu(n)
    local before = menu.slices
    showRadialMenu(playerObj)
    -- 真的打開時，原版會換一張新清單再填。剛打開的當下 isReallyVisible() 還是 false，不能拿來判斷
    if menu.slices == before or menu:isEmpty() then return end
    if M.hiding(n) or M.showing(n) then menu:addSlice(M.text("Title"), M.texture("show"), after, menu, second, playerObj) end
end

-- 對車按右鍵：每台車多一行，展開是隱藏（或恢復）和設定。廢車除外，和原版同一個判斷
local fillOutside = ISVehicleMenu.FillMenuOutsideVehicle
function ISVehicleMenu.FillMenuOutsideVehicle(n, context, vehicle, test)
    local result = fillOutside(n, context, vehicle, test)
    local name = vehicle:getScript():getName()
    if test or string.match(name, "Burnt") or string.match(name, "Smashed") then return result end
    local text = string.gsub(M.text(M.hiding(n) and "show" or "hide"), "\n", " ") -- 選單的一列只能一行，有些語言的字含換行
    local p, sub = getSpecificPlayer(n), ISContextMenu:getNew(context)
    sub:addOption(text, p, M.toggle)
    sub:addOption(M.text("settings"), p, M.openSettings)
    context:addSubMenu(context:addOption(M.text("Title"), nil, nil), sub)
    return result
end

Events.OnKeyPressed.Add(function(key)
    if key == Keyboard.KEY_NONE or key ~= M.option("key") then return end
    local p = getSpecificPlayer(0)
    if not p or p:isDead() or isGamePaused() or MainScreen.instance:isVisible() then return end -- 多人開 ESC 選單不會暫停
    M.toggle(p)
end)

-- 睡前要多寫的幾行：自己旁邊那扇排最前面並講後果，後車廂和引擎蓋碰不到座位不列。都關好了回 nil
local WINDOW = { down = true, broken = true }
local function describe(v, seat)
    local own, first, lines = v:getPassengerDoor(seat), 0, {}
    for _, f in ipairs(M.faults(v)) do
        if f.kind ~= "rear" and f.kind ~= "hood" then
            local id = (WINDOW[f.kind] and f.part:getChildWindow() or f.part):getId()
            local text = M.text(f.kind, getTextOrNull("IGUI_VehiclePart" .. id) or id)
            if f.part == own then
                first = first + 1
                table.insert(lines, first, M.text("own", text))
            else
                lines[#lines + 1] = text
            end
        end
    end
    if M.lamp(v) then lines[#lines + 1] = M.text("lamp") end
    return #lines > 0 and table.concat(lines, "\n") or nil
end

-- 原版只在建立視窗時照文字算大小，加了字要重算。按鈕的上下位置由原版的下緣錨點移，左右要自己移
local function extend(modal, extra)
    local oldW, oldH = modal.width, modal.height
    modal.text = modal.text .. "\n" .. extra
    local w, h = ISModalDialog.CalcSize(oldW - 20, oldH, modal.text)
    w = w + 20 -- CalcSize 左右各只留 5，字會貼著框
    h = h + math.max(0, modal.yes.height - 25) -- CalcSize 當按鈕高 25，字級大時不只
    local x, y, shift = modal.x - (w - oldW) / 2, modal.y - (h - oldH) / 2, (w - oldW) / 2
    modal:setWidth(w)
    modal:setHeight(h)
    modal:setX(x)
    modal:setY(y)
    modal.yes:setX(modal.yes.x + shift)
    modal.no:setX(modal.no.x + shift)
end

local onSleep = ISVehicleMenu.onSleep
function ISVehicleMenu.onSleep(playerObj, vehicle)
    local data = getPlayerData(playerObj:getPlayerNum())
    local before = data.vehicleSleepModal
    onSleep(playerObj, vehicle)
    local modal = data.vehicleSleepModal
    if not modal or modal == before or not M.option("sleep") then return end -- 車在動，或視窗早就開著
    local extra = describe(vehicle, vehicle:getSeat(playerObj))
    if extra then extend(modal, extra) end
end
