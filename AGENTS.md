# DayDo

## 我們在做什麼

DayDo 是待辦加日曆的 iPhone／iPad／Mac App，給自己和家人用，互動對標 TickTick。分三個階段：

1. **單機 App**（已完成，在 TestFlight）：資料只存在手機的 SQLite；今天、清單、任務詳情、日期面板、時間區塊、日曆（清單／年／月／週／3日／日）、搜尋、垃圾桶。
2. **同步與多人**（已上線，未完成項目見 `spec/sync.md`「還沒做」）：Cloudflare Worker + D1 + Durable Objects，註冊登入、多裝置同步、共享清單、成員指派。
3. **MCP**（已上線）：掛在 Worker 上，讓 AI 讀寫任務，工具沿用 ticktick-mcp 的名稱與欄位。

設計稿在 `design/`（`design/source/*.html` 是原始設計元件，`design/shots/` 是截圖），畫面板號 1a–6b 印在 `design/shots/*.png` 的圖標題上（HTML 檔名與板號無關）；設計稿用的是舊名 Doneday。舊板只當版面參考；色彩、字級、圓角、間距以 `ios/DESIGN.md`（規則）與 `design/v3/`（設計板）為準。

## 結構

```
DayDoCore/   Swift Package：資料模型、SQLite（GRDB）、DayDoAPI 指令層、日期/重複/提醒邏輯
ios/         SwiftUI App（iOS 26+，iOS 27.3 SDK），XcodeGen 產生專案（project.yml）；Mac 版是同一個 target 的 Mac Catalyst，沒有另外的 macOS target
server/      第二階段同步後端：Void（Cloudflare Workers，底層 Hono）＋ D1 ＋ 每位使用者的範圍 Durable Object
spec/        openapi.yaml：DayDoAPI 的 HTTP 合約，第二階段 Worker 與 MCP 共用；sync.md：同步協議；mcp.md：MCP 伺服器、OAuth 與 ICS 同步設計；fixtures/sync-ops.json：App 實際編出的 op，server 測試直接讀
design/      設計稿
```

## 規則

- UI 不直接碰資料庫：所有讀寫走 `DayDoAPI`，App 只拿得到 `DeviceStore.api`（`any DayDoAPI`）；資料庫型別在 DayDoCore 內部，開檔一律經 `DayDoStorage`。清單角色權限由 API 寫入路徑檢查，UI 只負責隱藏按鈕。新增功能時先加 API 方法與 `spec/openapi.yaml`，再接 UI。新增使用者資料欄位或功能時，計畫同時列 MCP 的寫入與查詢工具，不做要寫原因（訂閱功能曾漏排查詢）。
- API 名稱與欄位對齊 ticktick-mcp（私有 repo `audichuang/ticktick-mcp` 的 `src/tools.ts`，本機沒有 clone，用 `gh api repos/audichuang/ticktick-mcp/contents/src/tools.ts --jq .content | base64 -d` 讀）：priority 0/1/3/5、status 0/2、`TRIGGER:` 提醒、RRULE、ISO 8601 `start`/`due` + `timezone` + `all_day`。MCP（`server/src/mcp/`）也沿用那套工具名。
- GitHub repo 是公開的：家人與公司的帳號、信箱、非公開網址不寫進追蹤的檔（含 commit message 與測試資料），要記就放 `.memory/` 或 1Password。
- Schema 為同步預留：id 由 client 產生（UUIDv7），時間戳是 epoch ms，刪除用 `deletedAt` 軟刪除，每次寫入在同一 transaction 寫一筆 `change`（outbox，含變更欄位名）。改 schema 用新的 migration，已有的不改。
- 排序鍵用 `SortKey`（fractional index），不要重新編號。
- 會顯示其他成員的畫面（共享成員、指派）：名字與頭像取自登入帳號（Google 名字與大頭照、Apple 第一次授權的名字），拿不到才請使用者填；預設值不能人人相同，自己那列標「（你）」，「我」這類佔位名不當成會同步出去的資料。驗收要有兩個帳號並排的截圖或 UI 測試 fixture。
- 互動照 TickTick，配色與字級照 `ios/DESIGN.md`；兩者衝突時互動跟 TickTick。使用者會貼 TickTick 與 DayDo 的截圖附一句話回饋，先比對 TickTick 截圖的結構與互動再改。
- 只處理正常使用會碰到的情況：需要異常 client、刻意重用 id、極端並發時序才會發生的，記進 `spec/sync.md`「已知限制」，不加新機制（權限檢查、輸入驗證、防資料遺失不在此限）。功能範圍以家人實際會用到的為準，少用的往後排。
- 這個 App 目前是測試用：畫面照使用者給的 TickTick 截圖做齊，後端還沒做的功能也保留入口、在本機可操作；不放「尚未開放」「僅存於這台裝置」之類的說明文字。共享掛在清單上，不另開分頁。
- API 回傳的 `schedule` 已換成裝置時區。更新任務時若送回與回傳值相同的 `schedule`，API 會忽略而不覆寫原本存的時區；真正改了日期、時間或時區才會寫入送來的值。
- 牆鐘時間用該時區的年月日時分組件建立，不用「當天午夜＋分鐘數」：夏令時間切換日會差一小時。第二階段的 Worker 也照這條。重複任務的「今天」、下一次與 `UNTIL` 用任務自己的時區判斷，任務沒有時區才用預設；App 與 server 要得到同一天。

## 指令

```bash
cd DayDoCore && swift test                       # 核心單元測試
cd server && npm ci && npm run check              # 同步後端完整檢查（lint、型別、單元測試、全部 e2e 含 ics／mcp／fault），合併前跑；日常改動用 npm run check:fast
cd ios && xcodegen generate                      # 改了 project.yml 或增刪檔案後
ios/scripts/uitest.sh [build|iphone|ipad] [xcodebuild 參數…]  # 編譯檢查或 UI 流程測試，單一測試加 -only-testing:DayDoUITests/<類別>/<方法>
ios/scripts/uitest.sh mac                        # Mac 版編譯檢查（不碰模擬器、不拿鎖），印出 .app 路徑；改了 #if targetEnvironment(macCatalyst) 區塊或 project.yml 後
cd server && npx vitest run tests/docs.test.ts     # 改了任何 .md 或搬檔後（擋失效路徑與個人信箱；先 npm ci）
bash ios/scripts/tests/test_require_release_head.sh # 改了發版腳本的 commit 檢查後（暫存 repo，不打包）
bash ios/scripts/tests/test_uitest_sh.sh         # 改了 uitest.sh／record-uitest.sh／flock-exec.py 後（stub，不碰模擬器）
```

GitHub Actions（`.github/workflows/ci.yml`）在每個分支 push 後跑 server 的 `npm run check`、`swift test`、App 編譯與 `DayDoTests`。改動程式時先推工作分支，用 `gh-wait` 等它綠了才合併。CI 不跑 UI 流程測試（模擬器偶發失敗多），動到畫面仍照上面的指令在本機跑。

App 功能、UI 或行為改動（尤其多票及三平台）的分工、審查、資源規劃與發版流程讀 `.claude/skills/daydo-dev-loop/SKILL.md`（未自動載入該技能的 harness 也要讀）；只讀審計、文件／技能維護不走 App 發版迴圈。

`xcodegen generate` 之後 `ios/DayDo.xcodeproj/project.pbxproj` 只有 `TEMP_` UUID 變動時是雜訊，可以還原；改了 `project.yml` 的 target 或增刪檔案，重產的 pbxproj 要一起 commit（曾把新增的 `DayDoTests` target 一起還原掉，那些測試從來沒跑過）。

啟動參數（Debug 用）：UI 測試帶 `-DayDoSkipLogin`（跳過登入、只用本機資料）或 `-DayDoDebugStub`（假同步伺服器、token 不進 Keychain），不連正式伺服器（只測登入畫面與啟動畫面的除外）；`-DayDoReset` 清空資料與偏好、`-DayDoDemo` 載入設計稿範例資料、`-DayDoScreen <名稱>` 直接開到某畫面（可用的名稱看 `ios/DayDo/App/Debug/DebugLaunch.swift` 處理 `-DayDoScreen` 的 switch）。

## 模擬器

常駐機：`DD iPhone 18 Pro`（iOS 27.2）；iPad 版面用 `DD iPad Pro 11`。跑 UI 測試、手動開模擬器或收機前讀 `ios/SIMULATORS.md`（鎖、lease、結束碼）。

- 測試與編譯檢查一律走 `ios/scripts/uitest.sh`（已包 `heavy`，外面不用再包），不直接跑 `xcodebuild test`／`build`／`build-for-testing`：曾因此寫壞模擬器資料，也會換掉測試中的 App。
- 測試的 `-DayDoReset` 會清掉 App 資料與 Keychain。手動驗收先 `uitest.sh up [iphone|ipad]` 拿 UDID 並登記 lease，做完自己 `down`；整批工作結束才 `park`。同一個 worktree 有別的 session 在手動驗收時，自己設 `DD_SIM_OWNER`。
- 回 8 是別人在用或等鎖逾時：照實回報，不清別人的 lease（owner 的 worktree 已不存在或確認 session 已結束的孤兒 lease 除外）。
- 回 3（沒有封存）或 4（缺 iOS runtime）不自動建機，停下問使用者。平行測試才開臨時機，命名 `DD tmp <任務名>`。
- 驗收截圖用 `TEST_RUNNER_DAYDO_SHOTS=<目錄>`，目錄指到主 checkout 的 `.agent-work/<主題>/`，不放 worktree（`wt-done` 會刪掉）。

## 發版

發版前讀 `ios/RELEASE.md`。一律從合併後的 main 打包；新 build 只發「自己」，發給「家人」要使用者明說這版已穩定。發 TestFlight 時同一個 main 也發 Mac 版（Homebrew），兩邊都做完才算發版完成。

## 第二階段：同步

同步協議（含還沒做的項目）寫在 `spec/sync.md`，改協議或改兩端的行為先改那份文件。

多張票或要跨 session 接續的工作，計畫檔放 `docs/plans/<名稱>.md`：所有 agent 與之後的 session 共用這份，每張票做完記下 commit 範圍與偏離；工作結束就刪掉，該留的決策寫進 commit message 或 spec；GLOSSARY、AGENTS.md、spec 與程式註解不引用計畫檔。

- 只在使用者要求發版或部署時才 `void deploy`。
- 改了 App 的 Record 或 outbox 編碼，要用 `DAYDO_WRITE_FIXTURE=1 swift test` 重新產生 `spec/fixtures/sync-ops.json`，再跑 server 的測試（忘了重產 `swift test` 會失敗）。

## Code Review Rules

- 每個問題照常回報，但標明正常使用 DayDo 會不會碰到（說會碰到時附該入口的顯示條件；只查到後端缺功能，不等於使用者看得到按鈕）；只有異常 client 或極端時序才會發生的，建議記進 `spec/sync.md`「已知限制」，不要求加機制。
- diff 新增的判斷如果別處已經有一份（同一條規則的第二份），標出來並指出該擴充哪個既有 module。
- diff 取代既有流程時（例如 Mac 日曆浮窗改成右側詳情），只剩舊流程在用的元件、參數、狀態要在同一個 diff 刪掉；漏刪會變成沒人用卻每次照跑的程式碼，日曆錨點探針就這樣多留了兩輪。
- 只影響實體鍵盤導覽（iPad 外接鍵盤、用 Tab 在欄位間移動）的 finding 照常列出但不修，也不為它多開一輪審查：使用者不用外接鍵盤，這類意見曾連三輪佔掉審查輪數。Mac 的鍵盤操作、觸控與 VoiceOver 照常處理。
- 修正一類問題時要附一道護欄：server 加在 `.oxlintrc.json` 或 `tests/architecture.test.ts`，文件加在 `server/tests/docs.test.ts`，App 加在 `DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift`，拿掉修正時它要失敗；做不到就寫明原因。新的回歸測試同樣要拿掉修正看它紅一次：空資料也會過、只在某些月份會過的測試都出現過。
