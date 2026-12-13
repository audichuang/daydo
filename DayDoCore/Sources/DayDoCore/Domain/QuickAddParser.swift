import Foundation

/// Natural-language date and time parser for quick-add inputs (Chinese-first, with English basics).
///
/// Recognized expressions (single contiguous span, combining adjacent date + time in either order):
/// - Chinese relative days: `今天`, `明天`, `後天`, `大後天`.
/// - Chinese weekdays (`週X` / `周X` / `星期X` / `禮拜X`, X ∈ `一二三四五六日天`):
///   resolves to the upcoming occurrence **including today** (`today` if `today` is already that
///   weekday, otherwise `+1...6` days). Prefixes `上`/`每`/`這`/`本` are excluded so phrases like
///   `每週一開會` or `上週一帳單` are not mangled.
/// - Chinese next-week weekdays (`下週X` / `下周X` / `下星期X` / `下禮拜X`):
///   resolves to that weekday in the **next Monday-first calendar week** (`LocalDay.nextMonday + offset`).
/// - Explicit dates: `M/D`, `M月D日`, `M月D號`; rolls to the next year (or next leap year for 2/29)
///   when the date in `today.year` is strictly before `today`.
/// - Chinese times: `上午` / `早上` / `中午` / `下午` / `晚上` + `N點` / `N點半` / `N點M分` / `N:MM`;
///   bare `N點` / `N點半` / `N點M分` (TODO: bare `N點` uses 24-hour wall-clock 0...23 directly
///   without inferring AM/PM).
/// - English basics (case-insensitive, ASCII word boundaries): `today`, `tomorrow`, `mon`...`sun`
///   (same today rule as Chinese weekdays), `next mon`...`next sun` (same Monday-first next-week
///   rule as `下週X`), `at 3pm`, `3pm`, `3:30pm`, `at 15:00`, bare `HH:MM`.
/// - Timed results set `allDay = false`, `start == end`, and stamp `timeZone` via
///   `DateDraft.stampTimeZoneIfFloating(_:)`; time-only inputs default `day` to `defaultDay ?? today`.
/// - Date-only results stay all-day (`allDay = true`, floating `timeZone = nil`).
/// - Does not parse `#tag`, `!priority`, or `^list`.
public enum QuickAddParser {
    public static func parse(
        _ text: String,
        today: LocalDay,
        defaultDay: LocalDay? = nil,
        timeZone: TimeZone = .current
    ) -> (title: String, draft: DateDraft?, match: Range<String.Index>?) {
        guard !text.isEmpty else { return (text, nil, nil) }

        let tokens = extractTokens(in: text, today: today)
        guard let first = tokens.first else {
            return (text, nil, nil)
        }

        var day: LocalDay?
        var minute: Int?
        var matchRange = first.range

        switch first.value {
        case .day(let d): day = d
        case .minute(let m): minute = m
        }

        if tokens.count >= 2 {
            let second = tokens[1]
            let isComplementary: Bool = switch (first.value, second.value) {
            case (.day, .minute), (.minute, .day): true
            default: false
            }
            if isComplementary {
                let between = text[first.range.upperBound..<second.range.lowerBound]
                if between.allSatisfy(\.isWhitespace) {
                    switch second.value {
                    case .day(let d): day = d
                    case .minute(let m): minute = m
                    }
                    matchRange = first.range.lowerBound..<second.range.upperBound
                }
            }
        }

        var draft = DateDraft()
        if var minute {
            var timedDay = day ?? defaultDay ?? today
            // 晚上12點 resolves to 24:00 of the typed day, i.e. 00:00 of the next one.
            if minute >= 24 * 60 {
                minute -= 24 * 60
                timedDay = timedDay.adding(days: 1)
            }
            draft.day = timedDay
            draft.allDay = false
            draft.start = minute
            draft.end = minute
            draft.stampTimeZoneIfFloating(timeZone.identifier)
        } else if let day {
            draft.day = day
            draft.allDay = true
        } else {
            return (text, nil, nil)
        }

        let cleanedTitle = removeSpan(matchRange, from: text)
        return (cleanedTitle, draft, matchRange)
    }

    // MARK: - Tokenization

    private struct Token {
        enum Value {
            case day(LocalDay)
            case minute(Int)
        }

        var range: Range<String.Index>
        var value: Value
        var utf16Length: Int
    }

    // Compiled once; NSRegularExpression is thread-safe and Sendable on Apple platforms.
    private static let regexChineseRelative = compile(#"大後天|後天|明天|今天"#)
    private static let regexChineseNextWeekday = compile(#"(?<!下)下(?:週|周|星期|禮拜)([一二三四五六日天])"#)
    private static let regexChineseWeekday = compile(#"(?<![下上每這本])(?:週|周|星期|禮拜)([一二三四五六日天])"#)
    private static let regexChineseMonthDay = compile(#"(?<![\d年])(\d{1,2})月(\d{1,2})[日號]"#)
    private static let regexSlashMonthDay = compile(#"(?<![\d/.])(\d{1,2})/(\d{1,2})(?![\d/.])(?!\s*[吋杯顆個條片包瓶罐袋盒張份碗匙公斤克升寸尺倍])"#)

    private static let englishWeekdayPattern = #"mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:r(?:s(?:day)?)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?"#
    private static let regexEnglishRelative = compile(#"(?<![A-Za-z0-9])(today|tomorrow)(?![A-Za-z0-9'])"#, caseInsensitive: true)
    private static let regexEnglishNextWeekday = compile(#"(?<![A-Za-z0-9])next\s+("# + englishWeekdayPattern + #")(?![A-Za-z0-9'])"#, caseInsensitive: true)
    private static let regexEnglishWeekday = compile(#"(?<![A-Za-z0-9])("# + englishWeekdayPattern + #")(?![A-Za-z0-9'])"#, caseInsensitive: true)

    private static let regexChinesePeriodTime = compile(#"(上午|早上|中午|下午|晚上)\s*(\d{1,2})(?:(?::(\d{2})(?![\d:]))|(?:點(?:(半)|(\d{1,2}分|\d{2}(?!\d)))?))"#)
    private static let regexChineseBareOClock = compile(#"(?<![\d.第])(\d{1,2})點(?:(半)|(\d{1,2}分|\d{2}(?!\d)))?"#)
    private static let regexEnglishAmPm = compile(#"(?<![A-Za-z0-9])(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)(?![A-Za-z0-9])"#, caseInsensitive: true)
    private static let regexColonTime = compile(#"(?<![A-Za-z0-9:])(?:at\s+)?(?<![\d:])(\d{1,2}):(\d{2})(?![\d:])"#, caseInsensitive: true)

    private static func compile(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        return try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func extractTokens(in text: String, today: LocalDay) -> [Token] {
        let fullRange = NSRange(text.startIndex..., in: text)
        var candidates: [Token] = []
        var rejectedRanges: [Range<String.Index>] = []

        func appendMatch(_ result: NSTextCheckingResult, value: Token.Value) {
            guard let range = Range(result.range, in: text) else { return }
            candidates.append(Token(range: range, value: value, utf16Length: result.range.length))
        }

        func rejectMatch(_ result: NSTextCheckingResult) {
            if let range = Range(result.range, in: text) {
                rejectedRanges.append(range)
            }
        }

        func capture(_ result: NSTextCheckingResult, at index: Int) -> Substring? {
            guard index < result.numberOfRanges else { return nil }
            let r = result.range(at: index)
            guard r.location != NSNotFound, let range = Range(r, in: text) else { return nil }
            return text[range]
        }

        // Chinese relative days
        for m in regexChineseRelative.matches(in: text, range: fullRange) {
            guard let range = Range(m.range, in: text) else { continue }
            let day: LocalDay = switch text[range] {
            case "今天": today
            case "明天": today.adding(days: 1)
            case "後天": today.adding(days: 2)
            case "大後天": today.adding(days: 3)
            default: today
            }
            candidates.append(Token(range: range, value: .day(day), utf16Length: m.range.length))
        }

        // Chinese next-week weekdays
        for m in regexChineseNextWeekday.matches(in: text, range: fullRange) {
            if let sym = capture(m, at: 1), let wd = parseChineseWeekday(sym) {
                appendMatch(m, value: .day(nextWeekWeekday(wd, from: today)))
            }
        }

        // Chinese upcoming weekdays
        for m in regexChineseWeekday.matches(in: text, range: fullRange) {
            if let sym = capture(m, at: 1), let wd = parseChineseWeekday(sym) {
                appendMatch(m, value: .day(upcomingWeekday(wd, from: today)))
            }
        }

        // M月D日 / M月D號
        for m in regexChineseMonthDay.matches(in: text, range: fullRange) {
            if let ms = capture(m, at: 1), let ds = capture(m, at: 2),
               let month = int(ms), let day = int(ds),
               let resolved = resolveMonthDay(month: month, day: day, today: today) {
                appendMatch(m, value: .day(resolved))
            }
        }

        // M/D
        for m in regexSlashMonthDay.matches(in: text, range: fullRange) {
            if let ms = capture(m, at: 1), let ds = capture(m, at: 2),
               let month = int(ms), let day = int(ds),
               let resolved = resolveMonthDay(month: month, day: day, today: today) {
                appendMatch(m, value: .day(resolved))
            }
        }

        // English relative days
        for m in regexEnglishRelative.matches(in: text, range: fullRange) {
            if let word = capture(m, at: 1) {
                let day = word.lowercased() == "tomorrow" ? today.adding(days: 1) : today
                appendMatch(m, value: .day(day))
            }
        }

        // English next-week weekdays
        for m in regexEnglishNextWeekday.matches(in: text, range: fullRange) {
            if let word = capture(m, at: 1), let wd = parseEnglishWeekday(word) {
                appendMatch(m, value: .day(nextWeekWeekday(wd, from: today)))
            }
        }

        // English upcoming weekdays
        for m in regexEnglishWeekday.matches(in: text, range: fullRange) {
            if let word = capture(m, at: 1), let wd = parseEnglishWeekday(word) {
                appendMatch(m, value: .day(upcomingWeekday(wd, from: today)))
            }
        }

        // Chinese period + time (上午/早上/中午/下午/晚上 + N點/N點半/N點M分/N:MM)
        for m in regexChinesePeriodTime.matches(in: text, range: fullRange) {
            guard let period = capture(m, at: 1),
                  let hs = capture(m, at: 2),
                  let rawHour = int(hs) else {
                rejectMatch(m)
                continue
            }
            let minute: Int
            if let ms = capture(m, at: 3) {
                guard let parsedMinute = minuteValue(ms) else {
                    rejectMatch(m)
                    continue
                }
                minute = parsedMinute
            } else if capture(m, at: 4) != nil {
                minute = 30
            } else if let ms = capture(m, at: 5) {
                guard let parsedMinute = minuteValue(ms) else {
                    rejectMatch(m)
                    continue
                }
                minute = parsedMinute
            } else {
                minute = 0
            }
            if let hour24 = resolveChinesePeriodHour(period: period, hour: rawHour) {
                appendMatch(m, value: .minute(hour24 * 60 + minute))
            } else {
                rejectMatch(m)
            }
        }

        // Bare Chinese N點 / N點半 / N點M分
        for m in regexChineseBareOClock.matches(in: text, range: fullRange) {
            guard let hs = capture(m, at: 1),
                  let hour = int(hs),
                  (0...23).contains(hour) else { continue }
            let minute: Int
            if capture(m, at: 2) != nil {
                minute = 30
            } else if let ms = capture(m, at: 3) {
                guard let parsedMinute = minuteValue(ms) else { continue }
                minute = parsedMinute
            } else {
                minute = 0
            }
            appendMatch(m, value: .minute(hour * 60 + minute))
        }

        // English am/pm (at 3pm, 3:30pm, etc.)
        for m in regexEnglishAmPm.matches(in: text, range: fullRange) {
            guard let hs = capture(m, at: 1),
                  let rawHour = int(hs),
                  (1...12).contains(rawHour),
                  let meridiem = capture(m, at: 3) else {
                rejectMatch(m)
                continue
            }
            let minute: Int
            if let ms = capture(m, at: 2) {
                guard let parsedMinute = int(ms), (0...59).contains(parsedMinute) else {
                    rejectMatch(m)
                    continue
                }
                minute = parsedMinute
            } else {
                minute = 0
            }
            let isPM = meridiem.lowercased() == "pm"
            let hour24: Int
            if isPM {
                hour24 = rawHour == 12 ? 12 : rawHour + 12
            } else {
                hour24 = rawHour == 12 ? 0 : rawHour
            }
            appendMatch(m, value: .minute(hour24 * 60 + minute))
        }

        // 24-hour / colon time (at 15:00, 15:00)
        for m in regexColonTime.matches(in: text, range: fullRange) {
            guard let hs = capture(m, at: 1),
                  let ms = capture(m, at: 2),
                  let hour = int(hs),
                  let minute = int(ms),
                  (0...23).contains(hour),
                  (0...59).contains(minute) else { continue }
            appendMatch(m, value: .minute(hour * 60 + minute))
        }

        if !rejectedRanges.isEmpty {
            candidates.removeAll { token in
                rejectedRanges.contains { $0.overlaps(token.range) }
            }
        }

        // Sort earliest first, longest match first on ties, then pick non-overlapping tokens.
        candidates.sort { a, b in
            if a.range.lowerBound != b.range.lowerBound {
                return a.range.lowerBound < b.range.lowerBound
            }
            return a.utf16Length > b.utf16Length
        }

        var picked: [Token] = []
        for token in candidates {
            if let last = picked.last, token.range.lowerBound < last.range.upperBound {
                continue
            }
            picked.append(token)
        }
        return picked
    }

    // MARK: - Date & Time Resolution

    /// Upcoming occurrence of `targetWeekday` (0 = Sun ... 6 = Sat) on or after `today`.
    /// Today rule: if `today.weekday == targetWeekday`, returns `today` (+0 days).
    private static func upcomingWeekday(_ targetWeekday: Int, from today: LocalDay) -> LocalDay {
        let delta = (targetWeekday - today.weekday + 7) % 7
        return today.adding(days: delta)
    }

    /// Weekday in the next Monday-first calendar week (`LocalDay.nextMonday + isoOffset`).
    private static func nextWeekWeekday(_ targetWeekday: Int, from today: LocalDay) -> LocalDay {
        let isoOffset = targetWeekday == 0 ? 6 : targetWeekday - 1
        return today.nextMonday.adding(days: isoOffset)
    }

    /// ICU `\d` also matches full-width digits, which `Int(_:)` rejects.
    private static func int(_ s: Substring) -> Int? {
        Int(String(s).applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? "")
    }

    /// Minutes capture: `30` or `30分`; nil when not a valid 0...59.
    private static func minuteValue(_ s: Substring) -> Int? {
        int(s.filter { $0 != "分" }).flatMap { (0...59).contains($0) ? $0 : nil }
    }

    private static func parseChineseWeekday(_ symbol: Substring) -> Int? {
        switch symbol {
        case "日", "天": 0
        case "一": 1
        case "二": 2
        case "三": 3
        case "四": 4
        case "五": 5
        case "六": 6
        default: nil
        }
    }

    private static func parseEnglishWeekday(_ word: Substring) -> Int? {
        switch word.lowercased().prefix(3) {
        case "sun": 0
        case "mon": 1
        case "tue": 2
        case "wed": 3
        case "thu": 4
        case "fri": 5
        case "sat": 6
        default: nil
        }
    }

    private static func resolveMonthDay(month: Int, day: Int, today: LocalDay) -> LocalDay? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        // Advance up to 8 years so Feb 29 finds the next leap year even across non-leap century boundaries.
        for offset in 0...8 {
            let year = today.year + offset
            let probe = LocalDay(year: year, month: month, day: 1)
            guard day <= probe.daysInMonth else { continue }
            let candidate = LocalDay(year: year, month: month, day: day)
            if candidate >= today {
                return candidate
            }
        }
        return nil
    }

    private static func resolveChinesePeriodHour(period: Substring, hour: Int) -> Int? {
        switch period {
        case "上午", "早上":
            if (0...11).contains(hour) { return hour }
            if hour == 12 { return 0 }
            return nil
        case "中午":
            if hour == 11 || hour == 12 { return hour }
            if (1...2).contains(hour) { return hour + 12 }
            return nil
        case "下午":
            if (1...11).contains(hour) { return hour + 12 }
            if (12...23).contains(hour) { return hour }
            return nil
        case "晚上":
            if (1...11).contains(hour) { return hour + 12 }
            if hour == 12 { return 24 }
            if (13...23).contains(hour) { return hour }
            return nil
        default:
            return nil
        }
    }

    // MARK: - Title Cleanup

    private static func removeSpan(_ range: Range<String.Index>, from text: String) -> String {
        let before = text[..<range.lowerBound]
        let after = text[range.upperBound...]

        let hadGap = (before.last?.isWhitespace ?? false) || (after.first?.isWhitespace ?? false)
        let left = before.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = after.trimmingCharacters(in: .whitespacesAndNewlines)

        if left.isEmpty { return right }
        if right.isEmpty { return left }
        let joinWithSpace = hadGap || (left.last?.isASCII == true && right.first?.isASCII == true)
        return joinWithSpace ? "\(left) \(right)" : "\(left)\(right)"
    }
}
