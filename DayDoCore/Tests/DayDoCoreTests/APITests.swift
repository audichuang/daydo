import Foundation
import GRDB
import Testing
@testable import DayDoCore

/// 2026-11-15 12:00 in Taipei (a Sunday, matching the design mock data).
let noon = LocalDay("2026-11-15")!.date(minute: 720, in: taipei)

func makeAPI(now: Date = noon) async throws -> LocalDayDoAPI {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-tests-\(UUID().uuidString)")
    let api = LocalDayDoAPI(database: try .inMemory(), clock: .fixed(now, timeZone: taipei), attachmentsDirectory: dir)
    try await api.bootstrap()
    return api
}

@Suite struct APITests {
    @Test func bootstrapCreatesInboxAndListsOnce() async throws {
        let api = try await makeAPI()
        try await api.bootstrap()
        let projects = try await api.listProjects(includeArchived: false)
        #expect(projects.first?.isInbox == true)
        #expect(projects.map(\.name) == ["收件匣", "工作", "個人", "購物"])
        #expect(try await api.listMembers().count == 1)
    }

    @Test func createTaskWithTickTickFields() async throws {
        let api = try await makeAPI()
        let work = try await api.listProjects(includeArchived: false)[1]
        let t = try await api.createTask(CreateTaskInput(
            projectId: work.id, title: "準備週一產品會議簡報", content: "重點放在 Q4", priority: .high,
            start: "2026-11-15T18:00:00+0800", due: "2026-11-15T18:30:00+0800", timeZone: "Asia/Taipei",
            reminder: "TRIGGER:-PT15M", subtasks: ["整理上週數據", "更新路線圖頁面"], tags: ["#會議", "Q4"]))
        #expect(t.priority == .high)
        #expect(t.schedule?.startMinute == 1080)
        #expect(t.reminders == ["TRIGGER:-PT15M"])
        #expect(t.items.map(\.title) == ["整理上週數據", "更新路線圖頁面"])
        #expect(t.tags == ["會議", "q4"])
        #expect(try await api.listTags().map(\.label) == ["會議", "Q4"])
        let defaultInbox = try await api.createTask(CreateTaskInput(title: "隨手記"))
        #expect(defaultInbox.projectId == (try await api.listProjects(includeArchived: false)[0].id))
    }

    @Test func remindersNeedADate() async throws {
        let api = try await makeAPI()
        await #expect(throws: DayDoError.self) {
            _ = try await api.createTask(CreateTaskInput(title: "x", reminder: "TRIGGER:-PT15M"))
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.createTask(CreateTaskInput(title: "x", start: "2026-11-15", reminder: "bogus"))
        }
    }

    @Test func updatePatchSemantics() async throws {
        let api = try await makeAPI()
        let t = try await api.createTask(CreateTaskInput(title: "週會", start: "2026-11-16T10:00", due: "2026-11-16T11:00", reminders: ["TRIGGER:PT0S"], repeat: "RRULE:FREQ=WEEKLY"))
        var u = UpdateTaskInput(taskId: t.id)
        u.title = "週會（改）"
        let u1 = try await api.updateTask(u)
        #expect(u1.schedule == t.schedule)
        #expect(u1.repeat == "RRULE:FREQ=WEEKLY")
        // Clearing the date also clears reminders and repeat.
        var c = UpdateTaskInput(taskId: t.id)
        c.start = .clear
        let u2 = try await api.updateTask(c)
        #expect(u2.schedule == nil && u2.reminders.isEmpty && u2.repeat == nil)
        // JSON decoding distinguishes absent / null.
        let json = #"{"task_id":"\#(t.id)","start":"2026-11-20","repeat":null}"#
        let decoded = try DayDoJSON.decoder.decode(UpdateTaskInput.self, from: Data(json.utf8))
        #expect(decoded.start == .set("2026-11-20"))
        #expect(decoded.repeat == .clear)
        #expect(decoded.due == .unset)
        let u3 = try await api.updateTask(decoded)
        #expect(u3.schedule == .allDay(LocalDay("2026-11-20")!))
    }

    @Test func completingRepeatingTaskAdvances() async throws {
        let api = try await makeAPI()
        let t = try await api.createTask(CreateTaskInput(title: "繳帳單", start: "2026-11-15", repeat: "RRULE:FREQ=MONTHLY;BYMONTHDAY=15", subtasks: ["a"]))
        _ = try await api.updateChecklistItem(id: t.items[0].id, title: nil, done: true)
        let done = try await api.completeTask(id: t.id)
        #expect(done.isCompleted && done.id != t.id && done.repeat == nil)
        let next = try await api.getTask(id: t.id)
        #expect(!next.isCompleted)
        #expect(next.schedule?.startDay == LocalDay("2026-12-15"))
        #expect(next.items.allSatisfy { !$0.isDone })
    }

    @Test func repeatValidationRejectsUnsupportedPartsAndAcceptsUntil() async throws {
        let api = try await makeAPI()
        for bad in [
            "RRULE:FREQ=WEEKLY;COUNT=3",
            "RRULE:FREQ=WEEKLY;BYDAY=2TU",
            "RRULE:FREQ=MONTHLY;BYDAY=-1FR",
            "RRULE:FREQ=MONTHLY;BYSETPOS=1;BYDAY=MO",
            "RRULE:FREQ=YEARLY;BYMONTH=1",
            "RRULE:FREQ=YEARLY;BYYEARDAY=1",
            "RRULE:FREQ=WEEKLY;WKST=MO",
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=-1",
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=0",
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=32",
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15",
            "RRULE:FREQ=DAILY;INTERVAL=1000",
            "RRULE:FREQ=DAILY;UNTIL=20260230",
        ] {
            await #expect(throws: DayDoError.self) {
                _ = try await api.createTask(CreateTaskInput(title: "x", start: "2026-11-15", repeat: bad))
            }
        }

        let created = try await api.createTask(CreateTaskInput(title: "有限重複", start: "2026-11-15", repeat: "FREQ=DAILY;UNTIL=20261116T235959Z"))
        #expect(created.repeat == "RRULE:FREQ=DAILY;UNTIL=20261116")

        // updateTask also enforces strict writable validation.
        var badUpdate = UpdateTaskInput(taskId: created.id)
        badUpdate.repeat = .set("RRULE:FREQ=WEEKLY;COUNT=2")
        await #expect(throws: DayDoError.self) {
            _ = try await api.updateTask(badUpdate)
        }
    }

    @Test func completingRepeatingTaskPastUntilCompletesOriginalWithoutClone() async throws {
        let api = try await makeAPI()
        let t = try await api.createTask(CreateTaskInput(
            title: "吃藥",
            start: "2026-11-15",
            repeat: "RRULE:FREQ=DAILY;UNTIL=20261116",
            subtasks: ["早", "晚"]
        ))
        _ = try await api.updateChecklistItem(id: t.items[0].id, title: nil, done: true)

        // First completion: next occurrence 2026-11-16 is <= UNTIL, so it clones and advances.
        let firstDone = try await api.completeTask(id: t.id)
        #expect(firstDone.id != t.id && firstDone.isCompleted)
        let advanced = try await api.getTask(id: t.id)
        #expect(!advanced.isCompleted)
        #expect(advanced.schedule?.startDay == LocalDay("2026-11-16"))
        #expect(advanced.items.allSatisfy { !$0.isDone })

        // Mark one checklist item done on the final occurrence, then complete: next (11-17) is past UNTIL.
        _ = try await api.updateChecklistItem(id: advanced.items[0].id, title: nil, done: true)
        let finalDone = try await api.completeTask(id: t.id)
        #expect(finalDone.id == t.id)
        #expect(finalDone.isCompleted)
        #expect(finalDone.items[0].isDone)
        #expect(!finalDone.items[1].isDone)

        // No extra clone was created on the final completion (only the first clone + the original).
        let completed = try await api.getCompletedTasks(projectId: nil, limit: 50)
        #expect(Set(completed.map(\.id)) == Set([firstDone.id, t.id]))
    }

    @Test func completingLegacyOrdinalByDayRuleStillRepeats() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-tests-\(UUID().uuidString)")
        let db = try AppDatabase.inMemory()
        let api = LocalDayDoAPI(database: db, clock: .fixed(noon, timeZone: taipei), attachmentsDirectory: dir)
        try await api.bootstrap()
        let t = try await api.createTask(CreateTaskInput(title: "舊規則", start: "2026-11-15", repeat: "RRULE:FREQ=WEEKLY"))
        // Simulate a legacy rule already stored before strict write validation.
        try await db.writer.write { conn in
            try conn.execute(sql: "UPDATE task SET repeatRule = 'RRULE:FREQ=WEEKLY;BYDAY=2TU' WHERE id = ?", arguments: [t.id])
        }
        let done = try await api.completeTask(id: t.id)
        #expect(done.id != t.id && done.isCompleted)
        let next = try await api.getTask(id: t.id)
        #expect(!next.isCompleted)
        #expect(next.schedule?.startDay == LocalDay("2026-11-17")) // Tuesday
    }

    @Test func duplicatingTaskWithLegacyRuleSucceeds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-tests-\(UUID().uuidString)")
        let db = try AppDatabase.inMemory()
        let api = LocalDayDoAPI(database: db, clock: .fixed(noon, timeZone: taipei), attachmentsDirectory: dir)
        try await api.bootstrap()
        let t = try await api.createTask(CreateTaskInput(title: "舊規則", start: "2026-11-15", repeat: "RRULE:FREQ=WEEKLY"))
        // Legacy rules synced from older MCP writes, before strict write validation.
        for (legacy, normalized) in [("RRULE:FREQ=WEEKLY;BYDAY=2TU", "RRULE:FREQ=WEEKLY;BYDAY=TU"),
                                     ("RRULE:FREQ=WEEKLY;COUNT=3", "RRULE:FREQ=WEEKLY")] {
            try await db.writer.write { conn in
                try conn.execute(sql: "UPDATE task SET repeatRule = ? WHERE id = ?", arguments: [legacy, t.id])
            }
            let copy = try await api.createTask(CreateTaskInput(duplicating: try await api.getTask(id: t.id)))
            #expect(copy.id != t.id)
            #expect(copy.repeat == normalized)
        }
    }

    @Test func todaySectionsAndCounts() async throws {
        let api = try await makeAPI()
        _ = try await api.createTask(CreateTaskInput(title: "逾期", start: "2026-11-14T17:00"))
        _ = try await api.createTask(CreateTaskInput(title: "今天", start: "2026-11-15T18:00", due: "2026-11-15T18:30"))
        let trip = try await api.createTask(CreateTaskInput(title: "花蓮", start: "2026-11-13", due: "2026-11-16"))
        _ = try await api.createTask(CreateTaskInput(title: "明天", start: "2026-11-16"))
        _ = try await api.createTask(CreateTaskInput(title: "無日期"))
        let doneT = try await api.createTask(CreateTaskInput(title: "完成的", start: "2026-11-15"))
        _ = try await api.completeTask(id: doneT.id)
        let sections = try await api.listSections(.smart(.today))
        #expect(sections.map(\.id) == ["overdue", "today", "tomorrow", "completed"])
        #expect(sections[1].tasks.map(\.title) == ["花蓮", "今天"])
        #expect(sections[2].tasks.map(\.title).contains("花蓮"))
        let counts = try await api.smartCounts()
        #expect(counts.today == 3)
        #expect(counts.inbox == 5)
        let overdueIds = sections.first(where: { $0.id == "overdue" })!.tasks.map(\.id)
        let moved = try await api.postponeOverdue(taskIds: overdueIds)
        #expect(moved == 1)
        #expect(try await api.listSections(.smart(.today)).first?.id == "today")
        let inRange = try await api.listTasks(TaskQuery(from: LocalDay("2026-11-16")!, to: LocalDay("2026-11-16")!))
        #expect(Set(inRange.map(\.id)).contains(trip.id))
    }

    @Test func allViewListsEveryOpenTaskGroupedByDate() async throws {
        let api = try await makeAPI()
        _ = try await api.createTask(CreateTaskInput(title: "逾期", start: "2026-11-14T17:00"))
        _ = try await api.createTask(CreateTaskInput(title: "今天", start: "2026-11-15T18:00"))
        _ = try await api.createTask(CreateTaskInput(title: "明天", start: "2026-11-16"))
        _ = try await api.createTask(CreateTaskInput(title: "下個月", start: "2026-12-20"))
        _ = try await api.createTask(CreateTaskInput(title: "無日期"))
        let doneT = try await api.createTask(CreateTaskInput(title: "完成的", start: "2026-11-15"))
        _ = try await api.completeTask(id: doneT.id)
        let deleted = try await api.createTask(CreateTaskInput(title: "刪掉的", start: "2026-11-20"))
        try await api.deleteTask(id: deleted.id)

        let sections = try await api.listSections(.smart(.all))
        #expect(sections.map(\.id) == ["overdue", "today", "tomorrow", "later", "nodate"])
        #expect(sections.first { $0.id == "later" }?.tasks.map(\.title) == ["下個月"])
        #expect(sections.first { $0.id == "nodate" }?.tasks.map(\.title) == ["無日期"])
        let titles = sections.flatMap(\.tasks).map(\.title)
        #expect(!titles.contains("完成的"))
        #expect(!titles.contains("刪掉的"))
        #expect(try await api.smartCounts().all == 5)
    }

    @Test func postponeOverdueOnlyTouchesSpecifiedTasks() async throws {
        let api = try await makeAPI()
        let projects = try await api.listProjects(includeArchived: false)
        let work = projects[1]
        let personal = projects[2]
        let workOverdue = try await api.createTask(CreateTaskInput(projectId: work.id, title: "工作逾期", start: "2026-11-14T10:00"))
        let personalOverdue = try await api.createTask(CreateTaskInput(projectId: personal.id, title: "個人逾期", start: "2026-11-13T11:00"))

        let workSections = try await api.listSections(.project(work.id))
        let workOverdueIds = workSections.first(where: { $0.id == "overdue" })!.tasks.map(\.id)
        let moved = try await api.postponeOverdue(taskIds: workOverdueIds)
        #expect(moved == 1)
        #expect(try await api.getTask(id: workOverdue.id).schedule?.startDay == LocalDay("2026-11-15"))
        #expect(try await api.getTask(id: personalOverdue.id).schedule?.startDay == LocalDay("2026-11-13"))
    }

    @Test func completeTaskWithStaleUpdatedAtIsNoOp() async throws {
        let api = try await makeAPI()
        let t = try await api.createTask(CreateTaskInput(title: "每日站會", start: "2026-11-15", repeat: "RRULE:FREQ=DAILY"))
        let done = try await api.completeTask(id: t.id, ifUpdatedAt: t.updatedAt)
        #expect(done.isCompleted)
        #expect(try await api.getTask(id: t.id).schedule?.startDay == LocalDay("2026-11-16"))

        // Second tap arriving with the stale updatedAt token does not advance again.
        let second = try await api.completeTask(id: t.id, ifUpdatedAt: t.updatedAt)
        #expect(second.id == t.id)
        #expect(!second.isCompleted)
        #expect(try await api.getTask(id: t.id).schedule?.startDay == LocalDay("2026-11-16"))
    }

    @Test func completeRepeatingTaskCrossesMidnightZoneWithIfUpdatedAt() async throws {
        // Daily 15:30 Asia/Taipei: 2026-11-01 -> 11-01 00:30 PDT in LA; 2026-11-02 -> 11-01 23:30 PST in LA.
        // Both localize to 2026-11-01 in America/Los_Angeles, so only ifUpdatedAt blocks the stale resend.
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let now = ISO8601DateFormatter().date(from: "2026-11-01T20:00:00Z")!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-test-\(UUID().uuidString)")
        let api = LocalDayDoAPI(database: try .inMemory(), clock: .fixed(now, timeZone: la), attachmentsDirectory: dir)
        try await api.bootstrap()

        let created = try await api.createTask(CreateTaskInput(
            title: "跨時區每日任務",
            start: "2026-11-01T15:30:00+08:00",
            timeZone: "Asia/Taipei",
            repeat: "RRULE:FREQ=DAILY"
        ))
        #expect(created.schedule?.startDay == LocalDay("2026-11-01"))
        #expect(created.schedule?.startMinute == 30)

        let done = try await api.completeTask(id: created.id, ifUpdatedAt: created.updatedAt)
        #expect(done.isCompleted)
        let afterFirst = try await api.getTask(id: created.id)
        #expect(afterFirst.schedule?.startDay == LocalDay("2026-11-01"))
        #expect(afterFirst.schedule?.startMinute == 23 * 60 + 30)
        #expect(afterFirst.updatedAt > created.updatedAt)

        // Resend with the original updatedAt token: must be a no-op with no second completed copy.
        let resent = try await api.completeTask(id: created.id, ifUpdatedAt: created.updatedAt)
        #expect(!resent.isCompleted)
        #expect(resent.schedule?.startDay == LocalDay("2026-11-01"))
        #expect(resent.schedule?.startMinute == 23 * 60 + 30)
        let completed = try await api.getCompletedTasks(projectId: nil, limit: 50)
        #expect(completed.count == 1)
    }

    @Test func listSectionsPagesCompletedAndTrash() async throws {
        let api = try await makeAPI()
        let work = try await api.listProjects(includeArchived: false)[1]
        for i in 1...4 {
            let t = try await api.createTask(CreateTaskInput(projectId: work.id, title: "done-\(i)"))
            _ = try await api.completeTask(id: t.id)
        }
        let page1 = try await api.listSections(.project(work.id), limit: 2)
        let completed1 = try #require(page1.first(where: { $0.id == "completed" }))
        #expect(completed1.tasks.count == 2)
        #expect(completed1.hasMore)

        let page2 = try await api.listSections(.project(work.id), limit: 4)
        let completed2 = try #require(page2.first(where: { $0.id == "completed" }))
        #expect(completed2.tasks.count == 4)
        #expect(!completed2.hasMore)
    }

    @Test func outboxRecordsFieldLevelChanges() async throws {
        let api = try await makeAPI()
        let t = try await api.createTask(CreateTaskInput(title: "a"))
        let before = try await api.pendingChanges().count
        var u = UpdateTaskInput(taskId: t.id)
        u.title = "b"
        _ = try await api.updateTask(u)
        let changes = try await api.pendingChanges()
        #expect(changes.count == before + 1)
        #expect(changes.last?.entity == "task")
        #expect(changes.last!.fields == ["title"])
        // A no-op write leaves no trace.
        _ = try await api.updateTask(UpdateTaskInput(taskId: t.id))
        let after = try await api.pendingChanges()
        // The clock is fixed, so updatedAt does not move either.
        #expect(after.count == changes.count)
    }

    @Test func trashRestoreSearchAndProjects() async throws {
        let api = try await makeAPI()
        let p = try await api.createProject(CreateProjectInput(name: "我們的行程", color: "#E8C14E"))
        let t = try await api.createTask(CreateTaskInput(projectId: p.id, title: "晚餐：巷口火鍋", content: "記得先訂位"))
        #expect(try await api.searchTasks(text: "訂位", activeOnly: true).map(\.id) == [t.id])
        try await api.deleteTask(id: t.id)
        #expect(try await api.searchTasks(text: "訂位", activeOnly: false).isEmpty)
        #expect(try await api.listSections(.smart(.trash)).first?.tasks.count == 1)
        _ = try await api.restoreTask(id: t.id)
        var up = UpdateProjectInput(projectId: p.id)
        up.archived = true
        _ = try await api.updateProject(up)
        #expect(try await api.listProjects(includeArchived: false).contains { $0.id == p.id } == false)
        let inbox = try await api.listProjects(includeArchived: false)[0]
        await #expect(throws: DayDoError.self) { try await api.deleteProject(id: inbox.id) }
    }

    @Test func moveProjectReordersWithinGroupAndRecordsOutbox() async throws {
        let api = try await makeAPI()
        let initial = try await api.listProjects(includeArchived: false)
        // Initial order: [收件匣(inbox), 工作, 個人, 購物]
        #expect(initial.map(\.name) == ["收件匣", "工作", "個人", "購物"])
        let work = initial[1], personal = initial[2], shop = initial[3]

        let beforeChanges = try await api.pendingChanges().count
        // Pin 購物 to the top of root lists (before 工作); inbox must stay first.
        _ = try await api.moveProject(id: shop.id, beforeProjectId: work.id)
        let afterPin = try await api.listProjects(includeArchived: false)
        #expect(afterPin.map(\.name) == ["收件匣", "購物", "工作", "個人"])

        let changes = try await api.pendingChanges()
        #expect(changes.count == beforeChanges + 1)
        #expect(changes.last?.entity == "project")
        #expect(changes.last?.entityId == shop.id)
        #expect(changes.last?.fields == ["sortKey"])

        // Move 購物 to the end (beforeProjectId: nil).
        _ = try await api.moveProject(id: shop.id, beforeProjectId: nil)
        #expect(try await api.listProjects(includeArchived: false).map(\.name) == ["收件匣", "工作", "個人", "購物"])

        // Move 個人 between 工作 and 購物? Actually move 個人 before 工作 -> [收件匣, 個人, 工作, 購物].
        _ = try await api.moveProject(id: personal.id, beforeProjectId: work.id)
        #expect(try await api.listProjects(includeArchived: false).map(\.name) == ["收件匣", "個人", "工作", "購物"])

        // Folder-scoped lists reorder independently within their folder.
        let folder = try await api.createFolder(name: "資料夾")
        let f1 = try await api.createProject(CreateProjectInput(name: "F1", folderId: folder.id))
        let f2 = try await api.createProject(CreateProjectInput(name: "F2", folderId: folder.id))
        _ = try await api.moveProject(id: f2.id, beforeProjectId: f1.id)
        let folderLists = try await api.listProjects(includeArchived: false).filter { $0.folderId == folder.id }
        #expect(folderLists.map(\.name) == ["F2", "F1"])

        // Renaming a folder to blank is rejected like creating one; names are trimmed.
        await #expect(throws: DayDoError.self) { try await api.updateFolder(id: folder.id, name: "  ") }
        #expect(try await api.updateFolder(id: folder.id, name: " 工作 ").name == "工作")

        // Inbox cannot be reordered, and cross-group move is rejected.
        await #expect(throws: DayDoError.self) { try await api.moveProject(id: initial[0].id, beforeProjectId: work.id) }
        await #expect(throws: DayDoError.self) { try await api.moveProject(id: f1.id, beforeProjectId: work.id) }
    }

    @Test func moveProjectBeforeListWithEqualSortKeyDoesNotTrap() async throws {
        let appDB = try AppDatabase.inMemory()
        let api = LocalDayDoAPI(database: appDB, clock: .fixed(noon, timeZone: taipei), attachmentsDirectory: FileManager.default.temporaryDirectory)
        try await api.bootstrap()
        let lists = try await api.listProjects(includeArchived: false)
        let work = lists[1], personal = lists[2], shop = lists[3]
        // A shared list keeps its owner's sortKey, so two lists in one drawer can hold the same key.
        try await appDB.writer.write { db in
            try db.execute(sql: "UPDATE project SET sortKey = ? WHERE id = ?", arguments: [work.sortKey, personal.id])
        }
        for target in [work, personal] {
            _ = try await api.moveProject(id: shop.id, beforeProjectId: target.id)
            #expect(try await api.listProjects(includeArchived: false)[1].id == shop.id)
            _ = try await api.moveProject(id: shop.id, beforeProjectId: nil)
        }
    }

    @Test func createProjectKeepsShowInSmart() async throws {
        let api = try await makeAPI()
        #expect(try await api.createProject(CreateProjectInput(name: "隱藏", showInSmart: "none")).showInSmart == "none")
        #expect(try await api.createProject(CreateProjectInput(name: "預設")).showInSmart == "all")
    }

    /// The list editor saves `draft.changes(from: baseline)`.
    @Test func projectDraftSavesOnlyChangedFields() async throws {
        let api = try await makeAPI()
        let list = try await api.listProjects(includeArchived: false)[1]
        var baseline = UpdateProjectInput(projectId: list.id)
        baseline.name = list.name
        baseline.color = list.color.map { .set($0) } ?? .clear
        baseline.icon = .clear
        baseline.folderId = .clear
        baseline.viewMode = "list"
        baseline.kind = "TASK"
        baseline.showInSmart = "all"
        baseline.notifyMode = "all"
        baseline.archived = false
        #expect(baseline.changes(from: baseline) == UpdateProjectInput(projectId: list.id))

        var remote = UpdateProjectInput(projectId: list.id)
        remote.name = "另一台改的名字"
        _ = try await api.updateProject(remote)
        var draft = baseline
        draft.color = .set("#123456")
        let saved = try await api.updateProject(draft.changes(from: baseline))
        #expect(saved.name == "另一台改的名字")
        #expect(saved.color == "#123456")
    }

    @Test func remindersAreScheduledInTheFuture() async throws {
        let api = try await makeAPI()
        _ = try await api.createTask(CreateTaskInput(title: "簡報", start: "2026-11-15T18:00", due: "2026-11-15T18:30", timeZone: "Asia/Taipei", reminders: ["TRIGGER:-PT15M", "TRIGGER:-P1D"]))
        let r = try await api.upcomingReminders(limit: 10)
        #expect(r.count == 1)
        #expect(r[0].fireDate == LocalDay("2026-11-15")!.date(minute: 1065, in: taipei))
    }

    @Test func dtoJSONIsSnakeCase() async throws {
        let api = try await makeAPI()
        let t = try await api.createTask(CreateTaskInput(title: "x", start: "2026-11-15T09:00", timeZone: "Asia/Taipei"))
        let json = String(data: try DayDoJSON.encoder.encode(t), encoding: .utf8)!
        #expect(json.contains("\"project_id\""))
        #expect(json.contains("\"start\" : \"2026-11-15T09:00:00+08:00\""))
        #expect(json.contains("\"all_day\" : false"))
        #expect(json.contains("\"timezone\" : \"Asia/Taipei\""))
        let input = try DayDoJSON.decoder.decode(CreateTaskInput.self, from: Data(#"{"title":"x","start":"2026-11-15T09:00","timezone":"Asia/Tokyo"}"#.utf8))
        #expect(input.timeZone == "Asia/Tokyo")
    }

    @Test func projectInvitesLifecycleValidationAndOutbox() async throws {
        let api = try await makeAPI()
        let projects = try await api.listProjects(includeArchived: false)
        let inbox = projects[0]
        let work = projects[1]

        // Inbox cannot be shared.
        await #expect(throws: DayDoError.self) {
            try await api.inviteMember(projectId: inbox.id, email: "a@example.com", role: "editor")
        }
        // Invalid emails & roles (incl. legacy write/read) are rejected.
        for badEmail in ["", "invalid", "a@b", "a@.com", "a@b.", "a b@c.com", "@b.com"] {
            await #expect(throws: DayDoError.self) {
                try await api.inviteMember(projectId: work.id, email: badEmail, role: "editor")
            }
        }
        for badRole in ["admin", "write", "read"] {
            await #expect(throws: DayDoError.self) {
                try await api.inviteMember(projectId: work.id, email: "a@example.com", role: badRole)
            }
        }

        let beforeChanges = try await api.pendingChanges().count
        let inv1 = try await api.inviteMember(projectId: work.id, email: "  Alice@Example.COM ", role: "editor")
        let inv2 = try await api.inviteMember(projectId: work.id, email: "bob@example.com", role: "viewer")
        #expect(inv1.email == "alice@example.com")
        #expect(inv1.role == "editor")
        #expect(inv1.status == "pending")
        #expect(try await api.listInvites(projectId: work.id).map(\.id) == [inv1.id, inv2.id])

        // Duplicate pending invite for same project+email is rejected (case-insensitive).
        await #expect(throws: DayDoError.self) {
            try await api.inviteMember(projectId: work.id, email: "ALICE@example.com", role: "viewer")
        }

        // Pending invites never create members or mark project shared.
        let reloadedWork = try await api.listProjects(includeArchived: false).first { $0.id == work.id }!
        #expect(reloadedWork.memberIds.count == 1)
        #expect(reloadedWork.isShared == false)

        // Update role.
        let updated = try await api.updateInviteRole(id: inv1.id, role: "viewer")
        #expect(updated.role == "viewer")
        await #expect(throws: DayDoError.self) { try await api.updateInviteRole(id: inv1.id, role: "owner") }
        await #expect(throws: DayDoError.self) { try await api.updateInviteRole(id: inv1.id, role: "write") }
        await #expect(throws: DayDoError.self) { try await api.updateInviteRole(id: "missing", role: "editor") }

        // Cancel invite soft-deletes; same email can be re-invited afterwards.
        try await api.cancelInvite(id: inv1.id)
        #expect(try await api.listInvites(projectId: work.id).map(\.id) == [inv2.id])
        await #expect(throws: DayDoError.self) { try await api.cancelInvite(id: inv1.id) }
        _ = try await api.inviteMember(projectId: work.id, email: "alice@example.com", role: "editor")

        let changes = try await api.pendingChanges()
        let inviteChanges = changes.dropFirst(beforeChanges).filter { $0.entity == "projectInvite" }
        #expect(inviteChanges.count == 5) // create inv1, create inv2, update inv1, cancel inv1, re-create alice
        #expect(inviteChanges[0].op == "upsert")
        #expect(inviteChanges[2].fields == ["role"])
        #expect(inviteChanges[3].fields.contains("deletedAt"))

        let json = String(data: try DayDoJSON.encoder.encode(inv2), encoding: .utf8)!
        #expect(json.contains("\"project_id\""))
        #expect(json.contains("\"created_at\""))
        #expect(json.contains("\"updated_at\""))
    }

    @Test func migratingV1DatabaseAddsProjectInvite() async throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        try AppDatabase.migrator.migrate(queue, upTo: "v1")
        let hasInviteBefore = try await queue.read { db in
            try Bool.fetchOne(db, sql: "SELECT COUNT(*) > 0 FROM sqlite_master WHERE type='table' AND name='projectInvite'") ?? false
        }
        #expect(hasInviteBefore == false)

        try await queue.write { db in
            try MemberRecord(id: "me", name: "我", initial: "我", color: "orange", isMe: true, createdAt: 1, updatedAt: 1, deletedAt: nil).insert(db)
            try ProjectRecord(id: "inbox", name: "收件匣", color: nil, icon: nil, folderId: nil, viewMode: "list", kind: "TASK", isInbox: true, ownerId: "me", sortKey: "0", showInSmart: "all", notifyMode: "all", archivedAt: nil, createdAt: 1, updatedAt: 1, deletedAt: nil).insert(db)
            try ProjectRecord(id: "p1", name: "家庭", color: "blue", icon: nil, folderId: nil, viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "a", showInSmart: "all", notifyMode: "all", archivedAt: nil, createdAt: 1, updatedAt: 1, deletedAt: nil).insert(db)
            try ProjectMemberRecord(projectId: "p1", memberId: "me", role: "owner", createdAt: 1, updatedAt: 1, deletedAt: nil).insert(db)
        }

        let appDB = try AppDatabase(queue)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-mig-\(UUID().uuidString)")
        let api = LocalDayDoAPI(database: appDB, clock: .fixed(noon, timeZone: taipei), attachmentsDirectory: dir)
        let inv = try await api.inviteMember(projectId: "p1", email: "family@example.com", role: "editor")
        #expect(inv.projectId == "p1")
        #expect(try await api.listInvites(projectId: "p1").count == 1)
    }

    @Test func duplicateProjectCopiesActiveTasksAttachmentsAndSitsAfterSource() async throws {
        let api = try await makeAPI()
        let projects = try await api.listProjects(includeArchived: false)
        let inbox = projects[0]
        let work = projects[1]

        await #expect(throws: DayDoError.self) { try await api.duplicateProject(id: inbox.id) }

        let active = try await api.createTask(CreateTaskInput(projectId: work.id, title: "未完成任務"))
        _ = try await api.addChecklistItem(taskId: active.id, title: "步驟一")
        let payload = Data("contract-bytes".utf8)
        let srcAtt = try await api.uploadAttachment(taskId: active.id, fileName: "spec.txt", data: payload, mimeType: "text/plain", originalPath: nil)
        let done = try await api.createTask(CreateTaskInput(projectId: work.id, title: "已完成任務"))
        _ = try await api.completeTask(id: done.id, ifUpdatedAt: done.updatedAt)

        let beforeChanges = try await api.pendingChanges().count
        let copy = try await api.duplicateProject(id: work.id)
        #expect(copy.name == "工作 副本")
        #expect(copy.id != work.id)

        let after = try await api.listProjects(includeArchived: false)
        #expect(after.map(\.name) == ["收件匣", "工作", "工作 副本", "個人", "購物"])

        let copyData = try await api.getProjectData(id: copy.id)
        #expect(copyData.tasks.count == 1)
        let copiedTask = copyData.tasks[0]
        #expect(copiedTask.title == active.title)
        #expect(copiedTask.id != active.id)
        #expect(copiedTask.items.map(\.title) == ["步驟一"])
        #expect(copiedTask.attachments.count == 1)
        let copiedAtt = copiedTask.attachments[0]
        #expect(copiedAtt.id != srcAtt.id)
        #expect(copiedAtt.localPath != srcAtt.localPath)

        let newChanges = try await api.pendingChanges().dropFirst(beforeChanges)
        #expect(newChanges.contains { $0.entity == "project" && $0.entityId == copy.id })
        #expect(newChanges.contains { $0.entity == "task" && $0.entityId == copiedTask.id })
        #expect(newChanges.contains { $0.entity == "checklistItem" })
        #expect(newChanges.contains { $0.entity == "attachment" && $0.entityId == copiedAtt.id })

        // Deleting the source attachment and purging the source task keeps the copy's attachment intact & readable.
        try await api.deleteAttachment(id: srcAtt.id)
        try await api.deleteTask(id: active.id)
        try await api.purgeTask(id: active.id)
        let reloadedCopy = try await api.getTask(id: copiedTask.id)
        #expect(reloadedCopy.attachments.count == 1)
        let copiedURL = api.attachmentURL(reloadedCopy.attachments[0])!
        #expect(try Data(contentsOf: copiedURL) == payload)
    }

    @Test func transferOwnerUpdateRoleAndRemoveMember() async throws {
        let appDB = try AppDatabase.inMemory()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-mbr-\(UUID().uuidString)")
        let api = LocalDayDoAPI(database: appDB, clock: .fixed(noon, timeZone: taipei), attachmentsDirectory: dir)
        try await api.bootstrap()
        let projects = try await api.listProjects(includeArchived: false)
        let inbox = projects[0]
        let work = projects[1]
        let me = try await api.listMembers()[0]

        // Non-member cannot become owner or be updated/removed.
        await #expect(throws: DayDoError.self) { try await api.transferProjectOwner(projectId: work.id, toMemberId: "stranger") }
        await #expect(throws: DayDoError.self) { try await api.transferProjectOwner(projectId: inbox.id, toMemberId: me.id) }
        await #expect(throws: DayDoError.self) { try await api.updateMemberRole(projectId: work.id, memberId: me.id, role: "viewer") }
        await #expect(throws: DayDoError.self) { try await api.removeMember(projectId: work.id, memberId: me.id) }

        // Seed a real second project member (as sync would deliver later).
        try await appDB.writer.write { db in
            try MemberRecord(id: "m2", name: "家人", initial: "家", color: "#4AA8E8", isMe: false, createdAt: 2, updatedAt: 2, deletedAt: nil).insert(db)
            try ProjectMemberRecord(projectId: work.id, memberId: "m2", role: "editor", createdAt: 2, updatedAt: 2, deletedAt: nil).insert(db)
        }

        let before = try await api.pendingChanges().count
        try await api.updateMemberRole(projectId: work.id, memberId: "m2", role: "viewer")
        let members = try await api.listProjectMembers(projectId: work.id)
        #expect(members.first { $0.memberId == "m2" }?.role == "viewer")
        #expect(members.first { $0.memberId == me.id }?.role == "owner")
        for bad in ["admin", "write", "read"] {
            await #expect(throws: DayDoError.self) { try await api.updateMemberRole(projectId: work.id, memberId: "m2", role: bad) }
        }

        let transferred = try await api.transferProjectOwner(projectId: work.id, toMemberId: "m2")
        #expect(transferred.ownerId == "m2")

        // Now original owner `me` is no longer owner and can be removed.
        try await api.removeMember(projectId: work.id, memberId: me.id)
        let afterRemove = try await api.getProject(id: work.id)
        #expect(afterRemove.memberIds == ["m2"])

        let newChanges = try await api.pendingChanges().dropFirst(before)
        #expect(newChanges.contains { $0.entity == "projectMember" && $0.entityId == "\(work.id):m2" && $0.fields.contains("role") })
        #expect(newChanges.contains { $0.entity == "project" && $0.entityId == work.id && $0.fields == ["ownerId"] })
        #expect(newChanges.contains { $0.entity == "projectMember" && $0.entityId == "\(work.id):\(me.id)" && $0.fields.contains("deletedAt") })
    }

    @Test func updateMeValidatesComputesInitialAndRecordsOutbox() async throws {
        let api = try await makeAPI()
        let initialMe = try #require(try await api.listMembers().first(where: \.isMe))
        #expect(Member.avatarColors.contains(initialMe.color))
        #expect(initialMe.color == Member.defaultColor(for: initialMe.id))

        await #expect(throws: DayDoError.self) { try await api.updateMe(name: "", color: nil) }
        await #expect(throws: DayDoError.self) { try await api.updateMe(name: "   \n\t ", color: nil) }
        await #expect(throws: DayDoError.self) { try await api.updateMe(name: "Audi", color: "   ") }

        let targetColor = try #require(Member.avatarColors.first { $0 != initialMe.color })
        let before = try await api.pendingChanges().count
        let updatedLatin = try await api.updateMe(name: "  audi chuang  ", color: targetColor)
        #expect(updatedLatin.name == "audi chuang")
        #expect(updatedLatin.initial == "A")
        #expect(updatedLatin.color == targetColor)

        // No-op update writes nothing to outbox.
        let noop = try await api.updateMe(name: "audi chuang", color: targetColor)
        #expect(noop == updatedLatin)
        #expect(try await api.pendingChanges().count == before + 1)

        // Updating name without color keeps the current color.
        let updatedCJK = try await api.updateMe(name: "小安", color: nil)
        #expect(updatedCJK.name == "小安")
        #expect(updatedCJK.initial == "小")
        #expect(updatedCJK.color == targetColor)

        // Accented Latin & emoji grapheme clusters + 30-char cap.
        let updatedAccented = try await api.updateMe(name: "élan", color: nil)
        #expect(updatedAccented.initial == "É")

        let updatedEmoji = try await api.updateMe(name: "👨‍👩‍👧‍👦 Family", color: nil)
        #expect(updatedEmoji.initial == "👨‍👩‍👧‍👦")

        let longName = String(repeating: "x", count: 40)
        let capped = try await api.updateMe(name: "  \(longName)  ", color: nil)
        #expect(capped.name.count == 30)
        #expect(capped.initial == "X")

        let newChanges = Array(try await api.pendingChanges().dropFirst(before))
        #expect(newChanges.count == 5)
        #expect(newChanges[0].entity == "member")
        #expect(newChanges[0].entityId == initialMe.id)
        #expect(newChanges[0].op == "upsert")
        #expect(newChanges[0].fields == ["color", "initial", "name"])
        #expect(newChanges[1].fields == ["initial", "name"])
    }

    @Test func memberPaletteHashingIsStableAndDistinct() {
        #expect(Member.avatarColors.count == 8)
        #expect(Set(Member.avatarColors).count == 8)
        #expect(!Member.avatarColors.contains(Member.legacyDefaultColor))

        for id in ["01930000-0000-7000-8000-000000000001", "user-a", "user-b", "member-123"] {
            let c1 = Member.defaultColor(for: id)
            let c2 = Member.defaultColor(for: id)
            #expect(c1 == c2)
            #expect(Member.avatarColors.contains(c1))
        }

        let colors = (0..<64).map { Member.defaultColor(for: "member-\($0)") }
        #expect(Set(colors).count == Member.avatarColors.count)
    }

    @Test func memberFilterOwnershipRuleAcrossCalendarAndAllSections() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-tests-\(UUID().uuidString)")
        let db = try AppDatabase.inMemory()
        let api = LocalDayDoAPI(database: db, clock: .fixed(noon, timeZone: taipei), attachmentsDirectory: dir)
        try await api.bootstrap()

        let me = try #require(try await api.listMembers().first(where: \.isMe))
        let partnerId = "member-partner"
        let nowMs = noon.epochMillis
        let mySharedList = try await api.createProject(CreateProjectInput(name: "我建的共享清單", color: "#4AA8E8"))
        let partnerSharedListId = "proj-partner-shared"
        let partnerNoPMRowListId = "proj-partner-fallback"

        try await db.writer.write { db in
            try MemberRecord(
                id: partnerId, name: "小安", initial: "小", color: "#5AC8FA",
                isMe: false, createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
            try ProjectMemberRecord(
                projectId: mySharedList.id, memberId: partnerId, role: "editor",
                createdAt: nowMs, updatedAt: nowMs
            ).insert(db)

            // Shared list owned by partner (with projectMember owner row)
            try ProjectRecord(
                id: partnerSharedListId, name: "小安的共享清單", viewMode: "list", kind: "TASK",
                isInbox: false, ownerId: partnerId, sortKey: "z1",
                showInSmart: "all", notifyMode: "all", createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
            try ProjectMemberRecord(
                projectId: partnerSharedListId, memberId: partnerId, role: "owner",
                createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
            try ProjectMemberRecord(
                projectId: partnerSharedListId, memberId: me.id, role: "editor",
                createdAt: nowMs, updatedAt: nowMs
            ).insert(db)

            // Shared list owned by partner without projectMember owner row (falls back to project.ownerId)
            try ProjectRecord(
                id: partnerNoPMRowListId, name: "唯讀清單", viewMode: "list", kind: "TASK",
                isInbox: false, ownerId: partnerId, sortKey: "z2",
                showInSmart: "all", notifyMode: "all", createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
        }

        let todayStr = LocalDay("2026-11-15")!.description
        // Cell 1: list I own, unassigned -> mine
        _ = try await api.createTask(CreateTaskInput(
            projectId: mySharedList.id, title: "我建清單未指派", start: todayStr, allDay: true
        ))
        // Cell 2: shared list owned by partner, unassigned -> theirs (NOT mine)
        _ = try await api.createTask(CreateTaskInput(
            projectId: partnerSharedListId, title: "對方清單未指派", start: todayStr, allDay: true
        ))
        // Cell 3: list I own, assigned to partner -> theirs (NOT mine)
        _ = try await api.createTask(CreateTaskInput(
            projectId: mySharedList.id, title: "我建清單指派對方", start: todayStr, allDay: true, assigneeId: partnerId
        ))
        // Cell 4: inbox task -> mine
        _ = try await api.createTask(CreateTaskInput(
            title: "收件匣任務", start: todayStr, allDay: true
        ))
        // Extra cell: shared list owned by partner, assigned to me -> mine (NOT theirs)
        _ = try await api.createTask(CreateTaskInput(
            projectId: partnerSharedListId, title: "對方清單指派給我", start: todayStr, allDay: true, assigneeId: me.id
        ))
        // Fallback cell: list owned by partner with no projectMember owner row, unassigned -> theirs
        try await db.writer.write { db in
            try TaskRecord(
                id: "task-fallback-owner", projectId: partnerNoPMRowListId, title: "對方ownerId回退",
                content: "", priority: 0, status: 0, startDay: todayStr,
                reminders: [], tags: [], sortKey: "a0", createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
        }

        let expectedAll = Set([
            "我建清單未指派", "對方清單未指派", "我建清單指派對方",
            "收件匣任務", "對方清單指派給我", "對方ownerId回退",
        ])
        let expectedMine = Set(["我建清單未指派", "收件匣任務", "對方清單指派給我"])
        let expectedTheirs = Set(["對方清單未指派", "我建清單指派對方", "對方ownerId回退"])

        // 1. Calendar path: listTasks(TaskQuery(memberId:))
        let day = LocalDay("2026-11-15")!
        let calAll = try await api.listTasks(TaskQuery(from: day, to: day))
        let calMine = try await api.listTasks(TaskQuery(from: day, to: day, memberId: me.id))
        let calTheirs = try await api.listTasks(TaskQuery(from: day, to: day, memberId: partnerId))
        #expect(Set(calAll.map(\.title)) == expectedAll)
        #expect(Set(calMine.map(\.title)) == expectedMine)
        #expect(Set(calTheirs.map(\.title)) == expectedTheirs)

        // 2. 「全部」 smart list path: listSections(.smart(.all), memberId:)
        let secAll = try await api.listSections(.smart(.all), memberId: nil).flatMap(\.tasks)
        let secMine = try await api.listSections(.smart(.all), memberId: me.id).flatMap(\.tasks)
        let secTheirs = try await api.listSections(.smart(.all), memberId: partnerId).flatMap(\.tasks)
        #expect(Set(secAll.map(\.title)) == expectedAll)
        #expect(Set(secMine.map(\.title)) == expectedMine)
        #expect(Set(secTheirs.map(\.title)) == expectedTheirs)

        // 3. smartCounts().all remains unfiltered total
        #expect(try await api.smartCounts().all == 6)

        // 4. TodoTask.ownerId matches the single ownership rule on both listTasks and listSections
        let expectedOwners: [String: String] = [
            "我建清單未指派": me.id,
            "對方清單未指派": partnerId,
            "我建清單指派對方": partnerId,
            "收件匣任務": me.id,
            "對方清單指派給我": me.id,
            "對方ownerId回退": partnerId,
        ]
        #expect(Dictionary(uniqueKeysWithValues: calAll.map { ($0.title, $0.ownerId) }) == expectedOwners)
        #expect(Dictionary(uniqueKeysWithValues: secAll.map { ($0.title, $0.ownerId) }) == expectedOwners)

        // 5. getTask also populates ownerId
        let partnerTask = try #require(calAll.first { $0.title == "對方清單未指派" })
        #expect(try await api.getTask(id: partnerTask.id).ownerId == partnerId)
    }

    @Test func todoTaskDecodesLegacyJSONWithoutOwnerId() throws {
        let legacyJSON = """
        {
          "id": "t-1",
          "project_id": "p-1",
          "title": "Legacy",
          "content": "",
          "priority": 0,
          "status": 0,
          "all_day": false,
          "reminders": [],
          "tags": [],
          "items": [],
          "sort_key": "a0",
          "created_at": 1000,
          "updated_at": 1000,
          "attachments": [],
          "comment_count": 0
        }
        """
        let decoded = try DayDoJSON.decoder.decode(TodoTask.self, from: Data(legacyJSON.utf8))
        #expect(decoded.ownerId == "")

        let withOwner = TodoTask(
            id: "t-2", projectId: "p-1", title: "Owned", content: "", priority: .none, status: 0,
            schedule: nil, start: nil, due: nil, allDay: false, timeZone: nil,
            reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil,
            sortKey: "a0", completedAt: nil, createdAt: 1000, updatedAt: 1000, deletedAt: nil,
            attachments: [], commentCount: 0, sourceRaw: nil, importNote: nil, ownerId: "m-partner"
        )
        let encoded = try DayDoJSON.encoder.encode(withOwner)
        let encodedDict = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(encodedDict?["owner_id"] as? String == "m-partner")
        let roundTripped = try DayDoJSON.decoder.decode(TodoTask.self, from: encoded)
        #expect(roundTripped.ownerId == "m-partner")
    }

    @Test func uploadAttachmentRejectsFilesOver20MBAndExcludesLocalStateFromOutbox() async throws {
        let api = try await makeAPI()
        let task = try await api.createTask(CreateTaskInput(title: "附件上限測試"))
        let pendingBefore = try await api.pendingChanges(limit: 500).count

        let overLimit = Data(count: Attachment.maxBytes + 1)
        await #expect(throws: DayDoError.invalid("檔案超過 20 MB")) {
            _ = try await api.uploadAttachment(
                taskId: task.id,
                fileName: "too-big.bin",
                data: overLimit,
                mimeType: "application/octet-stream",
                originalPath: "/tmp/too-big.bin"
            )
        }
        let reloadedAfterFail = try await api.getTask(id: task.id)
        #expect(reloadedAfterFail.attachments.isEmpty)
        #expect(try await api.pendingChanges(limit: 500).count == pendingBefore)

        // Exact 20 MB boundary is allowed and local-only upload columns stay out of outbox.
        let exactLimit = Data(count: Attachment.maxBytes)
        let att = try await api.uploadAttachment(
            taskId: task.id,
            fileName: "exact-20mb.bin",
            data: exactLimit,
            mimeType: "application/octet-stream",
            originalPath: "/tmp/exact-20mb.bin"
        )
        #expect(att.size == Int64(Attachment.maxBytes))

        let changes = try await api.pendingChanges(limit: 500)
        let attChange = try #require(changes.last { $0.entity == "attachment" && $0.entityId == att.id })
        #expect(!attChange.fields.contains("fileUploadedAt"))
        #expect(!attChange.fields.contains("fileUploadFailed"))
        let rowObj = try #require(try JSONSerialization.jsonObject(with: Data(attChange.row.utf8)) as? [String: Any])
        #expect(rowObj["fileUploadedAt"] == nil)
        #expect(rowObj["fileUploadFailed"] == nil)
    }

    @Test func countdownPersistsAndUpdatesWithoutTouchingScheduleOrZone() async throws {
        let api = try await makeAPI()
        let defaultTask = try await api.createTask(CreateTaskInput(
            title: "預設關閉",
            start: "2026-11-20T09:00:00+09:00",
            timeZone: "Asia/Tokyo"
        ))
        #expect(defaultTask.countdown == false)

        let enabledOnCreate = try await api.createTask(CreateTaskInput(
            title: "建立開啟",
            start: "2026-11-25",
            allDay: true,
            countdown: true
        ))
        #expect(enabledOnCreate.countdown == true)

        let seqBefore = (try await api.pendingChanges(limit: 500).last?.seq) ?? 0
        var patch = UpdateTaskInput(taskId: defaultTask.id)
        patch.countdown = true
        let updated = try await api.updateTask(patch)
        #expect(updated.countdown == true)
        #expect(updated.timeZone == "Asia/Tokyo")
        #expect(updated.schedule?.startMinute == 8 * 60)

        let newChanges = try await api.pendingChanges(limit: 500).filter { ($0.seq ?? 0) > seqBefore }
        #expect(newChanges.count == 1)
        #expect(newChanges[0].fields == ["countdown"])
    }

    @Test func migratesV8DatabaseAddingCountdownDefaultFalse() async throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        try AppDatabase.migrator.migrate(queue, upTo: "v8")

        let nowMs: EpochMillis = 1_700_000_000_000
        let meId = ID.make()
        let projectId = ID.make()
        let taskId = ID.make()
        let opId = ID.make()
        try await queue.write { db in
            try db.execute(
                sql: "INSERT INTO member (id, name, initial, color, isMe, createdAt, updatedAt) VALUES (?, '我', '我', '#6FA8FF', 1, ?, ?)",
                arguments: [meId, nowMs, nowMs]
            )
            try db.execute(
                sql: "INSERT INTO project (id, name, viewMode, kind, isInbox, ownerId, sortKey, showInSmart, notifyMode, createdAt, updatedAt) VALUES (?, '收件匣', 'list', 'TASK', 1, ?, 'a0', 'all', 'all', ?, ?)",
                arguments: [projectId, meId, nowMs, nowMs]
            )
            try db.execute(
                sql: "INSERT INTO task (id, projectId, title, content, priority, status, reminders, tags, sortKey, createdAt, updatedAt) VALUES (?, ?, '舊任務', '', 0, 0, '[]', '[]', 'a0', ?, ?)",
                arguments: [taskId, projectId, nowMs, nowMs]
            )
            try db.execute(
                sql: "INSERT INTO meta (key, value) VALUES (?, ?), (?, 'user-v8')",
                arguments: [SyncEngine.pullCursorsMetaKey, #"{"u:user-1":42}"#, SyncEngine.signedInUserIdMetaKey]
            )
            try db.execute(
                sql: """
                    INSERT INTO change (entity, entityId, op, fields, row, at, opId, hlc, ackedAt, result)
                    VALUES ('task', ?, 'upsert', '["title"]', '{"id":"\(taskId)","title":"舊任務"}', ?, ?, '1700000000000:0000:dev-v8', NULL, NULL)
                    """,
                arguments: [taskId, nowMs, opId]
            )
        }

        let appDB = try AppDatabase(queue)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("daydo-v9-mig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let api = LocalDayDoAPI(database: appDB, clock: .fixed(Date(), timeZone: taipei), attachmentsDirectory: dir)
        let task = try await api.getTask(id: taskId)
        #expect(task.countdown == false)

        let (pullCursor, signedInUser, pendingOpIds) = try await appDB.writer.read { db in
            let cursor = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [SyncEngine.pullCursorsMetaKey])
            let uid = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [SyncEngine.signedInUserIdMetaKey])
            let ops = try String.fetchAll(db, sql: "SELECT opId FROM change WHERE ackedAt IS NULL")
            return (cursor, uid, ops)
        }
        #expect(pullCursor == nil)
        #expect(signedInUser == "user-v8")
        #expect(pendingOpIds == [opId])
    }

    @Test func repeatFromValidationPersistenceClearingAndDuplicating() async throws {
        let api = try await makeAPI()

        // Invalid repeatFrom is rejected on create.
        await #expect(throws: DayDoError.self) {
            _ = try await api.createTask(CreateTaskInput(
                title: "無效",
                start: "2026-11-15",
                repeat: "RRULE:FREQ=DAILY",
                repeatFrom: "due"
            ))
        }

        // repeatFrom without repeat is cleared to nil.
        let noRepeat = try await api.createTask(CreateTaskInput(
            title: "未重複",
            start: "2026-11-15",
            repeatFrom: "completion"
        ))
        #expect(noRepeat.repeatFrom == nil)

        // repeatFrom with repeat persists and copies when duplicating.
        let created = try await api.createTask(CreateTaskInput(
            title: "定期換濾芯",
            start: "2026-11-15T09:00:00+09:00",
            timeZone: "Asia/Tokyo",
            repeat: "RRULE:FREQ=DAILY;INTERVAL=3",
            repeatFrom: "completion"
        ))
        #expect(created.repeatFrom == "completion")

        let dup = try await api.createTask(CreateTaskInput(duplicating: created))
        #expect(dup.repeatFrom == "completion")

        // Updating repeatFrom alone does not touch schedule/timezone.
        let seqBefore = (try await api.pendingChanges(limit: 500).last?.seq) ?? 0
        var clearFrom = UpdateTaskInput(taskId: created.id)
        clearFrom.repeatFrom = .clear
        let afterClearFrom = try await api.updateTask(clearFrom)
        #expect(afterClearFrom.repeatFrom == nil)
        #expect(afterClearFrom.repeat == "RRULE:FREQ=DAILY;INTERVAL=3")
        #expect(afterClearFrom.timeZone == "Asia/Tokyo")
        let clearFromChanges = try await api.pendingChanges(limit: 500).filter { ($0.seq ?? 0) > seqBefore }
        #expect(clearFromChanges.count == 1)
        #expect(clearFromChanges[0].fields == ["repeatFrom"])

        var setFrom = UpdateTaskInput(taskId: created.id)
        setFrom.repeatFrom = .set("completion")
        let afterSetFrom = try await api.updateTask(setFrom)
        #expect(afterSetFrom.repeatFrom == "completion")

        // Invalid repeatFrom is rejected on update.
        var badPatch = UpdateTaskInput(taskId: created.id)
        badPatch.repeatFrom = .set("bogus")
        await #expect(throws: DayDoError.self) {
            _ = try await api.updateTask(badPatch)
        }

        // Clearing repeat clears repeatFrom.
        var clearRepeat = UpdateTaskInput(taskId: created.id)
        clearRepeat.repeat = .clear
        let afterClearRepeat = try await api.updateTask(clearRepeat)
        #expect(afterClearRepeat.repeat == nil)
        #expect(afterClearRepeat.repeatFrom == nil)

        // Clearing schedule clears both repeat and repeatFrom.
        var clearSchedule = UpdateTaskInput(taskId: dup.id)
        clearSchedule.schedule = .clear
        let afterClearSchedule = try await api.updateTask(clearSchedule)
        #expect(afterClearSchedule.schedule == nil)
        #expect(afterClearSchedule.repeat == nil)
        #expect(afterClearSchedule.repeatFrom == nil)
    }

    @Test func repeatFromCompletionUsesTodayAsBaseIncludingUntilAndEarlyCompletion() async throws {
        // Clock is fixed at 2026-11-15 (noon).
        let api = try await makeAPI()
        let me = try #require(try await api.listMembers().first(where: \.isMe))

        // Overdue: startDay 2026-11-10, INTERVAL=3, today=2026-11-15 -> base=today -> 2026-11-18
        // (with due-date base it would be 11-10 -> 11-13 -> 11-16).
        let overdue = try await api.createTask(CreateTaskInput(
            title: "逾期依完成日",
            start: "2026-11-10",
            repeat: "RRULE:FREQ=DAILY;INTERVAL=3",
            repeatFrom: "completion"
        ))
        let overdueClone = try await api.completeTask(id: overdue.id)
        #expect(overdueClone.id != overdue.id)
        #expect(overdueClone.status == 2)
        #expect(overdueClone.completedBy == me.id)
        #expect(overdueClone.repeat == nil)
        #expect(overdueClone.repeatFrom == nil)
        let overdueAdvanced = try await api.getTask(id: overdue.id)
        #expect(overdueAdvanced.schedule?.startDay == LocalDay(year: 2026, month: 11, day: 18))
        #expect(overdueAdvanced.repeatFrom == "completion")
        #expect(overdueAdvanced.completedBy == nil)

        // Early completion: startDay 2026-11-20, INTERVAL=3, today=2026-11-15 -> base=today -> 2026-11-18.
        let early = try await api.createTask(CreateTaskInput(
            title: "提早完成",
            start: "2026-11-20",
            repeat: "RRULE:FREQ=DAILY;INTERVAL=3",
            repeatFrom: "completion"
        ))
        _ = try await api.completeTask(id: early.id)
        let earlyAdvanced = try await api.getTask(id: early.id)
        #expect(earlyAdvanced.schedule?.startDay == LocalDay(year: 2026, month: 11, day: 18))

        // Past UNTIL from completion date: 2026-11-15 + 3 = 2026-11-18 > 2026-11-17 -> plain complete, no clone.
        let bounded = try await api.createTask(CreateTaskInput(
            title: "有結束日依完成日",
            start: "2026-11-10",
            repeat: "RRULE:FREQ=DAILY;INTERVAL=3;UNTIL=20261117",
            repeatFrom: "completion"
        ))
        let boundedDone = try await api.completeTask(id: bounded.id)
        #expect(boundedDone.id == bounded.id)
        #expect(boundedDone.status == 2)
        #expect(boundedDone.completedBy == me.id)
    }

    @Test func completedByOnPlainExistingCloneAndUncompleteAndChecklistCompletedAt() async throws {
        let api = try await makeAPI()
        let me = try #require(try await api.listMembers().first(where: \.isMe))

        // Plain task complete sets completedBy; uncomplete clears it.
        let plain = try await api.createTask(CreateTaskInput(title: "單次任務", subtasks: ["項目一", "項目二"]))
        let item1 = plain.items[0]
        #expect(item1.completedAt == nil)

        let checked = try await api.updateChecklistItem(id: item1.id, title: nil, done: true)
        #expect(checked.status == 1)
        #expect(checked.completedAt == noon.epochMillis)

        // Editing title alone preserves completedAt.
        let renamed = try await api.updateChecklistItem(id: item1.id, title: "項目一改名", done: nil)
        #expect(renamed.status == 1)
        #expect(renamed.completedAt == noon.epochMillis)

        let unchecked = try await api.updateChecklistItem(id: item1.id, title: nil, done: false)
        #expect(unchecked.status == 0)
        #expect(unchecked.completedAt == nil)

        let plainDone = try await api.completeTask(id: plain.id)
        #expect(plainDone.completedBy == me.id)
        let plainReopened = try await api.uncompleteTask(id: plain.id)
        #expect(plainReopened.completedBy == nil)

        // Repeating task: clone copy keeps checklist completedAt; reopened original clears it.
        let rep = try await api.createTask(CreateTaskInput(
            title: "重複子項目",
            start: "2026-11-15",
            repeat: "RRULE:FREQ=DAILY",
            subtasks: ["完成項", "未完成項"]
        ))
        _ = try await api.updateChecklistItem(id: rep.items[0].id, title: nil, done: true)
        let clone = try await api.completeTask(id: rep.id)
        #expect(clone.completedBy == me.id)
        #expect(clone.items.count == 2)
        #expect(clone.items[0].status == 1)
        #expect(clone.items[0].completedAt == noon.epochMillis)
        #expect(clone.items[1].status == 0)
        #expect(clone.items[1].completedAt == nil)

        let reopenedRep = try await api.getTask(id: rep.id)
        #expect(reopenedRep.items.allSatisfy { $0.status == 0 && $0.completedAt == nil })

        // Re-completing an existing open clone also sets completedBy.
        let reopenedClone = try await api.uncompleteTask(id: clone.id)
        #expect(reopenedClone.completedBy == nil)
        var moveBack = UpdateTaskInput(taskId: rep.id)
        moveBack.schedule = .set(.allDay(LocalDay(year: 2026, month: 11, day: 15)))
        _ = try await api.updateTask(moveBack)
        let reCompletedClone = try await api.completeTask(id: rep.id)
        #expect(reCompletedClone.id == clone.id)
        #expect(reCompletedClone.status == 2)
        #expect(reCompletedClone.completedBy == me.id)
    }

    @Test func dateDraftDiffsRepeatFromAndCodableKeysUseSnakeCase() async throws {
        let api = try await makeAPI()
        let task = try await api.createTask(CreateTaskInput(
            title: "草稿測試",
            start: "2026-11-15T09:00:00-0500",
            due: "2026-11-15T10:00:00-0500",
            timeZone: "America/New_York",
            repeat: "RRULE:FREQ=DAILY",
            repeatFrom: "completion",
            subtasks: ["子項"]
        ))
        _ = try await api.updateChecklistItem(id: task.items[0].id, title: nil, done: true)
        let loaded = try await api.getTask(id: task.id)

        // Unchanged draft leaves repeatFrom unset.
        var draft = DateDraft(task: loaded)
        #expect(draft.repeatFrom == "completion")
        let unchanged = draft.updateInput(for: loaded)
        #expect(unchanged.schedule.isUnset)
        #expect(unchanged.repeat.isUnset)
        #expect(unchanged.repeatFrom.isUnset)

        // Changing repeatFrom alone leaves schedule unset.
        draft.repeatFrom = nil
        let clearOnly = draft.updateInput(for: loaded)
        #expect(clearOnly.schedule.isUnset)
        #expect(clearOnly.repeat.isUnset)
        if case .clear = clearOnly.repeatFrom {} else { Issue.record("Expected repeatFrom .clear") }

        // Clearing repeatRule clears repeatFrom even if draft.repeatFrom was still set.
        var draftClearRepeat = DateDraft(task: loaded)
        draftClearRepeat.repeatRule = nil
        let clearedRepeat = draftClearRepeat.updateInput(for: loaded)
        if case .clear = clearedRepeat.repeat {} else { Issue.record("Expected repeat .clear") }
        if case .clear = clearedRepeat.repeatFrom {} else { Issue.record("Expected repeatFrom .clear") }

        // Snake-case Codable round-trip for TodoTask, ChecklistItem, CreateTaskInput, UpdateTaskInput.
        let encodedTask = try DayDoJSON.encoder.encode(loaded)
        let taskJSON = try #require(String(data: encodedTask, encoding: .utf8))
        #expect(taskJSON.contains("\"repeat_from\""))
        #expect(taskJSON.contains("\"completed_at\""))
        let decodedTask = try DayDoJSON.decoder.decode(TodoTask.self, from: encodedTask)
        #expect(decodedTask.repeatFrom == "completion")
        #expect(decodedTask.items[0].completedAt == noon.epochMillis)

        var patch = UpdateTaskInput(taskId: loaded.id)
        patch.repeatFrom = .set("completion")
        let encodedPatch = try DayDoJSON.encoder.encode(patch)
        let patchJSON = try #require(String(data: encodedPatch, encoding: .utf8))
        #expect(patchJSON.contains("\"repeat_from\""))
        let decodedPatch = try DayDoJSON.decoder.decode(UpdateTaskInput.self, from: encodedPatch)
        #expect(decodedPatch.repeatFrom == .set("completion"))
    }

    @Test func updateTagInPlaceForCaseOrColorAndRenameWithCreateReviveAndMerge() async throws {
        let api = try await makeAPI()
        let projects = try await api.listProjects(includeArchived: false)
        let inbox = try #require(projects.first { $0.isInbox })
        let work = try #require(projects.first { $0.name == "工作" })

        let alpha = try await api.createTag(label: "alpha", color: "#B6C1FF")
        #expect(alpha.name == "alpha")
        #expect(alpha.label == "alpha")
        #expect(alpha.color == "#B6C1FF")

        let inboxTask = try await api.createTask(CreateTaskInput(projectId: inbox.id, title: "信箱任務", tags: ["alpha", "keep"]))
        let workTask = try await api.createTask(CreateTaskInput(projectId: work.id, title: "工作任務", tags: ["alpha"]))

        // 1. Case-only change updates in place without touching tasks.
        let seqBeforeCase = (try await api.pendingChanges(limit: 1000).last?.seq) ?? 0
        let cased = try await api.updateTag(name: "alpha", label: "Alpha", color: nil)
        #expect(cased.name == "alpha")
        #expect(cased.label == "Alpha")
        #expect(cased.color == "#B6C1FF")
        let caseChanges = try await api.pendingChanges(limit: 1000).filter { ($0.seq ?? 0) > seqBeforeCase }
        #expect(caseChanges.filter { $0.entity == "task" }.isEmpty)
        #expect(caseChanges.map(\.entityId) == ["alpha"])

        // 2. Color-only change updates in place without touching tasks.
        let seqBeforeColor = (try await api.pendingChanges(limit: 1000).last?.seq) ?? 0
        let colored = try await api.updateTag(name: "alpha", label: nil, color: "#9FE0C4")
        #expect(colored.name == "alpha")
        #expect(colored.label == "Alpha")
        #expect(colored.color == "#9FE0C4")
        let colorChanges = try await api.pendingChanges(limit: 1000).filter { ($0.seq ?? 0) > seqBeforeColor }
        #expect(colorChanges.filter { $0.entity == "task" }.isEmpty)
        #expect(colorChanges.map(\.entityId) == ["alpha"])

        // 3. Key-changing rename to a brand-new key creates new row, soft-deletes old, rewrites own non-shared tasks.
        let seqBeforeRename = (try await api.pendingChanges(limit: 1000).last?.seq) ?? 0
        let renamed = try await api.updateTag(name: "alpha", label: "#Beta", color: nil)
        #expect(renamed.name == "beta")
        #expect(renamed.label == "Beta")
        #expect(renamed.color == "#9FE0C4")
        let tagsAfterRename = try await api.listTags()
        #expect(!tagsAfterRename.contains { $0.name == "alpha" })
        #expect(tagsAfterRename.contains { $0.name == "beta" && $0.label == "Beta" && $0.color == "#9FE0C4" })
        #expect(try await api.getTask(id: inboxTask.id).tags == ["beta", "keep"])
        #expect(try await api.getTask(id: workTask.id).tags == ["beta"])
        let renameChanges = try await api.pendingChanges(limit: 1000).filter { ($0.seq ?? 0) > seqBeforeRename }
        #expect(renameChanges.contains { $0.entity == "tag" && $0.entityId == "beta" })
        #expect(renameChanges.contains { $0.entity == "tag" && $0.entityId == "alpha" })
        #expect(Set(renameChanges.filter { $0.entity == "task" }.map(\.entityId)) == Set([inboxTask.id, workTask.id]))

        // 4. Key-changing rename to a previously soft-deleted key revives it (inheriting old color, or using passed color).
        _ = try await api.createTag(label: "gamma", color: "#FFB3A8")
        try await api.deleteTag(name: "gamma")
        #expect(!(try await api.listTags().contains { $0.name == "gamma" }))
        let revivedGamma = try await api.updateTag(name: "beta", label: "Gamma", color: nil)
        #expect(revivedGamma.name == "gamma")
        #expect(revivedGamma.label == "Gamma")
        #expect(revivedGamma.color == "#9FE0C4")
        let tagsAfterRevive = try await api.listTags()
        #expect(!tagsAfterRevive.contains { $0.name == "beta" })
        #expect(tagsAfterRevive.contains { $0.name == "gamma" && $0.label == "Gamma" && $0.color == "#9FE0C4" })
        #expect(try await api.getTask(id: inboxTask.id).tags == ["gamma", "keep"])
        #expect(try await api.getTask(id: workTask.id).tags == ["gamma"])

        // 5. Key-changing rename with an explicit color applies the new color to the created row.
        let recolored = try await api.updateTag(name: "gamma", label: "Delta", color: "#8FD3FF")
        #expect(recolored.name == "delta")
        #expect(recolored.label == "Delta")
        #expect(recolored.color == "#8FD3FF")
        #expect(try await api.getTask(id: inboxTask.id).tags == ["delta", "keep"])
        #expect(try await api.getTask(id: workTask.id).tags == ["delta"])

        // 6. Key-changing rename to an existing live tag merges into it, keeps target color, and deduplicates task tags.
        let targetLive = try await api.createTag(label: "Target", color: "#D6B3FF")
        #expect(targetLive.color == "#D6B3FF")
        var addBoth = UpdateTaskInput(taskId: inboxTask.id)
        addBoth.tags = ["target", "delta", "keep"]
        _ = try await api.updateTask(addBoth)

        let seqBeforeMerge = (try await api.pendingChanges(limit: 1000).last?.seq) ?? 0
        let merged = try await api.updateTag(name: "delta", label: "target", color: "#111111")
        #expect(merged.name == "target")
        #expect(merged.label == "Target")
        #expect(merged.color == "#D6B3FF")
        let tagsAfterMerge = try await api.listTags()
        #expect(!tagsAfterMerge.contains { $0.name == "delta" })
        #expect(tagsAfterMerge.contains { $0.name == "target" && $0.color == "#D6B3FF" })
        #expect(try await api.getTask(id: inboxTask.id).tags == ["target", "keep"])
        #expect(try await api.getTask(id: workTask.id).tags == ["target"])
        let mergeChanges = try await api.pendingChanges(limit: 1000).filter { ($0.seq ?? 0) > seqBeforeMerge }
        #expect(!mergeChanges.contains { $0.entity == "tag" && $0.entityId == "target" })
        #expect(mergeChanges.contains { $0.entity == "tag" && $0.entityId == "delta" })

        // 7. Invalid label and missing/deleted tag are rejected.
        await #expect(throws: DayDoError.self) {
            _ = try await api.updateTag(name: "target", label: "  ###  ", color: nil)
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.updateTag(name: "delta", label: "Nope", color: nil)
        }
    }

    @Test func deleteAndRenameTagFollowLiveMemberCountAfterUnsharing() async throws {
        let api = try await makeAPI()
        let work = try #require(try await api.listProjects(includeArchived: false).first { $0.name == "工作" })
        let nowMs = EpochMillis(noon.timeIntervalSince1970 * 1000)
        try await api.database.writer.write { db in
            try MemberRecord(
                id: "partner-1", name: "夥伴", initial: "夥", color: "#4AA8E8",
                isMe: false, createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
            try ProjectMemberRecord(
                projectId: work.id, memberId: "partner-1", role: "editor",
                createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
        }
        #expect(try await api.getProject(id: work.id).isShared == true)

        let task = try await api.createTask(CreateTaskInput(projectId: work.id, title: "清單任務", tags: ["solo", "shared"]))

        // While shared (2 live members), deleteTag keeps the tag on the task.
        try await api.deleteTag(name: "shared")
        #expect(try await api.getTask(id: task.id).tags == ["solo", "shared"])

        // After removing the other member (back to 1 live member), Project.isShared is false so rename/delete apply.
        try await api.removeMember(projectId: work.id, memberId: "partner-1")
        #expect(try await api.getProject(id: work.id).isShared == false)

        _ = try await api.updateTag(name: "solo", label: "Renamed", color: nil)
        #expect(try await api.getTask(id: task.id).tags == ["renamed", "shared"])

        try await api.deleteTag(name: "renamed")
        #expect(try await api.getTask(id: task.id).tags == ["shared"])
    }

    @Test func reorderTaskReordersRecordsOutboxAndValidatesBoundsAndPermissions() async throws {
        let api = try await makeAPI()
        let today = LocalDay("2026-11-15")!
        let projects = try await api.listProjects(includeArchived: false)
        let work = try #require(projects.first { $0.name == "工作" })
        let personal = try #require(projects.first { $0.name == "個人" })

        // Create 3 all-day today tasks in the same project; createTask inserts at the top via SortKey.before(min).
        let t1 = try await api.createTask(CreateTaskInput(projectId: work.id, title: "一", schedule: .allDay(today)))
        let t2 = try await api.createTask(CreateTaskInput(projectId: work.id, title: "二", schedule: .allDay(today)))
        let t3 = try await api.createTask(CreateTaskInput(projectId: work.id, title: "三", schedule: .allDay(today)))
        // Initial order: [t3, t2, t1]
        let initialOrder = try await api.listSections(.project(work.id)).first(where: { $0.kind == .today })?.tasks.map(\.id)
        #expect(initialOrder == [t3.id, t2.id, t1.id])

        // 1. Move t3 after t1 (to the end): [t2, t1, t3]
        let changesBeforeMove = try await api.pendingChanges(limit: 1000).count
        let movedEnd = try await api.reorderTask(id: t3.id, afterTaskId: t1.id, beforeTaskId: nil)
        #expect(movedEnd.sortKey > t1.sortKey)
        let afterEnd = try await api.listSections(.project(work.id)).first(where: { $0.kind == .today })?.tasks.map(\.id)
        #expect(afterEnd == [t2.id, t1.id, t3.id])
        let changesAfterEnd = try await api.pendingChanges(limit: 1000)
        #expect(changesAfterEnd.count == changesBeforeMove + 1)
        #expect(changesAfterEnd.last?.entity == "task")
        #expect(changesAfterEnd.last?.entityId == t3.id)
        #expect(changesAfterEnd.last?.fields == ["sortKey"])

        // 2. Move t3 between t2 and t1: [t2, t3, t1]
        let movedMid = try await api.reorderTask(id: t3.id, afterTaskId: t2.id, beforeTaskId: t1.id)
        #expect(t2.sortKey < movedMid.sortKey && movedMid.sortKey < t1.sortKey)
        let afterMid = try await api.listSections(.project(work.id)).first(where: { $0.kind == .today })?.tasks.map(\.id)
        #expect(afterMid == [t2.id, t3.id, t1.id])

        // 3. No-op when already strictly between neighbors (and when both bounds are nil): no new outbox change.
        let changesBeforeNoop = try await api.pendingChanges(limit: 1000).count
        let noopBetween = try await api.reorderTask(id: t3.id, afterTaskId: t2.id, beforeTaskId: t1.id)
        #expect(noopBetween.sortKey == movedMid.sortKey)
        let noopOpen = try await api.reorderTask(id: t3.id, afterTaskId: nil, beforeTaskId: nil)
        #expect(noopOpen.sortKey == movedMid.sortKey)
        let noopAlreadyFirst = try await api.reorderTask(id: t2.id, afterTaskId: nil, beforeTaskId: t3.id)
        #expect(noopAlreadyFirst.sortKey == t2.sortKey)
        let noopAlreadyLast = try await api.reorderTask(id: t1.id, afterTaskId: t3.id, beforeTaskId: nil)
        #expect(noopAlreadyLast.sortKey == t1.sortKey)
        #expect(try await api.pendingChanges(limit: 1000).count == changesBeforeNoop)

        // 4. Move t1 before t2 (to the top): [t1, t2, t3]
        let movedTop = try await api.reorderTask(id: t1.id, afterTaskId: nil, beforeTaskId: t2.id)
        #expect(movedTop.sortKey < t2.sortKey)
        let afterTop = try await api.listSections(.project(work.id)).first(where: { $0.kind == .today })?.tasks.map(\.id)
        #expect(afterTop == [t1.id, t2.id, t3.id])

        // 5. Invalid neighbor bounds: inverted (after > before), equal (after == before), self-relative, missing/deleted.
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: t3.id, afterTaskId: t2.id, beforeTaskId: t1.id) // t2 > t1 now
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: t3.id, afterTaskId: t2.id, beforeTaskId: t2.id)
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: t2.id, afterTaskId: t2.id, beforeTaskId: t3.id)
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: t2.id, afterTaskId: t1.id, beforeTaskId: t2.id)
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: t2.id, afterTaskId: "missing", beforeTaskId: nil)
        }
        try await api.deleteTask(id: t3.id)
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: t2.id, afterTaskId: t3.id, beforeTaskId: nil)
        }

        // 6. Cross-project equal sortKeys reject between-pair with invalid, and viewer list forbids reordering.
        let pTask = try await api.createTask(CreateTaskInput(projectId: personal.id, title: "個人任務", schedule: .allDay(today)))
        let otherEditable = try await api.createTask(CreateTaskInput(projectId: personal.id, title: "個人二", schedule: .allDay(today)))
        let nowMs = EpochMillis(noon.timeIntervalSince1970 * 1000)
        let me = try #require(try await api.listMembers().first { $0.isMe })
        try await api.database.writer.write { db in
            // Force a cross-project equal sortKey pair and a viewer-only list with a task.
            try db.execute(sql: "UPDATE task SET sortKey = ? WHERE id = ?", arguments: [t2.sortKey, pTask.id])
            try ProjectRecord(
                id: "viewer-list", name: "唯讀", color: "#4AA8E8", icon: nil, folderId: nil,
                viewMode: "list", kind: "task", isInbox: false, ownerId: "other-owner",
                sortKey: "zz", showInSmart: "all", notifyMode: "all", archivedAt: nil,
                createdAt: nowMs, updatedAt: nowMs, deletedAt: nil
            ).insert(db)
            try ProjectMemberRecord(
                projectId: "viewer-list", memberId: me.id, role: "viewer",
                createdAt: nowMs, updatedAt: nowMs
            ).insert(db)
            try TaskRecord(
                id: "viewer-task", projectId: "viewer-list", title: "別人任務", content: "",
                priority: 0, status: 0, startDay: today.description, startMinute: nil,
                endDay: nil, endMinute: nil, timeZone: nil,
                reminders: [], repeatRule: nil, tags: [], assigneeId: nil, sortKey: "m",
                completedAt: nil, sourceRaw: nil, importNote: nil,
                createdAt: nowMs, updatedAt: nowMs, deletedAt: nil
            ).insert(db)
        }
        await #expect(throws: DayDoError.self) {
            _ = try await api.reorderTask(id: otherEditable.id, afterTaskId: t2.id, beforeTaskId: pTask.id)
        }
        do {
            _ = try await api.reorderTask(id: "viewer-task", afterTaskId: nil, beforeTaskId: t1.id)
            Issue.record("Expected viewer reorder to fail with forbidden")
        } catch DayDoError.forbidden {
            // expected
        }
        // An editable task CAN be placed relative to a viewer-list task in a smart list (only the editable task is written).
        let relativeToViewer = try await api.reorderTask(id: otherEditable.id, afterTaskId: "viewer-task", beforeTaskId: nil)
        #expect(relativeToViewer.sortKey > "m")
    }

    @Test func listSectionsUsesExplicitTodayForGroupingAndCompletedToday() async throws {
        let api = try await makeAPI() // fixed at 2026-11-15 12:00 Asia/Taipei
        let yesterday = LocalDay("2026-11-14")!
        let today = LocalDay("2026-11-15")!
        let tomorrow = LocalDay("2026-11-16")!

        let hiddenList = try await api.createProject(CreateProjectInput(name: "隱藏清單"))
        var hideInput = UpdateProjectInput(projectId: hiddenList.id)
        hideInput.showInSmart = "none"
        _ = try await api.updateProject(hideInput)

        _ = try await api.createTask(CreateTaskInput(title: "今天待辦", start: "2026-11-15T18:00"))
        _ = try await api.createTask(CreateTaskInput(title: "明天待辦", start: "2026-11-16T09:00"))
        _ = try await api.createTask(CreateTaskInput(projectId: hiddenList.id, title: "隱藏明天", start: "2026-11-16T10:00"))
        let doneToday = try await api.createTask(CreateTaskInput(title: "今天完成", start: "2026-11-15"))
        _ = try await api.completeTask(id: doneToday.id)
        let doneHidden = try await api.createTask(CreateTaskInput(projectId: hiddenList.id, title: "隱藏已完成", start: "2026-11-15"))
        _ = try await api.completeTask(id: doneHidden.id)
        let doneYesterday = try await api.createTask(CreateTaskInput(title: "昨天完成", start: "2026-11-14"))
        _ = try await api.completeTask(id: doneYesterday.id)
        let yesterdayNoonMs = yesterday.date(minute: 12 * 60, in: taipei).epochMillis
        try await api.database.writer.write { db in
            try db.execute(sql: "UPDATE task SET completedAt = ? WHERE id = ?", arguments: [yesterdayNoonMs, doneYesterday.id])
        }

        // nil defaults to device today (2026-11-15): includes only tasks completed on 11-15 in smart lists.
        let defaultToday = try await api.listSections(.smart(.today))
        let explicitToday = try await api.listSections(.smart(.today), today: today)
        #expect(defaultToday.map(\.kind) == explicitToday.map(\.kind))
        #expect(explicitToday.first(where: { $0.kind == .today })?.tasks.map(\.title) == ["今天待辦"])
        #expect(explicitToday.first(where: { $0.kind == .completed })?.tasks.map(\.title) == ["今天完成"])

        // Tomorrow (2026-11-16): 11-15 active task becomes overdue, 11-16 task becomes today,
        // hidden list stays excluded, and 11-15 completed task is NOT in 11-16 completedToday.
        let asTomorrow = try await api.listSections(.smart(.today), today: tomorrow)
        #expect(asTomorrow.first(where: { $0.kind == .overdue })?.tasks.map(\.title) == ["今天待辦"])
        #expect(asTomorrow.first(where: { $0.kind == .today })?.tasks.map(\.title) == ["明天待辦"])
        #expect(asTomorrow.first(where: { $0.kind == .completed }) == nil)

        // Yesterday (2026-11-14): only tasks completed on 11-14 appear (upper bound excludes 11-15 completions).
        let asYesterday = try await api.listSections(.smart(.today), today: yesterday)
        #expect(asYesterday.first(where: { $0.kind == .completed })?.tasks.map(\.title) == ["昨天完成"])
    }
}
