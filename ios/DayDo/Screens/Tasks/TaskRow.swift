import SwiftUI
import UniformTypeIdentifiers
import DayDoCore

struct TaskRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var task: TodoTask
    var separator: Bool
    var sectionKind: TaskSection.Kind
    var sectionId: String? = nil
    var inTrash = false
    var selectsInline = false
    var showProject = true
    /// Flat iPad list row; only SectionCard's task lists opt in (search and Kanban sit on cards).
    var flatPadStyle = false
    /// Only list containers that pass a shared binding enable swipe actions (off in Kanban, search, trash, viewer lists, and Mac).
    var swipedId: Binding<String?>? = nil
    var onSwipeDate: ((TodoTask) -> Void)? = nil
    var onSwipeMove: ((TodoTask) -> Void)? = nil
    var onSwipeDelete: ((TodoTask) -> Void)? = nil

    private var canSwipe: Bool {
        swipedId != nil && !inTrash && !model.isViewer(projectId: task.projectId) && !task.isSubscription
    }

    private var isSelected: Bool {
        guard selectsInline && model.supportsInlineTaskDetail else { return false }
        if model.mountedWorkspaceTab == .search { return model.searchInspectorTaskId == task.id }
        if let sectionId, let selectedRow = model.selectedTaskRow {
            return selectedRow == TaskRowSelection(sectionId: sectionId, taskId: task.id)
        }
        return model.selectedTaskId == task.id
    }

    private var isDone: Bool {
        model.displaysCompleted(task)
    }

    var body: some View {
        if Platform.isMac {
            macBody
        } else if isRegular && flatPadStyle {
            padBody
        } else {
            phoneBody
        }
    }

    /// Mac: one dense desktop row, title and description on the left, date and list on the
    /// right (TickTick Mac layout) instead of the stacked three-line touch row.
    private var macBody: some View {
        let compact = model.compact
        let project = showProject ? model.project(task.projectId) : nil
        let line = dateLine
        return HStack(alignment: .top, spacing: 0) {
            if task.isSubscription {
                SubscriptionIconView(
                    icon: task.subscription?.icon,
                    title: task.title,
                    size: SubscriptionMetrics.searchRowIconSize - 4
                )
                .padding(.top, 8)
                .frame(width: 32, alignment: .top)
                .accessibilityHidden(true)
            } else {
                Button { toggle() } label: {
                    TaskCheckbox(done: isDone, priority: task.priority, size: 15)
                        .padding(.top, 9)
                        .frame(width: 32, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                .disabled(inTrash || model.isViewer(projectId: task.projectId))
                .accessibilityLabel((isDone ? "取消完成：" : "完成：") + task.title)
            }

            Button {
                model.openTask(task.id, sectionId: selectsInline ? sectionId : nil)
            } label: {
                // Title wins the width; date, countdown and list name truncate first (counts keep theirs).
                TitleTrailingRowLayout(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title)
                            .txt(15, isSelected ? .medium : .regular)
                            .foregroundStyle(isDone ? Palette.done : Palette.text)
                            .strikethrough(isDone, color: Palette.done)
                            .lineLimit(1)
                        if !compact, !task.content.isEmpty {
                            Text(firstLine(task.content)).txt(13).foregroundStyle(Palette.textSecondary).lineLimit(1)
                        }
                    }
                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 8) {
                            if !task.items.isEmpty {
                                Label("\(task.completedItemCount)/\(task.items.count)", systemImage: "list.bullet").labelStyle(MetaLabel()).fixedSize()
                            }
                            if task.commentCount > 0 {
                                Label("\(task.commentCount)", systemImage: "bubble.left").labelStyle(MetaLabel()).fixedSize()
                            }
                            if !task.attachments.isEmpty {
                                Label("\(task.attachments.count)", systemImage: "paperclip").labelStyle(MetaLabel()).fixedSize()
                            }
                            if task.repeat != nil && !isDone {
                                Image(systemName: "repeat").font(.system(size: 11)).foregroundStyle(Palette.textTertiary)
                            }
                            if let countdown = countdownText {
                                Text(countdown).txt(11, .semibold).foregroundStyle(accent.text).lineLimit(1)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(accent.soft))
                                    .accessibilityIdentifier("taskCountdownBadge")
                            }
                            if !line.isEmpty && !isDone {
                                Text(line).txt(13).monospacedDigit().foregroundStyle(dateColor).lineLimit(1)
                            }
                        }
                        if let project, !compact || line.isEmpty {
                            HStack(spacing: 4) {
                                ListDot(color: project.color)
                                Text(project.name).txt(12).foregroundStyle(Palette.textTertiary).lineLimit(1)
                            }
                        }
                    }
                }
                .opacity(isDone ? 0.75 : 1)
                .animation(Motion.check(reduceMotion), value: isDone)
                .padding(.vertical, 7)
                .padding(.trailing, 10)
                .overlay(alignment: .top) { if separator && !isSelected { Rectangle().fill(Palette.separatorSoft).frame(height: 1) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press(scale: 1, opacity: 0.95, highlight: Palette.pressHighlightStrong))
        }
        .padding(.leading, 4)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? Palette.navSelection : .clear))
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { menu }
    }

    /// iPad regular width: flat row on the main canvas with 1pt text-aligned hairlines,
    /// muted dates on completed tasks, and no whole-row opacity dimming.
    private var padBody: some View {
        let compact = model.compact
        let pad: CGFloat = compact ? 7 : 10
        let inlineProject = !hasPadMeta && showProject ? model.project(task.projectId) : nil
        return HStack(alignment: .top, spacing: 0) {
            if task.isSubscription {
                SubscriptionIconView(
                    icon: task.subscription?.icon,
                    title: task.title,
                    size: SubscriptionMetrics.searchRowIconSize
                )
                .padding(.top, pad)
                .frame(width: 44, alignment: .top)
                .accessibilityHidden(true)
            } else {
                Button {
                    if closeOpenSwipeIfNeeded() { return }
                    toggle()
                } label: {
                    TaskCheckbox(done: isDone, priority: task.priority, size: 18)
                        .padding(.top, pad + 1)
                        .frame(width: 44, alignment: .top)
                        .frame(minHeight: 44, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                .hoverEffect(.highlight)
                .disabled(inTrash || model.isViewer(projectId: task.projectId))
                .accessibilityLabel((isDone ? "取消完成：" : "完成：") + task.title)
            }

            Button {
                if closeOpenSwipeIfNeeded() { return }
                model.openTask(task.id, sectionId: selectsInline ? sectionId : nil)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    TitleTrailingRowLayout(spacing: 8, maxTrailingRatio: 0.4) {
                        Text(task.title)
                            .txt(17, isSelected ? .medium : .regular)
                            .foregroundStyle(isDone ? Palette.flatRowDone : Palette.text)
                            .strikethrough(isDone, color: Palette.flatRowDone)
                            .lineLimit(compact ? 1 : 2)
                            .multilineTextAlignment(.leading)
                            .layoutPriority(1)
                        if let project = inlineProject {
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
                    if !compact, !task.content.isEmpty {
                        Text(firstLine(task.content))
                            .txt(13)
                            .foregroundStyle(isDone ? Palette.flatRowDone : Palette.flatRowSecondary)
                            .lineLimit(1)
                    }
                    if hasPadMeta { padMeta }
                }
                .animation(Motion.check(reduceMotion), value: isDone)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, pad)
                .padding(.trailing, 13)
                .overlay(alignment: .top) {
                    if separator && !isSelected {
                        Rectangle().fill(Palette.separatorSoft).frame(height: 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press(scale: 0.99, opacity: 0.95, highlight: Palette.pressHighlightStrong))
            .hoverEffect(.highlight)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? accent.soft : .clear))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { menu }
        .taskSwipeRow(
            enabled: canSwipe,
            id: task.id,
            swipedId: swipedId,
            excludeLeadingEdgeWidth: 0,
            leadingActions: leadingSwipeActions,
            trailingActions: trailingSwipeActions
        )
    }

    /// Meta other than the list name; without it the list name rides on the title line
    /// instead of taking a line of its own.
    private var hasPadMeta: Bool {
        countdownText != nil || !padDateLine.isEmpty || !task.items.isEmpty
            || task.commentCount > 0 || !task.attachments.isEmpty
            || (task.repeat != nil && !isDone)
    }

    @ViewBuilder private var padMeta: some View {
        let project = showProject ? model.project(task.projectId) : nil
        let line = padDateLine
        HStack(spacing: 10) {
            if let countdown = countdownText {
                let badgeText = Palette.flatRowAccentText(accent)
                Text(countdown)
                    .txt(12, .semibold)
                    .foregroundStyle(badgeText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isSelected ? .clear : accent.soft))
                    .overlay(
                        Capsule().strokeBorder(
                            isSelected ? badgeText : .clear,
                            lineWidth: 1
                        )
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                    .accessibilityIdentifier("taskCountdownBadge")
            }
            if !line.isEmpty {
                Text(line)
                    .txt(13)
                    .monospacedDigit()
                    .foregroundStyle(resolvedDateColor(flat: true))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if !task.items.isEmpty {
                Label("\(task.completedItemCount)/\(task.items.count)", systemImage: "list.bullet")
                    .labelStyle(MetaLabel(color: Palette.flatRowTertiary))
            }
            if task.commentCount > 0 {
                Label("\(task.commentCount)", systemImage: "bubble.left")
                    .labelStyle(MetaLabel(color: Palette.flatRowTertiary))
            }
            if !task.attachments.isEmpty {
                Label("\(task.attachments.count)", systemImage: "paperclip")
                    .labelStyle(MetaLabel(color: Palette.flatRowTertiary))
            }
            if task.repeat != nil && !isDone {
                Image(systemName: "repeat").font(.system(size: 11)).foregroundStyle(Palette.flatRowTertiary)
            }
            Spacer(minLength: 0)
            if let project {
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
        .frame(minHeight: 18)
    }

    @ViewBuilder
    private var phoneBody: some View {
        let compact = model.compact
        let pad: CGFloat = compact ? 9 : 12
        HStack(alignment: .top, spacing: 0) {
            if task.isSubscription {
                SubscriptionIconView(
                    icon: task.subscription?.icon,
                    title: task.title,
                    size: SubscriptionMetrics.searchRowIconSize
                )
                .padding(.top, pad)
                .frame(width: 48, alignment: .top)
                .accessibilityHidden(true)
            } else {
                Button {
                    if closeOpenSwipeIfNeeded() { return }
                    toggle()
                } label: {
                    TaskCheckbox(done: isDone, priority: task.priority, size: 20)
                        .padding(.top, pad + 1)
                        .frame(width: 48, alignment: .top)
                        .frame(minHeight: 44, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                .hoverEffect(.highlight)
                .disabled(inTrash || model.isViewer(projectId: task.projectId))
                .accessibilityLabel((isDone ? "取消完成：" : "完成：") + task.title)
            }

            Button {
                if closeOpenSwipeIfNeeded() { return }
                model.openTask(task.id, sectionId: selectsInline ? sectionId : nil)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(task.title)
                            .txt(17)
                            .foregroundStyle(isDone ? Palette.done : Palette.text)
                            .strikethrough(isDone, color: Palette.done)
                            .lineLimit(compact ? 1 : 2)
                            .multilineTextAlignment(.leading)
                        if let countdown = countdownText {
                            Spacer(minLength: 4)
                            Text(countdown)
                                .txt(12, .semibold)
                                .foregroundStyle(accent.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accent.soft))
                                .fixedSize(horizontal: true, vertical: false)
                                .layoutPriority(1)
                                .accessibilityIdentifier("taskCountdownBadge")
                        }
                    }
                    if !compact, !task.content.isEmpty {
                        Text(firstLine(task.content)).txt(14).foregroundStyle(Palette.textSecondary).lineLimit(1)
                    }
                    if hasMeta { meta }
                }
                .opacity(isDone ? 0.75 : 1)
                .animation(Motion.check(reduceMotion), value: isDone)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, pad)
                .padding(.trailing, 16)
                .overlay(alignment: .top) { if separator && !isSelected { Rectangle().fill(Palette.separator).frame(height: 1) } }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press(scale: 0.985, opacity: 0.95, highlight: Palette.pressHighlightStrong))
            .hoverEffect(.highlight)
        }
        .background(isSelected ? accent.soft : .clear)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { menu }
        .taskSwipeRow(
            enabled: canSwipe,
            id: task.id,
            swipedId: swipedId,
            excludeLeadingEdgeWidth: isRegular ? 0 : DrawerMetrics.edgeWidth,
            leadingActions: leadingSwipeActions,
            trailingActions: trailingSwipeActions
        )
    }

    private var hasMeta: Bool {
        (!dateLine.isEmpty && !isDone) || !task.items.isEmpty || task.commentCount > 0 || !task.attachments.isEmpty
            || (task.repeat != nil && !isDone) || (showProject && model.project(task.projectId) != nil)
    }

    @ViewBuilder var meta: some View {
        let project = showProject ? model.project(task.projectId) : nil
        let line = dateLine
        HStack(spacing: 10) {
            if !line.isEmpty && !isDone {
                Text(line).txt(14).foregroundStyle(dateColor).lineLimit(1)
            }
            if !task.items.isEmpty {
                Label("\(task.completedItemCount)/\(task.items.count)", systemImage: "list.bullet").labelStyle(MetaLabel())
            }
            if task.commentCount > 0 {
                Label("\(task.commentCount)", systemImage: "bubble.left").labelStyle(MetaLabel())
            }
            if !task.attachments.isEmpty {
                Label("\(task.attachments.count)", systemImage: "paperclip").labelStyle(MetaLabel())
            }
            if task.repeat != nil && !isDone {
                Image(systemName: "repeat").font(.system(size: 11)).foregroundStyle(Palette.textTertiary)
            }
            Spacer(minLength: 0)
            if let project {
                HStack(spacing: 5) {
                    ListDot(color: project.color)
                    Text(project.name).txt(13).foregroundStyle(Palette.textTertiary).lineLimit(1)
                }
            }
        }
        .frame(minHeight: 18)
    }

    /// Day a single-day section stands for (明天, 未來 7 天 day groups); its header already names it.
    private var sectionDay: LocalDay? {
        switch sectionKind {
        case .tomorrow: return model.today.adding(days: 1)
        case .day(let day): return day
        default: return nil
        }
    }

    private func resolvedDateLine(includeTodayForCompleted: Bool = false) -> String {
        guard let s = task.schedule else { return "" }
        guard let day = sectionDay else {
            return DateText.taskLine(s, today: model.today, includeTodayDay: includeTodayForCompleted && isDone)
        }
        if s.isAllDay && !s.isMultiDay { return "" }
        return DateText.taskLine(s, on: day, today: model.today)
    }

    var dateLine: String { resolvedDateLine() }

    private var padDateLine: String { resolvedDateLine(includeTodayForCompleted: true) }

    var countdownText: String? {
        guard !isDone, !inTrash else { return nil }
        return DateText.countdownLabel(for: task, today: model.today)
    }

    var dateColor: Color { resolvedDateColor(flat: false) }

    private func resolvedDateColor(flat: Bool) -> Color {
        if flat {
            return Palette.flatRowDateColor(
                for: task,
                isDone: isDone,
                today: model.today,
                displayDay: sectionDay,
                forceOverdue: sectionKind == .overdue,
                accent: accent
            )
        }
        guard let s = task.schedule else { return Palette.textMuted }
        if sectionKind == .overdue || TaskGrouping.isOverdue(task, today: model.today) {
            return Palette.overdue
        }
        if s.occurs(on: model.today) {
            return accent.text
        }
        return s.startDay > model.today ? accent.text.opacity(0.85) : Palette.textMuted
    }

    func firstLine(_ s: String) -> String {
        s.split(whereSeparator: \.isNewline).first.map(String.init) ?? s
    }

    func toggle() {
        model.toggleComplete(task)
    }

    private func closeOpenSwipeIfNeeded() -> Bool {
        guard let swipedId, swipedId.wrappedValue != nil else { return false }
        withAnimation(Motion.rowSwipe(reduceMotion)) {
            swipedId.wrappedValue = nil
        }
        return true
    }

    private var leadingSwipeActions: [SwipeAction] {
        [
            SwipeAction(
                label: isDone ? "取消完成" : "完成",
                systemName: isDone ? "arrow.uturn.backward" : "checkmark",
                background: Palette.swipeComplete
            ) {
                toggle()
            },
        ]
    }

    private var trailingSwipeActions: [SwipeAction] {
        var actions: [SwipeAction] = []
        if let onSwipeDate {
            actions.append(
                SwipeAction(label: "日期", systemName: "calendar", background: Palette.swipeDate) {
                    onSwipeDate(task)
                }
            )
        }
        if let onSwipeMove {
            actions.append(
                SwipeAction(label: "移到清單", systemName: "folder", background: Palette.swipeMove) {
                    onSwipeMove(task)
                }
            )
        }
        if let onSwipeDelete {
            actions.append(
                SwipeAction(label: "刪除", systemName: "trash", background: Palette.swipeDelete, role: .destructive) {
                    onSwipeDelete(task)
                }
            )
        }
        return actions
    }

    @ViewBuilder var menu: some View {
        TaskContextMenu(task: task, inTrash: inTrash)
    }
}

private extension View {
    @ViewBuilder
    func taskSwipeRow(
        enabled: Bool,
        id: String,
        swipedId: Binding<String?>?,
        excludeLeadingEdgeWidth: CGFloat,
        leadingActions: [SwipeAction],
        trailingActions: [SwipeAction]
    ) -> some View {
        if enabled, let swipedId {
            SwipeActionRow(
                id: id,
                swipedId: swipedId,
                leadingActions: leadingActions,
                trailingActions: trailingActions,
                shiftStyle: .slide,
                excludeLeadingEdgeWidth: excludeLeadingEdgeWidth
            ) { _ in
                self
            }
        } else {
            self
        }
    }
}

/// Right-click / long-press actions for a task, shared by list rows and Mac calendar blocks.
struct TaskContextMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var task: TodoTask
    var inTrash = false

    var body: some View {
        menu
    }

    @ViewBuilder var menu: some View {
        let id = task.id
        let isViewer = model.isViewer(projectId: task.projectId)
        if inTrash {
            if !isViewer {
                Button("還原", systemImage: "arrow.uturn.backward") { Task { await model.restoreTask(id: id) } }
                Button("永久刪除", systemImage: "trash", role: .destructive) { Task { await model.purgeTask(id: id) } }
            }
        } else if task.isSubscription {
            Button("編輯訂閱", systemImage: "pencil") {
                model.openSubscriptionEditor(.edit(taskId: id))
            }
            if !isViewer {
                Button("刪除", systemImage: "trash", role: .destructive) {
                    Task { await model.deleteTask(id: id) }
                }
            }
        } else if !isViewer {
            if Platform.isMac {
                let done = model.displaysCompleted(task)
                Button(done ? "取消完成" : "完成", systemImage: done ? "circle" : "checkmark.circle") { model.toggleComplete(task) }
                Button("以便利貼開啟", systemImage: "note.text") {
                    MacWindowCoordinator.shared.openStickyNote(
                        taskId: id,
                        isSignedIn: model.isSignedIn,
                        openWindow: openWindow
                    )
                }
            }
            Menu("優先級", systemImage: "flag") {
                ForEach(AppModel.priorityMenuOrder, id: \.self) { p in
                    Button(p.label) { model.setTaskPriority(id: id, p) }
                }
            }
            Menu("移到清單", systemImage: "folder") {
                ForEach(model.editableProjects) { p in
                    Button(p.name) { Task { await model.perform { try await $0.moveTask(id: id, toProjectId: p.id) } } }
                }
            }
            Menu("日期", systemImage: "calendar") {
                Button("今天") { model.setTaskDay(id: id, model.today) }
                Button("明天") { model.setTaskDay(id: id, model.tomorrow) }
                Button("下週一") { model.setTaskDay(id: id, model.nextMonday) }
                Button("清除日期") { model.clearTaskDate(id: id) }
            }
            Button("刪除", systemImage: "trash", role: .destructive) {
                Task { await model.deleteTask(id: id) }
            }
        } else if Platform.isMac {
            Button("以便利貼開啟", systemImage: "note.text") {
                MacWindowCoordinator.shared.openStickyNote(
                    taskId: id,
                    isSignedIn: model.isSignedIn,
                    openWindow: openWindow
                )
            }
        }
    }
}

extension View {
    /// Mac only: on iPad a context menu would take the long press that drags calendar blocks.
    @ViewBuilder
    func macTaskContextMenu(_ task: TodoTask?) -> some View {
        if Platform.isMac, let task {
            contextMenu { TaskContextMenu(task: task) }
        } else {
            self
        }
    }
}

struct MetaLabel: LabelStyle {
    var color: Color = Palette.textTertiary
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 11))
            configuration.title.txt(13)
        }
        .foregroundStyle(color)
    }
}

/// Gives the task title priority on a title + inline list name row and caps the trailing
/// list name to `maxTrailingRatio` of the row width so it truncates first while the title
/// stays readable in narrow columns or at large text sizes.
private struct TitleTrailingRowLayout: Layout {
    var spacing: CGFloat = 8
    var maxTrailingRatio: CGFloat = 0.4

    static func allocateWidths(
        totalWidth: CGFloat,
        spacing: CGFloat,
        titleNatural: CGFloat,
        trailingNatural: CGFloat,
        maxTrailingRatio: CGFloat = 0.4
    ) -> (title: CGFloat, trailing: CGFloat) {
        let avail = max(0, totalWidth - spacing)
        let maxTrailing = floor(avail * maxTrailingRatio)
        let cappedTrailing = min(trailingNatural, maxTrailing)
        let minTrailing = min(cappedTrailing, min(72, floor(avail * 0.28)))
        let titleWidth = min(titleNatural, max(0, avail - minTrailing))
        let trailingWidth = min(cappedTrailing, max(0, avail - titleWidth))
        return (titleWidth, trailingWidth)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let title = subviews.first else { return .zero }
        guard subviews.count >= 2 else {
            return title.sizeThatFits(proposal)
        }
        let trailing = subviews[1]
        let titleNat = title.sizeThatFits(.unspecified)
        let trailingNat = trailing.sizeThatFits(.unspecified)
        guard let totalWidth = proposal.width, totalWidth.isFinite else {
            return CGSize(
                width: titleNat.width + spacing + trailingNat.width,
                height: max(titleNat.height, trailingNat.height)
            )
        }
        let (titleW, trailingW) = Self.allocateWidths(
            totalWidth: totalWidth,
            spacing: spacing,
            titleNatural: titleNat.width,
            trailingNatural: trailingNat.width,
            maxTrailingRatio: maxTrailingRatio
        )
        let titleDim = title.dimensions(in: ProposedViewSize(width: titleW, height: proposal.height))
        let trailingDim = trailing.dimensions(in: ProposedViewSize(width: trailingW, height: proposal.height))
        let titleBase = titleDim[.firstTextBaseline]
        let trailingBase = trailingDim[.firstTextBaseline]
        let top = max(titleBase, trailingBase)
        let bottom = max(titleDim.height - titleBase, trailingDim.height - trailingBase)
        return CGSize(width: totalWidth, height: top + bottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let title = subviews.first else { return }
        guard subviews.count >= 2 else {
            title.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
            return
        }
        let trailing = subviews[1]
        let titleNat = title.sizeThatFits(.unspecified)
        let trailingNat = trailing.sizeThatFits(.unspecified)
        let (titleW, trailingW) = Self.allocateWidths(
            totalWidth: bounds.width,
            spacing: spacing,
            titleNatural: titleNat.width,
            trailingNatural: trailingNat.width,
            maxTrailingRatio: maxTrailingRatio
        )
        let titleDim = title.dimensions(in: ProposedViewSize(width: titleW, height: bounds.height))
        let trailingDim = trailing.dimensions(in: ProposedViewSize(width: trailingW, height: bounds.height))
        let baseline = max(titleDim[.firstTextBaseline], trailingDim[.firstTextBaseline])
        title.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + baseline - titleDim[.firstTextBaseline]),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: titleW, height: titleDim.height)
        )
        trailing.place(
            at: CGPoint(x: bounds.maxX, y: bounds.minY + baseline - trailingDim[.firstTextBaseline]),
            anchor: .topTrailing,
            proposal: ProposedViewSize(width: trailingW, height: trailingDim.height)
        )
    }
}
