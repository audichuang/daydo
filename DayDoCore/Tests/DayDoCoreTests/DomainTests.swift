import Foundation
import Testing
@testable import DayDoCore

let taipei = TimeZone(identifier: "Asia/Taipei")!
func day(_ s: String) -> LocalDay { LocalDay(s)! }

@Suite struct SortKeyTests {
    @Test func betweenIsOrdered() {
        var keys: [String] = [SortKey.after(nil)]
        for _ in 0..<50 { keys.append(SortKey.after(keys.last)) }
        for _ in 0..<50 { keys.insert(SortKey.before(keys.first), at: 0) }
        #expect(keys == keys.sorted())
        var a = "a", b = "b"
        for _ in 0..<40 {
            let m = SortKey.between(a, b)
            #expect(a < m && m < b)
            b = m
        }
        a = "a5"; b = "b"
        let m = SortKey.between(a, b)
        #expect(a < m && m < b)
    }
}

@Suite struct ScheduleTests {
    @Test func parsesTickTickStyleISO() throws {
        let s = try #require(try Schedule.fromAPI(start: "2026-11-15T18:00:00+0800", due: "2026-11-15T18:30:00+0800", allDay: nil, timeZone: "Asia/Taipei"))
        #expect(s.startDay == day("2026-11-15"))
        #expect(s.startMinute == 1080)
        #expect(s.durationMinutes == 30)
        #expect(s.apiStart == "2026-11-15T18:00:00+08:00")
        #expect(s.apiDue == "2026-11-15T18:30:00+08:00")
    }

    @Test func convertsOffsetIntoZone() throws {
        let s = try #require(try Schedule.fromAPI(start: "2026-11-15T10:00:00Z", due: nil, allDay: nil, timeZone: "Asia/Taipei"))
        #expect(s.startMinute == 18 * 60)
        #expect(s.endDay == nil)
    }

    @Test func wallClockWithoutOffsetIsFloating() throws {
        let s = try #require(try Schedule.fromAPI(start: "2026-11-15T09:30", due: nil, allDay: nil, timeZone: nil))
        #expect(s.timeZone == nil)
        #expect(s.startMinute == 570)
    }

    @Test func allDayMultiDay() throws {
        let s = try #require(try Schedule.fromAPI(start: "2026-11-13", due: "2026-11-16", allDay: nil, timeZone: nil))
        #expect(s.isAllDay)
        #expect(s.dayPosition(on: day("2026-11-15"))! == (3, 4))
        #expect(s.occurs(on: day("2026-11-16")))
        #expect(!s.occurs(on: day("2026-11-17")))
        #expect(DateText.taskLine(s, today: day("2026-11-15")) == "全天・第 3/4 天")
        #expect(DateText.taskLine(s, today: day("2026-11-10")) == "11 月 13 日 起・4 天")
        #expect(DateText.taskLine(s, on: day("2026-11-13"), today: day("2026-11-10")) == "全天・第 1/4 天")
    }

    @Test func crossMidnightBlock() {
        let s = Schedule.timed(day("2026-11-15"), start: 1410, end: 30)
        #expect(s.endDay == day("2026-11-16"))
        #expect(s.crossesMidnight)
        #expect(s.durationMinutes == 60)
        #expect(DateText.range(s) == "23:30 – 隔日 00:30")
        #expect(s.lastDay == day("2026-11-16"))
        // Ending exactly at midnight stays on the first day.
        let m = Schedule.timed(day("2026-11-15"), start: 1380, end: 0)
        #expect(m.lastDay == day("2026-11-15"))
    }

    @Test func rangeCustomSeparator() {
        let d = day("2026-11-15")
        #expect(DateText.range(.timed(d, start: 600, end: 660)) == "10:00 – 11:00")
        #expect(DateText.range(.timed(d, start: 600, end: 660), separator: "-") == "10:00-11:00")
        #expect(DateText.range(.timed(d, start: 1410, end: 30), separator: "-") == "23:30-隔日 00:30")
        #expect(DateText.range(.timed(d, start: 600, end: nil), separator: "-") == "10:00")
        #expect(DateText.range(.allDay(d), separator: "-") == "全天")
    }

    @Test func rejectsEndBeforeStart() {
        #expect(throws: ScheduleError.endBeforeStart) {
            _ = try Schedule.fromAPI(start: "2026-11-15T18:00", due: "2026-11-15T17:00", allDay: nil, timeZone: nil)
        }
    }

    @Test func taskLines() {
        let today = day("2026-11-15")
        #expect(DateText.taskLine(.timed(today, start: 1080, end: 1110), today: today) == "18:00 – 18:30")
        #expect(DateText.taskLine(.timed(today.adding(days: 1), start: 600, end: 660), today: today) == "明天 10:00 – 11:00")
        #expect(DateText.taskLine(.timed(today.adding(days: -1), start: 1020, end: nil), today: today) == "昨天 17:00")
        #expect(DateText.taskLine(.allDay(today), today: today) == "")
        #expect(DateText.taskLine(.allDay(today), today: today, includeTodayDay: true) == "今天")
        #expect(DateText.taskLine(.timed(today, start: 1080, end: 1110), today: today, includeTodayDay: true) == "今天 18:00 – 18:30")
        #expect(DateText.taskLine(.allDay(today), on: today, today: today) == "全天")
    }

    @Test func agendaLines() {
        func makeTask(status: Int = 0, schedule: Schedule?) -> TodoTask {
            TodoTask(
                id: "t1", projectId: "p1", title: "Test", content: "", priority: .none, status: status,
                schedule: schedule, start: nil, due: nil, allDay: schedule?.isAllDay ?? false, timeZone: nil,
                reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil,
                sortKey: "a0", completedAt: status == 2 ? 1000 : nil, createdAt: 1000, updatedAt: 1000,
                deletedAt: nil, attachments: [], commentCount: 0, sourceRaw: nil, importNote: nil
            )
        }

        let timed = makeTask(schedule: .timed(day("2026-11-13"), start: 11 * 60, end: 12 * 60))
        #expect(DateText.agendaLine(timed) == "11月13日, 11:00 – 12:00")
        #expect(DateText.agendaLine(timed, includeDay: false) == "11:00 – 12:00")

        let pointInTime = makeTask(schedule: .timed(day("2026-11-13"), start: 11 * 60, end: nil))
        #expect(DateText.agendaLine(pointInTime) == "11月13日, 11:00")
        #expect(DateText.agendaLine(pointInTime, includeDay: false) == "11:00")

        let crossMidnight = makeTask(schedule: .timed(day("2026-11-13"), start: 23 * 60 + 30, end: 30))
        #expect(DateText.agendaLine(crossMidnight) == "11月13日, 23:30 – 隔日 00:30")
        #expect(DateText.agendaLine(crossMidnight, includeDay: false) == "23:30 – 隔日 00:30")

        let multiDay = makeTask(schedule: .allDay(day("2026-11-13"), through: day("2026-11-17")))
        #expect(DateText.agendaLine(multiDay) == "11月13日 – 11月17日")
        #expect(DateText.agendaLine(multiDay, includeDay: false) == "11月13日 – 11月17日")

        let singleAllDay = makeTask(schedule: .allDay(day("2026-11-13")))
        #expect(DateText.agendaLine(singleAllDay) == "11月13日")
        #expect(DateText.agendaLine(singleAllDay, includeDay: false) == "全天")

        let completed = makeTask(status: 2, schedule: .timed(day("2026-11-13"), start: 11 * 60, end: 12 * 60))
        #expect(DateText.agendaLine(completed) == "已完成")
        #expect(DateText.agendaLine(completed, includeDay: false) == "已完成")
        #expect(DateText.agendaLine(makeTask(status: 2, schedule: nil)) == "已完成")

        #expect(DateText.agendaLine(makeTask(schedule: nil)) == "")
    }

    @Test func countdownLabels() {
        let today = day("2026-11-18")
        // Future start
        #expect(DateText.countdownLabel(.allDay(today.adding(days: 1)), today: today) == "明天")
        #expect(DateText.countdownLabel(.timed(today.adding(days: 1), start: 540, end: 600), today: today) == "明天")
        #expect(DateText.countdownLabel(.allDay(today.adding(days: 5)), today: today) == "還有 5 天")
        #expect(DateText.countdownLabel(.allDay(today.adding(days: 5), through: today.adding(days: 8)), today: today) == "還有 5 天")

        // Today single-day (all-day & timed)
        #expect(DateText.countdownLabel(.allDay(today), today: today) == "今天")
        #expect(DateText.countdownLabel(.timed(today, start: 60, end: 120), today: today) == "今天")
        #expect(DateText.countdownLabel(.timed(today, start: 1380, end: nil), today: today) == "今天")

        // Cross-midnight timed block (23:00–01:00 next day): not an all-day multi-day trip
        let crossMidnight = Schedule.timed(today, start: 23 * 60, end: 1 * 60)
        #expect(DateText.countdownLabel(crossMidnight, today: today.adding(days: -1)) == "明天")
        #expect(DateText.countdownLabel(crossMidnight, today: today) == "今天")
        #expect(DateText.countdownLabel(crossMidnight, today: today.adding(days: 1)) == "今天")
        #expect(DateText.countdownLabel(crossMidnight, today: today.adding(days: 2)) == nil)

        // Multi-day ongoing (5-day trip: Nov 16 .. Nov 20)
        let trip = Schedule.allDay(day("2026-11-16"), through: day("2026-11-20"))
        #expect(DateText.countdownLabel(trip, today: day("2026-11-16")) == "還剩 5 天")
        #expect(DateText.countdownLabel(trip, today: day("2026-11-18")) == "還剩 3 天")
        #expect(DateText.countdownLabel(trip, today: day("2026-11-19")) == "還剩 2 天")
        #expect(DateText.countdownLabel(trip, today: day("2026-11-20")) == "最後一天")

        // Past
        #expect(DateText.countdownLabel(.allDay(today.adding(days: -1)), today: today) == nil)
        #expect(DateText.countdownLabel(trip, today: day("2026-11-21")) == nil)

        // Task wrapper checks countdown, completion, deletedAt, schedule, and repeating current schedule
        func makeTask(status: Int = 0, schedule: Schedule? = .allDay(today.adding(days: 3)), countdown: Bool = true, deletedAt: EpochMillis? = nil, repeatRule: String? = "RRULE:FREQ=WEEKLY") -> TodoTask {
            TodoTask(
                id: "t1", projectId: "p1", title: "Test", content: "", priority: .none, status: status,
                schedule: schedule, start: nil, due: nil, allDay: schedule?.isAllDay ?? false, timeZone: nil,
                reminders: [], repeat: repeatRule, tags: [], items: [], assigneeId: nil,
                sortKey: "a0", completedAt: status == 2 ? 1000 : nil, createdAt: 1000, updatedAt: 1000,
                deletedAt: deletedAt, attachments: [], commentCount: 0, sourceRaw: nil, importNote: nil,
                countdown: countdown
            )
        }
        #expect(DateText.countdownLabel(for: makeTask(), today: today) == "還有 3 天")
        #expect(DateText.countdownLabel(for: makeTask(countdown: false), today: today) == nil)
        #expect(DateText.countdownLabel(for: makeTask(status: 2), today: today) == nil)
        #expect(DateText.countdownLabel(for: makeTask(deletedAt: 2000), today: today) == nil)
        #expect(DateText.countdownLabel(for: makeTask(schedule: nil), today: today) == nil)
    }
}

@Suite struct ReminderAndRecurrenceTests {
    @Test func triggers() {
        #expect(Reminder(trigger: "TRIGGER:-PT15M")?.offsetSeconds == -900)
        #expect(Reminder(trigger: "TRIGGER:PT0S")?.offsetSeconds == 0)
        #expect(Reminder(trigger: "TRIGGER:-P1D")?.offsetSeconds == -86400)
        #expect(Reminder(trigger: "TRIGGER:P0DT9H0M0S")?.offsetSeconds == 32400)
        #expect(Reminder(trigger: "nonsense") == nil)
        #expect(Reminder(offsetSeconds: -900).trigger == "TRIGGER:-PT15M")
        #expect(Reminder(offsetSeconds: -900).label(allDay: false) == "提前 15 分鐘")
        #expect(Reminder(offsetSeconds: -3600).label(allDay: false) == "提前 1 小時")
        #expect(Reminder(offsetSeconds: 0).label(allDay: false) == "準時")
        #expect(Reminder(offsetSeconds: 32400).label(allDay: true) == "當天 09:00")
    }

    @Test func dstSpringForwardPreservesWallClock() {
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let springForward = day("2026-03-08")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = la

        let nineAM = springForward.date(minute: 9 * 60, in: la)
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: nineAM)
        #expect(comps.year == 2026 && comps.month == 3 && comps.day == 8 && comps.hour == 9 && comps.minute == 0)

        let allDaySched = Schedule(startDay: springForward, timeZone: "America/Los_Angeles")
        let fire = Reminder(offsetSeconds: 9 * 3600).fireDate(for: allDaySched)
        let fireComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        #expect(fireComps.year == 2026 && fireComps.month == 3 && fireComps.day == 8 && fireComps.hour == 9 && fireComps.minute == 0)
    }

    @Test func nextOccurrences() {
        let sun = day("2026-11-15")
        #expect(sun.weekday == 0)
        #expect(Recurrence(rrule: "RRULE:FREQ=DAILY")!.next(after: sun) == day("2026-11-16"))
        let weekdays = Recurrence(rrule: "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR")!
        #expect(weekdays.next(after: day("2026-11-13")) == day("2026-11-16")) // Fri → Mon
        #expect(weekdays.label(anchor: sun) == "平日")
        #expect(Recurrence(rrule: "RRULE:FREQ=MONTHLY;BYMONTHDAY=31")!.next(after: day("2027-01-31")) == day("2027-03-31"))
        #expect(Recurrence(rrule: "RRULE:FREQ=YEARLY")!.next(after: day("2028-02-29")) == day("2032-02-29"))
        #expect(Recurrence(frequency: .weekly, byWeekday: [0]).label(anchor: sun) == "每週日")
    }

    @Test func recurrenceLenientReadVsStrictWrite() {
        // Lenient read keeps accepting legacy rules with unknown parts, ordinal BYDAY, or large INTERVAL.
        let legacyOrdinal = Recurrence(rrule: "RRULE:FREQ=WEEKLY;BYDAY=2TU")
        #expect(legacyOrdinal?.byWeekday == [2])
        #expect(Recurrence(rrule: "RRULE:FREQ=WEEKLY;COUNT=3")?.frequency == .weekly)
        #expect(Recurrence(rrule: "RRULE:FREQ=WEEKLY;WKST=MO;BYSETPOS=1")?.frequency == .weekly)
        #expect(Recurrence(rrule: "RRULE:FREQ=YEARLY;INTERVAL=8000")?.interval == 8000)
        #expect(Recurrence(rrule: "FREQ=DAILY;INTERVAL=99999999999999999999999")?.interval == 1)
        #expect(Recurrence(rrule: "rrule:freq=monthly;interval=0")?.interval == 1)

        // Even lenient read rejects BYMONTHDAY outside 1...31 (would produce invalid LocalDay).
        for bad in [
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=-1",
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=0",
            "FREQ=MONTHLY;BYMONTHDAY=32",
            "RRULE:FREQ=MONTHLY;BYMONTHDAY=1,15",
        ] {
            #expect(Recurrence(rrule: bad) == nil, "lenient should reject \(bad)")
            #expect(Recurrence(writableRRule: bad) == nil, "writable should reject \(bad)")
        }

        // Strict write accepts only FREQ, INTERVAL (1...999), non-ordinal BYDAY, single BYMONTHDAY (1...31), UNTIL.
        #expect(Recurrence(writableRRule: "RRULE:FREQ=DAILY;INTERVAL=999")?.interval == 999)
        #expect(Recurrence(writableRRule: "FREQ=WEEKLY;BYDAY=FR,MO")?.byWeekday == [1, 5])
        #expect(Recurrence(writableRRule: "RRULE:FREQ=MONTHLY;BYMONTHDAY=31")?.byMonthDay == 31)
        #expect(Recurrence(writableRRule: "RRULE:FREQ=DAILY;UNTIL=20261231")?.until == day("2026-12-31"))
        #expect(Recurrence(writableRRule: "RRULE:FREQ=DAILY;UNTIL=20261231T235959Z")?.until == day("2026-12-31"))
        #expect(Recurrence(writableRRule: "RRULE:FREQ=DAILY;UNTIL=20280229")?.until == day("2028-02-29"))

        for bad in [
            "RRULE:FREQ=WEEKLY;BYDAY=2TU",
            "RRULE:FREQ=MONTHLY;BYDAY=-1FR",
            "RRULE:FREQ=WEEKLY;BYDAY=+1MO",
            "RRULE:FREQ=WEEKLY;BYDAY=MO,",
            "RRULE:FREQ=WEEKLY;COUNT=3",
            "RRULE:FREQ=MONTHLY;BYSETPOS=1;BYDAY=MO",
            "RRULE:FREQ=YEARLY;BYMONTH=1",
            "RRULE:FREQ=YEARLY;BYYEARDAY=1",
            "RRULE:FREQ=WEEKLY;WKST=MO",
            "RRULE:FREQ=DAILY;INTERVAL=0",
            "RRULE:FREQ=DAILY;INTERVAL=-1",
            "RRULE:FREQ=DAILY;INTERVAL=1000",
            "RRULE:FREQ=YEARLY;INTERVAL=8000",
            "RRULE:FREQ=WEEKLY;INTERVAL=9223372036854775807",
            "FREQ=DAILY;INTERVAL=99999999999999999999999",
            "RRULE:FREQ=DAILY;INTERVAL=+10000000000000000",
            "RRULE:FREQ=DAILY;UNTIL=20260229",
            "RRULE:FREQ=DAILY;UNTIL=20260230",
            "RRULE:FREQ=DAILY;UNTIL=2026-12-31",
            "RRULE:FREQ=DAILY;UNTIL=20261231T240000Z",
            "RRULE:FREQ=DAILY;UNTIL=20261231T120000",
            "RRULE:FREQ=DAILY;UNTIL=abc",
            "RRULE:FREQ=DAILY;FREQ=WEEKLY",
            "RRULE:FREQ=DAILY;",
            "RRULE:FREQ=HOURLY",
            "RRULE:INTERVAL=2",
        ] {
            #expect(Recurrence(writableRRule: bad) == nil, "writable should reject \(bad)")
        }
    }

    @Test func recurrenceUntilFormattingLabelAndNextOccurrence() {
        let sun = day("2026-11-15")
        let bounded = Recurrence(frequency: .daily, until: day("2026-12-31"))
        #expect(bounded.rrule == "RRULE:FREQ=DAILY;UNTIL=20261231")
        #expect(bounded.label(anchor: sun) == "每天，至 12/31")
        #expect(Recurrence(frequency: .weekly, byWeekday: [1, 2, 3, 4, 5], until: day("2026-03-05")).label(anchor: sun) == "平日，至 3/5")

        // Date-time UNTIL truncates to date and formats back as YYYYMMDD.
        let timed = Recurrence(writableRRule: "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20261231T235959Z")!
        #expect(timed.until == day("2026-12-31"))
        #expect(timed.rrule == "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20261231")

        // Catch-up and UNTIL bounds.
        let daily = Recurrence(frequency: .daily)
        #expect(daily.nextOccurrence(after: day("2026-11-01"), notBefore: day("2026-11-15")) == day("2026-11-15"))
        #expect(daily.nextOccurrence(after: day("2020-01-01"), notBefore: day("2026-11-15")) == day("2020-01-01").adding(days: 1001))

        let untilTomorrow = Recurrence(frequency: .daily, until: day("2026-11-16"))
        #expect(untilTomorrow.nextOccurrence(after: day("2026-11-15"), notBefore: day("2026-11-15")) == day("2026-11-16"))
        #expect(untilTomorrow.nextOccurrence(after: day("2026-11-16"), notBefore: day("2026-11-16")) == nil)

        // Catch-up jumping past UNTIL returns nil (even when years past).
        let untilPast = Recurrence(frequency: .daily, until: day("2026-11-10"))
        #expect(untilPast.nextOccurrence(after: day("2026-11-01"), notBefore: day("2026-11-15")) == nil)
        let untilLongPast = Recurrence(frequency: .daily, until: day("2023-01-01"))
        #expect(untilLongPast.nextOccurrence(after: day("2020-01-01"), notBefore: day("2026-11-15")) == nil)

        // Weekly rule whose next step lands past UNTIL returns nil.
        let weekly = Recurrence(frequency: .weekly, until: day("2026-11-20"))
        #expect(weekly.nextOccurrence(after: day("2026-11-15"), notBefore: day("2026-11-15")) == nil)
    }

    @Test func localDayArithmeticMatchesGregorianCalendar() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let samples = [
            day("1500-02-28"), day("1582-10-04"), day("1582-10-15"),
            day("1599-12-31"), day("1600-01-01"),
            day("1900-02-28"), day("1969-12-31"), day("1970-01-01"),
            day("2000-02-29"), day("2024-02-28"), day("2026-11-15"),
            day("2028-02-29"), day("2100-03-01"),
        ]
        for base in samples {
            let baseDate = cal.date(from: DateComponents(year: base.year, month: base.month, day: base.day))!
            #expect(base.weekday == cal.component(.weekday, from: baseDate) - 1)
            #expect(base.startOfWeek == base.adding(days: -base.weekday))
            #expect(base.daysInMonth == cal.range(of: .day, in: .month, for: baseDate)!.count)
            for delta in [-400, -31, -1, 0, 1, 28, 366, 1000] {
                let targetDate = cal.date(byAdding: .day, value: delta, to: baseDate)!
                let comps = cal.dateComponents([.year, .month, .day], from: targetDate)
                let expected = LocalDay(year: comps.year!, month: comps.month!, day: comps.day!)
                let actual = base.adding(days: delta)
                #expect(actual == expected)
                #expect(base.days(until: actual) == delta)
                #expect(actual.days(until: base) == -delta)
            }
        }
        // Explicitly verify the 1582 Julian-to-Gregorian cutover matches Foundation's Calendar.
        #expect(day("1582-10-04").adding(days: 1) == day("1582-10-15"))
        #expect(day("1582-10-04").days(until: day("1582-10-15")) == 1)
        #expect(day("1582-10-15").adding(days: -1) == day("1582-10-04"))
        #expect(day("1600-01-01").adding(days: -1) == day("1599-12-31"))
        #expect(day("1500-02-01").daysInMonth == 29)
    }
}

@Suite struct LayoutTests {
    func task(_ id: String, _ s: Schedule) -> TodoTask {
        TodoTask(id: id, projectId: "p", title: id, content: "", priority: .none, status: 0, schedule: s, start: nil, due: nil, allDay: s.isAllDay,
                 timeZone: nil, reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil, sortKey: id, completedAt: nil,
                 createdAt: 0, updatedAt: 0, deletedAt: nil, attachments: [], commentCount: 0, sourceRaw: nil, importNote: nil)
    }

    @Test func monthGridIsSundayFirst() {
        let g = MonthLayout.gridDays(for: day("2026-11-01"))
        #expect(g.first == day("2026-11-01"))
        #expect(g.count == 35)
        #expect(g.last == day("2026-12-05"))
    }

    @Test func barsSplitAcrossWeeksAndOverflow() {
        let trip = task("trip", .allDay(day("2026-11-13"), through: day("2026-11-16")))
        var tasks = [trip]
        for i in 0..<4 { tasks.append(task("t\(i)", .timed(day("2026-11-15"), start: 600 + i * 60, end: 630 + i * 60))) }
        let layout = MonthLayout(month: day("2026-11-01"), tasks: tasks)
        let w2 = layout.weeks[1], w3 = layout.weeks[2]
        #expect(w2.bars.first { $0.task.id == "trip" }.map { ($0.startColumn, $0.endColumn, $0.continues) }! == (5, 6, false))
        let cont = w3.bars.first { $0.task.id == "trip" }!
        #expect(cont.continues && cont.startColumn == 0 && cont.endColumn == 1 && cont.lane == 0)
        #expect(w3.bars.filter { $0.startColumn == 0 }.count == 3)
        #expect(w3.overflow[0] == 2)
    }

    @Test func todaySections() {
        let today = day("2026-11-15")
        let tasks = [
            task("over", .timed(today.adding(days: -1), start: 1020, end: nil)),
            task("late", .timed(today, start: 1080, end: 1110)),
            task("allday", .allDay(today)),
            task("tmr", .allDay(today.adding(days: 1))),
        ]
        let s = TaskGrouping.sections(for: .smart(.today), tasks: tasks, completed: [], today: today)
        #expect(s.map(\.id) == ["overdue", "today", "tomorrow"])
        #expect(s[1].tasks.map(\.id) == ["allday", "late"])
    }

    @Test func searchSuggestionsSplitOverdueAndRecent() {
        let today = day("2026-11-15")
        var old = task("old", .allDay(today.adding(days: -3)))
        old.updatedAt = 9
        let newer = task("newer", .allDay(today.adding(days: -1)))
        var touched = task("touched", .allDay(today.adding(days: 2)))
        touched.updatedAt = 5
        var stale = task("stale", .allDay(today))
        stale.updatedAt = 1
        var done = task("done", .allDay(today.adding(days: -2)))
        done.status = 2
        done.updatedAt = 99
        let s = TaskGrouping.searchSuggestions([newer, stale, done, touched, old], today: today, recentLimit: 2)
        // A completed task is never overdue, but counts as recently modified when passed in (「全部」).
        #expect(s.overdue.map(\.id) == ["old", "newer"])
        #expect(s.recent.map(\.id) == ["done", "touched"])
        let activeOnly = TaskGrouping.searchSuggestions([newer, stale, touched, old], today: today, recentLimit: 2)
        #expect(activeOnly.recent.map(\.id) == ["touched", "stale"])
    }

    @Test func undatedTasksFiltersActiveAndSortsByPriorityThenSortKey() {
        let today = day("2026-11-15")
        func make(
            _ id: String,
            schedule: Schedule? = nil,
            priority: Priority = .none,
            sortKey: String = "a",
            status: Int = 0,
            deletedAt: EpochMillis? = nil
        ) -> TodoTask {
            TodoTask(
                id: id, projectId: "p", title: id, content: "", priority: priority, status: status,
                schedule: schedule, start: nil, due: nil, allDay: schedule?.isAllDay ?? false, timeZone: nil,
                reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil, sortKey: sortKey,
                completedAt: status == 2 ? 1000 : nil, createdAt: 0, updatedAt: 0, deletedAt: deletedAt,
                attachments: [], commentCount: 0, sourceRaw: nil, importNote: nil
            )
        }

        let lowB = make("lowB", priority: .low, sortKey: "b")
        let lowA = make("lowA", priority: .low, sortKey: "a")
        let high = make("high", priority: .high, sortKey: "z")
        let none = make("none", priority: .none, sortKey: "0")
        let dated = make("dated", schedule: .allDay(today), priority: .high)
        let completed = make("completed", priority: .high, status: 2)
        let deleted = make("deleted", priority: .high, deletedAt: 1234)

        let result = TaskGrouping.undatedTasks([none, lowB, dated, completed, deleted, lowA, high])
        #expect(result.map(\.id) == ["high", "lowA", "lowB", "none"])
    }

    @Test func sectionKindParsingCoversAllGroupingIdsAndUnknown() throws {
        let today = day("2026-11-15")
        let undated = TodoTask(
            id: "nodate", projectId: "p", title: "nodate", content: "", priority: .none, status: 0,
            schedule: nil, start: nil, due: nil, allDay: false, timeZone: nil,
            reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil, sortKey: "z",
            completedAt: nil, createdAt: 0, updatedAt: 0, deletedAt: nil, attachments: [],
            commentCount: 0, sourceRaw: nil, importNote: nil
        )
        var done = task("done", .allDay(today))
        done.status = 2

        let allTasks = [
            task("over", .allDay(today.adding(days: -1))),
            task("now", .allDay(today)),
            task("tmr", .allDay(today.adding(days: 1))),
            task("later", .allDay(today.adding(days: 3))),
            undated,
        ]
        let allSections = TaskGrouping.sections(for: .smart(.all), tasks: allTasks, completed: [done], today: today)
        #expect(allSections.map(\.id) == ["overdue", "today", "tomorrow", "later", "nodate", "completed"])
        #expect(allSections.map(\.kind) == [.overdue, .today, .tomorrow, .later, .noDate, .completed])
        for sec in allSections {
            #expect(sec.kind.id == sec.id)
        }

        let next7Tasks = [task("over", .allDay(today.adding(days: -1)))] + (0..<7).map { i in
            task("d\(i)", .allDay(today.adding(days: i)))
        }
        let next7Sections = TaskGrouping.sections(for: .smart(.next7), tasks: next7Tasks, completed: [], today: today)
        let expectedNext7Kinds: [TaskSection.Kind] = [.overdue] + (0..<7).map { .day(today.adding(days: $0)) }
        #expect(next7Sections.map(\.kind) == expectedNext7Kinds)
        #expect(next7Sections[1].id == "day:2026-11-15")
        for sec in next7Sections {
            #expect(sec.kind.id == sec.id)
        }

        let trashSections = TaskGrouping.sections(for: .smart(.trash), tasks: [task("del", .allDay(today))], completed: [], today: today)
        #expect(trashSections.map(\.id) == ["trash"])
        #expect(trashSections.map(\.kind) == [.trash])

        #expect(TaskSection.Kind(id: "day:2026-11-15") == .day(day("2026-11-15")))
        #expect(TaskSection.Kind.noDate.id == "nodate")

        for unknown in ["search", "custom", "noDate", "day:", "day:not-a-date", "day:2026-11-15-extra"] {
            let kind = TaskSection.Kind(id: unknown)
            #expect(kind == .other(unknown))
            #expect(kind.id == unknown)
        }

        // JSON wire format keeps `id` as a string and does not encode `kind`.
        let encoded = try DayDoJSON.encoder.encode(allSections[4])
        let json = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(json["id"] as? String == "nodate")
        #expect(json["kind"] == nil)
        let decoded = try DayDoJSON.decoder.decode(TaskSection.self, from: encoded)
        #expect(decoded.id == "nodate")
        #expect(decoded.kind == .noDate)
    }

    @Test func calendarDayTasksClipsCrossMidnightAndPlacesCompletedLast() {
        let d0 = day("2026-11-15")
        let d1 = day("2026-11-16")
        var done = task("done", .allDay(d1))
        done.status = 2
        let tasks = [
            done,
            task("morning", .timed(d1, start: 480, end: 540)),
            task("overnight", .timed(d0, start: 1410, end: 30)),
            task("early", .timed(d0, start: 600, end: 630)),
            task("allday", .allDay(d1)),
        ]
        #expect(TaskGrouping.calendarDayTasks(tasks, on: d0).map(\.id) == ["early", "overnight"])
        // On d1: all-day first, then overnight continuation (00:00), then morning (08:00), then completed.
        #expect(TaskGrouping.calendarDayTasks(tasks, on: d1).map(\.id) == ["allday", "overnight", "morning", "done"])
        #expect(DayLayout.clippedRange(for: tasks[2].schedule!, on: d1)?.start == 0)
    }

    @Test func calendarDayTasksSortsCompletedPartForDay() {
        let d0 = day("2026-11-24")
        let d1 = day("2026-11-25")
        func completed(_ id: String, _ schedule: Schedule) -> TodoTask {
            var t = task(id, schedule)
            t.status = 2
            return t
        }
        let tasks = [
            completed("done-2100", .timed(d1, start: 21 * 60, end: 22 * 60)),
            completed("done-1330", .timed(d1, start: 13 * 60 + 30, end: 14 * 60)),
            completed("done-1000", .timed(d1, start: 10 * 60, end: 11 * 60)),
            completed("done-overnight", .timed(d0, start: 23 * 60, end: 30)),
            completed("done-allday", .allDay(d1)),
            task("active-1500", .timed(d1, start: 15 * 60, end: 16 * 60)),
            task("active-0900", .timed(d1, start: 9 * 60, end: 10 * 60)),
        ]
        #expect(
            TaskGrouping.calendarDayTasks(tasks, on: d1).map(\.id)
                == ["active-0900", "active-1500", "done-allday", "done-overnight", "done-1000", "done-1330", "done-2100"]
        )
    }

    @Test func reorderNeighborsRespectsTieBucketsBoundariesAndClipping() {
        let d0 = day("2026-11-15")
        let d1 = day("2026-11-16")
        func make(
            _ id: String,
            schedule: Schedule?,
            priority: Priority = .none,
            sortKey: String
        ) -> TodoTask {
            TodoTask(
                id: id, projectId: "p", title: id, content: "", priority: priority, status: 0,
                schedule: schedule, start: nil, due: nil, allDay: schedule?.isAllDay ?? false,
                timeZone: nil, reminders: [], repeat: nil, tags: [], items: [], assigneeId: nil,
                sortKey: sortKey, completedAt: nil, createdAt: 0, updatedAt: 0, deletedAt: nil,
                attachments: [], commentCount: 0, sourceRaw: nil, importNote: nil
            )
        }

        // Allowed section kinds.
        #expect(TaskGrouping.allowsManualReorder(.today))
        #expect(TaskGrouping.allowsManualReorder(.tomorrow))
        #expect(TaskGrouping.allowsManualReorder(.day(d0)))
        #expect(TaskGrouping.allowsManualReorder(.noDate))
        #expect(!TaskGrouping.allowsManualReorder(.overdue))
        #expect(!TaskGrouping.allowsManualReorder(.later))
        #expect(!TaskGrouping.allowsManualReorder(.completed))
        #expect(!TaskGrouping.allowsManualReorder(.trash))
        #expect(!TaskGrouping.allowsManualReorder(.other("custom")))

        // Mixed buckets under sortForDay:
        // [0..1] all-day high ("x", "y")
        // [2..4] all-day none ("a", "b", "c")
        // [5..6] 09:00 none ("1", "2")
        // [7]    10:00 none ("0")
        let h1 = make("h1", schedule: .allDay(d0), priority: .high, sortKey: "x")
        let h2 = make("h2", schedule: .allDay(d0), priority: .high, sortKey: "y")
        let n1 = make("n1", schedule: .allDay(d0), priority: .none, sortKey: "a")
        let n2 = make("n2", schedule: .allDay(d0), priority: .none, sortKey: "b")
        let n3 = make("n3", schedule: .allDay(d0), priority: .none, sortKey: "c")
        let t1 = make("t1", schedule: .timed(d0, start: 540, end: 600), priority: .none, sortKey: "1")
        let t2 = make("t2", schedule: .timed(d0, start: 540, end: 600), priority: .none, sortKey: "2")
        let t3 = make("t3", schedule: .timed(d0, start: 600, end: 660), priority: .none, sortKey: "0")
        let list = TaskGrouping.sortForDay([t3, n3, h2, t2, n1, h1, t1, n2], on: d0)
        #expect(list.map(\.id) == ["h1", "h2", "n1", "n2", "n3", "t1", "t2", "t3"])

        // Same-bucket moves inside [n1, n2, n3] (indices 2, 3, 4).
        let n1ToMid = TaskGrouping.reorderNeighbors(in: list, moving: "n1", toIndex: 3, day: d0)
        #expect(n1ToMid?.after?.id == "n2" && n1ToMid?.before?.id == "n3")

        // Bucket bottom edge: n1 onto n3 must NOT include t1 (different bucket) as `before`.
        let n1ToEnd = TaskGrouping.reorderNeighbors(in: list, moving: "n1", toIndex: 4, day: d0)
        #expect(n1ToEnd?.after?.id == "n3" && n1ToEnd?.before == nil)

        // Bucket top edge: n3 onto n1 must NOT include h2 (different priority, sortKey "y" > "a") as `after`.
        let n3ToTop = TaskGrouping.reorderNeighbors(in: list, moving: "n3", toIndex: 2, day: d0)
        #expect(n3ToTop?.after == nil && n3ToTop?.before?.id == "n1")

        let n3ToMid = TaskGrouping.reorderNeighbors(in: list, moving: "n3", toIndex: 3, day: d0)
        #expect(n3ToMid?.after?.id == "n1" && n3ToMid?.before?.id == "n2")

        // High bucket bottom edge: h1 onto h2 must NOT leak n1 ("a" < "y").
        let h1ToEnd = TaskGrouping.reorderNeighbors(in: list, moving: "h1", toIndex: 1, day: d0)
        #expect(h1ToEnd?.after?.id == "h2" && h1ToEnd?.before == nil)

        // Timed same-start bucket: t1 onto t2 (index 6) and t2 onto t1 (index 5).
        let t1ToEnd = TaskGrouping.reorderNeighbors(in: list, moving: "t1", toIndex: 6, day: d0)
        #expect(t1ToEnd?.after?.id == "t2" && t1ToEnd?.before == nil)
        let t2ToStart = TaskGrouping.reorderNeighbors(in: list, moving: "t2", toIndex: 5, day: d0)
        #expect(t2ToStart?.after == nil && t2ToStart?.before?.id == "t1")

        // Cross-bucket, no-op, missing, and out-of-range drops are rejected.
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "h1", toIndex: 2, day: d0) == nil) // high -> none
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "n1", toIndex: 1, day: d0) == nil) // none -> high
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "n3", toIndex: 5, day: d0) == nil) // all-day -> timed
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "t1", toIndex: 7, day: d0) == nil) // 09:00 -> 10:00
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "n2", toIndex: 3, day: d0) == nil) // same index
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "missing", toIndex: 0, day: d0) == nil)
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "n1", toIndex: -1, day: d0) == nil)
        #expect(TaskGrouping.reorderNeighbors(in: list, moving: "n1", toIndex: list.count, day: d0) == nil)

        // Undated (.noDate) tasks share the untimed bucket by priority.
        let u1 = make("u1", schedule: nil, priority: .none, sortKey: "a")
        let u2 = make("u2", schedule: nil, priority: .none, sortKey: "b")
        let uHigh = make("uHigh", schedule: nil, priority: .high, sortKey: "z")
        let undated = TaskGrouping.undatedTasks([u2, u1, uHigh])
        #expect(undated.map(\.id) == ["uHigh", "u1", "u2"])
        let u2BeforeU1 = TaskGrouping.reorderNeighbors(in: undated, moving: "u2", toIndex: 1, day: nil)
        #expect(u2BeforeU1?.after == nil && u2BeforeU1?.before?.id == "u1")
        #expect(TaskGrouping.reorderNeighbors(in: undated, moving: "u2", toIndex: 0, day: nil) == nil)

        // Cross-midnight continuation clipped to 00:00 on d1 shares bucket with d1 00:00 when day == d1,
        // and does NOT share it when day == nil (unclipped 23:00 vs 00:00).
        let overnight = make("overnight", schedule: .timed(d0, start: 23 * 60, end: 60), priority: .none, sortKey: "a")
        let midnight = make("midnight", schedule: .timed(d1, start: 0, end: 30), priority: .none, sortKey: "b")
        let clipped = TaskGrouping.sortForDay([midnight, overnight], on: d1)
        #expect(clipped.map(\.id) == ["overnight", "midnight"])
        let clippedMove = TaskGrouping.reorderNeighbors(in: clipped, moving: "overnight", toIndex: 1, day: d1)
        #expect(clippedMove?.after?.id == "midnight" && clippedMove?.before == nil)
        #expect(TaskGrouping.reorderNeighbors(in: clipped, moving: "overnight", toIndex: 1, day: nil) == nil)

        // Equal sortKeys (e.g. cross-project tasks both at "i") reject inserting strictly between them,
        // while open-end moves to before/after still return valid neighbors.
        let e1 = make("e1", schedule: .allDay(d0), priority: .none, sortKey: "i")
        let e2 = make("e2", schedule: .allDay(d0), priority: .none, sortKey: "i")
        let e3 = make("e3", schedule: .allDay(d0), priority: .none, sortKey: "i")
        let equalList = [e1, e2, e3]
        #expect(TaskGrouping.reorderNeighbors(in: equalList, moving: "e3", toIndex: 1, day: d0) == nil)
        let equalToTop = TaskGrouping.reorderNeighbors(in: equalList, moving: "e3", toIndex: 0, day: d0)
        #expect(equalToTop?.after == nil && equalToTop?.before?.id == "e1")
        let equalToEnd = TaskGrouping.reorderNeighbors(in: equalList, moving: "e1", toIndex: 2, day: d0)
        #expect(equalToEnd?.after?.id == "e3" && equalToEnd?.before == nil)
    }
}

@Suite struct DayLayoutTests {
    func task(_ id: String, _ s: Schedule) -> TodoTask { LayoutTests().task(id, s) }

    @Test func overlapsGoSideBySide() {
        let d = day("2026-11-15")
        let blocks = DayLayout.blocks(for: [
            task("a", .timed(d, start: 1080, end: 1110)),
            task("b", .timed(d, start: 1140, end: 1260)),
            task("c", .timed(d, start: 1170, end: 1230)),
            task("all", .allDay(d)),
        ], on: d)
        #expect(blocks.map(\.task.id) == ["a", "b", "c"])
        #expect(blocks[0].lanes == 1)
        #expect(blocks[1].lane == 0 && blocks[2].lane == 1 && blocks[2].lanes == 2)
    }

    @Test func crossMidnightIsClippedPerDay() {
        let d = day("2026-11-15")
        let t = task("late", .timed(d, start: 1410, end: 30))
        #expect(DayLayout.blocks(for: [t], on: d).map { [$0.start, $0.end] } == [[1410, 1440]])
        #expect(DayLayout.blocks(for: [t], on: d.adding(days: 1)).map { [$0.start, $0.end] } == [[0, 30]])
    }

    @Test func threeOverlappingBlocksGetThreeLanesAndHonorExtendedDayEnd() {
        let d = day("2026-11-15")
        let editorEnd = 26 * 60
        let overlapping = DayLayout.blocks(for: [
            task("a", .timed(d, start: 600, end: 720)),
            task("b", .timed(d, start: 630, end: 690)),
            task("c", .timed(d, start: 660, end: 780)),
        ], on: d, dayEnd: editorEnd)
        #expect(overlapping.map(\.task.id) == ["a", "b", "c"])
        #expect(overlapping.map(\.lane) == [0, 1, 2])
        #expect(overlapping.map(\.lanes) == [3, 3, 3])

        // Extended dayEnd (26:00) keeps overnight tails and next-day 00:00..02:00 blocks,
        // caps past 26:00, and still excludes previous-day point-in-time tasks.
        let extended = DayLayout.blocks(for: [
            task("prevPoint", .timed(d.adding(days: -1), start: 1425, end: nil)),
            task("overnight", .timed(d, start: 1410, end: 60)),
            task("pastLimit", .timed(d, start: 1410, end: 180)),
            task("nextEarly", .timed(d.adding(days: 1), start: 30, end: 90)),
            task("nextAtLimit", .timed(d.adding(days: 1), start: 120, end: 180)),
        ], on: d, dayEnd: editorEnd)
        #expect(extended.map { ($0.task.id, $0.start, $0.end) }.elementsEqual([
            ("pastLimit", 1410, 1560),
            ("overnight", 1410, 1500),
            ("nextEarly", 1470, 1530),
        ], by: ==))
    }

    @Test func editorLayoutPreservesOvernightOrderShortNonOverlapAndThreeLanes() {
        let d = day("2026-11-15")
        let editorEnd = 26 * 60

        // (a) Previous-night overnight task starts earlier than today 00:00, so it takes lane 0
        // regardless of input order, while default calendar-grid layout keeps longer-first order.
        let prevOvernight = task("prev", .timed(d.adding(days: -1), start: 23 * 60 + 30, end: 30))
        let midnight = task("mid", .timed(d, start: 0, end: 60))
        for input in [[prevOvernight, midnight], [midnight, prevOvernight]] {
            let overnightPair = DayLayout.blocks(for: input, on: d, dayEnd: editorEnd, minDuration: 1, order: .scheduleStart)
            #expect(overnightPair.map { ($0.task.id, $0.start, $0.end, $0.lane, $0.lanes) }.elementsEqual([
                ("prev", 0, 30, 0, 2),
                ("mid", 0, 60, 1, 2),
            ], by: ==))
        }
        let calendarOvernight = DayLayout.blocks(for: [prevOvernight, midnight], on: d)
        #expect(calendarOvernight.map { ($0.task.id, $0.lane, $0.lanes) }.elementsEqual([
            ("mid", 0, 2),
            ("prev", 1, 2),
        ], by: ==))

        // (b) Short task (09:00-09:05) uses its real end for overlap so 09:10-09:40 (and touching
        // 09:05-09:30) stay in lane 0, while calendar-grid default keeps its 15-minute minimum.
        let shortTask = task("short", .timed(d, start: 9 * 60, end: 9 * 60 + 5))
        let nextTask = task("next", .timed(d, start: 9 * 60 + 10, end: 9 * 60 + 40))
        let shortPair = DayLayout.blocks(for: [shortTask, nextTask], on: d, dayEnd: editorEnd, minDuration: 1, order: .scheduleStart)
        #expect(shortPair.map { ($0.task.id, $0.start, $0.end, $0.lane, $0.lanes) }.elementsEqual([
            ("short", 540, 545, 0, 1),
            ("next", 550, 580, 0, 1),
        ], by: ==))
        let touchingTask = task("touch", .timed(d, start: 9 * 60 + 5, end: 9 * 60 + 30))
        let touchingPair = DayLayout.blocks(for: [shortTask, touchingTask], on: d, dayEnd: editorEnd, minDuration: 1, order: .scheduleStart)
        #expect(touchingPair.map { ($0.task.id, $0.start, $0.end, $0.lane, $0.lanes) }.elementsEqual([
            ("short", 540, 545, 0, 1),
            ("touch", 545, 570, 0, 1),
        ], by: ==))
        let calendarShort = DayLayout.blocks(for: [shortTask, nextTask], on: d)
        #expect(calendarShort.map { ($0.task.id, $0.start, $0.end, $0.lane, $0.lanes) }.elementsEqual([
            ("short", 540, 555, 0, 2),
            ("next", 550, 580, 1, 2),
        ], by: ==))

        // Three mutually overlapping tasks take three lanes while preserving input order for equal starts.
        let three = DayLayout.blocks(for: [
            task("a", .timed(d, start: 19 * 60, end: 20 * 60)),
            task("b", .timed(d, start: 19 * 60, end: 21 * 60)),
            task("c", .timed(d, start: 19 * 60 + 30, end: 20 * 60 + 30)),
        ], on: d, dayEnd: editorEnd, minDuration: 1, order: .scheduleStart)
        #expect(three.map { ($0.task.id, $0.lane, $0.lanes) }.elementsEqual([
            ("a", 0, 3),
            ("b", 1, 3),
            ("c", 2, 3),
        ], by: ==))

        // Editor mode still honours the 26:00 (maxEnd) cap.
        let capped = DayLayout.blocks(for: [
            task("pastLimit", .timed(d, start: 1410, end: 180)),
            task("nextEarly", .timed(d.adding(days: 1), start: 30, end: 90)),
            task("nextAtLimit", .timed(d.adding(days: 1), start: 120, end: 180)),
        ], on: d, dayEnd: editorEnd, minDuration: 1, order: .scheduleStart)
        #expect(capped.map { ($0.task.id, $0.start, $0.end, $0.lane, $0.lanes) }.elementsEqual([
            ("pastLimit", 1410, 1560, 0, 2),
            ("nextEarly", 1470, 1530, 1, 2),
        ], by: ==))
    }

    @Test func dstFallBackZeroWallClockBlockIsNotDropped() throws {
        let d = day("2026-11-01")
        let ny = try #require(TimeZone(identifier: "America/New_York"))
        let localized = Schedule.timed(d, start: 5 * 60 + 30, end: 6 * 60 + 30, timeZone: "UTC").localized(to: ny)
        #expect(localized.startDay == d)
        #expect(localized.startMinute == 90)
        #expect(localized.endDay == d)
        #expect(localized.endMinute == 90)

        let t = task("dst", localized)
        for minDuration in [0, 1] {
            let blocks = DayLayout.blocks(for: [t], on: d, dayEnd: 26 * 60, minDuration: minDuration, order: .scheduleStart)
            #expect(blocks.count == 1)
            #expect(blocks.first?.task.id == "dst")
            #expect(blocks.first?.start == 90)
            #expect(blocks.first?.end == 91)
        }
    }
}

@Suite struct MemberFilterTests {
    private func member(_ id: String, _ name: String, isMe: Bool = false) -> Member {
        Member(id: id, name: name, initial: String(name.prefix(1)), color: Member.avatarColors[0], isMe: isMe)
    }

    private func project(_ id: String, memberIds: [String], archived: Bool = false) -> Project {
        Project(
            id: id,
            name: id,
            viewMode: "list",
            kind: "TASK",
            isInbox: false,
            ownerId: memberIds.first ?? "me",
            sortKey: "a",
            showInSmart: "all",
            notifyMode: "all",
            archived: archived,
            memberIds: memberIds,
            activeCount: 0,
            createdAt: 0,
            updatedAt: 0
        )
    }

    @Test func meOnly() {
        let me = member("me", "我", isMe: true)
        let result = MemberFilter.filterableMembers(
            members: [me],
            projects: [project("inbox", memberIds: ["me"])]
        )
        #expect(result.map(\.id) == ["me"])
    }

    @Test func partnerInSharedLiveListIncludedWithMeFirst() {
        let me = member("me", "我", isMe: true)
        let partner = member("p1", "小安")
        let partner2 = member("p2", "阿明")
        let result = MemberFilter.filterableMembers(
            members: [partner, partner2, me],
            projects: [project("shared", memberIds: ["me", "p1", "p2"])]
        )
        #expect(result.map(\.id) == ["me", "p1", "p2"])
    }

    @Test func partnerOnlyInArchivedListExcluded() {
        let me = member("me", "我", isMe: true)
        let partner = member("p1", "小安")
        let result = MemberFilter.filterableMembers(
            members: [me, partner],
            projects: [
                project("inbox", memberIds: ["me"]),
                project("old-shared", memberIds: ["me", "p1"], archived: true),
            ]
        )
        #expect(result.map(\.id) == ["me"])
    }

    @Test func partnerInNoListExcluded() {
        let me = member("me", "我", isMe: true)
        let partner = member("p1", "小安")
        let result = MemberFilter.filterableMembers(
            members: [me, partner],
            projects: [project("inbox", memberIds: ["me"])]
        )
        #expect(result.map(\.id) == ["me"])
    }

    @Test func effectiveFilterRequiresMultipleFilterableMembersAndMembership() {
        let me = member("me", "我", isMe: true)
        let partner = member("p1", "小安")
        #expect(MemberFilter.effectiveFilter(me.id, among: [me]) == nil)
        #expect(MemberFilter.effectiveFilter(partner.id, among: [me]) == nil)
        #expect(MemberFilter.effectiveFilter(partner.id, among: [me, partner]) == partner.id)
        #expect(MemberFilter.effectiveFilter("unknown", among: [me, partner]) == nil)
        #expect(MemberFilter.effectiveFilter(nil, among: [me, partner]) == nil)
    }
}
