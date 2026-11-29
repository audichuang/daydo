import SwiftUI
import WidgetKit
import DayDoCore

struct MonthAgendaWidgetView: View {
    var data: WidgetCalendarData?
    var accent: WidgetAccent

    private struct Metrics {
        var outerPadding: EdgeInsets
        var columnGap: CGFloat
        var leftWidthRatio: CGFloat
        var monthFontSize: CGFloat
        var monthRowHeight: CGFloat
        var weekdayFontSize: CGFloat
        var weekdayRowHeight: CGFloat
        var headerGap: CGFloat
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

        static func resolve(containerSize: CGSize, weekCount: Int) -> Metrics {
            let isCompact = containerSize.height < 140
            let isSixWeek = weekCount >= 6
            if isCompact {
                return Metrics(
                    outerPadding: EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8),
                    columnGap: 6,
                    leftWidthRatio: 0.49,
                    monthFontSize: 10.5,
                    monthRowHeight: 12,
                    weekdayFontSize: 8,
                    weekdayRowHeight: 9.5,
                    headerGap: 1,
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
                    emptyFontSize: 11.5
                )
            }
            return Metrics(
                outerPadding: EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12),
                columnGap: 8,
                leftWidthRatio: 0.46,
                monthFontSize: 12,
                monthRowHeight: 15,
                weekdayFontSize: 9,
                weekdayRowHeight: 12,
                headerGap: 2,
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
                emptyFontSize: 12.5
            )
        }
    }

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
        let weeks = stride(from: 0, to: data.miniDays.count, by: 7).map { idx in
            Array(data.miniDays[idx..<min(idx + 7, data.miniDays.count)])
        }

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
        weeks: [[LocalDay]],
        metrics: Metrics
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(data.month.month) 月")
                .font(.system(size: metrics.monthFontSize, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(accent.text)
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
                ForEach(Array(weeks.enumerated()), id: \.offset) { wIdx, week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.self) { day in
                            let inMonth = day.month == data.month.month
                            let isToday = day == data.today
                            let hasEvent = inMonth && data.daysWithEvents.contains(day)

                            Link(destination: WidgetDeepLink.calendar(day).url) {
                                VStack(spacing: metrics.dotGap) {
                                    Text("\(day.day)")
                                        .font(.system(size: metrics.dayFontSize, weight: isToday ? .bold : .medium))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                        .foregroundStyle(isToday ? accent.onAccent : WidgetPalette.textDay)
                                        .frame(width: metrics.todayPillWidth, height: metrics.todayPillHeight)
                                        .background(
                                            Capsule()
                                                .fill(isToday ? accent.color : .clear)
                                        )
                                    Circle()
                                        .fill(hasEvent ? (isToday ? accent.text : WidgetPalette.textSecondary) : .clear)
                                        .frame(width: metrics.dotSize, height: metrics.dotSize)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .opacity(inMonth ? 1 : 0.35)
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

    private func todayAgendaPane(data: WidgetCalendarData, metrics: Metrics) -> some View {
        let visible = Array(data.todayEvents.prefix(4))
        let extra = max(0, data.todayEvents.count - visible.count)

        return Group {
            if visible.isEmpty {
                VStack {
                    Spacer(minLength: 0)
                    Text("今天沒有行程")
                        .font(.system(size: metrics.emptyFontSize))
                        .foregroundStyle(WidgetPalette.textMuted)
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
        let done = event.task.isCompleted
        let hex = event.projectColorHex

        return Link(destination: WidgetDeepLink.task(event.task.id).url) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                    .fill(WidgetPalette.eventBarStripe(hex, completed: done))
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
            .contentShape(Rectangle())
        }
    }
}
