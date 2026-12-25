import Foundation

/// Calendar view mode stored under the `calendarViewMode` AppStorage key.
public enum CalMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case list, year, month, week, threeDay, day

    public var id: String { rawValue }

    public var dayCount: Int {
        switch self {
        case .week: 7
        case .threeDay: 3
        default: 1
        }
    }
}

/// Pure calendar projection rules shared across calendar views:
/// viewport geometry/navigation, per-day dot colours, yearly busy days,
/// and time-grid layout data.
public enum CalendarProjection {
    public static let fallbackDotColor = "#5B6461"
    /// Default per-task cap for projected future occurrences (covers a full leap year of daily repeats).
    public static let defaultProjectionCap = 400
    /// Dimmed opacity for projected future occurrences shared by calendar and widget views.
    public static let projectedOccurrenceOpacity = 0.65

    /// Stable identity for a specific occurrence of a task on its `startDay`.
    /// Distinguishes projected future occurrences from the stored occurrence (which share `task.id`).
    public struct ProjectedKey: Hashable, Sendable {
        public var taskId: String
        public var startDay: LocalDay

        public init(taskId: String, startDay: LocalDay) {
            self.taskId = taskId
            self.startDay = startDay
        }

        public init?(_ task: TodoTask) {
            guard let startDay = task.schedule?.startDay else { return nil }
            self.init(taskId: task.id, startDay: startDay)
        }

        public var idString: String { "\(taskId)#\(startDay.description)" }
    }

    /// Calendar tasks merged with projected future occurrences and the keys of projected items.
    public struct LoadedTasks: Equatable, Sendable {
        public var tasks: [TodoTask]
        public var projectedKeys: Set<ProjectedKey>

        public init(tasks: [TodoTask] = [], projectedKeys: Set<ProjectedKey> = []) {
            self.tasks = tasks
            self.projectedKeys = projectedKeys
        }

        public func isProjected(_ task: TodoTask) -> Bool {
            guard let key = ProjectedKey(task) else { return false }
            return projectedKeys.contains(key)
        }
    }

    /// Stable per-occurrence identifier (`task.id` + `schedule.startDay`) for SwiftUI lists
    /// where multiple occurrences of the same repeating task can coexist.
    public static func occurrenceID(for task: TodoTask) -> String {
        guard let startDay = task.schedule?.startDay else { return task.id }
        return "\(task.id)#\(startDay.description)"
    }

    public static func projectedKeys(for tasks: [TodoTask]) -> Set<ProjectedKey> {
        Set(tasks.compactMap(ProjectedKey.init))
    }

    /// Expands active repeating tasks into future occurrences overlapping `range`, excluding each
    /// task's stored occurrence. Preserves duration, multi-day spans, and wall-clock minutes via
    /// `Schedule.moved(to:)` (`LocalDay` + wall-clock minutes, never midnight + elapsed offset).
    /// Respects `UNTIL`, skips `repeatFrom == "completion"`, and caps projections per task at `cap`.
    public static func projectedOccurrences(
        of tasks: [TodoTask],
        in range: ClosedRange<LocalDay>,
        cap: Int = defaultProjectionCap
    ) -> [TodoTask] {
        guard cap > 0 else { return [] }
        var out: [TodoTask] = []
        // Bounded catch-up chunks over Recurrence.nextOccurrence (maxCatchUp = 1000 per call)
        // so tasks whose stored start is several years before `range` still project cleanly.
        let maxCatchUpChunks = 20

        for task in tasks {
            guard !task.isCompleted,
                  task.deletedAt == nil,
                  let sched = task.schedule,
                  sched.startDay <= range.upperBound,
                  let rrule = task.repeat else {
                continue
            }

            if task.isSubscription {
                let days = SubscriptionSchedule.billingDays(
                    start: sched.startDay,
                    rrule: rrule,
                    in: range,
                    cap: cap + 1
                ).filter { $0 > sched.startDay }.prefix(cap)
                for occDay in days {
                    let shifted = Schedule.allDay(occDay)
                    var copy = task
                    copy.schedule = shifted
                    if task.start != nil {
                        copy.start = shifted.apiStart
                        copy.due = shifted.apiDue
                    }
                    out.append(copy)
                }
                continue
            }

            guard task.repeatFrom != "completion",
                  let recurrence = Recurrence(rrule: rrule) else {
                continue
            }

            // API schedules are localized to the device zone; the rule repeats in the stored zone
            // (as completeTask does), so expand there and convert each occurrence back.
            let origin = task.timeZone.flatMap(TimeZone.init(identifier:)).map { sched.localized(to: $0) } ?? sched
            let spanDays = max(0, origin.startDay.days(until: origin.lastDay))
            // One extra day of slack: converting back to the device zone can shift a day either way.
            let earliestStart = range.lowerBound.adding(days: -spanDays - 1)

            var candidate = recurrence.nextOccurrence(after: origin.startDay, notBefore: earliestStart)
            var chunks = 0
            while let c = candidate, c < earliestStart, chunks < maxCatchUpChunks {
                if let until = recurrence.until, c > until {
                    candidate = nil
                    break
                }
                guard let next = recurrence.nextOccurrence(after: c, notBefore: earliestStart),
                      next > c else {
                    candidate = nil
                    break
                }
                candidate = next
                chunks += 1
            }

            var emitted = 0
            while let occDay = candidate, occDay <= range.upperBound.adding(days: 1), emitted < cap {
                if let until = recurrence.until, occDay > until { break }
                if occDay >= earliestStart {
                    let shifted = origin.moved(to: occDay).localized(to: sched.zone)
                    if shifted.overlaps(range.lowerBound, range.upperBound) {
                        var copy = task
                        copy.schedule = shifted
                        if task.start != nil {
                            copy.start = shifted.apiStart
                            copy.due = shifted.apiDue
                        }
                        out.append(copy)
                        emitted += 1
                    }
                }
                let next = recurrence.next(after: occDay)
                guard next > occDay else { break }
                candidate = next
            }
        }
        return out
    }

    /// Loads stored tasks overlapping `range` (honoring `projectId`, `memberId`, and `includeCompleted`)
    /// plus projected future occurrences of active repeating tasks starting on or before `range.upperBound`.
    public static func loadTasks(
        from api: any DayDoAPI,
        in range: ClosedRange<LocalDay>,
        projectId: String? = nil,
        includeCompleted: Bool,
        memberId: String? = nil,
        cap: Int = defaultProjectionCap
    ) async throws -> LoadedTasks {
        let baseTasks: [TodoTask]
        let repeatingSources: [TodoTask]
        if includeCompleted {
            async let inRange = api.listTasks(TaskQuery(
                projectId: projectId,
                from: range.lowerBound,
                to: range.upperBound,
                includeCompleted: true,
                memberId: memberId
            ))
            async let active = api.listTasks(TaskQuery(
                projectId: projectId,
                includeCompleted: false,
                memberId: memberId
            ))
            (baseTasks, repeatingSources) = try await (inRange, active)
        } else {
            let active = try await api.listTasks(TaskQuery(
                projectId: projectId,
                includeCompleted: false,
                memberId: memberId
            ))
            baseTasks = active.filter { $0.schedule?.overlaps(range.lowerBound, range.upperBound) ?? false }
            repeatingSources = active
        }
        let candidates = repeatingSources.filter {
            guard $0.repeat != nil, let startDay = $0.schedule?.startDay else { return false }
            return startDay <= range.upperBound
        }
        let projected = projectedOccurrences(of: candidates, in: range, cap: cap)
        // Order active real tasks ahead of projected occurrences and completed tasks so real items win tie lanes.
        let activeBase = baseTasks.filter { task in
            guard !task.isCompleted else { return false }
            if task.isSubscription {
                guard let startDay = task.schedule?.startDay, let rrule = task.repeat else { return false }
                return SubscriptionSchedule.includesStartDay(start: startDay, rrule: rrule)
            }
            return true
        }
        let completedBase = baseTasks.filter(\.isCompleted)
        return LoadedTasks(
            tasks: activeBase + projected + completedBase,
            projectedKeys: projectedKeys(for: projected)
        )
    }

    /// Direction of an iPad calendar pinch gesture.
    public enum PinchDirection: Equatable, Sendable {
        /// Fingers spread apart (scale >= `pinchSpreadThreshold`): month -> week -> day.
        case spread
        /// Fingers pinch together (scale <= `pinchInThreshold`): day -> week -> month.
        case pinchIn
    }

    public static let pinchSpreadThreshold: Double = 1.25
    public static let pinchInThreshold: Double = 0.80

    /// Maps a pinch gesture's cumulative scale to a single step direction once it crosses
    /// the spread or pinch-in threshold.
    public static func pinchDirection(forScale scale: Double) -> PinchDirection? {
        if scale >= pinchSpreadThreshold { return .spread }
        if scale <= pinchInThreshold { return .pinchIn }
        return nil
    }

    /// Modes that participate in iPad pinch stepping (`month`, `week`, `day`).
    public static func canPinch(in mode: CalMode) -> Bool {
        mode == .month || mode == .week || mode == .day
    }

    /// Single-step mode transition for iPad calendar pinch gestures:
    /// spread steps month -> week -> day; pinch-in steps day -> week -> month.
    public static func pinchTarget(from mode: CalMode, direction: PinchDirection) -> CalMode? {
        switch (mode, direction) {
        case (.month, .spread): .week
        case (.week, .spread): .day
        case (.day, .pinchIn): .week
        case (.week, .pinchIn): .month
        default: nil
        }
    }

    /// Calendar viewport state (mode, selected day, shown month, collapsed list grid).
    public struct Viewport: Equatable, Sendable {
        public var mode: CalMode
        public var selected: LocalDay
        public var shownMonth: LocalDay
        public var collapsed: Bool

        public init(mode: CalMode, selected: LocalDay, shownMonth: LocalDay, collapsed: Bool = false) {
            self.mode = mode
            self.selected = selected
            self.shownMonth = shownMonth
            self.collapsed = collapsed
        }

        /// Visible day columns for time-grid modes (`week`, `threeDay`, `day`);
        /// empty for `list`, `month`, and `year`.
        public var visibleDays: [LocalDay] {
            switch mode {
            case .week:
                let start = selected.startOfWeek
                return (0..<7).map { start.adding(days: $0) }
            case .threeDay:
                return (0..<3).map { selected.adding(days: $0) }
            case .day:
                return [selected]
            case .list, .month, .year:
                return []
            }
        }

        /// Inclusive task query range covering this viewport.
        public func queryRange(monthGridDays: [LocalDay]? = nil) -> ClosedRange<LocalDay> {
            switch mode {
            case .year:
                return LocalDay(year: shownMonth.year, month: 1, day: 1)...LocalDay(year: shownMonth.year, month: 12, day: 31)
            case .week:
                let start = selected.startOfWeek
                return start...start.adding(days: 6)
            case .threeDay:
                return selected...selected.adding(days: 2)
            case .day:
                return selected...selected
            case .month:
                // Two months each way: a second turn, held before the first has settled, already uncovers that far.
                let previous = MonthLayout.gridDays(for: shownMonth.adding(months: -2))
                let next = MonthLayout.gridDays(for: shownMonth.adding(months: 2))
                return previous.first!...next.last!
            case .list:
                let grid = (monthGridDays?.isEmpty == false) ? monthGridDays! : MonthLayout.gridDays(for: shownMonth)
                return grid.first!...grid.last!
            }
        }

        /// Returns the viewport shifted by `direction` pages (+1 next, -1 previous).
        public func shifted(by direction: Int) -> Viewport {
            var next = self
            switch mode {
            case .list where collapsed:
                let target = selected.adding(days: 7 * direction)
                next.selected = target
                next.shownMonth = target.firstOfMonth
            case .list, .month:
                let target = shownMonth.adding(months: direction)
                next.shownMonth = target
                next.selected = target
            case .year:
                next.shownMonth = shownMonth.adding(months: 12 * direction)
            case .week, .threeDay, .day:
                let target = selected.adding(days: mode.dayCount * direction)
                next.selected = target
                next.shownMonth = target.firstOfMonth
            }
            return next
        }

        /// Returns the viewport a widget deep link lands on: `day` selected in its month. `dayView`
        /// (the "+N" badges) always opens the day view; otherwise the mode stays, except the year
        /// view, which can't show a selected day and falls back to `overview`.
        public func landing(on day: LocalDay, dayView: Bool, overview: CalMode) -> Viewport {
            var next = self
            next.selected = day
            next.shownMonth = day.firstOfMonth
            if dayView {
                next.mode = .day
            } else if mode == .year {
                next.mode = overview
            }
            return next
        }

        /// Returns the viewport updated for switching to `targetMode`.
        /// When entering `.list`:
        /// - From `.year`, prefer `shownMonth` (year shifts move `shownMonth` without moving
        ///   `selected`), aligning `selected` to `shownMonth.firstOfMonth` if outside it.
        /// - From any other mode, prefer `selected` and align `shownMonth` to `selected.firstOfMonth`.
        public func switchingMode(to targetMode: CalMode) -> Viewport {
            var next = self
            next.mode = targetMode
            if targetMode == .list {
                if mode == .year {
                    let monthFirst = shownMonth.firstOfMonth
                    next.shownMonth = monthFirst
                    if selected.year != monthFirst.year || selected.month != monthFirst.month {
                        next.selected = monthFirst
                    }
                } else {
                    next.shownMonth = selected.firstOfMonth
                }
            }
            return next
        }
    }

    /// Optimistic schedule override applied to a single task before a drag-move reload settles.
    public struct ScheduleOverride: Hashable, Sendable {
        public var taskId: String
        public var schedule: Schedule

        public init(taskId: String, schedule: Schedule) {
            self.taskId = taskId
            self.schedule = schedule
        }
    }

    public struct TimeGridAllDayItem: Hashable, Sendable {
        public var task: TodoTask
        public var firstColumn: Int
        public var lastColumn: Int
        public var lane: Int

        public init(task: TodoTask, firstColumn: Int, lastColumn: Int, lane: Int) {
            self.task = task
            self.firstColumn = firstColumn
            self.lastColumn = lastColumn
            self.lane = lane
        }
    }

    public struct TimeGridData: Hashable, Sendable {
        public var displayedTasks: [TodoTask]
        public var allDayItems: [TimeGridAllDayItem]
        public var blocksByDay: [[DayLayout.Block]]
        /// Preview keys after a pending move: a moved original on a preview's day is real, not a preview.
        public var projectedKeys: Set<ProjectedKey>

        public init(displayedTasks: [TodoTask], allDayItems: [TimeGridAllDayItem], blocksByDay: [[DayLayout.Block]], projectedKeys: Set<ProjectedKey> = []) {
            self.displayedTasks = displayedTasks
            self.allDayItems = allDayItems
            self.blocksByDay = blocksByDay
            self.projectedKeys = projectedKeys
        }
    }

    /// Per-day dot colours for the list-mode date grid: honours the loaded task
    /// list (including completed tasks when loaded), ordering active colours
    /// before completed ones, at most `maxPerDay` distinct colours per day,
    /// falling back to `fallbackColor`, clipped to `gridDays.first...gridDays.last`.
    public static func dayDotColors(
        tasks: [TodoTask],
        gridDays: [LocalDay],
        projectColors: [String: String],
        fallbackColor: String = fallbackDotColor,
        maxPerDay: Int = 3
    ) -> [LocalDay: [String]] {
        guard let gridFirst = gridDays.first, let gridLast = gridDays.last, maxPerDay > 0 else {
            return [:]
        }
        var out: [LocalDay: [String]] = [:]
        // Order active tasks before completed ones (matching WidgetCalendarData.build)
        // so active colours take priority within the per-day cap.
        let ordered = tasks.filter { !$0.isCompleted } + tasks.filter(\.isCompleted)
        for t in ordered {
            guard let s = t.schedule, s.overlaps(gridFirst, gridLast) else { continue }
            let color = projectColors[t.projectId] ?? fallbackColor
            var d = max(s.startDay, gridFirst)
            let end = min(s.lastDay, gridLast)
            while d <= end {
                var colors = out[d] ?? []
                if colors.count < maxPerDay && !colors.contains(color) {
                    colors.append(color)
                    out[d] = colors
                }
                d = d.adding(days: 1)
            }
        }
        return out
    }

    /// Days in `year` that have at least one task (completed included),
    /// with multi-day spans clipped to `year`.
    public static func busyDays(tasks: [TodoTask], year: Int) -> Set<LocalDay> {
        let lower = LocalDay(year: year, month: 1, day: 1)
        let upper = LocalDay(year: year, month: 12, day: 31)
        var result = Set<LocalDay>()
        for t in tasks {
            guard let sch = t.schedule, sch.overlaps(lower, upper) else { continue }
            var d = max(sch.startDay, lower)
            let end = min(sch.lastDay, upper)
            while d <= end {
                result.insert(d)
                d = d.adding(days: 1)
            }
        }
        return result
    }

    /// Time-grid projection: applies an optional pending-move schedule override,
    /// packs all-day items in `MonthLayout`'s span order with no lane cap, and
    /// lays out timed blocks per day via `DayLayout.blocks`.
    public static func timeGridData(
        tasks: [TodoTask],
        days: [LocalDay],
        pendingMove: ScheduleOverride? = nil,
        minDuration: Int = TimeGridDrag.stepMinutes,
        projectedKeys: Set<ProjectedKey> = []
    ) -> TimeGridData {
        let displayed: [TodoTask]
        if let pending = pendingMove {
            displayed = tasks.compactMap { task in
                guard task.id == pending.taskId else { return task }
                if let key = ProjectedKey(task), projectedKeys.contains(key) {
                    // The moved original takes over a preview already on its target day.
                    return key.startDay == pending.schedule.startDay ? nil : task
                }
                var copy = task
                copy.schedule = pending.schedule
                return copy
            }
        } else {
            displayed = tasks
        }

        var allDay: [TimeGridAllDayItem] = []
        if let first = days.first, let last = days.last {
            let maxCol = days.count - 1
            let items = displayed.compactMap { t -> (TodoTask, Schedule)? in
                guard let s = t.schedule, s.isAllDay, s.overlaps(first, last) else { return nil }
                return (t, s)
            }.sorted { LanePacker.spanOrder($0.1, $1.1) }
            let spans: [(task: TodoTask, range: ClosedRange<Int>)] = items.map { t, s in
                let a = max(0, first.days(until: s.startDay))
                let b = min(maxCol, first.days(until: s.lastDay))
                return (t, a...b)
            }
            let packed = LanePacker.pack(spans.map(\.range))
            allDay.reserveCapacity(spans.count)
            for (span, lane) in zip(spans, packed.lanes) {
                guard let lane else { continue }
                allDay.append(TimeGridAllDayItem(
                    task: span.task,
                    firstColumn: span.range.lowerBound,
                    lastColumn: span.range.upperBound,
                    lane: lane
                ))
            }
        }

        let blocksByDay = days.map { DayLayout.blocks(for: displayed, on: $0, minDuration: minDuration) }
        var keys = projectedKeys
        if let pending = pendingMove {
            keys.remove(ProjectedKey(taskId: pending.taskId, startDay: pending.schedule.startDay))
        }
        return TimeGridData(displayedTasks: displayed, allDayItems: allDay, blocksByDay: blocksByDay, projectedKeys: keys)
    }
}

public extension TodoTask {
    /// Per-occurrence identifier (`id` + `schedule.startDay`) safe for multi-day/multi-occurrence `ForEach`.
    var occurrenceID: String { CalendarProjection.occurrenceID(for: self) }
}
