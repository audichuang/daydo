import Observation
import SwiftUI
import DayDoCore

func partnerOwner(for task: TodoTask, show: Bool, members: [Member]) -> Member? {
    guard show, !task.ownerId.isEmpty,
          let member = members.first(where: { $0.id == task.ownerId }),
          !member.isMe else { return nil }
    return member
}

struct OwnerAvatarBadge: View {
    var member: Member
    var size: CGFloat = 18
    var strokeWidth: CGFloat = 1.5

    var body: some View {
        AvatarView(member: member, size: size)
            .overlay(Circle().stroke(Palette.card, lineWidth: strokeWidth))
            .accessibilityHidden(true)
    }
}

/// Agenda row with a checkbox (清單 view): flat on iPad regular width, card row on phone.
struct AgendaRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var task: TodoTask
    var day: LocalDay
    var separator = false
    var flatPadStyle = false
    var showOwnerAvatar = false
    var showProject = true
    var isProjected = false
    var onOpen: (String) -> Void

    private var isDone: Bool {
        isProjected ? false : model.displaysCompleted(task)
    }

    var body: some View {
        if flatPadStyle {
            padBody
        } else {
            phoneBody
        }
    }

    /// Flat iPad agenda row on `Palette.background`: 3pt list-color strip, 18pt checkbox
    /// (44pt hit area), hairline separator, and T3 `Palette.flatRow*` colors without opacity dimming.
    private var padBody: some View {
        let project = model.project(task.projectId)
        let owner = partnerOwner(for: task, show: showOwnerAvatar, members: model.members)
        return HStack(alignment: .top, spacing: 0) {
            if task.isSubscription {
                SubscriptionIconView(
                    icon: task.subscription?.icon,
                    title: task.title,
                    size: SubscriptionMetrics.searchRowIconSize
                )
                .padding(.top, 10)
                .frame(width: 44, alignment: .top)
                .accessibilityHidden(true)
            } else if isProjected {
                Image(systemName: "repeat")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.flatRowTertiary)
                    .padding(.top, 13)
                    .frame(width: 44, alignment: .top)
                    .accessibilityHidden(true)
            } else {
                Button { toggle() } label: {
                    TaskCheckbox(done: isDone, priority: task.priority, size: 18)
                        .padding(.top, 11)
                        .frame(width: 44, alignment: .top)
                        .frame(minHeight: 44, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                .hoverEffect(.highlight)
                .disabled(model.isViewer(projectId: task.projectId))
                .accessibilityLabel((isDone ? "取消完成：" : "完成：") + task.title)
            }

            Button {
                onOpen(task.id)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(task.title)
                            .txt(17, .regular)
                            .foregroundStyle(isProjected ? Palette.flatRowSecondary : (isDone ? Palette.flatRowDone : Palette.text))
                            .strikethrough(isDone, color: Palette.flatRowDone)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if let owner {
                            OwnerAvatarBadge(member: owner)
                                .padding(.top, 2)
                        }
                    }
                    if !task.content.isEmpty {
                        Text(task.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
                            .txt(13)
                            .foregroundStyle(isProjected ? Palette.flatRowTertiary : (isDone ? Palette.flatRowDone : Palette.flatRowSecondary))
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text(DateText.agendaLine(task, includeDay: task.schedule?.isMultiDay ?? false))
                            .txt(13)
                            .monospacedDigit()
                            .foregroundStyle(isProjected ? Palette.flatRowTertiary : AgendaText.color(task, on: day, today: model.today, accent: accent, flat: true, isDone: isDone))
                        Spacer(minLength: 4)
                        if showProject, let project {
                            HStack(spacing: 5) {
                                ListDot(color: project.color)
                                Text(project.name)
                                    .txt(13)
                                    .foregroundStyle(Palette.flatRowTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }
                }
                .animation(Motion.check(reduceMotion), value: isDone)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
                .overlay(alignment: .top) {
                    if separator {
                        Rectangle().fill(Palette.separatorSoft).frame(height: 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press(scale: 0.99, opacity: 0.95, highlight: Palette.pressHighlightStrong))
            .hoverEffect(.highlight)
            .accessibilityValue(owner.map { "\($0.name)的" } ?? "")
            .accessibilityHint(isProjected ? "重複任務預覽，點按開啟原任務" : "")
        }
        .padding(.leading, 6)
        .overlay(alignment: .leading) {
            Rectangle().fill(isProjected ? Palette.flatRowTertiary : Palette.listColor(project?.color)).frame(width: 3)
        }
        .padding(.horizontal, 20)
    }

    private var phoneBody: some View {
        let project = model.project(task.projectId)
        let owner = partnerOwner(for: task, show: showOwnerAvatar, members: model.members)
        return HStack(alignment: .top, spacing: 12) {
            if task.isSubscription {
                SubscriptionIconView(
                    icon: task.subscription?.icon,
                    title: task.title,
                    size: SubscriptionMetrics.searchRowIconSize
                )
                .frame(width: 32, height: 34)
                .accessibilityHidden(true)
            } else if isProjected {
                Image(systemName: "repeat")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 32, height: 34)
                    .accessibilityHidden(true)
            } else {
                Button { toggle() } label: {
                    TaskCheckbox(done: isDone, priority: task.priority, size: 22).frame(width: 32, height: 34)
                }
                .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                .hoverEffect(.highlight)
                .disabled(model.isViewer(projectId: task.projectId))
                .accessibilityLabel((isDone ? "取消完成：" : "完成：") + task.title)
            }
            Button {
                onOpen(task.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(task.title).txt(17).foregroundStyle(isProjected ? Palette.textSecondary : (isDone ? Palette.done : Palette.text))
                            .strikethrough(isDone, color: Palette.done).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if let owner {
                            OwnerAvatarBadge(member: owner)
                                .padding(.top, 2)
                        }
                    }
                    if !task.content.isEmpty {
                        Text(task.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? "").txt(14).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Text(DateText.agendaLine(task, includeDay: task.schedule?.isMultiDay ?? false)).txt(14).foregroundStyle(isProjected ? Palette.textTertiary : AgendaText.color(task, today: model.today, accent: accent))
                        Spacer(minLength: 4)
                        if showProject {
                            Text(project?.name ?? "").txt(14).foregroundStyle(Palette.textTertiary).lineLimit(1)
                        }
                    }
                }
                .opacity(isDone ? 0.75 : 1)
                .animation(Motion.check(reduceMotion), value: isDone)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press(scale: 0.985, opacity: 0.95, highlight: Palette.pressHighlightStrong))
            .hoverEffect(.highlight)
            .accessibilityValue(owner.map { "\($0.name)的" } ?? "")
            .accessibilityHint(isProjected ? "重複任務預覽，點按開啟原任務" : "")
        }
        .padding(.leading, 14).padding(.trailing, 16).padding(.vertical, 12)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.listColor(project?.color)).frame(width: 4) }
        .opacity(isProjected ? Palette.projectedOccurrenceOpacity : 1)
    }

    func toggle() {
        model.toggleComplete(task)
    }
}

/// Timeline-style agenda row: date/time on the left, a connector, the card.
struct TimelineAgendaRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.textScale) private var textScale
    var task: TodoTask
    var day: LocalDay
    var last: Bool
    var showOwnerAvatar = false
    var isProjected = false
    var onOpen: (String) -> Void

    var body: some View {
        let done = isProjected ? false : task.isCompleted
        let owner = partnerOwner(for: task, show: showOwnerAvatar, members: model.members)
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 0) {
                if let m = task.schedule.flatMap({ DayLayout.clippedRange(for: $0, on: day)?.start }) {
                    Text(DateText.hm(m)).txt(15).foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(width: 48 * textScale, alignment: .trailing)
            .padding(.top, 12)
            VStack(spacing: 0) {
                if task.isSubscription {
                    SubscriptionIconView(
                        icon: task.subscription?.icon,
                        title: task.title,
                        size: SubscriptionMetrics.calendarInlineIconSize
                    )
                    .padding(.top, 15)
                } else {
                    Circle().strokeBorder(isProjected ? Palette.textTertiary : Palette.textSecondary, lineWidth: 1.5).frame(width: 14, height: 14).padding(.top, 16)
                }
                if !last { Rectangle().fill(Palette.separator).frame(width: 1.5).frame(maxHeight: .infinity) }
            }
            .frame(width: 14)
            Button {
                onOpen(task.id)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(DateText.agendaLine(task, includeDay: task.schedule?.isMultiDay ?? false))
                            .txt(15).foregroundStyle(isProjected ? Palette.textTertiary : AgendaText.color(task, today: model.today, accent: accent))
                        Spacer(minLength: 0)
                        if let owner {
                            OwnerAvatarBadge(member: owner)
                                .opacity(done ? 0.75 : 1)
                        }
                    }
                    Text(task.title).txt(17).foregroundStyle(isProjected ? Palette.textSecondary : (done ? Palette.done : Palette.text))
                        .strikethrough(done, color: Palette.done).multilineTextAlignment(.leading)
                    if !task.content.isEmpty {
                        Text(task.content.split(whereSeparator: \.isNewline).first.map(String.init) ?? "").txt(14).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .card(12)
            }
            .buttonStyle(.press(scale: 0.98, opacity: 0.92))
            .accessibilityValue(owner.map { "\($0.name)的" } ?? "")
            .accessibilityHint(isProjected ? "重複任務預覽，點按開啟原任務" : "")
            .padding(.bottom, 12)
        }
        .opacity(isProjected ? Palette.projectedOccurrenceOpacity : 1)
    }
}

enum AgendaText {
    static func color(
        _ t: TodoTask,
        on day: LocalDay? = nil,
        today: LocalDay,
        accent: AccentTheme,
        flat: Bool = false,
        isDone: Bool? = nil
    ) -> Color {
        let done = isDone ?? t.isCompleted
        if flat {
            return Palette.flatRowDateColor(
                for: t,
                isDone: done,
                today: today,
                displayDay: day,
                accent: accent
            )
        }
        if done { return Palette.done }
        return TaskGrouping.isOverdue(t, today: today) ? Palette.overdue : accent.text
    }
}
