import SwiftUI
import DayDoCore

/// Upcoming / monthly charges list, sort menu, day filter chip, stopped section, and empty state.
struct SubscriptionListSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var shownMonth: LocalDay
    var today: LocalDay
    var summary: SubscriptionMonthSummary
    var allTasks: [TodoTask]
    var selectedDay: LocalDay?
    @Binding var sortMode: SubscriptionSchedule.SortMode
    var onClearDayFilter: () -> Void
    var onAdd: () -> Void
    var onEdit: (TodoTask) -> Void
    var onStop: (TodoTask) -> Void
    var onResume: (TodoTask) -> Void
    var onRequestDelete: (TodoTask) -> Void

    private var isCurrentMonth: Bool {
        shownMonth.firstOfMonth == today.firstOfMonth
    }

    private var isPastMonth: Bool {
        shownMonth.firstOfMonth < today.firstOfMonth
    }

    private var stoppedTasks: [TodoTask] {
        SubscriptionSchedule.stoppedSubscriptions(from: allTasks, today: today)
    }

    private var hasAnySubscription: Bool {
        allTasks.contains { $0.isSubscription && $0.deletedAt == nil && !$0.isCompleted }
    }

    private var baseOccurrences: (items: [SubscriptionOccurrence], isFallbackNextUpcoming: Bool) {
        if let selectedDay {
            let filtered = summary.occurrences.filter { $0.billingDay == selectedDay }
            return (filtered, false)
        }
        if isCurrentMonth {
            let remaining = summary.occurrences.filter { !$0.isBilled }
            if !remaining.isEmpty {
                return (remaining, false)
            }
            let lastOfMonth = LocalDay(
                year: shownMonth.year,
                month: shownMonth.month,
                day: shownMonth.daysInMonth
            )
            let upcoming = SubscriptionSchedule.upcomingOccurrences(
                tasks: allTasks,
                after: lastOfMonth,
                today: today
            )
            return (upcoming, !upcoming.isEmpty)
        }
        return (summary.occurrences, false)
    }

    private var sectionHeading: String {
        if isCurrentMonth {
            return "即將扣款"
        }
        if isPastMonth {
            return "\(shownMonth.month) 月已扣款"
        }
        return "\(shownMonth.month) 月扣款"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !hasAnySubscription {
                emptyStateCard
            } else {
                activeSection
                if !stoppedTasks.isEmpty {
                    stoppedSection
                }
            }
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "creditcard")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(Palette.textTertiary)
            Text("還沒有訂閱項目")
                .txt(17, .semibold)
                .foregroundStyle(Palette.text)
            Text("把固定扣款的服務記在這裡，一眼掌握每月支出。")
                .txt(13)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                onAdd()
            } label: {
                Label("新增訂閱", systemImage: "plus")
                    .txt(15, .semibold)
                    .foregroundStyle(accent.onAccent)
                    .padding(.horizontal, 18)
                    .frame(height: Platform.isMac ? 32 : 40)
                    .background(Capsule().fill(accent.color))
            }
            .buttonStyle(.press)
            .hoverEffect(.highlight)
            .padding(.top, 4)
            .accessibilityIdentifier("subscriptions.emptyAdd")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .card(16)
    }

    private var activeSection: some View {
        let resolved = baseOccurrences
        let sorted = SubscriptionSchedule.sortOccurrences(resolved.items, by: sortMode)
        let currencyGroups = sortMode == .amount
            ? SubscriptionSchedule.groupByCurrencyForAmountSort(resolved.items)
            : []

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(sectionHeading)
                    .txt(17, .bold)
                    .foregroundStyle(Palette.text)
                    .accessibilityIdentifier("subscriptions.listHeading")

                if let selectedDay {
                    Button {
                        onClearDayFilter()
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(selectedDay.month)月\(selectedDay.day)日")
                                .txt(12, .semibold)
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(accent.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent.soft))
                    }
                    .buttonStyle(.press)
                    .hoverEffect(.highlight)
                    .accessibilityLabel("清除 \(selectedDay.month)月\(selectedDay.day)日 篩選")
                    .accessibilityIdentifier("subscriptions.clearDayFilter")
                }

                Spacer(minLength: 4)

                if resolved.items.count > 1 {
                    Menu {
                        ForEach(SubscriptionSchedule.SortMode.allCases, id: \.self) { mode in
                            Button {
                                withAnimation(Motion.layout(reduceMotion)) {
                                    sortMode = mode
                                }
                            } label: {
                                if sortMode == mode {
                                    Label(mode.label, systemImage: "checkmark")
                                } else {
                                    Text(mode.label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(sortMode.label)
                                .txt(13, .medium)
                                .foregroundStyle(Palette.textSecondary)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.textTertiary)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: Platform.isMac ? 26 : 30)
                        .background(Capsule().fill(Palette.control))
                    }
                    .plainMenuOnMac()
                    .accessibilityLabel("排序方式：\(sortMode.label)")
                    .accessibilityIdentifier("subscriptions.sortMenu")
                }
            }
            .padding(.horizontal, 2)

            if resolved.isFallbackNextUpcoming {
                Text("本月已無待扣款，以下為接下來最近的扣款")
                    .txt(12)
                    .foregroundStyle(Palette.textTertiary)
                    .padding(.horizontal, 2)
            }

            if resolved.items.isEmpty {
                Text(selectedDay != nil ? "這一天沒有扣款" : "這個月沒有扣款項目")
                    .txt(14)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 22)
                    .card(16)
            } else if sortMode == .amount && currencyGroups.count > 1 {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(currencyGroups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader(title: group.currency)
                            occurrenceCard(group.occurrences)
                        }
                    }
                }
            } else {
                occurrenceCard(sorted)
            }
        }
    }

    private func occurrenceCard(_ items: [SubscriptionOccurrence]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, occ in
                SubscriptionChargeRow(
                    occurrence: occ,
                    today: today,
                    separator: idx > 0,
                    onTap: { onEdit(occ.task) },
                    onEdit: { onEdit(occ.task) },
                    onStop: { onStop(occ.task) },
                    onResume: { onResume(occ.task) },
                    onDelete: { onRequestDelete(occ.task) }
                )
            }
        }
        .card(16)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var stoppedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "已停訂")
                .accessibilityIdentifier("subscriptions.stoppedHeading")
            VStack(spacing: 0) {
                ForEach(Array(stoppedTasks.enumerated()), id: \.element.id) { idx, task in
                    StoppedSubscriptionRow(
                        task: task,
                        today: today,
                        separator: idx > 0,
                        onTap: { onEdit(task) },
                        onEdit: { onEdit(task) },
                        onResume: { onResume(task) },
                        onDelete: { onRequestDelete(task) }
                    )
                }
            }
            .card(16)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

private struct SubscriptionChargeRow: View {
    @Environment(AppModel.self) private var model
    var occurrence: SubscriptionOccurrence
    var today: LocalDay
    var separator: Bool
    var onTap: () -> Void
    var onEdit: () -> Void
    var onStop: () -> Void
    var onResume: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    private var isViewer: Bool {
        model.isViewer(projectId: occurrence.task.projectId)
    }

    private var isStopped: Bool {
        occurrence.task.repeat.map { SubscriptionSchedule.isStopped($0, on: today) } ?? false
    }

    private var formattedAmount: String {
        let amt = occurrence.subscription.decimalAmount ?? .zero
        return SubscriptionSchedule.formatAmount(amt, currency: occurrence.subscription.currency)
    }

    private var dateSubtitle: String {
        let base = SubscriptionSchedule.relativeBillingDateText(occurrence.billingDay, today: today)
        if occurrence.isBilled {
            return "\(base) · 已扣款"
        }
        return base
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                SubscriptionIconView(
                    icon: occurrence.subscription.icon,
                    title: occurrence.task.title,
                    size: SubscriptionMetrics.rowIconSize,
                    shadow: true
                )
                .opacity(occurrence.isBilled ? 0.72 : 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(occurrence.task.title)
                        .txt(15, .semibold)
                        .foregroundStyle(occurrence.isBilled ? Palette.textSecondary : Palette.text)
                        .lineLimit(1)
                    Text(dateSubtitle)
                        .txt(13)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(formattedAmount)
                    .txt(15, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(occurrence.isBilled ? Palette.textSecondary : Palette.text)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, Platform.isMac ? 10 : 12)
            .background(isHovered ? Palette.pressHighlight : .clear)
            .overlay(alignment: .top) {
                if separator {
                    Rectangle()
                        .fill(Palette.separatorSoft)
                        .frame(height: 1)
                        .padding(.leading, 64)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press(scale: 0.99, opacity: 0.94, highlight: Palette.pressHighlight))
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("編輯", systemImage: "pencil") { onEdit() }
            if !isViewer {
                if isStopped {
                    Button("恢復訂閱", systemImage: "arrow.clockwise") { onResume() }
                } else {
                    Button("停訂", systemImage: "pause.circle") { onStop() }
                }
                Divider()
                Button("刪除", systemImage: "trash", role: .destructive) { onDelete() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sub.row.\(occurrence.task.title)")
    }
}

private struct StoppedSubscriptionRow: View {
    @Environment(AppModel.self) private var model
    var task: TodoTask
    var today: LocalDay
    var separator: Bool
    var onTap: () -> Void
    var onEdit: () -> Void
    var onResume: () -> Void
    var onDelete: () -> Void

    @State private var isHovered = false

    private var isViewer: Bool {
        model.isViewer(projectId: task.projectId)
    }

    private var subtitle: String {
        if let rrule = task.repeat, let until = SubscriptionSchedule.untilDay(of: rrule) {
            let dateStr = until.year == today.year
                ? "\(until.month)月\(until.day)日"
                : "\(until.year)年\(until.month)月\(until.day)日"
            return "已於 \(dateStr) 停訂"
        }
        return "已停訂"
    }

    private var formattedAmount: String {
        guard let sub = task.subscription, let amt = sub.decimalAmount else { return "" }
        return SubscriptionSchedule.formatAmount(amt, currency: sub.currency)
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                SubscriptionIconView(
                    icon: task.subscription?.icon,
                    title: task.title,
                    size: SubscriptionMetrics.rowIconSize
                )
                .opacity(0.55)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .txt(15, .medium)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                    Text(subtitle)
                        .txt(13)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(formattedAmount)
                    .txt(14, .medium)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, Platform.isMac ? 10 : 12)
            .background(isHovered ? Palette.pressHighlight : .clear)
            .overlay(alignment: .top) {
                if separator {
                    Rectangle()
                        .fill(Palette.separatorSoft)
                        .frame(height: 1)
                        .padding(.leading, 64)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press(scale: 0.99, opacity: 0.94, highlight: Palette.pressHighlight))
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("編輯", systemImage: "pencil") { onEdit() }
            if !isViewer {
                Button("恢復訂閱", systemImage: "arrow.clockwise") { onResume() }
                Divider()
                Button("刪除", systemImage: "trash", role: .destructive) { onDelete() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sub.stopped.\(task.title)")
    }
}
