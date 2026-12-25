import Foundation

/// Visual icon for a paid subscription task: either an emoji or a base64-encoded
/// JPEG thumbnail (at most `Subscription.maxImageBase64Length` characters).
public enum SubscriptionIcon: Hashable, Sendable {
    case emoji(String)
    case image(String)
}

extension SubscriptionIcon: Codable {
    private enum CodingKeys: String, CodingKey {
        case emoji, image
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: DynamicKey.self)
        guard raw.allKeys.count == 1, let key = raw.allKeys.first else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "SubscriptionIcon must contain exactly one of 'emoji' or 'image'"
                )
            )
        }
        switch key.stringValue {
        case CodingKeys.emoji.rawValue:
            self = .emoji(try raw.decode(String.self, forKey: key))
        case CodingKeys.image.rawValue:
            self = .image(try raw.decode(String.self, forKey: key))
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Unknown SubscriptionIcon key '\(key.stringValue)'"
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .emoji(let value):
            try container.encode(value, forKey: .emoji)
        case .image(let value):
            try container.encode(value, forKey: .image)
        }
    }
}

/// Paid-service subscription metadata stored as a single LWW JSON string in `task.subscription`.
public struct Subscription: Codable, Hashable, Sendable {
    public static let maxAmountLength = 20
    public static let maxImageBase64Length = 40_000
    public static let maxEmojiUTF8Length = 64

    /// Non-negative decimal string (never computed with floating-point arithmetic).
    public var amount: String
    /// Uppercase 3-letter ISO 4217 currency code (e.g. "TWD", "USD").
    public var currency: String
    /// Optional emoji or base64 JPEG icon.
    public var icon: SubscriptionIcon?

    public init(amount: String, currency: String, icon: SubscriptionIcon? = nil) {
        self.amount = amount
        self.currency = currency
        self.icon = icon
    }

    /// Exact `Decimal` value of `amount`, or `nil` if `amount` is not a valid non-negative decimal string.
    public var decimalAmount: Decimal? {
        guard Self.isValidAmount(amount) else { return nil }
        return Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static let jsonEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    public static func isValidAmount(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard !bytes.isEmpty, bytes.count <= maxAmountLength else { return false }
        let dot = UInt8(ascii: ".")
        let zero = UInt8(ascii: "0")
        let nine = UInt8(ascii: "9")
        let parts = bytes.split(separator: dot, maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let intPart = parts[0]
        guard !intPart.isEmpty, intPart.allSatisfy({ $0 >= zero && $0 <= nine }) else { return false }
        if intPart.count > 1 && intPart[intPart.startIndex] == zero { return false }
        if parts.count == 2 {
            let fracPart = parts[1]
            guard !fracPart.isEmpty, fracPart.allSatisfy({ $0 >= zero && $0 <= nine }) else { return false }
        }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")) != nil
    }

    public static func isValidCurrency(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return bytes.count == 3 && bytes.allSatisfy { $0 >= UInt8(ascii: "A") && $0 <= UInt8(ascii: "Z") }
    }

    public static func isValidBase64Image(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard !bytes.isEmpty, bytes.count <= maxImageBase64Length, bytes.count % 4 == 0 else { return false }
        func isBase64DataByte(_ b: UInt8) -> Bool {
            (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z"))
                || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z"))
                || (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
                || b == UInt8(ascii: "+")
                || b == UInt8(ascii: "/")
        }
        let eq = UInt8(ascii: "=")
        let n = bytes.count
        var padding = 0
        if bytes[n - 1] == eq {
            padding = 1
            if bytes[n - 2] == eq { padding = 2 }
        }
        let dataLen = n - padding
        guard dataLen >= 2 else { return false }
        for i in 0..<dataLen {
            guard isBase64DataByte(bytes[i]) else { return false }
        }
        guard let decoded = Data(base64Encoded: value), !decoded.isEmpty else { return false }
        return true
    }

    private static let blankEmojiScalars: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        set.insert(charactersIn: "\u{0085}\u{200B}\u{FEFF}")
        return set
    }()

    public static func isValidEmoji(_ value: String) -> Bool {
        !value.trimmingCharacters(in: blankEmojiScalars).isEmpty
            && value.utf8.count <= maxEmojiUTF8Length
    }

    public func validate() throws {
        guard Self.isValidAmount(amount) else {
            throw DayDoError.invalid("subscription.amount must be a non-negative decimal string")
        }
        guard Self.isValidCurrency(currency) else {
            throw DayDoError.invalid("subscription.currency must be a 3-letter uppercase ISO 4217 code")
        }
        if let icon {
            switch icon {
            case .emoji(let s):
                guard Self.isValidEmoji(s) else {
                    throw DayDoError.invalid("subscription.icon.emoji must be a non-empty string up to \(Self.maxEmojiUTF8Length) UTF-8 bytes")
                }
            case .image(let b64):
                guard Self.isValidBase64Image(b64) else {
                    throw DayDoError.invalid("subscription.icon.image must be valid base64 up to \(Self.maxImageBase64Length) characters")
                }
            }
        }
    }

    /// Parses a subscription RRULE: only WEEKLY / MONTHLY / YEARLY with optional INTERVAL and UNTIL;
    /// rejects DAILY, BYDAY, BYMONTHDAY, and all unsupported RRULE parts.
    public static func validateRule(_ rrule: String) -> Recurrence? {
        guard let rec = Recurrence(writableRRule: rrule) else { return nil }
        guard rec.frequency == .weekly || rec.frequency == .monthly || rec.frequency == .yearly else {
            return nil
        }
        guard rec.byWeekday.isEmpty && rec.byMonthDay == nil else { return nil }
        return rec
    }

    /// Validates all invariants required for a task that carries `subscription`.
    static func validateTask(
        subscription: Subscription,
        schedule: Schedule?,
        repeatRule: String?,
        repeatFrom: String?,
        status: Int
    ) throws {
        try subscription.validate()
        guard status != 2 else {
            throw DayDoError.invalid("Completed task cannot be a subscription")
        }
        guard let schedule else {
            throw DayDoError.invalid("Subscription task requires a start date")
        }
        guard schedule.isAllDay else {
            throw DayDoError.invalid("Subscription task must be all-day")
        }
        guard !schedule.isMultiDay else {
            throw DayDoError.invalid("Subscription task must be a single all-day date")
        }
        guard let repeatRule, Self.validateRule(repeatRule) != nil else {
            throw DayDoError.invalid("Subscription task requires a WEEKLY, MONTHLY, or YEARLY repeat rule without BYDAY or BYMONTHDAY")
        }
        guard repeatFrom == nil else {
            throw DayDoError.invalid("Subscription task cannot use repeat_from")
        }
    }

    public func encodedJSON() throws -> String {
        try validate()
        let data = try Self.jsonEncoder.encode(self)
        return String(data: data, encoding: .utf8)!
    }

    public static func decodeJSON(_ string: String) -> Subscription? {
        guard let data = string.data(using: .utf8),
              let sub = try? JSONDecoder().decode(Subscription.self, from: data) else {
            return nil
        }
        return (try? sub.validate()) != nil ? sub : nil
    }
}

/// Per-currency monthly billing total (exact `Decimal` arithmetic, no cross-currency conversion).
public struct SubscriptionCurrencyTotal: Hashable, Sendable {
    public var currency: String
    /// Total amount for all billing dates in the calendar month.
    public var total: Decimal
    /// Unbilled portion (`billingDay >= today`, including today's billing).
    public var remaining: Decimal
    /// Billed portion (`billingDay < today`).
    public var billed: Decimal { total - remaining }

    public init(currency: String, total: Decimal, remaining: Decimal) {
        self.currency = currency
        self.total = total
        self.remaining = remaining
    }
}

/// One billing occurrence of a subscription task within a calendar month.
public struct SubscriptionOccurrence: Hashable, Sendable, Identifiable {
    public var task: TodoTask
    public var subscription: Subscription
    public var billingDay: LocalDay
    /// True when `billingDay < today`. Today's occurrence is unbilled (`isBilled == false`).
    public var isBilled: Bool
    /// True when `billingDay == today` ("今天扣款").
    public var isToday: Bool

    public var id: String { "\(task.id)#\(billingDay.description)" }

    public init(task: TodoTask, subscription: Subscription, billingDay: LocalDay, isBilled: Bool, isToday: Bool) {
        self.task = task
        self.subscription = subscription
        self.billingDay = billingDay
        self.isBilled = isBilled
        self.isToday = isToday
    }
}

/// Monthly summary of all subscription billing dates and per-currency totals.
public struct SubscriptionMonthSummary: Hashable, Sendable {
    public var month: LocalDay
    public var totalsByCurrency: [SubscriptionCurrencyTotal]
    public var occurrences: [SubscriptionOccurrence]

    public init(month: LocalDay, totalsByCurrency: [SubscriptionCurrencyTotal], occurrences: [SubscriptionOccurrence]) {
        self.month = month
        self.totalsByCurrency = totalsByCurrency
        self.occurrences = occurrences
    }
}

/// Pure billing-date, reminder, monthly summary, and stop/resume RRULE rules for subscriptions.
/// Shared by `CalendarProjection`, `LocalDayDoAPI.upcomingReminders`, and T2 subscription screens.
public enum SubscriptionSchedule {
    /// Adds `months` to `start`, clamping the day of month to the target month's length
    /// (e.g. Jan 31 + 1 month -> Feb 28/29, Jan 31 + 2 months -> Mar 31).
    static func addingMonthsClamped(_ months: Int, to start: LocalDay) -> LocalDay {
        let totalMonths = (start.year * 12 + (start.month - 1)) + months
        let targetYear = totalMonths >= 0 ? totalMonths / 12 : (totalMonths - 11) / 12
        let targetMonth = (totalMonths - targetYear * 12) + 1
        let maxDay = LocalDay(year: targetYear, month: targetMonth, day: 1).daysInMonth
        return LocalDay(year: targetYear, month: targetMonth, day: min(start.day, maxDay))
    }

    private static func rawBillingDay(start: LocalDay, recurrence: Recurrence, index n: Int) -> LocalDay? {
        guard n >= 0, recurrence.interval >= 1 else { return nil }
        switch recurrence.frequency {
        case .weekly:
            return start.adding(days: n * 7 * recurrence.interval)
        case .monthly:
            return addingMonthsClamped(n * recurrence.interval, to: start)
        case .yearly:
            return addingMonthsClamped(n * 12 * recurrence.interval, to: start)
        case .daily:
            return nil
        }
    }

    /// Lower-bound period index `n` whose billing day is guaranteed to be `<= target` (or `0`).
    private static func initialIndex(start: LocalDay, recurrence: Recurrence, target: LocalDay) -> Int {
        guard target > start else { return 0 }
        switch recurrence.frequency {
        case .weekly:
            let step = 7 * recurrence.interval
            return max(0, start.days(until: target) / step - 1)
        case .monthly:
            let monthsDiff = (target.year - start.year) * 12 + (target.month - start.month)
            return max(0, monthsDiff / recurrence.interval - 1)
        case .yearly:
            let yearsDiff = target.year - start.year
            return max(0, yearsDiff / recurrence.interval - 1)
        case .daily:
            return 0
        }
    }

    /// The `n`-th billing date (`n == 0` is `start`), or `nil` if invalid or past `recurrence.until`.
    public static func billingDay(start: LocalDay, recurrence: Recurrence, index n: Int) -> LocalDay? {
        guard recurrence.frequency != .daily,
              recurrence.byWeekday.isEmpty,
              recurrence.byMonthDay == nil,
              let day = rawBillingDay(start: start, recurrence: recurrence, index: n) else {
            return nil
        }
        if let until = recurrence.until, day > until { return nil }
        return day
    }

    /// Whether the first billing date (`start`) itself is active (i.e. not stopped before `start`).
    public static func includesStartDay(start: LocalDay, rrule: String) -> Bool {
        guard let rec = Subscription.validateRule(rrule) else { return false }
        if let until = rec.until, start > until { return false }
        return true
    }

    /// All billing dates falling inside `range`, always computed from `start` (`n = 0, 1, 2, ...`).
    public static func billingDays(
        start: LocalDay,
        recurrence: Recurrence,
        in range: ClosedRange<LocalDay>,
        cap: Int = CalendarProjection.defaultProjectionCap
    ) -> [LocalDay] {
        guard cap > 0,
              recurrence.frequency != .daily,
              recurrence.byWeekday.isEmpty,
              recurrence.byMonthDay == nil,
              start <= range.upperBound else {
            return []
        }
        let upper = recurrence.until.map { min(range.upperBound, $0) } ?? range.upperBound
        guard start <= upper, range.lowerBound <= upper else { return [] }

        var n = initialIndex(start: start, recurrence: recurrence, target: range.lowerBound)
        var out: [LocalDay] = []
        while out.count < cap, let day = rawBillingDay(start: start, recurrence: recurrence, index: n) {
            if day > upper { break }
            if day >= range.lowerBound {
                out.append(day)
            }
            n += 1
        }
        return out
    }

    /// Convenience overload parsing `rrule` with `Subscription.validateRule`.
    public static func billingDays(
        start: LocalDay,
        rrule: String,
        in range: ClosedRange<LocalDay>,
        cap: Int = CalendarProjection.defaultProjectionCap
    ) -> [LocalDay] {
        guard let rec = Subscription.validateRule(rrule) else { return [] }
        return billingDays(start: start, recurrence: rec, in: range, cap: cap)
    }

    /// Earliest billing date on or after `day`, or `nil` when stopped before any such date.
    public static func nextBillingDay(start: LocalDay, recurrence: Recurrence, onOrAfter day: LocalDay) -> LocalDay? {
        guard recurrence.frequency != .daily,
              recurrence.byWeekday.isEmpty,
              recurrence.byMonthDay == nil else {
            return nil
        }
        if let until = recurrence.until, day > until { return nil }
        var n = initialIndex(start: start, recurrence: recurrence, target: day)
        while let candidate = rawBillingDay(start: start, recurrence: recurrence, index: n) {
            if let until = recurrence.until, candidate > until { return nil }
            if candidate >= day { return candidate }
            n += 1
        }
        return nil
    }

    /// Convenience overload parsing `rrule` with `Subscription.validateRule`.
    public static func nextBillingDay(start: LocalDay, rrule: String, onOrAfter day: LocalDay) -> LocalDay? {
        guard let rec = Subscription.validateRule(rrule) else { return nil }
        return nextBillingDay(start: start, recurrence: rec, onOrAfter: day)
    }

    /// Returns the RRULE with `UNTIL` set to `today` (stopping future renewals while keeping past periods).
    public static func stoppedRRule(_ rrule: String, on today: LocalDay) -> String? {
        guard var rec = Subscription.validateRule(rrule) else { return nil }
        rec.until = today
        return rec.rrule
    }

    /// Returns the RRULE with `UNTIL` removed (resuming renewals from the original `startDay` cadence).
    public static func resumedRRule(_ rrule: String) -> String? {
        guard var rec = Subscription.validateRule(rrule) else { return nil }
        rec.until = nil
        return rec.rrule
    }

    /// Inclusive `UNTIL` day of a subscription RRULE, or `nil` if active/unbounded.
    public static func untilDay(of rrule: String) -> LocalDay? {
        Subscription.validateRule(rrule)?.until
    }

    /// True when the subscription has an `UNTIL` on or before `today`.
    public static func isStopped(_ rrule: String, on today: LocalDay) -> Bool {
        guard let until = untilDay(of: rrule) else { return false }
        return until <= today
    }

    /// Next upcoming reminder occurrence (`fireDate > now`) for one trigger of a subscription task.
    /// Returns `nil` when stopped (`until <= today`) or when no remaining billing period fires after `now`.
    public static func nextReminderFireDate(
        start: LocalDay,
        rrule: String,
        reminder: Reminder,
        after now: Date,
        in timeZone: TimeZone
    ) -> (billingDay: LocalDay, fireDate: Date)? {
        guard let rec = Subscription.validateRule(rrule) else { return nil }
        let today = LocalDay(date: now, in: timeZone)
        if let until = rec.until, until <= today { return nil }

        // Start searching one day before (now - offset) to account for time-of-day and DST shifts.
        let approxAnchor = LocalDay(
            date: now.addingTimeInterval(-TimeInterval(reminder.offsetSeconds)),
            in: timeZone
        ).adding(days: -1)
        let startN = initialIndex(start: start, recurrence: rec, target: approxAnchor)
        var n = startN
        while n - startN < 1000, let occDay = billingDay(start: start, recurrence: rec, index: n) {
            let sched = Schedule(startDay: occDay, timeZone: timeZone.identifier)
            let fire = reminder.fireDate(for: sched)
            if fire > now {
                return (occDay, fire)
            }
            n += 1
        }
        return nil
    }

    /// Aggregates all subscription billing occurrences in `month`'s calendar month, summing amounts
    /// separately per currency using exact `Decimal` arithmetic (`remaining` counts `billingDay >= today`).
    public static func monthSummary(
        tasks: [TodoTask],
        month: LocalDay,
        today: LocalDay
    ) -> SubscriptionMonthSummary {
        let first = month.firstOfMonth
        let last = LocalDay(year: first.year, month: first.month, day: first.daysInMonth)
        let range = first...last

        var totals: [String: (total: Decimal, remaining: Decimal)] = [:]
        var occurrences: [SubscriptionOccurrence] = []

        for task in tasks {
            guard task.deletedAt == nil,
                  !task.isCompleted,
                  let sub = task.subscription,
                  let amount = sub.decimalAmount,
                  let startDay = task.schedule?.startDay,
                  let rrule = task.repeat else {
                continue
            }
            let days = billingDays(start: startDay, rrule: rrule, in: range)
            for day in days {
                let isBilled = day < today
                let isToday = day == today
                var entry = totals[sub.currency] ?? (Decimal.zero, Decimal.zero)
                entry.total += amount
                if !isBilled {
                    entry.remaining += amount
                }
                totals[sub.currency] = entry
                occurrences.append(SubscriptionOccurrence(
                    task: task,
                    subscription: sub,
                    billingDay: day,
                    isBilled: isBilled,
                    isToday: isToday
                ))
            }
        }

        occurrences.sort { a, b in
            if a.billingDay != b.billingDay { return a.billingDay < b.billingDay }
            if a.task.sortKey != b.task.sortKey { return a.task.sortKey < b.task.sortKey }
            return a.task.id < b.task.id
        }
        let sortedTotals = totals.keys.sorted().map { currency in
            let entry = totals[currency]!
            return SubscriptionCurrencyTotal(currency: currency, total: entry.total, remaining: entry.remaining)
        }
        return SubscriptionMonthSummary(month: first, totalsByCurrency: sortedTotals, occurrences: occurrences)
    }

    /// Decision when resuming a stopped subscription so skipped billing periods are never
    /// retroactively counted as past charges.
    public enum ResumeAction: Equatable, Sendable {
        /// No billing date fell strictly between `UNTIL` and `today`; remove `UNTIL` in place.
        case removeUntil(newRRule: String)
        /// At least one billing date fell strictly between `UNTIL` and `today`; keep the
        /// stopped task as history and create a new subscription starting on `today`.
        case createNew(startDay: LocalDay, rrule: String)
    }

    /// Determines whether resuming a stopped subscription can remove `UNTIL` in place or must
    /// preserve the stopped record as history and open a new subscription starting `today`.
    public static func resumeAction(
        start: LocalDay,
        rrule: String,
        today: LocalDay
    ) -> ResumeAction? {
        guard let rec = Subscription.validateRule(rrule),
              let resumed = resumedRRule(rrule) else {
            return nil
        }
        guard let until = rec.until else {
            return .removeUntil(newRRule: resumed)
        }
        let gapStart = until.adding(days: 1)
        let gapEnd = today.adding(days: -1)
        if gapStart <= gapEnd {
            let skipped = billingDays(start: start, rrule: resumed, in: gapStart...gapEnd, cap: 1)
            if !skipped.isEmpty {
                return .createNew(startDay: today, rrule: resumed)
            }
        }
        return .removeUntil(newRRule: resumed)
    }

    /// Standard billing cycles offered in the subscription editor.
    public enum CyclePreset: String, CaseIterable, Identifiable, Hashable, Sendable {
        case weekly = "RRULE:FREQ=WEEKLY"
        case monthly = "RRULE:FREQ=MONTHLY"
        case quarterly = "RRULE:FREQ=MONTHLY;INTERVAL=3"
        case semiannual = "RRULE:FREQ=MONTHLY;INTERVAL=6"
        case yearly = "RRULE:FREQ=YEARLY"

        public var id: String { rawValue }

        public var rrule: String { rawValue }

        public var label: String {
            switch self {
            case .weekly: "每週"
            case .monthly: "每月"
            case .quarterly: "每 3 個月"
            case .semiannual: "每 6 個月"
            case .yearly: "每年"
            }
        }
    }

    public static func cyclePreset(for rrule: String) -> CyclePreset? {
        guard let rec = Subscription.validateRule(rrule) else { return nil }
        switch (rec.frequency, rec.interval) {
        case (.weekly, 1): return .weekly
        case (.monthly, 1): return .monthly
        case (.monthly, 3): return .quarterly
        case (.monthly, 6): return .semiannual
        case (.yearly, 1): return .yearly
        default: return nil
        }
    }

    /// Human-readable Traditional Chinese label for any valid subscription RRULE,
    /// including unlisted stored intervals (e.g. `INTERVAL=2`).
    public static func cycleLabel(for rrule: String) -> String {
        if let preset = cyclePreset(for: rrule) {
            return preset.label
        }
        guard let rec = Subscription.validateRule(rrule) else { return rrule }
        switch rec.frequency {
        case .weekly: return "每 \(rec.interval) 週"
        case .monthly: return "每 \(rec.interval) 個月"
        case .yearly: return "每 \(rec.interval) 年"
        case .daily: return "每日"
        }
    }

    /// Replaces frequency/interval with `newBaseRRule` while preserving any existing `UNTIL`.
    public static func rrulePreservingUntil(from existing: String?, replacingWith newBaseRRule: String) -> String {
        guard var next = Subscription.validateRule(newBaseRRule) else { return newBaseRRule }
        if let existing, let until = untilDay(of: existing) {
            next.until = until
        }
        return next.rrule
    }

    /// Sort mode for the subscription list below the calendar pad.
    public enum SortMode: String, CaseIterable, Hashable, Sendable {
        case date
        case amount

        public var label: String {
            switch self {
            case .date: "依日期"
            case .amount: "依金額"
            }
        }
    }

    public struct CurrencyOccurrenceGroup: Hashable, Sendable, Identifiable {
        public var currency: String
        public var occurrences: [SubscriptionOccurrence]
        public var id: String { currency }

        public init(currency: String, occurrences: [SubscriptionOccurrence]) {
            self.currency = currency
            self.occurrences = occurrences
        }
    }

    public static func sortOccurrences(
        _ occurrences: [SubscriptionOccurrence],
        by mode: SortMode
    ) -> [SubscriptionOccurrence] {
        switch mode {
        case .date:
            return occurrences.sorted { a, b in
                if a.billingDay != b.billingDay { return a.billingDay < b.billingDay }
                if a.task.sortKey != b.task.sortKey { return a.task.sortKey < b.task.sortKey }
                return a.task.id < b.task.id
            }
        case .amount:
            return occurrences.sorted { a, b in
                let ac = a.subscription.currency, bc = b.subscription.currency
                if ac != bc {
                    return (currencyOrderIndex(ac), ac) < (currencyOrderIndex(bc), bc)
                }
                let aAmt = a.subscription.decimalAmount ?? .zero
                let bAmt = b.subscription.decimalAmount ?? .zero
                if aAmt != bAmt { return aAmt > bAmt }
                if a.billingDay != b.billingDay { return a.billingDay < b.billingDay }
                return a.task.id < b.task.id
            }
        }
    }

    /// Groups occurrences by currency (each sorted by descending amount) when sorting by amount
    /// across multiple currencies.
    public static func groupByCurrencyForAmountSort(
        _ occurrences: [SubscriptionOccurrence]
    ) -> [CurrencyOccurrenceGroup] {
        let sorted = sortOccurrences(occurrences, by: .amount)
        var groups: [CurrencyOccurrenceGroup] = []
        for occ in sorted {
            if let last = groups.last, last.currency == occ.subscription.currency {
                groups[groups.count - 1].occurrences.append(occ)
            } else {
                groups.append(CurrencyOccurrenceGroup(currency: occ.subscription.currency, occurrences: [occ]))
            }
        }
        return groups
    }

    /// Next upcoming billing occurrence strictly after `exclusiveAfter` for each active subscription,
    /// used when the current calendar month has no remaining charges.
    public static func upcomingOccurrences(
        tasks: [TodoTask],
        after exclusiveAfter: LocalDay,
        today: LocalDay,
        limit: Int = 12
    ) -> [SubscriptionOccurrence] {
        guard limit > 0 else { return [] }
        let searchFrom = exclusiveAfter.adding(days: 1)
        var out: [SubscriptionOccurrence] = []
        for task in tasks {
            guard task.deletedAt == nil,
                  !task.isCompleted,
                  let sub = task.subscription,
                  let startDay = task.schedule?.startDay,
                  let rrule = task.repeat,
                  !isStopped(rrule, on: today),
                  let nextDay = nextBillingDay(start: startDay, rrule: rrule, onOrAfter: searchFrom) else {
                continue
            }
            out.append(SubscriptionOccurrence(
                task: task,
                subscription: sub,
                billingDay: nextDay,
                isBilled: nextDay < today,
                isToday: nextDay == today
            ))
        }
        return Array(sortOccurrences(out, by: .date).prefix(limit))
    }

    /// Active (non-deleted) subscriptions that have been stopped (`UNTIL <= today`).
    public static func stoppedSubscriptions(from tasks: [TodoTask], today: LocalDay) -> [TodoTask] {
        tasks.filter { task in
            guard task.deletedAt == nil,
                  !task.isCompleted,
                  task.isSubscription,
                  let rrule = task.repeat else {
                return false
            }
            return isStopped(rrule, on: today)
        }
        .sorted { a, b in
            let au = a.repeat.flatMap(untilDay(of:))
            let bu = b.repeat.flatMap(untilDay(of:))
            if au != bu {
                switch (au, bu) {
                case let (l?, r?): return l > r
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): break
                }
            }
            return a.sortKey < b.sortKey
        }
    }

    /// Common currencies ordered with TWD, JPY, USD first as requested.
    public static let commonCurrencies: [(code: String, name: String)] = [
        ("TWD", "新台幣 (TWD)"),
        ("JPY", "日圓 (JPY)"),
        ("USD", "美元 (USD)"),
        ("EUR", "歐元 (EUR)"),
        ("HKD", "港幣 (HKD)"),
        ("GBP", "英鎊 (GBP)"),
        ("CNY", "人民幣 (CNY)"),
        ("KRW", "韓元 (KRW)"),
        ("SGD", "新加坡幣 (SGD)"),
        ("AUD", "澳幣 (AUD)"),
        ("CAD", "加幣 (CAD)"),
        ("CHF", "瑞士法郎 (CHF)"),
    ]

    private static let zeroDecimalCurrencies: Set<String> = [
        "TWD", "JPY", "KRW", "VND", "IDR", "HUF", "CLP", "ISK", "PYG", "UGX", "RWF", "XOF", "XAF", "XPF",
    ]
    private static let threeDecimalCurrencies: Set<String> = [
        "KWD", "BHD", "OMR", "JOD", "TND", "IQD", "LYD",
    ]

    public static func currencyOrderIndex(_ currency: String) -> Int {
        if let idx = commonCurrencies.firstIndex(where: { $0.code == currency }) {
            return idx
        }
        return commonCurrencies.count
    }

    public static func currencyDecimalPlaces(_ currency: String) -> Int {
        if zeroDecimalCurrencies.contains(currency) { return 0 }
        if threeDecimalCurrencies.contains(currency) { return 3 }
        return 2
    }

    public static func currencySymbol(_ currency: String) -> String {
        switch currency {
        case "TWD": "NT$"
        case "JPY": "¥"
        case "USD": "$"
        case "EUR": "€"
        case "GBP": "£"
        case "HKD": "HK$"
        case "CNY": "CN¥"
        case "KRW": "₩"
        case "SGD": "S$"
        case "AUD": "A$"
        case "CAD": "C$"
        case "CHF": "CHF "
        default: "\(currency) "
        }
    }

    /// Formats a `Decimal` amount using exact decimal arithmetic and currency-appropriate
    /// fraction digits (none for TWD/JPY, 2 for USD/EUR/etc.).
    public static func formatAmount(_ amount: Decimal, currency: String) -> String {
        let decimals = currencyDecimalPlaces(currency)
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.decimalSeparator = "."
        formatter.minimumFractionDigits = decimals
        // Never round what was entered: NT$99.5 must not show as NT$100.
        formatter.maximumFractionDigits = max(decimals, -amount.exponent)
        let number = NSDecimalNumber(decimal: amount)
        let body = formatter.string(from: number) ?? number.stringValue
        return currencySymbol(currency) + body
    }

    /// A stored amount as `parseAmount` reads it back in `locale` ("19.99" → "19,99" where a dot groups digits).
    public static func amountInputText(_ stored: String, locale: Locale = .current) -> String {
        stored.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }

    /// Parses user-entered amount text using the active locale's decimal separator (also accepting `.`),
    /// returning a canonical dot-decimal string validated by `Subscription.isValidAmount`.
    public static func parseAmount(_ raw: String, locale: Locale = .current) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "")
        let decSep = locale.decimalSeparator ?? "."
        let grpSep = locale.groupingSeparator
        if let grpSep, grpSep != decSep {
            s = s.replacingOccurrences(of: grpSep, with: "")
        }
        if decSep != "." {
            if s.contains(decSep) {
                s = s.replacingOccurrences(of: decSep, with: ".")
            }
        }
        // Reject negative signs or scientific notation explicitly.
        guard !s.hasPrefix("-"), !s.hasPrefix("+") else { return nil }
        if s.hasPrefix(".") {
            s = "0" + s
        }
        let parts = s.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let intDigits = String(parts[0])
        guard !intDigits.isEmpty, intDigits.allSatisfy(\.isASCII), intDigits.allSatisfy(\.isNumber) else {
            return nil
        }
        let trimmedInt = String(intDigits.drop(while: { $0 == "0" }))
        let normalizedInt = trimmedInt.isEmpty ? "0" : trimmedInt
        let canonical: String
        if parts.count == 2 {
            let fracDigits = String(parts[1])
            guard !fracDigits.isEmpty, fracDigits.allSatisfy(\.isASCII), fracDigits.allSatisfy(\.isNumber) else {
                return nil
            }
            canonical = "\(normalizedInt).\(fracDigits)"
        } else {
            canonical = normalizedInt
        }
        return Subscription.isValidAmount(canonical) ? canonical : nil
    }

    /// Stable FNV-1a 64-bit hash used for deterministic icon tilt and fallback colors.
    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    private static let tiltAngles: [Double] = [-5.5, -4.2, -2.8, 2.8, 4.2, 5.5]

    /// Stable slight tilt angle in degrees per subscription task (never random per render).
    public static func stableTiltDegrees(for taskId: String) -> Double {
        let h = fnv1a(taskId)
        return tiltAngles[Int(h % UInt64(tiltAngles.count))]
    }

    /// Stable palette index for first-letter fallback icon color.
    public static func fallbackColorIndex(for title: String, paletteCount: Int) -> Int {
        guard paletteCount > 0 else { return 0 }
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Int(fnv1a(key) % UInt64(paletteCount))
    }

    /// Formats a billing date for subscription rows, e.g. `"明天 · 1月18日 週一"` or `"1月18日 週一"`.
    public static func relativeBillingDateText(_ day: LocalDay, today: LocalDay) -> String {
        let weekday = "週" + LocalDay.weekdaySymbols[day.weekday]
        let datePart = day.year == today.year
            ? "\(day.month)月\(day.day)日 \(weekday)"
            : "\(day.year)年\(day.month)月\(day.day)日 \(weekday)"
        let diff = today.days(until: day)
        switch diff {
        case 0: return "今天 · \(datePart)"
        case 1: return "明天 · \(datePart)"
        case -1: return "昨天 · \(datePart)"
        default: return datePart
        }
    }

    /// VoiceOver label for a calendar day cell with one or more subscription charges,
    /// e.g. `"1月15日，Spotify，已扣款"`.
    public static func dayCellAccessibilityLabel(
        day: LocalDay,
        occurrences: [SubscriptionOccurrence],
        isToday: Bool
    ) -> String {
        var parts = ["\(day.month)月\(day.day)日"]
        if isToday { parts.append("今天") }
        for occ in occurrences {
            parts.append(occ.task.title)
            if occ.isBilled {
                parts.append("已扣款")
            } else if occ.isToday {
                parts.append("今天扣款")
            }
        }
        return parts.joined(separator: "，")
    }
}
