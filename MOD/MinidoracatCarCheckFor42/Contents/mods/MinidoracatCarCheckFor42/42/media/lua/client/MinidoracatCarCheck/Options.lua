-- 全域表、設定頁（選項 › 模組）、從遊戲裡直接打開設定頁。都是玩家自己的偏好，按套用就生效，不用重開遊戲
require "OptionScreens/MainOptions"
MinidoracatCarCheck = {}
local M = MinidoracatCarCheck

local PRE = "UI_MinidoracatCarCheck_"
local page = PZAPI.ModOptions:create("MinidoracatCarCheck", PRE .. "Title")
local options = {}

local function tick(id, value)
    options[id] = page:addTickBox(id, PRE .. id, value, PRE .. id .. "_tooltip")
end
local function slide(id, least, most, step, value) -- 原版的滑桿不會顯示滑鼠提示，名稱要自己說清楚
    options[id] = page:addSlider(id, PRE .. id, least, most, step, value)
end

page:addTitle(PRE .. "part_remind")
tick("doors", true)
tick("windows", true)
tick("mine", false)
tick("lights", true)
tick("sound", false)
tick("sleep", true)
page:addTitle(PRE .. "part_look")
slide("range", 3, 12, 1, 6)
slide("size", 70, 150, 10, 100)
slide("fade", 0, 100, 10, 40)
page:addTitle(PRE .. "part_hide")
tick("reopen", true)
-- 名稱要先翻好：綁鍵視窗拿它認是哪個動作，給翻譯 key 會綁不上
options.key = page:addKeyBind("key", getText(PRE .. "key"), Keyboard.KEY_NONE, PRE .. "key_tooltip")

function M.option(id) return options[id]:getValue() end
function M.text(id, ...) return getText(PRE .. id, ...) end

-- 有裝家族 UI 框架就請它備份設定：主選單沒有任何 MOD 建選項時按「套用」，原版會把所有 MOD 的設定清空
Events.OnGameBoot.Add(function()
    local UI = MinidoracatUI and MinidoracatUI.v1
    if UI and UI.API_MAJOR == 1 and UI.CAPABILITIES and UI.CAPABILITIES.modOptionsBackup and UI.ModOptionsBackup then
        UI.ModOptionsBackup.protect(page)
    end
end)

-- 從 V 選單或右鍵選單打開設定頁，關掉就直接回遊戲
local ours = false -- 現在開著的設定頁是不是從這裡打開的
local function pause() -- 等於按一次暫停選單的鍵
    local key = getCore():getKey(KeybindId.MAIN_MENU)
    ToggleEscapeMenu(key == Keyboard.KEY_NONE and Keyboard.KEY_ESCAPE or key) -- 玩家把那個鍵清掉時，原版只認 ESC
end

function M.openSettings(n)
    local screen, pad = MainScreen.instance, JoypadState.players[n + 1]
    for _ = 1, 2 do -- 手上拿著要放的東西時，第一次只會先放下它
        if not screen:isVisible() then pause() end
    end
    if not screen:isVisible() then return end -- 那個鍵要配 Ctrl、Shift 或 Alt 時，原版不讓程式代按
    if pad then pad.inMainMenu, pad.focus = true, screen end
    MainScreen.onMenuItemMouseDownMainMenu(screen.optionsOption, 0, 0)
    screen.mainOptions.tabs:activateView(getText("UI_mainscreen_mods"))
    ours = true
    local first = options.doors.element
    local list = first.parent
    list:restoreJoypadState({ indexY = list:getChildJoypadIndexY(first) }) -- 手把從這一項開始選，不是別的 MOD 的
    list:setYScroll(getTextManager():getFontHeight(UIFont.Medium) * 3 - first:getY()) -- 上面還有 MOD 名稱和小標題
end

local close, onReturnToGame = MainOptions.close, MainOptions.onReturnToGame
function MainOptions:close()
    close(self)
    if ours then
        ours = false
        pause()
    end
end
function MainOptions:onReturnToGame() -- 按 ESC 離開時跟著關，下次按 ESC 才是平常的暫停選單
    if onReturnToGame then onReturnToGame(self) end
    if ours then
        ours = false
        close(self)
    end
end
