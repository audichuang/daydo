import SwiftUI
import WidgetKit
import DayDoCore

/// Layout metrics for the medium 今日任務 widget so the header and visible task
/// rows always fit inside compact canvases (e.g. 253×117 iPad mini, 321×148 iPhone).
struct TodayMediumWidgetMetrics: Equatable {
    var outerPadding: EdgeInsets
    var columnGap: CGFloat
    var leftColumnWidth: CGFloat
    var dayFontSize: CGFloat
    var headerHeight: CGFloat
    var headerGap: CGFloat
    var composeButtonSize: CGFloat
    var rowHeight: CGFloat
    var rowGap: CGFloat
    var checkboxSize: CGFloat
    var checkboxHitWidth: CGFloat
    var titleFontSize: CGFloat
    var timeFontSize: CGFloat
    var maxVisibleRows: Int
    var availableHeight: CGFloat

    var contentHeight: CGFloat {
        headerHeight + headerGap + CGFloat(maxVisibleRows) * rowHeight + CGFloat(max(0, maxVisibleRows - 1)) * rowGap
    }

    static func resolve(containerSize: CGSize) -> TodayMediumWidgetMetrics {
        let isCompact = containerSize.height < 140
        let outerPadding: EdgeInsets
        let columnGap: CGFloat
        let leftColumnWidth: CGFloat
        let dayFontSize: CGFloat
        let headerHeight: CGFloat
        let headerGap: CGFloat
        let composeButtonSize: CGFloat
        let rowHeight: CGFloat
        let rowGap: CGFloat
        let checkboxSize: CGFloat
        let checkboxHitWidth: CGFloat
        let titleFontSize: CGFloat
        let timeFontSize: CGFloat

        if isCompact {
            outerPadding = EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
            columnGap = 10
            leftColumnWidth = 68
            dayFontSize = 30
            headerHeight = 18
            headerGap = 3
            composeButtonSize = 18
            rowHeight = 22
            rowGap = 1
            checkboxSize = 13
            checkboxHitWidth = 18
            titleFontSize = 12
            timeFontSize = 10
        } else {
            outerPadding = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
            columnGap = 14
            leftColumnWidth = 84
            dayFontSize = 36
            headerHeight = 20
            headerGap = 4
            composeButtonSize = 20
            rowHeight = 25
            rowGap = 2
            checkboxSize = 15
            checkboxHitWidth = 21
            titleFontSize = 13
            timeFontSize = 11
        }

        let availableHeight = max(0, containerSize.height - outerPadding.top - outerPadding.bottom)
        let rowsArea = max(0, availableHeight - headerHeight - headerGap)
        let fittingRows = max(1, Int(floor((rowsArea + rowGap) / (rowHeight + rowGap))))

        return TodayMediumWidgetMetrics(
            outerPadding: outerPadding,
            columnGap: columnGap,
            leftColumnWidth: leftColumnWidth,
            dayFontSize: dayFontSize,
            headerHeight: headerHeight,
            headerGap: headerGap,
            composeButtonSize: composeButtonSize,
            rowHeight: rowHeight,
            rowGap: rowGap,
            checkboxSize: checkboxSize,
            checkboxHitWidth: checkboxHitWidth,
            titleFontSize: titleFontSize,
            timeFontSize: timeFontSize,
            maxVisibleRows: fittingRows,
            availableHeight: availableHeight
        )
    }
}

/// Height budget for the large 今日任務 widget so completed rows only fill space that is really left
/// (e.g. 253×253 iPad mini). Constants mirror the fixed fonts and 34pt rows of `largeGroup`.
enum TodayLargeWidgetMetrics {
    static let headerHeight: CGFloat = 22 + 6
    static let groupOverhead: CGFloat = 6 + 18
    static let rowHeight: CGFloat = 34 + 2
    static let footerHeight: CGFloat = 6 + 14

    static func contentHeight(overdue: Int, today: Int, completed: Int, footer: Bool) -> CGFloat {
        [overdue, today, completed].filter { $0 > 0 }
            .reduce(headerHeight + (footer ? footerHeight : 0)) { $0 + groupOverhead + rowHeight * CGFloat($1) }
    }

    /// Active rows (overdue first) are cut only when they alone cannot fit; completed rows take what remains.
    static func layout(
        availableHeight: CGFloat,
        overdue: Int,
        today: Int,
        completed: Int
    ) -> (overdue: Int, today: Int, completed: Int) {
        let activeTotal = overdue + today
        func split(_ n: Int) -> (Int, Int) {
            let o = min(overdue, n)
            return (o, min(today, n - o))
        }
        var n = activeTotal
        while n > 1 {
            let (o, t) = split(n)
            if contentHeight(overdue: o, today: t, completed: 0, footer: n < activeTotal) <= availableHeight { break }
            n -= 1
        }
        let (o, t) = split(n)
        var c = n == activeTotal ? completed : 0
        while c > 0, contentHeight(overdue: o, today: t, completed: c, footer: false) > availableHeight { c -= 1 }
        return (o, t, c)
    }
}

struct TodayWidgetView: View {
    var data: WidgetTodayData?
    var family: WidgetFamily
    var accent: WidgetAccent
    /// Header and empty-state name: "今天", or the configured list in the 清單 widget.
    var title: String = "今天"
    /// Background tap target.
    var link: WidgetDeepLink = .today
    /// List the "+" composes into (nil = default list).
    var composeProjectId: String?
    /// Viewer lists hide "+".
    var canCompose: Bool = true

    @ViewBuilder
    var body: some View {
#if os(iOS) && !targetEnvironment(macCatalyst)
        switch family {
        case .accessoryCircular:
            accessoryCircular(data)
                .widgetURL(WidgetDeepLink.today.url)
        case .accessoryRectangular:
            accessoryRectangular(data)
                .widgetURL(WidgetDeepLink.today.url)
        case .accessoryInline:
            accessoryInline(data)
                .widgetURL(WidgetDeepLink.today.url)
        default:
            homeScreenBody
        }
#else
        homeScreenBody
#endif
    }

    private var homeScreenBody: some View {
        Group {
            if let data {
                switch family {
                case .systemSmall:
                    small(data)
                        .widgetPadding(for: family)
                case .systemMedium:
                    GeometryReader { proxy in
                        let metrics = TodayMediumWidgetMetrics.resolve(containerSize: proxy.size)
                        medium(data, metrics: metrics)
                    }
                case .systemLarge:
                    GeometryReader { proxy in
                        large(data, availableHeight: proxy.size.height)
                    }
                    .widgetPadding(for: family)
                default:
                    small(data)
                        .widgetPadding(for: family)
                }
            } else {
                WidgetUnavailableView(
                    title: title,
                    message: "開啟 DayDo 以顯示任務",
                    accent: accent
                )
                .widgetPadding(for: family)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(link.url)
    }

    @ViewBuilder
    private func composeLink(size: CGFloat) -> some View {
        if canCompose {
            WidgetComposeLink(accent: accent, size: size, projectId: composeProjectId)
        }
    }

#if os(iOS) && !targetEnvironment(macCatalyst)
    private func accessoryCircular(_ data: WidgetTodayData?) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(data.map { "\($0.accessorySummary.remainingCount)" } ?? "—")
                    .font(WidgetAccessoryTypography.circularCount)
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .widgetAccentable()
                Text("今天")
                    .font(WidgetAccessoryTypography.circularCaption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(4)
        }
    }

    private func accessoryRectangular(_ data: WidgetTodayData?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let summary = data?.accessorySummary {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(WidgetAccessoryTypography.rectangularIcon)
                    Text(summary.headline)
                        .font(WidgetAccessoryTypography.rectangularHeadline)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .widgetAccentable()

                if let nextTitle = summary.nextTaskTitle {
                    Text(nextTitle)
                        .font(WidgetAccessoryTypography.rectangularBody)
                        .lineLimit(summary.nextTaskTimeLabel.isEmpty ? 2 : 1)
                        .multilineTextAlignment(.leading)
                    if !summary.nextTaskTimeLabel.isEmpty {
                        Text(summary.nextTaskTimeLabel)
                            .font(WidgetAccessoryTypography.rectangularMeta)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text("全部完成")
                        .font(WidgetAccessoryTypography.rectangularBody)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(WidgetAccessoryTypography.rectangularIcon)
                    Text("今天")
                        .font(WidgetAccessoryTypography.rectangularHeadline)
                        .lineLimit(1)
                }
                .widgetAccentable()
                Text("開啟 DayDo")
                    .font(WidgetAccessoryTypography.rectangularBody)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func accessoryInline(_ data: WidgetTodayData?) -> some View {
        Label(data?.accessorySummary.inlineText ?? "DayDo 今天", systemImage: "checkmark.circle")
    }
#endif

    private func small(_ data: WidgetTodayData) -> some View {
        let maxVisible = 3
        let items = Array(data.displayItems.prefix(maxVisible))
        let visibleActiveCount = min(data.totalCount, maxVisible)
        let extra = max(0, data.totalCount - visibleActiveCount)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .foregroundStyle(accent.text)
                Spacer(minLength: 4)
                Text("\(data.totalCount)")
                    .font(.system(size: 24, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.text)
            }

            if items.isEmpty {
                Spacer(minLength: 0)
                Text("\(title)沒有待辦")
                    .font(.system(size: 12))
                    .foregroundStyle(WidgetPalette.textTertiary)
                Spacer(minLength: 0)
            } else {
                ForEach(items) { item in
                    let isDone = item.task.isCompleted
                    HStack(spacing: 3) {
                        WidgetTaskCheckboxButton(
                            task: item.task,
                            isViewer: item.isViewer,
                            accent: accent,
                            size: 12,
                            cornerRadius: 4,
                            lineWidth: 1.6,
                            hitWidth: 18,
                            hitHeight: 20
                        )
                        Text(item.task.title)
                            .font(.system(size: 12))
                            .foregroundStyle(isDone ? WidgetPalette.textTertiary : WidgetPalette.text)
                            .strikethrough(isDone, color: WidgetPalette.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if extra > 0 {
                    Text("另有 \(extra) 項")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(WidgetPalette.textTertiary)
                }
            }
        }
    }

    private func medium(_ data: WidgetTodayData, metrics m: TodayMediumWidgetMetrics) -> some View {
        let items = Array(data.displayItems.prefix(m.maxVisibleRows))
        return HStack(alignment: .top, spacing: m.columnGap) {
            VStack(alignment: .leading, spacing: 0) {
                Text("週\(LocalDay.weekdaySymbols[data.today.weekday])")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent.text)
                Text("\(data.today.day)")
                    .font(.system(size: m.dayFontSize, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.text)
                    .lineSpacing(0)
                Spacer(minLength: 0)
                Text("剩 \(data.totalCount) 項")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.textTertiary)
            }
            .frame(width: m.leftColumnWidth, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: m.headerGap) {
                HStack(alignment: .center, spacing: 4) {
                    Text(title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    composeLink(size: m.composeButtonSize)
                }
                .frame(height: m.headerHeight)

                if items.isEmpty {
                    Spacer(minLength: 0)
                    Text("\(title)沒有待辦")
                        .font(.system(size: 13))
                        .foregroundStyle(WidgetPalette.textTertiary)
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: m.rowGap) {
                        ForEach(items) { item in
                            let isDone = item.task.isCompleted
                            HStack(spacing: 2) {
                                WidgetTaskCheckboxButton(
                                    task: item.task,
                                    isViewer: item.isViewer,
                                    accent: accent,
                                    size: m.checkboxSize,
                                    cornerRadius: 5,
                                    lineWidth: 1.8,
                                    hitWidth: m.checkboxHitWidth,
                                    hitHeight: m.rowHeight
                                )
                                Link(destination: WidgetDeepLink.task(item.task.id).url) {
                                    HStack(spacing: 4) {
                                        Text(item.task.title)
                                            .font(.system(size: m.titleFontSize))
                                            .foregroundStyle(isDone ? WidgetPalette.textTertiary : WidgetPalette.text)
                                            .strikethrough(isDone, color: WidgetPalette.textTertiary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        if !item.timeLabel.isEmpty {
                                            Text(item.timeLabel)
                                                .font(.system(size: m.timeFontSize, weight: .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(isDone ? WidgetPalette.textTertiary : (item.isOverdue ? WidgetPalette.overdue : accent.text))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: m.rowHeight, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                            }
                            .frame(height: m.rowHeight)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(m.outerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func large(_ data: WidgetTodayData, availableHeight: CGFloat) -> some View {
        let fit = TodayLargeWidgetMetrics.layout(
            availableHeight: availableHeight,
            overdue: data.overdueItems.count,
            today: data.todayItems.count,
            completed: data.completedItems.count
        )
        let visibleOverdue = Array(data.overdueItems.prefix(fit.overdue))
        let visibleToday = Array(data.todayItems.prefix(fit.today))
        let shownActiveCount = visibleOverdue.count + visibleToday.count
        let visibleCompleted = Array(data.completedItems.prefix(fit.completed))
        let extra = max(0, data.totalCount - shownActiveCount)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(accent.text)
                        .lineLimit(1)
                    Text("\(data.today.month) 月 \(data.today.day) 日 週\(LocalDay.weekdaySymbols[data.today.weekday])・\(data.totalCount) 項")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(WidgetPalette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                composeLink(size: 22)
            }

            if visibleOverdue.isEmpty && visibleToday.isEmpty && visibleCompleted.isEmpty {
                Spacer(minLength: 0)
                Text("\(title)沒有待辦")
                    .font(.system(size: 13))
                    .foregroundStyle(WidgetPalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 0)
            } else {
                if !visibleOverdue.isEmpty {
                    largeGroup(title: "已逾期", titleColor: WidgetPalette.overdue, items: visibleOverdue)
                }
                if !visibleToday.isEmpty {
                    // Other scopes' rows span several dates (each row carries its date label).
                    largeGroup(title: title == "今天" ? "今天" : "待辦", titleColor: WidgetPalette.textSection, items: visibleToday)
                }
                if !visibleCompleted.isEmpty {
                    largeGroup(title: "已完成", titleColor: WidgetPalette.textTertiary, items: visibleCompleted)
                }
                Spacer(minLength: 0)
                if extra > 0 {
                    Text("另有 \(extra) 項")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(WidgetPalette.textTertiary)
                }
            }
        }
    }

    private func largeGroup(title: String, titleColor: Color, items: [WidgetTodayData.Item]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(titleColor)
                .padding(.top, 4)

            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isDone = item.task.isCompleted
                HStack(spacing: 2) {
                    WidgetTaskCheckboxButton(
                        task: item.task,
                        isViewer: item.isViewer,
                        accent: accent,
                        size: 15,
                        cornerRadius: 5,
                        lineWidth: 1.8,
                        hitWidth: 21,
                        hitHeight: 34
                    )
                    Link(destination: WidgetDeepLink.task(item.task.id).url) {
                        HStack(spacing: 4) {
                            Text(item.task.title)
                                .font(.system(size: 13))
                                .foregroundStyle(isDone ? WidgetPalette.textTertiary : WidgetPalette.text)
                                .strikethrough(isDone, color: WidgetPalette.textTertiary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            if !item.timeLabel.isEmpty {
                                Text(item.timeLabel)
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isDone ? WidgetPalette.textTertiary : (item.isOverdue ? WidgetPalette.overdue : accent.text))
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
                .frame(minHeight: 34)
                .overlay(alignment: .top) {
                    if index > 0 {
                        Rectangle()
                            .fill(WidgetPalette.divider)
                            .frame(height: 1)
                    }
                }
            }
        }
    }
}
