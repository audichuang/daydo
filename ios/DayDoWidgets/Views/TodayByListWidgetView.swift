import SwiftUI
import WidgetKit
import DayDoCore

/// Layout metrics for the 今日（依清單） widget. Adapts cell row capacity and
/// typography to real iPhone, iPad, iPad mini, and Mac widget canvases.
struct TodayByListWidgetMetrics: Equatable {
    var outerPadding: EdgeInsets
    var headerHeight: CGFloat
    var headerGap: CGFloat
    var headerTitleSize: CGFloat
    var headerMetaSize: CGFloat
    var composeButtonSize: CGFloat
    var gridGap: CGFloat
    var cellPadding: EdgeInsets
    var cellCornerRadius: CGFloat
    var listTitleSize: CGFloat
    var listHeaderHeight: CGFloat
    var listHeaderGap: CGFloat
    var rowHeight: CGFloat
    var rowGap: CGFloat
    var overflowRowHeight: CGFloat
    var checkboxSize: CGFloat
    var checkboxHitWidth: CGFloat
    var titleFontSize: CGFloat
    var timeFontSize: CGFloat
    var overflowFontSize: CGFloat
    var columns: Int
    var gridRows: Int
    var rowsAreaHeight: CGFloat
    /// Maximum task rows that fit when the cell does not overflow.
    var maxTaskRowsPerCell: Int
    /// Maximum task rows that fit alongside a dedicated footer "+N" row.
    var maxTaskRowsWithFooterOverflow: Int

    var maxCells: Int { columns * gridRows }

    /// Computes how many active and completed tasks to show and whether "+N" goes in the footer or header.
    /// Completed rows only fill remaining slots after active rows, are cut first on overflow, and never
    /// count toward the "+N" badge.
    func cellLayout(
        activeCount: Int,
        completedCount: Int
    ) -> (visibleActive: Int, visibleCompleted: Int, overflowCount: Int, overflowInFooter: Bool) {
        if activeCount <= maxTaskRowsPerCell {
            let remainingSlots = max(0, maxTaskRowsPerCell - activeCount)
            let visibleCompleted = min(completedCount, remainingSlots)
            return (activeCount, visibleCompleted, 0, false)
        }
        // Place "+N" in the footer whenever doing so still shows at least 2 task rows
        // (and does not drop below half the non-overflowing capacity).
        if maxTaskRowsWithFooterOverflow >= 2 {
            let visible = maxTaskRowsWithFooterOverflow
            return (visible, 0, activeCount - visible, true)
        }
        let visible = maxTaskRowsPerCell
        return (visible, 0, activeCount - visible, false)
    }

    static func resolve(
        containerSize: CGSize,
        family: WidgetFamily,
        groupCount: Int
    ) -> TodayByListWidgetMetrics {
        let isCompactHeight = containerSize.height < 140
        let isCompactLarge = family != .systemMedium && containerSize.height < 280
        let isCompact = isCompactHeight || isCompactLarge

        let columns: Int
        let gridRows: Int
        switch family {
        case .systemMedium:
            gridRows = 1
            columns = groupCount <= 1 ? 1 : 2
        case .systemExtraLarge:
            if groupCount <= 1 {
                columns = 1
                gridRows = 1
            } else if groupCount == 2 {
                columns = 2
                gridRows = 1
            } else if groupCount <= 4 {
                columns = 2
                gridRows = 2
            } else {
                columns = 3
                gridRows = 2
            }
        default: // .systemLarge and fallback
            if groupCount <= 1 {
                columns = 1
                gridRows = 1
            } else if groupCount == 2 {
                columns = 1
                gridRows = 2
            } else {
                columns = 2
                gridRows = 2
            }
        }

        let outerPadding: EdgeInsets
        let headerHeight: CGFloat
        let headerGap: CGFloat
        let headerTitleSize: CGFloat
        let headerMetaSize: CGFloat
        let composeButtonSize: CGFloat
        let gridGap: CGFloat
        let cellPadding: EdgeInsets
        let listTitleSize: CGFloat
        let listHeaderHeight: CGFloat
        let listHeaderGap: CGFloat
        let rowHeight: CGFloat
        let rowGap: CGFloat
        let overflowRowHeight: CGFloat
        let checkboxSize: CGFloat
        let checkboxHitWidth: CGFloat
        let titleFontSize: CGFloat
        let timeFontSize: CGFloat
        let overflowFontSize: CGFloat

        if isCompact {
            outerPadding = EdgeInsets(top: 9, leading: 10, bottom: 9, trailing: 10)
            headerHeight = 19
            headerGap = 5
            headerTitleSize = 13
            headerMetaSize = 10.5
            composeButtonSize = 19
            gridGap = 6
            cellPadding = EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
            listTitleSize = 11
            listHeaderHeight = 14
            listHeaderGap = 2
            rowHeight = 19
            rowGap = 1
            overflowRowHeight = 13
            checkboxSize = 11.5
            checkboxHitWidth = 16
            titleFontSize = 11.5
            timeFontSize = 9.5
            overflowFontSize = 10
        } else {
            outerPadding = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
            headerHeight = 22
            headerGap = 6
            headerTitleSize = 15
            headerMetaSize = 12
            composeButtonSize = 22
            gridGap = 8
            cellPadding = EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
            listTitleSize = 12
            listHeaderHeight = 16
            listHeaderGap = 3
            rowHeight = 20
            rowGap = 1
            overflowRowHeight = 13
            checkboxSize = 13
            checkboxHitWidth = 18
            titleFontSize = 12.5
            timeFontSize = 10.5
            overflowFontSize = 11
        }

        let availableHeight = max(0, containerSize.height - outerPadding.top - outerPadding.bottom)
        let gridHeight = max(0, availableHeight - headerHeight - headerGap)
        let totalGridGap = gridGap * CGFloat(max(0, gridRows - 1))
        let cellHeight = max(0, (gridHeight - totalGridGap) / CGFloat(max(1, gridRows)))
        let innerCellHeight = max(0, cellHeight - cellPadding.top - cellPadding.bottom)
        let rowsArea = max(0, innerCellHeight - listHeaderHeight - listHeaderGap)
        let fittingRows = max(1, Int(floor((rowsArea + rowGap) / (rowHeight + rowGap))))
        let rowsAreaWithFooter = max(0, rowsArea - overflowRowHeight - rowGap)
        let fittingRowsWithFooter = max(0, Int(floor((rowsAreaWithFooter + rowGap) / (rowHeight + rowGap))))

        return TodayByListWidgetMetrics(
            outerPadding: outerPadding,
            headerHeight: headerHeight,
            headerGap: headerGap,
            headerTitleSize: headerTitleSize,
            headerMetaSize: headerMetaSize,
            composeButtonSize: composeButtonSize,
            gridGap: gridGap,
            cellPadding: cellPadding,
            cellCornerRadius: 10,
            listTitleSize: listTitleSize,
            listHeaderHeight: listHeaderHeight,
            listHeaderGap: listHeaderGap,
            rowHeight: rowHeight,
            rowGap: rowGap,
            overflowRowHeight: overflowRowHeight,
            checkboxSize: checkboxSize,
            checkboxHitWidth: checkboxHitWidth,
            titleFontSize: titleFontSize,
            timeFontSize: timeFontSize,
            overflowFontSize: overflowFontSize,
            columns: columns,
            gridRows: gridRows,
            rowsAreaHeight: rowsArea,
            maxTaskRowsPerCell: fittingRows,
            maxTaskRowsWithFooterOverflow: fittingRowsWithFooter
        )
    }
}

struct TodayByListWidgetView: View {
    var data: WidgetTodayByListData?
    var family: WidgetFamily
    var accent: WidgetAccent

    var body: some View {
        Group {
            if let data {
                GeometryReader { proxy in
                    let metrics = TodayByListWidgetMetrics.resolve(
                        containerSize: proxy.size,
                        family: family,
                        groupCount: data.layoutGroupCount
                    )
                    content(data, metrics: metrics)
                }
            } else {
                WidgetUnavailableView(
                    title: "今天",
                    message: "開啟 DayDo 以顯示任務",
                    accent: accent
                )
                .widgetPadding(for: family)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetDeepLink.today.url)
    }

    private func content(_ data: WidgetTodayByListData, metrics m: TodayByListWidgetMetrics) -> some View {
        let visibleGroups = Array(data.groups.prefix(m.maxCells))
        let hiddenGroupCount = data.groups.dropFirst(visibleGroups.count).filter { !$0.items.isEmpty }.count

        return VStack(alignment: .leading, spacing: m.headerGap) {
            HStack(alignment: .center, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("今天")
                        .font(.system(size: m.headerTitleSize, weight: .bold))
                        .foregroundStyle(accent.text)
                        .widgetAccentable()
                    Text("\(data.today.month) 月 \(data.today.day) 日 週\(LocalDay.weekdaySymbols[data.today.weekday])・\(data.totalCount) 項")
                        .font(.system(size: m.headerMetaSize))
                        .monospacedDigit()
                        .foregroundStyle(WidgetPalette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if hiddenGroupCount > 0 {
                    Text("+\(hiddenGroupCount) 清單")
                        .font(.system(size: m.overflowFontSize, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(WidgetPalette.textTertiary)
                        .lineLimit(1)
                }
                WidgetComposeLink(accent: accent, size: m.composeButtonSize)
            }
            .frame(height: m.headerHeight)

            if visibleGroups.isEmpty {
                Spacer(minLength: 0)
                Text("今天沒有待辦")
                    .font(.system(size: 13))
                    .foregroundStyle(WidgetPalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 0)
            } else {
                VStack(spacing: m.gridGap) {
                    ForEach(0..<m.gridRows, id: \.self) { row in
                        HStack(spacing: m.gridGap) {
                            ForEach(0..<m.columns, id: \.self) { col in
                                let idx = row * m.columns + col
                                if idx < visibleGroups.count {
                                    listCell(visibleGroups[idx], metrics: m)
                                } else {
                                    Color.clear
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(m.outerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func listCell(_ group: WidgetTodayByListData.ListGroup, metrics m: TodayByListWidgetMetrics) -> some View {
        let layout = m.cellLayout(activeCount: group.items.count, completedCount: group.completedItems.count)
        let visibleItems = Array(group.items.prefix(layout.visibleActive))
            + Array(group.completedItems.prefix(layout.visibleCompleted))

        return VStack(alignment: .leading, spacing: m.listHeaderGap) {
            Link(destination: WidgetDeepLink.project(group.projectId).url) {
                HStack(spacing: 4) {
                    Text(group.projectName)
                        .font(.system(size: m.listTitleSize, weight: .bold))
                        .foregroundStyle(WidgetPalette.listHeaderText(group.projectColorHex))
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if layout.overflowCount > 0 && !layout.overflowInFooter {
                        Text("+\(layout.overflowCount)")
                            .font(.system(size: m.overflowFontSize, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetPalette.textTertiary)
                            .fixedSize()
                    }
                }
                .frame(height: m.listHeaderHeight)
                .contentShape(Rectangle())
            }

            VStack(alignment: .leading, spacing: m.rowGap) {
                ForEach(visibleItems) { item in
                    taskRow(item, metrics: m)
                }
                if layout.overflowCount > 0 && layout.overflowInFooter {
                    Link(destination: WidgetDeepLink.project(group.projectId).url) {
                        Text("+\(layout.overflowCount)")
                            .font(.system(size: m.overflowFontSize, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetPalette.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: m.overflowRowHeight, alignment: .center)
                            .padding(.leading, m.checkboxHitWidth + 2)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(m.cellPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            WidgetPalette.cellBackground,
            in: RoundedRectangle(cornerRadius: m.cellCornerRadius, style: .continuous)
        )
    }

    private func taskRow(_ item: WidgetTodayData.Item, metrics m: TodayByListWidgetMetrics) -> some View {
        let isDone = item.task.isCompleted
        return HStack(spacing: 2) {
            WidgetTaskCheckboxButton(
                task: item.task,
                isViewer: item.isViewer,
                accent: accent,
                size: m.checkboxSize,
                cornerRadius: 4,
                lineWidth: 1.6,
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
                    Spacer(minLength: 2)
                    if !item.timeLabel.isEmpty {
                        Text(item.timeLabel)
                            .font(.system(size: m.timeFontSize, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(isDone ? WidgetPalette.textTertiary : (item.isOverdue ? WidgetPalette.overdue : accent.text))
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: m.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .frame(height: m.rowHeight)
    }
}
