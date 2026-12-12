import SwiftUI
import UniformTypeIdentifiers
import DayDoCore

struct SectionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.isRegularWindow) private var isRegular
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var section: TaskSection
    var scope: TaskScope
    var closed: Bool
    var toggle: () -> Void
    @State private var dropTargetId: String?
    // TODO: lift swipedId to TaskListScreen to also close open row swipes on ScrollView phase change.
    @State private var swipedId: String?
    @State private var sectionSwipeToken = UUID()
    @State private var dateEditingTask: TodoTask?
    @State private var dateDraft = DateDraft()
    @State private var movingTask: TodoTask?
    @State private var deletingTask: TodoTask?

    private func titleColor(flat: Bool = false) -> Color {
        switch section.kind {
        case .overdue: flat ? Palette.flatRowOverdue : Palette.overdue
        case .completed, .trash: flat ? Palette.flatRowSecondary : Palette.textSecondary
        default: Palette.text
        }
    }

    var isViewerScope: Bool {
        if case .project(let id) = scope { return model.isViewer(projectId: id) }
        return false
    }

    /// Inside a single list the title already names it; rows skip the list label.
    var isProjectScope: Bool {
        switch scope {
        case .project, .smart(.inbox): return true
        default: return false
        }
    }

    var body: some View {
        if isRegular {
            content
        } else {
            content
                .card(16)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    /// Mac: a flat group like a desktop list ("⌄ 今天 5"), no card around it.
    private var macHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                .rotationEffect(.degrees(closed ? -90 : 0))
                .frame(width: 14)
            Text(section.title).txt(13, .semibold).foregroundStyle(titleColor())
            Text("\(section.tasks.count)")
                .txt(12)
                .foregroundStyle(Palette.textTertiary)
                .contentTransition(reduceMotion ? .identity : .numericText())
            Spacer()
            PostponeOverdueButton(section: section, isViewerScope: isViewerScope)
                .labelStyle(.titleOnly)
                .txt(12, .semibold).foregroundStyle(accent.text).buttonStyle(.press)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 28)
        .contentShape(Rectangle())
    }

    /// iPad regular width: flat section header aligned with the row checkbox edge.
    private var padHeader: some View {
        HStack(spacing: 8) {
            Text(section.title).txt(15, .semibold).foregroundStyle(titleColor(flat: true))
            Spacer()
            PostponeOverdueButton(section: section, isViewerScope: isViewerScope)
                .labelStyle(.titleOnly)
                .txt(13, .semibold)
                .foregroundStyle(Palette.flatRowAccentText(accent))
                .padding(.trailing, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.press)
                .hoverEffect(.highlight)
            Text("\(section.tasks.count)")
                .txt(13)
                .monospacedDigit()
                .foregroundStyle(Palette.flatRowSecondary)
                .contentTransition(reduceMotion ? .identity : .numericText())
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.flatRowSecondary)
                .rotationEffect(.degrees(closed ? -90 : 0))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var content: some View {
        VStack(spacing: 0) {
            Button {
                closeSwipe()
                toggle()
            } label: {
              if Platform.isMac {
                macHeader
              } else if isRegular {
                padHeader
              } else {
                HStack(spacing: 8) {
                    Text(section.title).txt(15, .bold).foregroundStyle(titleColor())
                    Spacer()
                    PostponeOverdueButton(section: section, isViewerScope: isViewerScope)
                        .labelStyle(.titleOnly)
                        .txt(13, .semibold).foregroundStyle(accent.text).padding(.trailing, 6).buttonStyle(.press)
                        .hoverEffect(.highlight)
                    Text("\(section.tasks.count)")
                        .txt(13)
                        .foregroundStyle(Palette.textTertiary)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textTertiary)
                        .rotationEffect(.degrees(closed ? -90 : 0))
                }
                .padding(.leading, 16).padding(.trailing, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
              }
            }
            .buttonStyle(.press(scale: 0.99, opacity: 0.92))
            .hoverEffect(.highlight)
            .accessibilityValue(closed ? "已收合" : "已展開")

            if !closed {
                let firstId = section.tasks.first?.id
                let canReorderSection = scope != .smart(.trash) && TaskGrouping.allowsManualReorder(section.kind)
                LazyVStack(spacing: 0) {
                    ForEach(Array(section.tasks.enumerated()), id: \.element.id) { idx, t in
                        let inTrash = scope == .smart(.trash)
                        let canEdit = scope != .smart(.trash) && !model.displaysCompleted(t) && !model.isViewer(projectId: t.projectId)
                        let canDrag = canEdit && (Platform.isMac || canReorderSection)
                        TaskRow(
                            task: t,
                            separator: t.id != firstId,
                            sectionKind: section.kind,
                            sectionId: section.id,
                            inTrash: inTrash,
                            selectsInline: true,
                            showProject: !isProjectScope,
                            flatPadStyle: true,
                            swipedId: inTrash ? nil : $swipedId,
                            onSwipeDate: inTrash ? nil : { openDateEditor(for: $0) },
                            onSwipeMove: inTrash ? nil : { movingTask = $0 },
                            onSwipeDelete: inTrash ? nil : { deletingTask = $0 }
                        )
                        .background(dropTargetId == t.id ? accent.soft.opacity(0.6) : .clear)
                        .overlay {
                            if dropTargetId == t.id {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(accent.color, lineWidth: 2)
                            }
                        }
                        // Mac: drag any editable row onto MacTodayTimeline or reorder inside allowed sections.
                        // iPhone/iPad: drag editable rows to reorder inside allowed sections.
                        .arrangeDraggable(
                            CalendarArrangeDragPayload(arrangeTaskId: t.id),
                            enabled: canDrag
                        ) {
                            Text(t.title)
                                .txt(14, .medium)
                                .foregroundStyle(Palette.text)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .taskReorderDropDestination(
                            enabled: canReorderSection,
                            isTargeted: { targeted in
                                if targeted {
                                    dropTargetId = t.id
                                } else if dropTargetId == t.id {
                                    dropTargetId = nil
                                }
                            },
                            onDrop: { payload in
                                handleReorderDrop(payload, toIndex: idx)
                            }
                        )
                        .id(TaskRowSelection(sectionId: section.id, taskId: t.id))
                        .transition(Motion.rowTransition(reduceMotion))
                    }
                }
                .onChange(of: section.tasks) { _, tasks in
                    dropTargetId = nil
                    if let id = swipedId, !tasks.contains(where: { $0.id == id }) {
                        swipedId = nil
                    }
                }
                .transition(Motion.expandTransition(reduceMotion))
            }
        }
        .onChange(of: swipedId) { _, newValue in
            if newValue != nil {
                NotificationCenter.default.post(name: .dayDoTaskRowSwipeOpened, object: sectionSwipeToken)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dayDoTaskRowSwipeOpened)) { note in
            guard (note.object as? UUID) != sectionSwipeToken, swipedId != nil else { return }
            closeSwipe()
        }
        .onChange(of: scope) { _, _ in
            swipedId = nil
        }
        .onChange(of: model.detailTaskId) { _, newId in
            if newId != nil { closeSwipe() }
        }
        .onChange(of: model.selectedTaskId) { _, newId in
            if newId != nil { closeSwipe() }
        }
        .sheet(item: $dateEditingTask) { target in
            DateEditorFlow(
                draft: $dateDraft,
                today: model.today,
                title: target.title,
                excludeTaskId: target.id,
                cancel: { dateEditingTask = nil },
                confirm: {
                    let d = dateDraft
                    model.updateTask(target.id) { u in
                        d.applyChanges(from: target, to: &u)
                    }
                    dateEditingTask = nil
                }
            )
            .environment(model)
            .adaptiveSheet(detents: [.large], macSize: CGSize(width: 420, height: 560))
        }
        .confirmationDialog(
            "移到清單",
            isPresented: Binding(get: { movingTask != nil }, set: { if !$0 { movingTask = nil } }),
            titleVisibility: .visible
        ) {
            ForEach(model.editableProjects) { p in
                Button(p.name) {
                    guard let target = movingTask else { return }
                    let id = target.id
                    Task { await model.perform { try await $0.moveTask(id: id, toProjectId: p.id) } }
                }
            }
        }
        .confirmationDialog(
            "刪除「\(deletingTask?.title ?? "")」？任務會移到垃圾桶。",
            isPresented: Binding(get: { deletingTask != nil }, set: { if !$0 { deletingTask = nil } }),
            titleVisibility: .visible
        ) {
            Button("刪除任務", role: .destructive) {
                guard let id = deletingTask?.id else { return }
                Task { await model.deleteTask(id: id) }
            }
        }
    }

    private func closeSwipe() {
        guard swipedId != nil else { return }
        withAnimation(Motion.rowSwipe(reduceMotion)) {
            swipedId = nil
        }
    }

    private func openDateEditor(for task: TodoTask) {
        dateDraft = DateDraft(task: task, today: model.today)
        dateEditingTask = task
    }

    private func handleReorderDrop(_ payload: CalendarArrangeDragPayload, toIndex: Int) -> Bool {
        dropTargetId = nil
        // TaskGrouping.sections sorts with day: nil, so match the same unclipped tie bucket here.
        guard let moving = section.tasks.first(where: { $0.id == payload.arrangeTaskId }),
              !model.displaysCompleted(moving),
              !model.isViewer(projectId: moving.projectId),
              let neighbors = TaskGrouping.reorderNeighbors(
                  in: section.tasks,
                  moving: moving.id,
                  toIndex: toIndex,
                  day: nil
              ) else {
            return false
        }
        model.reorderTask(id: moving.id, afterTaskId: neighbors.after?.id, beforeTaskId: neighbors.before?.id)
        return true
    }
}

private extension Notification.Name {
    static let dayDoTaskRowSwipeOpened = Notification.Name("dayDo.taskRowSwipeOpened")
}

private extension View {
    @ViewBuilder
    func taskReorderDropDestination(
        enabled: Bool,
        isTargeted: @escaping (Bool) -> Void,
        onDrop: @escaping (CalendarArrangeDragPayload) -> Bool
    ) -> some View {
        if enabled {
            self.dropDestination(for: CalendarArrangeDragPayload.self) { items, _ in
                guard let payload = items.first else { return false }
                return onDrop(payload)
            } isTargeted: { targeted in
                isTargeted(targeted)
            }
        } else {
            self
        }
    }
}

struct EmptyState: View {
    @Environment(AppModel.self) private var model
    var scope: TaskScope

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: scope == .smart(.trash) ? "trash" : "checkmark.circle").font(.system(size: 30, weight: .light)).foregroundStyle(Palette.textFaint)
            Text(message).txt(15).foregroundStyle(Palette.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .card()
    }

    var message: String {
        switch scope {
        case .smart(.today): Platform.isMac ? "今天沒有待辦。在上方輸入框新增一項。" : "今天沒有待辦。按右下角 ＋ 新增一項。"
        case .smart(.trash): "垃圾桶是空的"
        case .smart(.completed): "還沒有完成的任務"
        default: "這裡還沒有任務"
        }
    }
}

/// The single 「全部延到今天」 control; permission lives in AppModel.canPostponeOverdue.
struct PostponeOverdueButton: View {
    @Environment(AppModel.self) private var model
    let section: TaskSection
    let isViewerScope: Bool

    var body: some View {
        if model.canPostponeOverdue(section, viewerScope: isViewerScope) {
            Button("全部延到今天", systemImage: "arrow.uturn.forward") {
                model.postponeOverdue(tasks: section.tasks)
            }
        }
    }
}
