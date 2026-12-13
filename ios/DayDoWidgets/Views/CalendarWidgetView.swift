import SwiftUI
import WidgetKit
import DayDoCore

struct CalendarMonthWidgetMetrics: Equatable {
    var outerPadding: EdgeInsets
    var monthFontSize: CGFloat
    var monthRowHeight: CGFloat
    var weekdayFontSize: CGFloat
    var weekdayRowHeight: CGFloat
    var headerBottomGap: CGFloat
    var dayHeaderHeight: CGFloat
    var dayFontSize: CGFloat
    var todayPillHeight: CGFloat
    var todayPillMinWidth: CGFloat
    var barHeight: CGFloat
    var laneStep: CGFloat
    var barFontSize: CGFloat
    var overflowFontSize: CGFloat
    var showSingleDayTimePrefix: Bool
    var laneCap: Int

    static func resolve(containerSize: CGSize, family: WidgetFamily) -> CalendarMonthWidgetMetrics {
        let isCompactHeight = containerSize.height < 300
        let isXL = family == .systemExtraLarge
        if isCompactHeight {
            return CalendarMonthWidgetMetrics(
                outerPadding: EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8),
                monthFontSize: 11.5,
                monthRowHeight: 13,
                weekdayFontSize: 9,
                weekdayRowHeight: 10,
                headerBottomGap: 1,
                dayHeaderHeight: 11,
                dayFontSize: 9,
                todayPillHeight: 11,
                todayPillMinWidth: 13,
                barHeight: 10,
                laneStep: 11,
                barFontSize: isXL ? 10 : 9,
                overflowFontSize: isXL ? 9.5 : 8.5,
                showSingleDayTimePrefix: isXL,
                laneCap: 3
            )
        }
        return CalendarMonthWidgetMetrics(
            outerPadding: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8),
            monthFontSize: 12,
            monthRowHeight: 15,
            weekdayFontSize: 10,
            weekdayRowHeight: 12,
            headerBottomGap: 2,
            dayHeaderHeight: 14,
            dayFontSize: 10,
            todayPillHeight: 13,
            todayPillMinWidth: 16,
            barHeight: 11,
            laneStep: 12,
            barFontSize: isXL ? 10.5 : 9.5,
            overflowFontSize: isXL ? 10 : 9,
            showSingleDayTimePrefix: isXL,
            laneCap: 4
        )
    }

    func fittingLanes(containerHeight: CGFloat, weekCount: Int) -> Int {
        let count = max(1, weekCount)
        let headerTotal = outerPadding.top + outerPadding.bottom + monthRowHeight + weekdayRowHeight + headerBottomGap
        let gridHeight = max(0, containerHeight - headerTotal)
        return fittingLanes(rowHeight: gridHeight / CGFloat(count))
    }

    private func fittingLanes(rowHeight: CGFloat) -> Int {
        let available = rowHeight - dayHeaderHeight
        guard available >= barHeight else { return 0 }
        let gap = max(0, laneStep - barHeight)
        let count = Int(floor((available + gap) / laneStep))
        return min(laneCap, max(0, count))
    }
}

struct CalendarWidgetView: View {
    var data: WidgetCalendarData?
    var family: WidgetFamily
    var accent: WidgetAccent

    var body: some View {
        Group {
            if let data {
                switch family {
                case .systemSmall:
                    small(data)
                        .widgetPadding(for: family)
                case .systemMedium:
                    twoWeek(data)
                        .widgetPadding(for: family)
                case .systemLarge, .systemExtraLarge:
                    monthGrid(data)
                default:
                    small(data)
                        .widgetPadding(for: family)
                }
            } else {
                WidgetUnavailableView(
                    title: "日曆",
                    message: "開啟 DayDo 以顯示日曆",
                    accent: accent
                )
                .widgetPadding(for: family)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetDeepLink.calendar(nil).url)
    }

    private func small(_ data: WidgetCalendarData) -> some View {
        let weeks = data.miniWeeks
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(data.month.month) 月")
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(accent.text)
                .widgetAccentable()
                .padding(.leading, 2)

            weekdayHeader(fontSize: 9)

            VStack(spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { wIdx, week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.day) { cell in
                            let isToday = cell.isToday

                            VStack(spacing: 1) {
                                Text("\(cell.day.day)")
                                    .font(.system(size: 10, weight: isToday ? .bold : .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(isToday ? accent.text : WidgetPalette.textDay)
                                    .frame(width: 17, height: 17)
                                    .overlay {
                                        if isToday {
                                            Circle().strokeBorder(accent.text, lineWidth: 1.2)
                                        }
                                    }
                                Circle()
                                    .fill(cell.hasEvent ? WidgetPalette.textSecondary : .clear)
                                    .frame(width: 3, height: 3)
                            }
                            .frame(maxWidth: .infinity)
                            .opacity(cell.inMonth ? 1 : 0.38)
                        }
                    }
                    if wIdx < weeks.count - 1 {
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func twoWeek(_ data: WidgetCalendarData) -> some View {
        let weekCount = data.twoWeekLayout.weeks.count
        return VStack(alignment: .leading, spacing: 0) {
            weekdayHeader(fontSize: 9)
                .padding(.bottom, 2)

            GeometryReader { geo in
                let count = max(1, weekCount)
                let rowHeight = geo.size.height / CGFloat(count)
                let maxLanes = Self.fittingTwoWeekLanes(rowHeight: rowHeight, cap: 2)
                let layout = data.twoWeekLayout(maxLanes: maxLanes)

                VStack(spacing: 0) {
                    ForEach(Array(layout.weeks.enumerated()), id: \.offset) { _, week in
                        WidgetTwoWeekRowView(
                            week: week,
                            month: data.month,
                            today: data.today,
                            maxLanes: maxLanes,
                            projectColorsById: data.projectColorsById,
                            projectedKeys: data.projectedKeys,
                            accent: accent
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func monthGrid(_ data: WidgetCalendarData) -> some View {
        let weekCount = max(1, data.monthLayout.weeks.count)
        return GeometryReader { containerGeo in
            let metrics = CalendarMonthWidgetMetrics.resolve(containerSize: containerGeo.size, family: family)
            let maxLanes = metrics.fittingLanes(containerHeight: containerGeo.size.height, weekCount: weekCount)
            let layout = data.monthLayout(maxLanes: maxLanes, inlineOverflow: true)

            VStack(alignment: .leading, spacing: 0) {
                Text("\(String(data.month.year)) 年 \(data.month.month) 月")
                    .font(.system(size: metrics.monthFontSize, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(accent.text)
                    .widgetAccentable()
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: metrics.monthRowHeight)

                weekdayHeader(fontSize: metrics.weekdayFontSize)
                    .frame(height: metrics.weekdayRowHeight)
                    .padding(.bottom, metrics.headerBottomGap)

                VStack(spacing: 0) {
                    ForEach(Array(layout.weeks.enumerated()), id: \.offset) { _, week in
                        WidgetCalendarWeekView(
                            week: week,
                            month: data.month,
                            today: data.today,
                            metrics: metrics,
                            projectColorsById: data.projectColorsById,
                            projectedKeys: data.projectedKeys,
                            accent: accent
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(metrics.outerPadding)
        }
    }

    private static func fittingTwoWeekLanes(rowHeight: CGFloat, cap: Int) -> Int {
        let headerH: CGFloat = 18
        let laneStep: CGFloat = 12
        let moreH: CGFloat = 11
        let bottomMargin: CGFloat = 1
        let availableForLanes = rowHeight - headerH - moreH - bottomMargin
        let count = Int(floor(availableForLanes / laneStep))
        return min(cap, max(1, count))
    }

    private func weekdayHeader(fontSize: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(LocalDay.weekdaySymbols, id: \.self) { sym in
                Text(sym)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundStyle(WidgetPalette.textMuted)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct WidgetCalendarWeekView: View {
    var week: MonthLayout.Week
    var month: LocalDay
    var today: LocalDay
    var metrics: CalendarMonthWidgetMetrics
    var projectColorsById: [String: String]
    var projectedKeys: Set<CalendarProjection.ProjectedKey>
    var accent: WidgetAccent

    var body: some View {
        GeometryReader { geo in
            let colW = geo.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(week.days.enumerated()), id: \.offset) { col, day in
                        let inMonth = day.month == month.month
                        let isToday = day == today
                        let headerBadge = week.overflowBadges.first { $0.column == col && $0.lane == nil }

                        ZStack(alignment: .topLeading) {
                            Link(destination: WidgetDeepLink.calendar(day).url) {
                                Color.clear
                                    .frame(width: colW, height: geo.size.height)
                            }

                            HStack(spacing: 1) {
                                Link(destination: WidgetDeepLink.calendar(day).url) {
                                    Text("\(day.day)")
                                        .font(.system(size: metrics.dayFontSize, weight: isToday ? .bold : .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(isToday ? accent.onAccent : WidgetPalette.textDay)
                                        .padding(.horizontal, isToday ? 3 : 0)
                                        .frame(minWidth: metrics.todayPillMinWidth, minHeight: metrics.todayPillHeight, maxHeight: metrics.todayPillHeight)
                                        .background(
                                            Capsule()
                                                .fill(isToday ? accent.color : .clear)
                                                .widgetAccentable()
                                        )
                                }

                                if let headerBadge {
                                    Spacer(minLength: 0)
                                    Link(destination: WidgetDeepLink.dayView(day).url) {
                                        Text("+\(headerBadge.count)")
                                            .font(.system(size: metrics.overflowFontSize, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(WidgetPalette.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .padding(.leading, 2)
                            .padding(.trailing, headerBadge == nil ? 0 : 2)
                            .padding(.top, 0.5)
                        }
                        .frame(width: colW, height: geo.size.height, alignment: .topLeading)
                        .opacity(inMonth ? 1 : 0.38)
                    }
                }

                ForEach(Array(week.bars.enumerated()), id: \.offset) { _, bar in
                    let projected = CalendarProjection.ProjectedKey(bar.task).map(projectedKeys.contains) ?? false
                    let done = projected ? false : bar.task.isCompleted
                    let hex = projectColorsById[bar.task.projectId]
                    let barW = max(8, colW * CGFloat(bar.endColumn - bar.startColumn + 1) - 2)
                    let barX = colW * CGFloat(bar.startColumn) + 1
                    let barY = metrics.dayHeaderHeight + CGFloat(bar.lane) * metrics.laneStep

                    Link(destination: WidgetDeepLink.task(bar.task.id).url) {
                        HStack(spacing: 0) {
                            Rectangle()
                                .widgetBarFill(.stripe, hex, completed: done)
                                .frame(width: 2)
                            Text(Self.barTitle(bar, showSingleDayTimePrefix: metrics.showSingleDayTimePrefix))
                                .font(.system(size: metrics.barFontSize, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(WidgetPalette.eventBarText(hex, completed: done))
                                .strikethrough(done)
                                .lineLimit(1)
                                .padding(.leading, 2)
                                .padding(.trailing, 2)
                            Spacer(minLength: 0)
                        }
                        .frame(width: barW, height: metrics.barHeight, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .widgetBarFill(.chip, hex, completed: done)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                        .opacity(projected ? CalendarProjection.projectedOccurrenceOpacity : 1)
                    }
                    .offset(x: barX, y: barY)
                }

                ForEach(week.overflowBadges, id: \.column) { badge in
                    if let lane = badge.lane, badge.column < week.days.count {
                        let day = week.days[badge.column]
                        let inMonth = day.month == month.month
                        let badgeY = metrics.dayHeaderHeight + CGFloat(lane) * metrics.laneStep

                        Link(destination: WidgetDeepLink.dayView(day).url) {
                            Text("+\(badge.count)")
                                .font(.system(size: metrics.overflowFontSize, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(WidgetPalette.textSecondary)
                                .lineLimit(1)
                                .padding(.leading, 2)
                                .frame(width: max(8, colW - 2), height: metrics.barHeight, alignment: .leading)
                        }
                        .opacity(inMonth ? 1 : 0.5)
                        .offset(x: colW * CGFloat(badge.column) + 1, y: badgeY)
                    }
                }
            }
            .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(WidgetPalette.divider)
                .frame(height: 1)
        }
    }

    private static func barTitle(_ bar: MonthLayout.Bar, showSingleDayTimePrefix: Bool) -> String {
        let timePrefix: String
        if showSingleDayTimePrefix,
           !bar.continues,
           let schedule = bar.task.schedule,
           !schedule.isMultiDay,
           let startMinute = schedule.startMinute {
            timePrefix = "\(DateText.hm(startMinute)) "
        } else {
            timePrefix = ""
        }
        return (bar.continues ? "‹ " : "") + timePrefix + bar.task.title
    }
}

private struct WidgetTwoWeekRowView: View {
    var week: MonthLayout.Week
    var month: LocalDay
    var today: LocalDay
    var maxLanes: Int
    var projectColorsById: [String: String]
    var projectedKeys: Set<CalendarProjection.ProjectedKey>
    var accent: WidgetAccent

    var body: some View {
        let headerH: CGFloat = 18
        let laneStep: CGFloat = 12
        let barH: CGFloat = 11

        GeometryReader { geo in
            let colW = geo.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(week.days.enumerated()), id: \.offset) { _, day in
                        let inMonth = day.month == month.month
                        let isToday = day == today
                        Link(destination: WidgetDeepLink.calendar(day).url) {
                            Text("\(day.day)")
                                .font(.system(size: 10, weight: isToday ? .bold : .medium))
                                .monospacedDigit()
                                .foregroundStyle(isToday ? accent.onAccent : WidgetPalette.textDay)
                                .padding(.horizontal, 2)
                                .frame(minWidth: 15)
                                .frame(height: 15)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isToday ? accent.color : .clear)
                                        .widgetAccentable()
                                )
                                .padding(.leading, 2)
                                .padding(.top, 2)
                                .frame(width: colW, height: geo.size.height, alignment: .topLeading)
                                .opacity(inMonth ? 1 : 0.38)
                        }
                    }
                }

                ForEach(Array(week.bars.enumerated()), id: \.offset) { _, bar in
                    let projected = CalendarProjection.ProjectedKey(bar.task).map(projectedKeys.contains) ?? false
                    let done = projected ? false : bar.task.isCompleted
                    let hex = projectColorsById[bar.task.projectId]
                    let barW = max(8, colW * CGFloat(bar.endColumn - bar.startColumn + 1) - 2)
                    let barX = colW * CGFloat(bar.startColumn) + 1
                    let barY = headerH + CGFloat(bar.lane) * laneStep

                    Link(destination: WidgetDeepLink.task(bar.task.id).url) {
                        HStack(spacing: 0) {
                            Rectangle()
                                .widgetBarFill(.stripe, hex, completed: done)
                                .frame(width: 2)
                            Text((bar.continues ? "‹ " : "") + bar.task.title)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(WidgetPalette.eventBarText(hex, completed: done))
                                .strikethrough(done)
                                .lineLimit(1)
                                // The 2pt stripe replaces the old leading inset so titles keep their width.
                                .padding(.trailing, 2)
                            Spacer(minLength: 0)
                        }
                        .frame(width: barW, height: barH, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .widgetBarFill(.chip, hex, completed: done)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .opacity(projected ? CalendarProjection.projectedOccurrenceOpacity : 1)
                    }
                    .offset(x: barX, y: barY)
                }

                ForEach(week.overflow.keys.sorted(), id: \.self) { col in
                    if let count = week.overflow[col] {
                        let moreY = headerH + CGFloat(maxLanes) * laneStep
                        Text("＋\(count)")
                            .font(.system(size: 8.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetPalette.textSecondary)
                            .lineLimit(1)
                            .frame(width: colW - 4, height: 11, alignment: .leading)
                            .offset(x: colW * CGFloat(col) + 3, y: moreY)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(WidgetPalette.divider)
                .frame(height: 1)
        }
    }
}
