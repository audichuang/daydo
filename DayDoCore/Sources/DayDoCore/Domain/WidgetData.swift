import Foundation

/// Deep links produced by home-screen widgets and handled by `DayDoApp`.
public enum WidgetDeepLink: Equatable, Sendable {
    case today
    case compose
    case task(String)
    case calendar(LocalDay?)
    /// Opens `day` in the calendar's day view (the widgets' "+N" overflow badges), whatever mode
    /// the app was on; plain `calendar(day)` keeps the current mode.
    case dayView(LocalDay)
    /// Opens the Tasks tab on list `id` (Today when that list no longer exists).
    case project(String)
    /// Opens the composer with list `projectId` preselected.
    case composeInList(String)

    private static func url(host: String, id: String) -> URL {
        var comps = URLComponents()
        comps.scheme = "daydo"
        comps.host = host
        comps.path = "/\(id)"
        return comps.url!
    }

    public var url: URL {
        switch self {
        case .today:
            return URL(string: "daydo://today")!
        case .compose:
            return URL(string: "daydo://compose")!
        case .task(let id):
            return Self.url(host: "task", id: id)
        case .project(let id):
            return Self.url(host: "project", id: id)
        case .composeInList(let projectId):
            return Self.url(host: "compose", id: projectId)
        case .calendar(let day):
            if let day {
                return URL(string: "daydo://calendar/\(day.description)")!
            }
            return URL(string: "daydo://calendar")!
        case .dayView(let day):
            return URL(string: "daydo://calendar/\(day.description)/day")!
        }
    }

    /// Parses widget deep links (`daydo://today`, `daydo://compose`, `daydo://compose/<projectId>`,
    /// `daydo://task/<id>`, `daydo://project/<id>`, `daydo://calendar`, `daydo://calendar/<yyyy-MM-dd>`, `daydo://calendar/<yyyy-MM-dd>/day`). Invite links
    /// (`daydo://invite/<code>`) are intentionally ignored so
    /// `SyncEngine.parseInviteCode(from:)` handles them exclusively.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == "daydo",
              let host = url.host?.lowercased() else {
            return nil
        }
        let segments = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        switch host {
        case "today":
            guard segments.isEmpty else { return nil }
            self = .today
        case "compose":
            if segments.isEmpty {
                self = .compose
            } else if segments.count == 1 {
                self = .composeInList(segments[0])
            } else {
                return nil
            }
        case "task":
            guard segments.count == 1, !segments[0].isEmpty else { return nil }
            self = .task(segments[0])
        case "project":
            guard segments.count == 1 else { return nil }
            self = .project(segments[0])
        case "calendar":
            if segments.isEmpty {
                self = .calendar(nil)
            } else if segments.count == 1, let day = LocalDay(segments[0]) {
                self = .calendar(day)
            } else if segments.count == 2, segments[1] == "day", let day = LocalDay(segments[0]) {
                self = .dayView(day)
            } else {
                return nil
            }
        default:
            return nil
        }
    }
}

/// Snapshot for the 今日任務 widget (mirrors the App's "今天" smart list) and the configurable 清單 widget.
public struct WidgetTodayData: Equatable, Sendable {
    public struct Item: Hashable, Sendable, Identifiable {
        public var task: TodoTask
        public var isOverdue: Bool
        public var timeLabel: String
        public var isViewer: Bool
        public var id: String { task.id }

        public init(task: TodoTask, isOverdue: Bool, timeLabel: String, isViewer: Bool = false) {
            self.task = task
            self.isOverdue = isOverdue
            self.timeLabel = timeLabel
            self.isViewer = isViewer
        }
    }

    public var today: LocalDay
    public var overdueItems: [Item]
    public var todayItems: [Item]
    public var completedItems: [Item]

    public var allItems: [Item] { overdueItems + todayItems }
    public var displayItems: [Item] { overdueItems + todayItems + completedItems }
    public var totalCount: Int { overdueItems.count + todayItems.count }

    /// Compact summary for iOS Lock Screen accessory widgets (circular, rectangular, inline).
    public struct AccessorySummary: Equatable, Sendable {
        public var headline: String
        public var nextTaskTitle: String?
        public var nextTaskTimeLabel: String
        public var inlineText: String
        public var remainingCount: Int

        public init(
            headline: String,
            nextTaskTitle: String?,
            nextTaskTimeLabel: String,
            inlineText: String,
            remainingCount: Int
        ) {
            self.headline = headline
            self.nextTaskTitle = nextTaskTitle
            self.nextTaskTimeLabel = nextTaskTimeLabel
            self.inlineText = inlineText
            self.remainingCount = remainingCount
        }
    }

    public var accessorySummary: AccessorySummary {
        let count = totalCount
        let first = allItems.first
        return AccessorySummary(
            headline: count > 0 ? "今天剩 \(count) 項" : "今天沒有待辦",
            nextTaskTitle: first?.task.title,
            nextTaskTimeLabel: first?.timeLabel ?? "",
            inlineText: "今天 \(count) 項",
            remainingCount: count
        )
    }

    public init(
        today: LocalDay,
        overdueItems: [Item],
        todayItems: [Item],
        completedItems: [Item] = []
    ) {
        self.today = today
        self.overdueItems = overdueItems
        self.todayItems = todayItems
        self.completedItems = completedItems
    }

    /// Shapes `listSections(scope)` output. `.smart(.today)` keeps only 已逾期／今天／已完成 (today);
    /// any other scope keeps every active date section: overdue goes to `overdueItems`, the rest become
    /// `todayItems` rows labelled with their section title (明天、之後、無日期、"11月18日 週三"…).
    /// A task spanning several date sections is listed once, under its first section.
    /// Their `.completed` section is a history page, not "done today", so it is dropped.
    public static func build(
        sections: [TaskSection],
        today: LocalDay,
        projects: [Project] = [],
        scope: TaskScope = .smart(.today)
    ) -> WidgetTodayData {
        let viewerProjectIds = Set(projects.filter(\.isViewer).map(\.id))
        let isTodayScope = scope == .smart(.today)
        // A multi-day task occurs in every date section it spans; the widget lists it once, under the first.
        var seen = Set<String>()
        func items(_ section: TaskSection, overdue: Bool = false, label: (TodoTask) -> String) -> [Item] {
            section.tasks.filter { !$0.isSubscription && seen.insert($0.id).inserted }.map { t in
                Item(task: t, isOverdue: overdue, timeLabel: label(t), isViewer: viewerProjectIds.contains(t.projectId))
            }
        }
        var overdue: [Item] = []
        var rows: [Item] = []
        var completed: [Item] = []
        for section in sections {
            switch section.kind {
            case .overdue:
                overdue += items(section, overdue: true) { _ in "逾期" }
            case .today:
                rows += items(section) { todayTimeLabel(for: $0.schedule) }
            case .completed:
                if isTodayScope { completed += items(section) { todayTimeLabel(for: $0.schedule) } }
            case .trash:
                break
            default:
                if !isTodayScope { rows += items(section) { _ in section.title } }
            }
        }
        return WidgetTodayData(
            today: today,
            overdueItems: overdue,
            todayItems: rows,
            completedItems: completed
        )
    }

    private static func todayTimeLabel(for schedule: Schedule?) -> String {
        guard let schedule else { return "" }
        if let sm = schedule.startMinute {
            return DateText.hm(sm)
        }
        return schedule.isMultiDay ? "全天" : ""
    }

    public static func load(
        from api: any DayDoAPI,
        today: LocalDay,
        projects: [Project]? = nil,
        scope: TaskScope = .smart(.today)
    ) async throws -> WidgetTodayData {
        let resolvedProjects: [Project]
        let sections: [TaskSection]
        if let projects {
            resolvedProjects = projects
            sections = try await api.listSections(scope, today: today)
        } else {
            async let fetchedSections = api.listSections(scope, today: today)
            async let fetchedProjects = api.listProjects(includeArchived: false)
            (sections, resolvedProjects) = try await (fetchedSections, fetchedProjects)
        }
        return build(sections: sections, today: today, projects: resolvedProjects, scope: scope)
    }

    /// Loads `scope` for today and a midnight-rollover snapshot for tomorrow using
    /// `DayDoAPI.listSections(scope, today:)`.
    public static func loadTimeline(
        from api: any DayDoAPI,
        now: Date,
        timeZone: TimeZone,
        projects: [Project]? = nil,
        scope: TaskScope = .smart(.today)
    ) async throws -> [(date: Date, data: WidgetTodayData)] {
        let today = LocalDay(date: now, in: timeZone)
        let tomorrow = today.adding(days: 1)
        let nextMidnight = tomorrow.date(minute: 0, in: timeZone)

        let resolvedProjects: [Project]
        let todaySections: [TaskSection]
        let tomorrowSections: [TaskSection]
        if let projects {
            resolvedProjects = projects
            async let s0 = api.listSections(scope, today: today)
            async let s1 = api.listSections(scope, today: tomorrow)
            (todaySections, tomorrowSections) = try await (s0, s1)
        } else {
            async let fetchedProjects = api.listProjects(includeArchived: false)
            async let s0 = api.listSections(scope, today: today)
            async let s1 = api.listSections(scope, today: tomorrow)
            (resolvedProjects, todaySections, tomorrowSections) = try await (fetchedProjects, s0, s1)
        }

        let todayData = build(sections: todaySections, today: today, projects: resolvedProjects, scope: scope)
        let tomorrowData = build(sections: tomorrowSections, today: tomorrow, projects: resolvedProjects, scope: scope)
        return [(now, todayData), (nextMidnight, tomorrowData)]
    }
}

/// Applies an interactive widget completion tap with the same stale-state and
/// repeating-occurrence guard semantics as `AppModel.toggleComplete`.
public enum WidgetTaskCompletion {
    /// Returns `true` when the database was mutated, or `false` when the stored
    /// task state no longer matches the widget's expected action/occurrence.
    @discardableResult
    public static func apply(
        api: any DayDoAPI,
        taskId: String,
        targetCompleted: Bool,
        wasRepeating: Bool,
        occurrenceStartDay: String?,
        occurrenceStartMinute: Int?
    ) async throws -> Bool {
        let current = try await api.getTask(id: taskId)
        guard current.deletedAt == nil else { return false }

        if targetCompleted {
            guard !current.isCompleted else { return false }
            if wasRepeating || current.repeat != nil {
                guard current.schedule?.startDay.description == occurrenceStartDay,
                      current.schedule?.startMinute == occurrenceStartMinute else {
                    return false
                }
            }
            let updated = try await api.completeTask(id: taskId, ifUpdatedAt: current.updatedAt)
            return updated.id != current.id || updated.isCompleted || updated.updatedAt != current.updatedAt
        } else {
            guard current.isCompleted else { return false }
            _ = try await api.uncompleteTask(id: taskId)
            return true
        }
    }
}

/// Snapshot for the 今日（依清單） widget. Groups today's (and overdue) tasks
/// by their list, ordered by list `sortKey`.
public struct WidgetTodayByListData: Equatable, Sendable {
    public struct ListGroup: Hashable, Sendable, Identifiable {
        public var projectId: String
        public var projectName: String
        public var projectColorHex: String?
        public var isInbox: Bool
        public var sortKey: String
        public var items: [WidgetTodayData.Item]
        public var completedItems: [WidgetTodayData.Item]
        public var displayItems: [WidgetTodayData.Item] { items + completedItems }
        public var id: String { projectId }

        public init(
            projectId: String,
            projectName: String,
            projectColorHex: String?,
            isInbox: Bool,
            sortKey: String,
            items: [WidgetTodayData.Item],
            completedItems: [WidgetTodayData.Item] = []
        ) {
            self.projectId = projectId
            self.projectName = projectName
            self.projectColorHex = projectColorHex
            self.isInbox = isInbox
            self.sortKey = sortKey
            self.items = items
            self.completedItems = completedItems
        }
    }

    public var today: LocalDay
    public var groups: [ListGroup]
    public var totalCount: Int

    /// Cell count the grid is sized for: lists with active items only, so completed-only lists
    /// never shrink the room for active rows (they just fill leftover cells).
    public var layoutGroupCount: Int {
        let active = groups.filter { !$0.items.isEmpty }.count
        return active == 0 ? groups.count : active
    }

    public init(today: LocalDay, groups: [ListGroup]) {
        self.today = today
        self.groups = groups
        self.totalCount = groups.reduce(0) { $0 + $1.items.count }
    }

    /// Groups overdue, today, and completed-today items from `todayData` by list,
    /// preserving overdue-before-today order inside `items` and keeping `completedItems`
    /// separate so they do not count toward `totalCount` or overflow badges.
    /// Lists with active items sort ahead of completed-only lists, each ordered by `sortKey`.
    public static func build(todayData: WidgetTodayData, projects: [Project]) -> WidgetTodayByListData {
        let projectsById = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        var itemsByProjectId: [String: [WidgetTodayData.Item]] = [:]
        var completedByProjectId: [String: [WidgetTodayData.Item]] = [:]
        var seenSet: Set<String> = []
        var seenOrder: [String] = []
        func note(_ pid: String) {
            if seenSet.insert(pid).inserted {
                seenOrder.append(pid)
            }
        }
        for item in todayData.allItems {
            let pid = item.task.projectId
            note(pid)
            var adjusted = item
            if projectsById[pid]?.isViewer == true {
                adjusted.isViewer = true
            }
            itemsByProjectId[pid, default: []].append(adjusted)
        }
        for item in todayData.completedItems {
            let pid = item.task.projectId
            note(pid)
            var adjusted = item
            if projectsById[pid]?.isViewer == true {
                adjusted.isViewer = true
            }
            completedByProjectId[pid, default: []].append(adjusted)
        }
        var groups: [ListGroup] = seenOrder.compactMap { pid in
            let active = itemsByProjectId[pid] ?? []
            let done = completedByProjectId[pid] ?? []
            guard !active.isEmpty || !done.isEmpty else { return nil }
            let project = projectsById[pid]
            return ListGroup(
                projectId: pid,
                projectName: project?.name ?? "清單",
                projectColorHex: project?.color,
                isInbox: project?.isInbox ?? false,
                sortKey: project?.sortKey ?? "\u{FFFF}",
                items: active,
                completedItems: done
            )
        }
        groups.sort { a, b in
            let aHasActive = !a.items.isEmpty
            let bHasActive = !b.items.isEmpty
            if aHasActive != bHasActive { return aHasActive }
            if a.sortKey != b.sortKey { return a.sortKey < b.sortKey }
            return a.projectId < b.projectId
        }
        return WidgetTodayByListData(today: todayData.today, groups: groups)
    }

    public static func load(from api: any DayDoAPI, today: LocalDay) async throws -> WidgetTodayByListData {
        let projects = try await api.listProjects(includeArchived: false)
        let todayData = try await WidgetTodayData.load(from: api, today: today, projects: projects)
        return build(todayData: todayData, projects: projects)
    }

    public static func loadTimeline(
        from api: any DayDoAPI,
        now: Date,
        timeZone: TimeZone
    ) async throws -> [(date: Date, data: WidgetTodayByListData)] {
        let projects = try await api.listProjects(includeArchived: false)
        let snapshots = try await WidgetTodayData.loadTimeline(from: api, now: now, timeZone: timeZone, projects: projects)
        return snapshots.map { (date: $0.date, data: build(todayData: $0.data, projects: projects)) }
    }
}

/// Snapshot for the 下一個行程 widget (timed upcoming/ongoing items + today's
/// 5-hour timeline with all-day items).
public struct WidgetNextData: Equatable, Sendable {
    public struct TimedItem: Hashable, Sendable, Identifiable {
        public var task: TodoTask
        public var projectName: String?
        public var projectColorHex: String?
        public var startDate: Date
        public var endDate: Date
        public var isOngoing: Bool
        public var startTimeText: String
        public var timeRangeText: String
        public var isProjected: Bool
        public var id: String { task.occurrenceID }

        public init(
            task: TodoTask,
            projectName: String?,
            projectColorHex: String?,
            startDate: Date,
            endDate: Date,
            isOngoing: Bool,
            startTimeText: String,
            timeRangeText: String,
            isProjected: Bool = false
        ) {
            self.task = task
            self.projectName = projectName
            self.projectColorHex = projectColorHex
            self.startDate = startDate
            self.endDate = endDate
            self.isOngoing = isOngoing
            self.startTimeText = startTimeText
            self.timeRangeText = timeRangeText
            self.isProjected = isProjected
        }
    }

    public struct AllDayItem: Hashable, Sendable, Identifiable {
        public var task: TodoTask
        public var projectColorHex: String?
        public var displayTitle: String
        public var isProjected: Bool
        public var id: String { task.occurrenceID }

        public init(
            task: TodoTask,
            projectColorHex: String?,
            displayTitle: String,
            isProjected: Bool = false
        ) {
            self.task = task
            self.projectColorHex = projectColorHex
            self.displayTitle = displayTitle
            self.isProjected = isProjected
        }
    }

    public struct TimelineBlock: Hashable, Sendable, Identifiable {
        public var task: TodoTask
        public var projectColorHex: String?
        public var startMinute: Int
        public var endMinute: Int
        public var lane: Int
        public var lanes: Int
        public var isPrimary: Bool
        public var timeText: String
        public var isProjected: Bool
        public var id: String { task.occurrenceID }

        public init(
            task: TodoTask,
            projectColorHex: String?,
            startMinute: Int,
            endMinute: Int,
            lane: Int,
            lanes: Int,
            isPrimary: Bool,
            timeText: String,
            isProjected: Bool = false
        ) {
            self.task = task
            self.projectColorHex = projectColorHex
            self.startMinute = startMinute
            self.endMinute = endMinute
            self.lane = lane
            self.lanes = lanes
            self.isPrimary = isPrimary
            self.timeText = timeText
            self.isProjected = isProjected
        }
    }

    public var now: Date
    public var today: LocalDay
    public var currentOrNext: TimedItem?
    public var after: [TimedItem]
    public var allDayToday: [AllDayItem]
    public var windowStartHour: Int
    public var windowEndHour: Int
    public var timelineBlocks: [TimelineBlock]

    /// Compact summary for iOS Lock Screen accessory widgets (rectangular, inline).
    public struct AccessorySummary: Equatable, Sendable {
        public var timeLine: String
        /// Shorter fallback for `.accessoryRectangular` when `timeLine` does not fit
        /// (e.g. cross-midnight ongoing `"進行中・07:00 結束"` or start-only upcoming time).
        public var compactTimeLine: String
        public var title: String?
        public var inlineText: String
        public var isOngoing: Bool

        public init(
            timeLine: String,
            compactTimeLine: String? = nil,
            title: String?,
            inlineText: String,
            isOngoing: Bool
        ) {
            self.timeLine = timeLine
            self.compactTimeLine = compactTimeLine ?? timeLine
            self.title = title
            self.inlineText = inlineText
            self.isOngoing = isOngoing
        }
    }

    public var accessorySummary: AccessorySummary {
        guard let item = currentOrNext else {
            return AccessorySummary(
                timeLine: "接下來",
                compactTimeLine: "接下來",
                title: nil,
                inlineText: "無即將開始的行程",
                isOngoing: false
            )
        }
        let dayPrefix: String
        if let startDay = item.task.schedule?.startDay, startDay != today {
            dayPrefix = DateText.relative(startDay, today: today) + " "
        } else {
            dayPrefix = ""
        }
        let timeLine: String
        let compactTimeLine: String
        let inlineText: String
        if item.isOngoing {
            timeLine = "進行中・\(dayPrefix)\(item.timeRangeText)"
            if let endMin = item.task.schedule?.endMinute {
                compactTimeLine = "進行中・\(DateText.hm(endMin)) 結束"
            } else {
                compactTimeLine = "進行中"
            }
            inlineText = "進行中 \(item.task.title)"
        } else {
            timeLine = "\(dayPrefix)\(item.timeRangeText)"
            compactTimeLine = "\(dayPrefix)\(item.startTimeText)"
            inlineText = "\(dayPrefix)\(item.startTimeText) \(item.task.title)"
        }
        return AccessorySummary(
            timeLine: timeLine,
            compactTimeLine: compactTimeLine,
            title: item.task.title,
            inlineText: inlineText,
            isOngoing: item.isOngoing
        )
    }

    public static func build(
        tasks: [TodoTask],
        projectsById: [String: Project],
        now: Date,
        timeZone: TimeZone,
        projectedKeys: Set<CalendarProjection.ProjectedKey> = []
    ) -> WidgetNextData {
        let today = LocalDay(date: now, in: timeZone)
        let horizon = today.adding(days: 7)
        let active = tasks.filter { !$0.isCompleted && !$0.isSubscription && $0.schedule != nil }
        func isProjected(_ task: TodoTask) -> Bool {
            CalendarProjection.ProjectedKey(task).map(projectedKeys.contains) ?? false
        }

        var timedItems: [TimedItem] = []
        for task in active {
            guard let sched = task.schedule, let sm = sched.startMinute else { continue }
            guard sched.startDay <= horizon else { continue }
            let startDate = sched.startDay.date(minute: sm, in: timeZone)
            let endDate: Date
            if let ed = sched.endDay, let em = sched.endMinute {
                endDate = ed.date(minute: em, in: timeZone)
            } else {
                endDate = startDate
            }
            guard endDate > now else { continue }
            let project = projectsById[task.projectId]
            timedItems.append(TimedItem(
                task: task,
                projectName: project?.name,
                projectColorHex: project?.color,
                startDate: startDate,
                endDate: endDate,
                isOngoing: startDate <= now && now < endDate,
                startTimeText: DateText.hm(sm),
                timeRangeText: DateText.range(sched),
                isProjected: isProjected(task)
            ))
        }
        timedItems.sort { a, b in
            if a.startDate != b.startDate { return a.startDate < b.startDate }
            if a.endDate != b.endDate { return a.endDate < b.endDate }
            return a.task.sortKey < b.task.sortKey
        }

        let currentOrNext = timedItems.first
        let after = Array(timedItems.dropFirst())

        let allDayToday: [AllDayItem] = active.compactMap { task in
            guard let sched = task.schedule, sched.isAllDay, sched.occurs(on: today) else { return nil }
            let title: String
            if let (idx, total) = sched.dayPosition(on: today) {
                title = "\(task.title) \(idx)/\(total)"
            } else {
                title = task.title
            }
            return AllDayItem(
                task: task,
                projectColorHex: projectsById[task.projectId]?.color,
                displayTitle: title,
                isProjected: isProjected(task)
            )
        }.sorted { a, b in
            if a.task.priority != b.task.priority { return a.task.priority > b.task.priority }
            return a.task.sortKey < b.task.sortKey
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: now)
        let currentHour = comps.hour ?? 0

        let todayTimed = timedItems.filter { $0.task.schedule?.occurs(on: today) == true }
        let hasOngoingToday = todayTimed.contains { $0.isOngoing }
        let rawStartHour: Int
        if hasOngoingToday {
            rawStartHour = currentHour
        } else if let firstUpcoming = todayTimed.first(where: { !$0.isOngoing }) {
            let firstStartHour = cal.component(.hour, from: firstUpcoming.startDate)
            rawStartHour = max(currentHour, firstStartHour - 1)
        } else {
            rawStartHour = currentHour
        }
        let windowStartHour = min(19, max(0, rawStartHour))
        let windowEndHour = windowStartHour + 5
        let winStartMin = windowStartHour * 60
        let winEndMin = windowEndHour * 60

        let todayBlocks = DayLayout.blocks(for: active, on: today)

        let clippedBlocks: [TimelineBlock] = todayBlocks.compactMap { b in
            guard b.end > winStartMin && b.start < winEndMin else { return nil }
            let origStart = b.task.schedule?.startMinute ?? b.start
            return TimelineBlock(
                task: b.task,
                projectColorHex: projectsById[b.task.projectId]?.color,
                startMinute: max(b.start, winStartMin),
                endMinute: min(b.end, winEndMin),
                lane: b.lane,
                lanes: b.lanes,
                isPrimary: b.task.occurrenceID == currentOrNext?.id,
                timeText: DateText.hm(origStart),
                isProjected: isProjected(b.task)
            )
        }

        return WidgetNextData(
            now: now,
            today: today,
            currentOrNext: currentOrNext,
            after: after,
            allDayToday: allDayToday,
            windowStartHour: windowStartHour,
            windowEndHour: windowEndHour,
            timelineBlocks: clippedBlocks
        )
    }

    /// Returns timeline entry dates from `now` through the next local midnight,
    /// inserting a boundary whenever a timed event starts or ends.
    public static func timelineDates(
        tasks: [TodoTask],
        from now: Date,
        timeZone: TimeZone
    ) -> [Date] {
        let today = LocalDay(date: now, in: timeZone)
        let nextMidnight = today.adding(days: 1).date(minute: 0, in: timeZone)
        var dates: Set<Date> = [now, nextMidnight]
        // The large timeline window follows the current hour while an item is
        // ongoing, so refresh at every local top of the hour until midnight.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var hour = now
        while let next = cal.nextDate(
            after: hour,
            matching: DateComponents(minute: 0, second: 0),
            matchingPolicy: .nextTime
        ), next < nextMidnight {
            dates.insert(next)
            hour = next
        }
        for task in tasks where !task.isCompleted {
            guard let sched = task.schedule, let sm = sched.startMinute else { continue }
            let start = sched.startDay.date(minute: sm, in: timeZone)
            let end: Date
            if let ed = sched.endDay, let em = sched.endMinute {
                end = ed.date(minute: em, in: timeZone)
            } else {
                end = start
            }
            if start > now && start < nextMidnight {
                dates.insert(start)
            }
            if end > now && end < nextMidnight {
                dates.insert(end)
            }
        }
        return dates.sorted()
    }

    public static func loadTimeline(
        from api: any DayDoAPI,
        now: Date,
        timeZone: TimeZone
    ) async throws -> [(date: Date, data: WidgetNextData)] {
        let today = LocalDay(date: now, in: timeZone)
        let range = today.adding(days: -1)...today.adding(days: 8)
        let projects = try await api.listProjects(includeArchived: false)
        let projectsById = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        let loaded = try await CalendarProjection.loadTasks(
            from: api,
            in: range,
            includeCompleted: false
        )
        let dates = timelineDates(tasks: loaded.tasks, from: now, timeZone: timeZone)
        return dates.map { d in
            (d, build(tasks: loaded.tasks, projectsById: projectsById, now: d, timeZone: timeZone, projectedKeys: loaded.projectedKeys))
        }
    }
}

/// Snapshot for the 日曆 and 本週 widgets. Mirrors the App's "日曆" view.
public struct WidgetCalendarData: Sendable {
    public struct DayAgenda: Equatable, Sendable, Identifiable {
        public struct Event: Hashable, Sendable, Identifiable {
            public var task: TodoTask
            public var projectColorHex: String?
            /// Start time formatted as `HH:mm` on this day, or `nil` for all-day tasks.
            public var timeText: String?
            public var isProjected: Bool
            public var id: String { task.occurrenceID }

            public init(task: TodoTask, projectColorHex: String?, timeText: String?, isProjected: Bool = false) {
                self.task = task
                self.projectColorHex = projectColorHex
                self.timeText = timeText
                self.isProjected = isProjected
            }
        }

        public var day: LocalDay
        public var events: [Event]
        public var id: LocalDay { day }

        public init(day: LocalDay, events: [Event]) {
            self.day = day
            self.events = events
        }
    }

    public var today: LocalDay
    public var month: LocalDay
    public var miniDays: [LocalDay]
    public var daysWithEvents: Set<LocalDay>
    public var twoWeekLayout: MonthLayout
    public var monthLayout: MonthLayout
    public var weekDays: [DayAgenda]
    public var projectColorsById: [String: String]
    public var projectedKeys: Set<CalendarProjection.ProjectedKey>
    private let orderedTasks: [TodoTask]

    public func isProjected(_ task: TodoTask) -> Bool {
        CalendarProjection.ProjectedKey(task).map(projectedKeys.contains) ?? false
    }

    /// Formatted current-week span for widget headers (e.g. "11/23 – 29" or "11/29 – 12/5").
    public var weekRangeText: String {
        guard let first = weekDays.first?.day, let last = weekDays.last?.day else { return "" }
        if first.month == last.month {
            return "\(first.month)/\(first.day) – \(last.day)"
        }
        return "\(first.month)/\(first.day) – \(last.month)/\(last.day)"
    }

    /// One cell of the small month grid (日曆 small, 月曆＋今天).
    public struct MiniDay: Hashable, Sendable {
        public var day: LocalDay
        public var inMonth: Bool
        public var isToday: Bool
        /// In-month day with at least one event: draws the event dot.
        public var hasEvent: Bool
    }

    /// `miniDays` grouped into Sunday-first weeks with each cell's month, today and dot state.
    public var miniWeeks: [[MiniDay]] {
        stride(from: 0, to: miniDays.count, by: 7).map { idx in
            miniDays[idx..<min(idx + 7, miniDays.count)].map { day in
                let inMonth = day.month == month.month
                return MiniDay(day: day, inMonth: inMonth, isToday: day == today, hasEvent: inMonth && daysWithEvents.contains(day))
            }
        }
    }

    public var todayEvents: [DayAgenda.Event] {
        weekDays.first(where: { $0.day == today })?.events ?? []
    }

    public func twoWeekLayout(maxLanes: Int) -> MonthLayout {
        let twoWeekStart = today.startOfWeek
        let twoWeekDays = (0..<14).map { twoWeekStart.adding(days: $0) }
        return MonthLayout(days: twoWeekDays, tasks: orderedTasks, maxLanes: max(1, maxLanes))
    }

    public func monthLayout(maxLanes: Int, inlineOverflow: Bool = false) -> MonthLayout {
        let clamped = inlineOverflow ? max(0, maxLanes) : max(1, maxLanes)
        return MonthLayout(days: miniDays, tasks: orderedTasks, maxLanes: clamped, inlineOverflow: inlineOverflow)
    }

    public static func queryRange(for today: LocalDay) -> ClosedRange<LocalDay> {
        let grid = MonthLayout.gridDays(for: today)
        let twoWeekStart = today.startOfWeek
        let twoWeekEnd = twoWeekStart.adding(days: 13)
        let lower = min(grid.first ?? today, twoWeekStart)
        let upper = max(grid.last ?? today, twoWeekEnd)
        return lower...upper
    }

    private static func buildDayAgenda(
        for day: LocalDay,
        tasks: [TodoTask],
        projectColorsById: [String: String],
        projectedKeys: Set<CalendarProjection.ProjectedKey>
    ) -> DayAgenda {
        let dayTasks = TaskGrouping.calendarDayTasks(tasks, on: day)
        let events = dayTasks.map { task in
            let timeText = task.schedule
                .flatMap { DayLayout.clippedRange(for: $0, on: day) }
                .map { DateText.hm($0.start) }
            let projected = CalendarProjection.ProjectedKey(task).map(projectedKeys.contains) ?? false
            return DayAgenda.Event(
                task: task,
                projectColorHex: projectColorsById[task.projectId],
                timeText: timeText,
                isProjected: projected
            )
        }
        return DayAgenda(day: day, events: events)
    }

    public static func build(
        tasks: [TodoTask],
        projectsById: [String: Project],
        today: LocalDay,
        includeCompleted: Bool = true,
        projectedKeys: Set<CalendarProjection.ProjectedKey> = []
    ) -> WidgetCalendarData {
        let filtered = includeCompleted ? tasks : tasks.filter { !$0.isCompleted }
        func isProjected(_ task: TodoTask) -> Bool {
            CalendarProjection.ProjectedKey(task).map(projectedKeys.contains) ?? false
        }
        // Put active real tasks ahead of projected occurrences and completed ones so real items win tie lanes.
        let activeReal = filtered.filter { !$0.isCompleted && !isProjected($0) }
        let activeProjected = filtered.filter { !$0.isCompleted && isProjected($0) }
        let completed = filtered.filter(\.isCompleted)
        let orderedTasks = activeReal + activeProjected + completed
        let month = today.firstOfMonth
        let miniDays = MonthLayout.gridDays(for: month)
        var daysWithEvents: Set<LocalDay> = []
        for day in miniDays {
            if orderedTasks.contains(where: { $0.schedule?.occurs(on: day) == true }) {
                daysWithEvents.insert(day)
            }
        }

        let twoWeekStart = today.startOfWeek
        let twoWeekDays = (0..<14).map { twoWeekStart.adding(days: $0) }
        let twoWeekLayout = MonthLayout(days: twoWeekDays, tasks: orderedTasks, maxLanes: 2)

        let weekCount = miniDays.count / 7
        let monthMaxLanes = weekCount >= 6 ? 2 : 3
        let monthLayout = MonthLayout(days: miniDays, tasks: orderedTasks, maxLanes: monthMaxLanes)

        var colors: [String: String] = [:]
        for (id, p) in projectsById {
            if let c = p.color { colors[id] = c }
        }

        let weekDays = (0..<7).map { offset in
            buildDayAgenda(
                for: twoWeekStart.adding(days: offset),
                tasks: orderedTasks,
                projectColorsById: colors,
                projectedKeys: projectedKeys
            )
        }

        return WidgetCalendarData(
            today: today,
            month: month,
            miniDays: miniDays,
            daysWithEvents: daysWithEvents,
            twoWeekLayout: twoWeekLayout,
            monthLayout: monthLayout,
            weekDays: weekDays,
            projectColorsById: colors,
            projectedKeys: projectedKeys,
            orderedTasks: orderedTasks
        )
    }

    public static func loadTimeline(
        from api: any DayDoAPI,
        now: Date,
        timeZone: TimeZone,
        includeCompleted: Bool = true
    ) async throws -> [(date: Date, data: WidgetCalendarData)] {
        let today = LocalDay(date: now, in: timeZone)
        let tomorrow = today.adding(days: 1)
        let nextMidnight = tomorrow.date(minute: 0, in: timeZone)

        let r1 = queryRange(for: today)
        let r2 = queryRange(for: tomorrow)
        let range = min(r1.lowerBound, r2.lowerBound)...max(r1.upperBound, r2.upperBound)

        let projects = try await api.listProjects(includeArchived: false)
        let projectsById = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        let loaded = try await CalendarProjection.loadTasks(
            from: api,
            in: range,
            includeCompleted: includeCompleted
        )

        let todayData = build(
            tasks: loaded.tasks,
            projectsById: projectsById,
            today: today,
            includeCompleted: includeCompleted,
            projectedKeys: loaded.projectedKeys
        )
        let tomorrowData = build(
            tasks: loaded.tasks,
            projectsById: projectsById,
            today: tomorrow,
            includeCompleted: includeCompleted,
            projectedKeys: loaded.projectedKeys
        )
        return [(now, todayData), (nextMidnight, tomorrowData)]
    }
}

/// User-selected color appearance stored in UserDefaults and the App Group.
public enum AppAppearance: String, CaseIterable, Sendable {
    case dark
    case light
    case system

    public static let defaultsKey = "appearance"

    public static func from(defaults: UserDefaults?) -> AppAppearance {
        guard let raw = defaults?.string(forKey: defaultsKey),
              let value = AppAppearance(rawValue: raw) else {
            return .dark
        }
        return value
    }

    public static func override(from arguments: [String]) -> AppAppearance? {
        guard let i = arguments.lastIndex(of: "-appearance"), i + 1 < arguments.count else {
            return nil
        }
        return AppAppearance(rawValue: arguments[i + 1].lowercased())
    }
}
