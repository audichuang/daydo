# server/：同步後端

> 本檔只寫 server 的增量；跨 App 與 server 的規則在根目錄 AGENTS.md。

部署到 Cloudflare 的 Worker（Void 框架，底層 Hono），名稱 `daydo-api`。D1 存跨使用者的資料（帳號、session、成員關係、邀請、`entityHome`／`listScopes`）；任務與清單等列資料存在每位使用者一個的 `Scope` Durable Object。

- `routes/`：HTTP 端點，檔名即路徑；`*.dev.ts` 只在開發建置掛上。邏輯放 `src/`（`auth`、`sync`、`scope`、`membership`、`sharing`、`attachments`、`mcp`、`oauth`、`serverops`、`domain`、`ics`），route 只做轉接。附件檔案存 Cloudflare R2（經 `src/deps.ts` 的 `createStorage` 注入 `AppDeps.storage`；binding 與 key 格式見 `README.md`）。
- `durable-objects/scope.ts` 只是 RPC 轉接器（開 `transactionSync`、持 HLC 狀態與故障開關）；Scope 帳本的規則在 `src/scope/`（schema、store、push 授權、成員投影、purge、pull、row 檢視），全部是同步函式。Worker↔DO 的 RPC 介面改動必須前後相容：部署期間新舊版本會混跑（`tests/scope-rpc-compat.test.ts` 會拿測試裡 `LEGACY_COMMIT` 釘住的舊版 DO 實跑）。
- 名詞（Scope ledger、D1 帳本、OpEnvelope、intent、purged 與 gone）見 `GLOSSARY.md`；`src/membership/` 給可組進 `db.batch()` 的 statement，永久刪除清單的原子性靠同一個 batch。
- `middleware/01.access.ts`：正式環境的 Cloudflare Access 驗證。
- `db/schema.ts` → `db/migrations/`：D1 schema；改完用 `npx void db generate` 產新 migration，已有的不改。
- 新增同步欄位或改語意時，附一個「舊版 App 不帶這個欄位、改同一列」的測試：家人不會同時更新，舊版曾改掉訂閱的首次扣款日。

## 規則

- push 只能為「重送也不會變」的結果回 `rejected`（資料不合法、權限不足、清單已永久刪除）：App 把 `rejected` 當已確認、永不重送。版本不一致、逾時這類暫時性錯誤回 429／5xx，讓整批重送。
- 新增能換到登入憑證的資料表或流程時，`src/auth/connections.ts` 的 `revokeConnection` 要在同一個 batch 一併作廢它：曾漏掉還開著的授權頁（`oauthPending`），被中斷的 AI 工具按下舊頁的同意就能連回來。
- 每位使用者的 `Scope` DO（`u:<userId>`）用自己的 SQLite 存列資料，寫入包在 `transactionSync` 內同步完成；`SYNC_FAULT=split-txn` 是僅開發建置有效的故障開關，並發測試開啟時必須失敗。改 push 路徑或 Scope DO 後要確認 `npm run e2e:fault` 通過（它證明 `split-txn` 故障會被並發測試抓到）。
- 正式環境前面是 Cloudflare Access（應用程式「DayDo API (iOS app only)」，只放行 service token）。部署、secrets 與部署後的 smoke 照 `README.md` 的 Deploy；service token 與 `JWT_SECRET` 在 1Password `Agent` vault（「DayDo Cloudflare Access service token」「DayDo server JWT_SECRET」）；service token 的 `username` 欄是 `CF_ACCESS_CLIENT_ID`、`credential` 欄是 `CF_ACCESS_CLIENT_SECRET`，用 `op read` 帶進環境變數。
- 改了 D1 schema 的部署會先套 migration 並留還原點。
- `void deploy` 回 `inheritance-source-changed`（「secrets could not be pinned safely」）時線上不變，失敗的部署仍會留下一個沒生效的版本（訊息說沒有）。稍後重跑 `void deploy`，急的話先核對已上傳版本的綁定與 secret 名稱和 live 版本相同，再用 `cf workers deployments create` 啟用它。不用 `--bypass-deployment-checks` 或刪版本。
- 有 scope 已搬到新實體 DO（`SCOPE_PHYSICAL_NAMES` 有值）之後，不得部署或回滾到不含搬遷機制（`src/scope/relocation.ts`）或缺少現行映射的版本：舊程式不認凍結，會寫進舊 DO 造成兩份帳本分岔。搬遷程序見 `README.md` 的 Relocating a Scope。正式環境已有 scope 搬遷過，舊 DO 已清除（凍結、帶清除標記）；回滾下限是 Worker 版本 `1621ff75-28f4-4c71-8533-285b2d23c1dd`（2026-12-25，第一個認得 `task.subscription` 的版本，也含搬遷機制），更早的版本都不可回滾：App 送來的訂閱 op 會被永久 `rejected`。
- void 用 npm `latest` 的最新穩定版（不用 beta／rc），`package.json` 釘精確版本，不挑舊版，發布當天就能升。
- Lint 用 oxlint（`npm run lint`，警告也算失敗，已含在 `npm run check`），不另加 ESLint 或 Prettier。`.oxlintrc.json` 規定模組間的 import 方向、禁止循環 import、檔案行數上限、`routes/**` 不得 import `void/db` 與 `durable-objects/`，並開了型別感知規則（例如忘了 await DO 或 D1 呼叫）；lint 表達不了的（`createDb(`／`Scope.get(` 只准在 `src/deps.ts`，其餘入口都跟 `productionAppDeps` 拿；重複的 updatedAt 計算、`u:` 字面值、驗證單點、`src/scope` 不得 async 等）在 `tests/architecture.test.ts`；這兩道擋下時改程式的結構，不要放寬規則。
- 新的 server 測試用 `tests/helpers/serverHarness.ts`，時間用 `getNow` 注入，不用 fake timers（`tests/architecture.test.ts` 擋）。
- 日常改動用 `npm run check:fast`（lint、typecheck、vitest），每張票結尾與合併前跑完整的 `npm run check`（含 e2e 與 `e2e:fault`）。e2e 各自挑空 port，多個 worktree 可同時跑；固定用 :8787 的只有 verify skill 的 devserver。

## MCP 與 ICS（細節在 `../spec/mcp.md`）

- 同一個 Worker 依 `middleware/00.host.ts`（`MCP_HOST`）分開服務 `api.daydoapp.com`（Access 把關）與 `mcp.daydoapp.com`（閘門規則見 `../spec/mcp.md` 第 3 節）；改路由時兩邊都要測（`npm run e2e:mcp`）。
- `src/mcp/`：JSON-RPC 傳輸、工具註冊與工具實作，工具清單以 `spec/mcp.md` 第 8 節為準。`src/oauth/`：OAuth 2.1（註冊、授權頁、token、refresh），金鑰由 `JWT_SECRET` 以 HKDF 衍生，不另設 secret。
- `src/serverops/`：伺服器端讀 snapshot、寫 op（走與 `/sync/push` 相同的 Scope DO 路徑），MCP 與 ICS 都經它寫入，不繞過去直接寫 DO。`writer` 自己補 `updatedAt`（呼叫端傳 `nowMs`）與 schedule 成組；與 App `LocalDayDoAPI` 對齊的任務寫入（完成重複任務、取消完成、還原、checklist、標籤）在 `taskWrites.ts`，MCP 工具只做參數解析與格式化。
- `src/domain/`：從 Swift 移植的規則（重複、提醒、排程、sortKey、標籤、uuid），以 `spec/fixtures` 的向量測試，行為要和 Swift 一致，改一邊就要改另一邊。
- `src/ics/` 與 `crons/ics-sync.ts`：ICS 訂閱同步，cron 每 5 分鐘一輪；cron 經 `productionAppDeps(env)` 拿 db 與 Scope stub，`env` 用 handler 參數。
- MCP 環境變數、secrets 與正式環境設定見 `README.md`「MCP Server」。
- 部署後或改了 auth／sync／OAuth／MCP 工具，要在正式環境證明行為時用 `.claude/skills/verify/`（信箱註冊、灌資料、`claude mcp login`、`claude -p` 斷言）；測試帳號的信箱在 1Password `Agent` vault「DayDo verify test account」，Gmail 在 ego-browser 的 Gmail index 8（`mail/u/8`）。升 void 或依賴後的部署也要跑它證明登入後能同步；不用 `JWT_SECRET` 自簽 token 代替，跑不了就回報卡在哪一步。
- Worker 新接第三方 API，從 Cloudflare 實打一次成功才算可用，本機與假資料通過不算：iTunes 搜尋介面從 Worker 送出一律回 429，上線後才發現。
