import Foundation
import Testing
@testable import DayDoCore

@Suite struct QuickAddParserTests {
    // 2026-12-16 is a Wednesday (weekday == 3).
    private let wed = LocalDay(year: 2026, month: 12, day: 16)
    private let taipei = TimeZone(identifier: "Asia/Taipei")!

    // MARK: - Chinese Relative Days

    @Test func chineseRelativeDays() throws {
        let cases: [(String, LocalDay, String, String)] = [
            ("今天 買牛奶", wed, "買牛奶", "今天"),
            ("明天 買菜", wed.adding(days: 1), "買菜", "明天"),
            ("後天 交報告", wed.adding(days: 2), "交報告", "後天"),
            ("大後天 出發", wed.adding(days: 3), "出發", "大後天"),
            ("買菜 明天", wed.adding(days: 1), "買菜", "明天"),
        ]
        for (input, expectedDay, expectedTitle, expectedSpan) in cases {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.title == expectedTitle, "input: \(input)")
            let draft = try #require(parsed.draft, "input: \(input)")
            #expect(draft.day == expectedDay, "input: \(input)")
            #expect(draft.allDay == true)
            #expect(draft.timeZone == nil)
            #expect(draft.schedule == .allDay(expectedDay))
            let match = try #require(parsed.match)
            #expect(String(input[match]) == expectedSpan)
        }
    }

    // MARK: - Chinese Weekdays & Next Week

    @Test func chineseWeekdaysFollowTodayRule() throws {
        // Same weekday (Wednesday) resolves to today (+0).
        let sameDay = QuickAddParser.parse("週三開會", today: wed, timeZone: taipei)
        #expect(sameDay.title == "開會")
        #expect(sameDay.draft?.day == wed)
        #expect(sameDay.draft?.allDay == true)

        // Later in the same week
        let fri = QuickAddParser.parse("星期五 聚餐", today: wed, timeZone: taipei)
        #expect(fri.title == "聚餐")
        #expect(fri.draft?.day == LocalDay(year: 2026, month: 12, day: 18))

        // Wraps past Sunday to next Monday/Tuesday
        let mon = QuickAddParser.parse("禮拜一 簡報", today: wed, timeZone: taipei)
        #expect(mon.title == "簡報")
        #expect(mon.draft?.day == LocalDay(year: 2026, month: 12, day: 21))

        // Both 日 and 天 map to Sunday
        let sun1 = QuickAddParser.parse("週日 爬山", today: wed, timeZone: taipei)
        let sun2 = QuickAddParser.parse("禮拜天 休息", today: wed, timeZone: taipei)
        #expect(sun1.draft?.day == LocalDay(year: 2026, month: 12, day: 20))
        #expect(sun2.draft?.day == LocalDay(year: 2026, month: 12, day: 20))
    }

    @Test func chineseNextWeekWeekdaysUseMondayFirstCalendarWeek() throws {
        // From Wednesday 2026-12-16, next week is Mon Dec 21 .. Sun Dec 27.
        #expect(QuickAddParser.parse("下週一 開會", today: wed, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 21))
        #expect(QuickAddParser.parse("下週三 牙醫", today: wed, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 23))
        #expect(QuickAddParser.parse("下週五 聚餐", today: wed, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 25))
        #expect(QuickAddParser.parse("下週日 旅遊", today: wed, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 27))
        #expect(QuickAddParser.parse("下星期二 報稅", today: wed, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 22))
        #expect(QuickAddParser.parse("下禮拜六 搬家", today: wed, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 26))

        // From Monday 2026-12-14, 下週一 is Dec 21 (+7) and 下週五 is Dec 25 (+11).
        let mon = LocalDay(year: 2026, month: 12, day: 14)
        #expect(QuickAddParser.parse("下週一 開會", today: mon, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 21))
        #expect(QuickAddParser.parse("下週五 聚餐", today: mon, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 25))

        // From Sunday 2026-12-13, 下週一 is tomorrow Dec 14 (+1), matching TaskRow.nextMonday.
        let sun = LocalDay(year: 2026, month: 12, day: 13)
        #expect(QuickAddParser.parse("下週一 開會", today: sun, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 14))
        #expect(QuickAddParser.parse("下週日 休息", today: sun, timeZone: taipei).draft?.day == LocalDay(year: 2026, month: 12, day: 20))
    }

    @Test func weekdayPrefixGuardsPreventMangling() {
        for input in ["每週一開會", "上週一帳單", "本週三進度", "這週五確認"] {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.draft == nil, "should not mangle \(input)")
            #expect(parsed.title == input)
            #expect(parsed.match == nil)
        }
    }

    // MARK: - Explicit Dates (M/D and M月D日)

    @Test func explicitDatesAndYearRollover() throws {
        // Upcoming in same year
        let dec25 = QuickAddParser.parse("12/25 聖誕節", today: wed, timeZone: taipei)
        #expect(dec25.title == "聖誕節")
        #expect(dec25.draft?.day == LocalDay(year: 2026, month: 12, day: 25))

        // Today itself does not roll over
        let sameDay = QuickAddParser.parse("12月16日 慶生", today: wed, timeZone: taipei)
        #expect(sameDay.title == "慶生")
        #expect(sameDay.draft?.day == wed)

        // Past date rolls to next year
        let pastSlash = QuickAddParser.parse("5/1 報稅", today: wed, timeZone: taipei)
        #expect(pastSlash.title == "報稅")
        #expect(pastSlash.draft?.day == LocalDay(year: 2027, month: 5, day: 1))

        let pastChinese = QuickAddParser.parse("3月8日 買花", today: wed, timeZone: taipei)
        #expect(pastChinese.title == "買花")
        #expect(pastChinese.draft?.day == LocalDay(year: 2027, month: 3, day: 8))

        let chineseHao = QuickAddParser.parse("12月20號 聚餐", today: wed, timeZone: taipei)
        #expect(chineseHao.title == "聚餐")
        #expect(chineseHao.draft?.day == LocalDay(year: 2026, month: 12, day: 20))

        // Feb 29 skips non-leap years to 2028
        let leap = QuickAddParser.parse("2/29 紀念日", today: wed, timeZone: taipei)
        #expect(leap.title == "紀念日")
        #expect(leap.draft?.day == LocalDay(year: 2028, month: 2, day: 29))

        // Invalid dates or YYYY/M/D do not match
        for invalid in ["2/30 測試", "13/1 測試", "0/5 測試", "2026/12/25 專案", "1/2/3 比例"] {
            let parsed = QuickAddParser.parse(invalid, today: wed, timeZone: taipei)
            #expect(parsed.draft == nil, "should reject \(invalid)")
            #expect(parsed.title == invalid)
        }
    }

    // MARK: - Chinese Times & Combined Date + Time

    @Test func chineseTimesAndDateCombinations() throws {
        // Brief example: '明天下午3點 買菜' → 買菜 tomorrow 15:00
        let groceries = QuickAddParser.parse("明天下午3點 買菜", today: wed, timeZone: taipei)
        #expect(groceries.title == "買菜")
        let gDraft = try #require(groceries.draft)
        #expect(gDraft.day == wed.adding(days: 1))
        #expect(gDraft.allDay == false)
        #expect(gDraft.start == 15 * 60)
        #expect(gDraft.end == 15 * 60)
        #expect(gDraft.timeZone == "Asia/Taipei")
        #expect(gDraft.schedule == Schedule(startDay: wed.adding(days: 1), startMinute: 15 * 60, timeZone: "Asia/Taipei"))
        let gMatch = try #require(groceries.match)
        #expect(String("明天下午3點 買菜"[gMatch]) == "明天下午3點")

        let cases: [(String, LocalDay, Int, String)] = [
            ("上午9點 開會", wed, 9 * 60, "開會"),
            ("上午9點半 開會", wed, 9 * 60 + 30, "開會"),
            ("上午9:15 簡報", wed, 9 * 60 + 15, "簡報"),
            ("下午3點半 喝咖啡", wed, 15 * 60 + 30, "喝咖啡"),
            ("下午 3:45 看診", wed, 15 * 60 + 45, "看診"),
            ("下午12點 午餐", wed, 12 * 60, "午餐"),
            ("下午15:00 討論", wed, 15 * 60, "討論"),
            ("晚上8點 跑步", wed, 20 * 60, "跑步"),
            ("晚上8點半 讀書", wed, 20 * 60 + 30, "讀書"),
            ("晚上11:15 睡覺", wed, 23 * 60 + 15, "睡覺"),
            ("晚上8點15分 電話", wed, 20 * 60 + 15, "電話"),
            ("15點 領包裹", wed, 15 * 60, "領包裹"),
            ("9點半 出門", wed, 9 * 60 + 30, "出門"),
            ("3點 鬧鐘", wed, 3 * 60, "鬧鐘"),
            ("下週三晚上8點半 開會", LocalDay(year: 2026, month: 12, day: 23), 20 * 60 + 30, "開會"),
            ("5月1日上午10點 報稅", LocalDay(year: 2027, month: 5, day: 1), 10 * 60, "報稅"),
            ("5/1 14:30 牙醫", LocalDay(year: 2027, month: 5, day: 1), 14 * 60 + 30, "牙醫"),
            ("下午3點 明天 買菜", wed.adding(days: 1), 15 * 60, "買菜"),
        ]

        for (input, expectedDay, expectedMinute, expectedTitle) in cases {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.title == expectedTitle, "input: \(input)")
            let draft = try #require(parsed.draft, "input: \(input)")
            #expect(draft.day == expectedDay, "input: \(input)")
            #expect(draft.allDay == false, "input: \(input)")
            #expect(draft.start == expectedMinute, "input: \(input)")
            #expect(draft.end == expectedMinute, "input: \(input)")
            #expect(draft.timeZone == "Asia/Taipei", "input: \(input)")
        }
    }

    @Test func chineseTimeFalsePositiveGuards() {
        for input in ["重看第3點", "買一點東西", "兩點意見", "3.5點評分", "上午13點 測試", "25點 測試", "下午3:99 測試"] {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.draft == nil, "should not match \(input)")
            #expect(parsed.title == input)
        }
    }

    // MARK: - English Basics

    @Test func englishDatesAndTimes() throws {
        let ny = TimeZone(identifier: "America/New_York")!

        let dateCases: [(String, LocalDay, String)] = [
            ("today buy milk", wed, "buy milk"),
            ("Buy milk TOMORROW", wed.adding(days: 1), "Buy milk"),
            ("wed standup", wed, "standup"),
            ("fri demo", LocalDay(year: 2026, month: 12, day: 18), "demo"),
            ("mon planning", LocalDay(year: 2026, month: 12, day: 21), "planning"),
            ("next mon review", LocalDay(year: 2026, month: 12, day: 21), "review"),
            ("next fri dinner", LocalDay(year: 2026, month: 12, day: 25), "dinner"),
            ("call mom tomorrow about dinner", wed.adding(days: 1), "call mom about dinner"),
        ]
        for (input, expectedDay, expectedTitle) in dateCases {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: ny)
            #expect(parsed.title == expectedTitle, "input: \(input)")
            let draft = try #require(parsed.draft, "input: \(input)")
            #expect(draft.day == expectedDay, "input: \(input)")
            #expect(draft.allDay == true)
            #expect(draft.timeZone == nil)
        }

        let timedCases: [(String, LocalDay, Int, String)] = [
            ("call mom at 3pm", wed, 15 * 60, "call mom"),
            ("3:30pm standup", wed, 15 * 60 + 30, "standup"),
            ("at 12am midnight", wed, 0, "midnight"),
            ("12pm lunch", wed, 12 * 60, "lunch"),
            ("tomorrow at 3pm dentist", wed.adding(days: 1), 15 * 60, "dentist"),
            ("at 3:30pm tomorrow dentist", wed.adding(days: 1), 15 * 60 + 30, "dentist"),
            ("next mon at 9:30 am sync", LocalDay(year: 2026, month: 12, day: 21), 9 * 60 + 30, "sync"),
        ]
        for (input, expectedDay, expectedMinute, expectedTitle) in timedCases {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: ny)
            #expect(parsed.title == expectedTitle, "input: \(input)")
            let draft = try #require(parsed.draft, "input: \(input)")
            #expect(draft.day == expectedDay, "input: \(input)")
            #expect(draft.allDay == false)
            #expect(draft.start == expectedMinute)
            #expect(draft.end == expectedMinute)
            #expect(draft.timeZone == "America/New_York")
        }
    }

    @Test func englishWordBoundariesAndNoNonDateSyntax() {
        let nonMatches = [
            "monkey business",
            "monthly report",
            "sunflower seeds",
            "saturn rings",
            "today's notes",
            "look at 3 items",
            "at 13pm invalid",
            "at 13:00pm invalid",
            "12:34:56 log",
            "#工作 !高 ^生活 買牛奶",
            "  保留空白  ",
            "",
        ]
        for input in nonMatches {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.draft == nil, "should not match \(input)")
            #expect(parsed.title == input)
            #expect(parsed.match == nil)
        }

        // #tag / !priority / ^list are left untouched when a real date is present.
        let keptSyntax = QuickAddParser.parse("明天 #工作 !高 ^生活 買牛奶", today: wed, timeZone: taipei)
        #expect(keptSyntax.title == "#工作 !高 ^生活 買牛奶")
        #expect(keptSyntax.draft?.day == wed.adding(days: 1))
    }

    @Test func dateOnlyInputStripsToEmptyTitle() throws {
        let parsed = QuickAddParser.parse("明天", today: wed, timeZone: taipei)
        #expect(parsed.title.isEmpty)
        #expect(parsed.draft?.day == wed.adding(days: 1))
        let match = try #require(parsed.match)
        #expect(String("明天"[match]) == "明天")
    }

    @Test func dstTransitionPreservesWallClockTime() throws {
        // America/New_York springs forward on 2026-03-08; 15:00 must stay 15:00 wall-clock.
        let ny = TimeZone(identifier: "America/New_York")!
        let beforeDST = LocalDay(year: 2026, month: 3, day: 7)
        let parsed = QuickAddParser.parse("tomorrow at 3pm call", today: beforeDST, timeZone: ny)
        let draft = try #require(parsed.draft)
        let schedule = try #require(draft.schedule)
        #expect(schedule.startDay == LocalDay(year: 2026, month: 3, day: 8))
        #expect(schedule.startMinute == 15 * 60)
        #expect(schedule.timeZone == "America/New_York")
        let instant = try #require(schedule.startInstant)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = ny
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: instant)
        #expect(comps.year == 2026 && comps.month == 3 && comps.day == 8 && comps.hour == 15 && comps.minute == 0)
    }

    // MARK: - Review fixes (U7)

    @Test func midnightRollsToNextDay() throws {
        let cases: [(String, LocalDay, LocalDay, Int)] = [
            ("今天晚上12點 搶票", wed, wed.adding(days: 1), 0),
            ("明天晚上12點 搶票", wed, wed.adding(days: 2), 0),
            ("晚上12點半 搶票", wed, wed.adding(days: 1), 30),
            ("晚上12點 搶票", LocalDay(year: 2026, month: 12, day: 31), LocalDay(year: 2027, month: 1, day: 1), 0),
        ]
        for (input, today, day, minute) in cases {
            let parsed = QuickAddParser.parse(input, today: today, timeZone: taipei)
            let draft = try #require(parsed.draft, "input: \(input)")
            #expect(draft.day == day, "input: \(input)")
            #expect(draft.start == minute, "input: \(input)")
            #expect(parsed.title == "搶票")
        }
    }

    @Test func timeOnlyUsesDefaultDay() throws {
        let tomorrow = wed.adding(days: 1)
        let plain = try #require(QuickAddParser.parse("下午3點 買菜", today: wed, defaultDay: tomorrow, timeZone: taipei).draft)
        #expect(plain.day == tomorrow)
        #expect(plain.start == 15 * 60)
        let midnight = try #require(QuickAddParser.parse("晚上12點 買菜", today: wed, defaultDay: tomorrow, timeZone: taipei).draft)
        #expect(midnight.day == tomorrow.adding(days: 1))
        let explicit = try #require(QuickAddParser.parse("後天下午3點 買菜", today: wed, defaultDay: tomorrow, timeZone: taipei).draft)
        #expect(explicit.day == wed.adding(days: 2))
    }

    @Test func partialMatchesInsideLongerDatesAreLeftAlone() {
        for input in ["2028年1月1日 續約", "明年3月1日 繳費", "下下週五回診", "下下星期一開會"] {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.draft == nil, "input: \(input)")
            #expect(parsed.title == input)
        }
    }

    @Test func fractionsWithUnitsAreNotDates() throws {
        for input in ["買 3/4 吋水管", "喝1/2杯牛奶", "買 1/2 顆西瓜"] {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.draft == nil, "input: \(input)")
            #expect(parsed.title == input)
        }
        let date = try #require(QuickAddParser.parse("5/1 報稅", today: wed, timeZone: taipei).draft)
        #expect(date.day == LocalDay(year: 2027, month: 5, day: 1))
    }

    @Test func chineseMinutesWithoutSuffixAndFullWidth() throws {
        let cases: [(String, Int, String)] = [
            ("下午3點30 接小孩", 15 * 60 + 30, "接小孩"),
            ("下午3點３０分 接機", 15 * 60 + 30, "接機"),
            ("3點30 接小孩", 3 * 60 + 30, "接小孩"),
            ("下午3點30分 接小孩", 15 * 60 + 30, "接小孩"),
        ]
        for (input, minute, title) in cases {
            let parsed = QuickAddParser.parse(input, today: wed, timeZone: taipei)
            #expect(parsed.draft?.start == minute, "input: \(input)")
            #expect(parsed.title == title, "input: \(input)")
        }
    }

    @Test func nextMondayIsFirstMondayAfterToday() {
        #expect(LocalDay(year: 2026, month: 12, day: 13).nextMonday == LocalDay(year: 2026, month: 12, day: 14)) // Sun
        #expect(LocalDay(year: 2026, month: 12, day: 14).nextMonday == LocalDay(year: 2026, month: 12, day: 21)) // Mon
        #expect(wed.nextMonday == LocalDay(year: 2026, month: 12, day: 21))
    }

    // MARK: - QuickAddHintState (shared by composer and quick-add bar)

    @Test func hintDateOnlyInputKeepsRawTitleAndAppliesDate() throws {
        let hint = QuickAddHintState()
        let r = try #require(hint.resolve("明天", today: wed, timeZone: taipei))
        #expect(r.title == "明天")
        #expect(r.draft.day == wed.adding(days: 1))
        let t = try #require(hint.resolve("下午3點", today: wed, defaultDay: wed.adding(days: 1), timeZone: taipei))
        #expect(t.title == "下午3點")
        #expect(t.draft.day == wed.adding(days: 1))
        #expect(t.draft.start == 15 * 60)
    }

    @Test func hintDismissalClearsWhenMatchChanges() throws {
        var hint = QuickAddHintState()
        let r = try #require(hint.resolve("明天 買牛奶", today: wed, timeZone: taipei))
        hint.dismiss(r)
        #expect(hint.resolve("明天 買牛奶", today: wed, timeZone: taipei) == nil)
        hint.textChanged("明天 買牛奶 和麵包", today: wed)
        #expect(hint.dismissedText == "明天")
        hint.textChanged("買牛奶", today: wed)
        #expect(hint.dismissedText == nil)
        #expect(hint.resolve("明天 買牛奶", today: wed, timeZone: taipei) != nil)
    }
}
