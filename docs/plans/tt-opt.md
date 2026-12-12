# TickTick 對標優化（tt-opt）

整合分支 `tt-opt`（/Users/audichuang/Project/daydo-wt/tt-opt）。Swift 票依序做；S 票在 C2 之後於 `tt-opt-server` 並行，最後合回。每張票做完在下面記 commit 範圍與偏離。

## 順序與檔案歸屬

共 18 張票，涵蓋 findings.md 全部 27 項（B1-5、D1-5、L1-5、M1-6、W1-6）。所有規劃中的既有檔案都用 ls 確認過存在；新檔案都還不存在，所在目錄都存在。

執行順序
- Swift 鏈，一次只跑一張，每張 dependsOn 前一張：C1 → C4 → C2 → C3 → C5 → U6 → C6 → U8 → U7 → U1 → U2 → U3 → U4 → U5 → U9。
- Server 鏈：S1（dependsOn C2）→ S2 → S3。C2 完成後，這條鏈和 C3 之後的 Swift 票並行。
- 跨端的票 C1、C2 碰到 server/src/domain/recurrence.ts、serverops/taskWrites.ts、mcp/tools/tasks.ts、mcp/format.ts、scope/schema.ts、sync/entities.ts、spec/*，所以 S 鏈排在 C2 之後。C2 之後的 Swift 票都不碰 server/ 和 spec/mcp.md、spec/sync.md、spec/fixtures。C5、C6 會改 spec/openapi.yaml，S 票不改這個檔。

對原始規劃的修正
- 區域 S 原本主張 C2 排在 S1 之後；區域 C 主張 C 先做。整合結果採 C 先做，因為 Swift 鏈是關鍵路徑，S 晚一點開始不影響總時長。
  - S1 因此要寫入、保留、輸出 checklistItem.completedAt。
  - S3 要沿用 C1 超過 UNTIL 的退回路徑，以及 C2 的 completedBy。
- C2 把 MCP 的 repeat_from 輸入留給「M 區」，但 M 區沒有人接。已併進 S3，記為 D1 的 MCP 部分。
- S3 原本寫 newTaskIntents 被 ICS 共用，這是錯的。grep 結果只有 mcp/tools/tasks.ts:191 一個呼叫端。
- C2 的呼叫端補上 WidgetData.swift:233（Widget 完成）和 DemoData.swift:39/48/50。
- U2 的 WidgetDeepLink 呼叫端補上 AppModelTests、DayDoFlowTests 和所有 Widget 視圖。
- C1 的 Recurrence(rrule:) 呼叫端以實際 grep 為準：LocalDayDoAPI.swift:273、:1194，DatePanel.swift:207。各票的行號都已經漂移，寫手要用符號名稱定位。
- U9 拿掉 COUNT，因為 C1 寫入時就拒絕它；另明確 dependsOn C1、C2。
- 行數上限：src/mcp/tools/** 是 500 行，不是 700（.oxlintrc.json 計非空白、非註解行）。tasks.ts 目前原始行數 457，所以新工具放 checklist.ts、profile.ts、taskBatch.ts、members.ts。
- App migration 名稱已固定：C4 用 v10，C2 用 v11（目前最新是 v9）。

檔案歸屬（ticket → 可改的檔，未列的不碰）
- C1：DayDoCore Domain/Recurrence.swift；LocalDayDoAPI.swift（validateRepeat、completeTask）；server/src/domain/recurrence.ts；taskWrites.ts（completeOccurrence）；mcp/tools/tasks.ts（complete_task）；DomainTests、APITests；server tests domain-schedule、task-writes、mcp-complete；spec/openapi.yaml；spec/mcp.md
- C4：AppDatabase.swift（v10）；Records.swift；SyncEngine.swift；SyncEngineTests；ArchitectureTests
- C2：AppDatabase.swift（v11）；Records.swift；SyncApplier.swift；Models.swift；Inputs.swift；LocalDayDoAPI.swift；DateDraft.swift；server scope/schema.ts、sync/entities.ts、taskWrites.ts、mcp/tools/tasks.ts、mcp/format.ts；spec/openapi.yaml、sync.md、mcp.md、fixtures/sync-ops.json；DayDoCore tests APITests、SyncFoundationTests、SyncEngineTests、TwoDeviceConvergenceTests；server tests scope、scope-relocation、sync、task-writes、mcp-complete
- S1：taskWrites.ts；mcp/tools/checklist.ts（新）；registry.ts；mcp/tools/tasks.ts（只改說明文字）；format.ts；spec/mcp.md；verify features/mcp-write.md；server tests task-writes、mcp-tasks-write、mcp-complete、mcp-protocol、mcp-checklist（新）
- S2：mcp/tools/tasksRead.ts、projects.ts、profile.ts（新）；toolkit.ts；mcp/tools/tasks.ts（常數 import、範例文字）；domain/schedule.ts；registry.ts；spec/mcp.md；verify features/mcp-read.md；server tests mcp-tasks-read、mcp-projects、domain-schedule
- S3：format.ts；taskWrites.ts；mcp/tools/tasks.ts、taskBatch.ts（新）、members.ts（新）或 projects.ts；registry.ts；spec/mcp.md；verify features/mcp-read.md、mcp-write.md；server tests mcp-tasks-write、mcp-tasks-read、mcp-projects、mcp-batch（新）、task-writes
- C3：DatePanel.swift；ComposerSheet.swift；TaskDetailSheet.swift；DebugLaunch.swift、DemoData.swift；DayDoFlowTests；DESIGN.md、Theme.swift（需要時）
- C5：LocalDayDoAPI.swift（updateTag、deleteTag）；RolePermissionTests；APITests；Components.swift；Theme.swift；DESIGN.md；TaskDetailSheet.swift；spec/openapi.yaml
- U6：TaskListScreen.swift；EditListSheet.swift；SectionCard.swift；Kanban.swift；ArchitectureTests
- C6：DayDoAPI.swift；LocalDayDoAPI.swift（新增 reorderTask）；Grouping.swift；APITests；DomainTests；AppModel.swift；SectionCard.swift；DayDoFlowTests；spec/openapi.yaml；ArchitectureTests（只改 arrangeDraggable 規則）
- U8：Components/SwipeActionRow.swift（新）；project.pbxproj；DrawerView.swift；TaskRow.swift；SectionCard.swift；Theme.swift；DESIGN.md；DayDoFlowTests；DayDoIPadTests；ArchitectureTests
- U7：Domain/QuickAddParser.swift（新）＋測試（新）；ComposerSheet.swift；TaskListScreen.swift；AppModel.swift；AppModelTests；DayDoFlowTests
- U1：DayDoAPI.swift；LocalDayDoAPI.swift（listSections）；WidgetData.swift；TodayWidgetView、TodayByListWidgetView；DayDoWidgetsBundle.swift；WidgetDataTests；APITests；WidgetSnapshotTests；ArchitectureTests
- U2：DayDoWidgetsBundle.swift；ListWidgetIntent.swift（新）；project.pbxproj；TodayWidgetView、TodayByListWidgetView、WidgetTheme；WidgetData.swift；AppModel.swift；WidgetDataTests；WidgetSnapshotTests；AppModelTests；DayDoFlowTests
- U3：QuickAddControlIntent.swift；DayDoWidgetsBundle.swift；ios/DayDoWidgets/Views 下全部 8 個檔；DESIGN.md；WidgetSnapshotTests
- U4：Info.plist；DayDoApp.swift；AppLifecycleCoordinator.swift；DatabaseSuspensionCoordinator.swift；AppModel.swift；BackgroundRefreshTests（新）或 AppModelTests；project.pbxproj；ArchitectureTests（需要時）
- U5：DayDoApp.swift；AppModel.swift；TaskRow.swift；SelectionShortcutBridge.swift（需要時）；AppModelTests；ArchitectureTests
- U9：CalendarProjection.swift；WidgetData.swift；CalendarProjectionTests；WidgetDataTests；Calendar 畫面 CalendarScreen、CalendarMonth、TimeGrid、WeekAgendaGrid、CalendarMacSidebar；Widget 視圖 Next、Calendar、Week、MonthAgenda；DESIGN.md、Theme.swift（需要時）；DayDoFlowTests；WidgetSnapshotTests

部署與風險
- C2 跨部署單元：先 void deploy server，再出 App（同 countdown 的做法）。發版時 server 要包含 C2，和 S1-S3 一起部署。
- C4、C2 加了 migration。Widget 以唯讀開資料庫、不跑 migration，所以 App 啟動一次前 Widget 可能讀不到資料。
- C4 刪除 7 天前已 ack 的 outbox 是永久刪除。
- 最可能要第二輪審查的票：U4（背景時 DB 暫停）、U8（手勢和抽屜邊緣滑動、iPad 面板、C6 拖曳衝突）、U9（id 重複、投影出來的副本被拖曳）。
- 每次重產 project.pbxproj（U2、U4、U8）都要 commit 真正的 target 變更。

未查
- members.ts 是否會把共享清單其他成員的 member 列投影進 snapshot：S3 的兩帳號測試會驗。
- Swift Schedule.lastDay 對跨午夜定時任務的規則：S2 移植前要先讀。
- WidgetSnapshotTests 能否注入 widgetRenderingMode（U3）。
- .backgroundTask(.appRefresh) 能否通過 ArchitectureTests 的 appCheck（U4）。

## 票

### C1 Recurrence：寫入時拒絕不支援的 RRULE 部分，支援 UNTIL（Swift + server）
- 項目：B2、D1 (repeat end date via UNTIL)
- 依賴：無
- 範圍：Reading stays lenient. Recurrence(rrule:) and parseRecurrence keep ignoring unknown parts, so legacy rules such as BYDAY=2TU that MCP stored earlier keep repeating. Do NOT make reads strict. Writes become strict. Add Swift `Recurrence(writableRRule:)` and tighten TS parseWritableRecurrence so they accept only FREQ, INTERVAL, BYDAY, BYMONTHDAY and UNTIL. Reject ordinal BYDAY (2TU, -1FR), COUNT, BYSETPOS, BYMONTH, BYYEARDAY, WKST, and any BYMONTHDAY that is not a single value in 1...31. Swift adopts the server's stricter rule; do not loosen the server. Reject INTERVAL > 999 on both sides (port MAX_INTERVAL). UNTIL: add `until: LocalDay?` to the Swift and TS Recurrence. Parse YYYYMMDD; for YYYYMMDDTHHMMSSZ keep only the date, with the comment `// shortcut: date-time UNTIL is truncated to its date, upgrade if other clients write timed UNTIL`. rrule and formatRecurrence emit UNTIL=YYYYMMDD, because DatePanel writes r.rrule back. label(anchor:) appends 「，至 M/D」. Move the catch-up loop into one pure function per side: Swift `Recurrence.nextOccurrence(after:notBefore:) -> LocalDay?` and TS `nextOccurrenceOnOrAfter(rule, base, today): string|null`. Both return nil when the next date is past UNTIL. They replace the loops in LocalDayDoAPI.completeTask (currently ~:1194-1240, `rule.next(after:)` while-loop) and taskWrites.completeOccurrence (~:362). Past UNTIL, compute next before writing anything. If it is nil, complete the task itself like the non-repeating branch: no clone, no checklist copy, status 2. Swift completeTask falls through to the plain branch. TS completeOccurrence returns null and writes nothing, and mcp/tools/tasks.ts complete_task then falls back to completeTaskIntent. Leave the ICS RRULE parser (server/src/ics) alone. Line numbers have drifted, so anchor on symbols.
- 檔案：DayDoCore/Sources/DayDoCore/Domain/Recurrence.swift; DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift (validateRepeat ~:272, completeTask ~:1184-1249 only); server/src/domain/recurrence.ts; server/src/serverops/taskWrites.ts (completeOccurrence only); server/src/mcp/tools/tasks.ts (complete_task run only); DayDoCore/Tests/DayDoCoreTests/DomainTests.swift; DayDoCore/Tests/DayDoCoreTests/APITests.swift; server/tests/domain-schedule.test.ts (flip the COUNT expectations, add rejection and UNTIL vectors, keep the lenient read cases); server/tests/task-writes.test.ts; server/tests/mcp-complete.test.ts; spec/openapi.yaml (repeat description); spec/mcp.md (§8 repeat note)
- 呼叫端：Swift validateRepeat: LocalDayDoAPI createTask and updateTask. Swift Recurrence(rrule:): LocalDayDoAPI.swift:273 (validateRepeat → switch to writableRRule) and :1194 (completeTask, lenient), ios/DayDo/Screens/Tasks/DatePanel.swift:207 (lenient, unchanged). Recurrence.presets and .rrule: DatePanel.swift:210-213. TS validateRepeat: mcp/tools/tasks.ts (create_task, update_task). TS parseWritableRecurrence: server/src/serverops/writer.ts:215. /sync/push does not validate repeatRule (sync/entities.ts), so App pushes are never rejected. parseRecurrence: tasks.ts complete_task, task-writes.test.ts, domain-schedule.test.ts. nextOccurrence: taskWrites.ts completeOccurrence. completeOccurrence: tasks.ts:299, task-writes.test.ts. Later consumers of the new next-occurrence function: C2 (repeatFrom base), S3 (complete_tasks), U9 (projection).
- 邏輯位置：Parse, format, writable validation and next-occurrence (with UNTIL) live only in Domain/Recurrence.swift and server/src/domain/recurrence.ts, as ports of each other. completeTask and completeOccurrence call the single function.
- 驗收：cd DayDoCore && swift test --filter DomainTests && swift test --filter APITests && swift test; cd server && npm run check:fast, then npm run check at ticket end
- 進度：已完成（7f54f44）；無偏離（細部補充：嚴格寫入一併拒絕重複 key、尾端空分號、INTERVAL<=0 或非純數字、無 Z 或時間無效的 UNTIL；BYDAY 重複星期碼去重排序；跨欄位組合如非序數 FREQ=MONTHLY;BYDAY=MO 維持依規範不額外拒絕；tasks.ts 僅改 complete_task run，未改 TASK_FIELDS.repeat 描述）

### C4 Outbox：未 ack change 的部分索引、清除 7 天前已 ack 的列、pending-upload 改用 fileUploadFailed
- 項目：B3
- 依賴：C1
- 範圍：Owns App migration "v10" (v9 is the latest today; C2 takes v11). v10 does three things. (1) Creates partial index change_unacked_entity ON change(entity, entityId, seq) WHERE ackedAt IS NULL. (2) Creates change_unacked_seq ON change(seq) WHERE ackedAt IS NULL. (3) Backfills `UPDATE attachment SET fileUploadFailed = 1` for attachments that have a rejected create change row, using the same json_each 'id' test. Then delete the second NOT EXISTS clause (result='rejected' + json_each) from AttachmentRecord.pendingUploadWhereClause in Records.swift. Pruning: in the transaction that acks a push batch in SyncEngine, run `DELETE FROM change WHERE ackedAt IS NOT NULL AND ackedAt < now - 7 days`. dropUntouchedDefaultLists reads acked history at first-login reconciliation only, and missing history makes it return false (safe). Add a test proving pruned history never drops a used default list. Leave the outbox reset paths alone.
- 檔案：DayDoCore/Sources/DayDoCore/Storage/AppDatabase.swift (new v10 after v9); DayDoCore/Sources/DayDoCore/Storage/Records.swift (pendingUploadWhereClause); DayDoCore/Sources/DayDoCore/Sync/SyncEngine.swift (push ack loop); DayDoCore/Tests/DayDoCoreTests/SyncEngineTests.swift; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift (guard: pendingUploadWhereClause has no result='rejected'; v10 indexes exist)
- 呼叫端：pendingUploadWhereClause / localOnlyFileWhereClause: grep both in DayDoCore/Sources and ios (attachment uploader, sign-out warnings). ChangeRecord readers: SyncApplier.swift (~:224, :286), SyncEngine.swift (push batch, ack, reconcile ~:1606-1796), LocalDayDoAPI pendingChanges (~:1560-1584). Tests that inspect change rows (APITests newChanges, SyncEngineTests) must not rely on acked rows older than 7 days on an injected clock.
- 邏輯位置：Prune in the existing SyncEngine push-ack transaction; indexes and backfill in the AppDatabase migration.
- 驗收：cd DayDoCore && swift test --filter SyncEngineTests && swift test --filter ArchitectureTests && swift test
- 進度：已完成（4387d5a）；無偏離

### C2 Schema 與寫入路徑：task.repeatFrom、task.completedBy、checklistItem.completedAt（Swift + server + 同步格式）
- 項目：D1 (repeat from completion date: data + completion logic)、D3 (completedBy written)、D4 (checklistItem.completedAt)
- 依賴：C4
- 範圍：App migration "v11" adds task.repeatFrom TEXT NULL (nil = due, 'completion'), task.completedBy TEXT NULL (member id) and checklistItem.completedAt INTEGER NULL. Like v9, it then deletes SyncEngine.pullCursorsMetaKey so rows re-pull. All three are nullable, so the normal missing = null rule applies.
Swift: TaskRecord, ChecklistItemRecord, SyncApplier FieldSpecs, the TodoTask and ChecklistItem models plus their Codable keys, and CreateTaskInput/UpdateTaskInput.repeatFrom (set/clear like repeat). createTask and updateTask write repeatFrom and clear it wherever repeatRule is cleared, including the no-schedule path. The mappers pass the new fields through. completeTask uses base = repeatFrom == 'completion' ? today : startDay, through C1's nextOccurrence. It sets completedBy to my member id on a plain completion, on a new clone and on an existing-clone completion. uncompleteTask clears completedBy. updateChecklistItem sets completedAt = now on done=true and clears it on false. Clone copies keep completedAt; reopened originals clear it. DateDraft gets repeatFrom, and applyChanges diffs it next to repeatRule.
Server: scope/schema.ts adds the columns to CREATE TABLE plus guarded ALTERs (the countdown pattern) for task and checklistItem. sync/entities.ts adds the fields as nullable. taskWrites: completeTaskIntent(id, nowMs, completedBy) uses snapshot.meMemberId, and uncompleteTaskIntent clears it. COPIED_TASK_COLUMNS excludes completedBy, and copyIntent sets it explicitly. checklistCopyIntents copies completedAt, and reopens set completedAt:null. completeOccurrence uses the repeatFrom base. mcp/format.ts outputs repeat_from, completed_by and items[].completed_at. MCP input for repeat_from goes to S3, not here.
Spec: openapi Task, ChecklistItem, CreateTaskInput and UpdateTaskInput. spec/sync.md gets the new fields and a deploy-order note: server before App, like countdown. spec/mcp.md output shape list. Regenerate spec/fixtures/sync-ops.json with DAYDO_WRITE_FIXTURE=1 swift test.
- 檔案：DayDoCore/Sources/DayDoCore/Storage/AppDatabase.swift; DayDoCore/Sources/DayDoCore/Storage/Records.swift; DayDoCore/Sources/DayDoCore/Sync/SyncApplier.swift; DayDoCore/Sources/DayDoCore/API/Models.swift; DayDoCore/Sources/DayDoCore/API/Inputs.swift; DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift (createTask, updateTask, completeTask/uncompleteTask, checklist functions, mappers); DayDoCore/Sources/DayDoCore/Domain/DateDraft.swift; server/src/scope/schema.ts; server/src/sync/entities.ts; server/src/serverops/taskWrites.ts; server/src/mcp/tools/tasks.ts (complete/uncomplete call sites); server/src/mcp/format.ts; spec/openapi.yaml; spec/sync.md; spec/mcp.md; spec/fixtures/sync-ops.json; tests: DayDoCore APITests, SyncFoundationTests, SyncEngineTests, TwoDeviceConvergenceTests if applicable; server/tests/scope.test.ts (upgrade test), scope-relocation.test.ts (digest with ALTER columns), sync.test.ts (field lists), task-writes.test.ts (completeTaskIntent shape), mcp-complete.test.ts
- 呼叫端：completeTaskIntent: taskWrites.ts:272 (inside completeOccurrence), mcp/tools/tasks.ts:303, task-writes.test.ts. uncompleteTaskIntent: tasks.ts:325. completeOccurrence: tasks.ts:299, task-writes.test.ts. checklistCopyIntents: taskWrites.ts:380. Swift completeTask: AppModel.swift:1212 (toggleComplete), WidgetData.swift:233 (widget ToggleTaskCompletionIntent path), ios/DayDo/App/DemoData.swift:48,50, Mac sticky note paths, the DayDoAPI.swift default overload. updateChecklistItem: AppModel.swift:814, DemoData.swift:39. DateDraft.applyChanges/updateInput: DatePanel, TimeBlockEditor, CalendarScheduleEdits (grep `updateInput(for:` and `applyChanges(from:`). The COPIED_TASK_COLUMNS derivation from ENTITY_FIELDS.task needs completedBy excluded.
- 邏輯位置：Completion and checklist rules in LocalDayDoAPI and their port in taskWrites.ts. Column registries: SyncApplier, sync/entities.ts, scope/schema.ts. The repeatFrom base goes through C1's nextOccurrence.
- 驗收：cd DayDoCore && swift test --filter APITests && swift test --filter SyncEngineTests && swift test; cd DayDoCore && DAYDO_WRITE_FIXTURE=1 swift test; cd server && npm run check:fast, then full npm run check (e2e:fault must pass)
- 進度：已完成（28d69dd、55057a9）；偏離：55057a9 新增 server/tests/helpers/appFixture.ts，domain-basic、mcp-complete、task-writes 改從 fixture 依角色取 id（不在檔案清單內），重產 sync-ops.json 後 server 測試不再因寫死的 UUID 失敗；另為維持無重複規則不留 repeatFrom 的不變量，重複任務完成副本一併清除 repeatFrom（COPIED_TASK_COLUMNS 同步排除 repeatFrom），patchTaskIntents 清除 repeatRule 或排程時一併清 repeatFrom，CreateTaskInput(duplicating:) 保留 repeatFrom，duplicateProject 保留子項目 completedAt

### S1 MCP checklist：update_task 保留勾選狀態，新增單項 checklist 工具；complete_task 的 hint 改為 write
- 項目：B1、B4
- 依賴：C2
- 範圍：(B1) patchTaskIntents subtasks branch: stop soft-deleting and recreating. Match items by exact title; duplicate titles pair in order, and each old item is used at most once. A matched item keeps its id, status and completedAt (the column added by C2), and its sortKey is rewritten only when the order changed (domain/sortKey after()). An unmatched old item is soft-deleted. An unmatched new title creates an item with status 0. Blank titles are skipped as before. This intentionally differs from App LocalDayDoAPI.updateTask (still delete+recreate), so document it in spec. The checked state is status 1.
New MCP tools in NEW server/src/mcp/tools/checklist.ts, following openapi and LocalDayDoAPI.addChecklistItem/updateChecklistItem/deleteChecklistItem:
- add_checklist_item(project_id*, task_id*, title*): trimmed title must not be empty; sortKey = after(MAX sortKey of all the task's checklist rows, deleted included).
- update_checklist_item(project_id*, task_id*, item_id*, title?, done?): done maps to status 1/0 AND sets completedAt=now / null, matching C2's App rule; error when both are omitted.
- delete_checklist_item(project_id*, task_id*, item_id*): soft delete.
All three require taskIn, requireWritableList, and a live item that belongs to the task. They write via openWriteSession and return {id, title, status, sort_key, completed_at}; delete returns {deleted:true, item_id}. Intent builders go in taskWrites.ts next to checklistIntents.
(B4) HINTS: complete_task 'write'; add_checklist_item 'write'; update_checklist_item 'idempotent-overwrite'; delete_checklist_item 'destructive'. Add a guard in mcp-protocol.test.ts that HINTS.complete_task === 'write'. Update the update_task description and TASK_FIELDS.subtasks text with the matching rule, pointing to the single-item tools.
- 檔案：server/src/serverops/taskWrites.ts (patchTaskIntents subtasks branch, liveChecklist, new checklist item intent builders); server/src/mcp/tools/checklist.ts (NEW); server/src/mcp/registry.ts; server/src/mcp/tools/tasks.ts (update_task description + TASK_FIELDS.subtasks only); server/src/mcp/format.ts (export single-item formatter from checklistOf); spec/mcp.md §8; server/.claude/skills/verify/features/mcp-write.md; server/tests/task-writes.test.ts; server/tests/mcp-tasks-write.test.ts; server/tests/mcp-complete.test.ts; server/tests/mcp-protocol.test.ts; server/tests/mcp-checklist.test.ts (NEW)
- 呼叫端：patchTaskIntents: tasks.ts:271 (update_task), task-writes.test.ts. checklistIntents: newTaskIntents, patchTaskIntents. liveChecklist: patchTaskIntents, completeOccurrence. HINTS/annotationsFor: registry.ts describeTools, mcp-protocol.test.ts, mcp-projects.test.ts (every tool has a HINT), mcp-tasks-read.test.ts (tool name list). TOOL_DEFS: verify-coverage.test.ts (new tools must be named in the verify feature md). checklistOf: format.ts formatTask.
- 邏輯位置：Checklist write intents in server/src/serverops/taskWrites.ts; the tool file only parses args, checks list and task, and formats. Reuse taskIn/requireLiveProject (tasksRead.ts), requireWritableList/openWriteSession (toolkit.ts), after() (domain/sortKey), uuidv7 (domain/uuid), and the single-item formatter exported from format.ts.
- 驗收：cd server && npx vitest run tests/task-writes.test.ts tests/mcp-tasks-write.test.ts tests/mcp-complete.test.ts tests/mcp-protocol.test.ts tests/mcp-checklist.test.ts tests/verify-coverage.test.ts && npm run check:fast; ticket end: npm run check
- 進度：未開始

### S2 MCP 讀取：list_tasks 日期與標籤篩選、讀取上限、get_user_profile、修正讀取工具描述
- 項目：M1、M5、M4、M6 (read part)
- 依賴：S1
- 範圍：(M1) list_tasks takes these parameters:
- from/to (YYYY-MM-DD, inclusive, schedule overlap; to defaults to from)
- when (today|tomorrow|next7); error if given together with from/to
- tag
- include_completed (default false)
- optional timezone (IANA)
Today is wallClockAt(now, timezone ?? DEFAULT_TIMEZONE).day. No new DB column. when follows the App smart lists in LocalDayDoAPI (SmartCounts/listSections):
- today: overdue (lastDay < today) plus scheduled today
- tomorrow: scheduled tomorrow with lastDay >= today
- next7: overdue plus overlap with today..today+6
Undated tasks are excluded. when also excludes lists with showInSmart='none'; from/to/tag ignore showInSmart. Port Schedule.swift lastDay/occurs/overlaps into server/src/domain/schedule.ts, reading the Swift lastDay rule for timed tasks that cross midnight, and add vectors to domain-schedule.test.ts.
(M5) get_completed_tasks takes from/to (completedAt date in the zone, inclusive) and limit (default 50). Caps: list_recent_tasks and get_completed_tasks clamp to 200; search_tasks stays at SEARCH_LIMIT 200; get_project_data truncates tasks to 200 and returns has_more.
(M4) New get_user_profile (hint read, optional timezone) returns:
- name (member row for snapshot.meMemberId)
- member_id
- inbox_project_id
- now (epoch ms)
- today
- timezone (the description says it is the server DEFAULT_TIMEZONE unless one is passed)
Remove it from spec/mcp.md 不搬的工具. Replace the hard-coded +08:00 examples in tasks.ts with a pointer to get_user_profile, or say they are examples.
(M6 read part) The list_tasks description explains the filters. The get_project_data description points to get_completed_tasks.
Move DEFAULT_TIME_ZONE ('Asia/Taipei', now private in tasks.ts:53) and the ctx.services?.defaultTimeZone fallback into toolkit.ts so tasksRead.ts and tasks.ts both import it, which avoids an import/no-cycle. src/mcp/tools/** has a 500-line cap (oxlint, non-blank, non-comment); keep get_user_profile in NEW tools/profile.ts if tasksRead.ts would grow past it.
- 檔案：server/src/mcp/tools/tasksRead.ts; server/src/mcp/tools/projects.ts; server/src/mcp/tools/profile.ts (NEW); server/src/mcp/toolkit.ts; server/src/mcp/tools/tasks.ts (import the moved constant, example wording only); server/src/domain/schedule.ts; server/src/mcp/registry.ts; spec/mcp.md §8; server/.claude/skills/verify/features/mcp-read.md; server/tests/mcp-tasks-read.test.ts; server/tests/mcp-projects.test.ts; server/tests/domain-schedule.test.ts
- 呼叫端：tasksRead.ts exports used by tasks.ts (idOf, num, PROJECT_ID, requireLiveProject, TASK_ID, taskIn, SEARCH_LIMIT, taskReadTools), projects.ts and S1's checklist.ts. parseLimit is used only in tasksRead.ts. DEFAULT_TIME_ZONE/scheduleContext: tasks.ts only (create_task, update_task, complete_task); grep `DEFAULT_TIME_ZONE|defaultTimeZone` in server/src/mcp after the move. get_project_data: projects.ts. New schedule.ts functions have new callers only.
- 邏輯位置：Date-range rules in server/src/domain/schedule.ts as a port of DayDoCore Domain/Schedule.swift; today in a zone via the existing wallClockAt; the showInSmart check reads the project row in the snapshot.
- 驗收：cd server && npx vitest run tests/domain-schedule.test.ts tests/mcp-tasks-read.test.ts tests/mcp-projects.test.ts tests/verify-coverage.test.ts && npm run check:fast; ticket end: npm run check
- 進度：未開始

### S3 MCP 成員與批次：任務輸出 assignee/owner/comment_count、list_project_members、指派、repeat_from 輸入、batch_add_tasks、complete_tasks
- 項目：M2、M3、M6 (write part)、D1 (MCP repeat_from input, left unowned by C2)
- 依賴：S2
- 範圍：(M2) formatTask (format.ts, which already has C2's repeat_from/completed_by) adds:
- assignee_id
- owner_id: port LocalDayDoAPI taskOwnerIds/taskOwnerId. The assignee if set; otherwise the live projectMember with role='owner' on the list; else project.ownerId; else (inbox) snapshot.meMemberId
- comment_count: live comments on the task
New list_project_members(project_id*) (hint read) returns [{member_id, name, role, is_me}] from live projectMember rows joined to member, sorted by createdAt. First confirm src/scope/members.ts projects other members' rows into the snapshot, and test with two accounts (owner and editor).
create_task/update_task accept assignee_id ('' or null clears it on update). The assignee must be a live projectMember of the list; on inbox or personal lists only meMemberId is allowed. This is stricter than the App, because the server has no other check. Add assigneeId to NewTask/TaskPatch. move_task does not clear the assignee.
Also add MCP input repeat_from ('completion' | null) to create_task/update_task, mapped to C2's repeatFrom column; clear it when repeat is cleared, as the App does.
spec/mcp.md §1: change the out-of-scope line to 成員管理（邀請、改角色、移除）, noting the read-only list and assignment are provided.
(M3) batch_add_tasks(tasks*: 1-20 create_task inputs, hint write): extract create_task argument parsing into one shared function. Errors carry their index (tasks[i].field), and unknown fields are rejected there, because validateArgs does not recurse. Validate everything before writing. sortKeys for the same list chain (distinct, ascending), and a new tag is created once. One session.write; returns a formatTask array.
complete_tasks(task_ids*: 1-20, deduped, hint write) validates all first: live task, writable list, and already-done tasks reported as-is. Non-repeating tasks go in one session.write using completeTaskIntent with completedBy (C2). Repeating tasks go one at a time through completeOccurrence, including C1's null → completeTaskIntent fallback past UNTIL; reuse the same helper as complete_task, not a second copy. Returns [{task_id, result}].
(M6 write part) The create_task description mentions batch_add_tasks; the complete_task description mentions complete_tasks. src/mcp/tools/** has a 500-line cap, so batch tools go in NEW taskBatch.ts and the shared parser is exported from tasks.ts (or extracted if tasks.ts would exceed the cap).
- 檔案：server/src/mcp/format.ts; server/src/serverops/taskWrites.ts (NewTask/TaskPatch.assigneeId + repeatFrom, optional starting sortKey for batches, tag dedupe across a batch); server/src/mcp/tools/tasks.ts (shared create parser, assignee_id, repeat_from, descriptions; extract the complete_task occurrence helper for reuse); server/src/mcp/tools/taskBatch.ts (NEW); server/src/mcp/tools/members.ts (NEW) or projects.ts; server/src/mcp/registry.ts; spec/mcp.md §1, §8; server/.claude/skills/verify/features/mcp-read.md + mcp-write.md; server/tests/mcp-tasks-write.test.ts; server/tests/mcp-tasks-read.test.ts; server/tests/mcp-projects.test.ts; server/tests/mcp-batch.test.ts (NEW); server/tests/task-writes.test.ts
- 呼叫端：formatTask/summarizeTask: format.ts, tools/tasks.ts, tools/tasksRead.ts, tools/projects.ts (grep shows no others). newTaskIntents: only tools/tasks.ts:191 create_task (the ICS engine does NOT call it; earlier plan was wrong). patchTaskIntents: tasks.ts update_task. tagIntents: newTaskIntents, patchTaskIntents. completeOccurrence/completeTaskIntent: tasks.ts complete_task; reuse them in complete_tasks. Check any full-shape toEqual on task output in mcp-*.test.ts.
- 邏輯位置：Write columns in taskWrites.ts NewTask/TaskPatch; output shape and the owner rule in format.ts (its only consumer); batch tools reuse the extracted create parser and the complete_task occurrence helper.
- 驗收：cd server && npx vitest run tests/mcp-tasks-write.test.ts tests/mcp-tasks-read.test.ts tests/mcp-projects.test.ts tests/mcp-batch.test.ts tests/task-writes.test.ts tests/verify-coverage.test.ts && npm run check:fast; ticket end: npm run check
- 進度：未開始

### C3 UI：重複編輯器加「依完成日」與「結束日」，共享清單顯示誰完成
- 項目：D1 (repeat editor UI)、D3 (who-completed display)
- 依賴：C2
- 範圍：DatePanel.repeatMenu keeps the existing preset items and the 「重複…每天」 row label, which an iPad test depends on. Add a 「依完成日」 toggle bound to draft.repeatFrom. Add a 「結束日」 item: none, or a date chosen with DatePanel's existing date-picking component. Setting it rebuilds draft.repeatRule via C1's Recurrence(until:).rrule. The row label uses C1's label with the end date and appends 「（依完成日）」 when set. ComposerSheet passes repeatFrom on create. In the TaskDetailSheet meta line (「完成於」), append 「・由 <name> 完成」 when the list is shared (Project.isShared) and completedBy is set. The name comes from AppModel members, with 「（你）」 when it is me. Use only ios/DESIGN.md tokens. Mac shares DatePanel and the detail sidebar. Two-account acceptance: a fixture with a shared list where another member completed a task (debug launch data or DemoData), with a TEST_RUNNER_DAYDO_SHOTS screenshot.
- 檔案：ios/DayDo/Screens/Tasks/DatePanel.swift; ios/DayDo/Screens/Tasks/ComposerSheet.swift; ios/DayDo/Screens/Tasks/TaskDetailSheet.swift; ios/DayDo/App/Debug/DebugLaunch.swift and/or ios/DayDo/App/DemoData.swift (two-member fixture); ios/DayDoUITests/DayDoFlowTests.swift; ios/DESIGN.md + ios/DayDo/Theme/Theme.swift only if a new style is needed
- 呼叫端：DatePanel: TaskDetailSheet (iPhone sheet, iPad panel, Mac sidebar) and ComposerSheet. DateDraft consumers: DatePanel, TimeBlockEditor, CalendarScheduleEdits. ComposerSheet is edited again later by U7.
- 邏輯位置：UNTIL formatting, label and next date in DayDoCore Recurrence/DateDraft; views only bind draft fields; the completer name comes from the AppModel members data.
- 驗收：ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testRepeatEndDateAndCompletionBasis -only-testing:DayDoUITests/DayDoFlowTests/testSharedListShowsWhoCompleted; ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoIPadTests/testIPadUnconfirmedDateDraftSurvivesRotationAndSidebarToggle; ios/scripts/uitest.sh mac; full ios/scripts/uitest.sh ipad before merge
- UI 測試：New DayDoFlowTests/testRepeatEndDateAndCompletionBasis (iphone) and DayDoFlowTests/testSharedListShowsWhoCompleted (iphone, two-member fixture, shot). Rerun DayDoIPadTests/testIPadUnconfirmedDateDraftSurvivesRotationAndSidebarToggle. Full ipad suite before merge. Mac via the ios:verify skill.
- 進度：已完成（1b5e32f）；偏離：兩人共享已完成任務 fixture 改加在 `ios/DayDo/App/Debug/DebugStubTransport.swift`（`-DayDoSeedSharedCompleted` 旗標，搭配既有 `-DayDoSeedSharedList`），未改 `DebugLaunch.swift`／`DemoData.swift`，因為 App 不可繞過 `DayDoAPI` 寫資料庫且 `completeTask` 固定寫入自己的 `memberId`，他人的 `completedBy` 僅能透過同步 pull 注入；另合併前仍需跑完整 `ios/scripts/uitest.sh ipad` 與 Mac 互動驗證（本票已通過 `uitest.sh build`、`uitest.sh mac`、iPhone 兩項新測試與 iPad `testIPadUnconfirmedDateDraftSurvivesRotationAndSidebarToggle`）

### C5 標籤：刪除與改名只動自己的非共享任務，改名換 key，別人的標籤不上色
- 項目：D5
- 依賴：C3
- 範圍：No server change; the server has no tag rename or delete. deleteTag strips the tag only from tasks I can write whose project is not shared: the inbox, or member count <= 1, using the same member resolution behind Project.isShared. Shared tasks keep the key. updateTag: when the lowercased label differs from rec.name, create or revive the tag row under the new key. If a live tag already has that key, merge into it and keep its color. Then soft-delete the old row and rewrite the same own non-shared tasks from old key to new. A case-only or color-only change updates in place. Everything runs in one write transaction through Outbox/saveTask. UI: in TaskDetailSheet, a tag key missing from model.tags renders as a neutral chip. Add a neutral tag style to ios/DESIGN.md and Palette, then give TagChip a neutral mode (today, color nil falls back to a hash pastel). No App screen calls updateTag or deleteTag, so tests cover them. A tag-management UI is out of scope. Update the openapi /tags/{name} descriptions.
- 檔案：DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift (updateTag/deleteTag only); DayDoCore/Tests/DayDoCoreTests/RolePermissionTests.swift; DayDoCore/Tests/DayDoCoreTests/APITests.swift; ios/DayDo/Components/Components.swift (TagChip); ios/DayDo/Theme/Theme.swift (tagStyle); ios/DESIGN.md; ios/DayDo/Screens/Tasks/TaskDetailSheet.swift (tag chips); spec/openapi.yaml (/tags/{name})
- 呼叫端：updateTag: TwoDeviceConvergenceTests.swift:264 (same label and color, so unchanged). deleteTag: RolePermissionTests.swift (viewer case). TagChip: SearchScreen.swift, ComposerSheet.swift, TaskDetailSheet.swift (only the detail sheet uses neutral mode). Palette.tagStyle: TagChip plus a grep for other users.
- 邏輯位置：The LocalDayDoAPI tag section; reuse the existing project member resolution and canWriteTasks.
- 驗收：cd DayDoCore && swift test --filter RolePermissionTests && swift test --filter APITests && swift test; ios/scripts/uitest.sh build; ios/scripts/uitest.sh mac
- UI 測試：No flow change. DayDoCore tests, plus a detail-sheet screenshot with a foreign tag using C3's two-member fixture.
- 進度：已完成（2ec3bdc）；偏離：C3 的兩人共享 fixture（`DebugStubTransport.swift` 的 `-DayDoSeedSharedList`／`-DayDoSeedSharedCompleted`）所有種子任務皆為 `tags: []`，且 `DebugStubTransport.swift` 與 `DayDoFlowTests.swift` 不在 C5 檔案清單內，因此未改動該二檔、未補拍陌生標籤詳情頁截圖；另 `updateTag` 合併進既有活標籤時一併保留目標標籤原有 `label`（與顏色一致），未寫目標列 outbox，改名建新列沿用舊標籤 `sortKey` 並以 `color ?? rec.color` 決定顏色（復活軟刪列亦同），輸入空或純 `#` 標籤會拋 `DayDoError.invalid`

### U6 移除無效的「時間軸」清單視圖，「全部延到今天」合成單一元件
- 項目：B5、L5
- 依賴：C5
- 範圍：B5: remove 時間軸 from the TaskListScreen 視圖 menu and from EditListSheet (the viewOption, the timeline thumbnail branch, and constants that become unused). In EditListSheet load, map any stored viewMode other than "kanban" to "list". TaskListScreen already maps. No data migration. L5: add one PostponeOverdueButton(section:isViewerScope:) that owns the model.canPostponeOverdue check and the model.postponeOverdue(tasks:) call, rendered as Button("全部延到今天", systemImage: "arrow.uturn.forward"). Header call sites apply their own styling and .labelStyle(.titleOnly): SectionCard macHeader/padHeader/phone header and Kanban.swift. The TaskListScreen more menu uses it with its icon. Put it in SectionCard.swift to avoid a pbxproj change. ArchitectureTests guards: the literal "全部延到今天" appears in exactly one file under ios/DayDo/Screens; "timeline" is no longer a viewMode option in TaskListScreen.swift or EditListSheet.swift.
- 檔案：ios/DayDo/Screens/Tasks/TaskListScreen.swift; ios/DayDo/Screens/Lists/EditListSheet.swift; ios/DayDo/Screens/Tasks/SectionCard.swift; ios/DayDo/Screens/Tasks/Kanban.swift; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift
- 呼叫端：model.canPostponeOverdue / postponeOverdue (AppModel ~:927-940) are used only at the five sites. ArchitectureTests anchors on SectionCard (body requires 'if isRegular' and forbids 'if Platform.isMac'; arrangeDraggable rule) and EditListSheet (hex/badge allowlists); keep them. Server/MCP may still accept viewMode 'timeline' (out of scope).
- 邏輯位置：The permission rule stays in AppModel.canPostponeOverdue; the UI is one PostponeOverdueButton.
- 驗收：cd DayDoCore && swift test --filter ArchitectureTests; ios/scripts/uitest.sh build; ios/scripts/uitest.sh mac; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testSmartTodayOverdueViewerOnlyHidesPostpone -only-testing:DayDoUITests/DayDoFlowTests/testSmartTodayOverdueMixedPostponesOnlyEditable; ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoIPadTests/testIPadCustomListKanbanView
- UI 測試：Existing DayDoFlowTests/testSmartTodayOverdueViewerOnlyHidesPostpone, testSmartTodayOverdueMixedPostponesOnlyEditable (iPhone) and DayDoIPadTests/testIPadCustomListKanbanView. Mac header via the ios:verify skill.
- 進度：已完成（commit 見 git log 最新一筆「U6」）。偏離：無。未實測：Mac 標頭只做編譯（uitest.sh mac），沒走 ios:verify 截圖；EditListSheet 舊 timeline 值載入時映射成 list。

### C6 清單分段內拖曳手動排序任務
- 項目：L3
- 依賴：U6
- 範圍：API: add reorderTask(id:afterTaskId:beforeTaskId:) to DayDoAPI and LocalDayDoAPI, next to moveProject and following its pattern. moveTask already means changing project, so do not use that name. It requires write permission and sets newKey = SortKey.between(after?.sortKey, before?.sortKey). It throws invalid unless after < before, and does nothing if the task already sits between them. Saves through saveTask/Outbox. The valid-target rule lives in a pure helper TaskGrouping.reorderNeighbors(in:moving:toIndex:day:) -> (after, before)?. A drop is valid only inside the moving task's tie bucket under sortForDay: same clipped start minute (or both untimed) and same priority. Allowed sections: .today, .tomorrow, .day, .noDate. Kanban is out of scope. UI: in SectionCard, widen the existing .arrangeDraggable(CalendarArrangeDragPayload…) from Mac-only to iPhone and iPad for editable rows in allowed sections, and add a row-level dropDestination → reorderNeighbors → AppModel.reorderTask (thin wrapper through perform). On Mac, dragging to the today timeline must keep working. On iPhone, the context menu and tap-to-open must keep working. Spec: openapi /tasks/{task_id}/reorder (reorder_task, after_task_id/before_task_id). No server or MCP change.
- 檔案：DayDoCore/Sources/DayDoCore/API/DayDoAPI.swift; DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift (new func next to moveProject); DayDoCore/Sources/DayDoCore/Domain/Grouping.swift; DayDoCore/Tests/DayDoCoreTests/APITests.swift; DayDoCore/Tests/DayDoCoreTests/DomainTests.swift; ios/DayDo/App/AppModel.swift; ios/DayDo/Screens/Tasks/SectionCard.swift; ios/DayDoUITests/DayDoFlowTests.swift; spec/openapi.yaml; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift (only if the SectionCard arrangeDraggable Mac-only rule must change)
- 呼叫端：New symbols only. CalendarArrangeDragPayload (CalendarArrangePanel.swift) drop sites in CalendarMonth, TimeGrid, WeekAgendaGrid and MacTodayTimeline must still accept list-row drags on Mac. ArchitectureTests has an arrangeDraggable rule on SectionCard (~:3593); update it consciously. TaskGrouping.sortForDay callers are unchanged.
- 邏輯位置：sortKey math in LocalDayDoAPI.reorderTask (the moveProject pattern); neighbor validity in TaskGrouping next to sortForDay.
- 驗收：cd DayDoCore && swift test --filter APITests && swift test --filter DomainTests && swift test; ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testDragReorderWithinSection; ios/scripts/uitest.sh mac; full ios/scripts/uitest.sh ipad before merge
- UI 測試：New DayDoFlowTests/testDragReorderWithinSection (iphone, press(forDuration:thenDragTo:), order persists after relaunch). Full ipad suite before merge. Mac reorder and drag to the timeline via the ios:verify skill.
- 進度：未開始

### U8 iPhone/iPad 任務列左右滑動動作（與 DrawerView 共用滑動元件）
- 項目：L2
- 依賴：C6
- 範圍：Extract DrawerView's private SwipeableListRow (typed to Project) into a shared generic ios/DayDo/Components/SwipeActionRow.swift. It takes an id, a shared swipedId binding (one open row at a time) and leading/trailing action lists. DrawerView keeps its exact behavior: 置頂/編輯/刪除 stops, activeDrag, scroll-close. TaskRow phoneBody and padBody get these actions:
- right swipe: 完成, through the occurrence-safe toggleComplete path the checkbox uses
- left swipe: 日期 (opens the date panel through the existing path), 移到清單 (existing move flow), 刪除 (model.deleteTask with the existing confirmation)
Swipes are off in trash, viewer lists and Kanban. Never on Mac: macBody is separate, and phone/pad bodies get no Platform.isMac. swipedId lives in the list container (SectionCard/TaskListScreen), and only containers that pass the binding enable swipe. Read ios/MOTION.md (Motion.rowSwipe). New colors go into DESIGN.md and Theme.swift next to swipePin/swipeEdit/swipeDelete. Resolve conflicts with the phone edge-drawer drag (RootView edgeDrawerDrag), iPad padPanelSwipeDismiss, vertical scroll and C6's new iPhone/iPad arrangeDraggable on the same rows. Use minimumDistance plus a horizontal-dominance check.
- 檔案：ios/DayDo/Components/SwipeActionRow.swift (NEW; cd ios && xcodegen generate, commit pbxproj); ios/DayDo.xcodeproj/project.pbxproj; ios/DayDo/Screens/Drawer/DrawerView.swift; ios/DayDo/Screens/Tasks/TaskRow.swift; ios/DayDo/Screens/Tasks/SectionCard.swift; ios/DayDo/Theme/Theme.swift; ios/DESIGN.md; ios/DayDoUITests/DayDoFlowTests.swift; ios/DayDoUITests/DayDoIPadTests.swift; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift
- 呼叫端：SwipeableListRow: only DrawerView.swift. ArchitectureTests reads DrawerView.swift ('struct DrawerView', no 'sidebar.calendar'/'func tabRow(', anchors 'func row(icon: some View' … 'func folderRow('), TaskRow (macBody/padBody anchors 'private var padBody: some View') and SectionCard rules. TaskRow is used in SectionCard, Kanban, search and calendar arrange lists.
- 邏輯位置：Shared SwipeActionRow in ios/DayDo/Components; actions call the existing AppModel methods.
- 驗收：cd DayDoCore && swift test --filter ArchitectureTests; ios/scripts/uitest.sh build; ios/scripts/uitest.sh mac; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testDrawerSwipePinAndDelete -only-testing:DayDoUITests/DayDoFlowTests/testTaskRowSwipeCompleteAndDelete -only-testing:DayDoUITests/DayDoFlowTests/testDragReorderWithinSection; ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoIPadTests/testIPadTaskRowSwipeActions -only-testing:DayDoUITests/DayDoIPadTests/testIPadPanelSwipeCoordinateSpaceAndDisabledWhileEditingOrOnSubpages; then full ipad suite
- UI 測試：Existing DayDoFlowTests/testDrawerSwipePinAndDelete and DayDoIPadTests/testIPadPanelSwipeCoordinateSpaceAndDisabledWhileEditingOrOnSubpages; new DayDoFlowTests/testTaskRowSwipeCompleteAndDelete (iPhone) and DayDoIPadTests/testIPadTaskRowSwipeActions (iPad), both with shot(); also rerun testDragReorderWithinSection (C6). Mac: no swipe.
- 進度：未開始

### U7 快速新增辨識自然語言日期（中文優先）
- 項目：L1
- 依賴：U8
- 範圍：New pure DayDoCore QuickAddParser.parse(_ text:, today: LocalDay) -> (title, draft: DateDraft?, match: Range?).
- Chinese: 今天/明天/後天/大後天; 週X/星期X/禮拜X (next occurrence; document the today rule); 下週X; M/D and M月D日 (rolls to next year if past); 上午/下午/晚上 + N點 / N點半 / N:MM; bare N點.
- English basics: today, tomorrow, mon…sun, next mon, at 3pm, 3:30pm.
- Results: timed → allDay=false, start=end minutes, device time zone stamped (stampTimeZoneIfFloating, wall-clock rule). Date-only → all-day. The recognized span is removed from the title. No match → title unchanged, draft nil.
- No #tag, !priority or ^list parsing.
Use: ComposerSheet shows the recognized date as a small hint under the title (tap to dismiss) and applies it on submit only when the user has not set a date in the sheet. The TaskListScreen quick-add bar shows the same hint, and submitQuickAdd passes the schedule through AppModel.createQuickTask(title:in:schedule:) (new optional parameter that overrides the default day). Covers iPhone, iPad and Mac.
- 檔案：DayDoCore/Sources/DayDoCore/Domain/QuickAddParser.swift (NEW); DayDoCore/Tests/DayDoCoreTests/QuickAddParserTests.swift (NEW); ios/DayDo/Screens/Tasks/ComposerSheet.swift; ios/DayDo/Screens/Tasks/TaskListScreen.swift (quickAddBar, submitQuickAdd); ios/DayDo/App/AppModel.swift (createQuickTask); ios/DayDoTests/AppModelTests.swift; ios/DayDoUITests/DayDoFlowTests.swift
- 呼叫端：createQuickTask: TaskListScreen.swift:429, AppModelTests.swift (~:2405, :2409). The ComposerSheet submit path (createTask via DateDraft, including C3's repeatFrom). DateDraft.schedule.
- 邏輯位置：Pure parser in DayDoCore Domain next to DateDraft; the App displays and passes it through.
- 驗收：cd DayDoCore && swift test --filter QuickAddParserTests && swift test; ios/scripts/uitest.sh build; ios/scripts/uitest.sh mac; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testComposerNaturalLanguageDate -only-testing:DayDoUITests/DayDoFlowTests/testComposerDurationTask; ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoFlowTests/testComposerNaturalLanguageDate
- UI 測試：New DayDoFlowTests/testComposerNaturalLanguageDate (iPhone + iPad, shot): '明天下午3點 買菜' → 買菜 tomorrow 15:00, plus the quick-add bar case. Regression testComposerDurationTask. Mac quick-add bar via ios:verify.
- 進度：未開始

### U1 Widget 今天資料：listSections 接受日期參數（去掉重複的今天規則），今天已完成的任務以刪除線排在最後
- 項目：W6、W3
- 依賴：U7
- 範圍：W6: DayDoAPI.listSections gains an optional `today: LocalDay?` (nil = device today). The widget's midnight snapshot then calls listSections(.smart(.today), today: tomorrow) instead of re-implementing the showInSmart=='all' filter and TaskGrouping.sections in WidgetData.swift. LocalDayDoAPI.listSections uses that day for grouping and for completedToday. Dedupe reads: WidgetTodayByListData.load/loadTimeline calls listProjects again on top of WidgetTodayData; pass the projects already fetched through.
W3: WidgetTodayData.completedItems comes from the .completed section of listSections(.smart(.today)), today only. TodayWidgetView (all families) and TodayByListWidgetView render it after the active rows with strikethrough and a checked box, which makes the existing ToggleTaskCompletionIntent un-complete path reachable. On overflow, completed rows are cut first. They do not count toward AccessorySummary, WidgetTodayByListData.totalCount or the +N badges. Do not touch the Next/Calendar loaders (U9 does).
- 檔案：DayDoCore/Sources/DayDoCore/API/DayDoAPI.swift (protocol requirement and convenience overloads); DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift (listSections, completedToday); DayDoCore/Sources/DayDoCore/Domain/WidgetData.swift (WidgetTodayData, WidgetTodayByListData); ios/DayDoWidgets/Views/TodayWidgetView.swift; ios/DayDoWidgets/Views/TodayByListWidgetView.swift; ios/DayDoWidgets/DayDoWidgetsBundle.swift (placeholder inits, providers); DayDoCore/Tests/DayDoCoreTests/WidgetDataTests.swift; DayDoCore/Tests/DayDoCoreTests/APITests.swift; ios/DayDoTests/WidgetSnapshotTests.swift; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift
- 呼叫端：listSections(: ios/DayDo/Screens/Tasks/TaskListScreen.swift, ios/DayDoTests/AppModelTests.swift, DayDoCore APITests.swift, ArchitectureTests.swift (~:554-563 asserts listSections(.smart(.all)) delegates to fetchActive via TaskQuery(memberId:); keep that text), WidgetData.swift, DayDoAPI.swift. Only conformer: LocalDayDoAPI. WidgetTodayData/WidgetTodayByListData init/build/load/loadTimeline: DayDoWidgetsBundle.swift providers, WidgetSnapshotTests, WidgetDataTests.
- 邏輯位置：Smart-list rule only in LocalDayDoAPI.listSections + TaskGrouping.sections; widget data shaping in Domain/WidgetData.swift; views only render.
- 驗收：cd DayDoCore && swift test --filter WidgetDataTests && swift test --filter APITests && swift test; ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoTests/WidgetSnapshotTests; ios/scripts/uitest.sh mac; ArchitectureTests guard: WidgetData.swift contains no `showInSmart == "all"` or its own TaskGrouping.sections(for: .smart(.today) call
- UI 測試：DayDoTests/WidgetSnapshotTests (extend testRenderAllNineWidgetLayoutsWithDemoData with completed-today rows). Mac has no widgets; compile only.
- 進度：未開始

### U2 可設定的「清單」Widget（AppIntentConfiguration）＋ daydo://project/<id> 深連結
- 項目：W1
- 依賴：U1
- 範圍：Add one configurable widget, DayDoListWidget, using AppIntentConfiguration with a WidgetConfigurationIntent. Its list AppEntity offers every non-archived project plus 今天/明天/最近7天/指派給我, and its EntityQuery reads WidgetStoreReader.openAPI() → listProjects. Data comes from api.listSections(scope). Generalize U1's WidgetTodayData builder so a project scope keeps all active date sections: overdue goes to overdueItems; other sections become rows whose timeLabel is the date label. No parallel type. Rows reuse TodayWidgetView with a title parameter. WidgetDeepLink gains .project(String) (daydo://project/<id>) and a compose-in-list variant (daydo://compose/<projectId>); update url/init(url:) and the doc comment. AppModel.applyWidgetDeepLink:
- .project → drawer closed, tasks tab, scope .project(id) if it exists, else .smart(.today)
- compose-in-list → openComposer(ComposeRequest(projectId:)), with the same hasActiveRootSheet/pending handling as openComposeFromWidget and the Mac quick-add branch
In TodayByListWidgetView, the group title and its +N link to .project(id). In the list widget, compose targets that list, or the default list for smart scopes. Viewer lists get no compose button and no checkbox.
- 檔案：ios/DayDoWidgets/DayDoWidgetsBundle.swift; ios/DayDoWidgets/ListWidgetIntent.swift (NEW; cd ios && xcodegen generate, commit pbxproj); ios/DayDo.xcodeproj/project.pbxproj; ios/DayDoWidgets/Views/TodayWidgetView.swift; ios/DayDoWidgets/Views/TodayByListWidgetView.swift; ios/DayDoWidgets/Views/WidgetTheme.swift (WidgetComposeLink projectId); DayDoCore/Sources/DayDoCore/Domain/WidgetData.swift; ios/DayDo/App/AppModel.swift (applyWidgetDeepLink, openComposeFromWidget); DayDoCore/Tests/DayDoCoreTests/WidgetDataTests.swift; ios/DayDoTests/WidgetSnapshotTests.swift; ios/DayDoTests/AppModelTests.swift; ios/DayDoUITests/DayDoFlowTests.swift
- 呼叫端：WidgetDeepLink usages (every switch must handle the new cases): AppModel.applyWidgetDeepLink, ios/DayDo/App/QuickAddControlIntent.swift (QuickAddTarget.deepLink), ios/DayDo/App/DayDoApp.swift (pass-through ~:79, :192), ios/DayDoTests/AppModelTests.swift, ios/DayDoUITests/DayDoFlowTests.swift, and Link(destination:) sites in TodayWidgetView, TodayByListWidgetView, NextWidgetView, CalendarWidgetView, WeekWidgetView, MonthAgendaWidgetView, QuickCaptureWidgetView, WidgetTheme. WidgetComposeLink: TodayWidgetView, TodayByListWidgetView.
- 邏輯位置：Deep-link parsing in DayDoCore WidgetDeepLink; list data via api.listSections and the U1 builder; navigation in AppModel.applyWidgetDeepLink.
- 驗收：cd DayDoCore && swift test --filter WidgetDataTests && swift test; cd ios && xcodegen generate; ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoTests/WidgetSnapshotTests -only-testing:DayDoTests/AppModelTests; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testWidgetDeepLinkOpensTaskDetailAndTabs; ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoFlowTests/testWidgetDeepLinkOpensTaskDetailAndTabs; ios/scripts/uitest.sh mac
- UI 測試：Extend DayDoFlowTests/testWidgetDeepLinkOpensTaskDetailAndTabs (iPhone + iPad) with project and compose-in-list links; WidgetSnapshotTests for the new widget.
- 進度：未開始

### U3 控制中心加「今天」「日曆」，Widget 支援 tinted/accented 呈現
- 項目：W4、W5
- 依賴：U2
- 範圍：W4: add QuickAddTarget cases .today and .calendar (deepLink → WidgetDeepLink.today / .calendar(nil)). Register two ControlWidgets next to DayDoQuickAddControlWidget with distinct kinds, titles and SF symbols. Keep the #if os(iOS) && !targetEnvironment(macCatalyst) gate and the OpenIntent pattern. W5: home-screen widgets read @Environment(\.widgetRenderingMode). Add .widgetAccentable() to titles, checkboxes, the compose button and key glyphs where missing (TodayByList, Calendar, Week, MonthAgenda, QuickCapture). In .accented mode, project color bars and event chips use opacity steps or an outline so they stay distinguishable. .fullColor is unchanged. New values go in as WidgetTheme/DESIGN.md tokens.
- 檔案：ios/DayDo/App/QuickAddControlIntent.swift; ios/DayDoWidgets/DayDoWidgetsBundle.swift; ios/DayDoWidgets/Views/TodayWidgetView.swift; ios/DayDoWidgets/Views/TodayByListWidgetView.swift; ios/DayDoWidgets/Views/NextWidgetView.swift; ios/DayDoWidgets/Views/CalendarWidgetView.swift; ios/DayDoWidgets/Views/WeekWidgetView.swift; ios/DayDoWidgets/Views/MonthAgendaWidgetView.swift; ios/DayDoWidgets/Views/QuickCaptureWidgetView.swift; ios/DayDoWidgets/Views/WidgetTheme.swift; ios/DESIGN.md; ios/DayDoTests/WidgetSnapshotTests.swift
- 呼叫端：QuickAddTarget compiles into both the DayDo and DayDoWidgets targets (ios/project.yml). WidgetControlRouter.dispatch → AppModel.handleWidgetDeepLink already handles .today/.calendar. Every switch over QuickAddTarget must handle the new cases.
- 邏輯位置：Existing OpenQuickAddIntent + WidgetControlRouter; tokens in WidgetTheme.swift.
- 驗收：ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoTests/WidgetSnapshotTests; ios/scripts/uitest.sh mac; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testWidgetDeepLinkOpensTaskDetailAndTabs
- UI 測試：No automated Control Center or tinted test is possible. Snapshot tests (add an accented render if widgetRenderingMode can be injected; otherwise say so) and a manual tinted home-screen check, or report it as not tested.
- 進度：未開始

### U4 背景重新整理（BGAppRefresh）：拉推同步後重載 Widget
- 項目：W2
- 依賴：U3
- 範圍：Register an app-refresh background task on iOS/iPadOS only (compiled out on Catalyst). When signed in with sync enabled, it resumes DB access, runs AppModel.runSyncNow() (pull+push), calls WidgetCenter.shared.reloadAllTimelines(), then re-suspends DB access before completing. On expiration it cancels the sync and re-suspends. Never leave SQLite open in the background (0xdead10cc, DayDoCore/AGENTS.md). Schedule the next BGAppRefreshTaskRequest (~30-60 min) on entering background, through AppLifecycleCoordinator.handleDidEnterBackground / DayDoApp.handleScenePhaseChange. Do NOT add .onChange(of: scenePhase) to DayDoApp (ArchitectureTests forbids it). Prefer .backgroundTask(.appRefresh(id)) on the WindowGroup if it passes the appCheck; else BGTaskScheduler.register in init. Info.plist: UIBackgroundModes [fetch], BGTaskSchedulerPermittedIdentifiers [<bundle>.refresh]. DatabaseSuspensionCoordinator gets a small begin/end background-work API so the re-suspend rule lives in one place. Unit test it with the injectable suspend/resume closures. The handleWidgetMutation isBackgrounded guard stays.
- 檔案：ios/DayDo/Info.plist; ios/DayDo/App/DayDoApp.swift; ios/DayDo/App/AppLifecycleCoordinator.swift; ios/DayDo/App/DatabaseSuspensionCoordinator.swift; ios/DayDo/App/AppModel.swift (backgroundRefresh() entry); ios/DayDoTests/BackgroundRefreshTests.swift (NEW; xcodegen generate + commit pbxproj) or ios/DayDoTests/AppModelTests.swift; ios/DayDo.xcodeproj/project.pbxproj; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift (only if plist assertions need updating)
- 呼叫端：DatabaseSuspensionCoordinator.enterBackground/leaveBackground: DayDoApp.handleScenePhaseChange, AppLifecycleCoordinator. runSyncNow/triggerSyncNow: AppModel internal + DayDoApp. ArchitectureTests (~3720-3752) reads Info.plist and DayDoApp.swift (appCheck).
- 邏輯位置：Suspension rules in DatabaseSuspensionCoordinator; lifecycle in AppLifecycleCoordinator; sync in AppModel.runSyncNow.
- 驗收：ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoTests/BackgroundRefreshTests -only-testing:DayDoTests/AppModelTests; cd DayDoCore && swift test --filter ArchitectureTests; ios/scripts/uitest.sh mac
- UI 測試：None. The real BG launch is reported as not tested (needs a device or _simulateLaunchForTaskWithIdentifier).
- 進度：未開始

### U5 Mac 選單列「任務」：完成／今天／明天／下週／清除日期／優先級／刪除
- 項目：L4
- 依賴：U4
- 範圍：Add CommandMenu("任務") inside `if Platform.isMac` in DayDoApp.commands. It acts on model.selectedTaskId and is disabled when nothing is selected, for viewer lists, in trash, when signed out, or with hasActiveRootSheet. Items: 完成 (toggleSelectedTaskCompletion), 今天/明天/下週一/清除日期, 優先級 0/1/3/5, 刪除 (deleteSelectedTask). Move the date and priority logic that sits view-locally in the TaskRow context menu (setDay, nextMonday, schedule = .clear, priority menu) into AppModel: setTaskDay(id:_:), clearTaskDate(id:), setTaskPriority(id:_:). Both menus call them; no second copy. Space/Return/Delete belong to SelectionShortcutBridge. Either show them without keyboardShortcut, or move ownership to the menu and drop them from the bridge; pick one owner. Cmd-T is taken (回到今天), so check against CommandMenu 前往.
- 檔案：ios/DayDo/App/DayDoApp.swift (.commands); ios/DayDo/App/AppModel.swift; ios/DayDo/Screens/Tasks/TaskRow.swift (context menu); ios/DayDo/Screens/Root/SelectionShortcutBridge.swift (only if shortcut ownership moves); ios/DayDoTests/AppModelTests.swift; DayDoCore/Tests/DayDoCoreTests/ArchitectureTests.swift (keep the appCheck + TaskRow assertions passing)
- 呼叫端：TaskRow helpers setDay/nextMonday and the model.updateTask(id) closure form; RootView.swift bridge closures (toggleSelectedTaskCompletion, deleteSelectedTask); ArchitectureTests TaskRow rules.
- 邏輯位置：AppModel task actions are the single home for set day, clear date and priority.
- 驗收：ios/scripts/uitest.sh mac; ios/scripts/uitest.sh build; ios/scripts/uitest.sh iphone -only-testing:DayDoTests/AppModelTests; cd DayDoCore && swift test --filter ArchitectureTests
- UI 測試：Mac: manual via ios:verify (select a task, run each item, screenshot). iPhone/iPad: context-menu refactor only, covered by AppModelTests.
- 進度：未開始

### U9 日曆與 Widget 顯示重複任務未來的發生日（僅顯示，點擊開原任務）
- 項目：D2
- 依賴：U5、C1、C2、U1、U3
- 範圍：One pure DayDoCore function in CalendarProjection: projectedOccurrences(of:in range:cap:) -> [TodoTask]. For each active task with a parseable repeat and a schedule, walk C1's Recurrence.nextOccurrence/next(after:) from the stored start and return copies shifted to each later occurrence in range. The stored occurrence is excluded. Duration, multi-day span and wall-clock minutes are kept via LocalDay + minutes, not midnight+offset. The copy keeps the task id. A per-task cap applies. UNTIL is respected; COUNT is rejected on write by C1, so don't handle it. repeatFrom == 'completion' (C2) is skipped. Fetching: fetchActive filters by stored-schedule overlap, so callers also load active repeating tasks starting on or before range.upperBound (listTasks with repeat != nil, honoring project/member filters and hide-completed) and merge the projections. Identity: key multi-day ForEach lists by (id, startDay) where two occurrences can coexist (CalendarScreen agenda, WeekAgendaGrid, widget Event/TimedItem ids). Provide a ProjectedKey (taskId+startDay) set. Projected items get no checkbox, no toggle, no drag/resize/arrange and no widget ToggleTaskCompletionIntent, and render in the secondary or dimmed style (DESIGN.md token if new). Apply in CalendarScreen.load (month, week, 3日, 日, list, year), WidgetCalendarData.loadTimeline and WidgetNextData.loadTimeline. MacTodayTimeline and TimeBlockEditor are out of scope.
- 檔案：DayDoCore/Sources/DayDoCore/Domain/CalendarProjection.swift; DayDoCore/Sources/DayDoCore/Domain/WidgetData.swift (WidgetNextData, WidgetCalendarData, Event/TimedItem identity); DayDoCore/Tests/DayDoCoreTests/CalendarProjectionTests.swift; DayDoCore/Tests/DayDoCoreTests/WidgetDataTests.swift; ios/DayDo/Screens/Calendar/CalendarScreen.swift; ios/DayDo/Screens/Calendar/CalendarMonth.swift; ios/DayDo/Screens/Calendar/TimeGrid.swift; ios/DayDo/Screens/Calendar/WeekAgendaGrid.swift; ios/DayDo/Screens/Calendar/CalendarMacSidebar.swift (if it lists tasks); ios/DayDoWidgets/Views/NextWidgetView.swift; ios/DayDoWidgets/Views/CalendarWidgetView.swift; ios/DayDoWidgets/Views/WeekWidgetView.swift; ios/DayDoWidgets/Views/MonthAgendaWidgetView.swift; ios/DESIGN.md + Theme.swift if a token is new; ios/DayDoUITests/DayDoFlowTests.swift; ios/DayDoTests/WidgetSnapshotTests.swift
- 呼叫端：listTasks(TaskQuery(from:to:)): CalendarScreen.swift (changed), MacTodayTimeline.swift and TimeBlockEditor.swift (unchanged), WidgetData WidgetNextData/WidgetCalendarData.loadTimeline (changed). Calendar task taps in TimeGrid and WeekAgendaGrid (openTask(task.id) works with the kept id). Drag paths: CalendarScheduleEdits (TimeGrid), CalendarArrangePanel arrangeDraggable, and C6's list drop. Recurrence API from C1 and repeatFrom from C2.
- 邏輯位置：DayDoCore CalendarProjection is the single expansion rule shared by calendar and widgets, on top of C1's next-occurrence function.
- 驗收：cd DayDoCore && swift test --filter CalendarProjectionTests && swift test --filter WidgetDataTests && swift test; ios/scripts/uitest.sh build; ios/scripts/uitest.sh mac; ios/scripts/uitest.sh iphone -only-testing:DayDoUITests/DayDoFlowTests/testCalendarShowsFutureRepeatOccurrences -only-testing:DayDoUITests/DayDoFlowTests/testCalendarViews; ios/scripts/uitest.sh ipad -only-testing:DayDoUITests/DayDoFlowTests/testCalendarShowsFutureRepeatOccurrences -only-testing:DayDoUITests/DayDoIPadTests/testIPadMonthCalendarLayoutSelectionInspectorAndDenseOverflow; ios/scripts/uitest.sh iphone -only-testing:DayDoTests/WidgetSnapshotTests; full ipad suite before merge
- UI 測試：New DayDoFlowTests/testCalendarShowsFutureRepeatOccurrences (iPhone + iPad, shot). Existing testCalendarViews, DayDoIPadTests/testIPadMonthCalendarLayoutSelectionInspectorAndDenseOverflow, WidgetSnapshotTests. Mac month grid via ios:verify.
- 進度：未開始
