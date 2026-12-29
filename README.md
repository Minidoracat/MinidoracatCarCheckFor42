# Minidoracat Car Door & Light Check

下車後一眼看出哪扇車門、車窗沒關，車燈忘了關也會提醒

Project Zomboid Build 42 MOD。

## 功能

- 走近停著的車，沒關好的地方浮出小圖示，尖角指著那一扇：車門開著或整扇不見、車窗沒搖上或沒有玻璃、後車廂與貨廂的門開著、引擎蓋開著
- 自己正在看「車輛資訊」或修車時不標引擎蓋，弄完 3 秒後還開著才標
- 被車身擋住的那一側也看得到：圖示放在車頂，尖角往那一側指；中間隔著牆就不顯示
- 熄火下車後車燈還亮著，頭上飄一行字，車頭也有圖示；只提醒坐過、或身上有鑰匙的車
- 在車上睡覺前，確認視窗多列出還沒關好的車門、車窗和車燈，自己旁邊那扇排最前面
- 車在開的時候全部收起來，停穩 2 秒才回來
- 車輛環狀選單（V）或對車按右鍵，可以先把圖示藏起來，下次下車自動恢復；也能自己設快捷鍵
- 兩個選單裡都有「設定」，點了直接打開「選項 → 模組」的設定頁，關掉就回到遊戲
- 每一項都能關，也可以只標示自己的車；顯示距離、圖示大小、變淡程度都能調
- 選裝 [Minidoracat UI Library](https://steamcommunity.com/sharedfiles/filedetails/?id=3789836701)：自動備份設定，被遊戲清空時補回
- 圖示與設定只影響自己的畫面，不寫存檔；多人時由伺服器加進 MOD 清單

## 安裝

- Steam Workshop：https://steamcommunity.com/sharedfiles/filedetails/?id=3864381094
- 手動安裝：把 `MOD/MinidoracatCarCheckFor42/Contents/mods/MinidoracatCarCheckFor42` 複製到 `%USERPROFILE%\Zomboid\mods\` 並將資料夾改名為 `MinidoracatCarCheckFor42`

## 開發

- `link_workshop.bat`：手動同步、唯讀狀態與歸檔卸載；MOD 以實體副本放入 `Zomboid\Workshop\` 與 `Zomboid\mods\`，不使用目錄連結
- `PZ_Test.bat`：暗色點選視窗，啟動前增量同步目前 MOD 與家族依賴；首次預設 no-Steam，之後記住各專案的選擇。需要換檔但遊戲仍在執行時拒絕同步與新啟動，不停止既有遊戲；完整驗證與資料邊界見 `../pz-family-docs/tools.md`
- `Publish_Workshop.bat`：發布到 Steam Workshop（需 Steam 用戶端已登入；可選擇只更新內容／封面／簡介；首發仍走遊戲內上傳器）

### 重做圖示

`scripts/make_icons.py` 產生 `42/media/ui/MinidoracatCarCheck/` 的九張圖（需要 Pillow，用 `uv run scripts/make_icons.py` 執行）。牌子的底色和 `Icons.lua` 的尖角同色，改了要兩邊一起改。

## 版本

版本號格式：`{PZ 版本}-{mod 版本}`（例 `42.23.0-0.1.0`），詳見 [CHANGELOG.md](CHANGELOG.md)。

## 作者

Minidoracat — [Discord](https://discord.gg/Gur2V67) | [Twitch](https://www.twitch.tv/minidoracat)
