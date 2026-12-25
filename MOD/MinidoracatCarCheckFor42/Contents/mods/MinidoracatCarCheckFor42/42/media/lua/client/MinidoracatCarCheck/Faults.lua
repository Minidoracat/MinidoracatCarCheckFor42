-- 一台車哪裡沒關好、車燈是不是忘了關。只讀車，不管是誰的、要不要畫
require "MinidoracatCarCheck/Options"
local M = MinidoracatCarCheck

-- 座位旁以外的門（後車廂、貨廂、側門）。MOD 車各取各的名字，所以收名字有 Door 或 Hatch 的；
-- 引擎蓋不算，有 Armor 的也不算（有些車拿「門」來做可拆的裝甲片）。每種車只找一次
local cargo = {}
local function cargoDoors(v)
    local name = v:getScriptName()
    if cargo[name] then return cargo[name] end
    local out, skip = {}, { EngineDoor = true }
    for seat = 0, v:getMaxPassengers() - 1 do
        local part = v:getPassengerDoor(seat)
        if part then skip[part:getId()] = true end
    end
    for i = 0, v:getPartCount() - 1 do
        local part = v:getPartByIndex(i)
        local id = part:getId()
        if part:getDoor() and not skip[id] and (id:find("Door") or id:find("Hatch")) and not id:find("Armor") then
            out[#out + 1] = id
        end
    end
    cargo[name] = out
    return out
end

-- 沒關好的地方 { { part = 哪扇門, kind = 哪一種 }, ... }。門和窗分開列：門開著時，它的窗也可能是破的
-- open 門開著、missing 整扇不見、down 窗沒搖上、broken 窗沒有玻璃、rear 後車廂或貨廂的門開著
function M.faults(v)
    local out, seen = {}, {}
    local function add(part, kind) out[#out + 1] = { part = part, kind = kind } end
    for seat = 0, v:getMaxPassengers() - 1 do
        local part = v:getPassengerDoor(seat)
        local id = part and part:getId()
        if part and part:getDoor() and not seen[id] then -- 兩個座位可以共用一扇門
            seen[id] = true
            if part:isInventoryItemUninstalled() then
                add(part, "missing")
            else
                if part:getDoor():isOpen() then add(part, "open") end
                local glass = part:getChildWindow()
                local w = glass and glass:getWindow()
                if w and not w:isHittable() then -- 擋不住殭屍（AttackVehicleState.java:203-239 用同一個判斷）
                    -- 搖下後才拆掉的窗，引擎仍記成開著
                    local there = not w:isDestroyed() and not glass:isInventoryItemUninstalled()
                    add(part, there and "down" or "broken")
                end
            end
        end
    end
    for _, id in ipairs(cargoDoors(v)) do -- 碰不到座位，只是沒關
        local part = v:getPartById(id)
        if part:getInventoryItem() and part:getDoor():isOpen() then add(part, "rear") end
    end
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
