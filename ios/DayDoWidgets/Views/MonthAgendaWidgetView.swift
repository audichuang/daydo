import SwiftUI
import WidgetKit
import DayDoCore

/// Sizes for the 月曆＋今天 widget. The style (fonts, paddings) follows the canvas height; row
/// heights are then derived from the height left inside the padding so 6-week months and four
/// agenda rows fit every real canvas (e.g. 305.5×141 iPad, 321×148 iPhone).
struct MonthAgendaWidgetMetrics: Equatable {
    static let agendaRows = 4

    var outerPadding: EdgeInsets
    var columnGap: CGFloat
    var leftWidthRatio: CGFloat
    var monthFontSize: CGFloat
    var monthRowHeight: CGFloat
    var weekdayFontSize: CGFloat
    var weekdayRowHeight: CGFloat
    var headerGap: CGFloat
    var dayRowHeight: CGFloat
    var dayFontSize: CGFloat
    var todayPillHeight: CGFloat
    var todayPillWidth: CGFloat
    var dotSize: CGFloat
    var dotGap: CGFloat
    var itemRowHeight: CGFloat
    var itemGap: CGFloat
    var stripeHeight: CGFloat
    var timeFontSize: CGFloat
    var titleFontSize: CGFloat
    var overflowFontSize: CGFloat
    var emptyFontSize: CGFloat
    var weekCount: Int

    /// Height inside the outer padding.
    var availableHeight: CGFloat = 0
    /// Height the mini month needs: header rows plus one fixed-height row per week.
    var miniMonthHeight: CGFloat {
        monthRowHeight + weekdayRowHeight + headerGap + dayRowHeight * CGFloat(weekCount)
    }
    /// Height the agenda needs at its row cap.
    var agendaHeight: CGFloat {
        itemRowHeight * CGFloat(Self.agendaRows) + itemGap * CGFloat(Self.agendaRows - 1)
    }

    static func resolve(containerSize: CGSize, weekCount: Int) -> MonthAgendaWidgetMetrics {
        let isCompact = containerSize.height < 140
        let isSixWeek = weekCount >= 6
        var m: MonthAgendaWidgetMetrics
        if isCompact {
            m = MonthAgendaWidgetMetrics(
                outerPadding: EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8),
                columnGap: 6,
                leftWidthRatio: 0.49,
                monthFontSize: 10.5,
                monthRowHeight: 12,
                weekdayFontSize: 8,
                weekdayRowHeight: 9.5,
                headerGap: 1,
                dayRowHeight: 0,
                dayFontSize: 8.5,
                todayPillHeight: isSixWeek ? 10.5 : 12,
                todayPillWidth: 14.5,
                dotSize: isSixWeek ? 2 : 2.5,
                dotGap: isSixWeek ? 0.5 : 1,
                itemRowHeight: 22,
                itemGap: 4,
                stripeHeight: 13,
                timeFontSize: 9.5,
                titleFontSize: 11,
                overflowFontSize: 10,
                emptyFontSize: 11.5,
                weekCount: weekCount
            )
        } else {
            m = MonthAgendaWidgetMetrics(
                outerPadding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12),
                columnGap: 8,
                leftWidthRatio: 0.46,
                monthFontSize: 12,
                monthRowHeight: 15,
                weekdayFontSize: 9,
                weekdayRowHeight: 12,
                headerGap: 2,
                dayRowHeight: 0,
                dayFontSize: 10,
                todayPillHeight: isSixWeek ? 13.5 : 15,
                todayPillWidth: 18,
                dotSize: isSixWeek ? 2.5 : 3,
                dotGap: 1,
                itemRowHeight: 30,
                itemGap: 4,
                stripeHeight: 15,
                timeFontSize: 10.5,
                titleFontSize: 12,
                overflowFontSize: 10.5,
                emptyFontSize: 12.5,
                weekCount: weekCount
            )
        }
        let available = max(0, containerSize.height - m.outerPadding.top - m.outerPadding.bottom)
        m.availableHeight = available
        let header = m.monthRowHeight + m.weekdayRowHeight + m.headerGap
        m.dayRowHeight = max(0, available - header) / CGFloat(max(1, weekCount))
        // Pill and dot share the week row; shrink the pill (and its digits) before the row overflows.
        m.todayPillHeight = max(0, min(m.todayPillHeight, m.dayRowHeight - m.dotGap - m.dotSize))
        m.dayFontSize = min(m.dayFontSize, m.todayPillHeight - 1.5)
        let rows = CGFloat(agendaRows)
        m.itemRowHeight = max(0, min(m.itemRowHeight, (available - m.itemGap * (rows - 1)) / rows))
        m.stripeHeight = min(m.stripeHeight, m.itemRowHeight)
        return m
    }
}

struct MonthAgendaWidgetView: View {
    var data: WidgetCalendarData?
    var accent: WidgetAccent

    private typealias Metrics = MonthAgendaWidgetMetrics

    var body: some View {
        Group {
            if let data {
                content(data)
            } else {
                WidgetUnavailableView(
                    title: "月曆＋今天",
                    message: "開啟 DayDo 以顯示日曆與今日行程",
                    accent: accent
                )
                .widgetPadding(for: .systemMedium)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetDeepLink.calendar(nil).url)
    }

    private func content(_ data: WidgetCalendarData) -> some View {
        let weeks = data.miniWeeks

        return GeometryReader { geo in
            let metrics = Metrics.resolve(containerSize: geo.size, weekCount: weeks.count)
            let innerWidth = max(0, geo.size.width - metrics.outerPadding.leading - metrics.outerPadding.trailing)
            let dividerSpace = metrics.columnGap * 2 + 1
            let leftWidth = floor(max(0, innerWidth - dividerSpace) * metrics.leftWidthRatio)

            HStack(alignment: .top, spacing: metrics.columnGap) {
                miniMonthPane(data: data, weeks: weeks, metrics: metrics)
                    .frame(width: leftWidth)
                    .frame(maxHeight: .infinity, alignment: .top)

                Rectangle()
                    .fill(WidgetPalette.divider)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)

                todayAgendaPane(data: data, metrics: metrics)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(metrics.outerPadding)
        }
    }

    private func miniMonthPane(
        data: WidgetCalendarData,
        weeks: [[WidgetCalendarData.MiniDay]],
        metrics: Metrics
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(data.month.month) 月")
                .font(.system(size: metrics.monthFontSize, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(accent.text)
                .widgetAccentable()
                .frame(maxWidth: .infinity, alignment: .center)
                .frame(height: metrics.monthRowHeight)

            HStack(spacing: 0) {
                ForEach(LocalDay.weekdaySymbols, id: \.self) { sym in
                    Text(sym)
                        .font(.system(size: metrics.weekdayFontSize, weight: .medium))
                        .foregroundStyle(WidgetPalette.textMuted)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: metrics.weekdayRowHeight)
            .padding(.bottom, metrics.headerGap)

            VStack(spacing: 0) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.day) { cell in
                            let isToday = cell.isToday

                            Link(destination: WidgetDeepLink.calendar(cell.day).url) {
                                VStack(spacing: metrics.dotGap) {
                                    Text("\(cell.day.day)")
                                        .font(.system(size: metrics.dayFontSize, weight: isToday ? .bold : .medium))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                        .foregroundStyle(isToday ? accent.onAccent : WidgetPalette.textDay)
                                        .frame(width: metrics.todayPillWidth, height: metrics.todayPillHeight)
                                        .background(
                                            Capsule()
                                                .fill(isToday ? accent.color : .clear)
                                                .widgetAccentable()
                                        )
                                    Circle()
                                        .fill(cell.hasEvent ? (isToday ? accent.text : WidgetPalette.textSecondary) : .clear)
                                        .frame(width: metrics.dotSize, height: metrics.dotSize)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .opacity(cell.inMonth ? 1 : 0.35)
                        }
                    }
                    .frame(height: metrics.dayRowHeight)
                }
            }
        }
    }

    private func todayAgendaPane(data: WidgetCalendarData, metrics: Metrics) -> some View {
        let visible = Array(data.todayEvents.prefix(Metrics.agendaRows))
        let extra = max(0, data.todayEvents.count - visible.count)

        return Group {
            if visible.isEmpty {
                VStack {
                    Spacer(minLength: 0)
                    Text("今天沒有行程")
                        .font(.system(size: metrics.emptyFontSize))
                        .foregroundStyle(WidgetPalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: metrics.itemGap) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { idx, event in
                        let isLast = idx == visible.count - 1
                        if isLast && extra > 0 {
                            HStack(spacing: 4) {
                                agendaRow(event, metrics: metrics)
                                Link(destination: WidgetDeepLink.dayView(data.today).url) {
                                    Text("+\(extra)")
                                        .font(.system(size: metrics.overflowFontSize, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(WidgetPalette.textSecondary)
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                                .layoutPriority(1)
                            }
                            .frame(height: metrics.itemRowHeight)
                        } else {
                            agendaRow(event, metrics: metrics)
                                .frame(height: metrics.itemRowHeight)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func agendaRow(_ event: WidgetCalendarData.DayAgenda.Event, metrics: Metrics) -> some View {
        let done = event.isProjected ? false : event.task.isCompleted
        let hex = event.projectColorHex

        return Link(destination: WidgetDeepLink.task(event.task.id).url) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                    .widgetBarFill(.stripe, hex, completed: done)
                    .frame(width: 2.5, height: metrics.stripeHeight)

                Text(event.timeText ?? "全天")
                    .font(.system(size: metrics.timeFontSize, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(done ? WidgetPalette.eventBarSecondaryText(hex, completed: true) : WidgetPalette.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)

                Text(event.task.title)
                    .font(.system(size: metrics.titleFontSize, weight: .medium))
                    .foregroundStyle(WidgetPalette.eventBarText(hex, completed: done))
                    .strikethrough(done)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .opacity(event.isProjected ? CalendarProjection.projectedOccurrenceOpacity : 1)
            .contentShape(Rectangle())
        }
    }
}
