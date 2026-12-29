-- 一台車哪裡沒關好、車燈是不是忘了關。只讀車，不管是誰的、要不要畫
require "MinidoracatCarCheck/Options"
local M = MinidoracatCarCheck

-- 座位旁的門和它的窗以外還要看的零件，每種車只找一次
-- cargo 後車廂、貨廂、側門。MOD 車各取各的名字，所以收名字有 Door 或 Hatch 的；引擎蓋另外看，
--       有 Armor 的不算（有些車拿「門」來做可拆的裝甲片）
-- glass 沒有裝在座位門上的側窗（原版 SmallCar、OffRoad 的後側窗）。擋風玻璃不算；撞爛的廢車沒有座位，窗全是破的，也不算；
--       沒寫位置的不是真的窗（有些戰車 MOD 拿「窗」做砲塔、履帶的動畫）
local others = {}
local function otherParts(v)
    local name, seats = v:getScriptName(), v:getMaxPassengers()
    if others[name] then return others[name] end
    local out, done = { cargo = {}, glass = {} }, { EngineDoor = true }
    for seat = 0, seats - 1 do
        local part = v:getPassengerDoor(seat)
        if part then done[part:getId()] = true end
    end
    for i = 0, v:getPartCount() - 1 do
        local part = v:getPartByIndex(i)
        local id, parent = part:getId(), part:getParent()
        if part:getDoor() and not done[id] and (id:find("Door") or id:find("Hatch")) and not id:find("Armor") then
            table.insert(out.cargo, id)
        elseif part:getWindow() and seats > 0 and v:getScript():getAreaById(part:getArea()) and not id:find("Windshield") and not (parent and done[parent:getId()]) then
            table.insert(out.glass, id)
        end
    end
    others[name] = out
    return out
end

-- 沒關好的地方 { { part = 哪個零件, kind = 哪一種 }, ... }。門和窗分開列：門開著時，它的窗也可能是破的。
-- 門上的窗回的是門，沒有門的側窗回窗自己
-- open 門開著、missing 整扇不見、down 窗沒搖上、broken 窗沒有玻璃、rear 後車廂或貨廂的門開著、hood 引擎蓋開著
function M.faults(v)
    local out, seen = {}, {}
    local function add(part, kind) out[#out + 1] = { part = part, kind = kind } end
    local function addGlass(glass, on)
        local w = glass and glass:getWindow()
        if w and not w:isHittable() then -- 擋不住殭屍（AttackVehicleState.java:203-239 用同一個判斷）
            -- 搖下後才拆掉的窗，引擎仍記成開著
            local there = not w:isDestroyed() and not glass:isInventoryItemUninstalled()
            add(on, there and "down" or "broken")
        end
    end
    for seat = 0, v:getMaxPassengers() - 1 do
        local part = v:getPassengerDoor(seat)
        local id = part and part:getId()
        if part and part:getDoor() and not seen[id] then -- 兩個座位可以共用一扇門
            seen[id] = true
            if part:isInventoryItemUninstalled() then
                add(part, "missing")
            else
                if part:getDoor():isOpen() then add(part, "open") end
                addGlass(part:getChildWindow(), part)
            end
        end
    end
    local other = otherParts(v)
    for _, id in ipairs(other.glass) do
        local part = v:getPartById(id)
        addGlass(part, part)
    end
    for _, id in ipairs(other.cargo) do -- 碰不到座位，只是沒關
        local part = v:getPartById(id)
        if part:getDoor():isOpen() and not part:isInventoryItemUninstalled() then add(part, "rear") end
    end
    local hood = v:getPartById("EngineDoor") -- MOD 車也都叫這個名字。撞爛的廢車開不走也修不了，不算
    if hood and hood:getDoor() and hood:getDoor():isOpen() and not hood:isInventoryItemUninstalled() and not v:isBurntOrSmashed() then add(hood, "hood") end
    return out
end

-- 車燈忘了關就回車頭的燈（圖示放那裡）。引擎開著在充電、防盜警報自己在閃都不算。
-- 只看開關不夠：劇情生成的車只設了開關，燈泡不亮也不耗電
function M.lamp(v)
    if not v:getHeadlightsOn() or v:isEngineRunning() or v:isAlarmActive() then return nil end
    for i = 0, v:getLightCount() - 1 do
        local part = v:getLightByIndex(i)
        if part:getId():find("Headlight") and part:getLight():getActive() then
            return v:getPartById("HeadlightLeft") or v:getPartById("HeadlightRight") or part
        end
    end
    return nil
end
