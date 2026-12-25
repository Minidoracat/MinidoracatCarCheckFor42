-- 全域表與設定頁（選項 › 模組）。都是玩家自己的偏好，按套用就生效，不用重開遊戲
MinidoracatCarCheck = {}
local M = MinidoracatCarCheck

local PRE = "UI_MinidoracatCarCheck_"
local page = PZAPI.ModOptions:create("MinidoracatCarCheck", PRE .. "Title")
local options = {}

local function tick(id, value)
    options[id] = page:addTickBox(id, PRE .. id, value, PRE .. id .. "_tooltip")
end

tick("doors", true)
tick("windows", true)
tick("lights", true)
tick("sound", false)
tick("sleep", true)
options.range = page:addSlider("range", PRE .. "range", 3, 12, 1, 6)
tick("reopen", true)
-- 名稱要先翻好：綁鍵視窗拿它認是哪個動作，給翻譯 key 會綁不上
options.key = page:addKeyBind("key", getText(PRE .. "key"), Keyboard.KEY_NONE, PRE .. "key_tooltip")

function M.option(id) return options[id]:getValue() end
function M.text(id, ...) return getText(PRE .. id, ...) end
