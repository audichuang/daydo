import SwiftUI
import UIKit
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
        XCTAssertEqual(MacWorkspaceLayout.defaultTaskSidebarVisibility(isWide: false), .detailOnly)
        XCTAssertEqual(MacWorkspaceLayout.defaultTaskSidebarVisibility(isWide: true), .all)
    }

    func testPadPanelLayoutOverlayWidthsAndDismissRules() {
        // Landscape workspaces (screen minus 52pt rail): 420pt detail panel.
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 1081, height: 744)), 420)  // iPad mini
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 1142, height: 834)), 420)  // iPad Pro 11
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 1324, height: 1032)), 420) // iPad Pro 13

        // Portrait workspaces: 560pt detail panel.
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 692, height: 1133)), 560)  // iPad mini
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 782, height: 1194)), 560)  // iPad Pro 11
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 980, height: 1376)), 560)  // iPad Pro 13

        // Narrow Split View / Stage Manager: never wider than workspace (screen minus rail).
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 626, height: 1024)), 560)
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 480, height: 1024)), 480)
        XCTAssertEqual(PadPanelLayout.detailWidth(for: CGSize(width: 380, height: 300)), 380)

        // Left sidebar width clamps to workspace.
        XCTAssertEqual(PadPanelLayout.sidebarWidth(for: 1142), 280)
        XCTAssertEqual(PadPanelLayout.sidebarWidth(for: 782), 280)
        XCTAssertEqual(PadPanelLayout.sidebarWidth(for: 240), 240)

        // Right-swipe dismiss threshold on detail panel (420pt).
        XCTAssertFalse(PadPanelLayout.shouldDismiss(direction: .right, translationX: -80, predictedEndTranslationX: -120, panelWidth: 420))
        XCTAssertFalse(PadPanelLayout.shouldDismiss(direction: .right, translationX: 12, predictedEndTranslationX: 300, panelWidth: 420))
        XCTAssertFalse(PadPanelLayout.shouldDismiss(direction: .right, translationX: 100, predictedEndTranslationX: 140, panelWidth: 420))
        XCTAssertTrue(PadPanelLayout.shouldDismiss(direction: .right, translationX: 160, predictedEndTranslationX: 180, panelWidth: 420))
        XCTAssertTrue(PadPanelLayout.shouldDismiss(direction: .right, translationX: 40, predictedEndTranslationX: 250, panelWidth: 420))

        // Left-swipe dismiss threshold on sidebar panel (280pt).
        XCTAssertFalse(PadPanelLayout.shouldDismiss(direction: .left, translationX: 80, predictedEndTranslationX: 120, panelWidth: 280))
        XCTAssertFalse(PadPanelLayout.shouldDismiss(direction: .left, translationX: -10, predictedEndTranslationX: -200, panelWidth: 280))
        XCTAssertFalse(PadPanelLayout.shouldDismiss(direction: .left, translationX: -60, predictedEndTranslationX: -90, panelWidth: 280))
        XCTAssertTrue(PadPanelLayout.shouldDismiss(direction: .left, translationX: -110, predictedEndTranslationX: -120, panelWidth: 280))
        XCTAssertTrue(PadPanelLayout.shouldDismiss(direction: .left, translationX: -30, predictedEndTranslationX: -160, panelWidth: 280))

        // Right-swipe dismiss must be disabled before recognition starts while text is focused
        // or a date/time subpage is active for the same task.
        XCTAssertTrue(PadPanelLayout.allowsDetailSwipeDismiss(taskId: "t1", focusedTaskId: nil, subpageTaskId: nil))
        XCTAssertFalse(PadPanelLayout.allowsDetailSwipeDismiss(taskId: "t1", focusedTaskId: "t1", subpageTaskId: nil))
        XCTAssertFalse(PadPanelLayout.allowsDetailSwipeDismiss(taskId: "t1", focusedTaskId: nil, subpageTaskId: "t1"))
        XCTAssertFalse(PadPanelLayout.allowsDetailSwipeDismiss(taskId: "t1", focusedTaskId: "t1", subpageTaskId: "t1"))
        XCTAssertTrue(PadPanelLayout.allowsDetailSwipeDismiss(taskId: "t1", focusedTaskId: "t2", subpageTaskId: "t2"))
    }

    func testPadPanelSwipeLocksAxisAndResetsAfterCancellation() {
        let drag = PadPanelDragState()
        drag.update(direction: .right, translation: CGSize(width: 20, height: 50))
        drag.update(direction: .right, translation: CGSize(width: 200, height: 0))
        XCTAssertEqual(drag.offset, 0, "A vertical scroll must not turn into a swipe")
        XCTAssertFalse(drag.finish(direction: .right, translationX: 200, predictedEndTranslationX: 250, panelWidth: 420, enabled: true))

        drag.update(direction: .right, translation: CGSize(width: 90, height: 10))
        XCTAssertEqual(drag.offset, 90)
        drag.update(direction: .right, translation: CGSize(width: -20, height: 5))
        XCTAssertEqual(drag.offset, 0, "Reversing direction must not move the panel inward")
        drag.update(direction: .right, translation: CGSize(width: 200, height: 10))
        XCTAssertFalse(drag.finish(direction: .right, translationX: 200, predictedEndTranslationX: 250, panelWidth: 420, enabled: false), "Focused/subpage state may disable an active swipe")
        drag.reset()
        XCTAssertEqual(drag.offset, 0)

        // Cancellation can occur before the panel has moved (vertical scroll). Axis must
        // reset too, not only when offset is nonzero.
        drag.update(direction: .left, translation: CGSize(width: -15, height: 80))
        drag.cancelIfTracking()
        drag.update(direction: .left, translation: CGSize(width: -155, height: 10))
        XCTAssertEqual(drag.offset, -155)
        XCTAssertTrue(drag.finish(direction: .left, translationX: -155, predictedEndTranslationX: -180, panelWidth: 280, enabled: true))
        drag.cancelIfTracking()
        XCTAssertEqual(drag.offset, -155, "A completed swipe keeps its offset for the dismissal transition")
        drag.reset()
        XCTAssertEqual(drag.offset, 0)
    }

    @MainActor
    func testPadResizeAndOpenTaskNeverCreateTwoEditors() async throws {
        // 1. Rotation and Split View resize sweep keeps detail width bounded by the workspace.
        let sizes: [CGSize] = [
            CGSize(width: 1324, height: 1032),
            CGSize(width: 1142, height: 834),
            CGSize(width: 782, height: 1194),
            CGSize(width: 626, height: 1024),
            CGSize(width: 480, height: 1024),
            CGSize(width: 782, height: 1194),
            CGSize(width: 1142, height: 834),
        ]
        let widths = sizes.map { PadPanelLayout.detailWidth(for: $0) }
        XCTAssertEqual(widths, [420, 420, 560, 560, 480, 560, 420])
        for (size, panelWidth) in zip(sizes, widths) {
            XCTAssertLessThanOrEqual(panelWidth, size.width)
        }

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
        // On iPad Search, PadTaskColumns is unmounted so A opens in Search's own pane (one mounted editor).
        model.openTask("task-A")
        XCTAssertEqual(model.tab, .search)
        XCTAssertNil(model.detailTaskId)
        XCTAssertEqual(model.searchInspectorTaskId, "task-A")
        XCTAssertEqual(model.selectedTaskId, "task-A")

        // Returning to Tasks at narrow-regular width clears Search's pane; opening A keeps one editor.
        model.tab = .tasks
        XCTAssertNil(model.searchInspectorTaskId)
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

        // 3b. Narrowing to compact while editing in Search's pane hands off to one sheet; widening
        // again does not bring back a second (inline) editor.
        model.dismissDetailSheet()
        model.tab = .search
        model.openTask("task-B")
        XCTAssertEqual(model.searchInspectorTaskId, "task-B")
        model.setInlineTaskDetailSupported(false)
        XCTAssertNil(model.searchInspectorTaskId)
        XCTAssertEqual(model.detailTaskId, "task-B")
        model.setInlineTaskDetailSupported(true)
        XCTAssertNil(model.searchInspectorTaskId)
        XCTAssertNil(model.inlineSearchTaskId)
        XCTAssertEqual(model.detailTaskId, "task-B")
        model.openTask("task-B")
        XCTAssertNil(model.searchInspectorTaskId, "openTask behind the open sheet must not mount an inline editor")
        model.tab = .tasks

        // 4. Narrowing to compact while actively editing on Tasks hands off to a single sheet editor.
        model.dismissDetailSheet()
        model.openTask("task-A")
        XCTAssertEqual(model.selectedTaskId, "task-A")
        model.setInlineTaskDetailSupported(false)
        XCTAssertNil(model.selectedTaskId)
        XCTAssertEqual(model.detailTaskId, "task-A")
        model.setInlineTaskDetailSupported(true)
        XCTAssertNil(model.selectedTaskId)
        XCTAssertEqual(model.detailTaskId, "task-A")
    }

    @MainActor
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
        let layout = MonthLayout(month: today, tasks: [t1, t2], maxLanes: 0, inlineOverflow: true)
        let weekWithToday = layout.weeks.first { $0.days.contains(today) }
        XCTAssertNotNil(weekWithToday)
        XCTAssertTrue(weekWithToday?.bars.isEmpty == true)
        if let col = weekWithToday?.days.firstIndex(of: today) {
            XCTAssertEqual(weekWithToday?.overflow[col], 2)
            XCTAssertEqual(
                weekWithToday?.overflowBadges,
                [MonthLayout.OverflowBadge(column: col, count: 2, lane: nil)]
            )
        } else {
            XCTFail("Expected today in month layout week")
        }

        // maxLanes == 0 compact header row fits a 2-digit day and 2-digit "+99" badge side-by-side
        // within a 50pt narrow column with zero overlap.
        let badgeFont = UIFont.monospacedDigitSystemFont(ofSize: CalendarMonthMetrics.compactBadgeFontSize, weight: .semibold)
        let twoDigitBadgeWidth = ceil(("+99" as NSString).size(withAttributes: [.font: badgeFont]).width)
            + CalendarMonthMetrics.compactBadgeHorizontalPadding * 2
        let requiredWidth = CalendarMonthMetrics.compactHeaderHorizontalPadding * 2
            + CalendarMonthMetrics.compactDateCircleSize
            + CalendarMonthMetrics.compactHeaderSpacing
            + twoDigitBadgeWidth
        XCTAssertLessThanOrEqual(requiredWidth, 50, "Expected 2-digit day + '+99' badge (\(requiredWidth)pt) to fit inside 50pt column")

        // Multi-day timed events keep their start-time prefix in the week where they start,
        // and omit it on continuation weeks.
        let fri = LocalDay(year: 2026, month: 11, day: 13) // Friday (week 2)
        let sun = LocalDay(year: 2026, month: 11, day: 15) // Sunday (week 3 continuation)
        let overnight = makeTask(
            id: "multi-timed",
            schedule: Schedule(
                startDay: fri,
                startMinute: 18 * 60,
                endDay: sun,
                endMinute: 9 * 60,
                timeZone: TimeZone.current.identifier
            )
        )
        let cache = CalendarDerivedCache()
        let weeks = cache.monthWeeks(
            tasksVersion: 1,
            projectFilter: nil,
            month: LocalDay(year: 2026, month: 11, day: 1),
            projects: [],
            tasks: [overnight],
            maxLanes: 4,
            inlineOverflow: true
        )
        let startBar = weeks[1].bars.first { $0.taskId == "multi-timed" }
        let contBar = weeks[2].bars.first { $0.taskId == "multi-timed" }
        XCTAssertEqual(startBar?.leadingTimePrefix, "18:00 ")
        XCTAssertEqual(contBar?.continues, true)
        XCTAssertEqual(contBar?.leadingTimePrefix, "")
    }
}
