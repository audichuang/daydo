# 訂閱日曆（付費服務，不是 ICS 訂閱）

使用者已同意（2026-12-25）：新的「訂閱」模組頁，底層沿用任務；服務圖示是重點；訂閱出現在原本的日曆，不進「今天」待辦。

## 資料

- `task` 新增一個 nullable 文字欄位 `subscription`，存 JSON 字串，整欄一起 LWW：`{"amount":"19.99","currency":"USD","icon":...}`。
  - `amount`：非負十進位字串（不可用浮點數運算金額，Swift 用 Decimal）；`currency`：ISO 4217 三碼大寫。
  - `icon`：省略、`{"emoji":"🎵"}` 或 `{"image":"<base64 JPEG>"}`。圖片存縮好的 JPEG（180px，base64 上限 40000 字元），App Store 圖示與相簿圖片同一條路，離線與其他裝置都看得到。
- 對外 API（openapi、CreateTaskInput／UpdateTaskInput／TodoTask）是 `subscription` 物件或 null。
- 訂閱任務必為全天、必有 `start` 與 `repeat`。`repeat` 只收 WEEKLY／MONTHLY／YEARLY 加 INTERVAL 與 UNTIL，不帶 BYDAY／BYMONTHDAY。建立或更新後不符合就拒絕（validation error）。
- `startDay` 是首次扣款日，**永遠不推進**；各期都由它推算。
- 扣款日推算：第 n 期＝首次扣款日 + n × 週期，月／年用「加月份後夾到月底」，每次都從首次扣款日算（1/31 → 2/28 → 3/31；不可由上一期累加）。既有 `Recurrence.next` 會跳過沒有 31 日的月份，一般任務的行為不改。
- 舊版 App 或離線裝置改到訂閱的日期、重複或完成狀態而 op 沒帶 `subscription` 欄位時，Scope 永久拒絕並回現值；新版 App 與伺服器改這些欄位時一律一起帶 `subscription`。
- 停訂＝`UNTIL` 設成今天；恢復＝拿掉 `UNTIL`。過去各期保留。

## 行為

- 已扣款：扣款日 < 今天（裝置時區）。今天那期顯示「今天扣款」，算在未扣。不寫任何狀態。
- 總額：該曆月所有扣款日的金額，依幣別分開加總，不換算；未扣＝其中扣款日 >= 今天的部分。
- 訂閱任務不出現在：`listSections` 的所有 scope（垃圾桶除外）、`smartCounts`（垃圾桶數除外）、清單與標籤的 `activeCount`、今天類 Widget、Mac 今天時間軸、逾期順延。
- 出現在：`listTasks`、日曆（各期用上面的推算）、日曆 Widget、搜尋、匯出、垃圾桶。
- `completeTask` 對訂閱任務丟 validation error（MCP 的 complete_task／complete_tasks 同樣拒絕，且批次要在寫入前驗證）。
- 提醒：`upcomingReminders` 對訂閱任務排「下一個 fireDate > now」的那一期，每個 trigger 各一筆；停訂後不排。
- 複製任務／複製清單保留 `subscription`。

## T1 核心＋後端

DayDoCore（v12 migration：加欄位並重置 pullCursors，照 v11；Record、SyncApplier、API、Domain 的純函式）、server（Scope schema ALTER、entities、MCP create／update／batch／format／讀取的 when 篩選、完成拒絕）、spec（openapi、sync.md 後加欄位、mcp.md）、重產 fixtures。
MCP 輸出的圖片 icon 只回 `{"image":true}`，不把 base64 塞進 AI 的 context；MCP 輸入只收 emoji，更新時省略 icon 就保留原圖。
Domain 新檔提供純函式：某範圍的扣款日、下一期、月摘要（依幣別總額／未扣）、停訂／恢復後的 RRULE。CalendarProjection 與提醒都用同一份推算。

驗收：swift test、server npm run check 通過；測試涵蓋 1/31 跨二月（含閏年）、2/29 年繳、停訂邊界、跨幣別、今天那期、列表與計數排除、完成被拒、提醒跳到下一期、舊 App 沒帶欄位、欄位清除、fixture。

## T1b MCP 補齊（只動 server／spec，獨立 worktree，與 T2 並行）

- 新的唯讀工具 `list_subscriptions`：參數 `month`（YYYY-MM，預設本月）、`timezone`、`include_stopped`。回傳各訂閱（task_id、project_id、名稱、金額、幣別、repeat、首次扣款日、下次扣款日、是否已停訂）、該月每筆扣款（日期、是否已扣）與依幣別的總額／未扣。扣款日推算與 Swift 一致，用共用向量檔（`spec/fixtures`）在兩邊測。
- `subscription.icon` 另收 `{"app_store":"Netflix"}`：伺服器向 App Store 搜尋、抓 180px JPEG 存成 image。盡力而為：查不到、逾時或超過大小時照樣寫入、不帶圖示（更新時保留原圖），並在結果註明。只允許 Apple 的固定網域，限制逾時與下載大小，每次呼叫有搜尋上限。
- 停訂、恢復、改價用 `update_task`，新增用 `create_task`／`batch_add_tasks`，工具說明要寫明做法。
- 驗收：單元測試、`npm run e2e:mcp`；正式環境部署後再實測。

## T2 畫面

視覺參考使用者指定的 getrema.app（2026-12-25）：紙張桌曆、金屬活頁環、捲頁翻月、圖示蓋住日期並附日期角標、金額滾動；只重現風格，不用它的素材。首要數字是「本月還要付」。

新增 `Screens/Subscriptions/`；三個平台入口、月曆、列表、編輯、圖示挑選、App Store 搜尋、UI 測試。T1 合進分支後另寫細節。

驗收：定點 UI 測試、build、mac 編譯。全套與 Mac 實際操作在最後整合時由主線跑一次。

## 發布順序

舊伺服器會永久拒絕帶新欄位的 op：先部署伺服器，再發 App。兩者都要使用者同意部署後才做。
