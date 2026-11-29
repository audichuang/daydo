import SwiftUI
import XCTest
import DayDoCore
@testable import DayDo

final class KanbanDropTests: XCTestCase {
    private let today = LocalDay(year: 2026, month: 11, day: 24)

    private func makeTask(
        id: String = "t1",
        schedule: Schedule? = nil,
        status: Int = 0,
        reminders: [String] = [],
        repeatRule: String? = nil
    ) -> TodoTask {
        TodoTask(
            id: id,
            projectId: "p1",
            title: "測試任務",
            content: "",
            priority: .none,
            status: status,
            schedule: schedule,
            start: nil,
            due: nil,
            allDay: schedule?.isAllDay ?? false,
            timeZone: schedule?.timeZone,
            reminders: reminders,
            repeat: repeatRule,
            tags: [],
            items: [],
            assigneeId: nil,
            sortKey: "a0",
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

    func testAcceptsDropsOnlyForSingleMeaningTargets() {
        XCTAssertTrue(KanbanDrop.acceptsDrops(sectionKind: .today))
        XCTAssertTrue(KanbanDrop.acceptsDrops(sectionKind: .tomorrow))
        XCTAssertTrue(KanbanDrop.acceptsDrops(sectionKind: .noDate))
        XCTAssertTrue(KanbanDrop.acceptsDrops(sectionKind: .completed))

        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .overdue))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .later))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .trash))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .day(today)))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .other("custom")))
    }

    func testMoveTimedTaskPreservesTimeAndTimeZone() {
        let tomorrow = today.adding(days: 1)
        let timed = Schedule.timed(today, start: 1140, end: 1260, timeZone: "Asia/Taipei")
        let task = makeTask(schedule: timed)

        let action = KanbanDrop.action(for: task, from: .today, to: .tomorrow, today: today)
        XCTAssertEqual(action, .moveSchedule(.timed(tomorrow, start: 1140, end: 1260, timeZone: "Asia/Taipei")))
    }

    func testCrossMidnightTaskMovesFromTodayToTomorrowPreservingSpanAndTimes() {
        let tomorrow = today.adding(days: 1)
        let dayAfter = today.adding(days: 2)
        // 23:30 – 00:30 crossing midnight (start=1410, endOffset=1470).
        let overnight = Schedule.timed(today, start: 23 * 60 + 30, end: 24 * 60 + 30, timeZone: "Asia/Taipei")
        let task = makeTask(schedule: overnight)

        let action = KanbanDrop.action(for: task, from: .today, to: .tomorrow, today: today)
        guard case .moveSchedule(let moved) = action else {
            return XCTFail("Expected .moveSchedule, got \(String(describing: action))")
        }
        XCTAssertEqual(moved.startDay, tomorrow)
        XCTAssertEqual(moved.lastDay, dayAfter)
        XCTAssertEqual(moved.startMinute, 23 * 60 + 30)
        XCTAssertEqual(moved.endOffsetMinutes, 24 * 60 + 30)
        XCTAssertEqual(moved.timeZone, "Asia/Taipei")
    }

    func testMoveUndatedTaskToTodayAndTomorrowCreatesAllDaySchedule() {
        let task = makeTask(schedule: nil)
        let tomorrow = today.adding(days: 1)

        XCTAssertEqual(
            KanbanDrop.action(for: task, from: .noDate, to: .today, today: today),
            .moveSchedule(.allDay(today))
        )
        XCTAssertEqual(
            KanbanDrop.action(for: task, from: .noDate, to: .tomorrow, today: today),
            .moveSchedule(.allDay(tomorrow))
        )
    }

    func testDropOntoNoDateClearsScheduleOrRejectsRepeatAndReminders() {
        let plainScheduled = makeTask(schedule: .allDay(today))
        XCTAssertTrue(KanbanDrop.canClearSchedule(plainScheduled))
        XCTAssertTrue(KanbanDrop.acceptsDrops(sectionKind: .noDate, for: plainScheduled, from: .today))
        XCTAssertEqual(
            KanbanDrop.action(for: plainScheduled, from: .today, to: .noDate, today: today),
            .clearSchedule
        )

        let undated = makeTask(schedule: nil)
        XCTAssertFalse(KanbanDrop.canClearSchedule(undated))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .noDate, for: undated, from: .today))
        XCTAssertNil(KanbanDrop.action(for: undated, from: .today, to: .noDate, today: today))

        let repeating = makeTask(schedule: .allDay(today), repeatRule: "RRULE:FREQ=WEEKLY")
        XCTAssertFalse(KanbanDrop.canClearSchedule(repeating))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .noDate, for: repeating, from: .today))
        XCTAssertNil(KanbanDrop.action(for: repeating, from: .today, to: .noDate, today: today))

        let withReminder = makeTask(schedule: .allDay(today), reminders: ["TRIGGER:-PT15M"])
        XCTAssertFalse(KanbanDrop.canClearSchedule(withReminder))
        XCTAssertFalse(KanbanDrop.acceptsDrops(sectionKind: .noDate, for: withReminder, from: .today))
        XCTAssertNil(KanbanDrop.action(for: withReminder, from: .today, to: .noDate, today: today))
    }

    func testDropOntoCompletedCompletesActiveTaskAndIgnoresCompletedSource() {
        let active = makeTask(schedule: .allDay(today), status: 0)
        XCTAssertEqual(
            KanbanDrop.action(for: active, from: .today, to: .completed, today: today),
            .complete
        )

        let done = makeTask(schedule: .allDay(today), status: 2)
        XCTAssertNil(KanbanDrop.action(for: done, from: .completed, to: .today, today: today))
        XCTAssertNil(KanbanDrop.action(for: done, from: .completed, to: .tomorrow, today: today))
        XCTAssertNil(KanbanDrop.action(for: done, from: .completed, to: .noDate, today: today))
        XCTAssertNil(KanbanDrop.action(for: done, from: .completed, to: .completed, today: today))
    }

    func testSameColumnAndDisallowedTargetsReturnNil() {
        let task = makeTask(schedule: .allDay(today))
        XCTAssertNil(KanbanDrop.action(for: task, from: .today, to: .today, today: today))
        XCTAssertNil(KanbanDrop.action(for: task, from: .today, to: .overdue, today: today))
        XCTAssertNil(KanbanDrop.action(for: task, from: .today, to: .later, today: today))
        XCTAssertNil(KanbanDrop.action(for: task, from: .today, to: .day(today.adding(days: 2)), today: today))
    }

    func testKanbanColumnsAlwaysIncludeFixedFourInListOrder() {
        let empty = TaskGrouping.kanbanColumns(from: [])
        XCTAssertEqual(empty.map(\.kind), [.today, .tomorrow, .noDate, .completed])
        XCTAssertTrue(empty.allSatisfy { $0.tasks.isEmpty })

        let t1 = makeTask(id: "t1", schedule: .allDay(today.adding(days: -1)))
        let t2 = makeTask(id: "t2", schedule: .allDay(today.adding(days: 5)))
        let listSections = TaskGrouping.sections(for: .project("p1"), tasks: [t1, t2], completed: [], today: today)
        // List mode omits empty groups.
        XCTAssertEqual(listSections.map(\.kind), [.overdue, .later])

        let kanban = TaskGrouping.kanbanColumns(from: listSections)
        XCTAssertEqual(kanban.map(\.kind), [.overdue, .today, .tomorrow, .later, .noDate, .completed])
        XCTAssertEqual(kanban[0].tasks.map(\.id), ["t1"])
        XCTAssertEqual(kanban[3].tasks.map(\.id), ["t2"])
        XCTAssertTrue(kanban[1].tasks.isEmpty)
        XCTAssertTrue(kanban[2].tasks.isEmpty)
        XCTAssertTrue(kanban[4].tasks.isEmpty)
        XCTAssertTrue(kanban[5].tasks.isEmpty)
    }

    func testRegularSplitDefaultVisibilityForMacSplit() {
        XCTAssertEqual(RegularSplitVisibility.defaultVisibility(isWide: false), .detailOnly)
        XCTAssertEqual(RegularSplitVisibility.defaultVisibility(isWide: true), .all)
    }

    func testPadTasksLayoutWidthBudgetAndCollapseRules() {
        // iPad mini landscape (~1133pt): rail 52 + sidebar 272 + list ~808 unselected;
        // selected keeps sidebar 272 + list ~427 (>=360) + detail 380.
        let miniUnselected = PadTasksLayout.resolve(
            totalWidth: 1133,
            sidebarPreferredOpen: true,
            overlaySidebarOpen: false,
            hasSelection: false
        )
        XCTAssertTrue(miniUnselected.inlineDetailAvailable)
        XCTAssertEqual(miniUnselected.detailPresentation, .none)
        XCTAssertTrue(miniUnselected.showDockedSidebar)
        XCTAssertEqual(miniUnselected.sidebarWidth, 272)
        XCTAssertEqual(miniUnselected.detailReservedTrailingWidth, 0)

        let miniSelected = PadTasksLayout.resolve(
            totalWidth: 1133,
            sidebarPreferredOpen: true,
            overlaySidebarOpen: false,
            hasSelection: true
        )
        XCTAssertTrue(miniSelected.inlineDetailAvailable)
        XCTAssertEqual(miniSelected.detailPresentation, .sideBySide)
        XCTAssertTrue(miniSelected.showDockedSidebar)
        XCTAssertEqual(miniSelected.detailWidth, 380)
        XCTAssertEqual(miniSelected.detailReservedTrailingWidth, 381)
        let miniSelectedListWidth = 1133 - PadTasksLayout.railWidth - miniSelected.sidebarWidth - 1 - miniSelected.detailReservedTrailingWidth
        XCTAssertGreaterThanOrEqual(miniSelectedListWidth, PadTasksLayout.minListWidth)

        // iPad Pro 13 landscape (>=1280pt): rail + sidebar + list + detail fit side by side.
        let pro13Selected = PadTasksLayout.resolve(
            totalWidth: 1376,
            sidebarPreferredOpen: true,
            overlaySidebarOpen: false,
            hasSelection: true
        )
        XCTAssertTrue(pro13Selected.showDockedSidebar)
        XCTAssertEqual(pro13Selected.detailPresentation, .sideBySide)
        XCTAssertEqual(pro13Selected.sidebarWidth, 280)
        XCTAssertEqual(pro13Selected.detailWidth, 400)
        XCTAssertEqual(pro13Selected.detailReservedTrailingWidth, 401)

        // Portrait (e.g. iPad Pro 11 portrait 834pt): collapse sidebar first when a task is selected,
        // keeping list >= 360pt and side-by-side detail visible.
        let portraitSelected = PadTasksLayout.resolve(
            totalWidth: 834,
            sidebarPreferredOpen: true,
            overlaySidebarOpen: false,
            hasSelection: true
        )
        XCTAssertTrue(portraitSelected.inlineDetailAvailable)
        XCTAssertEqual(portraitSelected.detailPresentation, .sideBySide)
        XCTAssertFalse(portraitSelected.canDockSidebar)
        XCTAssertFalse(portraitSelected.showDockedSidebar)
        XCTAssertEqual(portraitSelected.detailWidth, 380)

        // Narrow regular width (e.g. split view 678pt < 733pt): keep the SAME detail instance
        // mounted as a full-width overlay over the list instead of tearing it down or opening a sheet.
        let narrowRegularSelected = PadTasksLayout.resolve(
            totalWidth: 678,
            sidebarPreferredOpen: true,
            overlaySidebarOpen: true,
            hasSelection: true
        )
        XCTAssertFalse(narrowRegularSelected.inlineDetailAvailable)
        XCTAssertEqual(narrowRegularSelected.detailPresentation, .fullWidth)
        XCTAssertFalse(narrowRegularSelected.canDockSidebar)
        XCTAssertFalse(narrowRegularSelected.showDockedSidebar)
        XCTAssertFalse(narrowRegularSelected.showOverlaySidebar)
        XCTAssertEqual(narrowRegularSelected.detailWidth, 678 - PadTasksLayout.railWidth)
        XCTAssertEqual(narrowRegularSelected.detailReservedTrailingWidth, 0)

        // Unselected on narrow regular width shows full list with overlay sidebar toggle available.
        let narrowRegularUnselected = PadTasksLayout.resolve(
            totalWidth: 678,
            sidebarPreferredOpen: true,
            overlaySidebarOpen: true,
            hasSelection: false
        )
        XCTAssertFalse(narrowRegularUnselected.inlineDetailAvailable)
        XCTAssertEqual(narrowRegularUnselected.detailPresentation, .none)
        XCTAssertFalse(narrowRegularUnselected.showDockedSidebar)
        XCTAssertTrue(narrowRegularUnselected.showOverlaySidebar)
    }

    @MainActor
    func testPadResizeAndOpenTaskNeverCreateTwoEditors() async throws {
        // 1. Width sweep wide -> portrait -> narrow-regular -> wide keeps detail mounted continuously.
        let widths: [CGFloat] = [1376, 1194, 834, 733, 732, 678, 834, 1194]
        let presentations = widths.map {
            PadTasksLayout.resolve(
                totalWidth: $0,
                sidebarPreferredOpen: true,
                overlaySidebarOpen: false,
                hasSelection: true
            ).detailPresentation
        }
        XCTAssertEqual(
            presentations,
            [.sideBySide, .sideBySide, .sideBySide, .sideBySide, .fullWidth, .fullWidth, .sideBySide, .sideBySide]
        )

        let store = try DeviceStore.inMemory()
        try await store.bootstrap()
        let model = AppModel(
            store: store,
            tokenStore: InMemorySyncTokenStore(),
            syncEnabled: false
        )

        // 2. Codex Finding 1 (narrow-regular): select A -> Search -> narrow -> Tasks -> open A -> widen.
        model.setInlineTaskDetailSupported(true)
        model.tab = .tasks
        model.openTask("task-A")
        XCTAssertEqual(model.selectedTaskId, "task-A")
        XCTAssertNil(model.detailTaskId)

        model.tab = .search
        // On iPad Search, PadTaskColumns is unmounted so tapping A opens a single sheet over Search.
        model.openTask("task-A")
        XCTAssertEqual(model.tab, .search)
        XCTAssertEqual(model.detailTaskId, "task-A")
        XCTAssertEqual(model.selectedTaskId, "task-A")

        // Dismissing the Search sheet, returning to Tasks at narrow-regular width, and opening A keeps one editor.
        model.detailTaskId = nil
        model.tab = .tasks
        model.openTask("task-A")
        XCTAssertEqual(model.selectedTaskId, "task-A")
        XCTAssertNil(model.detailTaskId)

        // Opening task B while inline editor for A is active switches selection instead of stacking a sheet.
        model.openTask("task-B")
        XCTAssertEqual(model.selectedTaskId, "task-B")
        XCTAssertNil(model.detailTaskId)
        model.openDetailFromNotification("task-C")
        XCTAssertEqual(model.selectedTaskId, "task-C")
        XCTAssertNil(model.detailTaskId)

        // 3. Codex Finding 1 (narrow all the way to compact): select A -> Search -> compact -> Tasks -> open A -> widen.
        model.openTask("task-A")
        model.tab = .search
        model.setInlineTaskDetailSupported(false)
        XCTAssertNil(model.selectedTaskId, "Leaving regular shell while on Search must clear stale selection")
        XCTAssertNil(model.detailTaskId, "Must not pop up a Tasks sheet while on Search")

        model.tab = .tasks
        model.openTask("task-A")
        XCTAssertEqual(model.detailTaskId, "task-A")
        XCTAssertNil(model.selectedTaskId)

        // Widening back to regular while sheet A is open must not resurrect an inline editor for A.
        model.setInlineTaskDetailSupported(true)
        XCTAssertEqual(model.detailTaskId, "task-A")
        XCTAssertNil(model.selectedTaskId)
        // Calling openTask while sheet A is open must not open an inline editor behind the sheet.
        model.openTask("task-A")
        model.openTask("task-B")
        XCTAssertEqual(model.detailTaskId, "task-A")
        XCTAssertNil(model.selectedTaskId)

        // 4. Narrowing to compact while actively editing on Tasks hands off to a single sheet editor.
        model.detailTaskId = nil
        model.openTask("task-A")
        XCTAssertEqual(model.selectedTaskId, "task-A")
        model.setInlineTaskDetailSupported(false)
        XCTAssertNil(model.selectedTaskId)
        XCTAssertEqual(model.detailTaskId, "task-A")
        model.setInlineTaskDetailSupported(true)
        XCTAssertNil(model.selectedTaskId)
        XCTAssertEqual(model.detailTaskId, "task-A")
    }

    func testMonthMaxLanesAllowsZeroAndMonthLayoutCountsAllInOverflow() {
        // iPad: topInset 34, bottomInset 1, laneHeight 17 (no empty overflow reserve row).
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 40, style: .pad), 0)
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 51, style: .pad), 0)
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 52, style: .pad), 1)
        // iPad mini landscape: ~103pt (6 weeks) -> 4 lanes; ~124pt (5 weeks) -> 5 lanes.
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 103, style: .pad), 4)
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 124, style: .pad), 5)
        // iPad Pro 11" landscape: ~142pt (5 weeks) -> 6 lanes.
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 142, style: .pad), 6)

        // Mac: topInset 34, bottomInset 2, laneHeight 18.
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 40, style: .mac), 0)
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 53, style: .mac), 0)
        XCTAssertEqual(CalendarMonthMetrics.maxLanes(forCellHeight: 54, style: .mac), 1)

        let t1 = makeTask(id: "a", schedule: .allDay(today))
        let t2 = makeTask(id: "b", schedule: .allDay(today))
        let layout = MonthLayout(month: today, tasks: [t1, t2], maxLanes: 0)
        let weekWithToday = layout.weeks.first { $0.days.contains(today) }
        XCTAssertNotNil(weekWithToday)
        XCTAssertTrue(weekWithToday?.bars.isEmpty == true)
        if let col = weekWithToday?.days.firstIndex(of: today) {
            XCTAssertEqual(weekWithToday?.overflow[col], 2)
            XCTAssertEqual(
                weekWithToday?.overflowBadges,
                [MonthLayout.OverflowBadge(column: col, count: 2, lane: 0, sharesLaneWithBar: false)]
            )
        } else {
            XCTFail("Expected today in month layout week")
        }

        // CalendarInspectorLayout side-by-side vs narrow regular full-width fallback.
        let landscape = CalendarInspectorLayout.resolve(availableWidth: 1081, hasSelection: true)
        XCTAssertEqual(landscape.presentation, .sideBySide)
        XCTAssertEqual(landscape.inspectorWidth, 380)
        let portrait = CalendarInspectorLayout.resolve(availableWidth: 782, hasSelection: true)
        XCTAssertEqual(portrait.presentation, .sideBySide)
        XCTAssertGreaterThanOrEqual(portrait.inspectorWidth, 320)
        XCTAssertLessThanOrEqual(portrait.inspectorWidth, 380)
        let narrow = CalendarInspectorLayout.resolve(availableWidth: 626, hasSelection: true)
        XCTAssertEqual(narrow.presentation, .fullWidth)
        XCTAssertEqual(narrow.reservedTrailingWidth, 0)
    }
}
