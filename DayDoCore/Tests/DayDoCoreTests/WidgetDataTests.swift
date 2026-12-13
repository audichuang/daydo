import Foundation
import Testing
@testable import DayDoCore

extension FileBackedDatabaseTests {
@Suite struct WidgetDataTests {
    private func makeProject(_ id: String, name: String, color: String, showInSmart: String = "all") -> Project {
        Project(
            id: id,
            name: name,
            color: color,
            viewMode: "list",
            kind: "TASK",
            isInbox: false,
            ownerId: "me",
            sortKey: id,
            showInSmart: showInSmart,
            notifyMode: "all",
            archived: false,
            memberIds: ["me"],
            activeCount: 0,
            createdAt: 0,
            updatedAt: 0
        )
    }

    private func makeTask(
        _ id: String,
        title: String = "T",
        projectId: String = "p1",
        priority: Priority = .none,
        status: Int = 0,
        schedule: Schedule? = nil,
        sortKey: String? = nil
    ) -> TodoTask {
        TodoTask(
            id: id,
            projectId: projectId,
            title: title,
            content: "",
            priority: priority,
            status: status,
            schedule: schedule,
            start: nil,
            due: nil,
            allDay: schedule?.isAllDay ?? false,
            timeZone: nil,
            reminders: [],
            repeat: nil,
            tags: [],
            items: [],
            assigneeId: nil,
            sortKey: sortKey ?? id,
            completedAt: nil,
            createdAt: 0,
            updatedAt: 0,
            deletedAt: nil,
            attachments: [],
            commentCount: 0,
            sourceRaw: nil,
            importNote: nil
        )
    }

    @Test func miniWeeksGroupGridIntoWeeksWithInMonthTodayAndDotState() {
        let tasks = [
            makeTask("in", schedule: .allDay(day("2026-11-05"))),
            // Spill-over day from the next month shows no dot even with an event.
            makeTask("out", schedule: .allDay(day("2026-12-02"))),
        ]
        let data = WidgetCalendarData.build(tasks: tasks, projectsById: ["p1": makeProject("p1", name: "P", color: "#4AA8E8")], today: day("2026-11-18"))
        let weeks = data.miniWeeks
        #expect(weeks.count == data.miniDays.count / 7)
        #expect(weeks.allSatisfy { $0.count == 7 })
        #expect(weeks.flatMap { $0 }.map(\.day) == data.miniDays)
        let cells = Dictionary(uniqueKeysWithValues: weeks.flatMap { $0 }.map { ($0.day, $0) })
        #expect(cells[day("2026-11-05")]?.hasEvent == true)
        #expect(cells[day("2026-11-06")]?.hasEvent == false)
        #expect(cells[day("2026-12-02")]?.inMonth == false)
        #expect(cells[day("2026-12-02")]?.hasEvent == false)
        #expect(cells[day("2026-11-18")]?.isToday == true)
        #expect(weeks.flatMap { $0 }.filter(\.isToday).count == 1)
    }

    @Test func deepLinksRoundTripAndDoNotCollideWithInvites() {
        #expect(WidgetDeepLink(url: WidgetDeepLink.today.url) == .today)
        #expect(WidgetDeepLink(url: WidgetDeepLink.compose.url) == .compose)
        #expect(WidgetDeepLink.compose.url.absoluteString == "daydo://compose")
        #expect(WidgetDeepLink(url: URL(string: "daydo://compose")!) == .compose)
        // daydo://compose/<projectId> is compose-in-list (U2); a deeper path is still rejected.
        #expect(WidgetDeepLink(url: URL(string: "daydo://compose/extra")!) == .composeInList("extra"))
        #expect(WidgetDeepLink(url: URL(string: "daydo://compose/a/b")!) == nil)
        #expect(WidgetDeepLink.composeInList("p-1").url.absoluteString == "daydo://compose/p-1")
        #expect(WidgetDeepLink(url: WidgetDeepLink.composeInList("p-1").url) == .composeInList("p-1"))
        #expect(WidgetDeepLink.project("p-1").url.absoluteString == "daydo://project/p-1")
        #expect(WidgetDeepLink(url: WidgetDeepLink.project("p-1").url) == .project("p-1"))
        #expect(WidgetDeepLink(url: URL(string: "daydo://project")!) == nil)
        #expect(WidgetDeepLink(url: URL(string: "daydo://project/p-1/x")!) == nil)
        #expect(WidgetDeepLink(url: WidgetDeepLink.task("t-123").url) == .task("t-123"))
        #expect(WidgetDeepLink(url: WidgetDeepLink.calendar(nil).url) == .calendar(nil))
        #expect(WidgetDeepLink(url: WidgetDeepLink.calendar(day("2026-11-15")).url) == .calendar(day("2026-11-15")))
        #expect(WidgetDeepLink(url: WidgetDeepLink.dayView(day("2026-11-15")).url) == .dayView(day("2026-11-15")))
        #expect(WidgetDeepLink.dayView(day("2026-11-15")).url.absoluteString == "daydo://calendar/2026-11-15/day")
        // URLs from widgets built before the day-view variant still open the plain calendar day.
        #expect(WidgetDeepLink(url: URL(string: "daydo://calendar/2026-11-15")!) == .calendar(day("2026-11-15")))
        #expect(WidgetDeepLink(url: URL(string: "daydo://calendar")!) == .calendar(nil))
        #expect(WidgetDeepLink(url: URL(string: "daydo://calendar/2026-11-15/week")!) == nil)
        #expect(WidgetDeepLink(url: URL(string: "daydo://calendar/2026-11-15/day/x")!) == nil)

        // Invite links must not parse as widget links, and widget links must not parse as invites.
        #expect(WidgetDeepLink(url: URL(string: "daydo://invite/abc123")!) == nil)
        #expect(SyncEngine.parseInviteCode(from: WidgetDeepLink.today.url) == nil)
        #expect(SyncEngine.parseInviteCode(from: WidgetDeepLink.compose.url) == nil)
        #expect(SyncEngine.parseInviteCode(from: WidgetDeepLink.task("t-123").url) == nil)
        #expect(SyncEngine.parseInviteCode(from: WidgetDeepLink.calendar(day("2026-11-15")).url) == nil)
        #expect(SyncEngine.parseInviteCode(from: WidgetDeepLink.dayView(day("2026-11-15")).url) == nil)
        #expect(SyncEngine.parseInviteCode(from: URL(string: "daydo://invite/abc123")!) == "abc123")
    }

    @Test func todayDataOrdersOverdueFirstAndRollsOverAtMidnight() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-today-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = day("2026-11-15").date(minute: 17 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)

        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            _ = try await store.api.createTask(CreateTaskInput(
                title: "Yesterday task",
                start: "2026-11-14T17:00:00+0800",
                timeZone: "Asia/Taipei"
            ))
            _ = try await store.api.createTask(CreateTaskInput(
                title: "Today meeting",
                start: "2026-11-15T18:00:00+0800",
                due: "2026-11-15T18:30:00+0800",
                timeZone: "Asia/Taipei"
            ))
            _ = try await store.api.createTask(CreateTaskInput(
                title: "Today single all-day",
                start: "2026-11-15",
                allDay: true
            ))
            _ = try await store.api.createTask(CreateTaskInput(
                title: "Multi-day trip",
                start: "2026-11-13",
                due: "2026-11-16",
                allDay: true
            ))
            _ = try await store.api.createTask(CreateTaskInput(
                title: "Tomorrow task",
                start: "2026-11-16T09:00:00+0800",
                timeZone: "Asia/Taipei"
            ))
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let entries = try await WidgetTodayData.loadTimeline(from: readAPI, now: now, timeZone: taipei)
        #expect(entries.count == 2)

        let todaySnap = entries[0].data
        #expect(todaySnap.today == day("2026-11-15"))
        #expect(todaySnap.totalCount == 4)
        #expect(todaySnap.completedItems.isEmpty)
        #expect(todaySnap.overdueItems.map(\.task.title) == ["Yesterday task"])
        #expect(todaySnap.overdueItems.first?.timeLabel == "逾期")
        #expect(todaySnap.todayItems.first(where: { $0.task.title == "Today meeting" })?.timeLabel == "18:00")
        #expect(todaySnap.todayItems.first(where: { $0.task.title == "Multi-day trip" })?.timeLabel == "全天")
        #expect(todaySnap.todayItems.first(where: { $0.task.title == "Today single all-day" })?.timeLabel == "")

        // At midnight 2026-11-16 00:00, unfinished Nov 15 tasks become overdue and Tomorrow task moves to today.
        let midnightSnap = entries[1]
        #expect(midnightSnap.date == day("2026-11-16").date(minute: 0, in: taipei))
        #expect(midnightSnap.data.today == day("2026-11-16"))
        #expect(midnightSnap.data.overdueItems.count == 3)
        #expect(midnightSnap.data.todayItems.map(\.task.title).contains("Multi-day trip"))
        #expect(midnightSnap.data.todayItems.map(\.task.title).contains("Tomorrow task"))
        #expect(midnightSnap.data.completedItems.isEmpty)
    }

    @Test func listScopeKeepsAllActiveDateSectionsLabelledByDateAndRollsOver() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-list-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = day("2026-11-15").date(minute: 17 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)
        let workId: String
        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            let work = try #require(try await store.api.listProjects(includeArchived: false).first { $0.name == "工作" })
            workId = work.id
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "逾期", start: "2026-11-14", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "今天會議", start: "2026-11-15T18:00:00+0800", timeZone: "Asia/Taipei"))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "明天", start: "2026-11-16", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "之後", start: "2026-11-20", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "無日期"))
            let done = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "已完成", start: "2026-11-15", allDay: true))
            _ = try await store.api.completeTask(id: done.id)
            // Another list's task must not leak into this list's widget.
            _ = try await store.api.createTask(CreateTaskInput(title: "收件匣今天", start: "2026-11-15", allDay: true))
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let entries = try await WidgetTodayData.loadTimeline(from: readAPI, now: now, timeZone: taipei, scope: .project(workId))
        let snap = entries[0].data
        #expect(snap.overdueItems.map(\.task.title) == ["逾期"])
        #expect(snap.todayItems.map(\.task.title) == ["今天會議", "明天", "之後", "無日期"])
        #expect(snap.todayItems.map(\.timeLabel) == ["18:00", "明天", "之後", "無日期"])
        #expect(snap.completedItems.isEmpty)
        #expect(snap.totalCount == 5)

        let midnight = entries[1].data
        #expect(midnight.overdueItems.map(\.task.title) == ["逾期", "今天會議"])
        #expect(midnight.todayItems.map(\.task.title) == ["明天", "之後", "無日期"])
        #expect(midnight.todayItems.first?.timeLabel == "")

        // Smart scopes other than 今天 use the same builder: 最近7天 labels rows by day title.
        let next7 = try await WidgetTodayData.load(from: readAPI, today: day("2026-11-15"), scope: .smart(.next7))
        #expect(next7.overdueItems.map(\.task.title) == ["逾期"])
        #expect(next7.todayItems.first { $0.task.title == "明天" }?.timeLabel == "明天")
        #expect(next7.todayItems.first { $0.task.title == "之後" }?.timeLabel == "11 月 20 日 週五")
    }

    @Test func listScopeListsMultiDayTaskOnceAcrossDateSections() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-multiday-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let today = day("2026-11-15")
        let clock = Clock.fixed(today.date(minute: 9 * 60, in: taipei), timeZone: taipei)
        let workId: String
        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            let work = try #require(try await store.api.listProjects(includeArchived: false).first { $0.name == "工作" })
            workId = work.id
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "兩天", start: "2026-11-15", due: "2026-11-16", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "整週", start: "2026-11-15", due: "2026-11-21", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "明天", start: "2026-11-16", allDay: true))
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        for scope in [TaskScope.project(workId), .smart(.next7)] {
            let data = try await WidgetTodayData.load(from: readAPI, today: today, scope: scope)
            let ids = data.allItems.map(\.id)
            #expect(Set(ids).count == ids.count, "\(scope) lists a task twice: \(data.allItems.map(\.task.title))")
            #expect(data.allItems.map(\.task.title).sorted() == ["兩天", "整週", "明天"].sorted())
            #expect(data.totalCount == 3)
        }
    }

    @Test func todayAndByListIncludeCompletedTodayOnlyExcludeFromCountsAndDedupeProjectReads() async throws {
        final class CountingAPI: DayDoAPI, @unchecked Sendable {
            let base: any DayDoAPI
            let lock = NSLock()
            var listProjectsCalls = 0
            init(_ base: any DayDoAPI) { self.base = base }
            func listMembers() async throws -> [Member] { try await base.listMembers() }
            func updateMe(name: String, color: String?) async throws -> Member { try await base.updateMe(name: name, color: color) }
            func listFolders() async throws -> [Folder] { try await base.listFolders() }
            func createFolder(name: String) async throws -> Folder { try await base.createFolder(name: name) }
            func updateFolder(id: String, name: String) async throws -> Folder { try await base.updateFolder(id: id, name: name) }
            func deleteFolder(id: String) async throws { try await base.deleteFolder(id: id) }
            func listProjects(includeArchived: Bool) async throws -> [Project] {
                lock.withLock { listProjectsCalls += 1 }
                return try await base.listProjects(includeArchived: includeArchived)
            }
            func getProject(id: String) async throws -> Project { try await base.getProject(id: id) }
            func getProjectData(id: String) async throws -> ProjectData { try await base.getProjectData(id: id) }
            func createProject(_ input: CreateProjectInput) async throws -> Project { try await base.createProject(input) }
            func updateProject(_ input: UpdateProjectInput) async throws -> Project { try await base.updateProject(input) }
            func moveProject(id: String, beforeProjectId: String?) async throws -> Project { try await base.moveProject(id: id, beforeProjectId: beforeProjectId) }
            func duplicateProject(id: String) async throws -> Project { try await base.duplicateProject(id: id) }
            func transferProjectOwner(projectId: String, toMemberId: String) async throws -> Project { try await base.transferProjectOwner(projectId: projectId, toMemberId: toMemberId) }
            func deleteProject(id: String) async throws { try await base.deleteProject(id: id) }
            func listProjectMembers(projectId: String) async throws -> [ProjectMemberInfo] { try await base.listProjectMembers(projectId: projectId) }
            func updateMemberRole(projectId: String, memberId: String, role: String) async throws { try await base.updateMemberRole(projectId: projectId, memberId: memberId, role: role) }
            func removeMember(projectId: String, memberId: String) async throws { try await base.removeMember(projectId: projectId, memberId: memberId) }
            func listInvites(projectId: String) async throws -> [ProjectInvite] { try await base.listInvites(projectId: projectId) }
            func inviteMember(projectId: String, email: String, role: String) async throws -> ProjectInvite { try await base.inviteMember(projectId: projectId, email: email, role: role) }
            func cancelInvite(id: String) async throws { try await base.cancelInvite(id: id) }
            func updateInviteRole(id: String, role: String) async throws -> ProjectInvite { try await base.updateInviteRole(id: id, role: role) }
            func listTasks(_ query: TaskQuery) async throws -> [TodoTask] { try await base.listTasks(query) }
            func listSections(_ scope: TaskScope, limit: Int?, memberId: String?, today: LocalDay?) async throws -> [TaskSection] {
                try await base.listSections(scope, limit: limit, memberId: memberId, today: today)
            }
            func searchTasks(text: String, activeOnly: Bool) async throws -> [TodoTask] { try await base.searchTasks(text: text, activeOnly: activeOnly) }
            func getTask(id: String) async throws -> TodoTask { try await base.getTask(id: id) }
            func createTask(_ input: CreateTaskInput) async throws -> TodoTask { try await base.createTask(input) }
            func updateTask(_ input: UpdateTaskInput) async throws -> TodoTask { try await base.updateTask(input) }
            func completeTask(id: String, ifUpdatedAt: EpochMillis?) async throws -> TodoTask { try await base.completeTask(id: id, ifUpdatedAt: ifUpdatedAt) }
            func uncompleteTask(id: String) async throws -> TodoTask { try await base.uncompleteTask(id: id) }
            func deleteTask(id: String) async throws { try await base.deleteTask(id: id) }
            func restoreTask(id: String) async throws -> TodoTask { try await base.restoreTask(id: id) }
            func purgeTask(id: String) async throws { try await base.purgeTask(id: id) }
            func moveTask(id: String, toProjectId: String) async throws -> TodoTask { try await base.moveTask(id: id, toProjectId: toProjectId) }
            func reorderTask(id: String, afterTaskId: String?, beforeTaskId: String?) async throws -> TodoTask {
                try await base.reorderTask(id: id, afterTaskId: afterTaskId, beforeTaskId: beforeTaskId)
            }
            func getCompletedTasks(projectId: String?, limit: Int) async throws -> [TodoTask] { try await base.getCompletedTasks(projectId: projectId, limit: limit) }
            func postponeOverdue(taskIds: [String]) async throws -> Int { try await base.postponeOverdue(taskIds: taskIds) }
            func smartCounts() async throws -> SmartCounts { try await base.smartCounts() }
            func addChecklistItem(taskId: String, title: String) async throws -> ChecklistItem { try await base.addChecklistItem(taskId: taskId, title: title) }
            func updateChecklistItem(id: String, title: String?, done: Bool?) async throws -> ChecklistItem { try await base.updateChecklistItem(id: id, title: title, done: done) }
            func deleteChecklistItem(id: String) async throws { try await base.deleteChecklistItem(id: id) }
            func listTags() async throws -> [DayDoCore.Tag] { try await base.listTags() }
            func createTag(label: String, color: String?) async throws -> DayDoCore.Tag { try await base.createTag(label: label, color: color) }
            func updateTag(name: String, label: String?, color: String?) async throws -> DayDoCore.Tag { try await base.updateTag(name: name, label: label, color: color) }
            func deleteTag(name: String) async throws { try await base.deleteTag(name: name) }
            func uploadAttachment(taskId: String, fileName: String, data: Data, mimeType: String, originalPath: String?) async throws -> DayDoCore.Attachment {
                try await base.uploadAttachment(taskId: taskId, fileName: fileName, data: data, mimeType: mimeType, originalPath: originalPath)
            }
            func deleteAttachment(id: String) async throws { try await base.deleteAttachment(id: id) }
            func attachmentURL(_ attachment: DayDoCore.Attachment) -> URL? { base.attachmentURL(attachment) }
            func attachmentFile(_ attachment: DayDoCore.Attachment) async throws -> URL { try await base.attachmentFile(attachment) }
            func upcomingReminders(limit: Int) async throws -> [ScheduledReminder] { try await base.upcomingReminders(limit: limit) }
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-completed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let nov14 = day("2026-11-14")
        let nov15 = day("2026-11-15")
        let now = nov15.date(minute: 17 * 60, in: taipei)
        let yesterdayClock = Clock.fixed(nov14.date(minute: 15 * 60, in: taipei), timeZone: taipei)
        let todayClock = Clock.fixed(now, timeZone: taipei)

        do {
            // Complete one task on Nov 14 so we verify yesterday's completions stay excluded on Nov 15.
            let yStore = try DayDoStorage.openForApp(in: dir, clock: yesterdayClock)
            try await yStore.bootstrap()
            let allProjects = try await yStore.api.listProjects(includeArchived: false)
            let work = try #require(allProjects.first { $0.name == "工作" })
            let yDone = try await yStore.api.createTask(CreateTaskInput(projectId: work.id, title: "昨天已完成", start: "2026-11-14", allDay: true))
            _ = try await yStore.api.completeTask(id: yDone.id)
        }

        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: todayClock)
            let allProjects = try await store.api.listProjects(includeArchived: false)
            let work = try #require(allProjects.first { $0.name == "工作" })
            let personal = try #require(allProjects.first { $0.name == "個人" })
            let hidden = try await store.api.createProject(CreateProjectInput(name: "不進今天清單"))
            var hide = UpdateProjectInput(projectId: hidden.id)
            hide.showInSmart = "none"
            _ = try await store.api.updateProject(hide)

            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "工作待辦", start: "2026-11-15T18:00:00+0800", timeZone: "Asia/Taipei"))
            let workDone = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "工作已完成", start: "2026-11-15T10:00:00+0800", timeZone: "Asia/Taipei"))
            _ = try await store.api.completeTask(id: workDone.id)
            // Personal has ONLY a completed task today.
            let personalDone = try await store.api.createTask(CreateTaskInput(projectId: personal.id, title: "個人已完成", start: "2026-11-15", allDay: true))
            _ = try await store.api.completeTask(id: personalDone.id)
            // Hidden list task (active and completed) must stay excluded on both today and tomorrow.
            _ = try await store.api.createTask(CreateTaskInput(projectId: hidden.id, title: "隱藏明天", start: "2026-11-16", allDay: true))
            let hiddenDone = try await store.api.createTask(CreateTaskInput(projectId: hidden.id, title: "隱藏已完成", start: "2026-11-15", allDay: true))
            _ = try await store.api.completeTask(id: hiddenDone.id)
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: todayClock)

        // 1. WidgetTodayData: completedItems has only Nov 15 smart-list completions, excluded from totalCount and accessorySummary, cleared at midnight.
        let timeline = try await WidgetTodayData.loadTimeline(from: readAPI, now: now, timeZone: taipei)
        #expect(timeline.count == 2)
        let todaySnap = timeline[0].data
        #expect(todaySnap.totalCount == 1)
        #expect(todaySnap.allItems.map(\.task.title) == ["工作待辦"])
        #expect(Set(todaySnap.completedItems.map(\.task.title)) == Set(["工作已完成", "個人已完成"]))
        #expect(todaySnap.completedItems.first(where: { $0.task.title == "工作已完成" })?.timeLabel == "10:00")
        #expect(todaySnap.displayItems.map(\.task.isCompleted) == [false, true, true])
        #expect(todaySnap.accessorySummary.remainingCount == 1)
        #expect(todaySnap.accessorySummary.headline == "今天剩 1 項")

        let tomorrowSnap = timeline[1].data
        #expect(tomorrowSnap.totalCount == 1)
        #expect(tomorrowSnap.overdueItems.map(\.task.title) == ["工作待辦"])
        #expect(tomorrowSnap.todayItems.isEmpty)
        #expect(tomorrowSnap.completedItems.isEmpty)

        // 2. WidgetTodayByListData.load & loadTimeline: deduped listProjects (1 call each),
        // completed rows excluded from totalCount, completed-only lists sort after active lists, cleared at midnight.
        let loadSpy = CountingAPI(readAPI)
        let loadedByList = try await WidgetTodayByListData.load(from: loadSpy, today: nov15)
        #expect(loadSpy.listProjectsCalls == 1)
        #expect(loadedByList.totalCount == 1)
        #expect(loadedByList.groups.map(\.projectName) == ["工作", "個人"])
        #expect(loadedByList.groups[0].items.map(\.task.title) == ["工作待辦"])
        #expect(loadedByList.groups[0].completedItems.map(\.task.title) == ["工作已完成"])
        #expect(loadedByList.groups[0].displayItems.map(\.task.title) == ["工作待辦", "工作已完成"])
        #expect(loadedByList.groups[1].items.isEmpty)
        #expect(loadedByList.groups[1].completedItems.map(\.task.title) == ["個人已完成"])

        let timelineSpy = CountingAPI(readAPI)
        let byListTimeline = try await WidgetTodayByListData.loadTimeline(from: timelineSpy, now: now, timeZone: taipei)
        #expect(timelineSpy.listProjectsCalls == 1)
        #expect(byListTimeline.count == 2)
        #expect(byListTimeline[0].data.totalCount == 1)
        #expect(byListTimeline[1].data.totalCount == 1)
        #expect(byListTimeline[1].data.groups.map(\.projectName) == ["工作"])
        #expect(byListTimeline[1].data.groups[0].completedItems.isEmpty)
    }

    @Test func nextDataSelectsUpcomingOngoingAndTimelineBoundaries() {
        let today = day("2026-11-15")
        let projects = [
            "work": makeProject("work", name: "工作", color: "#4AA8E8"),
            "ours": makeProject("ours", name: "我們的行程", color: "#E8C14E"),
            "life": makeProject("life", name: "個人", color: "#E98A5B"),
        ]
        let tasks = [
            makeTask("trip", title: "花蓮小旅行", projectId: "ours", schedule: .allDay(day("2026-11-13"), through: day("2026-11-16"))),
            makeTask("brief", title: "產品會議簡報", projectId: "work", schedule: .timed(today, start: 1080, end: 1110, timeZone: "Asia/Taipei")),
            makeTask("dinner", title: "巷口火鍋", projectId: "ours", schedule: .timed(today, start: 1140, end: 1260, timeZone: "Asia/Taipei")),
            makeTask("gym", title: "健身房", projectId: "life", schedule: .timed(today, start: 1170, end: 1230, timeZone: "Asia/Taipei")),
            makeTask("done", title: "已完成", projectId: "work", status: 2, schedule: .timed(today, start: 1050, end: 1070, timeZone: "Asia/Taipei")),
        ]

        // At 17:30 -> 18:00 brief is upcoming, window is 17:00-22:00
        let t1730 = today.date(minute: 17 * 60 + 30, in: taipei)
        let s1 = WidgetNextData.build(tasks: tasks, projectsById: projects, now: t1730, timeZone: taipei)
        #expect(s1.currentOrNext?.task.id == "brief")
        #expect(s1.currentOrNext?.isOngoing == false)
        #expect(s1.after.map(\.task.id) == ["dinner", "gym"])
        #expect(s1.allDayToday.map(\.displayTitle) == ["花蓮小旅行 3/4"])
        #expect(s1.windowStartHour == 17 && s1.windowEndHour == 22)
        #expect(s1.timelineBlocks.count == 3)
        #expect(s1.timelineBlocks.first(where: { $0.task.id == "brief" })?.isPrimary == true)

        // At 18:10 -> 18:00-18:30 brief is ongoing -> window starts at now's hour (18:00-23:00)
        let t1810 = today.date(minute: 18 * 60 + 10, in: taipei)
        let s2 = WidgetNextData.build(tasks: tasks, projectsById: projects, now: t1810, timeZone: taipei)
        #expect(s2.currentOrNext?.task.id == "brief")
        #expect(s2.currentOrNext?.isOngoing == true)
        #expect(s2.windowStartHour == 18 && s2.windowEndHour == 23)

        // At 18:30 -> brief ended, dinner becomes currentOrNext
        let t1830 = today.date(minute: 18 * 60 + 30, in: taipei)
        let s3 = WidgetNextData.build(tasks: tasks, projectsById: projects, now: t1830, timeZone: taipei)
        #expect(s3.currentOrNext?.task.id == "dinner")
        #expect(s3.after.map(\.task.id) == ["gym"])
        #expect(s3.windowStartHour == 18 && s3.windowEndHour == 23)

        // Timeline boundary dates from 17:30 include start/end of brief, dinner, gym + midnight
        let boundaries = WidgetNextData.timelineDates(tasks: tasks, from: t1730, timeZone: taipei)
        #expect(boundaries.contains(today.date(minute: 1080, in: taipei)))
        #expect(boundaries.contains(today.date(minute: 1110, in: taipei)))
        #expect(boundaries.contains(today.date(minute: 1140, in: taipei)))
        #expect(boundaries.contains(today.date(minute: 1170, in: taipei)))
        #expect(boundaries.contains(today.date(minute: 1230, in: taipei)))
        #expect(boundaries.contains(today.date(minute: 1260, in: taipei)))
        #expect(boundaries.last == today.adding(days: 1).date(minute: 0, in: taipei))
    }

    @Test func nextTimelineMidnightRespectsDSTWallClock() {
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let springForward = day("2026-03-08")
        let noonLA = springForward.date(minute: 12 * 60, in: la)
        let dates = WidgetNextData.timelineDates(tasks: [], from: noonLA, timeZone: la)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = la
        // now, 13:00 ... 23:00 (11 hourly entries), next midnight
        #expect(dates.count == 13)
        #expect(dates.first == noonLA)
        let hours = dates.dropFirst().dropLast().map { cal.dateComponents([.hour, .minute], from: $0) }
        #expect(hours.map(\.hour) == Array(13...23))
        #expect(hours.allSatisfy { $0.minute == 0 })
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: dates.last!)
        #expect(comps.year == 2026 && comps.month == 3 && comps.day == 9 && comps.hour == 0 && comps.minute == 0)

        // Spring-forward day: from midnight, hourly entries skip the missing 02:00.
        let midnightLA = springForward.date(minute: 0, in: la)
        let early = WidgetNextData.timelineDates(tasks: [], from: midnightLA, timeZone: la)
        let earlyHours = early.dropFirst().dropLast().map { cal.component(.hour, from: $0) }
        #expect(earlyHours == [1] + Array(3...23))
    }

    @Test func nextTimelineRefreshesWindowHourlyDuringLongOngoingItem() {
        let today = day("2026-11-16")
        let meeting = makeTask("long", title: "長會議", schedule: .timed(today, start: 10 * 60, end: 14 * 60, timeZone: "Asia/Taipei"))
        let t1030 = today.date(minute: 10 * 60 + 30, in: taipei)
        let dates = WidgetNextData.timelineDates(tasks: [meeting], from: t1030, timeZone: taipei)
        let t1100 = today.date(minute: 11 * 60, in: taipei)
        #expect(dates.contains(t1100))
        let s = WidgetNextData.build(tasks: [meeting], projectsById: [:], now: t1100, timeZone: taipei)
        #expect(s.windowStartHour == 11 && s.windowEndHour == 16)
    }

    @Test func nextTimelineWindowCoversAllFourAnchorRules() {
        let today = day("2026-11-16")
        let projects = ["work": makeProject("work", name: "工作", color: "#4AA8E8")]
        let allDayTask = makeTask("ad", title: "全天活動", projectId: "work", schedule: .allDay(today))
        let eveningTask = makeTask("ev", title: "簡報", projectId: "work", schedule: .timed(today, start: 18 * 60, end: 18 * 60 + 30, timeZone: "Asia/Taipei"))
        let lateTask = makeTask("late", title: "深夜", projectId: "work", schedule: .timed(today, start: 22 * 60, end: 23 * 60, timeZone: "Asia/Taipei"))
        let tomorrowTask = makeTask("tmr", title: "明早", projectId: "work", schedule: .timed(today.adding(days: 1), start: 10 * 60, end: 11 * 60, timeZone: "Asia/Taipei"))

        // 1. Ongoing timed item -> starts at now's hour (14:48 with 14:00-16:00 -> 14:00-19:00).
        let ongoing = makeTask("on", title: "進行中會議", projectId: "work", schedule: .timed(today, start: 14 * 60, end: 16 * 60, timeZone: "Asia/Taipei"))
        let c1 = WidgetNextData.build(tasks: [ongoing, eveningTask], projectsById: projects, now: today.date(minute: 14 * 60 + 48, in: taipei), timeZone: taipei)
        #expect(c1.windowStartHour == 14 && c1.windowEndHour == 19)

        // 2. No ongoing, upcoming today -> 1 hour before first upcoming start, clamped >= now's hour.
        let c2a = WidgetNextData.build(tasks: [eveningTask, allDayTask], projectsById: projects, now: today.date(minute: 14 * 60 + 48, in: taipei), timeZone: taipei)
        #expect(c2a.windowStartHour == 17 && c2a.windowEndHour == 22)
        let c2b = WidgetNextData.build(tasks: [eveningTask], projectsById: projects, now: today.date(minute: 17 * 60 + 40, in: taipei), timeZone: taipei)
        #expect(c2b.windowStartHour == 17 && c2b.windowEndHour == 22)
        let soonTask = makeTask("soon", title: "馬上", projectId: "work", schedule: .timed(today, start: 17 * 60 + 50, end: 18 * 60 + 20, timeZone: "Asia/Taipei"))
        let c2c = WidgetNextData.build(tasks: [soonTask], projectsById: projects, now: today.date(minute: 17 * 60 + 40, in: taipei), timeZone: taipei)
        #expect(c2c.windowStartHour == 17 && c2c.windowEndHour == 22)

        // 3. No upcoming timed items today -> starts at now's hour and preserves all-day chips.
        let c3 = WidgetNextData.build(tasks: [allDayTask, tomorrowTask], projectsById: projects, now: today.date(minute: 14 * 60 + 48, in: taipei), timeZone: taipei)
        #expect(c3.windowStartHour == 14 && c3.windowEndHour == 19)
        #expect(c3.allDayToday.map(\.task.id) == ["ad"])

        // 4. End > 24:00 -> pulled back so 5-hour window ends at 24:00 (and never < 00:00).
        let c4a = WidgetNextData.build(tasks: [lateTask], projectsById: projects, now: today.date(minute: 21 * 60 + 15, in: taipei), timeZone: taipei)
        #expect(c4a.windowStartHour == 19 && c4a.windowEndHour == 24)
        let c4b = WidgetNextData.build(tasks: [allDayTask], projectsById: projects, now: today.date(minute: 22 * 60 + 30, in: taipei), timeZone: taipei)
        #expect(c4b.windowStartHour == 19 && c4b.windowEndHour == 24)
    }

    @Test func calendarDataBuildsTwoWeeksAcrossMonthBoundaryAndAdaptiveLanes() {
        let nov29 = day("2026-11-29")
        let projects = ["ours": makeProject("ours", name: "我們的行程", color: "#E8C14E")]
        let tasks = [
            makeTask("trip", title: "跨月旅行", projectId: "ours", schedule: .allDay(day("2026-11-29"), through: day("2026-12-08"))),
            makeTask("done", title: "已完成", projectId: "ours", status: 2, schedule: .allDay(nov29)),
            makeTask("active", title: "進行中", projectId: "ours", status: 0, schedule: .allDay(nov29)),
        ]
        let calData = WidgetCalendarData.build(tasks: tasks, projectsById: projects, today: nov29)
        // Two-week layout starts Nov 29 (Sunday) and ends Dec 12 (Saturday)
        #expect(calData.twoWeekLayout.weeks.count == 2)
        #expect(calData.twoWeekLayout.weeks[0].days.first == day("2026-11-29"))
        #expect(calData.twoWeekLayout.weeks[1].days.last == day("2026-12-12"))
        // Lane 0 has 跨月旅行, Lane 1 has active (active prioritized over completed), completed overflows
        #expect(calData.twoWeekLayout.weeks[0].bars.map(\.task.id) == ["trip", "active"])
        #expect(calData.twoWeekLayout.weeks[0].overflow[0] == 1)

        // August 2026 has 6 weeks -> monthMaxLanes drops to 2
        let aug = WidgetCalendarData.build(tasks: [], projectsById: projects, today: day("2026-08-15"))
        #expect(aug.monthLayout.weeks.count == 6)
        #expect(aug.month == day("2026-08-01"))
    }

    @Test func calendarDataMonthLayoutInlineOverflowKeepsNonOverflowColumnsAndProtectsMultiDayBars() {
        // Nov 2026 is a 5-week month; week 2 is Sun 11/15 .. Sat 11/21.
        let projects = ["w": makeProject("w", name: "工作", color: "#4AA8E8")]
        let tasks = [
            // Mon 11/16 (col 1): 3 single-day events -> fills all 3 lanes with zero overflow.
            makeTask("m1", title: "站會", projectId: "w", schedule: .timed(day("2026-11-16"), start: 9 * 60, end: 10 * 60, timeZone: "Asia/Taipei")),
            makeTask("m2", title: "設計", projectId: "w", schedule: .timed(day("2026-11-16"), start: 11 * 60, end: 12 * 60, timeZone: "Asia/Taipei")),
            makeTask("m3", title: "審查", projectId: "w", schedule: .timed(day("2026-11-16"), start: 15 * 60, end: 16 * 60, timeZone: "Asia/Taipei")),
            // Multi-day bars spanning Tue 11/17..Thu 11/19 (cols 2..4) and Wed 11/18..Fri 11/20 (cols 3..5).
            makeTask("span-top", title: "出差", projectId: "w", schedule: .allDay(day("2026-11-17"), through: day("2026-11-19"))),
            makeTask("span-mid", title: "黑客松", projectId: "w", schedule: .allDay(day("2026-11-18"), through: day("2026-11-20"))),
            makeTask("span-low", title: "支援值班", projectId: "w", schedule: .allDay(day("2026-11-17"), through: day("2026-11-19"))),
            // Wed 11/18 (col 3) extra single-day events -> forces overflow on col 3.
            makeTask("w1", title: "晨會", projectId: "w", schedule: .timed(day("2026-11-18"), start: 9 * 60, end: 10 * 60, timeZone: "Asia/Taipei")),
            makeTask("w2", title: "晚餐", projectId: "w", schedule: .timed(day("2026-11-18"), start: 19 * 60, end: 20 * 60, timeZone: "Asia/Taipei")),
        ]
        let calData = WidgetCalendarData.build(tasks: tasks, projectsById: projects, today: day("2026-11-18"))
        let layout = calData.monthLayout(maxLanes: 3, inlineOverflow: true)
        let week = layout.weeks[2]

        // Col 1 keeps all 3 lanes with no overflow.
        let monBars = week.bars.filter { $0.startColumn == 1 && $0.endColumn == 1 }
        #expect(monBars.count == 3)
        #expect(Set(monBars.map(\.lane)) == [0, 1, 2])
        #expect(week.overflow[1] == nil)

        // Overflow badges never collide with any visible bar (including multi-day spans).
        #expect(!week.overflowBadges.isEmpty)
        for badge in week.overflowBadges {
            #expect(badge.lane == 2)
            let colliding = week.bars.filter {
                $0.lane == badge.lane && $0.startColumn <= badge.column && badge.column <= $0.endColumn
            }
            #expect(colliding.isEmpty, "Overflow badge at col \(badge.column) must not overlap a bar")
        }
        // Top multi-day bar remains visible across cols 2..4 on lane 0.
        #expect(week.bars.contains { $0.task.id == "span-top" && $0.startColumn == 2 && $0.endColumn == 4 && $0.lane == 0 })
    }

    @Test func calendarDataExcludesCompletedTasksWhenHidden() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-cal-hide-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let nov15 = day("2026-11-15")
        let now = nov15.date(minute: 12 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)

        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            // Nov 11: only a completed task -> dot disappears when hidden.
            let doneOnly = try await store.api.createTask(CreateTaskInput(
                title: "已完成事件",
                start: "2026-11-11",
                allDay: true
            ))
            _ = try await store.api.completeTask(id: doneOnly.id)
            // Nov 15: 2 active + 2 completed -> with maxLanes=2 in twoWeekLayout,
            // completed tasks cause +2 overflow when shown and 0 overflow when hidden.
            _ = try await store.api.createTask(CreateTaskInput(title: "未完成 A", start: "2026-11-15", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(title: "未完成 B", start: "2026-11-15", allDay: true))
            let done1 = try await store.api.createTask(CreateTaskInput(title: "已完成 C", start: "2026-11-15", allDay: true))
            _ = try await store.api.completeTask(id: done1.id)
            let done2 = try await store.api.createTask(CreateTaskInput(title: "已完成 D", start: "2026-11-15", allDay: true))
            _ = try await store.api.completeTask(id: done2.id)
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)

        let shown = try #require(
            try await WidgetCalendarData.loadTimeline(from: readAPI, now: now, timeZone: taipei, includeCompleted: true).first?.data
        )
        #expect(shown.daysWithEvents.contains(day("2026-11-11")))
        #expect(shown.twoWeekLayout.weeks[0].overflow[0] == 2)
        #expect(shown.monthLayout.weeks[1].bars.contains(where: { $0.task.title == "已完成事件" }))
        #expect(shown.monthLayout.weeks[2].overflow[0] == 1)

        let hidden = try #require(
            try await WidgetCalendarData.loadTimeline(from: readAPI, now: now, timeZone: taipei, includeCompleted: false).first?.data
        )
        #expect(!hidden.daysWithEvents.contains(day("2026-11-11")))
        #expect(hidden.daysWithEvents.contains(day("2026-11-15")))
        #expect(hidden.twoWeekLayout.weeks[0].overflow[0] == nil)
        #expect(hidden.twoWeekLayout.weeks[0].bars.map(\.task.title).sorted() == ["未完成 A", "未完成 B"])
        #expect(!hidden.monthLayout.weeks[1].bars.contains(where: { $0.task.title == "已完成事件" }))
        #expect(hidden.monthLayout.weeks[2].overflow[0] == nil)
        #expect(hidden.monthLayout.weeks[2].bars.allSatisfy { !$0.task.isCompleted })
        #expect(shown.weekDays[0].events.count == 4)
        #expect(hidden.weekDays[0].events.map(\.task.title).sorted() == ["未完成 A", "未完成 B"])
    }

    @Test func calendarDataBuildsWeekDaysWithTimesAndRollover() async throws {
        // 2026-11-28 is Saturday; its Sunday-first week is 2026-11-22..2026-11-28.
        let sat = day("2026-11-28")
        let projects = [
            "work": makeProject("work", name: "工作", color: "#4AA8E8"),
            "home": makeProject("home", name: "生活", color: "#E98A5B"),
        ]
        let tasks = [
            makeTask("late", title: "晚餐", projectId: "home", schedule: .timed(sat, start: 18 * 60 + 30, end: 20 * 60, timeZone: "Asia/Taipei")),
            makeTask("early", title: "讀書", projectId: "work", schedule: .timed(sat, start: 15 * 60, end: 16 * 60, timeZone: "Asia/Taipei")),
            makeTask("allday", title: "洗衣服", projectId: "home", schedule: .allDay(sat)),
            makeTask("done", title: "已完成", projectId: "work", status: 2, schedule: .timed(sat, start: 9 * 60, end: 10 * 60, timeZone: "Asia/Taipei")),
            makeTask("cross", title: "跨夜活動", projectId: "work", schedule: .timed(day("2026-11-27"), start: 23 * 60, end: 1 * 60, timeZone: "Asia/Taipei")),
        ]

        let data = WidgetCalendarData.build(tasks: tasks, projectsById: projects, today: sat, includeCompleted: true)
        #expect(data.weekDays.count == 7)
        #expect(data.weekDays.first?.day == day("2026-11-22"))
        #expect(data.weekDays.last?.day == sat)
        #expect(data.weekRangeText == "11/22 – 28")

        // Saturday's ordering: all-day first, then timed ascending (cross-midnight at 00:00, 15:00, 18:30), then completed.
        let satEvents = data.weekDays[6].events
        #expect(satEvents.map(\.task.id) == ["allday", "cross", "early", "late", "done"])
        #expect(satEvents.map(\.timeText) == [nil, "00:00", "15:00", "18:30", "09:00"])
        #expect(satEvents[0].projectColorHex == "#E98A5B")
        #expect(data.todayEvents == satEvents)

        // Hiding completed removes "done".
        let hidden = WidgetCalendarData.build(tasks: tasks, projectsById: projects, today: sat, includeCompleted: false)
        #expect(hidden.todayEvents.map(\.task.id) == ["allday", "cross", "early", "late"])

        // Midnight rollover from Saturday 11/28 to Sunday 11/29 advances to the cross-month week 11/29 – 12/5.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-week-rollover-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = sat.date(minute: 22 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)
        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            _ = try await store.api.createTask(CreateTaskInput(title: "十二月驗收", start: "2026-12-01T13:00:00+0800", timeZone: "Asia/Taipei"))
        }
        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let entries = try await WidgetCalendarData.loadTimeline(from: readAPI, now: now, timeZone: taipei, includeCompleted: true)
        #expect(entries.count == 2)
        #expect(entries[0].data.weekRangeText == "11/22 – 28")
        #expect(entries[1].date == day("2026-11-29").date(minute: 0, in: taipei))
        #expect(entries[1].data.weekRangeText == "11/29 – 12/5")
        #expect(entries[1].data.weekDays[2].day == day("2026-12-01"))
        #expect(entries[1].data.weekDays[2].events.map(\.task.title) == ["十二月驗收"])
        #expect(entries[1].data.weekDays[2].events.first?.timeText == "13:00")
    }

    /// A list holding only completed rows must not count toward the grid size, otherwise it
    /// splits the cell and shrinks the room for the other list's active rows.
    @Test func todayByListLayoutCountIgnoresCompletedOnlyLists() {
        let today = day("2026-11-15")
        func proj(_ id: String, _ sortKey: String) -> Project {
            Project(
                id: id, name: id, color: nil, viewMode: "list", kind: "TASK",
                isInbox: false, ownerId: "me", sortKey: sortKey, showInSmart: "all",
                notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0,
                createdAt: 0, updatedAt: 0
            )
        }
        func item(_ id: String, _ pid: String, done: Bool) -> WidgetTodayData.Item {
            .init(task: makeTask(id, projectId: pid, status: done ? 2 : 0, schedule: .allDay(today)), isOverdue: false, timeLabel: "")
        }
        let projects = [proj("work", "a"), proj("personal", "b")]
        let work = (1...8).map { item("w\($0)", "work", done: false) }
        let mixed = WidgetTodayByListData.build(
            todayData: WidgetTodayData(today: today, overdueItems: [], todayItems: work, completedItems: [item("p1", "personal", done: true)]),
            projects: projects
        )
        #expect(mixed.groups.count == 2)
        #expect(mixed.layoutGroupCount == 1)
        let onlyDone = WidgetTodayByListData.build(
            todayData: WidgetTodayData(today: today, overdueItems: [], todayItems: [], completedItems: [item("p1", "personal", done: true)]),
            projects: projects
        )
        #expect(onlyDone.layoutGroupCount == 1)
    }

    @Test func todayByListGroupsByProjectSortKeyWithOverdueFirstAndSkipsEmptyLists() async throws {
        let today = day("2026-11-15")
        func proj(_ id: String, _ name: String, _ color: String?, sortKey: String, isInbox: Bool = false) -> Project {
            Project(
                id: id, name: name, color: color, viewMode: "list", kind: "TASK",
                isInbox: isInbox, ownerId: "me", sortKey: sortKey, showInSmart: "all",
                notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0,
                createdAt: 0, updatedAt: 0
            )
        }
        let projects = [
            proj("home", "居家", "#E8C14E", sortKey: "d"),
            proj("work", "工作", "#4AA8E8", sortKey: "a"),
            proj("empty", "空清單", "#C77DDB", sortKey: "b"),
            proj("health", "健康", "#4FC3A1", sortKey: "c"),
        ]
        let overdueHome = WidgetTodayData.Item(
            task: makeTask("h-over", title: "繳水電費", projectId: "home", schedule: .allDay(day("2026-11-14"))),
            isOverdue: true,
            timeLabel: "逾期"
        )
        let todayHome = WidgetTodayData.Item(
            task: makeTask("h-today", title: "買牛奶", projectId: "home", schedule: .allDay(today)),
            isOverdue: false,
            timeLabel: ""
        )
        let todayWork = WidgetTodayData.Item(
            task: makeTask("w-1", title: "產品會議", projectId: "work", schedule: .timed(today, start: 10 * 60, end: 11 * 60, timeZone: "Asia/Taipei")),
            isOverdue: false,
            timeLabel: "10:00"
        )
        let overdueWork = WidgetTodayData.Item(
            task: makeTask("w-over", title: "寄出報價", projectId: "work", schedule: .allDay(day("2026-11-13"))),
            isOverdue: true,
            timeLabel: "逾期"
        )
        let todayHealth = WidgetTodayData.Item(
            task: makeTask("he-1", title: "慢跑 5 公里", projectId: "health", schedule: .timed(today, start: 18 * 60, end: 19 * 60, timeZone: "Asia/Taipei")),
            isOverdue: false,
            timeLabel: "18:00"
        )

        let todayData = WidgetTodayData(
            today: today,
            overdueItems: [overdueHome, overdueWork],
            todayItems: [todayHome, todayWork, todayHealth]
        )
        let grouped = WidgetTodayByListData.build(todayData: todayData, projects: projects)
        #expect(grouped.today == today)
        #expect(grouped.totalCount == 5)
        // Ordered strictly by sortKey ("a", "c", "d"); empty list ("b") is omitted.
        #expect(grouped.groups.map(\.projectId) == ["work", "health", "home"])
        #expect(grouped.groups.map(\.projectName) == ["工作", "健康", "居家"])
        #expect(grouped.groups.map(\.projectColorHex) == ["#4AA8E8", "#4FC3A1", "#E8C14E"])
        // Overdue items appear ahead of today items inside each list group.
        #expect(grouped.groups[0].items.map(\.task.id) == ["w-over", "w-1"])
        #expect(grouped.groups[0].items[0].isOverdue == true)
        #expect(grouped.groups[0].items[0].timeLabel == "逾期")
        #expect(grouped.groups[2].items.map(\.task.id) == ["h-over", "h-today"])

        // End-to-end timeline load & midnight rollover from SQLite.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-bylist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = today.date(minute: 17 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)
        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            let allProjects = try await store.api.listProjects(includeArchived: false)
            let work = try #require(allProjects.first { $0.name == "工作" })
            let personal = try #require(allProjects.first { $0.name == "個人" })
            _ = try await store.api.createTask(CreateTaskInput(projectId: personal.id, title: "個人任務", start: "2026-11-15", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "工作任務", start: "2026-11-15", allDay: true))
            _ = try await store.api.createTask(CreateTaskInput(projectId: work.id, title: "明天工作", start: "2026-11-16", allDay: true))
        }
        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let timeline = try await WidgetTodayByListData.loadTimeline(from: readAPI, now: now, timeZone: taipei)
        #expect(timeline.count == 2)
        #expect(timeline[0].data.groups.map(\.projectName) == ["工作", "個人"])
        #expect(timeline[0].data.totalCount == 2)
        // After midnight, today's tasks become overdue and tomorrow's work task joins 工作.
        #expect(timeline[1].data.today == day("2026-11-16"))
        #expect(timeline[1].data.totalCount == 3)
        #expect(timeline[1].data.groups.first(where: { $0.projectName == "工作" })?.items.map(\.task.title) == ["工作任務", "明天工作"])
        #expect(timeline[1].data.groups.first(where: { $0.projectName == "工作" })?.items.first?.isOverdue == true)
    }

    @Test func todayAccessorySummaryCoversOverdueTodayAndEmpty() {
        let today = day("2026-11-15")
        let overdue = WidgetTodayData.Item(
            task: makeTask("o1", title: "繳納水電帳單", schedule: .allDay(day("2026-11-14"))),
            isOverdue: true,
            timeLabel: "逾期"
        )
        let timed = WidgetTodayData.Item(
            task: makeTask("t1", title: "產品會議簡報", schedule: .timed(today, start: 18 * 60, end: 18 * 60 + 30, timeZone: "Asia/Taipei")),
            isOverdue: false,
            timeLabel: "18:00"
        )

        // Overdue appears first in accessory summary.
        let withOverdue = WidgetTodayData(today: today, overdueItems: [overdue], todayItems: [timed]).accessorySummary
        #expect(withOverdue.headline == "今天剩 2 項")
        #expect(withOverdue.nextTaskTitle == "繳納水電帳單")
        #expect(withOverdue.nextTaskTimeLabel == "逾期")
        #expect(withOverdue.inlineText == "今天 2 項")
        #expect(withOverdue.remainingCount == 2)

        // Today-only summary picks the first today item and its time label.
        let todayOnly = WidgetTodayData(today: today, overdueItems: [], todayItems: [timed]).accessorySummary
        #expect(todayOnly.headline == "今天剩 1 項")
        #expect(todayOnly.nextTaskTitle == "產品會議簡報")
        #expect(todayOnly.nextTaskTimeLabel == "18:00")
        #expect(todayOnly.inlineText == "今天 1 項")
        #expect(todayOnly.remainingCount == 1)

        // Empty today state (including when completed-today items exist: completed items never count toward AccessorySummary).
        let done = WidgetTodayData.Item(
            task: makeTask("d1", title: "已寄出信件", status: 2, schedule: .allDay(today)),
            isOverdue: false,
            timeLabel: ""
        )
        let empty = WidgetTodayData(today: today, overdueItems: [], todayItems: [], completedItems: [done]).accessorySummary
        #expect(empty.headline == "今天沒有待辦")
        #expect(empty.nextTaskTitle == nil)
        #expect(empty.nextTaskTimeLabel == "")
        #expect(empty.inlineText == "今天 0 項")
        #expect(empty.remainingCount == 0)

        let withDoneAndActive = WidgetTodayData(today: today, overdueItems: [], todayItems: [timed], completedItems: [done]).accessorySummary
        #expect(withDoneAndActive == todayOnly)
    }

    @Test func nextAccessorySummaryCoversUpcomingOngoingTomorrowAndEmpty() {
        let today = day("2026-11-15")
        let projects = ["work": makeProject("work", name: "工作", color: "#4AA8E8")]
        let brief = makeTask("brief", title: "產品會議簡報", projectId: "work", schedule: .timed(today, start: 18 * 60, end: 18 * 60 + 30, timeZone: "Asia/Taipei"))
        let tomorrowStandup = makeTask("tmr", title: "週一站會", projectId: "work", schedule: .timed(today.adding(days: 1), start: 10 * 60, end: 10 * 60 + 30, timeZone: "Asia/Taipei"))

        // Upcoming today.
        let upcoming = WidgetNextData.build(
            tasks: [brief, tomorrowStandup],
            projectsById: projects,
            now: today.date(minute: 17 * 60 + 30, in: taipei),
            timeZone: taipei
        ).accessorySummary
        #expect(upcoming.timeLine == "18:00 – 18:30")
        #expect(upcoming.compactTimeLine == "18:00")
        #expect(upcoming.title == "產品會議簡報")
        #expect(upcoming.inlineText == "18:00 產品會議簡報")
        #expect(upcoming.isOngoing == false)

        // Ongoing right now.
        let ongoing = WidgetNextData.build(
            tasks: [brief, tomorrowStandup],
            projectsById: projects,
            now: today.date(minute: 18 * 60 + 10, in: taipei),
            timeZone: taipei
        ).accessorySummary
        #expect(ongoing.timeLine == "進行中・18:00 – 18:30")
        #expect(ongoing.compactTimeLine == "進行中・18:30 結束")
        #expect(ongoing.title == "產品會議簡報")
        #expect(ongoing.inlineText == "進行中 產品會議簡報")
        #expect(ongoing.isOngoing == true)

        // Overnight ongoing event started yesterday 23:00 and ending today 07:00.
        let overnight = makeTask(
            "overnight",
            title: "夜班值勤",
            projectId: "work",
            schedule: .timed(today, start: 23 * 60, end: 7 * 60, timeZone: "Asia/Taipei")
        )
        let overnightSummary = WidgetNextData.build(
            tasks: [overnight],
            projectsById: projects,
            now: today.adding(days: 1).date(minute: 2 * 60, in: taipei),
            timeZone: taipei
        ).accessorySummary
        #expect(overnightSummary.timeLine == "進行中・昨天 23:00 – 隔日 07:00")
        #expect(overnightSummary.compactTimeLine == "進行中・07:00 結束")
        #expect(overnightSummary.title == "夜班值勤")
        #expect(overnightSummary.inlineText == "進行中 夜班值勤")
        #expect(overnightSummary.isOngoing == true)

        // Tomorrow's event includes relative day prefix.
        let tomorrow = WidgetNextData.build(
            tasks: [tomorrowStandup],
            projectsById: projects,
            now: today.date(minute: 19 * 60, in: taipei),
            timeZone: taipei
        ).accessorySummary
        #expect(tomorrow.timeLine == "明天 10:00 – 10:30")
        #expect(tomorrow.compactTimeLine == "明天 10:00")
        #expect(tomorrow.title == "週一站會")
        #expect(tomorrow.inlineText == "明天 10:00 週一站會")
        #expect(tomorrow.isOngoing == false)

        // Empty state.
        let empty = WidgetNextData.build(
            tasks: [],
            projectsById: projects,
            now: today.date(minute: 19 * 60, in: taipei),
            timeZone: taipei
        ).accessorySummary
        #expect(empty.timeLine == "接下來")
        #expect(empty.compactTimeLine == "接下來")
        #expect(empty.title == nil)
        #expect(empty.inlineText == "無即將開始的行程")
        #expect(empty.isOngoing == false)
    }

    @Test func widgetTaskCompletionGuardsAgainstStaleDuplicateTapsAndRepeatingOccurrenceDrift() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-stale-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = day("2026-11-15").date(minute: 9 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)
        let appStore = try DayDoStorage.openForApp(in: dir, clock: clock)
        try await appStore.bootstrap()

        let oneShot = try await appStore.api.createTask(CreateTaskInput(
            title: "One-shot task",
            start: "2026-11-15",
            allDay: true
        ))
        let repeating = try await appStore.api.createTask(CreateTaskInput(
            title: "Daily standup",
            start: "2026-11-15T09:30:00+0800",
            timeZone: "Asia/Taipei",
            repeat: "RRULE:FREQ=DAILY"
        ))
        let toDelete = try await appStore.api.createTask(CreateTaskInput(
            title: "Will be deleted",
            start: "2026-11-15",
            allDay: true
        ))
        try await appStore.api.deleteTask(id: toDelete.id)

        let extAPI = try DayDoStorage.openForExtensionWrite(in: dir, clock: clock)

        // 1. One-shot task: first complete succeeds; stale second tap must NOT uncomplete it.
        let didComplete = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: oneShot.id,
            targetCompleted: true,
            wasRepeating: false,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: nil
        )
        #expect(didComplete)
        #expect(try await appStore.api.getTask(id: oneShot.id).isCompleted)

        let staleRepeatTap = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: oneShot.id,
            targetCompleted: true,
            wasRepeating: false,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: nil
        )
        #expect(!staleRepeatTap)
        #expect(try await appStore.api.getTask(id: oneShot.id).isCompleted)

        // Uncomplete with targetCompleted = false works once; stale second uncomplete does NOT re-complete.
        let didUncomplete = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: oneShot.id,
            targetCompleted: false,
            wasRepeating: false,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: nil
        )
        #expect(didUncomplete)
        #expect(try await !appStore.api.getTask(id: oneShot.id).isCompleted)

        let staleUncomplete = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: oneShot.id,
            targetCompleted: false,
            wasRepeating: false,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: nil
        )
        #expect(!staleUncomplete)
        #expect(try await !appStore.api.getTask(id: oneShot.id).isCompleted)

        // 2. Repeating task: first widget completes 11-15 (moves to 11-16); second stale widget
        // still holding 11-15 must NOT complete 11-16.
        let firstOcc = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: repeating.id,
            targetCompleted: true,
            wasRepeating: true,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: 9 * 60 + 30
        )
        #expect(firstOcc)
        #expect(try await appStore.api.getTask(id: repeating.id).schedule?.startDay == day("2026-11-16"))

        let staleSecondWidget = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: repeating.id,
            targetCompleted: true,
            wasRepeating: true,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: 9 * 60 + 30
        )
        #expect(!staleSecondWidget)
        #expect(try await appStore.api.getTask(id: repeating.id).schedule?.startDay == day("2026-11-16"))

        // 3. Soft-deleted task is ignored without mutation.
        let deletedTap = try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: toDelete.id,
            targetCompleted: true,
            wasRepeating: false,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: nil
        )
        #expect(!deletedTap)
    }

    @Test func reminderNotificationSyncDropsCompletedReminderAndSchedulesNextRepeatingOccurrence() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-reminders-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = day("2026-11-15").date(minute: 8 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)
        let appStore = try DayDoStorage.openForApp(in: dir, clock: clock)
        try await appStore.bootstrap()

        let oneShot = try await appStore.api.createTask(CreateTaskInput(
            title: "Afternoon call",
            start: "2026-11-15T15:00:00+0800",
            timeZone: "Asia/Taipei",
            reminders: ["TRIGGER:PT0S"]
        ))
        let repeating = try await appStore.api.createTask(CreateTaskInput(
            title: "Take vitamins",
            start: "2026-11-15T10:00:00+0800",
            timeZone: "Asia/Taipei",
            reminders: ["TRIGGER:PT0S"],
            repeat: "RRULE:FREQ=DAILY"
        ))

        let extAPI = try DayDoStorage.openForExtensionWrite(in: dir, clock: clock)
        let before = try #require(await ReminderNotificationSync.buildDescriptors(from: extAPI))
        #expect(Set(before.map(\.taskId)) == Set([oneShot.id, repeating.id]))
        let repeatBefore = try #require(before.first { $0.taskId == repeating.id })
        #expect(LocalDay(date: repeatBefore.fireDate, in: taipei) == day("2026-11-15"))

        // Complete both tasks from the widget extension connection.
        #expect(try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: oneShot.id,
            targetCompleted: true,
            wasRepeating: false,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: 15 * 60
        ))
        #expect(try await WidgetTaskCompletion.apply(
            api: extAPI,
            taskId: repeating.id,
            targetCompleted: true,
            wasRepeating: true,
            occurrenceStartDay: "2026-11-15",
            occurrenceStartMinute: 10 * 60
        ))

        // Completed one-shot reminder is gone; repeating task reminder advances to 2026-11-16.
        let after = try #require(await ReminderNotificationSync.buildDescriptors(from: extAPI))
        #expect(after.map(\.taskId) == [repeating.id])
        #expect(LocalDay(date: after[0].fireDate, in: taipei) == day("2026-11-16"))
    }

    @Test func todayWidgetAndByListMarkViewerProjectsReadOnly() {
        let today = day("2026-11-15")
        let editable = Project(
            id: "edit", name: "工作", color: "#4AA8E8", viewMode: "list", kind: "TASK",
            isInbox: false, ownerId: "me", sortKey: "a", showInSmart: "all",
            notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0,
            myRole: "editor", createdAt: 0, updatedAt: 0
        )
        let viewer = Project(
            id: "view", name: "家庭共享", color: "#4FC3A1", viewMode: "list", kind: "TASK",
            isInbox: false, ownerId: "other", sortKey: "b", showInSmart: "all",
            notifyMode: "all", archived: false, memberIds: ["other", "me"], activeCount: 0,
            myRole: "viewer", createdAt: 0, updatedAt: 0
        )
        let sections = [
            TaskSection(id: TaskSection.Kind.overdue.id, title: "已逾期", tasks: [
                makeTask("t-view-over", title: "唯讀逾期", projectId: "view", schedule: .allDay(day("2026-11-14"))),
            ]),
            TaskSection(id: TaskSection.Kind.today.id, title: "今天", tasks: [
                makeTask("t-edit", title: "可編輯", projectId: "edit", schedule: .allDay(today)),
                makeTask("t-view", title: "唯讀今天", projectId: "view", schedule: .allDay(today)),
            ]),
            TaskSection(id: TaskSection.Kind.completed.id, title: "已完成", tasks: [
                makeTask("t-edit-done", title: "可編輯已完成", projectId: "edit", status: 2, schedule: .allDay(today)),
                makeTask("t-view-done", title: "唯讀已完成", projectId: "view", status: 2, schedule: .allDay(today)),
            ]),
        ]

        let todayData = WidgetTodayData.build(sections: sections, today: today, projects: [editable, viewer])
        #expect(todayData.overdueItems.first?.isViewer == true)
        #expect(todayData.todayItems.first(where: { $0.task.id == "t-edit" })?.isViewer == false)
        #expect(todayData.todayItems.first(where: { $0.task.id == "t-view" })?.isViewer == true)
        #expect(todayData.completedItems.first(where: { $0.task.id == "t-edit-done" })?.isViewer == false)
        #expect(todayData.completedItems.first(where: { $0.task.id == "t-view-done" })?.isViewer == true)

        let grouped = WidgetTodayByListData.build(todayData: todayData, projects: [editable, viewer])
        #expect(grouped.groups.first(where: { $0.projectId == "edit" })?.displayItems.allSatisfy { !$0.isViewer } == true)
        #expect(grouped.groups.first(where: { $0.projectId == "view" })?.displayItems.allSatisfy(\.isViewer) == true)
    }

    @Test func nextWidgetLoadTimelineProjectsFutureRepeatOccurrencesWithDistinctIDs() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-next-repeat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let today = day("2026-11-15")
        let now = today.date(minute: 12 * 60, in: taipei) // 12:00
        let clock = Clock.fixed(now, timeZone: taipei)

        let standupId: String
        let overnightId: String
        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            // Stored today at 09:00-09:30 (already ended at 12:00), daily -> projects tomorrow 09:00, day+2 09:00, ...
            standupId = try await store.api.createTask(CreateTaskInput(
                title: "每日站會",
                schedule: .timed(today, start: 9 * 60, end: 9 * 60 + 30, timeZone: "Asia/Taipei"),
                repeat: "RRULE:FREQ=DAILY"
            )).id
            // Cross-midnight daily task stored yesterday 23:00-01:00 -> projects today 23:00-01:00 & future days.
            overnightId = try await store.api.createTask(CreateTaskInput(
                title: "夜間巡檢",
                schedule: .timed(today.adding(days: -1), start: 23 * 60, end: 1 * 60, timeZone: "Asia/Taipei"),
                repeat: "RRULE:FREQ=DAILY"
            )).id
            // Completion-based repeat must NOT project.
            _ = try await store.api.createTask(CreateTaskInput(
                title: "依完成日站會",
                schedule: .timed(today, start: 10 * 60, end: 10 * 60 + 30, timeZone: "Asia/Taipei"),
                repeat: "RRULE:FREQ=DAILY",
                repeatFrom: "completion"
            ))
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let entries = try await WidgetNextData.loadTimeline(from: readAPI, now: now, timeZone: taipei)
        let snap = try #require(entries.first?.data)

        // Next upcoming is today's projected 23:00 夜間巡檢, followed by tomorrow 09:00 每日站會.
        #expect(snap.currentOrNext?.task.id == overnightId)
        #expect(snap.currentOrNext?.isProjected == true)
        #expect(snap.currentOrNext?.task.schedule?.startDay == today)

        let standupItems = snap.after.filter { $0.task.id == standupId }
        #expect(standupItems.count == 7) // 11/16..11/22 within 7-day horizon
        #expect(standupItems.allSatisfy { $0.isProjected })
        #expect(Set(standupItems.map(\.id)).count == standupItems.count)
        #expect(!snap.after.contains { $0.task.title == "依完成日站會" })

        // Verify cross-midnight two occurrences on the same day keep distinct TimelineBlock IDs and only one isPrimary.
        let at0030 = today.date(minute: 30, in: taipei)
        let earlyEntries = try await WidgetNextData.loadTimeline(from: readAPI, now: at0030, timeZone: taipei)
        let earlySnap = try #require(earlyEntries.first?.data)
        #expect(earlySnap.currentOrNext?.task.id == overnightId)
        #expect(earlySnap.currentOrNext?.isProjected == false)
        #expect(earlySnap.currentOrNext?.isOngoing == true)
        #expect(earlySnap.timelineBlocks.filter(\.isPrimary).count == 1)
    }

    @Test func calendarWidgetLoadTimelineProjectsRepeatingTasksWithDistinctEventIDs() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-cal-repeat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let today = day("2026-11-15") // Sunday
        let now = today.date(minute: 10 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)

        let weeklyId: String
        let multiDailyId: String
        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            // Stored in October (before Nov month grid), weekly on Sunday until Nov 22 -> projects Nov 1, 8, 15, 22 (not 29).
            weeklyId = try await store.api.createTask(CreateTaskInput(
                title: "週日整理",
                schedule: .allDay(day("2026-10-18")),
                repeat: "RRULE:FREQ=WEEKLY;UNTIL=20261122"
            )).id
            // 2-day span repeating daily starting 11/15 -> on 11/16 both stored (11/15..11/16) and projected (11/16..11/17) coexist.
            multiDailyId = try await store.api.createTask(CreateTaskInput(
                title: "連續巡檢",
                schedule: .allDay(today, through: today.adding(days: 1)),
                repeat: "RRULE:FREQ=DAILY;UNTIL=20261116"
            )).id
            // Completion-based repeat must NOT project.
            _ = try await store.api.createTask(CreateTaskInput(
                title: "完成後重複",
                schedule: .allDay(day("2026-10-18")),
                repeat: "RRULE:FREQ=WEEKLY",
                repeatFrom: "completion"
            ))
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let entries = try await WidgetCalendarData.loadTimeline(from: readAPI, now: now, timeZone: taipei, includeCompleted: false)
        let snap = try #require(entries.first?.data)

        // Weekly task projects onto Nov 1, 8, 15, 22 (and stops before Nov 29 because of UNTIL=20261122).
        #expect(snap.daysWithEvents.contains(day("2026-11-01")))
        #expect(snap.daysWithEvents.contains(day("2026-11-08")))
        #expect(snap.daysWithEvents.contains(day("2026-11-15")))
        #expect(snap.daysWithEvents.contains(day("2026-11-22")))
        #expect(!snap.daysWithEvents.contains(day("2026-11-29")))

        let weeklyBars = snap.monthLayout.weeks.flatMap(\.bars).filter { $0.task.id == weeklyId }
        #expect(weeklyBars.count == 4)
        #expect(weeklyBars.allSatisfy { snap.isProjected($0.task) })
        #expect(!snap.monthLayout.weeks.flatMap(\.bars).contains { $0.task.title == "完成後重複" })

        // On Mon 11/16 (weekDays[1]), two occurrences of multiDailyId coexist with distinct Event IDs:
        // stored (startDay 11/15, isProjected = false) and projected (startDay 11/16, isProjected = true).
        let monEvents = snap.weekDays[1].events.filter { $0.task.id == multiDailyId }
        #expect(monEvents.count == 2)
        #expect(Set(monEvents.map(\.id)).count == 2)
        #expect(monEvents.filter { !$0.isProjected }.count == 1)
        #expect(monEvents.filter(\.isProjected).count == 1)
    }
}
}
