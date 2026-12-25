-- 圖示：每扇門在世界上的位置、牌子怎麼畫、每位玩家一層跟著世界走的畫布
require "ISUI/ISUIElement"
require "MinidoracatCarCheck/Options"
local M = MinidoracatCarCheck

local LEVEL = 2.44949 -- 一層樓幾公尺（BaseVehicle.getWorldPos 的換算）
local CLEAR, FADE, DIM = 5000, 1000, 0.4 -- 清楚幾毫秒、花幾毫秒變淡、淡到幾成

-- 窗是圓牌、其他是方牌，不靠顏色也分得出來。顏色和 scripts/make_icons.py 的底色相同
local DARK, RED, YELLOW, BLUE = { 0.09, 0.08, 0.07 }, { 0.91, 0.24, 0.11 }, { 1, 0.78, 0.12 }, { 0.12, 0.4, 0.86 }
local STYLE = {
    open = { icon = "open", color = RED },
    missing = { icon = "open", color = RED },
    down = { icon = "down", color = YELLOW, round = true },
    broken = { icon = "broken", color = YELLOW, round = true },
    rear = { icon = "rear", color = YELLOW },
    lamp = { icon = "lamp", color = BLUE },
}

function M.texture(name) return getTexture("media/ui/MinidoracatCarCheck/" .. name .. ".png") end

local buf = Vector3f.new()
local function world(v, x, y)
    v:getWorldPos(x, 0, y, buf)
    return buf:x(), buf:y()
end

-- 車身多高：有些 MOD 車的主尺寸只寫底盤，駕駛室和貨廂另外寫成碰撞方塊，要全部算進來（斜放的方塊不算）
local heights = {}
local function height(v)
    local name = v:getScriptName()
    if heights[name] then return heights[name] end
    local script = v:getScript()
    local tall, lo, hi = script:getExtents():y(), 99, 0
    for i = 0, script:getPhysicsShapeCount() - 1 do
        local s = script:getPhysicsShape(i)
        local r = s:getRotate()
        if s:getTypeString() == "box" and r:x() == 0 and r:y() == 0 and r:z() == 0 then
            local y, h = s:getOffset():y(), s:getExtents():y() / 2
            lo, hi = math.min(lo, y - h), math.max(hi, y + h)
        end
    end
    heights[name] = math.max(tall, hi - lo)
    return heights[name]
end

-- 一處沒關好的地方：門在哪（x、y，量距離用）、尖角指哪（tx、ty、tz）、往螢幕哪個方向指（dx、dy）
function M.place(v, f)
    local area = v:getScript():getAreaById(f.part:getArea())
    if not area then return nil end
    local x, y, w, h = area:getX(), area:getY(), area:getW() / 2, area:getH() / 2 -- x 正＝車左，y＝車頭方向
    local ox, oy = 0, 0 -- 哪邊是車外
    if math.abs(x) > w then ox = x > 0 and 1 or -1 else oy = y > 0 and 1 or -1 end
    local mx, my = world(v, x - ox * w, y - oy * h) -- 上下車區貼著車身的那條邊，就是門的下緣
    local nx, ny = world(v, x - ox * w + ox, y - oy * h + oy)
    nx, ny = nx - mx, ny - my -- 朝車外的單位向量
    local m = { kind = f.kind, part = f.part:getId(), x = mx, y = my, tx = mx, ty = my, dx = 0, dy = 1 }
    local up, top = 0.45, 0.95 -- 門把、車頂在車高的幾成
    if m.part == "TrunkDoor" then
        top = 0.65 -- 後車廂蓋與引擎蓋比車頂低
    elseif f.kind == "lamp" then
        up, top = 0.3, 0.55
    elseif f.part:getWindow() then
        up = 0.7 -- 沒有門的側窗：原版把它的位置寫在後輪旁，要指高一點才指到玻璃
    end
    if nx + ny < 0 then -- 背對鏡頭、被車身擋住：牌子放在自己的車頂，尖角朝那一側伸出去，才不會看成隔壁車的
        local sx, sy = nx - ny, (nx + ny) / 2
        local len = math.sqrt(sx * sx + sy * sy)
        m.far, up, m.dx, m.dy = true, top, sx / len, sy / len
        m.tx, m.ty = mx - nx * 0.4, my - ny * 0.4
    end
    m.tz = v:getZ() + (0.2 + up * height(v)) / LEVEL
    return m
end

-- 尖角：從離牌子中心 from 的地方，往 (dx, dy) 方向收成離中心 to 的一點
local function wedge(cx, cy, dx, dy, from, to, w, c, a)
    local px, py, tx, ty = cx + dx * from, cy + dy * from, cx + dx * to, cy + dy * to
    getRenderer():renderPoly(px - dy * w, py + dx * w, px + dy * w, py - dx * w, tx, ty, tx, ty, c[1], c[2], c[3], a)
end

local function draw(layer, m, a, half, left, top)
    local n, style, dx, dy = layer.playerNum, STYLE[m.kind], m.dx, m.dy
    local k, long, wide = half / 14, 9, 9
    if m.far then long, wide = 17, 12 end
    local box = half / math.max(math.abs(dx), math.abs(dy)) -- 方牌的中心沿尖角方向到邊
    local edge = style.round and half or box
    local reach = edge + long * k -- 尖角的尖到牌子中心
    local under, b = 0, m.below -- 同一個位置已經有幾張牌子（門的）：這張疊在它們後面，共用一個尖角
    while b do
        if b.from <= M.clock then under = under + 1 end
        b = b.below
    end
    local stacked = under > 0
    if stacked then reach = box * (1 + 2 * under) + (long + 2 * under) * k end
    local cx = math.floor(isoToScreenX(n, m.tx, m.ty, m.tz) - left - dx * reach + 0.5) -- 整個畫面的座標換成自己那一格的
    local cy = math.floor(isoToScreenY(n, m.tx, m.ty, m.tz) - top - dy * reach + 0.5)
    if not stacked then wedge(cx, cy, dx, dy, edge - 3 * k, edge + long * k, wide * k, DARK, a) end
    style.texture = style.texture or M.texture(style.icon)
    layer:drawTextureScaled(style.texture, cx - half, cy - half, half * 2, half * 2, a, 1, 1, 1)
    if not stacked then wedge(cx, cy, dx, dy, edge - 3 * k, edge + (long - 4.5) * k, (wide - 3.5) * k, style.color, a) end
end

local Layer = ISUIElement:derive("MinidoracatCarCheckLayer")

function Layer:render()
    if #self.marks == 0 then return end
    local n = self.playerNum
    local p, range = getSpecificPlayer(n), M.option("range")
    -- 牌子寬度的一半：跟著字級放大；鏡頭拉遠時跟著縮，相鄰兩扇門才不會疊在一起
    local half = math.max(14, getTextManager():getFontHeight(UIFont.Small) * 0.74)
    half = math.max(9, math.floor(half / math.max(1, getCore():getZoom(n))))
    local left, top = getPlayerScreenLeft(n), getPlayerScreenTop(n)
    for _, m in ipairs(self.marks) do
        local dx, dy, age = m.x - p:getX(), m.y - p:getY(), M.clock - m.from
        local near = range - math.sqrt(dx * dx + dy * dy) -- 最後一格的距離淡出
        if near > 0 and age >= 0 then
            local a = math.min(1, near) * math.max(DIM, math.min(1, 1 - (age - CLEAR) / FADE * (1 - DIM)))
            draw(self, m, a, half, left, top)
        end
    end
end

-- 每位玩家一層；marks 由 Watch.lua 換
local layers = {}
function M.layer(n)
    if layers[n] then return layers[n] end
    local o = Layer:new(0, 0, 0, 0)
    o.playerNum, o.marks = n, {}
    o:initialise()
    o:addToUIManager()
    o:setFollowGameWorld(true) -- 每個遊戲畫面都畫，不跟著介面的更新率慢半拍
    o:setRenderThisPlayerOnly(n)
    o:backMost()
    layers[n] = o
    return o
end
