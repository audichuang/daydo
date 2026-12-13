import Foundation

/// The RRULE subset DayDo creates and understands (stored verbatim, so
/// rules written by other clients survive even if we cannot expand them).
public struct Recurrence: Hashable, Sendable {
    public enum Frequency: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    /// Largest `INTERVAL` accepted when writing a rule.
    public static let maxInterval = 999
    /// Catch-up bound for a long-overdue repeating task.
    public static let maxCatchUp = 1000

    public var frequency: Frequency
    public var interval: Int = 1
    /// 0 = Sunday … 6 = Saturday (BYDAY).
    public var byWeekday: [Int] = []
    public var byMonthDay: Int?
    /// Inclusive last calendar day (`UNTIL`), or `nil` when unbounded.
    public var until: LocalDay?

    static let dayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]

    public init(frequency: Frequency, interval: Int = 1, byWeekday: [Int] = [], byMonthDay: Int? = nil, until: LocalDay? = nil) {
        self.frequency = frequency
        self.interval = interval
        self.byWeekday = byWeekday
        self.byMonthDay = byMonthDay
        self.until = until
    }

    private static func parseASCIIUnsignedInt(_ value: String) -> Int? {
        guard !value.isEmpty, value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        return Int(value)
    }

    private static func parseUntil(_ value: String) -> LocalDay? {
        let bytes = Array(value.utf8)
        let isDate = bytes.count == 8
        let isUTCDateTime = bytes.count == 16 && bytes[8] == 84 && bytes[15] == 90 // 'T', 'Z'
        guard isDate || isUTCDateTime else { return nil }
        func digits(_ start: Int, _ len: Int) -> Int? {
            var n = 0
            for i in start..<(start + len) {
                let b = bytes[i]
                guard b >= 48 && b <= 57 else { return nil }
                n = n * 10 + Int(b - 48)
            }
            return n
        }
        if isUTCDateTime {
            // shortcut: date-time UNTIL is truncated to its date, upgrade if other clients write timed UNTIL
            guard let hh = digits(9, 2), (0...23).contains(hh),
                  let mm = digits(11, 2), (0...59).contains(mm),
                  let ss = digits(13, 2), (0...59).contains(ss) else { return nil }
        }
        guard let y = digits(0, 4), y >= 1,
              let m = digits(4, 2), (1...12).contains(m),
              let d = digits(6, 2),
              d >= 1, d <= LocalDay(year: y, month: m, day: 1).daysInMonth else { return nil }
        return LocalDay(year: y, month: m, day: d)
    }

    /// Lenient read parser: ignores unknown parts and ordinal prefixes on `BYDAY`
    /// so rules written elsewhere still repeat, while rejecting `BYMONTHDAY`
    /// values outside `1...31` that would produce invalid dates.
    public init?(rrule: String) {
        var s = rrule
        if s.uppercased().hasPrefix("RRULE:") { s.removeFirst(6) }
        var freq: Frequency?
        for part in s.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "FREQ": freq = Frequency(rawValue: kv[1])
            case "INTERVAL": interval = max(1, Int(kv[1]) ?? 1)
            case "BYDAY":
                let days = kv[1].split(separator: ",").compactMap { Recurrence.dayCodes.firstIndex(of: String($0.suffix(2))) }
                byWeekday = Array(Set(days)).sorted()
            case "BYMONTHDAY":
                guard let n = Int(kv[1]), (1...31).contains(n) else { return nil }
                byMonthDay = n
            case "UNTIL":
                until = Recurrence.parseUntil(kv[1])
            default: break
            }
        }
        guard let freq else { return nil }
        frequency = freq
    }

    /// Strict write parser: accepts only `FREQ`, `INTERVAL` (`1...maxInterval`),
    /// non-ordinal `BYDAY`, single `BYMONTHDAY` (`1...31`), and `UNTIL`.
    public init?(writableRRule rrule: String) {
        var s = rrule
        if s.uppercased().hasPrefix("RRULE:") { s.removeFirst(6) }
        guard !s.isEmpty else { return nil }
        var freq: Frequency?
        var parsedInterval = 1
        var parsedByWeekday: [Int] = []
        var parsedByMonthDay: Int?
        var parsedUntil: LocalDay?
        var seenKeys: Set<String> = []

        for part in s.split(separator: ";", omittingEmptySubsequences: false) {
            guard !part.isEmpty else { return nil }
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kv.count == 2, !kv[0].isEmpty, !kv[1].isEmpty else { return nil }
            let key = String(kv[0]).uppercased()
            let value = String(kv[1]).uppercased()
            guard seenKeys.insert(key).inserted else { return nil }
            switch key {
            case "FREQ":
                guard let f = Frequency(rawValue: value) else { return nil }
                freq = f
            case "INTERVAL":
                guard let n = Recurrence.parseASCIIUnsignedInt(value),
                      (1...Recurrence.maxInterval).contains(n) else { return nil }
                parsedInterval = n
            case "BYDAY":
                let tokens = value.split(separator: ",", omittingEmptySubsequences: false)
                guard !tokens.isEmpty else { return nil }
                var days: [Int] = []
                for token in tokens {
                    guard let idx = Recurrence.dayCodes.firstIndex(of: String(token)) else { return nil }
                    days.append(idx)
                }
                parsedByWeekday = Array(Set(days)).sorted()
            case "BYMONTHDAY":
                guard let n = Recurrence.parseASCIIUnsignedInt(value),
                      (1...31).contains(n) else { return nil }
                parsedByMonthDay = n
            case "UNTIL":
                guard let d = Recurrence.parseUntil(value) else { return nil }
                parsedUntil = d
            default:
                return nil
            }
        }
        guard let freq else { return nil }
        self.init(
            frequency: freq,
            interval: parsedInterval,
            byWeekday: parsedByWeekday,
            byMonthDay: parsedByMonthDay,
            until: parsedUntil
        )
    }

    public var rrule: String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }
        if !byWeekday.isEmpty { parts.append("BYDAY=" + byWeekday.map { Recurrence.dayCodes[$0] }.joined(separator: ",")) }
        if let byMonthDay { parts.append("BYMONTHDAY=\(byMonthDay)") }
        if let until { parts.append(String(format: "UNTIL=%04d%02d%02d", until.year, until.month, until.day)) }
        return "RRULE:" + parts.joined(separator: ";")
    }

    /// First occurrence strictly after `day`.
    public func next(after day: LocalDay) -> LocalDay {
        switch frequency {
        case .daily:
            return day.adding(days: interval)
        case .weekly:
            guard !byWeekday.isEmpty else { return day.adding(days: 7 * interval) }
            var d = day.adding(days: 1)
            for _ in 0..<(7 * interval + 7) {
                // Weeks are anchored on the Sunday of `day`'s week.
                let weeksApart = day.startOfWeek.days(until: d.startOfWeek) / 7
                if byWeekday.contains(d.weekday) && weeksApart % interval == 0 { return d }
                d = d.adding(days: 1)
            }
            return day.adding(days: 7 * interval)
        case .monthly:
            let target = byMonthDay ?? day.day
            var m = day.firstOfMonth
            for _ in 0..<48 {
                m = m.adding(months: interval)
                if target <= m.daysInMonth { return LocalDay(year: m.year, month: m.month, day: target) }
            }
            return day.adding(months: interval)
        case .yearly:
            var y = day.year
            for _ in 0..<8 {
                y += interval
                let first = LocalDay(year: y, month: day.month, day: 1)
                if day.day <= first.daysInMonth { return LocalDay(year: y, month: day.month, day: day.day) }
            }
            return day.adding(months: 12 * interval)
        }
    }

    /// First occurrence strictly after `day` that is on or after `notBefore`, catching up at most
    /// `maxCatchUp` steps; returns `nil` when the next date falls past `until`.
    public func nextOccurrence(after day: LocalDay, notBefore: LocalDay) -> LocalDay? {
        if let until, notBefore > until { return nil }
        var next = self.next(after: day)
        var guardCount = 0
        while next < notBefore && guardCount < Self.maxCatchUp {
            if let until, next > until { return nil }
            next = self.next(after: next)
            guardCount += 1
        }
        if let until, next > until { return nil }
        return next
    }

    /// Short Chinese label used by the date panel.
    public func label(anchor: LocalDay) -> String {
        let every = interval > 1 ? "每 \(interval) " : "每"
        let base: String
        switch frequency {
        case .daily: base = interval > 1 ? "每 \(interval) 天" : "每天"
        case .weekly:
            if byWeekday == [1, 2, 3, 4, 5] && interval == 1 {
                base = "平日"
            } else {
                let days = (byWeekday.isEmpty ? [anchor.weekday] : byWeekday).map { "週" + LocalDay.weekdaySymbols[$0] }.joined(separator: "、")
                base = interval > 1 ? "每 \(interval) 週的\(days)" : "每" + days
            }
        case .monthly: base = "\(every)月 \(byMonthDay ?? anchor.day) 日"
        case .yearly: base = "\(every)年 \(anchor.month) 月 \(anchor.day) 日"
        }
        guard let until else { return base }
        return "\(base)，至 \(until.month)/\(until.day)"
    }

    public static func presets(anchor: LocalDay) -> [Recurrence] {
        [
            Recurrence(frequency: .daily),
            Recurrence(frequency: .weekly, byWeekday: [1, 2, 3, 4, 5]),
            Recurrence(frequency: .weekly, byWeekday: [anchor.weekday]),
            Recurrence(frequency: .monthly, byMonthDay: anchor.day),
            Recurrence(frequency: .yearly),
        ]
    }
}
