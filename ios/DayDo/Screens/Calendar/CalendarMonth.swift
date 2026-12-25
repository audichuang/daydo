import Observation
import SwiftUI
import DayDoCore

enum MonthGridStyle: Equatable {
    case phone
    case pad
    case mac

    var fillsHeight: Bool { self != .phone }

    var laneHeight: CGFloat {
        switch self {
        case .phone: 17
        case .pad: CalendarMonthMetrics.padMonthLaneHeight
        case .mac: CalendarMonthMetrics.macMonthLaneHeight
        }
    }

    var barHeight: CGFloat {
        switch self {
        case .phone: 15
        case .pad: CalendarMonthMetrics.padMonthBarHeight
        case .mac: CalendarMonthMetrics.macMonthBarHeight
        }
    }

    var topInset: CGFloat {
        switch self {
        case .phone: 36
        case .pad: CalendarMonthMetrics.padMonthTopInset
        case .mac: CalendarMonthMetrics.macMonthTopInset
        }
    }

    var barFontSize: CGFloat {
        switch self {
        case .phone: 11
        case .pad: CalendarMonthMetrics.padBarFontSize
        case .mac: CalendarMonthMetrics.macBarFontSize
        }
    }

    var stripeWidth: CGFloat {
        switch self {
        case .phone: 2
        case .pad: CalendarMonthMetrics.padBarStripeWidth
        case .mac: CalendarMonthMetrics.macBarStripeWidth
        }
    }
}

struct WeekRowBar: Equatable {
    var taskId: String
    var title: String
    var colorHex: String?
    var isCompleted: Bool
    var isProjected: Bool = false
    var isSubscription: Bool = false
    var subscriptionIcon: SubscriptionIcon? = nil
    /// Regular (iPad/Mac) leading time prefix ("10:00 ") for single-day timed events.
    var leadingTimePrefix: String
    var startColumn: Int
    var endColumn: Int
    var lane: Int
    var continues: Bool
}

struct WeekRowModel: Equatable {
    var days: [LocalDay]
    var bars: [WeekRowBar]
    var overflow: [Int: Int]
    var overflowBadges: [MonthLayout.OverflowBadge]
    var rowHeight: CGFloat
}

enum CalendarMonthMetrics {
    static let padWeekdayHeaderHeight: CGFloat = 24
    static let padMonthLaneHeight: CGFloat = 17
    static let padMonthBarHeight: CGFloat = 15.5
    static let padMonthTopInset: CGFloat = 34
    static let padMonthBottomInset: CGFloat = 1
    static let padDateCircleSize: CGFloat = 30
    static let padDateFontSize: CGFloat = 15
    // Between scale steps 12 and 13 so a title fits the 15.5pt-tall iPad bar.
    static let padBarFontSize: CGFloat = 12.5
    static let padBarStripeWidth: CGFloat = 2.5

    /// Compact date-header layout used only when `maxLanes == 0` (very short cells)
    /// so a 2-digit day and a 2-digit "+N" badge sit side-by-side with disjoint hit areas
    /// even in narrow (~50pt) columns.
    static let compactHeaderHorizontalPadding: CGFloat = 1
    static let compactHeaderSpacing: CGFloat = 1
    static let compactDateCircleSize: CGFloat = 20
    static let compactDateFontSize: CGFloat = 11
    // Below the 11pt floor so "+N" fits beside the date in ~50pt columns.
    static let compactBadgeFontSize: CGFloat = 9.5
    static let compactBadgeHorizontalPadding: CGFloat = 2
    static let compactBadgeHeight: CGFloat = 17

    static let macWeekdayHeaderHeight: CGFloat = 26
    static let macMonthLaneHeight: CGFloat = 18
    static let macMonthBarHeight: CGFloat = 16
    static let macMonthTopInset: CGFloat = 34
    static let macMonthBottomInset: CGFloat = 2
    static let macBarFontSize: CGFloat = 12
    static let macBarStripeWidth: CGFloat = 2

    static func weekdayHeaderHeight(for style: MonthGridStyle) -> CGFloat {
        switch style {
        case .pad: padWeekdayHeaderHeight
        case .mac: macWeekdayHeaderHeight
        case .phone: 20
        }
    }

    static func maxLanes(forCellHeight cellHeight: CGFloat, style: MonthGridStyle) -> Int {
        switch style {
        case .pad:
            let available = cellHeight - padMonthTopInset - padMonthBottomInset
            return max(0, Int(floor(available / padMonthLaneHeight)))
        case .mac:
            let available = cellHeight - macMonthTopInset - macMonthBottomInset
            return max(0, Int(floor(available / macMonthLaneHeight)))
        case .phone:
            return 5
        }
    }
}

/// Caches derived calendar data by lightweight scalar/version keys so body
/// re-evaluations never recompute MonthLayout, DayLayout, dot colors, or busy days.
@MainActor
final class CalendarDerivedCache {
    private static let laneHeight: CGFloat = 17

    private var gridMonth: LocalDay?
    private var cachedGridDays: [LocalDay] = []

    private var colorSignature: [(String, String?)] = []
    private var colorMap: [String: String] = [:]
    private var colorVersion = 0

    private var filteredKey: (Int, String?)?
    private var cachedFiltered: [TodoTask] = []

    private var dotColorsKey: (Int, String?, LocalDay, Int)?
    private var cachedDotColors: [LocalDay: [String]] = [:]

    private var dayItemsKey: (Int, String?, LocalDay)?
    private var cachedDayItems: [TodoTask] = []

    private var monthWeeksKey: (Int, String?, Int)?
    /// By month: a page turn shows two at once, and each would push the other out of a single slot.
    private var cachedMonthWeeks: [LocalDay: (lanes: Int, inlineOverflow: Bool, weeks: [WeekRowModel])] = [:]

    private var busyKey: (Int, String?, Int)?
    private var cachedBusyDays: Set<LocalDay> = []

    private var timeGridKey: (Int, String?, UUID?, [LocalDay], Int)?
    private var cachedTimeGrid: CalendarProjection.TimeGridData?

    func gridDays(for month: LocalDay) -> [LocalDay] {
        let first = month.firstOfMonth
        if gridMonth == first, !cachedGridDays.isEmpty {
            return cachedGridDays
        }
        let days = MonthLayout.gridDays(for: first)
        gridMonth = first
        cachedGridDays = days
        return days
    }

    private func resolveColorMap(for projects: [Project]) -> (version: Int, map: [String: String]) {
        let same = projects.count == colorSignature.count
            && zip(projects, colorSignature).allSatisfy { $0.id == $1.0 && $0.color == $1.1 }
        if !same {
            colorSignature = projects.map { ($0.id, $0.color) }
            var map: [String: String] = [:]
            map.reserveCapacity(projects.count)
            for p in projects {
                if let c = p.color { map[p.id] = c }
            }
            colorMap = map
            colorVersion += 1
        }
        return (colorVersion, colorMap)
    }

    func filteredTasks(tasksVersion: Int, projectFilter: String?, tasks: [TodoTask]) -> [TodoTask] {
        if let key = filteredKey, key.0 == tasksVersion, key.1 == projectFilter {
            return cachedFiltered
        }
        let result = projectFilter.map { pf in tasks.filter { $0.projectId == pf } } ?? tasks
        filteredKey = (tasksVersion, projectFilter)
        cachedFiltered = result
        return result
    }

    func dayDotColors(
        tasksVersion: Int,
        projectFilter: String?,
        month: LocalDay,
        projects: [Project],
        tasks: [TodoTask]
    ) -> [LocalDay: [String]] {
        let first = month.firstOfMonth
        let (cVer, map) = resolveColorMap(for: projects)
        if let key = dotColorsKey, key.0 == tasksVersion, key.1 == projectFilter, key.2 == first, key.3 == cVer {
            return cachedDotColors
        }
        let days = gridDays(for: first)
        let items = filteredTasks(tasksVersion: tasksVersion, projectFilter: projectFilter, tasks: tasks)
        let out = CalendarProjection.dayDotColors(tasks: items, gridDays: days, projectColors: map)
        dotColorsKey = (tasksVersion, projectFilter, first, cVer)
        cachedDotColors = out
        return out
    }

    func dayItems(tasksVersion: Int, projectFilter: String?, day: LocalDay, tasks: [TodoTask]) -> [TodoTask] {
        if let key = dayItemsKey, key.0 == tasksVersion, key.1 == projectFilter, key.2 == day {
            return cachedDayItems
        }
        let items = filteredTasks(tasksVersion: tasksVersion, projectFilter: projectFilter, tasks: tasks)
        let result = TaskGrouping.calendarDayTasks(items, on: day)
        dayItemsKey = (tasksVersion, projectFilter, day)
        cachedDayItems = result
        return result
    }

    func monthWeeks(
        tasksVersion: Int,
        projectFilter: String?,
        month: LocalDay,
        projects: [Project],
        tasks: [TodoTask],
        maxLanes: Int = 5,
        inlineOverflow: Bool = false,
        projectedKeys: Set<CalendarProjection.ProjectedKey> = []
    ) -> [WeekRowModel] {
        let first = month.firstOfMonth
        let (cVer, map) = resolveColorMap(for: projects)
        let clampedLanes = max(0, maxLanes)
        let key = (tasksVersion, projectFilter, cVer)
        if monthWeeksKey.map({ $0 != key }) ?? true {
            monthWeeksKey = key
            cachedMonthWeeks = [:]
        }
        if let hit = cachedMonthWeeks[first], hit.lanes == clampedLanes, hit.inlineOverflow == inlineOverflow {
            return hit.weeks
        }
        let days = gridDays(for: first)
        let items = filteredTasks(tasksVersion: tasksVersion, projectFilter: projectFilter, tasks: tasks)
        let layout = MonthLayout(days: days, tasks: items, maxLanes: clampedLanes, inlineOverflow: inlineOverflow)
        let weeks = layout.weeks.map { week -> WeekRowModel in
            let bars = week.bars.map { bar in
                let startTimeText = bar.task.schedule?.startMinute.map { DateText.hm($0) }
                // Show start-time prefix for timed events (single- or multi-day) in the week
                // they start, never on continuation weeks.
                let leadingPrefix = !bar.continues ? (startTimeText.map { "\($0) " } ?? "") : ""
                let projected = CalendarProjection.ProjectedKey(bar.task).map(projectedKeys.contains) ?? false
                return WeekRowBar(
                    taskId: bar.task.id,
                    title: bar.task.title,
                    colorHex: map[bar.task.projectId],
                    isCompleted: bar.task.isCompleted,
                    isProjected: projected,
                    isSubscription: bar.task.isSubscription,
                    subscriptionIcon: bar.task.subscription?.icon,
                    leadingTimePrefix: leadingPrefix,
                    startColumn: bar.startColumn,
                    endColumn: bar.endColumn,
                    lane: bar.lane,
                    continues: bar.continues
                )
            }
            let usedLanes = (bars.map(\.lane).max() ?? -1) + 1
            let visibleLanes = max(1, usedLanes)
            let bottomPad: CGFloat = week.overflow.isEmpty ? 8 : 18
            let rowHeight = 36 + Self.laneHeight * CGFloat(visibleLanes) + bottomPad
            return WeekRowModel(
                days: week.days,
                bars: bars,
                overflow: week.overflow,
                overflowBadges: week.overflowBadges,
                rowHeight: rowHeight
            )
        }
        cachedMonthWeeks[first] = (clampedLanes, inlineOverflow, weeks)
        return weeks
    }

    func busyDays(tasksVersion: Int, projectFilter: String?, year: Int, tasks: [TodoTask]) -> Set<LocalDay> {
        if let key = busyKey, key.0 == tasksVersion, key.1 == projectFilter, key.2 == year {
            return cachedBusyDays
        }
        let items = filteredTasks(tasksVersion: tasksVersion, projectFilter: projectFilter, tasks: tasks)
        let result = CalendarProjection.busyDays(tasks: items, year: year)
        busyKey = (tasksVersion, projectFilter, year)
        cachedBusyDays = result
        return result
    }

    func timeGridData(
        tasksVersion: Int,
        projectFilter: String?,
        pendingMove: PendingBlockMove?,
        days: [LocalDay],
        tasks: [TodoTask],
        minDuration: Int = TimeGridDrag.stepMinutes,
        projectedKeys: Set<CalendarProjection.ProjectedKey> = []
    ) -> CalendarProjection.TimeGridData {
        let token = pendingMove?.token
        if let key = timeGridKey, let cached = cachedTimeGrid,
           key.0 == tasksVersion, key.1 == projectFilter, key.2 == token, key.3 == days, key.4 == minDuration {
            return cached
        }
        let base = filteredTasks(tasksVersion: tasksVersion, projectFilter: projectFilter, tasks: tasks)
        let pending = pendingMove?.scheduleOverride
        let data = CalendarProjection.timeGridData(
            tasks: base,
            days: days,
            pendingMove: pending,
            minDuration: minDuration,
            projectedKeys: projectedKeys
        )
        timeGridKey = (tasksVersion, projectFilter, token, days, minDuration)
        cachedTimeGrid = data
        return data
    }
}

/// One week of the event month: day numbers on top, bars in lanes.
struct WeekRow: View, Equatable {
    @Environment(\.accent) private var accent
    var week: WeekRowModel
    var month: LocalDay
    var today: LocalDay
    var selected: LocalDay? = nil
    var reduceMotion: Bool
    var style: MonthGridStyle = .phone
    var canCreate: Bool = true
    var pick: (LocalDay) -> Void
    /// iPad: tapping "+N" or choosing "查看當日行程" opens the day view.
    var openDay: (LocalDay) -> Void = { _ in }
    var open: (String) -> Void
    /// Looks up a bar's task for the Mac right-click menu (bars only carry the id).
    var task: (String) -> TodoTask? = { _ in nil }
    /// Mac double-click / iPad double-tap or long-press adds a task on that day.
    var create: (LocalDay) -> Void = { _ in }
    /// Regular (iPad/Mac) drag-and-drop scheduling from `CalendarArrangePanel` onto a day cell.
    var onDropTask: ((String, LocalDay) -> Bool)? = nil

    private var laneH: CGFloat { style.laneHeight }
    private var topInset: CGFloat { style.topInset }

    /// iPad regular month cell: centered date number, today = accent outline circle,
    /// selected = filled accent circle; single tap selects in place, double-tap or
    /// long-press creates a task.
    @ViewBuilder
    private func padDayCell(
        _ d: LocalDay,
        column i: Int,
        isToday: Bool,
        isSelected: Bool,
        inMonth: Bool,
        width colW: CGFloat,
        height: CGFloat
    ) -> some View {
        let headerBadge = week.overflowBadges.first { $0.column == i && $0.lane == nil }
        Group {
            if let headerBadge {
                // maxLanes == 0 (very short cell): lay out date and "+N" side-by-side in one HStack
                // so they never overlap visually or in hit testing, even in ~50pt columns.
                VStack(spacing: 0) {
                    HStack(spacing: CalendarMonthMetrics.compactHeaderSpacing) {
                        Button { pick(d) } label: {
                            PadDayMarker(
                                day: d.day,
                                isSelected: isSelected,
                                isToday: isToday,
                                inMonth: inMonth,
                                fontSize: CalendarMonthMetrics.compactDateFontSize,
                                circleSize: CalendarMonthMetrics.compactDateCircleSize
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("monthDay.\(d.description)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityHint("點按選取日期，點兩下新增任務，長按可開啟單日檢視")

                        Button { openDay(d) } label: {
                            Text("+\(headerBadge.count)")
                                .font(.system(size: CalendarMonthMetrics.compactBadgeFontSize, weight: .semibold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .foregroundStyle(Palette.textSecondary)
                                .opacity(inMonth ? 1 : 0.6)
                                .padding(.horizontal, CalendarMonthMetrics.compactBadgeHorizontalPadding)
                                .frame(height: CalendarMonthMetrics.compactBadgeHeight)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Palette.control)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel("\(DateText.full(d)) 還有 \(headerBadge.count) 項任務")
                        .accessibilityIdentifier("monthOverflow.\(d.description)")
                    }
                    .padding(.horizontal, CalendarMonthMetrics.compactHeaderHorizontalPadding)
                    .padding(.top, 2)
                    Spacer(minLength: 0)
                }
                .frame(width: colW, height: height, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture { pick(d) }
                .accessibilityElement(children: .contain)
            } else {
                Button { pick(d) } label: {
                    VStack(spacing: 0) {
                        PadDayMarker(
                            day: d.day,
                            isSelected: isSelected,
                            isToday: isToday,
                            inMonth: inMonth,
                            fontSize: CalendarMonthMetrics.padDateFontSize,
                            circleSize: CalendarMonthMetrics.padDateCircleSize
                        )
                        .padding(.top, 2)
                        Spacer(minLength: 0)
                    }
                    .frame(width: colW, height: height, alignment: .top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("monthDay.\(d.description)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityHint("點按選取日期，點兩下新增任務，長按可開啟單日檢視")
            }
        }
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                if canCreate { create(d) }
            }
        )
        .contextMenu {
            if canCreate {
                Button("新增任務", systemImage: "plus") { create(d) }
            }
            Button("查看當日行程", systemImage: "calendar.day.timeline.left") { openDay(d) }
        }
        .accessibilityAction(named: "新增任務") {
            if canCreate { create(d) }
        }
        .accessibilityAction(named: "查看當日行程") { openDay(d) }
    }

    /// Mac month cell: clicking the date number opens the day, double-clicking the
    /// cell adds a task on it; the cell itself is not a press-to-shrink touch button.
    @ViewBuilder
    private func macDayCell(_ d: LocalDay, column i: Int, isToday: Bool, inMonth: Bool, width colW: CGFloat, height: CGFloat) -> some View {
        let headerBadge = week.overflowBadges.first { $0.column == i && $0.lane == nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: CalendarMonthMetrics.compactHeaderSpacing) {
                Button { pick(d) } label: {
                    if isToday {
                        if d.day == 1 && headerBadge == nil {
                            Text("\(d.month)月1日")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(accent.onAccent)
                                .padding(.horizontal, 6)
                                .frame(height: 22)
                                .background(Capsule().fill(accent.color))
                        } else {
                            Text("\(d.day)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(accent.onAccent)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(accent.color))
                        }
                    } else {
                        Text((d.day == 1 && headerBadge == nil) ? "\(d.month)月1日" : "\(d.day)")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(inMonth ? Palette.textDay : Palette.textDisabled)
                            .frame(minWidth: 22, minHeight: 22, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help("開啟單日檢視")

                if let headerBadge {
                    Spacer(minLength: 0)
                    Button { pick(d) } label: {
                        Text("+\(headerBadge.count)")
                            .font(.system(size: CalendarMonthMetrics.compactBadgeFontSize, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .foregroundStyle(Palette.textSecondary)
                            .opacity(inMonth ? 1 : 0.6)
                            .padding(.horizontal, CalendarMonthMetrics.compactBadgeHorizontalPadding)
                            .frame(height: CalendarMonthMetrics.compactBadgeHeight)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Palette.control)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("開啟單日檢視")
                    .accessibilityLabel("\(DateText.full(d)) 還有 \(headerBadge.count) 項任務")
                    .accessibilityIdentifier("monthOverflow.\(d.description)")
                }
            }
            .padding(.top, 5)
            .padding(.leading, headerBadge == nil ? 6 : 2)
            .padding(.trailing, headerBadge == nil ? 0 : 2)
            Spacer(minLength: 0)
        }
        .frame(width: colW, height: height, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { create(d) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "新增任務") { create(d) }
    }

    @ViewBuilder
    private func phoneDayCell(_ d: LocalDay, column i: Int, isToday: Bool, width colW: CGFloat, height: CGFloat) -> some View {
        Button { pick(d) } label: {
            VStack(spacing: 0) {
                Text("\(d.day)")
                    .font(.system(size: 14, weight: isToday ? .bold : .semibold))
                    .foregroundStyle(isToday ? accent.onAccent : Palette.textDay)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(isToday ? accent.color : .clear))
                    .padding(.top, 4)
                Spacer(minLength: 0)
                if let n = week.overflow[i] {
                    Text("+\(n)").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 4).padding(.bottom, 2)
                }
            }
            .frame(width: colW, height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press(scale: 0.94, opacity: 0.88))
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.week == rhs.week
            && lhs.month == rhs.month
            && lhs.today == rhs.today
            && lhs.selected == rhs.selected
            && lhs.reduceMotion == rhs.reduceMotion
            && lhs.style == rhs.style
            && lhs.canCreate == rhs.canCreate
    }

    var body: some View {
        let fillsHeight = style.fillsHeight
        let barHeight = style.barHeight
        let barFontSize = style.barFontSize
        let stripeWidth = style.stripeWidth
        GeometryReader { geo in
            let colW = geo.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(week.days.enumerated()), id: \.offset) { i, d in
                        let isToday = d == today
                        let isSelected = d == selected
                        let inMonth = d.month == month.month
                        let overflowValue = week.overflow[i].map { n in
                            let hasBar = week.bars.contains { $0.startColumn <= i && i <= $0.endColumn }
                            if style == .pad {
                                return hasBar ? "還有 \(n) 項任務，點按「+\(n)」或長按開啟單日檢視" : "\(n) 項任務，點按「+\(n)」或長按開啟單日檢視"
                            }
                            return hasBar ? "還有 \(n) 項任務，點按切換至單日檢視" : "\(n) 項任務，點按切換至單日檢視"
                        } ?? ""
                        Group {
                            switch style {
                            case .mac:
                                macDayCell(d, column: i, isToday: isToday, inMonth: inMonth, width: colW, height: geo.size.height)
                            case .pad:
                                padDayCell(d, column: i, isToday: isToday, isSelected: isSelected, inMonth: inMonth, width: colW, height: geo.size.height)
                            case .phone:
                                phoneDayCell(d, column: i, isToday: isToday, width: colW, height: geo.size.height)
                            }
                        }
                        .opacity(fillsHeight ? 1 : (inMonth ? 1 : 0.4))
                        .modifier(MonthDayDropTargetModifier(
                            enabled: fillsHeight && onDropTask != nil,
                            day: d,
                            reduceMotion: reduceMotion,
                            onDropTask: { taskId in onDropTask?(taskId, d) ?? false }
                        ))
                        .overlay(alignment: .leading) {
                            if style == .mac && i > 0 {
                                Rectangle().fill(Palette.separator).frame(width: 1)
                            }
                        }
                        .accessibilityLabel(DateText.full(d))
                        .accessibilityValue(overflowValue)
                    }
                }
                ForEach(Array(week.bars.enumerated()), id: \.offset) { _, bar in
                    let projected = bar.isProjected
                    let done = projected ? false : bar.isCompleted
                    let barWidth = max(0, colW * CGFloat(bar.endColumn - bar.startColumn + 1) - 3)
                    // Phone cells are too narrow for a time; the title alone fits ("[17:00…" did not).
                    let timePrefix = style == .phone ? "" : bar.leadingTimePrefix
                    let titleText = Text((bar.continues ? "‹ " : "") + timePrefix + bar.title)
                        .font(.system(size: barFontSize, weight: .medium))
                        .foregroundStyle(Palette.eventBarText(bar.colorHex, completed: done))
                        .strikethrough(done)
                        .lineLimit(1)
                    Button(action: { open(bar.taskId) }) {
                        HStack(spacing: 0) {
                            Rectangle().fill(Palette.eventBarStripe(bar.colorHex, completed: done)).frame(width: stripeWidth)
                            if bar.isSubscription {
                                SubscriptionIconView(
                                    icon: bar.subscriptionIcon,
                                    title: bar.title,
                                    size: min(barHeight - 2, SubscriptionMetrics.calendarInlineIconSize)
                                )
                                .padding(.leading, 3)
                            }
                            if fillsHeight {
                                titleText
                                    .monospacedDigit()
                                    .padding(.leading, bar.isSubscription ? 3 : 4)
                                    .padding(.trailing, 3)
                            } else {
                                titleText
                                    .padding(.leading, bar.isSubscription ? 2 : 3)
                                    .padding(.trailing, 3)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(width: barWidth, height: barHeight, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Palette.eventBarFill(bar.colorHex, completed: done)))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .opacity(projected ? Palette.projectedOccurrenceOpacity : 1)
                    }
                    .buttonStyle(.press(scale: 0.96, opacity: 0.88))
                    .macTaskContextMenu(projected ? nil : task(bar.taskId))
                    .accessibilityHint(projected ? "重複任務預覽，點按開啟原任務" : "")
                    .offset(x: colW * CGFloat(bar.startColumn) + 1.5, y: topInset + CGFloat(bar.lane) * laneH)
                }
                if fillsHeight {
                    ForEach(week.overflowBadges, id: \.column) { badge in
                        if let lane = badge.lane {
                            let d = week.days[badge.column]
                            let inMonth = d.month == month.month
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                Button {
                                    if style == .pad {
                                        openDay(d)
                                    } else {
                                        pick(d)
                                    }
                                } label: {
                                    Text("+\(badge.count)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(Palette.textSecondary)
                                        .opacity(inMonth ? 1 : 0.6)
                                        .padding(.horizontal, 5)
                                        .frame(height: barHeight)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .fill(Palette.control)
                                        )
                                        .contentShape(Rectangle().inset(by: -4))
                                }
                                .buttonStyle(.plain)
                                .hoverEffect(.highlight)
                                .help("開啟單日檢視")
                                .accessibilityLabel("\(DateText.full(d)) 還有 \(badge.count) 項任務")
                                .accessibilityIdentifier("monthOverflow.\(d.description)")
                            }
                            .frame(width: max(0, colW - 3), height: barHeight)
                            .offset(
                                x: colW * CGFloat(badge.column) + 1.5,
                                y: topInset + CGFloat(lane) * laneH
                            )
                        }
                    }
                }
            }
            .clipped()
            .modifier(WeekRowDropFallbackModifier(
                enabled: fillsHeight && onDropTask != nil,
                days: week.days,
                columnWidth: colW,
                onDropTask: { taskId, day in onDropTask?(taskId, day) ?? false }
            ))
        }
        .frame(height: fillsHeight ? nil : week.rowHeight)
        .frame(maxHeight: fillsHeight ? .infinity : nil)
        .clipped()
        .overlay(alignment: .top) {
            if style == .pad {
                Rectangle().fill(Palette.gridLine).frame(height: 1)
            } else if style == .mac {
                Rectangle().fill(Palette.separator).frame(height: 1)
            }
        }
    }
}

/// Shared iPad regular date circle used by Month (`WeekRow.padDayCell`) and List
/// mini-month (`CalendarDayCell`): selected wins with a filled accent circle, today
/// draws an accent outline circle, and out-of-month dates dim to `Palette.textDisabled`.
struct PadDayMarker: View {
    @Environment(\.accent) private var accent
    var day: Int
    var isSelected: Bool
    var isToday: Bool
    var inMonth: Bool = true
    var fontSize: CGFloat = CalendarMonthMetrics.padDateFontSize
    var fontWeight: Font.Weight = .semibold
    var circleSize: CGFloat = CalendarMonthMetrics.padDateCircleSize
    var scalesWithTextSize: Bool = false

    private var numberColor: Color {
        if isSelected { return accent.onAccent }
        if isToday { return accent.text }
        return inMonth ? Palette.textDay : Palette.textDisabled
    }

    var body: some View {
        Group {
            if scalesWithTextSize {
                Text("\(day)").txt(fontSize, fontWeight)
            } else {
                Text("\(day)").font(.system(size: fontSize, weight: fontWeight))
            }
        }
        .monospacedDigit()
        .foregroundStyle(numberColor)
        .lineLimit(1)
        .frame(width: circleSize, height: circleSize)
        .background {
            if isSelected {
                Circle().fill(accent.color)
            } else if isToday {
                Circle().strokeBorder(accent.color, lineWidth: 1.5)
            }
        }
    }
}

private struct MonthDayDropTargetModifier: ViewModifier {
    @Environment(\.accent) private var accent
    var enabled: Bool
    var day: LocalDay
    var reduceMotion: Bool
    var onDropTask: (String) -> Bool

    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if enabled {
            content
                .background(isTargeted ? accent.soft.opacity(0.45) : .clear)
                .overlay {
                    if isTargeted {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(accent.color, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
                .animation(Motion.toggle(reduceMotion), value: isTargeted)
                .dropDestination(for: CalendarArrangeDragPayload.self) { items, _ in
                    guard let item = items.first else { return false }
                    return onDropTask(item.arrangeTaskId)
                } isTargeted: { targeted in
                    isTargeted = targeted
                }
        } else {
            content
        }
    }
}

private struct WeekRowDropFallbackModifier: ViewModifier {
    var enabled: Bool
    var days: [LocalDay]
    var columnWidth: CGFloat
    var onDropTask: (String, LocalDay) -> Bool

    func body(content: Content) -> some View {
        if enabled {
            content.dropDestination(for: CalendarArrangeDragPayload.self) { items, location in
                guard let item = items.first, columnWidth > 0, !days.isEmpty else { return false }
                let col = max(0, min(days.count - 1, Int(floor(location.x / columnWidth))))
                return onDropTask(item.arrangeTaskId, days[col])
            }
        } else {
            content
        }
    }
}
