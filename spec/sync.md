# 同步協議（第二階段）

目標：每台裝置離線也能寫入，連上網後所有裝置最終看到同一份資料（最終一致）。

## 已定的決策（2026-11-15，使用者確認）

| 主題 | 決定 |
|---|---|
| 登入 | Sign in with Apple＋Google＋信箱驗證碼（passwordless），**必須登入才能使用** App。Google iOS client：`710830841029-g836eiphrs51fm45f9fgtleg95foohv0.apps.googleusercontent.com`（Google Cloud 專案 `daydo-514804`，測試模式，測試使用者要加進名單）。 |
| 衝突 | 同一欄位以修改時間決定，後改的贏；時間用 HLC。**伺服器合併後的資料列是唯一正確答案**，App 一律照它覆蓋（只保留本機未送出且較新的欄位）。 |
| 時鐘 | 伺服器把快 5 分鐘以上的 HLC 校正成伺服器時間；push 回應帶 `serverTime`，App 用它推進自己的 HLC，同一台裝置的修改不會被自己蓋掉。 |
| 多人架構 | 以服務多人為前提：每個使用者一個 Durable Object（**範圍**），存在 DO 自帶的 SQLite。每筆資料永遠住在**建立它的人**的範圍（子項目、附件、留言住在所屬任務的範圍），「在哪份清單」只是資料上的欄位：移進別人建立的共享清單也只是改欄位，資料不搬家。共享、轉移擁有者只改 D1 的權限。看一份共享清單時，從每個存有它資料的範圍各拿一部分。pull 每個範圍各一個游標。（原本寫「每份共享清單一個 DO」，後來改成「清單住在建立者範圍」，兩者都會在移動任務時跨 DO 搬資料、中間有空檔，2026-11-15 使用者同意改成資料不搬家。） |
| 對外網址 | `https://api.daydoapp.com`（2026-11-18 前用 `https://daydo-api.audichuang.app`，已停用；build 17 以前的 App 連不上），前面加 Cloudflare Access：App 每個請求都帶 service token 的 `CF-Access-Client-Id`／`CF-Access-Client-Secret`；Worker 驗 `Cf-Access-Jwt-Assertion`；關掉 `workers.dev` 與 preview 網址。token 編在 App 裡、拆得出來，只擋亂打的流量，真正的保護是帳號登入。設定照既有的 `OkiBus API (iOS app only)` Access 應用程式，用 `cf` CLI 操作。 |
| 第一次登入 | 登入回應帶：帳號有沒有資料、伺服器上的「我」與收件匣 id。新裝置（平板、重新安裝）：不建預設資料，直接把全部資料拉下來；帳號沒資料才建預設資料並上傳。已在用的舊版手機（本機有資料）：帳號沒資料就整份上傳；帳號有資料就把本機「我」與收件匣換成伺服器的 id、丟掉沒動過且沒任務的預設清單，其他照常上傳。id 對應要在第一次 push 前、同一個交易裡完成，**連尚未送出的 outbox 一起改**：`row` 裡的引用與 `entityId`（含 projectMember 的複合鍵）；被丟掉的預設清單，它們的建立 op 一併刪掉。 |
| 永久刪除與副本 id | App 用 `purgedId` 記住永久刪除過的 id（含套用伺服器 tombstone 時），重複任務副本的確定性 id 已被刪過就改用隨機 id。 |
| push 批次 | App 每批 50 個 op；伺服器上限維持 200，部署後實測再調。 |
| 共享清單 | 用邀請連結：擁有者產生連結、用訊息傳給對方，對方登入後加入。`projectInvite.email` 只用來顯示「邀請了誰」。 |
| 驗收 | 「兩台裝置收斂」的 API 模擬測試：Swift 測試裡兩個各自有資料庫的 App 核心，用本機 JWKS 簽的假 token 登入本機 Worker，交錯修改、刪除、離線重送後，兩邊與伺服器完全一致。 |
| 刪除帳號 | 刪除這個人的整個範圍，包括他在別人共享清單裡建立的任務（他建立的共享清單也一起刪除，照永久刪除清單的規則通知其他範圍）；其他成員下次同步時這些資料會消失。上架前必須做。 |
| 之後 | iPad 原生版面、macOS 版（方向已定，這一階段不做）。 |

框架：程式在 `server/`，用 Void（Cloudflare 的框架，底層 Hono），版本釘在 `server/package.json`（安裝規則見 `server/AGENTS.md`）。不用 KV 存任務資料或 op 去重：KV 是最終一致，剛寫入的值可能讀不到。

## 流程

```
裝置寫入 ──► 本機 SQLite + change(opId, hlc, projectId)  ← 同一個 transaction
         ──► POST /sync/push（未送達的 op，每批 50）
             Worker：驗 Access、驗 token，依 op 的 projectId 查 D1 找到它所在的範圍，
                     檢查權限，把 op 依範圍分組（保持原順序）交給各範圍 DO
             範圍 DO：transactionSync 裡依 opId 去重、逐欄位 LWW 合併、
                     每個改到的資料列拿一個新的 serverSeq（每個範圍各自遞增）
         ◄── 每個 op 的結果（applied / rejected）＋合併後的整列＋serverTime
其他裝置 ◄── 範圍 DO 用 WebSocket 通知「這個範圍有新資料」（之後做）
         ──► POST /sync/pull（每個範圍一個游標）──► 回傳各範圍 serverSeq > 游標、且使用者看得到的資料列
```

送出時機：每次寫入後（延遲約 1 秒，把連續的寫入合成一批）、回到前景、網路恢復、開 App。不比對兩邊的 ID 清單：重送所有未收到 ack 的 op，伺服器靠 opId 去重。

## 範圍（scope）與權限

- **範圍**：邏輯名稱是 `u:<userId>`，一個使用者一個 DO 實例（D1 的 `entityHome`／`listScopes` 與 App 游標一律用這個邏輯名稱；預設實體 DO 名稱與邏輯名稱相同，搬遷 DO 區域時可透過 `void secret put SCOPE_PHYSICAL_NAMES` 將個別邏輯名稱對應到新的實體 DO 名稱）。寫入都在 `transactionSync` 裡做；DO 的 SQLite 是同步呼叫，天然一次只處理一個請求，不需要自己排隊（2026-11-15 在 void 1.8.0 本機實測：20 個同時呼叫依序得到 1 到 20、交易失敗會回滾、兩個 DO 互不影響、dev server 重開資料還在）。
- **資料永遠不搬家**：每筆資料住在建立它的人的範圍；checklistItem、附件、留言住在所屬任務的範圍（不論是誰加的）。D1 的 `entityHome(entity, entityId → scope)` 在第一次建立時寫入、之後不變：Worker 用一個 `batch()` 做 `INSERT … ON CONFLICT DO NOTHING` 再讀回綁定的範圍，讀回的不是自己要寫的範圍就是被別人先佔了（每次新建多一次 D1 寫入，這個規模可以接受），Worker 找路只看它；新建時：任務、清單等住推送者的範圍，子列住其任務的範圍。已綁定到別的範圍的 id 再送新建，回 `rejected`，原因 `id-in-other-scope`。標籤不做全域綁定：每個人的標籤以 `(推送者範圍, name)` 為鍵，住推送者自己的範圍，彼此同名也不衝突。
- **「在哪份清單」只是欄位**：task 的 `projectId` 可以指向任何清單，包括別人建立的共享清單；子列跟著它的任務。移動任務＝在任務的範圍裡改 `projectId`，DO 在**同一個交易**裡把它的子列清單標記一起改掉、全部給新的 serverSeq，並為離開的清單寫離開紀錄。沒有跨 DO 的兩步驟，所以沒有中間空檔。
- **哪些範圍存有某份清單的資料**：D1 的 `listScopes(projectId, scope)`。**寫入前先登記**：op 會讓資料列進入某份清單（新建、移動）時，Worker 先在 D1 用一個 `batch()`（D1 在 Worker 裡只有 batch 是原子的，沒有互動式交易）執行「清單沒有被永久刪除才寫入 `listScopes`」的條件式 INSERT，加上讀回這份清單是否已永久刪除，才交給 DO；已永久刪除就回 `rejected`。目的清單從 op 的 `row.projectId` 得知（新建與移動的 op 一定帶它）；子列不登記，跟著任務。看一份共享清單時，從這些範圍各拿屬於它的列。
- **權限只看 D1 的成員資格**：`projectMembership(projectId, userId, role)` 是唯一來源，建立者也一樣。清單第一次被推上來時，Worker 在 D1 寫入建立者的 owner 成員資格（重送不重複）。每份清單只有一個 owner。

  | 角色 | 讀 | 寫任務與子項目、清單的顯示欄位 | 刪除／封存清單、成員與邀請、轉移 |
  |---|---|---|---|
  | owner | ✓ | ✓ | ✓ |
  | editor | ✓ | ✓ | ✗ |
  | viewer | ✓ | ✗ | ✗ |

  member、folder、tag 只屬於自己，只能寫自己範圍裡的。

- **讀取一律依成員資格過濾，連自己的範圍也一樣**：editor 可以把我建立的任務移到他的私人清單，所以我的範圍裡可能有我看不到的列。pull、push 回應、登入回應都只回推送者是成員的清單裡的列；member、folder、tag 只回給它們的建立者。
- **檢查一律在 server、以資料列目前的狀態為準**：Worker 把推送者的成員資格交給 DO；DO 以**資料列目前所在的清單**判斷（子列看所屬任務目前的清單），不信 op 自報的 `projectId`。改了 `projectId` 的 op（移動）要同時有原清單和目的清單的寫入權，檢查不過整筆 `rejected`。同一筆資料同時被改時，照 server 收到的順序、逐欄位 HLC 決定，結果以 server 為準。
- **子列的 `taskId` 不能改**：checklistItem、附件、留言建立後不能改掛到別的任務，改 `taskId` 的 op 回 `rejected`（附目前的列）。
- **新建與未知的列**：DO 找不到這一列時，只有 `fields` 涵蓋該 entity 所有必填欄位的 upsert 才算新建；只改部分欄位卻找不到列，回 `rejected`，原因 `unknown-row`，不會憑空建出一筆。
- **離開紀錄（gone）**：DO 另存 `departure(entity, entityId, projectId, serverSeq)`：任務（連同子列）移到別的清單時寫一筆；清單被永久刪除不寫，改由 tombstone 處理（見下方「永久刪除清單」）。pull 時，只對**現在已經看不到這一列**的使用者（是原清單成員、但不是資料列目前所在清單的成員）回 `{entity, entityId, gone: true, serverSeq}`；仍看得到的人會在同一範圍拿到移動後的列（serverSeq 較新），本機未送出的修改照常保留。App 收到 gone 就在本機硬刪除這一列與它的子列、丟掉它尚未送出的 op（不記 `purgedId`，id 之後還可能回來）。
- **被拒絕時**：推送者仍讀得到這一列 → `rejected` 附目前的 `row` 與 `clocks`，App 照它覆蓋（例如被降成 viewer 後離線改的標題會被還原）；讀不到了 → `rejected` 附 `gone: true`，App 照上一條處理。
- **永久刪除清單**：owner 永久刪除清單時，Worker 用一個 `batch()` 把清單標成已永久刪除並讀出當下的 `listScopes`（之後任何讓資料進入它的寫入都會在登記那步被拒；登記與標記都在 batch 裡，兩者不會交錯出漏網的範圍），再依讀出的範圍通知每個存有它資料的範圍。各範圍 DO 在交易裡記下「這份清單已永久刪除」、把屬於它的任務與子列永久刪除（留 tombstone），之後對這份清單的寫入一律拒絕。通知是冪等的，未完成的記在 D1 由下一次請求或排程重試，全部範圍都確認後才算完成。
- **成員與邀請不走一般同步**：projectMember 與 projectInvite 只能由 owner 透過專用 API 改（見 Endpoint），先寫 D1、再由伺服器投影到清單建立者範圍的 projectMember 列（給 App 顯示）。投影是冪等的；寫完 D1 但投影失敗時，下一次 pull 該清單前 Worker 會比對 D1 與 DO 補齊。App 送來的 projectMember／projectInvite op 一律 `rejected`（附目前的列）。App 改用邀請連結；舊版本機建立的「等待同步」邀請不上傳，登入時標成只在本機。
- **共享清單需要的其他資料**：
  - 成員的顯示資料（名字、縮寫、顏色、`avatarUrl`）存在 D1 的 `user`，使用者推送自己的 member 列時 Worker 一併更新 D1；Google 登入（每次）會以驗證後 ID token 的 `https:` `picture` 寫入／更新 `user.avatarUrl`，Apple 登入不動 `avatarUrl`。pull 回應的 `members` 帶「與我共享任何一份清單的人」的 member 列（id 是對方的 `meMemberId`），App 照一般資料列套用；members 列另帶 `userId` 與可為 null 的 `avatarUrl`，供成員管理與頭像顯示使用。
  - `project.folderId` 是個人分類：只有清單建立者能改。pull 別人建立的清單時不帶 `folderId`，App 對別人建立的清單保留本機的 `folderId`，也不送這個欄位。
- **加入或離開共享清單**：加入時 App 用 pull 的 `backfill: [projectId]` 拿那份清單在各範圍的全部資料（不受游標限制）；離開、被移除或清單被刪時，pull 回應的 `memberships` 不再有它，App 刪掉本機那份清單的資料與相關的待送 op。
- **還原任務**：`restoreTask` 原清單已刪除時改回自己的收件匣；任務仍住在原本的範圍，只改 `projectId`，權限照移動的規則檢查。

## 已知限制（正常使用不會碰到，先不處理）

- 任務詳情的文字草稿只存在編輯器畫面上：本機存檔正在寫入時（通常幾毫秒）又把 iPad 視窗縮成手機版面、或關掉滑入面板立刻重開同一任務，並在新編輯器改同一欄，舊編輯器排隊的補存可能晚到而覆寫；編輯器已關閉後本機存檔才失敗，草稿無法再取回。要根治需把草稿搬到 AppModel 統一管理。
- Widget Intent 的資料庫寫入連線（`DayDoStorage.openForExtensionWrite`）為短生命週期操作、未接前景／背景 suspension 通知：若 Intent 持 SQLite 鎖期間剛好被系統暫停，理論上有觸發 `0xdead10cc` 的風險（實際寫入僅毫秒級且執行完隨即關閉連線）。
- 「全部」與日曆的成員篩選按「指派人，沒指派就看清單擁有者」算歸屬，收件匣一律算自己的：收件匣不能共享，所以對方的收件匣不會同步過來；若異常 client 共享了收件匣，裡面的任務會被算成自己的。
- 把成員移出清單不會清掉他在那份清單的指派，那些任務仍算他的。成員篩選只列「自己＋還跟你共用未封存清單的人」，所以把對方移出最後一份共享清單後，整排篩選會消失，「全部」會連同仍指派給他的任務一起顯示；要再分得出來，先把那些任務改指派或取消指派。
- 同信箱不會與 Google／Apple 帳號自動合併，兩個既有帳號也無法合併（要共用同一個帳號，需先登入其中一個並在設定頁透過 `POST /auth/link` 連結另一種登入方式，不能先各自建立再合併）；亦不提供解除綁定登入方式。
- 對方若取得仍有效的 access token（且能通過 Cloudflare Access），可透過 `POST /auth/link` 留下持續有效的登入方式；目前沒有解除綁定。撤銷裝置不會移除那台裝置期間新連結的登入方式：遺失的手機若可能已被解鎖，撤銷後要再看設定頁的「登入方式」有沒有陌生項目。
- 撤銷 AI 連線的瞬間，該工具剛好在換取第一組 token（用掉授權碼與寫入 refresh 之間的毫秒空檔），這次授權會留下來；它仍列在連線清單，再撤銷一次即可。
- Email 登入或連結時伺服器已消耗驗證碼但回應遺失：重按會看到驗證碼錯誤，實際上可能已成功（連結的情況 App 遇到 5xx 或回應遺失會先查 `GET /me/identities` 確認）。
- 寄送 Email 驗證碼（`POST /auth/email/start`）一律回 202，超過限速或鎖定時畫面仍顯示已寄出。
- Mac 版沒有 Apple 登入：只綁了 Apple 的帳號要先在 iPhone／iPad 的設定頁連結 Google 或 Email，才能在 Mac 登入。
- Mac 登入頁開啟 Google 驗證視窗時仍可操作 Email 表單，兩邊同時完成會各自登入一次（要刻意同時操作才會發生）。
- 切換帳號確認後中途失敗：refresh 失敗時舊帳號資料保留，但 Email 登入要重新取碼；refresh 成功後本機清除或寫入交易失敗，可能留下 Keychain 與資料庫不一致，要重新登入。
- 慢網路下連結回應遺失的補查結果晚於後來另一次連結回來，設定頁清單可能暫時顯示舊狀態；重新進設定頁會重新讀取。
- 知道某人信箱的人可以故意用完他每小時 5 次的寄碼額度，或猜錯 10 次觸發 24 小時鎖定，讓他暫時無法用信箱登入（阻斷服務，不會因此登入他的帳號）；Google／Apple 登入不受影響。
- Mac 從清單把重複任務拖進今天時間軸時，若拖曳期間家人完成了那一次、同步又在放下前到達，放下會改到下一次的排程（要剛好在拖曳那幾秒內同步才會發生）。
- 同一個子項目 id 同時指向兩個不同任務、兩個請求又同時送出時，路由可能被清掉（需異常 client）。
- 共享清單的 editor 能把清單的 `isInbox` 改成 true（App 不會這樣送）。
- 兩台舊版手機在同一瞬間第一次登入，可能各自上傳一個收件匣。
- 收件匣只有異常 client 才能送進垃圾桶（App 與 MCP 都不允許刪收件匣，push 驗證也不另外擋）。這時登入回 `hasData:false`，MCP 也視為無資料帳號、拒絕寫入。
- Worker 重啟後回傳的 `serverTime` 可能比之前回過的小；只影響時鐘不準的裝置。
- `task` 的 `op=delete` R2 清理以 push 結果 `applied` 為準；異常 client 重用 `opId` 重送時可能誤刪（正常 App 不會）。
- `PUT /attachments/{id}/content` 先檢查權限再讀檔，讀檔期間被撤權或任務被搬走／永久刪除時，該次上傳仍會寫入 R2；任務或附件永久刪除後殘留的物件下載不到。
- MCP `upload_attachment` 檢查任務所屬清單與寫入之間若任務被搬到另一份呼叫者也能寫的清單，附件會跟著任務到新清單。
- MCP `upload_attachment` 上傳結果不明時重送會建立第二筆附件（呼叫端可先用 `get_task` 的 `attachments` 確認是否已上傳）。
- 登入 token 已被清除（換發被拒）但任務同步還沒回報登出時複製清單，缺檔附件的下載會被當成單檔失敗略過，副本少了那些附件。
- token 換發的連線卡住時，登出要等複製清單結束才顯示確認，期間沒有進度提示（換發逾時後就會出現）。
- 附件上傳收到 403 後標記永久失敗，之後恢復編輯權也不會自動補傳。
- refresh token 的 10 分鐘寬限：換發後 10 分鐘內、手機還沒用新 token 之前，持有舊 refresh token 的人能搶先換到新 session（要先偷到 Keychain 裡的 token）；真手機下次 refresh 時整條鏈會被撤銷。這是為了避免訊號差時回應遺失就被登出所接受的取捨。
- 永久刪除清單（`purgeProject`）在 App 還沒有入口；之後加入時，要一併清除該清單在 R2 的附件，且擁有者的其他裝置要另外收到清除通知（目前 pull 不再回傳那份清單，其他裝置會留著）。
- refresh 寬限期內，後繼已被使用之後，另一個 client 又拿舊 token 來換，會讓整個 family 被撤銷，需要重新授權（需要異常的 client）。（MCP）
- 沒用到的 DCR client 不清理（分不出沒用過與很久前用過）；過期的 pending（1 天）、code（1 天）、refresh（到期 30 天後刪除；之後再送舊 token 只回 `Unknown refresh token`，不會撤銷 family）與 emailCode（1 天）列由 cron 每小時清理（見 `spec/mcp.md`）；`opApplied` 會隨 ICS 長期增長（家庭用量下可以接受）。
- DCR 與 `/authorize` 依 IP（IPv6 以 /64）限速，攻擊者換很多 IP 仍可灌入列（只會讓表變大，不影響已連線的使用者；pending 一天後會被清掉）。`/token` 沒有限速：code 與 refresh 都是 256-bit 隨機值。
- MCP 與 ICS 寫入要等 App 下次 pull 才看得到（沒有推播）。
- 重複任務的副本與原任務若落在不同範圍（共享清單），兩邊的更新不是原子的，與 App 相同。
- 在同一份來源中重新定義重複系列（改 FREQ、BYDAY、DTSTART，或單一事件改成重複）時，ICS 不寫入該 UID，每輪記一次錯誤，需要人工處理；同一來源的其他事件照常同步。只改結尾時刪掉的 slot 會移到垃圾桶。
- ICS 任務被移到使用者看不到的清單時，該 mapping 每輪記一次錯誤，不重建。
- ICS 的 `CATEGORIES` 不轉成標籤。
- ICS 來源暫時回傳較舊版本的重複系列（SEQUENCE 倒退）時，只有舊版仍有場次落在時間窗內、與已匯入的場次重疊，才認得出是舊版並保留任務；若舊版的場次全在時間窗外，已匯入的場次會被當成移除、任務移到垃圾桶，新版回來後以新 id 重建（完成狀態與備註留在垃圾桶那筆）。要正常來源回退快取才會發生。
- 直接以 Swift API 傳入畸形 `Schedule`（如全天排程帶 `endMinute`、`endDay < startDay` 或不存在的日期如 `2026-02-29`）時，Swift 端訂閱排程檢查不另外正規化，伺服器端會拒絕；正常 UI 日期選擇器不會產生這些形狀。
- 部署期間新版 Worker 與舊版 Scope DO 短暫混跑時，舊 DO 可能略過不認得的 `countdown` 欄位卻回 `applied`（MCP `create_task` 會回錯誤、重試可能多建一筆）；正常部署只有幾分鐘，不加機制。發 App 前先部署伺服器、伺服器不要回滾到不認得 `countdown` 的版本。同一段混跑期間，MCP `complete_task` 若要從垃圾桶重建舊 DO 寫入、沒有 `countdown` 的完成副本，會送出 `countdown: null` 而被驗證拒絕，原任務停在原場次；新 DO 的 ALTER 把舊列補成 0 後就不會發生。

## 線上格式（App 與 Worker 共用，兩邊各自實作前先以這裡為準）

- **entity 名稱**與 App 的資料表同名：`member`、`folder`、`project`、`projectMember`、`task`、`checklistItem`、`tag`、`attachment`、`comment`。
- **entityId**：一般是該列的 `id`（UUIDv7，**小寫** hex，`ID.make()` 產生）。`projectMember` 是 `"<projectId>:<memberId>"`；`tag` 是標籤的 `name`。
- **欄位名**用 App Record 的 Swift 屬性名（camelCase，例如 `startDay`、`deletedAt`），JSON 與伺服器的欄位都用同一個名字，不轉 snake_case。
- **`row`** 是 App `JSONEncoder`（`sortedKeys`）編出的整列。值為 nil 的 optional 欄位**不會出現在 `row` 裡**；所以「欄位在 `fields` 裡、卻不在 `row` 裡」代表把它設成 null。
- **型別**：時間戳是 epoch ms 整數；`Bool` 在 JSON 是 `true`/`false`，伺服器存 0/1，回傳時轉回 `true`/`false`；`[String]`（`reminders`、`tags`）整個陣列視為一個值，伺服器存 JSON 字串。
- **`op`**：`upsert` 或 `delete`（硬刪除，`fields` 為空、`row` 為 `{}`）。
- 找路不需要 op 另外帶清單 id：新建時任務、清單住推送者的範圍，子列住其任務的範圍（查任務的 `entityHome`）；其他時候一律查 `entityHome`。
- **合併的欄位群組**：task 的 `startDay`、`startMinute`、`endDay`、`endMinute`、`timeZone` 是同一個時間設定，合併時視為一組，共用 `clocks["schedule"]`：只要 `fields` 含其中任何一個，就整組一起比 HLC、一起寫入（缺的欄位依上一條視為 null）。否則一台改日期、另一台改時區，合併後會變成兩邊都沒設定過的時間。
- **不同步的欄位**：`member.isMe`（每台裝置、每個使用者各自不同；Worker 不存，回傳時依請求的使用者算出來：使用者第一個帶 `isMe: true` 推上來的 member 綁定為他自己）、`attachment.localPath`、`attachment.originalPath`、`attachment.fileUploadedAt` 與 `attachment.fileUploadFailed`（裝置上的檔案路徑與上傳狀態；後兩者不寫進 outbox）。App 套用伺服器資料列時，這些欄位**一律保留本機的值**，不套用「欄位不出現＝null」的規則；`isMe` 在第一次登入的 id 對應完成前也不能拿伺服器的值蓋掉。
- **tombstone**：伺服器回傳的資料列可能帶 `purgedAt`（硬刪除的時間）。App 收到帶 `purgedAt` 的列，要在本機硬刪除這一列（子列由外鍵連帶刪除），不寫 outbox，也不能把它當一般資料列存回去。對已硬刪除的 id 再送 upsert，伺服器回 `applied`，但不會套用，回傳的仍是 tombstone。
- **後加的非 null 欄位**（例如 `task.countdown`，預設 `false`）：伺服器端標為 optional，舊 App 新建時 `fields` 沒帶它也算涵蓋必填欄位，以預設值建立；App 套用伺服器資料列時，舊伺服器的 `row` 沒有這個欄位就保留本機的值（本機沒有這一列時用預設值），不套用「欄位不出現＝null」的規則。舊伺服器（Scope DO）不認得新欄位，帶了它的 op 會被 `Unknown field` 永久 `rejected`，所以**先部署伺服器、再發帶新欄位的 App**。
- **後加的 nullable 欄位**（例如 `task.repeatFrom`、`task.completedBy`、`checklistItem.completedAt`、`task.subscription`）：沿用一般「欄位不出現＝null」規則；`task.subscription` 存精簡 JSON 字串並整欄一起 LWW。舊 App 沒帶它們的新建或更新照常套用，App 升級 migration（例如 `v11`、`v12`）重置 `pullCursors` 讓既有資料列重新拉取。舊伺服器（Scope DO）同樣不認得新欄位、會以 `Unknown field` 永久 `rejected`，因此**必須先部署伺服器（且不回滾到不認得新欄位的版本），再發帶新欄位的 App**（與 `task.countdown` 相同）。
- **訂閱任務的跨版本保護**：對既有（未永久刪除）且伺服器已存非 null `subscription` 的任務，凡 `upsert` 的 `fields` 動到排程群組（`startDay`、`startMinute`、`endDay`、`endMinute`、`timeZone`）、`repeatRule`、`repeatFrom`、`status` 或 `completedAt` 時，`fields` 必須同時包含 `subscription`；否則 Scope 永久 `rejected`（原因 `subscription-field-required`）並回傳目前資料列與 `clocks`，讓舊版 App（如順延逾期、勾選完成）或離線清除日期的裝置還原正確的首次扣款日與重複規則。改動其餘欄位（`title`、`content`、`reminders`、`tags`、`projectId`、`sortKey`、`deletedAt`）不受影響、舊版照常套用。新版 App（`Outbox.save`）與伺服器 MCP 寫入在這些欄位變動且任務原本或變更後為訂閱時，一律將 `subscription` 一併列入 `fields`；已帶 `subscription` 時 Scope 不再重複做跨欄驗證。
- **push 回應與 pull 的資料列格式**：每筆是並列的 `row` 與 `clocks`（不是把 `clocks` 放進 `row` 裡）。`row` 只含上面的同步欄位，加上 `purgedAt`（只有 tombstone 才有）和 member 的 `isMe`。pull 回應頂層的 `members` 列則另帶 `userId`（供成員管理 API 使用）與可為 null 的 `avatarUrl`（頭像 HTTPS URL；scope 內的 `member` 列不帶這兩欄）。
- **HLC 字串**：`<13 位數 epoch ms，前面補 0>:<4 位數計數，前面補 0>:<deviceId 小寫>`。計數到 9999 時，ms 加 1、計數歸 0。
- **fixture**：App 端測試會產出一份真實編碼的 op 範例 `spec/fixtures/sync-ops.json`，Worker 端的測試直接讀這份檔案。格式有爭議時，以這份檔案和本節為準。

## App 端

新增 migration `v3`（不改 `v1`、`v2`；`v2` 是 main 的 `projectInvite`）：

- `change` 加 `opId`（UUIDv7）、`hlc`、`ackedAt`（null 表示還沒送達）、`result`。
- `meta` 存 `deviceId`、`hlc`（上次用過的時鐘）、`pullCursor`、登入狀態。token 不放 `meta`，存 Keychain。
- 舊的 `change` 列（`v1` 起從未清除）在 migration 裡補上 `opId` 與 `hlc`（用 `at` 換算），第一次登入時就能把既有資料整份重播上傳。

送出與 ack：

- 依 `seq` 順序送，每批 50 筆（伺服器上限 200）。
- `applied`（含伺服器之前已套用過的重複 op）與 `rejected` 都寫 `ackedAt`，之後不再送。兩種結果都附上伺服器合併後的整列和 `clocks`（rejected 時，伺服器上若還沒有這一列，就沒有東西可附），照下面「套用伺服器資料列」的規則寫回本機。這一步不能省：本機的 op 如果在某個欄位輸給別台較新的修改，伺服器會丟掉這個欄位但仍回 `applied`；本機若只標記已送達，就會一直留著伺服器沒有的值，而那一列的 `server_seq` 不會再變，之後 pull 也拉不到它。
- HTTP 429 或 5xx：整批稍後重送，間隔以指數倍增，最長 5 分鐘。401：先刷新 token 再送。
- 寫入逾時或沒收到回應時，不知道伺服器有沒有套用：直接重送同一批即可，opId 去重保證只套用一次。

拉取與套用：

- 套用順序：pull 依 `serverSeq` 排序，子列可能比父列先到，跨頁也一樣；App 的外鍵是立即檢查的。所以同一頁的資料列在**同一個 transaction** 裡套用，並開 `PRAGMA defer_foreign_keys = ON`；commit 時父列仍不存在的子列，先放進暫存區，等之後的頁或下一次 pull 拿到父列再套用。
- 套用伺服器資料列（pull 與 push 回應都適用）：資料列帶 `clocks`。對每個欄位，只有本機有未送達的 op 改了這個欄位、而且它的 HLC 比 `clocks[欄位]` 新時，才保留本機的值；其他情況一律用伺服器的值。
- 套用遠端資料不寫 `change`（不然會被當成本機修改再送回去）。
- 收到帶 `purgedAt` 的列：本機硬刪除，並記進 `purgedId`；收到 `gone: true`：本機硬刪除，不記 `purgedId`。
- push 回應的 `serverTime` 用來推進本機 HLC（`HLC.receive`）。

附件檔案同步：

- 同步順序為 `push` → `pull`，pull 完成後觸發或喚醒 `SyncEngine` 內部的背景附件上傳工作（`PUT /attachments/{id}/content`），不在 `syncNow()` 內等待上傳完成；同一個登入 session 同時只跑一個上傳工作，依序上傳所有待傳附件到沒有候選為止，遇暫時錯誤（404／429／5xx／網路錯誤）立即停下、不自行緊密重試（若執行期間收到新的同步成功喚醒則補跑一輪），並在同一個登入 session 內記住最近暫時失敗的附件，下次工作優先上傳其他候選、最後才重試它們，留待下一次同步成功後再被觸發；401 沿用共用的 token refresh 流程；所有跨 `await` 的請求與 refresh 皆核對發起時的 session，登出或切換帳號時取消上傳工作，舊 session 的工作不得改寫或清除新帳號的 token 與資料。
- 上傳候選條件：未刪除（`deletedAt IS NULL`）、有 `localPath`、尚未上傳（`fileUploadedAt IS NULL`）、未永久失敗（`fileUploadFailed = 0`）、該附件已無待送 outbox、且新建 op 未被 `rejected`（附件新建 op 收到 `rejected` 時一併標記永久失敗，不再重傳）。收到 2xx 標記已上傳，收到永久錯誤（400／403／410／413）標記永久失敗。
- 下載：`GET /attachments/{id}/content` 回 404 時顯示「檔案還沒上傳」（仍可點一下重試），其餘錯誤顯示「下載失敗，點一下重試」；下載與其觸發的 token refresh 失敗皆直接回傳給呼叫端，不計入任務同步的重試退避計數（退避計數只在 push／pull 邊界更新）。複製清單時，來源附件若僅在遠端會於資料庫交易外先嘗試下載，進行期間停用同一份清單的重複複製並顯示進行中狀態，個別下載失敗略過該附件、其餘照常複製，但遇登入失效（`signedOut`）直接中止複製不寫入；登出或切換帳號時取消進行中的複製並略過寫入與錯誤提示，登出確認前亦先等待進行中的複製結束再計算未同步變更數。
- 登出／切換帳號警告的未同步計數（`unsyncedChangeCount`）除待送 outbox 外，亦計入所有只存在本機的附件檔案（未刪除、有 `localPath`、尚未上傳、資料列已無待送 outbox），包含永久失敗與新建被拒的附件。

## HLC（混合邏輯時鐘）

格式：`<13 位 epoch ms>:<4 位計數>:<deviceId>`，固定長度，可以直接用字串比大小。

- 本機產生：`ms = max(現在時間, 上次的 ms)`；ms 沒變就計數加 1，否則計數歸 0。
- 收到伺服器的 HLC 或 push 回應的 `serverTime`：如果比本機新，本機時鐘推進到那個值。這樣手機時鐘慢了，也不會一直輸給別台；時鐘快的手機被伺服器校正後，下一筆修改也會比上一筆新。
- 計數相同時，比 deviceId 決定勝負，結果固定。
- 伺服器端上限：op 的 HLC 比伺服器時間快 5 分鐘以上，就改用伺服器目前時間的 HLC。否則一台時鐘設錯（設到未來）的裝置，每次衝突都會贏。

## 合併規則（Worker）

每個資料列存 `clocks`（JSON：欄位名 → 最後寫入它的 HLC）。

- `upsert`：只處理 op 的 `fields` 裡列出的欄位，不用 `row` 整列覆蓋。對每個欄位，op 的 HLC 比 `clocks[欄位]` 新才寫入。資料列還不存在就整列建立。
- 軟刪除與還原：`deletedAt` 就是一般欄位，照 LWW 處理。
- 硬刪除（`op = delete`，目前只有 `purgeTask`）：留下 tombstone（`purgedAt`），不再接受這一列之後的 upsert，回 `applied`（不回 `rejected`，避免另一台裝置一直重送）。伺服器負責把它的 checklist、附件、留言一起刪除，因為 App 端這些連帶刪除不會寫進 outbox。
- 標籤以名稱當主鍵，兩台裝置建立同名標籤時會合併成同一列，這是預期的行為。
- 一台裝置編輯、另一台同時軟刪除：兩邊都會保留，結果是「已刪除但內容是新的」，從垃圾桶還原就看得到最新內容。

## App 端其他規則

- **重複任務完成時建立的副本**：副本 id 是 `taskId + 該次的開始時間` 推出來的 UUIDv5，兩台裝置離線時都按完成只留一筆；這個 id 已在 `purgedId` 裡就改用隨機 id。
- **`completeTask` 的 `ifUpdatedAt`** 只在本機有效，伺服器不另外檢查。

## 登入

- **Apple**：App 用 `ASAuthorizationAppleIDProvider` 取得 `identityToken`（帶 nonce）。Worker 用 Apple JWKS 驗證：`iss = https://appleid.apple.com`、`aud = com.audichuang.daydo`、nonce 雜湊相符。
- **Google**：App 用 GoogleSignIn SDK 取得 `idToken`。Worker 用 Google JWKS 驗證：`iss` 是 `accounts.google.com` 或 `https://accounts.google.com`，`aud` 等於 iOS OAuth client id。
- **信箱驗證碼**：不用密碼。`POST /auth/email/start` 寄 6 位數驗證碼，`POST /auth/email/verify` 驗證後發 token；第一次驗證成功時建立 user 與 identity（註冊 = 驗證）。身分為 `('email', <小寫並去頭尾空白的信箱>)`，**不與同信箱的 Google／Apple 帳號自動合併**（沿用下一條規則）。
  - 驗證碼：6 位數字、10 分鐘有效、一次性（條件式 UPDATE 消耗）；D1 只存 `SHA-256(code + 該列的 salt)`，不存明碼；每組碼最多猜錯 5 次，超過即作廢（`attempts` 只記猜錯，猜對不算）；重新 start 只讓同一流程的舊碼失效：App 登入（`pendingId` 為 null）只作廢該信箱的 App 碼，MCP 授權頁只作廢同一個 pending 的碼；verify 只接受自己流程的碼（App 只認 `pendingId` 為 null 的碼，MCP 只認該 pending 的碼）。表為 `emailCode`。
  - 限速：每個信箱每小時最多 5 次 start；每個來源 IP（`CF-Connecting-IP`，IPv6 取 /64）每小時最多 20 次 start（App 與 MCP 授權頁共用這兩個額度）。超過上限仍回 202 但不寄信（只記 log）。
  - 跨碼鎖定：同一信箱在 24 小時內發出的碼（兩種流程合計）累計猜錯 10 次就鎖定，不另加欄位，直接加總 `emailCode.attempts`。鎖定期間 start 仍回 202（MCP 頁仍顯示「已寄出」）但不寄信、不建碼，log 記 `locked`；verify 一律回與錯碼相同的 401（MCP 頁顯示同樣的錯碼訊息），即使碼正確也不消耗。猜錯次數的檢查與扣次數在同一個條件式 UPDATE 內，並發猜測無法超過上限。那些碼發出滿 24 小時後自動解除。
  - `start` 一律回 `202 {sent:true}`，不透露該信箱是否已有帳號。
  - 信件：Cloudflare Email Service 的 `send_email` binding（名稱 `EMAIL`），寄件人 `DayDo <no-reply@daydoapp.com>`，主旨「你的 DayDo 驗證碼」，純文字與 HTML 兩份，內含驗證碼與「10 分鐘內有效」的說明。開發建置使用可注入的記憶體 mailer，並提供僅開發建置掛上的路由（`routes/test/*.dev.ts`）讀取某信箱最後一組碼；正式環境不記驗證碼。
  - 過期的 `emailCode` 列由既有的每小時 OAuth 清理一併刪除，保留到過期後 24 小時，跨碼鎖定要加總的列都還在。
- 帳號用 `(provider, sub)` 識別，不用 email 自動合併帳號：Apple 可能給隱藏的轉寄 email。要讓多種登入方式共用同一個帳號，登入後在設定頁呼叫 `POST /auth/link`（需帶登入的 access token），以與登入相同的規則驗證第二種憑證（Apple／Google token 驗簽、信箱驗證碼沿用相同消耗與猜錯鎖定規則）；該 `(provider, sub)` 已屬目前帳號時回 200（冪等），屬於別的帳號回 409 `{error:"identity_in_use"}`（不合併、不轉移），其餘新增 `identity` 列綁到目前帳號並回 200，成功一律回傳目前帳號的身分清單。`GET /me/identities` 回傳 `[{provider, email?, createdAt}]`（`email` 只回該身分登入或連結時取得的位址，Apple 隱藏轉寄信箱照原樣）。不提供解除綁定，兩個既有帳號亦無法合併。
- Worker 自己發 token：access token 為 JWT，1 小時，帶 `sid`（session 的 `chainId`）；`requireUser` 驗簽後若 token 帶 `sid`，會查 D1 確認該鏈仍有未撤銷且未過期的 `session` 列，撤銷裝置或登出立即回 401（部署前已發、不帶 `sid` 的舊 token 有效至到期）。refresh token 90 天，每次使用就換一組新的，D1 只存雜湊值。
- **裝置名稱與連線撤銷**：`/auth/apple`、`/auth/google`、`/auth/email/verify`、`/auth/refresh` 皆可選帶 `deviceName`（去頭尾空白後 1–64 字元才寫入 `device.name`，無效或省略時靜默略過、不清除既有值）。`GET /me/connections` 回傳使用者所有仍有效的裝置（依 `deviceId` 分組，`lastUsedAt` 為有效 session 的最大 `createdAt`）與 MCP 應用（依 `clientId` 分組，`name` 為 `oauthClient.clientName`，`lastUsedAt` 為有效 `oauthRefresh` 的最大 `createdAt`），依 `lastUsedAt` 新到舊排序。`DELETE /me/connections/<id>` 在單一 D1 batch 內撤銷呼叫者在該 `deviceId` 的未撤銷 `session`、該 `clientId` 的未撤銷 `oauthRefresh`、並把該 `clientId` 未使用的 `oauthCode` 與還開著的授權頁（`oauthPending`）標成已用，一律回 204（冪等，允許撤銷目前裝置）。`POST /auth/logout` 帶 `{refreshToken}`（不需 access token）撤銷該 token 整條 session 鏈，無論 token 是否存在皆回 204（缺 `refreshToken` 回 400）。
- **註冊預設關閉（`SIGNUPS`）**：環境變數 `SIGNUPS` 為 `open` | `closed`，預設 `closed`。關閉時，三個登入端點遇到未知 `(provider, sub)` 不建立任何資料列，直接回 403 `{error:"registration_closed"}`；既有帳號登入與 `POST /auth/link` 照常運作，`/auth/email/start` 行為不變。
- **refresh 寬限期**：正常換發後 10 分鐘內且後繼 token 尚未被使用時，以舊 refresh token 重試視為遺失回應重試，撤銷該未使用的後繼 token 並換發新的一組；其餘重複使用撤銷整條 session 鏈並回 401。
- 登入與 refresh 回應另帶 `hasData`（伺服器上已經有這個使用者的收件匣，等同 `inboxProjectId` 不是 null）、`meMemberId`（綁定的「我」，還沒有就是 null）、`inboxProjectId`（收件匣的定義：自己範圍裡 `isInbox` 為真、沒有 `deletedAt` 也沒有 `purgedAt` 的清單；有多個時取 `serverSeq` 最小的；沒有就是 null。MCP／ICS 的 snapshot 沿用同一個定義）、`avatarUrl`（D1 `user.avatarUrl`，可為 null）。App 依「已定的決策」的第一次登入規則處理。
- **網頁登入（MCP 授權頁）**：Google 用網頁 client（`GOOGLE_WEB_CLIENT_ID`／`GOOGLE_WEB_CLIENT_SECRET`），Apple 用 Services ID `com.audichuang.daydo.web`，另有信箱驗證碼（只綁定既有帳號，不註冊）；帳號仍以 `(provider, sub)` 識別，與 App 登入是同一個帳號。細節見 `spec/mcp.md`。
- **Cloudflare Access**：正式環境每個請求都要通過 Access（App 帶 service token），Worker 再驗 `Cf-Access-Jwt-Assertion`（簽章、`aud` 等於 Access 應用程式的 AUD）。本機開發與 e2e 用環境變數關掉這一層，只在開發建置有效。
- App Store 規定：可以建立帳號的 App 必須能在 App 裡刪除帳號。刪除時要一併撤銷 Apple 的授權（需要 authorization code 和 client secret）。

## Endpoint（之後併入 `openapi.yaml`）

| Method | Path | 說明 |
|---|---|---|
| POST | `/auth/apple` | `{identityToken, nonce, deviceId, deviceName?}` → `{accessToken, refreshToken, user, isNewAccount, hasData, meMemberId, inboxProjectId, avatarUrl}`；`SIGNUPS=closed` 時新帳號回 403 `{error:"registration_closed"}` |
| POST | `/auth/google` | `{idToken, deviceId, deviceName?}` → 同上 |
| POST | `/auth/email/start` | `{email, deviceId}` → `202 {sent:true}`（一律回 202，不透露帳號是否存在；超過限速也回 202 但不寄信） |
| POST | `/auth/email/verify` | `{email, code, deviceId, deviceName?}` → 與 `/auth/google` 相同形狀；第一次成功時建立帳號（`SIGNUPS=closed` 時新帳號回 403 `{error:"registration_closed"}`）；碼錯、過期、已用、超過 5 次一律 401 同一種錯誤 |
| POST | `/auth/refresh` | `{refreshToken, deviceName?}` → `{accessToken, refreshToken, hasData, meMemberId, inboxProjectId, avatarUrl}` |
| POST | `/auth/logout` | 不需 access token；`{refreshToken}` → 一律 204（缺 `refreshToken` 回 400），撤銷該 token 整條 session 鏈 |
| PUT | `/me/avatar` | `{avatarUrl}`（限 `https:` 且 host 為 `googleusercontent.com`、最多 2048 字元）→ `{avatarUrl}`，更新 D1 `user.avatarUrl` |
| GET | `/me/identities` | 需登入；回傳目前帳號已連結的登入方式清單 `[{provider, email?, createdAt}]`（`email` 只回該身分登入／連結時拿到的信箱，Apple 隱藏轉寄信箱照原樣） |
| GET | `/me/connections` | 需登入；回傳目前帳號仍有效的裝置與 MCP 連線 `[{id, kind: "device" \| "mcp", name, lastUsedAt}]`，依 `lastUsedAt` 新到舊排序 |
| DELETE | `/me/connections/<id>` | 需登入；URL-encoded `deviceId` 或 OAuth `clientId`，在單一 batch 撤銷呼叫者自己的 `session`、`oauthRefresh`、未用 `oauthCode` 與開著的 `oauthPending`，一律 204（冪等，可撤銷目前裝置） |
| POST | `/auth/link` | 需登入；body 擇一 `{provider:"apple", identityToken, nonce}`、`{provider:"google", idToken}`、`{provider:"email", email, code}`，以與登入相同的驗證規則驗憑證。已屬自己回 200（冪等）；屬他人回 409 `{error:"identity_in_use"}`（不合併、不轉移）；否則新增 `identity` 列回 200。成功回傳目前帳號的身分清單 `[{provider, email?, createdAt}]`（不做解除綁定） |
| DELETE | `/account` | 刪除帳號與所有資料（之後做，上架前必須有） |
| POST | `/sync/push` | `{deviceId, ops: [{opId, hlc, entity, entityId, op, fields, row}]}`（最多 200）→ `{results: [{opId, status, reason?, row, clocks}], serverTime}`，`results` 與 `ops` 同順序；`serverTime` 是 HLC 字串（`<ms>:<counter>:server`） |
| POST | `/sync/pull` | `{cursors: {"u:<id>": seq}, backfill?: [projectId], limit?}` → `{scopes: [{scope, rows: [{entity, row, clocks, serverSeq} \| {entity, entityId, gone: true, serverSeq}], cursor, hasMore}], memberships: [{projectId, scope, role}], members: [member 列（另帶 userId, avatarUrl）]}`；沒給游標的範圍從 0 開始；列很大時一頁可能少於 `limit` 但 `hasMore=true`（Scope 每頁有 JSON 字元預算） |
| POST | `/invites` | `{projectId, role, email?}`（owner 才能建；email 只用來顯示）→ `{code, url: "daydo://invite/<code>", expiresAt}` |
| GET | `/invites/<code>` | → `{projectName, inviterName, role, expiresAt}`（讓 App 顯示「誰邀你加入哪份清單」） |
| POST | `/invites/<code>/accept` | 加入成員，並投影一筆 projectMember → `{projectId, scope, role}`。D1 用一條「邀請存在、未撤銷、未過期才寫入成員資格」的條件式 INSERT，讀回結果；撤銷與接受同時發生時以 D1 執行順序為準 |
| DELETE | `/invites/<code>` | owner 撤銷邀請 |
| PUT | `/projects/<id>/members/<userId>` | owner 改角色 `{role}`（editor／viewer） |
| DELETE | `/projects/<id>/members/<userId>` | owner 移除成員；成員也可以移除自己（離開） |
| POST | `/projects/<id>/transfer` | `{toUserId, expectedOwnerUserId}`：轉移擁有者，`expectedOwnerUserId` 不符回 409；原 owner 變 editor。用一個 `batch()`，每條 UPDATE 都帶「目前 owner 是 expectedOwnerUserId」的條件，讀回影響列數判斷成功 |
| GET | `/sync/ws` | WebSocket，只推送「某範圍有新資料」，資料一律用 pull 取得（之後做） |

邀請碼是 128-bit 隨機值（base64url），D1 只存雜湊；7 天內有效，可以多人使用，owner 可撤銷。邀請碼是核心，`daydo://invite/<code>` 只是外殼：iOS、iPadOS、macOS 原生 App 都能註冊這個 scheme；之後做 Web 時加 `https://…/invite/<code>` 網頁，打同一個 API。

## 儲存

- **D1**：`user`（含 `meMemberId` 與名字、縮寫、顏色、`avatarUrl`）、`identity(provider, sub, userId, email, createdAt)`、`session`、`device(id, userId, lastSeenAt, name)`、`projectMembership(projectId, userId, role, createdAt, removedAt)`、`invite(codeHash, projectId, role, createdBy, expiresAt, revokedAt)`、`entityHome(entity, entityId, scope)`（tag 除外）、`listScopes(projectId, scope)`、未完成的清單刪除通知。資料表不放 D1。
- **範圍 DO 的 SQLite**：各 entity 一張表（欄位同 App，加 `clocks`、`serverSeq`、`purgedAt`，子列另存所屬清單），`departure`（離開紀錄），`opApplied(opId, status, serverSeq)`，`counter`（範圍內的 serverSeq）。
- 舊的單一寫入 DO（`writer`）與 D1 的資料表在 T5a 移除；從未部署過，不用搬資料。
- 測試要能證明並發被正確處理：e2e 的 concurrency 情境保留；DO SQLite 本身就依序執行，所以改用只在開發建置有效的故障注入（例如在讀 `clocks` 和寫入之間故意 `await`），開啟時該情境必須失敗。

## 實作順序

1. ✓ App：migration `v3`、HLC、op 序列化。✓ `v4` `purgedId`。
2. ✓ Worker 第一版：登入、push、pull（單一寫入 DO＋D1，本機）。
3. ✓ T5a Worker：資料改到範圍 DO（單一使用者，先不做共享）：`entityHome`、移動帶子列、「未知的列不憑空建立」、子列 `taskId` 不可改、讀取依成員資格過濾。
4. ✓ T5b Worker：`serverTime`、登入回應的 `hasData`／`meMemberId`／`inboxProjectId`、兩台裝置的 e2e。T7 從這裡開始。
5. ✓ T5c Worker：成員與邀請 API、權限矩陣、成員投影、`listScopes` 與多範圍 pull、`gone` 與離開紀錄、加入時的 backfill、共享清單的 members 與 folderId 規則、永久刪除清單的通知。
6. ✓ T6：Access 驗證、部署到 `daydo-api.audichuang.app`（2026-11-18 起主網址改為 `api.daydoapp.com`）、對公開網址跑冒煙測試（`npm run smoke:prod`：Access 擋未帶 token 的請求、假 token 登入被拒）。完整登入與同步要真的 Apple／Google token，留到 T8 在手機上驗。
7. T7 App：✓ T7a 同步引擎與兩台裝置收斂測試；✓ T7b 登入、登出與第一次登入；✓ T7c 共享清單。✓ T8 App：登入畫面、同步觸發、設定帳號區、邀請連結（分享、點 `daydo://invite` 連結進確認畫面）。
8. WebSocket 通知；✓ MCP（OAuth、工具、ICS 訂閱同步，見 `spec/mcp.md`）。
