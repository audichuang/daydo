import Foundation
import GRDB
import Testing
@testable import DayDoCore

@Suite struct SubscriptionTests {
    private func d(_ s: String) -> LocalDay { LocalDay(s)! }

    private func makeSubTask(
        id: String = "sub-1",
        title: String = "雲端服務",
        start: String,
        rrule: String,
        amount: String,
        currency: String,
        icon: SubscriptionIcon? = nil,
        sortKey: String = "a0",
        status: Int = 0,
        deletedAt: EpochMillis? = nil
    ) -> TodoTask {
        let day = d(start)
        return TodoTask(
            id: id,
            projectId: "p1",
            title: title,
            content: "",
            priority: .none,
            status: status,
            schedule: .allDay(day),
            start: start,
            due: nil,
            allDay: true,
            timeZone: nil,
            reminders: [],
            repeat: rrule,
            tags: [],
            items: [],
            assigneeId: nil,
            sortKey: sortKey,
            completedAt: nil,
            createdAt: 0,
            updatedAt: 0,
            deletedAt: deletedAt,
            attachments: [],
            commentCount: 0,
            sourceRaw: nil,
            importNote: nil,
            subscription: Subscription(amount: amount, currency: currency, icon: icon)
        )
    }

    // MARK: - Billing date calculation

    @Test func jan31MonthlyClampsFebNonLeapAndLeapAndRestores31() {
        // Non-leap 2026: Jan 31 -> Feb 28 -> Mar 31 -> Apr 30 -> May 31
        let days2026 = SubscriptionSchedule.billingDays(
            start: d("2026-01-31"),
            rrule: "RRULE:FREQ=MONTHLY",
            in: d("2026-01-01")...d("2026-05-31")
        )
        #expect(days2026 == [
            d("2026-01-31"),
            d("2026-02-28"),
            d("2026-03-31"),
            d("2026-04-30"),
            d("2026-05-31"),
        ])

        // Across leap year 2028 from 2027-01-31: 2027-02-28, then 2028-02-29, then 2028-03-31
        let leapSpan = SubscriptionSchedule.billingDays(
            start: d("2027-01-31"),
            rrule: "RRULE:FREQ=MONTHLY",
            in: d("2027-02-01")...d("2028-04-30")
        )
        #expect(leapSpan.first == d("2027-02-28"))
        #expect(leapSpan.contains(d("2027-03-31")))
        #expect(leapSpan.contains(d("2028-01-31")))
        #expect(leapSpan.contains(d("2028-02-29")))
        #expect(leapSpan.contains(d("2028-03-31")))
        #expect(leapSpan.last == d("2028-04-30"))
    }

    @Test func feb29YearlyClampsNonLeapAndReturnsToFeb29() {
        let days = SubscriptionSchedule.billingDays(
            start: d("2024-02-29"),
            rrule: "RRULE:FREQ=YEARLY",
            in: d("2024-01-01")...d("2029-12-31")
        )
        #expect(days == [
            d("2024-02-29"),
            d("2025-02-28"),
            d("2026-02-28"),
            d("2027-02-28"),
            d("2028-02-29"),
            d("2029-02-28"),
        ])
    }

    @Test func weeklyAndIntervalsAndLongHistorySeek() {
        let biweekly = SubscriptionSchedule.billingDays(
            start: d("2026-03-01"),
            rrule: "RRULE:FREQ=WEEKLY;INTERVAL=2",
            in: d("2026-03-01")...d("2026-04-05")
        )
        #expect(biweekly == [d("2026-03-01"), d("2026-03-15"), d("2026-03-29")])

        // Start 16 years earlier: still exact, never drifts from clamped months.
        let ancient = SubscriptionSchedule.billingDays(
            start: d("2010-01-31"),
            rrule: "RRULE:FREQ=MONTHLY",
            in: d("2026-02-01")...d("2026-04-30")
        )
        #expect(ancient == [d("2026-02-28"), d("2026-03-31"), d("2026-04-30")])

        // Quarterly (INTERVAL=3)
        let quarterly = SubscriptionSchedule.billingDays(
            start: d("2026-01-31"),
            rrule: "RRULE:FREQ=MONTHLY;INTERVAL=3",
            in: d("2026-01-01")...d("2026-12-31")
        )
        #expect(quarterly == [d("2026-01-31"), d("2026-04-30"), d("2026-07-31"), d("2026-10-31")])
    }

    @Test func stopAndResumeBoundaries() {
        let base = "RRULE:FREQ=MONTHLY"
        let start = d("2026-01-15")

        // Stop day before billing (2026-03-14): Jan & Feb kept, Mar 15 excluded.
        let stopBefore = SubscriptionSchedule.stoppedRRule(base, on: d("2026-03-14"))!
        #expect(stopBefore == "RRULE:FREQ=MONTHLY;UNTIL=20260314")
        #expect(SubscriptionSchedule.isStopped(stopBefore, on: d("2026-03-14")))
        #expect(SubscriptionSchedule.billingDays(start: start, rrule: stopBefore, in: d("2026-01-01")...d("2026-12-31")) == [
            d("2026-01-15"), d("2026-02-15"),
        ])
        #expect(SubscriptionSchedule.nextBillingDay(start: start, rrule: stopBefore, onOrAfter: d("2026-03-14")) == nil)

        // Stop on exact billing day (2026-03-15): Mar 15 included, Apr 15 excluded.
        let stopOn = SubscriptionSchedule.stoppedRRule(base, on: d("2026-03-15"))!
        #expect(SubscriptionSchedule.billingDays(start: start, rrule: stopOn, in: d("2026-01-01")...d("2026-12-31")) == [
            d("2026-01-15"), d("2026-02-15"), d("2026-03-15"),
        ])
        #expect(SubscriptionSchedule.nextBillingDay(start: start, rrule: stopOn, onOrAfter: d("2026-03-15")) == d("2026-03-15"))
        #expect(SubscriptionSchedule.nextBillingDay(start: start, rrule: stopOn, onOrAfter: d("2026-03-16")) == nil)

        // Stop before first billing date: 0 occurrences.
        let stopBeforeStart = SubscriptionSchedule.stoppedRRule(base, on: d("2026-01-10"))!
        #expect(SubscriptionSchedule.billingDays(start: start, rrule: stopBeforeStart, in: d("2026-01-01")...d("2026-12-31")).isEmpty)
        #expect(!SubscriptionSchedule.includesStartDay(start: start, rrule: stopBeforeStart))

        // Resume strips UNTIL and preserves INTERVAL.
        let resumed = SubscriptionSchedule.resumedRRule("RRULE:FREQ=WEEKLY;INTERVAL=2;UNTIL=20260314")!
        #expect(resumed == "RRULE:FREQ=WEEKLY;INTERVAL=2")
        #expect(!SubscriptionSchedule.isStopped(resumed, on: d("2026-03-14")))
    }

    @Test func monthSummaryMultiCurrencyDecimalAndTodayUnbilled() {
        let today = d("2026-03-15")
        let tasks = [
            // Billed earlier this month (Mar 5 < Mar 15)
            makeSubTask(id: "s1", title: "A", start: "2026-01-05", rrule: "RRULE:FREQ=MONTHLY", amount: "0.1", currency: "USD"),
            // Billed today (Mar 15 == today): counts as UNBILLED (remaining) and isToday == true
            makeSubTask(id: "s2", title: "B", start: "2026-01-15", rrule: "RRULE:FREQ=MONTHLY", amount: "0.2", currency: "USD"),
            // Future this month (Mar 25 > today)
            makeSubTask(id: "s3", title: "C", start: "2026-01-25", rrule: "RRULE:FREQ=MONTHLY", amount: "190", currency: "TWD"),
            // Weekly: 5 occurrences in March 2026 (1, 8, 15, 22, 29) -> 2 billed (1, 8), 3 remaining (15, 22, 29)
            makeSubTask(id: "s4", title: "D", start: "2026-03-01", rrule: "RRULE:FREQ=WEEKLY", amount: "100", currency: "TWD"),
            // Deleted subscription must be ignored
            makeSubTask(id: "s5", title: "Deleted", start: "2026-03-15", rrule: "RRULE:FREQ=MONTHLY", amount: "999", currency: "JPY", deletedAt: 1000),
        ]

        let summary = SubscriptionSchedule.monthSummary(tasks: tasks, month: d("2026-03-01"), today: today)
        #expect(summary.month == d("2026-03-01"))
        #expect(summary.totalsByCurrency == [
            SubscriptionCurrencyTotal(
                currency: "TWD",
                total: Decimal(string: "690")!,       // 190 + 5*100
                remaining: Decimal(string: "490")!    // 190 + 3*100 (Mar 15, 22, 29)
            ),
            SubscriptionCurrencyTotal(
                currency: "USD",
                total: Decimal(string: "0.3")!,       // exact Decimal 0.1 + 0.2
                remaining: Decimal(string: "0.2")!    // today's 0.2 is unbilled
            ),
        ])

        let todayOccs = summary.occurrences.filter(\.isToday)
        #expect(Set(todayOccs.map(\.task.id)) == ["s2", "s4"])
        #expect(todayOccs.allSatisfy { !$0.isBilled })

        let pastOccs = summary.occurrences.filter { $0.billingDay < today }
        #expect(pastOccs.allSatisfy { $0.isBilled && !$0.isToday })
    }

    // MARK: - Validation

    @Test func validationAcceptsAndRejectsExpectedValues() async throws {
        let api = try await makeAPI()

        // Valid amounts, currencies, icons
        for amount in ["0", "0.00", "19.99", "190", "123456789012.3456"] {
            try Subscription(amount: amount, currency: "USD").validate()
        }
        try Subscription(amount: "10", currency: "TWD", icon: .emoji("🎵")).validate()
        try Subscription(amount: "10", currency: "TWD", icon: .image("/9j/2w==")).validate()
        try Subscription(amount: "10", currency: "TWD", icon: .image(String(repeating: "A", count: 40_000))).validate()

        // Invalid amounts
        for badAmount in ["", "-1", "+1", "00", "01.5", ".5", "5.", "1e5", "19.99 ", " 19.99", String(repeating: "9", count: 21)] {
            #expect(throws: DayDoError.self) {
                try Subscription(amount: badAmount, currency: "USD").validate()
            }
        }
        // Invalid currencies
        for badCurrency in ["", "US", "usd", "USDD", "123", "TW$"] {
            #expect(throws: DayDoError.self) {
                try Subscription(amount: "10", currency: badCurrency).validate()
            }
        }
        // Invalid icons (including invisible / zero-width scalars U+200B, U+0085, U+FEFF)
        for badIcon in [
            SubscriptionIcon.emoji(""),
            SubscriptionIcon.emoji("   "),
            SubscriptionIcon.emoji("\u{200B}"),
            SubscriptionIcon.emoji("\u{0085}"),
            SubscriptionIcon.emoji("\u{FEFF}"),
            SubscriptionIcon.emoji(String(repeating: "a", count: 65)),
            SubscriptionIcon.image(""),
            SubscriptionIcon.image("not-valid-base64!"),
            SubscriptionIcon.image("AAA"),
            SubscriptionIcon.image(String(repeating: "A", count: 40_004)),
        ] {
            #expect(throws: DayDoError.self) {
                try Subscription(amount: "10", currency: "USD", icon: badIcon).validate()
            }
        }

        let validSub = Subscription(amount: "19.99", currency: "USD", icon: .emoji("🎵"))
        // Missing date
        await #expect(throws: DayDoError.self) {
            _ = try await api.createTask(CreateTaskInput(title: "No date", subscription: validSub))
        }
        // Timed task
        await #expect(throws: DayDoError.self) {
            _ = try await api.createTask(CreateTaskInput(
                title: "Timed", start: "2026-11-15T09:00:00+0800", repeat: "RRULE:FREQ=MONTHLY", subscription: validSub
            ))
        }
        // Multi-day all-day task
        await #expect(throws: DayDoError.self) {
            _ = try await api.createTask(CreateTaskInput(
                title: "Multi-day", start: "2026-11-15", due: "2026-11-17", allDay: true, repeat: "RRULE:FREQ=MONTHLY", subscription: validSub
            ))
        }
        // Missing repeat, DAILY, BYDAY, BYMONTHDAY, repeatFrom
        for (rep, rf): (String?, String?) in [
            (nil, nil),
            ("RRULE:FREQ=DAILY", nil),
            ("RRULE:FREQ=WEEKLY;BYDAY=MO", nil),
            ("RRULE:FREQ=MONTHLY;BYMONTHDAY=15", nil),
            ("RRULE:FREQ=MONTHLY", "completion"),
        ] {
            await #expect(throws: DayDoError.self) {
                _ = try await api.createTask(CreateTaskInput(
                    title: "Bad rule", start: "2026-11-15", allDay: true, repeat: rep, repeatFrom: rf, subscription: validSub
                ))
            }
        }

        // Valid creation + updateTask rejects breaking invariants while keeping subscription
        let created = try await api.createTask(CreateTaskInput(
            title: "Music", start: "2026-11-15", allDay: true, repeat: "RRULE:FREQ=MONTHLY", subscription: validSub
        ))
        var clearDate = UpdateTaskInput(taskId: created.id)
        clearDate.start = .clear
        await #expect(throws: DayDoError.self) { _ = try await api.updateTask(clearDate) }

        var makeTimed = UpdateTaskInput(taskId: created.id)
        makeTimed.start = .set("2026-11-15T09:00:00+0800")
        await #expect(throws: DayDoError.self) { _ = try await api.updateTask(makeTimed) }

        var makeDaily = UpdateTaskInput(taskId: created.id)
        makeDaily.repeat = .set("RRULE:FREQ=DAILY")
        await #expect(throws: DayDoError.self) { _ = try await api.updateTask(makeDaily) }

        // Clearing subscription allows clearing date/repeat
        var clearSubAndDate = UpdateTaskInput(taskId: created.id)
        clearSubAndDate.subscription = .clear
        clearSubAndDate.start = .clear
        let converted = try await api.updateTask(clearSubAndDate)
        #expect(converted.subscription == nil)
        #expect(converted.schedule == nil)
    }

    // MARK: - List / count / widget / postpone / complete / duplicate / calendar

    @Test func exclusionsInclusionsCompleteRejectAndDuplicate() async throws {
        let api = try await makeAPI()
        let projects = try await api.listProjects(includeArchived: false)
        let inbox = projects[0]
        let work = projects[1]
        let me = try await api.listMembers().first!

        // Normal task + subscription task (overdue startDate so it would show in overdue/postpone if not excluded)
        let normal = try await api.createTask(CreateTaskInput(
            projectId: work.id, title: "寫報告", start: "2026-11-15", allDay: true, tags: ["帳單"], assigneeId: me.id
        ))
        let sub = try await api.createTask(CreateTaskInput(
            projectId: inbox.id, title: "影音訂閱", start: "2026-01-31", allDay: true,
            repeat: "RRULE:FREQ=MONTHLY", tags: ["帳單"], assigneeId: me.id,
            subscription: Subscription(amount: "390", currency: "TWD", icon: .image("/9j/2w=="))
        ))
        let workSub = try await api.createTask(CreateTaskInput(
            projectId: work.id, title: "開發工具", start: "2026-11-15", allDay: true,
            repeat: "RRULE:FREQ=YEARLY", tags: ["帳單"],
            subscription: Subscription(amount: "19.99", currency: "USD", icon: .emoji("🛠"))
        ))

        // Excluded from every listSections scope except trash
        let nonTrashScopes: [TaskScope] = [
            .smart(.today), .smart(.tomorrow), .smart(.next7), .smart(.all),
            .smart(.inbox), .smart(.assigned), .smart(.completed),
            .project(inbox.id), .project(work.id), .tag("帳單"),
        ]
        for scope in nonTrashScopes {
            let ids = try await api.listSections(scope).flatMap(\.tasks).map(\.id)
            #expect(!ids.contains(sub.id), "Expected \(scope) to exclude subscription")
            #expect(!ids.contains(workSub.id), "Expected \(scope) to exclude workSub")
        }

        // Excluded from smartCounts, project.activeCount, tag.activeCount
        let counts = try await api.smartCounts()
        #expect(counts.today == 1)
        #expect(counts.all == 1)
        #expect(counts.inbox == 0)
        #expect(counts.assignedToMe == 1)
        #expect(counts.trash == 0)

        let updatedProjects = try await api.listProjects(includeArchived: false)
        #expect(updatedProjects.first(where: { $0.id == inbox.id })?.activeCount == 0)
        #expect(updatedProjects.first(where: { $0.id == work.id })?.activeCount == 1)

        let tags = try await api.listTags()
        #expect(tags.first(where: { $0.name == "帳單" })?.activeCount == 1)

        // Postpone overdue ignores subscription tasks
        let postponed = try await api.postponeOverdue(taskIds: [sub.id])
        #expect(postponed == 0)
        #expect((try await api.getTask(id: sub.id)).schedule?.startDay == d("2026-01-31"))

        // completeTask rejects subscription tasks
        await #expect(throws: DayDoError.self) {
            _ = try await api.completeTask(id: sub.id)
        }
        #expect((try await api.getTask(id: sub.id)).status == 0)

        // Included in listTasks and searchTasks
        let listed = try await api.listTasks(TaskQuery())
        #expect(Set(listed.map(\.id)) == [normal.id, sub.id, workSub.id])
        let searched = try await api.searchTasks(text: "影音", activeOnly: true)
        #expect(searched.map(\.id) == [sub.id])

        // Included in CalendarProjection using clamped billing math (1/31 -> 2/28, 3/31)
        let calLoaded = try await CalendarProjection.loadTasks(
            from: api,
            in: d("2026-02-01")...d("2026-03-31"),
            includeCompleted: false
        )
        let subCalDays = calLoaded.tasks.filter { $0.id == sub.id }.compactMap { $0.schedule?.startDay }.sorted()
        #expect(subCalDays == [d("2026-02-28"), d("2026-03-31")])

        // Widgets: today/by-list/next exclude subscriptions, calendar widget keeps subscriptions
        let todayWidget = try await WidgetTodayData.load(from: api, today: d("2026-11-15"))
        #expect(todayWidget.allItems.map(\.task.id) == [normal.id])
        let nextWidget = try await WidgetNextData.loadTimeline(from: api, now: noon, timeZone: taipei)
        #expect(nextWidget.first?.data.allDayToday.map(\.task.id) == [normal.id])
        let calWidget = try await WidgetCalendarData.loadTimeline(from: api, now: noon, timeZone: taipei)
        let calWidgetIds = Set(calWidget.first?.data.todayEvents.map(\.task.id) ?? [])
        #expect(calWidgetIds.contains(workSub.id))
        #expect(calWidgetIds.contains(normal.id))

        // Duplicate task and duplicate project preserve subscription
        let dupTask = try await api.createTask(CreateTaskInput(duplicating: sub))
        #expect(dupTask.subscription == sub.subscription)
        let dupProject = try await api.duplicateProject(id: work.id)
        let dupProjectTasks = try await api.listTasks(TaskQuery(projectId: dupProject.id))
        #expect(dupProjectTasks.contains(where: { $0.title == "開發工具" && $0.subscription == workSub.subscription }))

        // Trash includes deleted subscriptions (listSections + smartCounts.trash)
        try await api.deleteTask(id: sub.id)
        let trashIds = try await api.listSections(.smart(.trash)).flatMap(\.tasks).map(\.id)
        #expect(trashIds == [sub.id])
        #expect((try await api.smartCounts()).trash == 1)
    }

    // MARK: - Reminders

    @Test func upcomingRemindersJumpToNextPeriodAndSkipStopped() async throws {
        // now = 2026-03-14 10:00 Asia/Taipei
        let nowMar14 = d("2026-03-14").date(minute: 10 * 60, in: taipei)
        let api = try await makeAPI(now: nowMar14)
        let sub = try await api.createTask(CreateTaskInput(
            title: "雲端硬碟",
            start: "2026-01-15",
            allDay: true,
            reminders: ["TRIGGER:-PT15H", "TRIGGER:PT9H"], // prev day 09:00 & same day 09:00
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "30", currency: "TWD")
        ))

        let upcoming = try await api.upcomingReminders(limit: 20)
        #expect(upcoming.count == 2)
        let byId = Dictionary(uniqueKeysWithValues: upcoming.map { ($0.id, $0.fireDate) })
        // Mar 15's prev-day 09:00 (= Mar 14 09:00) already passed -> jumps to Apr 14 09:00!
        #expect(byId["\(sub.id)|TRIGGER:-PT15H"] == d("2026-04-14").date(minute: 9 * 60, in: taipei))
        // Mar 15's same-day 09:00 is still ahead -> fires Mar 15 09:00!
        #expect(byId["\(sub.id)|TRIGGER:PT9H"] == d("2026-03-15").date(minute: 9 * 60, in: taipei))

        // Stop on 2026-03-14 -> no reminders scheduled!
        var stopPatch = UpdateTaskInput(taskId: sub.id)
        stopPatch.repeat = .set(SubscriptionSchedule.stoppedRRule(sub.repeat!, on: d("2026-03-14"))!)
        _ = try await api.updateTask(stopPatch)
        #expect((try await api.upcomingReminders(limit: 20)).isEmpty)
    }

    // MARK: - Migration v12 & SyncApplier (old app / clear field)

    @Test func migrationV12AddsSubscriptionAndResetsPullCursors() throws {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        try AppDatabase.migrator.migrate(queue, upTo: "v11")

        try queue.write { db in
            try db.execute(
                sql: "INSERT INTO meta (key, value) VALUES (?, ?)",
                arguments: [SyncEngine.pullCursorsMetaKey, #"{"u:1":42}"#]
            )
        }

        let appDB = try AppDatabase(queue)
        try appDB.writer.read { db in
            let cols = try db.columns(in: "task").map(\.name)
            #expect(cols.contains("subscription"))
            let cursor = try String.fetchOne(
                db,
                sql: "SELECT value FROM meta WHERE key = ?",
                arguments: [SyncEngine.pullCursorsMetaKey]
            )
            #expect(cursor == nil)
        }
    }

    @Test func syncApplierHandlesLegacyMissingFieldAndClearToNil() async throws {
        let api = try await makeAPI()
        let inbox = try await api.listProjects(includeArchived: false)[0]
        let nowMs = noon.epochMillis
        let hlc1 = HLC(ms: nowMs + 1000, counter: 0, deviceId: "other").description
        let hlc2 = HLC(ms: nowMs + 2000, counter: 0, deviceId: "other").description
        let hlc3 = HLC(ms: nowMs + 3000, counter: 0, deviceId: "other").description
        let taskId = ID.make()

        // 1. Old app row without `subscription` key at all -> applies cleanly as nil
        let baseRow: [String: SyncJSONValue] = [
            "id": .string(taskId),
            "projectId": .string(inbox.id),
            "title": .string("舊版任務"),
            "content": .string(""),
            "priority": .int(0),
            "status": .int(0),
            "startDay": .string("2026-11-15"),
            "reminders": .array([]),
            "repeatRule": .string("RRULE:FREQ=MONTHLY"),
            "tags": .array([]),
            "countdown": .bool(false),
            "sortKey": .string("a0"),
            "createdAt": .int(nowMs),
            "updatedAt": .int(nowMs),
        ]
        try await api.database.writer.write { db in
            _ = try SyncApplier.applyRow(entity: "task", entityId: taskId, row: baseRow, clocks: ["title": hlc1], in: db)
        }
        #expect((try await api.getTask(id: taskId)).subscription == nil)

        // 2. Remote sets subscription
        let withSub = baseRow.merging([
            "subscription": .string(#"{"amount":"19.99","currency":"USD","icon":{"image":"/9j/2w=="}}"#),
            "updatedAt": .int(nowMs + 1000),
        ]) { _, new in new }
        try await api.database.writer.write { db in
            _ = try SyncApplier.applyRow(entity: "task", entityId: taskId, row: withSub, clocks: ["subscription": hlc2], in: db)
        }
        #expect((try await api.getTask(id: taskId)).subscription == Subscription(amount: "19.99", currency: "USD", icon: .image("/9j/2w==")))

        // 3. Remote clears subscription (key absent in row with newer clock)
        let cleared = baseRow.merging(["updatedAt": .int(nowMs + 2000)]) { _, new in new }
        try await api.database.writer.write { db in
            _ = try SyncApplier.applyRow(entity: "task", entityId: taskId, row: cleared, clocks: ["subscription": hlc3], in: db)
        }
        #expect((try await api.getTask(id: taskId)).subscription == nil)
    }

    @Test func outboxTagsSubscriptionOnGuardedFieldEditsOnly() async throws {
        let api = try await makeAPI()
        let sub = try await api.createTask(CreateTaskInput(
            title: "影音訂閱",
            start: "2026-11-15",
            allDay: true,
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "190", currency: "TWD", icon: .emoji("🎵"))
        ))
        let seqAfterCreate = try #require(try await api.pendingChanges(limit: 500).last?.seq)

        // Title-only edit does not touch guarded fields -> no need to tag `subscription`
        var titlePatch = UpdateTaskInput(taskId: sub.id)
        titlePatch.title = "影音訂閱 Plus"
        _ = try await api.updateTask(titlePatch)
        let titleOp = try #require(try await api.pendingChanges(limit: 500).first { ($0.seq ?? 0) > seqAfterCreate })
        #expect(titleOp.fields.contains("title"))
        #expect(!titleOp.fields.contains("subscription"))

        // Editing startDay or repeatRule on a subscription MUST include `subscription` in `fields`
        let seqAfterTitle = try #require(titleOp.seq)
        var datePatch = UpdateTaskInput(taskId: sub.id)
        datePatch.start = .set("2026-11-20")
        _ = try await api.updateTask(datePatch)
        let dateOp = try #require(try await api.pendingChanges(limit: 500).first { ($0.seq ?? 0) > seqAfterTitle })
        #expect(dateOp.fields.contains("startDay"))
        #expect(dateOp.fields.contains("subscription"))

        let seqAfterDate = try #require(dateOp.seq)
        var stopPatch = UpdateTaskInput(taskId: sub.id)
        stopPatch.repeat = .set("RRULE:FREQ=MONTHLY;UNTIL=20261231")
        _ = try await api.updateTask(stopPatch)
        let stopOp = try #require(try await api.pendingChanges(limit: 500).first { ($0.seq ?? 0) > seqAfterDate })
        #expect(stopOp.fields.contains("repeatRule"))
        #expect(stopOp.fields.contains("subscription"))
    }

    // MARK: - Shared cross-platform schedule vectors (spec/fixtures/subscription-schedule.json)

    private struct SharedScheduleVectors: Decodable {
        struct BillingDaysCase: Decodable {
            let name: String
            let start: String
            let rrule: String
            let from: String
            let to: String
            let expected: [String]
        }
        struct NextBillingDayCase: Decodable {
            let name: String
            let start: String
            let rrule: String
            let today: String
            let expectedNext: String?
            let expectedStopped: Bool
        }
        struct MonthSummaryTask: Decodable {
            let id: String
            let sortKey: String
            let start: String
            let rrule: String
            let amount: String
            let currency: String
        }
        struct ExpectedOccurrence: Decodable {
            let taskId: String
            let date: String
            let billed: Bool
            let isToday: Bool
        }
        struct ExpectedTotal: Decodable {
            let currency: String
            let total: String
            let remaining: String
            let billed: String
        }
        struct MonthSummaryCase: Decodable {
            let name: String
            let month: String
            let today: String
            let tasks: [MonthSummaryTask]
            let expectedOccurrences: [ExpectedOccurrence]
            let expectedTotals: [ExpectedTotal]
        }

        let billingDaysCases: [BillingDaysCase]
        let nextBillingDayCases: [NextBillingDayCase]
        let monthSummaryCases: [MonthSummaryCase]
    }

    @Test func matchesSharedScheduleVectors() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixtureURL = repoRoot.appendingPathComponent("spec/fixtures/subscription-schedule.json")
        let data = try Data(contentsOf: fixtureURL)
        let vectors = try JSONDecoder().decode(SharedScheduleVectors.self, from: data)
        #expect(!vectors.billingDaysCases.isEmpty)
        #expect(!vectors.nextBillingDayCases.isEmpty)
        #expect(!vectors.monthSummaryCases.isEmpty)

        for c in vectors.billingDaysCases {
            let actual = SubscriptionSchedule.billingDays(
                start: d(c.start),
                rrule: c.rrule,
                in: d(c.from)...d(c.to)
            ).map(\.description)
            #expect(actual == c.expected, "billingDays mismatch for \(c.name)")
        }

        for c in vectors.nextBillingDayCases {
            let actualNext = SubscriptionSchedule.nextBillingDay(
                start: d(c.start),
                rrule: c.rrule,
                onOrAfter: d(c.today)
            )?.description
            let actualStopped = SubscriptionSchedule.isStopped(c.rrule, on: d(c.today))
            #expect(actualNext == c.expectedNext, "nextBillingDay mismatch for \(c.name)")
            #expect(actualStopped == c.expectedStopped, "isStopped mismatch for \(c.name)")
        }

        for c in vectors.monthSummaryCases {
            let tasks = c.tasks.map { t in
                makeSubTask(
                    id: t.id,
                    title: t.id,
                    start: t.start,
                    rrule: t.rrule,
                    amount: t.amount,
                    currency: t.currency,
                    sortKey: t.sortKey
                )
            }
            let summary = SubscriptionSchedule.monthSummary(
                tasks: tasks,
                month: d("\(c.month)-01"),
                today: d(c.today)
            )
            let actualOcc = summary.occurrences.map {
                "\($0.task.id)|\($0.billingDay.description)|\($0.isBilled)|\($0.isToday)"
            }
            let expectedOcc = c.expectedOccurrences.map {
                "\($0.taskId)|\($0.date)|\($0.billed)|\($0.isToday)"
            }
            #expect(actualOcc == expectedOcc, "monthSummary occurrences mismatch for \(c.name)")

            #expect(summary.totalsByCurrency.count == c.expectedTotals.count, "totals count mismatch for \(c.name)")
            for (actual, expected) in zip(summary.totalsByCurrency, c.expectedTotals) {
                #expect(actual.currency == expected.currency, "currency mismatch for \(c.name)")
                #expect(actual.total == Decimal(string: expected.total, locale: Locale(identifier: "en_US_POSIX")), "total mismatch for \(c.name) \(expected.currency)")
                #expect(actual.remaining == Decimal(string: expected.remaining, locale: Locale(identifier: "en_US_POSIX")), "remaining mismatch for \(c.name) \(expected.currency)")
                #expect(actual.billed == Decimal(string: expected.billed, locale: Locale(identifier: "en_US_POSIX")), "billed mismatch for \(c.name) \(expected.currency)")
            }
        }
    }

    // MARK: - Resume Decision & UI Formatting Helpers (T2)

    @Test func resumeDecisionRemovesUntilWhenNoChargeSkippedAndCreatesNewWhenSkipped() {
        let start = d("2026-01-15")
        let stoppedOnDec10 = SubscriptionSchedule.stoppedRRule("RRULE:FREQ=MONTHLY", on: d("2026-12-10"))!

        // Resumed Dec 12: next charge is Dec 15 (none in Dec 11...Dec 11) -> remove UNTIL in place.
        #expect(
            SubscriptionSchedule.resumeAction(start: start, rrule: stoppedOnDec10, today: d("2026-12-12"))
                == .removeUntil(newRRule: "RRULE:FREQ=MONTHLY")
        )

        // Resumed Dec 15 (on the billing day itself): Dec 15 is today (unbilled, not skipped) -> remove UNTIL in place.
        #expect(
            SubscriptionSchedule.resumeAction(start: start, rrule: stoppedOnDec10, today: d("2026-12-15"))
                == .removeUntil(newRRule: "RRULE:FREQ=MONTHLY")
        )

        // Resumed Dec 16: Dec 15 fell strictly between Dec 10 and Dec 16 -> keep history, create new starting today.
        #expect(
            SubscriptionSchedule.resumeAction(start: start, rrule: stoppedOnDec10, today: d("2026-12-16"))
                == .createNew(startDay: d("2026-12-16"), rrule: "RRULE:FREQ=MONTHLY")
        )

        // Stopped today and resumed today -> remove UNTIL in place.
        let stoppedToday = SubscriptionSchedule.stoppedRRule("RRULE:FREQ=MONTHLY;INTERVAL=3", on: d("2026-12-25"))!
        #expect(
            SubscriptionSchedule.resumeAction(start: start, rrule: stoppedToday, today: d("2026-12-25"))
                == .removeUntil(newRRule: "RRULE:FREQ=MONTHLY;INTERVAL=3")
        )

        // Stopped before very first start day, resumed after start day -> start day was skipped -> createNew.
        let stoppedBeforeStart = SubscriptionSchedule.stoppedRRule("RRULE:FREQ=MONTHLY", on: d("2026-01-10"))!
        #expect(
            SubscriptionSchedule.resumeAction(start: d("2026-01-15"), rrule: stoppedBeforeStart, today: d("2026-01-20"))
                == .createNew(startDay: d("2026-01-20"), rrule: "RRULE:FREQ=MONTHLY")
        )
    }

    @Test func amountParsingFormattingAndCycleHelpers() {
        // Locale decimal separator handling (dot & comma)
        #expect(SubscriptionSchedule.parseAmount("19.99", locale: Locale(identifier: "en_US")) == "19.99")
        #expect(SubscriptionSchedule.parseAmount("1,200", locale: Locale(identifier: "en_US")) == "1200")
        #expect(SubscriptionSchedule.parseAmount("19,99", locale: Locale(identifier: "de_DE")) == "19.99")
        #expect(SubscriptionSchedule.parseAmount("1.234,50", locale: Locale(identifier: "de_DE")) == "1234.50")
        // What the editor loads must read back as what was stored, in every region.
        for id in ["en_US", "de_DE", "fr_FR", "de_CH", "zh_TW"] {
            let locale = Locale(identifier: id)
            for stored in ["19.99", "1234.50", "390", "0.5"] {
                let shown = SubscriptionSchedule.amountInputText(stored, locale: locale)
                #expect(SubscriptionSchedule.parseAmount(shown, locale: locale) == stored, "\(id) \(stored)")
            }
        }
        #expect(SubscriptionSchedule.parseAmount("007", locale: Locale(identifier: "en_US")) == "7")
        #expect(SubscriptionSchedule.parseAmount(".5", locale: Locale(identifier: "en_US")) == "0.5")
        #expect(SubscriptionSchedule.parseAmount("-10", locale: Locale(identifier: "en_US")) == nil)
        #expect(SubscriptionSchedule.parseAmount("", locale: Locale(identifier: "en_US")) == nil)

        // Currency formatting decimals
        #expect(SubscriptionSchedule.formatAmount(Decimal(390), currency: "TWD") == "NT$390")
        #expect(SubscriptionSchedule.formatAmount(Decimal(1200), currency: "JPY") == "¥1,200")
        #expect(SubscriptionSchedule.formatAmount(Decimal(string: "99.5")!, currency: "TWD") == "NT$99.5")
        #expect(SubscriptionSchedule.formatAmount(Decimal(string: "19.99")!, currency: "USD") == "$19.99")

        // Presets and unlisted cycles
        #expect(SubscriptionSchedule.cyclePreset(for: "RRULE:FREQ=MONTHLY;INTERVAL=3") == .quarterly)
        #expect(SubscriptionSchedule.cycleLabel(for: "RRULE:FREQ=MONTHLY;INTERVAL=2") == "每 2 個月")
        #expect(SubscriptionSchedule.cyclePreset(for: "RRULE:FREQ=MONTHLY;INTERVAL=2") == nil)

        // Tilt is deterministic per id and non-zero
        let tilt = SubscriptionSchedule.stableTiltDegrees(for: "task-abc")
        #expect(tilt == SubscriptionSchedule.stableTiltDegrees(for: "task-abc"))
        #expect(abs(tilt) >= 2.0)
    }

    @Test func upcomingFallbackAndCurrencyGroupedAmountSort() async throws {
        let api = try await makeAPI(now: d("2026-12-29").date(minute: 12 * 60, in: taipei))
        _ = try await api.createTask(CreateTaskInput(
            title: "音樂串流",
            start: "2026-12-05",
            allDay: true,
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "168", currency: "TWD")
        ))
        _ = try await api.createTask(CreateTaskInput(
            title: "影音平台",
            start: "2026-12-10",
            allDay: true,
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "390", currency: "TWD")
        ))
        _ = try await api.createTask(CreateTaskInput(
            title: "AI 助理",
            start: "2026-12-03",
            allDay: true,
            repeat: "RRULE:FREQ=MONTHLY",
            subscription: Subscription(amount: "20", currency: "USD")
        ))
        let all = try await api.listTasks(TaskQuery())
        let decSummary = SubscriptionSchedule.monthSummary(tasks: all, month: d("2026-12-01"), today: d("2026-12-29"))
        // All Dec charges are already billed on Dec 29.
        #expect(decSummary.occurrences.filter { !$0.isBilled }.isEmpty)

        let nextUp = SubscriptionSchedule.upcomingOccurrences(
            tasks: all,
            after: d("2026-12-31"),
            today: d("2026-12-29")
        )
        #expect(nextUp.map(\.task.title) == ["AI 助理", "音樂串流", "影音平台"])
        #expect(nextUp.map(\.billingDay) == [d("2027-01-03"), d("2027-01-05"), d("2027-01-10")])

        let grouped = SubscriptionSchedule.groupByCurrencyForAmountSort(nextUp)
        #expect(grouped.map(\.currency) == ["TWD", "USD"])
        #expect(grouped[0].occurrences.map(\.task.title) == ["影音平台", "音樂串流"])
        #expect(grouped[1].occurrences.map(\.task.title) == ["AI 助理"])
    }

    @Test func amountSortKeepsEachUncommonCurrencyInOneGroup() {
        let tasks = [("a", "INR"), ("b", "THB"), ("c", "INR")].enumerated().map { i, item in
            makeSubTask(
                id: item.0, start: "2026-12-10", rrule: "RRULE:FREQ=MONTHLY",
                amount: "\(10 * (i + 1))", currency: item.1, sortKey: item.0
            )
        }
        let summary = SubscriptionSchedule.monthSummary(tasks: tasks, month: d("2026-12-01"), today: d("2026-12-01"))
        let groups = SubscriptionSchedule.groupByCurrencyForAmountSort(summary.occurrences)
        #expect(groups.map(\.currency) == ["INR", "THB"])
        #expect(groups[0].occurrences.map(\.task.id) == ["c", "a"])
    }

    @Test func pastFirstChargeIsNotOverdue() {
        var task = makeSubTask(start: "2026-01-10", rrule: "RRULE:FREQ=MONTHLY", amount: "1", currency: "USD")
        #expect(!TaskGrouping.isOverdue(task, today: d("2026-12-01")))
        task.subscription = nil
        #expect(TaskGrouping.isOverdue(task, today: d("2026-12-01")))
    }
}
