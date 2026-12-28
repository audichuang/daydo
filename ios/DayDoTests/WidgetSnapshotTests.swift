import Foundation
import SwiftUI
import UIKit
import WidgetKit
import XCTest
@testable import DayDo
import DayDoCore

@MainActor
final class WidgetSnapshotTests: XCTestCase {
    private let taipei = TimeZone(identifier: "Asia/Taipei")!

    func testRenderAllNineWidgetLayoutsWithDemoData() async throws {
        let zone = TimeZone.current // DemoData schedules in the device time zone
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-shots-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = LocalDay(year: 2026, month: 11, day: 15).date(minute: 17 * 60 + 30, in: zone)
        let clock = Clock.fixed(now, timeZone: zone)

        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            try await DemoData.load(into: store.api, today: store.today)
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let today = LocalDay(date: now, in: zone)
        let projects = try await readAPI.listProjects(includeArchived: false)
        let projectsById = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })

        let todayData = try await WidgetTodayData.load(from: readAPI, today: today)
        let nextData = try await WidgetNextData.loadTimeline(from: readAPI, now: now, timeZone: zone).first?.data
        let calData = try await WidgetCalendarData.loadTimeline(from: readAPI, now: now, timeZone: zone).first?.data

        XCTAssertEqual(todayData.totalCount, 6)
        XCTAssertEqual(todayData.completedItems.count, 2)

        // 清單 widget (U2): one list's active rows across dates through the same builder and view.
        let listProject = try XCTUnwrap(projectsById[try XCTUnwrap(todayData.allItems.first?.task.projectId)])
        let listData = try await WidgetTodayData.load(from: readAPI, today: today, projects: projects, scope: .project(listProject.id))
        XCTAssertFalse(listData.allItems.isEmpty)
        XCTAssertTrue(listData.allItems.allSatisfy { $0.task.projectId == listProject.id })
        XCTAssertTrue(listData.completedItems.isEmpty)
        func listView(_ family: WidgetFamily, canCompose: Bool = true) -> AnyView {
            AnyView(TodayWidgetView(
                data: listData,
                family: family,
                accent: WidgetAccent(hex: "#FF8A1E"),
                title: listProject.name,
                link: .project(listProject.id),
                composeProjectId: listProject.id,
                canCompose: canCompose
            ))
        }
        let next7Data = try await WidgetTodayData.load(from: readAPI, today: today, projects: projects, scope: .smart(.next7))
        XCTAssertEqual(nextData?.currentOrNext?.task.title, "準備週一產品會議簡報")
        XCTAssertNotNil(calData)

        let midWeekNow = LocalDay(year: 2026, month: 11, day: 18).date(minute: 12 * 60, in: zone)
        let midWeekCalData = try await WidgetCalendarData.loadTimeline(from: readAPI, now: midWeekNow, timeZone: zone).first?.data
        XCTAssertNotNil(midWeekCalData)

        let denseToday = LocalDay(year: 2026, month: 11, day: 18) // Wednesday
        let denseProjects = [
            "w": Project(id: "w", name: "工作", color: "#4AA8E8", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "a", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            "p": Project(id: "p", name: "個人", color: "#E98A5B", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "b", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            "o": Project(id: "o", name: "行程", color: "#E8C14E", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "c", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
        ]
        func denseTask(_ id: String, _ title: String, _ projectId: String, _ day: LocalDay, _ startMin: Int? = nil, _ endMin: Int? = nil) -> TodoTask {
            let sched: Schedule = startMin.map { .timed(day, start: $0, end: endMin, timeZone: "Asia/Taipei") } ?? .allDay(day)
            return TodoTask(
                id: id, projectId: projectId, title: title, content: "", priority: .none, status: 0,
                schedule: sched, start: nil, due: nil, allDay: sched.isAllDay, timeZone: nil,
                reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil, sortKey: id,
                completedAt: nil, createdAt: 0, updatedAt: 0, deletedAt: nil, attachments: [],
                commentCount: 0, sourceRaw: nil, importNote: nil
            )
        }
        // Dense day (6 timed events on Wed 11/18) + dense week across all 7 days for overflow testing.
        let denseTasks: [TodoTask] = [
            denseTask("d1", "產品晨會同步進度", "w", denseToday, 9 * 60, 9 * 60 + 30),
            denseTask("d2", "架構設計討論會議", "w", denseToday, 10 * 60 + 30, 11 * 60 + 30),
            denseTask("d3", "客戶需求訪談紀錄", "o", denseToday, 13 * 60, 14 * 60),
            denseTask("d4", "Q4 季度績效檢討", "w", denseToday, 15 * 60, 16 * 60),
            denseTask("d5", "跨團隊聯調與驗收", "p", denseToday, 17 * 60, 18 * 60),
            denseTask("d6", "晚餐：家族聚餐", "o", denseToday, 19 * 60, 21 * 60),
            denseTask("s1", "週日採買清單", "p", LocalDay(year: 2026, month: 11, day: 15)),
            denseTask("s2", "整理房間與書櫃", "p", LocalDay(year: 2026, month: 11, day: 15), 14 * 60, 16 * 60),
            denseTask("s3", "慢跑五公里", "o", LocalDay(year: 2026, month: 11, day: 15), 17 * 60, 18 * 60),
            denseTask("s4", "準備下週簡報", "w", LocalDay(year: 2026, month: 11, day: 15), 20 * 60, 21 * 60),
            denseTask("m1", "週一站會", "w", LocalDay(year: 2026, month: 11, day: 16), 10 * 60, 10 * 60 + 30),
            denseTask("m2", "繳信用卡帳單", "p", LocalDay(year: 2026, month: 11, day: 16)),
            denseTask("m3", "專案里程碑檢視", "w", LocalDay(year: 2026, month: 11, day: 16), 14 * 60, 15 * 60),
            denseTask("m4", "健身房訓練", "p", LocalDay(year: 2026, month: 11, day: 16), 19 * 60, 20 * 60),
            denseTask("m5", "英文口說練習", "o", LocalDay(year: 2026, month: 11, day: 16), 21 * 60, 22 * 60),
            denseTask("t1", "程式審查", "w", LocalDay(year: 2026, month: 11, day: 17), 11 * 60, 12 * 60),
            denseTask("t2", "牙醫回診", "p", LocalDay(year: 2026, month: 11, day: 17), 15 * 60, 16 * 60),
            denseTask("t3", "讀書會討論", "o", LocalDay(year: 2026, month: 11, day: 17), 20 * 60, 21 * 60),
            denseTask("th1", "法務合約確認", "w", LocalDay(year: 2026, month: 11, day: 19), 10 * 60, 11 * 60),
            denseTask("th2", "設計稿走查", "w", LocalDay(year: 2026, month: 11, day: 19), 14 * 60, 15 * 60),
            denseTask("th3", "接小孩放學", "o", LocalDay(year: 2026, month: 11, day: 19), 17 * 60, 18 * 60),
            denseTask("th4", "補貨日用品", "p", LocalDay(year: 2026, month: 11, day: 19)),
            denseTask("f1", "週五發版驗收", "w", LocalDay(year: 2026, month: 11, day: 20), 11 * 60, 12 * 60),
            denseTask("f2", "慶功聚餐", "o", LocalDay(year: 2026, month: 11, day: 20), 19 * 60, 21 * 60),
            denseTask("f3", "整理週報", "w", LocalDay(year: 2026, month: 11, day: 20), 16 * 60, 17 * 60),
            denseTask("sa1", "週末踏青", "o", LocalDay(year: 2026, month: 11, day: 21), 9 * 60, 15 * 60),
            denseTask("sa2", "洗車", "p", LocalDay(year: 2026, month: 11, day: 21), 16 * 60, 17 * 60),
        ]
        let denseCalData = WidgetCalendarData.build(tasks: denseTasks, projectsById: denseProjects, today: denseToday)

        // Saturday fixture: today = last day of the Sunday-first week (11/22..11/28),
        // events on past days (passed in reverse chronological order to verify sorting),
        // completed events on past days, and an empty today column.
        let satToday = LocalDay(year: 2026, month: 11, day: 28) // Saturday
        let satProjects = [
            "g": Project(id: "g", name: "公司", color: "#4FC3A1", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "a", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            "b": Project(id: "b", name: "工作", color: "#4AA8E8", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "b", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            "o": Project(id: "o", name: "行程", color: "#E98A5B", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "c", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            "p": Project(id: "p", name: "個人", color: "#C77DDB", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "d", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
        ]
        func satTask(_ id: String, _ title: String, _ projectId: String, _ day: LocalDay, _ startMin: Int? = nil, _ endMin: Int? = nil, completed: Bool = false) -> TodoTask {
            var t = denseTask(id, title, projectId, day, startMin, endMin)
            t.status = completed ? 2 : 0
            return t
        }
        let satTasks: [TodoTask] = [
            satTask("sun-2", "週日採買", "p", LocalDay(year: 2026, month: 11, day: 22), 16 * 60, 17 * 60),
            satTask("sun-1", "晨跑", "o", LocalDay(year: 2026, month: 11, day: 22), 8 * 60, 9 * 60, completed: true),
            satTask("mon-2", "客戶簡報", "g", LocalDay(year: 2026, month: 11, day: 23), 14 * 60, 15 * 60),
            satTask("mon-1", "週一站會", "b", LocalDay(year: 2026, month: 11, day: 23), 10 * 60, 10 * 60 + 30),
            satTask("tue-done-late", "晚間複習", "p", LocalDay(year: 2026, month: 11, day: 24), 20 * 60, 21 * 60, completed: true),
            satTask("tue-done-early", "晨間讀書", "b", LocalDay(year: 2026, month: 11, day: 24), 9 * 60, 10 * 60, completed: true),
            satTask("tue-active", "設計走查", "g", LocalDay(year: 2026, month: 11, day: 24), 15 * 60, 16 * 60),
            satTask("wed-3", "晚餐聚會", "o", LocalDay(year: 2026, month: 11, day: 25), 19 * 60, 21 * 60),
            satTask("wed-2", "架構討論", "g", LocalDay(year: 2026, month: 11, day: 25), 13 * 60 + 30, 14 * 60 + 30),
            satTask("wed-1", "產品同步", "b", LocalDay(year: 2026, month: 11, day: 25), 10 * 60, 11 * 60),
            satTask("thu-done-2", "整理紀錄", "g", LocalDay(year: 2026, month: 11, day: 26), 17 * 60, 18 * 60, completed: true),
            satTask("thu-done-1", "寄送報價", "b", LocalDay(year: 2026, month: 11, day: 26), 11 * 60, 12 * 60, completed: true),
            satTask("fri-2", "週五發版", "g", LocalDay(year: 2026, month: 11, day: 27), 16 * 60, 17 * 60),
            satTask("fri-1", "程式審查", "b", LocalDay(year: 2026, month: 11, day: 27), 10 * 60, 11 * 60),
        ]
        let satCalData = WidgetCalendarData.build(tasks: satTasks, projectsById: satProjects, today: satToday)
        // Completed past-day events stay chronologically ordered (09:00 before 20:00, 11:00 before 17:00).
        XCTAssertEqual(satCalData.weekDays[2].events.map(\.task.id), ["tue-active", "tue-done-early", "tue-done-late"])
        XCTAssertEqual(satCalData.weekDays[3].events.map(\.task.id), ["wed-1", "wed-2", "wed-3"])
        XCTAssertEqual(satCalData.weekDays[4].events.map(\.task.id), ["thu-done-1", "thu-done-2"])

        // 5-week dense month (Nov 2026): includes a 3-event non-overflowing day (Mon 11/16),
        // an overflowing day (Wed 11/18) crossed by multi-day bars (one on lane 0, one pushed out
        // of the last lane by inline overflow), single-day timed events, and completed items.
        func spanTask(_ id: String, _ title: String, _ projectId: String, _ start: LocalDay, _ end: LocalDay, completed: Bool = false) -> TodoTask {
            let sched = Schedule.allDay(start, through: end)
            return TodoTask(
                id: id, projectId: projectId, title: title, content: "", priority: .none, status: completed ? 2 : 0,
                schedule: sched, start: nil, due: nil, allDay: true, timeZone: nil,
                reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil, sortKey: id,
                completedAt: nil, createdAt: 0, updatedAt: 0, deletedAt: nil, attachments: [],
                commentCount: 0, sourceRaw: nil, importNote: nil
            )
        }
        let month5Tasks: [TodoTask] = [
            // Week 1 (11/1..11/7)
            satTask("n-02-1", "客戶簡報", "g", LocalDay(year: 2026, month: 11, day: 2), 10 * 60, 11 * 60),
            satTask("n-02-2", "程式審查", "b", LocalDay(year: 2026, month: 11, day: 2), 14 * 60, 15 * 60),
            satTask("n-02-3", "英文口說", "p", LocalDay(year: 2026, month: 11, day: 2), 20 * 60, 21 * 60),
            satTask("n-05-1", "牙醫回診", "o", LocalDay(year: 2026, month: 11, day: 5), 11 * 60, 12 * 60, completed: true),
            // Week 2 (11/8..11/14)
            spanTask("n-trip", "高雄出差", "o", LocalDay(year: 2026, month: 11, day: 10), LocalDay(year: 2026, month: 11, day: 12)),
            satTask("n-11-1", "專案同步", "g", LocalDay(year: 2026, month: 11, day: 11), 10 * 60, 11 * 60),
            satTask("n-11-2", "健身房", "p", LocalDay(year: 2026, month: 11, day: 11), 19 * 60, 20 * 60),
            // Week 3 (11/15..11/21): Mon 11/16 has 3 events (fills all 3 lanes, zero overflow);
            // Wed 11/18 overflows with multi-day bars crossing it (Tue..Thu).
            satTask("n-16-1", "週一站會", "g", LocalDay(year: 2026, month: 11, day: 16), 9 * 60 + 30, 10 * 60),
            satTask("n-16-2", "設計走查", "b", LocalDay(year: 2026, month: 11, day: 16), 14 * 60, 15 * 60),
            satTask("n-16-3", "健身訓練", "p", LocalDay(year: 2026, month: 11, day: 16), 19 * 60, 20 * 60),
            spanTask("n-span-top", "系統上線週", "g", LocalDay(year: 2026, month: 11, day: 17), LocalDay(year: 2026, month: 11, day: 19)),
            spanTask("n-span-mid", "技術研討", "b", LocalDay(year: 2026, month: 11, day: 18), LocalDay(year: 2026, month: 11, day: 20)),
            spanTask("n-span-low", "值班支援", "o", LocalDay(year: 2026, month: 11, day: 17), LocalDay(year: 2026, month: 11, day: 19)),
            satTask("n-18-1", "晨會同步", "b", LocalDay(year: 2026, month: 11, day: 18), 10 * 60, 11 * 60),
            satTask("n-18-2", "架構討論", "g", LocalDay(year: 2026, month: 11, day: 18), 13 * 60 + 30, 14 * 60 + 30),
            satTask("n-18-3", "客戶訪談", "o", LocalDay(year: 2026, month: 11, day: 18), 16 * 60, 17 * 60),
            satTask("n-18-4", "家族晚餐", "p", LocalDay(year: 2026, month: 11, day: 18), 19 * 60, 21 * 60),
            // Week 4 (11/22..11/28)
            satTask("n-25-1", "季度規劃", "g", LocalDay(year: 2026, month: 11, day: 25), 10 * 60, 11 * 60 + 30),
            satTask("n-25-2", "聯調驗收", "b", LocalDay(year: 2026, month: 11, day: 25), 15 * 60, 16 * 60),
            satTask("n-25-3", "讀書會", "p", LocalDay(year: 2026, month: 11, day: 25), 20 * 60, 21 * 60),
            satTask("n-25-4", "補貨採買", "o", LocalDay(year: 2026, month: 11, day: 25), nil, nil),
        ]
        let month5DenseData = WidgetCalendarData.build(tasks: month5Tasks, projectsById: satProjects, today: denseToday)
        XCTAssertEqual(month5DenseData.monthLayout.weeks.count, 5)

        // Verify 5-week iPad mini Large fits at least 3 bars per day, and inline overflow never covers a multi-day bar.
        let miniLargeMetrics = CalendarMonthWidgetMetrics.resolve(containerSize: CGSize(width: 253, height: 253), family: .systemLarge)
        let miniLarge5Lanes = miniLargeMetrics.fittingLanes(containerHeight: 253, weekCount: 5)
        let miniLarge6Lanes = miniLargeMetrics.fittingLanes(containerHeight: 253, weekCount: 6)
        XCTAssertGreaterThanOrEqual(miniLarge5Lanes, 3, "5-week iPad mini Large must fit at least 3 bars per day")
        XCTAssertEqual(miniLarge6Lanes, 2, "6-week iPad mini Large should fit 2 bars per day")

        let miniXLMetrics = CalendarMonthWidgetMetrics.resolve(containerSize: CGSize(width: 527, height: 253), family: .systemExtraLarge)
        XCTAssertEqual(miniXLMetrics.fittingLanes(containerHeight: 253, weekCount: 5), 3)
        XCTAssertEqual(miniXLMetrics.fittingLanes(containerHeight: 253, weekCount: 6), 2)
        XCTAssertTrue(miniXLMetrics.showSingleDayTimePrefix)
        XCTAssertFalse(miniLargeMetrics.showSingleDayTimePrefix)

        let iphoneLargeMetrics = CalendarMonthWidgetMetrics.resolve(containerSize: CGSize(width: 338, height: 354), family: .systemLarge)
        XCTAssertGreaterThanOrEqual(iphoneLargeMetrics.fittingLanes(containerHeight: 354, weekCount: 5), 3)
        XCTAssertGreaterThanOrEqual(iphoneLargeMetrics.fittingLanes(containerHeight: 354, weekCount: 6), 3)

        let miniInlineLayout = month5DenseData.monthLayout(maxLanes: miniLarge5Lanes, inlineOverflow: true)
        let week3 = miniInlineLayout.weeks[2]
        let mon16Bars = week3.bars.filter { $0.startColumn == 1 && $0.endColumn == 1 }
        XCTAssertEqual(mon16Bars.count, 3, "Non-overflowing Mon 11/16 should display all 3 bars")
        XCTAssertNil(week3.overflow[1])
        XCTAssertFalse(week3.overflowBadges.isEmpty, "Dense Wed 11/18 must produce an inline overflow badge")
        for badge in week3.overflowBadges {
            XCTAssertEqual(badge.lane, miniLarge5Lanes - 1)
            let overlappingBars = week3.bars.filter {
                $0.lane == badge.lane && $0.startColumn <= badge.column && badge.column <= $0.endColumn
            }
            XCTAssertTrue(overlappingBars.isEmpty, "Inline +N badge at col \(badge.column) must not cover any bar")
        }
        XCTAssertTrue(week3.bars.contains { $0.task.id == "n-span-top" && $0.startColumn == 2 && $0.endColumn == 4 && $0.lane == 0 })

        // 6-week dense month (Aug 2026, today = Sat 8/15) with multi-day bar crossing an overflowing day.
        let augToday = LocalDay(year: 2026, month: 8, day: 15)
        let month6Tasks: [TodoTask] = [
            satTask("a-01-1", "月初結算", "g", LocalDay(year: 2026, month: 8, day: 1), 10 * 60, 11 * 60),
            satTask("a-01-2", "家庭採買", "o", LocalDay(year: 2026, month: 8, day: 1), 15 * 60, 16 * 60),
            spanTask("a-span-top", "花蓮旅行", "o", LocalDay(year: 2026, month: 8, day: 11), LocalDay(year: 2026, month: 8, day: 14)),
            spanTask("a-span-low", "展覽活動", "p", LocalDay(year: 2026, month: 8, day: 12), LocalDay(year: 2026, month: 8, day: 14)),
            satTask("a-12-1", "晨間站會", "b", LocalDay(year: 2026, month: 8, day: 12), 9 * 60, 10 * 60),
            satTask("a-12-2", "客戶會議", "g", LocalDay(year: 2026, month: 8, day: 12), 14 * 60, 15 * 60),
            satTask("a-15-1", "週末早午餐", "o", augToday, 10 * 60, 11 * 60 + 30),
            satTask("a-15-2", "游泳訓練", "b", augToday, 14 * 60, 15 * 60 + 30),
            satTask("a-15-3", "整理相簿", "p", augToday, nil, nil),
            satTask("a-15-4", "電影之夜", "g", augToday, 19 * 60 + 30, 21 * 60 + 30),
            satTask("a-15-5", "宵夜聚餐", "o", augToday, 22 * 60, 23 * 60),
            satTask("a-31-1", "月底檢討", "g", LocalDay(year: 2026, month: 8, day: 31), 11 * 60, 12 * 60),
        ]
        let month6DenseData = WidgetCalendarData.build(tasks: month6Tasks, projectsById: satProjects, today: augToday)
        XCTAssertEqual(month6DenseData.monthLayout.weeks.count, 6)

        // Medium "月曆＋今天" busy (6 today items -> 4 rows + "+2") and empty today fixtures.
        // Three of today's items are completed so one completed row (sorted after active) is visible.
        let busyMediumTodayData = WidgetCalendarData.build(
            tasks: denseTasks.map { task in
                var t = task
                if ["d1", "d2", "d3"].contains(t.id) { t.status = 2 }
                return t
            },
            projectsById: denseProjects,
            today: denseToday
        )
        XCTAssertGreaterThan(busyMediumTodayData.todayEvents.count, 4)
        XCTAssertTrue(busyMediumTodayData.todayEvents.prefix(4).contains { $0.task.isCompleted })
        let emptyMediumTodayData = satCalData
        XCTAssertTrue(emptyMediumTodayData.todayEvents.isEmpty)
        XCTAssertGreaterThan(month6DenseData.todayEvents.count, MonthAgendaWidgetMetrics.agendaRows)

        // Real 月曆＋今天 canvases (iPad mini, iPad 305.5×141, iPhone 321×148 / 338×158): the mini month
        // and a full agenda fit inside the padding for 5- and 6-week months, and the pill/digits fit their row.
        for size in [CGSize(width: 253, height: 117), CGSize(width: 305.5, height: 141), CGSize(width: 321, height: 148), CGSize(width: 338, height: 158)] {
            for weekCount in [5, 6] {
                let m = MonthAgendaWidgetMetrics.resolve(containerSize: size, weekCount: weekCount)
                let label = "\(size.width)x\(size.height) \(weekCount) weeks"
                XCTAssertEqual(m.availableHeight, size.height - m.outerPadding.top - m.outerPadding.bottom, accuracy: 0.01, label)
                XCTAssertLessThanOrEqual(m.miniMonthHeight, m.availableHeight + 0.01, label)
                XCTAssertLessThanOrEqual(m.agendaHeight, m.availableHeight + 0.01, label)
                XCTAssertLessThanOrEqual(m.todayPillHeight + m.dotGap + m.dotSize, m.dayRowHeight + 0.01, label)
                XCTAssertLessThan(m.dayFontSize, m.todayPillHeight, label)
                XCTAssertGreaterThanOrEqual(m.dayFontSize, 8, label)
                XCTAssertGreaterThanOrEqual(m.itemRowHeight, 20, label)
            }
        }

        let accent = WidgetAccent(hex: "#FF8A1E")

        // Grouped-by-list Today fixture (4 lists: 工作/個人/健康/居家 with overdue & overflow, plus 6-list XL fixture).
        let byListToday = LocalDay(year: 2026, month: 11, day: 15)
        let byListProjects: [Project] = [
            Project(id: "work", name: "工作", color: "#4AA8E8", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "a", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            Project(id: "personal", name: "個人", color: "#E98A5B", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "b", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            Project(id: "health", name: "健康", color: "#4FC3A1", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "c", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            Project(id: "home", name: "居家", color: "#E8C14E", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "d", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            Project(id: "finance", name: "財務", color: "#C77DDB", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "e", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
            Project(id: "study", name: "學習", color: "#5EC2E6", viewMode: "list", kind: "TASK", isInbox: false, ownerId: "me", sortKey: "f", showInSmart: "all", notifyMode: "all", archived: false, memberIds: ["me"], activeCount: 0, createdAt: 0, updatedAt: 0),
        ]
        func byListItem(_ id: String, _ title: String, _ projectId: String, priority: Priority = .none, overdue: Bool = false, time: String = "", completed: Bool = false) -> WidgetTodayData.Item {
            var t = denseTask(id, title, projectId, overdue ? byListToday.adding(days: -1) : byListToday)
            t.priority = priority
            t.status = completed ? 2 : 0
            return WidgetTodayData.Item(task: t, isOverdue: overdue, timeLabel: overdue ? "逾期" : time)
        }
        let fourListTodayData = WidgetTodayData(
            today: byListToday,
            overdueItems: [
                byListItem("bl-w0", "寄出季度報價單", "work", priority: .high, overdue: true),
                byListItem("bl-h0", "繳納水電帳單", "home", priority: .medium, overdue: true),
            ],
            todayItems: [
                byListItem("bl-w1", "準備週一產品會議簡報", "work", priority: .high, time: "18:00"),
                byListItem("bl-w2", "回覆設計稿意見", "work", priority: .medium),
                byListItem("bl-w3", "整理 Sprint 待辦清單", "work"),
                byListItem("bl-w4", "確認客戶上線排程", "work"),
                byListItem("bl-w5", "撰寫發版紀錄", "work"),
                byListItem("bl-p1", "訂高鐵票回台中", "personal", priority: .medium, time: "14:00"),
                byListItem("bl-p2", "預約牙醫洗牙", "personal"),
                byListItem("bl-p3", "寄生日卡片給媽媽", "personal", priority: .low),
                byListItem("bl-he1", "傍晚慢跑五公里", "health", priority: .low, time: "17:30"),
                byListItem("bl-he2", "補充維他命 D", "health"),
                byListItem("bl-h1", "買鮮奶與雞蛋", "home"),
                byListItem("bl-h2", "更換濾水器濾芯", "home"),
            ],
            completedItems: [
                byListItem("bl-w-done", "晨間站會同步", "work", time: "09:30", completed: true),
                byListItem("bl-p-done", "取包裹", "personal", completed: true),
                byListItem("bl-he-done", "晨間伸展 15 分鐘", "health", time: "07:30", completed: true),
                byListItem("bl-h-done", "整理回收垃圾", "home", completed: true),
            ]
        )
        let fourListData = WidgetTodayByListData.build(todayData: fourListTodayData, projects: Array(byListProjects.prefix(4)))
        XCTAssertEqual(fourListData.groups.map(\.projectId), ["work", "personal", "health", "home"])
        XCTAssertEqual(fourListData.totalCount, 14)
        XCTAssertEqual(fourListData.groups[0].items.count, 6)
        XCTAssertEqual(fourListData.groups[0].completedItems.count, 1)
        XCTAssertTrue(fourListData.groups[0].items[0].isOverdue)

        // Compact Today fixture with active + completed-today rows so Small, Medium, and Large all show strikethrough rows.
        let todayWithCompletedData = WidgetTodayData(
            today: byListToday,
            overdueItems: [],
            todayItems: [
                byListItem("tc-1", "準備週一產品會議簡報", "work", priority: .high, time: "18:00"),
                byListItem("tc-2", "去全聯買菜", "home", priority: .medium),
            ],
            completedItems: [
                byListItem("tc-d1", "預約牙醫洗牙", "personal", time: "10:00", completed: true),
                byListItem("tc-d2", "晨間伸展 15 分鐘", "health", completed: true),
            ]
        )
        XCTAssertEqual(todayWithCompletedData.totalCount, 2)
        XCTAssertEqual(todayWithCompletedData.accessorySummary.remainingCount, 2)
        let todayCompletedOnlyData = WidgetTodayData(
            today: byListToday,
            overdueItems: [],
            todayItems: [],
            completedItems: todayWithCompletedData.completedItems
        )
        XCTAssertEqual(todayCompletedOnlyData.totalCount, 0)
        XCTAssertEqual(todayCompletedOnlyData.accessorySummary.remainingCount, 0)

        let sixListTodayData = WidgetTodayData(
            today: byListToday,
            overdueItems: fourListTodayData.overdueItems,
            todayItems: fourListTodayData.todayItems + [
                byListItem("bl-f1", "核對信用卡帳單", "finance", priority: .medium),
                byListItem("bl-f2", "轉帳房租", "finance"),
                byListItem("bl-s1", "閱讀 Swift Concurrency", "study", time: "21:00"),
                byListItem("bl-s2", "英文口說練習 20 分鐘", "study"),
            ]
        )
        let sixListData = WidgetTodayByListData.build(todayData: sixListTodayData, projects: byListProjects)
        XCTAssertEqual(sixListData.groups.count, 6)
        let emptyByListData = WidgetTodayByListData(today: byListToday, groups: [])

        // Verify TodayMediumWidgetMetrics across compact iPad mini (253x117), iPad (305.5x141),
        // compact iPhone (321x148), and standard iPhone (338x158 / 346x162): never overflows height.
        for (size, expectedRows) in [
            (CGSize(width: 253, height: 117), 3),
            (CGSize(width: 305.5, height: 141), 3),
            (CGSize(width: 321, height: 148), 3),
            (CGSize(width: 338, height: 158), 4),
            (CGSize(width: 346, height: 162), 4),
        ] {
            let m = TodayMediumWidgetMetrics.resolve(containerSize: size)
            XCTAssertEqual(m.maxVisibleRows, expectedRows, "Expected \(expectedRows) rows at \(size)")
            XCTAssertLessThanOrEqual(m.contentHeight, m.availableHeight + 0.01, "Medium overflow at \(size)")
        }

        // Verify TodayByListWidgetMetrics across iPhone, iPad mini, and XL canvases.
        let blMedMetrics = TodayByListWidgetMetrics.resolve(containerSize: CGSize(width: 346, height: 162), family: .systemMedium, groupCount: 4)
        XCTAssertEqual(blMedMetrics.columns, 2)
        XCTAssertEqual(blMedMetrics.gridRows, 1)
        XCTAssertGreaterThanOrEqual(blMedMetrics.maxTaskRowsPerCell, 3)

        let blLargeMetrics = TodayByListWidgetMetrics.resolve(containerSize: CGSize(width: 346, height: 364), family: .systemLarge, groupCount: 4)
        XCTAssertEqual(blLargeMetrics.columns, 2)
        XCTAssertEqual(blLargeMetrics.gridRows, 2)
        XCTAssertGreaterThanOrEqual(blLargeMetrics.maxTaskRowsPerCell, 5)
        let large6Layout = blLargeMetrics.cellLayout(activeCount: 6, completedCount: 0)
        XCTAssertEqual(large6Layout.visibleActive, 5)
        XCTAssertEqual(large6Layout.overflowCount, 1)
        XCTAssertTrue(large6Layout.overflowInFooter)
        // Completed rows are cut first on overflow and never count toward the "+N" badge.
        let large6Plus2Done = blLargeMetrics.cellLayout(activeCount: 6, completedCount: 2)
        XCTAssertEqual(large6Plus2Done.visibleActive, 5)
        XCTAssertEqual(large6Plus2Done.visibleCompleted, 0)
        XCTAssertEqual(large6Plus2Done.overflowCount, 1)
        XCTAssertTrue(large6Plus2Done.overflowInFooter)
        let large3Plus4Done = blLargeMetrics.cellLayout(activeCount: 3, completedCount: 4)
        XCTAssertEqual(large3Plus4Done.visibleActive, 3)
        XCTAssertEqual(large3Plus4Done.visibleCompleted, blLargeMetrics.maxTaskRowsPerCell - 3)
        XCTAssertEqual(large3Plus4Done.overflowCount, 0)
        XCTAssertFalse(large3Plus4Done.overflowInFooter)
        let large0Plus2Done = blLargeMetrics.cellLayout(activeCount: 0, completedCount: 2)
        XCTAssertEqual(large0Plus2Done.visibleActive, 0)
        XCTAssertEqual(large0Plus2Done.visibleCompleted, 2)
        XCTAssertEqual(large0Plus2Done.overflowCount, 0)
        let usedLargeOverflowHeight = CGFloat(large6Layout.visibleActive) * blLargeMetrics.rowHeight
            + CGFloat(large6Layout.visibleActive) * blLargeMetrics.rowGap
            + blLargeMetrics.overflowRowHeight
        XCTAssertLessThanOrEqual(usedLargeOverflowHeight, blLargeMetrics.rowsAreaHeight + 0.01)

        let blXL6Metrics = TodayByListWidgetMetrics.resolve(containerSize: CGSize(width: 715, height: 364), family: .systemExtraLarge, groupCount: 6)
        XCTAssertEqual(blXL6Metrics.columns, 3)
        XCTAssertEqual(blXL6Metrics.gridRows, 2)
        XCTAssertEqual(blXL6Metrics.cellLayout(activeCount: 6, completedCount: 0).visibleActive, 5)

        // Completed-only lists do not count toward grid size (WidgetTodayByListData.layoutGroupCount):
        // one cell keeps all 8 active rows on a 346x364 large widget, two cells would cut them to 5.
        let largeOne = TodayByListWidgetMetrics.resolve(containerSize: CGSize(width: 346, height: 364), family: .systemLarge, groupCount: 1)
        XCTAssertEqual(largeOne.cellLayout(activeCount: 8, completedCount: 0).visibleActive, 8)
        let largeTwo = TodayByListWidgetMetrics.resolve(containerSize: CGSize(width: 346, height: 364), family: .systemLarge, groupCount: 2)
        XCTAssertEqual(largeTwo.cellLayout(activeCount: 8, completedCount: 0).visibleActive, 5)

        // Large Today widget fits its rows to the real height (253x253 iPad mini: 3 active + 4 completed).
        for (height, overdue, today, completed) in [
            (CGFloat(227), 0, 3, 4), (227, 1, 5, 2), (227, 0, 9, 3), (338, 0, 3, 4), (338, 2, 6, 5),
        ] {
            let fit = TodayLargeWidgetMetrics.layout(availableHeight: height, overdue: overdue, today: today, completed: completed)
            let footer = fit.overdue + fit.today < overdue + today
            XCTAssertLessThanOrEqual(
                TodayLargeWidgetMetrics.contentHeight(overdue: fit.overdue, today: fit.today, completed: fit.completed, footer: footer),
                height, "Large overflow at height \(height) for \(overdue)/\(today)/\(completed)"
            )
        }
        let miniFit = TodayLargeWidgetMetrics.layout(availableHeight: 227, overdue: 0, today: 3, completed: 4)
        XCTAssertEqual(miniFit.today, 3, "Active rows stay visible on iPad mini")
        XCTAssertLessThan(miniFit.completed, 4, "Completed rows are trimmed to the remaining height")

        let outDir = ProcessInfo.processInfo.environment["DAYDO_WIDGET_SHOTS"]
        if let outDir {
            try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        }

        // iPad mini landscape widget sizes in pt:
        // small 117x117, medium 253x117, large 253x253, extra large 527x253.
        let specs: [(String, WidgetFamily, CGSize, AnyView)] = [
            ("today-small", .systemSmall, CGSize(width: 162, height: 162), AnyView(TodayWidgetView(data: todayData, family: .systemSmall, accent: accent))),
            ("list-small", .systemSmall, CGSize(width: 162, height: 162), listView(.systemSmall)),
            ("list-medium", .systemMedium, CGSize(width: 346, height: 162), listView(.systemMedium)),
            ("list-large", .systemLarge, CGSize(width: 346, height: 364), listView(.systemLarge)),
            ("list-medium-viewer", .systemMedium, CGSize(width: 346, height: 162), listView(.systemMedium, canCompose: false)),
            ("list-large-next7", .systemLarge, CGSize(width: 346, height: 364), AnyView(TodayWidgetView(data: next7Data, family: .systemLarge, accent: accent, title: "最近7天"))),
            ("today-medium", .systemMedium, CGSize(width: 346, height: 162), AnyView(TodayWidgetView(data: todayData, family: .systemMedium, accent: accent))),
            ("today-medium-iphone-148", .systemMedium, CGSize(width: 321, height: 148), AnyView(TodayWidgetView(data: todayData, family: .systemMedium, accent: accent))),
            ("today-medium-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(TodayWidgetView(data: todayData, family: .systemMedium, accent: accent))),
            ("today-large", .systemLarge, CGSize(width: 346, height: 364), AnyView(TodayWidgetView(data: todayData, family: .systemLarge, accent: accent))),
            ("today-small-completed", .systemSmall, CGSize(width: 162, height: 162), AnyView(TodayWidgetView(data: todayWithCompletedData, family: .systemSmall, accent: accent))),
            ("today-medium-completed", .systemMedium, CGSize(width: 346, height: 162), AnyView(TodayWidgetView(data: todayWithCompletedData, family: .systemMedium, accent: accent))),
            ("today-large-completed", .systemLarge, CGSize(width: 346, height: 364), AnyView(TodayWidgetView(data: todayWithCompletedData, family: .systemLarge, accent: accent))),
            ("today-medium-completed-only", .systemMedium, CGSize(width: 346, height: 162), AnyView(TodayWidgetView(data: todayCompletedOnlyData, family: .systemMedium, accent: accent))),
            ("today-by-list-medium", .systemMedium, CGSize(width: 346, height: 162), AnyView(TodayByListWidgetView(data: fourListData, family: .systemMedium, accent: accent))),
            ("today-by-list-medium-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(TodayByListWidgetView(data: fourListData, family: .systemMedium, accent: accent))),
            ("today-by-list-large", .systemLarge, CGSize(width: 346, height: 364), AnyView(TodayByListWidgetView(data: fourListData, family: .systemLarge, accent: accent))),
            ("today-by-list-large-ipadmini", .systemLarge, CGSize(width: 253, height: 253), AnyView(TodayByListWidgetView(data: fourListData, family: .systemLarge, accent: accent))),
            ("today-by-list-xl", .systemExtraLarge, CGSize(width: 715, height: 364), AnyView(TodayByListWidgetView(data: fourListData, family: .systemExtraLarge, accent: accent))),
            ("today-by-list-xl-6lists", .systemExtraLarge, CGSize(width: 715, height: 364), AnyView(TodayByListWidgetView(data: sixListData, family: .systemExtraLarge, accent: accent))),
            ("today-by-list-xl-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(TodayByListWidgetView(data: fourListData, family: .systemExtraLarge, accent: accent))),
            ("today-by-list-empty", .systemLarge, CGSize(width: 346, height: 364), AnyView(TodayByListWidgetView(data: emptyByListData, family: .systemLarge, accent: accent))),
            ("next-small", .systemSmall, CGSize(width: 162, height: 162), AnyView(NextWidgetView(data: nextData, family: .systemSmall, accent: accent))),
            ("next-medium", .systemMedium, CGSize(width: 346, height: 162), AnyView(NextWidgetView(data: nextData, family: .systemMedium, accent: accent))),
            ("next-large", .systemLarge, CGSize(width: 346, height: 364), AnyView(NextWidgetView(data: nextData, family: .systemLarge, accent: accent))),
            ("calendar-small", .systemSmall, CGSize(width: 162, height: 162), AnyView(CalendarWidgetView(data: calData, family: .systemSmall, accent: accent))),
            ("calendar-medium", .systemMedium, CGSize(width: 346, height: 162), AnyView(CalendarWidgetView(data: calData, family: .systemMedium, accent: accent))),
            ("calendar-large", .systemLarge, CGSize(width: 346, height: 364), AnyView(CalendarWidgetView(data: calData, family: .systemLarge, accent: accent))),
            ("calendar-xl", .systemExtraLarge, CGSize(width: 715, height: 364), AnyView(CalendarWidgetView(data: calData, family: .systemExtraLarge, accent: accent))),
            ("calendar-large-ipadmini", .systemLarge, CGSize(width: 253, height: 253), AnyView(CalendarWidgetView(data: month5DenseData, family: .systemLarge, accent: accent))),
            ("calendar-xl-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(CalendarWidgetView(data: month5DenseData, family: .systemExtraLarge, accent: accent))),
            ("calendar-large-6week-ipadmini", .systemLarge, CGSize(width: 253, height: 253), AnyView(CalendarWidgetView(data: month6DenseData, family: .systemLarge, accent: accent))),
            ("calendar-xl-6week-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(CalendarWidgetView(data: month6DenseData, family: .systemExtraLarge, accent: accent))),
            ("calendar-large-iphone", .systemLarge, CGSize(width: 338, height: 354), AnyView(CalendarWidgetView(data: month5DenseData, family: .systemLarge, accent: accent))),
            ("calendar-large-6week-iphone", .systemLarge, CGSize(width: 338, height: 354), AnyView(CalendarWidgetView(data: month6DenseData, family: .systemLarge, accent: accent))),
            ("month-agenda-medium-busy-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(MonthAgendaWidgetView(data: busyMediumTodayData, accent: accent))),
            ("month-agenda-medium-empty-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(MonthAgendaWidgetView(data: emptyMediumTodayData, accent: accent))),
            ("month-agenda-medium-6week-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(MonthAgendaWidgetView(data: month6DenseData, accent: accent))),
            ("month-agenda-medium-busy-iphone", .systemMedium, CGSize(width: 338, height: 158), AnyView(MonthAgendaWidgetView(data: busyMediumTodayData, accent: accent))),
            ("month-agenda-medium-6week-busy-ipad-305x141", .systemMedium, CGSize(width: 305.5, height: 141), AnyView(MonthAgendaWidgetView(data: month6DenseData, accent: accent))),
            ("month-agenda-medium-6week-busy-iphone-321x148", .systemMedium, CGSize(width: 321, height: 148), AnyView(MonthAgendaWidgetView(data: month6DenseData, accent: accent))),
            ("month-agenda-medium-6week-busy-iphone", .systemMedium, CGSize(width: 338, height: 158), AnyView(MonthAgendaWidgetView(data: month6DenseData, accent: accent))),
            ("month-agenda-medium-busy-blue-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(MonthAgendaWidgetView(data: busyMediumTodayData, accent: WidgetAccent(hex: "#4772FA")))),
            ("month-agenda-medium-busy-purple-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(MonthAgendaWidgetView(data: busyMediumTodayData, accent: WidgetAccent(hex: "#8B6CE8")))),
            ("month-agenda-medium-empty-iphone", .systemMedium, CGSize(width: 338, height: 158), AnyView(MonthAgendaWidgetView(data: emptyMediumTodayData, accent: accent))),
            ("week-medium", .systemMedium, CGSize(width: 346, height: 162), AnyView(WeekWidgetView(data: calData, family: .systemMedium, accent: accent))),
            ("week-large", .systemLarge, CGSize(width: 346, height: 364), AnyView(WeekWidgetView(data: calData, family: .systemLarge, accent: accent))),
            ("week-medium-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(WeekWidgetView(data: calData, family: .systemMedium, accent: accent))),
            ("week-large-ipadmini", .systemLarge, CGSize(width: 253, height: 253), AnyView(WeekWidgetView(data: calData, family: .systemLarge, accent: accent))),
            ("week-xl-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(WeekWidgetView(data: calData, family: .systemExtraLarge, accent: accent))),
            ("week-xl-bold-dense-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(WeekWidgetView(data: denseCalData, family: .systemExtraLarge, accent: accent).environment(\.legibilityWeight, .bold))),
            ("week-medium-midweek-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(WeekWidgetView(data: midWeekCalData, family: .systemMedium, accent: accent))),
            ("week-large-midweek-ipadmini", .systemLarge, CGSize(width: 253, height: 253), AnyView(WeekWidgetView(data: midWeekCalData, family: .systemLarge, accent: accent))),
            ("week-xl-midweek-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(WeekWidgetView(data: midWeekCalData, family: .systemExtraLarge, accent: accent))),
            ("week-medium-saturday-ipadmini", .systemMedium, CGSize(width: 253, height: 117), AnyView(WeekWidgetView(data: satCalData, family: .systemMedium, accent: accent))),
            ("week-large-saturday-ipadmini", .systemLarge, CGSize(width: 253, height: 253), AnyView(WeekWidgetView(data: satCalData, family: .systemLarge, accent: accent))),
            ("week-xl-saturday-ipadmini", .systemExtraLarge, CGSize(width: 527, height: 253), AnyView(WeekWidgetView(data: satCalData, family: .systemExtraLarge, accent: accent))),
        ]
        _ = projectsById

        // Verify 6-week month rendering at actual iPhone systemLarge size too.
        let sixWeekCal = WidgetCalendarData.build(tasks: [], projectsById: [:], today: LocalDay(year: 2026, month: 8, day: 15))
        XCTAssertEqual(sixWeekCal.monthLayout.weeks.count, 6)
        let sixWeekRenderer = ImageRenderer(
            content: CalendarWidgetView(data: sixWeekCal, family: .systemLarge, accent: accent)
                .frame(width: 346, height: 364)
                .background(WidgetPalette.background)
                .environment(\.colorScheme, .dark)
        )
        sixWeekRenderer.scale = 2.0
        XCTAssertNotNil(sixWeekRenderer.uiImage)

        for (name, family, size, content) in specs {
            let radius: CGFloat = family == .systemLarge ? 24 : 22
            for (schemeName, scheme) in [("dark", ColorScheme.dark), ("light", ColorScheme.light)] {
                let framed = content
                    .frame(width: size.width, height: size.height)
                    .background(WidgetPalette.background)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(WidgetPalette.border, lineWidth: 1)
                    )
                    .environment(\.colorScheme, scheme)

                let renderer = ImageRenderer(content: framed)
                renderer.scale = 2.0
                let image = renderer.uiImage
                XCTAssertNotNil(image, "Expected rendered \(schemeName) image for \(name)")
                if let image, let outDir {
                    let data = try XCTUnwrap(image.pngData())
                    let prefix = schemeName == "dark" ? "" : "\(schemeName)-"
                    let fileURL = URL(fileURLWithPath: outDir).appendingPathComponent("\(prefix)\(name).png")
                    try data.write(to: fileURL)
                }
            }
        }

        // Quick Capture widget (uses accent-tinted QuickCaptureBackground on iPhone, iPad mini, and alternate accents).
        let captureSpecs: [(String, CGSize, WidgetAccent)] = [
            ("quick-capture-small", CGSize(width: 162, height: 162), accent),
            ("quick-capture-small-ipadmini", CGSize(width: 117, height: 117), accent),
            ("quick-capture-small-blue", CGSize(width: 162, height: 162), WidgetAccent(hex: "#4772FA")),
            ("quick-capture-small-purple", CGSize(width: 162, height: 162), WidgetAccent(hex: "#8B6CE8")),
        ]
        for (name, size, captureAccent) in captureSpecs {
            for (schemeName, scheme) in [("dark", ColorScheme.dark), ("light", ColorScheme.light)] {
                let framed = QuickCaptureWidgetView(accent: captureAccent)
                    .frame(width: size.width, height: size.height)
                    .background(QuickCaptureBackground(accent: captureAccent))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(WidgetPalette.border, lineWidth: 1)
                    )
                    .environment(\.colorScheme, scheme)

                let renderer = ImageRenderer(content: framed)
                renderer.scale = 2.0
                let image = renderer.uiImage
                XCTAssertNotNil(image, "Expected rendered \(schemeName) image for \(name)")
                if let image, let outDir {
                    let data = try XCTUnwrap(image.pngData())
                    let prefix = schemeName == "dark" ? "" : "\(schemeName)-"
                    let fileURL = URL(fileURLWithPath: outDir).appendingPathComponent("\(prefix)\(name).png")
                    try data.write(to: fileURL)
                }
            }
        }

#if os(iOS) && !targetEnvironment(macCatalyst)
        // Lock Screen accessory widget layouts rendered over a dark wallpaper-like backdrop.
        let emptyTodayData = WidgetTodayData(today: today, overdueItems: [], todayItems: [])
        let ongoingNow = LocalDay(year: 2026, month: 11, day: 15).date(minute: 18 * 60 + 10, in: zone)
        let ongoingNextData = WidgetNextData.build(
            tasks: [
                denseTask("on-1", "準備週一產品會議簡報", "w", today, 18 * 60, 18 * 60 + 30),
            ],
            projectsById: denseProjects,
            now: ongoingNow,
            timeZone: zone
        )
        let overnightNow = LocalDay(year: 2026, month: 11, day: 16).date(minute: 2 * 60, in: zone)
        let overnightNextData = WidgetNextData.build(
            tasks: [
                denseTask("ov-1", "夜班值勤與系統巡檢", "w", today, 23 * 60, 7 * 60),
            ],
            projectsById: denseProjects,
            now: overnightNow,
            timeZone: zone
        )
        let emptyNextData = WidgetNextData.build(tasks: [], projectsById: [:], now: now, timeZone: zone)

        let accessorySpecs: [(String, CGSize, Bool, AnyView)] = [
            ("today-accessory-circular", CGSize(width: 56, height: 56), true, AnyView(TodayWidgetView(data: todayData, family: .accessoryCircular, accent: accent))),
            ("today-accessory-circular-empty", CGSize(width: 56, height: 56), true, AnyView(TodayWidgetView(data: emptyTodayData, family: .accessoryCircular, accent: accent))),
            ("today-accessory-rectangular", CGSize(width: 172, height: 76), false, AnyView(TodayWidgetView(data: todayData, family: .accessoryRectangular, accent: accent))),
            ("today-accessory-rectangular-empty", CGSize(width: 172, height: 76), false, AnyView(TodayWidgetView(data: emptyTodayData, family: .accessoryRectangular, accent: accent))),
            ("today-accessory-inline", CGSize(width: 240, height: 28), false, AnyView(TodayWidgetView(data: todayData, family: .accessoryInline, accent: accent))),
            ("next-accessory-rectangular", CGSize(width: 172, height: 76), false, AnyView(NextWidgetView(data: nextData, family: .accessoryRectangular, accent: accent))),
            ("next-accessory-rectangular-ongoing", CGSize(width: 172, height: 76), false, AnyView(NextWidgetView(data: ongoingNextData, family: .accessoryRectangular, accent: accent))),
            ("next-accessory-rectangular-overnight", CGSize(width: 172, height: 76), false, AnyView(NextWidgetView(data: overnightNextData, family: .accessoryRectangular, accent: accent))),
            ("next-accessory-rectangular-empty", CGSize(width: 172, height: 76), false, AnyView(NextWidgetView(data: emptyNextData, family: .accessoryRectangular, accent: accent))),
            ("next-accessory-inline", CGSize(width: 240, height: 28), false, AnyView(NextWidgetView(data: nextData, family: .accessoryInline, accent: accent))),
            ("next-accessory-inline-empty", CGSize(width: 240, height: 28), false, AnyView(NextWidgetView(data: emptyNextData, family: .accessoryInline, accent: accent))),
        ]

        let lockBackdrop = Color(red: 0.11, green: 0.13, blue: 0.17)
        for (name, size, isCircular, content) in accessorySpecs {
            let framed = content
                .padding(isCircular ? 0 : 8)
                .frame(width: size.width + (isCircular ? 16 : 16), height: size.height + (isCircular ? 16 : 16))
                .background(lockBackdrop)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .environment(\.colorScheme, .dark)

            let renderer = ImageRenderer(content: framed)
            renderer.scale = 2.0
            let image = renderer.uiImage
            XCTAssertNotNil(image, "Expected rendered lock-screen image for \(name)")
            if let image, let outDir {
                let data = try XCTUnwrap(image.pngData())
                let fileURL = URL(fileURLWithPath: outDir).appendingPathComponent("\(name).png")
                try data.write(to: fileURL)
            }
        }
#endif
    }

    func testWidgetPaletteDarkTokensMatchOriginalHexAndLightDiffers() throws {
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)

        func hex(_ color: Color, traits: UITraitCollection) -> String {
            let resolved = UIColor(color).resolvedColor(with: traits)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a))
            return String(
                format: "#%02X%02X%02X",
                Int((r * 255).rounded()),
                Int((g * 255).rounded()),
                Int((b * 255).rounded())
            )
        }

        let pairs: [(String, Color, String, String)] = [
            ("background", WidgetPalette.background, "#1A1B1D", "#FFFFFF"),
            ("cellBackground", WidgetPalette.cellBackground, "#222427", "#F5F6F7"),
            ("border", WidgetPalette.border, "#26282A", "#E3E5E7"),
            ("divider", WidgetPalette.divider, "#26282A", "#E7E9EB"),
            ("dividerSoft", WidgetPalette.dividerSoft, "#2A2C2E", "#E7E9EB"),
            ("text", WidgetPalette.text, "#F1F3F2", "#111314"),
            ("textSecondary", WidgetPalette.textSecondary, "#9BA3A0", "#5F6764"),
            ("textTertiary", WidgetPalette.textTertiary, "#8A928F", "#646C69"),
            ("textMuted", WidgetPalette.textMuted, "#737B78", "#68706D"),
            ("textSection", WidgetPalette.textSection, "#C9CFCC", "#3A403E"),
            ("textDay", WidgetPalette.textDay, "#E6E9E8", "#1D201F"),
            ("doneBackground", WidgetPalette.doneBackground, "#26282A", "#ECEDEF"),
            ("doneText", WidgetPalette.doneText, "#7A827F", "#7C8481"),
            ("overdue", WidgetPalette.overdue, "#FF7A70", "#D9383E"),
            ("priority.high", WidgetPalette.priority(.high), "#F2555A", "#E03E43"),
            ("priority.medium", WidgetPalette.priority(.medium), "#F7B500", "#C98F00"),
            ("priority.low", WidgetPalette.priority(.low), "#4E8BF7", "#3270DF"),
            ("priority.none", WidgetPalette.priority(.none), "#7C8582", "#8A928F"),
        ]

        for (name, color, darkHex, lightHex) in pairs {
            XCTAssertEqual(hex(color, traits: darkTraits), darkHex, "Dark mismatch for \(name)")
            XCTAssertEqual(hex(color, traits: lightTraits), lightHex, "Light mismatch for \(name)")
        }

        let accent = WidgetAccent(hex: "#FF8A1E")
        XCTAssertEqual(hex(accent.text, traits: darkTraits), "#FF9635")
        XCTAssertEqual(hex(accent.text, traits: lightTraits), "#B36115")

        XCTAssertNotEqual(
            hex(WidgetPalette.tintedListText("#4AA8E8"), traits: darkTraits),
            hex(WidgetPalette.tintedListText("#4AA8E8"), traits: lightTraits)
        )
        XCTAssertNotEqual(
            hex(WidgetPalette.listHeaderText("#4AA8E8"), traits: darkTraits),
            hex(WidgetPalette.listHeaderText("#4AA8E8"), traits: lightTraits)
        )
        XCTAssertEqual(
            hex(WidgetPalette.listHeaderText(nil), traits: darkTraits),
            hex(WidgetPalette.textSection, traits: darkTraits)
        )

        // Event bar fills: opaque, title >= 7:1 and secondary >= 4.5:1 across all list colors and extreme RGBs.
        func contrastRatio(_ a: Color, _ b: Color, traits: UITraitCollection) -> Double {
            func rgb(_ color: Color) -> SRGBColor {
                let resolved = UIColor(color).resolvedColor(with: traits)
                var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0, al: CGFloat = 0
                XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &bl, alpha: &al))
                XCTAssertEqual(al, 1, accuracy: 0.01)
                return SRGBColor(r: Double(r), g: Double(g), b: Double(bl), a: Double(al))
            }
            return rgb(a).contrastRatio(with: rgb(b))
        }

        let probeHexes: [String?] = Palette.listColors.map(\.1) + [
            nil, "", "#FFFFFF", "#FFFF00", "#00FF00", "#00FFFF", "#FF00FF", "#FF0000", "#0000FF", "#000000",
        ]
        for probe in probeHexes {
            let fill = WidgetPalette.eventBarFill(probe, completed: false)
            let text = WidgetPalette.eventBarText(probe, completed: false)
            let secondary = WidgetPalette.eventBarSecondaryText(probe, completed: false)
            XCTAssertGreaterThanOrEqual(contrastRatio(fill, text, traits: darkTraits), 7.0, "Dark title contrast for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(fill, text, traits: lightTraits), 7.0, "Light title contrast for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(fill, secondary, traits: darkTraits), 4.5, "Dark secondary contrast for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(fill, secondary, traits: lightTraits), 4.5, "Light secondary contrast for \(probe ?? "nil")")

            // 月曆＋今天 draws completed rows without a fill, straight on the widget background.
            XCTAssertGreaterThanOrEqual(contrastRatio(WidgetPalette.background, WidgetPalette.eventBarText(probe, completed: true), traits: darkTraits), 4.5, "Dark completed text on widget background for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(WidgetPalette.background, WidgetPalette.eventBarText(probe, completed: true), traits: lightTraits), 4.5, "Light completed text on widget background for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(WidgetPalette.background, WidgetPalette.eventBarSecondaryText(probe, completed: true), traits: darkTraits), 4.5, "Dark completed time on widget background for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(WidgetPalette.background, WidgetPalette.eventBarSecondaryText(probe, completed: true), traits: lightTraits), 4.5, "Light completed time on widget background for \(probe ?? "nil")")

            let doneFill = WidgetPalette.eventBarFill(probe, completed: true)
            let doneText = WidgetPalette.eventBarText(probe, completed: true)
            let doneSecondary = WidgetPalette.eventBarSecondaryText(probe, completed: true)
            XCTAssertGreaterThanOrEqual(contrastRatio(doneFill, doneText, traits: darkTraits), 4.5, "Dark completed title contrast for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(doneFill, doneText, traits: lightTraits), 4.5, "Light completed title contrast for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(doneFill, doneSecondary, traits: darkTraits), 4.5, "Dark completed secondary contrast for \(probe ?? "nil")")
            XCTAssertGreaterThanOrEqual(contrastRatio(doneFill, doneSecondary, traits: lightTraits), 4.5, "Light completed secondary contrast for \(probe ?? "nil")")
        }
        // Today pill and app accent buttons: text on every built-in accent reaches 4.5:1 in light and dark.
        for accentHex in Palette.accentOptions {
            let accent = WidgetAccent(hex: accentHex)
            let appAccent = AccentTheme(hex: accentHex)
            for (name, traits) in [("dark", darkTraits), ("light", lightTraits)] {
                XCTAssertGreaterThanOrEqual(contrastRatio(accent.color, accent.onAccent, traits: traits), 4.5, "\(name) on-accent contrast for \(accentHex)")
                XCTAssertGreaterThanOrEqual(contrastRatio(appAccent.color, appAccent.onAccent, traits: traits), 4.5, "\(name) app on-accent contrast for \(accentHex)")
            }
        }
        // 月曆＋今天 empty state.
        XCTAssertGreaterThanOrEqual(contrastRatio(WidgetPalette.background, WidgetPalette.textSecondary, traits: darkTraits), 4.5)
        XCTAssertGreaterThanOrEqual(contrastRatio(WidgetPalette.background, WidgetPalette.textSecondary, traits: lightTraits), 4.5)

        XCTAssertEqual(hex(WidgetPalette.eventBarFill("#4FC3A1", completed: true), traits: darkTraits), "#242628")
        XCTAssertEqual(hex(WidgetPalette.eventBarFill("#4FC3A1", completed: true), traits: lightTraits), "#ECEDEF")
        XCTAssertEqual(hex(WidgetPalette.eventBarText("#4FC3A1", completed: true), traits: darkTraits), "#9BA3A0")
        XCTAssertEqual(hex(WidgetPalette.eventBarText("#4FC3A1", completed: true), traits: lightTraits), "#5F6764")
        XCTAssertEqual(hex(WidgetPalette.eventBarSecondaryText("#4FC3A1", completed: false), traits: darkTraits), "#C9CFCC")
        XCTAssertEqual(hex(WidgetPalette.eventBarSecondaryText("#4FC3A1", completed: false), traits: lightTraits), "#4E5653")
        XCTAssertEqual(hex(WidgetPalette.eventBarSecondaryText("#4FC3A1", completed: true), traits: darkTraits), "#9BA3A0")
        XCTAssertEqual(hex(WidgetPalette.eventBarSecondaryText("#4FC3A1", completed: true), traits: lightTraits), "#5F6764")
    }

    func testAccentedModeUsesStableOpacityStepsAndRenders() async throws {
        let steps = Palette.listColors.map { WidgetPalette.accentedStep($0.1) }
        XCTAssertEqual(steps, Palette.listColors.map { WidgetPalette.accentedStep($0.1) })
        XCTAssertGreaterThan(Set(steps).count, 1, "list colors must not collapse to one step")
        XCTAssertTrue(steps.allSatisfy(WidgetPalette.widgetAccentedSteps.contains))

        // widgetRenderingMode can be injected, so the accented branch is rendered here;
        // the real system tint is only visible on a device home screen.
        let bar = VStack {
            Rectangle().widgetBarFill(.stripe, "#4FC3A1").frame(width: 20, height: 20)
            RoundedRectangle(cornerRadius: 4).widgetBarFill(.chip, "#F2555A").frame(width: 20, height: 20)
        }
        .environment(\.widgetRenderingMode, .accented)
        let renderer = ImageRenderer(content: bar)
        XCTAssertNotNil(renderer.cgImage)
    }

    func testWidgetAppearanceModifierForcesLightInsideDarkWindow() async throws {
        let store = try DeviceStore.inMemory()
        try await store.bootstrap()
        let today = store.today
        _ = try await store.api.createTask(CreateTaskInput(
            title: "淺色小工具驗證",
            priority: .high,
            start: today.description,
            allDay: true
        ))
        let data = try await WidgetTodayData.load(from: store.api, today: today)
        let accent = WidgetAccent(hex: "#FF8A1E")

        func cornerPixelHex(appearance: AppAppearance) throws -> String {
            let view = ZStack {
                WidgetPalette.background
                    .widgetAppearance(appearance)
                TodayWidgetView(data: data, family: .systemMedium, accent: accent)
                    .widgetAppearance(appearance)
            }
            .frame(width: 346, height: 162)
            .environment(\.colorScheme, .dark)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 1.0
            let cg = try XCTUnwrap(renderer.cgImage)
            var pixel: [UInt8] = [0, 0, 0, 0]
            let ctx = try XCTUnwrap(CGContext(
                data: &pixel,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.draw(cg, in: CGRect(x: -2, y: -(cg.height - 3), width: cg.width, height: cg.height))
            return String(format: "#%02X%02X%02X", pixel[0], pixel[1], pixel[2])
        }

        // Inside a dark environment, `.light` forces #FFFFFF and `.dark` keeps #1A1B1D.
        XCTAssertEqual(try cornerPixelHex(appearance: .light), "#FFFFFF")
        XCTAssertEqual(try cornerPixelHex(appearance: .dark), "#1A1B1D")
        // `.system` leaves the surrounding dark environment untouched.
        XCTAssertEqual(try cornerPixelHex(appearance: .system), "#1A1B1D")
    }

    func testProjectedRepeatOccurrencesRenderAcrossCalendarAndNextWidgets() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daydo-widget-repeat-shots-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let today = LocalDay(year: 2026, month: 11, day: 15) // Sunday
        let now = today.date(minute: 12 * 60, in: taipei)
        let clock = Clock.fixed(now, timeZone: taipei)

        do {
            let store = try DayDoStorage.openForApp(in: dir, clock: clock)
            try await store.bootstrap()
            let projects = try await store.api.listProjects(includeArchived: false)
            let work = try XCTUnwrap(projects.first { $0.name == "工作" })
            // Stored today at 09:00-09:30 (already ended at 12:00), daily -> projects Mon..Sun in Next & Calendar widgets.
            _ = try await store.api.createTask(CreateTaskInput(
                projectId: work.id,
                title: "每日站會",
                schedule: .timed(today, start: 9 * 60, end: 9 * 60 + 30, timeZone: "Asia/Taipei"),
                repeat: "RRULE:FREQ=DAILY"
            ))
            // Stored earlier in the month, weekly on Sunday -> projects today (11/15), 11/22, 11/29.
            _ = try await store.api.createTask(CreateTaskInput(
                projectId: work.id,
                title: "週日回顧",
                schedule: .timed(LocalDay(year: 2026, month: 11, day: 1), start: 15 * 60, end: 16 * 60, timeZone: "Asia/Taipei"),
                repeat: "RRULE:FREQ=WEEKLY"
            ))
        }

        let readAPI = try DayDoStorage.openReadOnly(in: dir, clock: clock)
        let nextTimeline = try await WidgetNextData.loadTimeline(from: readAPI, now: now, timeZone: taipei)
        let calTimeline = try await WidgetCalendarData.loadTimeline(from: readAPI, now: now, timeZone: taipei)
        let nextData = try XCTUnwrap(nextTimeline.first?.data)
        let calData = try XCTUnwrap(calTimeline.first?.data)

        XCTAssertEqual(nextData.currentOrNext?.task.title, "週日回顧")
        XCTAssertEqual(nextData.currentOrNext?.isProjected, true)
        XCTAssertTrue(nextData.after.contains { $0.task.title == "每日站會" && $0.isProjected })
        XCTAssertTrue(calData.todayEvents.contains { $0.task.title == "週日回顧" && $0.isProjected })
        XCTAssertTrue(calData.todayEvents.contains { $0.task.title == "每日站會" && !$0.isProjected })
        XCTAssertTrue(calData.monthLayout.weeks.flatMap(\.bars).contains { calData.isProjected($0.task) })

        let accent = WidgetAccent(hex: "#FF8A1E")
        let views: [(String, CGSize, AnyView)] = [
            ("repeat-next-medium", CGSize(width: 346, height: 162), AnyView(NextWidgetView(data: nextData, family: .systemMedium, accent: accent))),
            ("repeat-calendar-large", CGSize(width: 346, height: 364), AnyView(CalendarWidgetView(data: calData, family: .systemLarge, accent: accent))),
            ("repeat-week-large", CGSize(width: 346, height: 364), AnyView(WeekWidgetView(data: calData, family: .systemLarge, accent: accent))),
            ("repeat-month-agenda", CGSize(width: 346, height: 162), AnyView(MonthAgendaWidgetView(data: calData, accent: accent))),
        ]
        let outDir = ProcessInfo.processInfo.environment["DAYDO_WIDGET_SHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }
        for (name, size, content) in views {
            for (schemeName, scheme) in [("dark", ColorScheme.dark), ("light", ColorScheme.light)] {
                let framed = content
                    .frame(width: size.width, height: size.height)
                    .background(WidgetPalette.background)
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: framed)
                renderer.scale = 2.0
                let image = try XCTUnwrap(renderer.uiImage, "Failed to render \(name)-\(schemeName)")
                XCTAssertGreaterThan(image.size.width, 0)
                if let outDir, let png = image.pngData() {
                    try png.write(to: outDir.appendingPathComponent("\(name)-\(schemeName).png"))
                }
            }
        }
    }
}
