import SwiftUI
import UIKit
import DayDoCore

/// Standalone Mac Catalyst sticky-note window for a single task.
/// Title and description stay strictly read-only so there is never a second text editor
/// for the same task; double-clicking or clicking 「在 DayDo 中編輯」 focuses the main window.
struct MacStickyNoteView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let taskId: String?

    @State private var task: TodoTask?
    @State private var hasLoaded = false
    @State private var hostScene: UIWindowScene?
    @State private var editButtonHovered = false
    @State private var closeButtonHovered = false

    private struct LoadKey: Equatable {
        var taskId: String?
        var revision: Int
        var ready: Bool
        var isSignedIn: Bool
    }

    private var loadKey: LoadKey {
        LoadKey(
            taskId: taskId,
            revision: model.revision,
            ready: model.ready,
            isSignedIn: model.isSignedIn
        )
    }

    private var windowTitle: String {
        if let task, task.deletedAt == nil, !task.title.isEmpty {
            return task.title
        }
        return "便利貼"
    }

    var body: some View {
        ZStack {
            Palette.stickyBackground.ignoresSafeArea()

            if !model.ready {
                ProgressView()
                    .tint(Palette.textSecondary)
            } else if !model.isSignedIn {
                Color.clear
            } else if let task, task.deletedAt == nil {
                activeNote(task)
            } else if hasLoaded || taskId == nil {
                deletedNote
            } else {
                ProgressView()
                    .tint(Palette.textSecondary)
            }
        }
        .frame(
            minWidth: StickyNoteMetrics.minimumSize.width,
            minHeight: StickyNoteMetrics.minimumSize.height
        )
        .background {
            StickyNoteWindowBridge(
                taskId: taskId,
                title: windowTitle,
                onSceneResolved: { scene in
                    if hostScene !== scene {
                        hostScene = scene
                    }
                }
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onAppear {
            if Platform.isMac {
                MacWindowCoordinator.shared.registerOpenWindow(openWindow)
            }
        }
        .onChange(of: model.isSignedIn) { _, signedIn in
            if model.ready && !signedIn {
                closeWindow()
            }
        }
        .task(id: loadKey) {
            await loadTask()
        }
    }

    @ViewBuilder
    private func activeNote(_ task: TodoTask) -> some View {
        let isDone = model.displaysCompleted(task)
        let readOnly = model.isViewer(projectId: task.projectId)
        let project = model.project(task.projectId)

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            model.toggleComplete(task)
                        } label: {
                            TaskCheckbox(done: isDone, priority: task.priority, size: 17)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                        .hoverEffect(.highlight)
                        .disabled(readOnly || model.isSignOutLocked)
                        .accessibilityLabel((isDone ? "取消完成：" : "完成：") + task.title)
                        .accessibilityIdentifier("stickyNote.completeButton")

                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.title)
                                .txt(17, .bold)
                                .foregroundStyle(isDone ? Palette.textTertiary : Palette.text)
                                .strikethrough(isDone, color: Palette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("stickyNote.title")

                            if let schedule = task.schedule {
                                dateBadge(task: task, schedule: schedule, isDone: isDone)
                            }
                        }
                        .padding(.top, 3)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            openInMainWindow(task.id)
                        }
                    }

                    if !task.content.isEmpty {
                        descriptionText(task.content, isDone: isDone)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                openInMainWindow(task.id)
                            }
                    }

                    if !task.items.isEmpty {
                        checklistSection(task, readOnly: readOnly)
                    }
                }
                .animation(Motion.check(reduceMotion), value: isDone)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                openInMainWindow(task.id)
            }

            Rectangle()
                .fill(Palette.stickySeparator)
                .frame(height: 1)

            HStack(spacing: 8) {
                if let project {
                    HStack(spacing: 4) {
                        ListDot(color: project.color)
                        Text(project.name)
                            .txt(12)
                            .foregroundStyle(Palette.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    openInMainWindow(task.id)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 12, weight: .medium))
                        Text("在 DayDo 中編輯")
                            .txt(12, .medium)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(editButtonHovered ? Palette.stickyControl : .clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .onHover { editButtonHovered = $0 }
                .help("在 DayDo 主視窗中編輯此任務")
                .accessibilityIdentifier("stickyNote.editInDayDo")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func dateBadge(task: TodoTask, schedule: Schedule, isDone: Bool) -> some View {
        let text = DateText.taskLine(schedule, today: model.today, includeTodayDay: true)
        if !text.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: "calendar")
                    .font(.system(size: 11, weight: .medium))
                Text(text)
                    .txt(13)
                    .monospacedDigit()
                    .lineLimit(1)
                if task.repeat != nil {
                    Image(systemName: "repeat")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .foregroundStyle(dateColor(for: task, isDone: isDone))
            .accessibilityIdentifier("stickyNote.date")
        }
    }

    private func dateColor(for task: TodoTask, isDone: Bool) -> Color {
        switch FlatTaskRowColors.dateRole(for: task, isDone: isDone, today: model.today) {
        case .done: Palette.textTertiary
        case .overdue: Palette.flatRowOverdue
        case .today: Palette.flatRowAccentText(accent)
        case .secondary: Palette.textSecondary
        }
    }

    @ViewBuilder
    private func descriptionText(_ content: String, isDone: Bool) -> some View {
        let linked = DescriptionLinks.linkified(content)
        if linked.runs.contains(where: { $0.link != nil }) {
            Text(linked)
                .txt(13)
                .lineSpacing(4)
                .foregroundStyle(isDone ? Palette.textTertiary : Palette.textSecondary)
                .tint(accent.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("stickyNote.description")
        } else {
            Text(content)
                .txt(13)
                .lineSpacing(4)
                .foregroundStyle(isDone ? Palette.textTertiary : Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("stickyNote.description")
        }
    }

    @ViewBuilder
    private func checklistSection(_ task: TodoTask, readOnly: Bool) -> some View {
        let doneCount = task.items.filter { model.displaysChecklistItemDone($0, in: task) }.count
        VStack(alignment: .leading, spacing: 4) {
            Rectangle()
                .fill(Palette.stickySeparator)
                .frame(height: 1)
                .padding(.bottom, 4)

            HStack {
                Text("子任務")
                    .txt(12, .semibold)
                    .foregroundStyle(Palette.textTertiary)
                Spacer()
                Text("\(doneCount) / \(task.items.count)")
                    .txt(12, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textTertiary)
            }
            .padding(.bottom, 4)

            ForEach(task.items) { item in
                let itemDone = model.displaysChecklistItemDone(item, in: task)
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        model.toggleChecklistItem(item, in: task)
                    } label: {
                        Circle()
                            .strokeBorder(itemDone ? accent.color : Palette.checkboxMuted, lineWidth: 1.5)
                            .background(Circle().fill(itemDone ? accent.color : .clear))
                            .overlay {
                                if itemDone {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Palette.onLightFill)
                                }
                            }
                            .frame(width: 16, height: 16)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                    .hoverEffect(.highlight)
                    .disabled(readOnly || model.isSignOutLocked)
                    .accessibilityLabel((itemDone ? "取消完成：" : "完成：") + item.title)

                    Text(item.title)
                        .txt(13)
                        .foregroundStyle(itemDone ? Palette.textTertiary : Palette.text)
                        .strikethrough(itemDone, color: Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .animation(Motion.check(reduceMotion), value: itemDone)
            }
        }
    }

    private var deletedNote: some View {
        VStack(spacing: 12) {
            Image(systemName: "trash")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Palette.textTertiary)
            VStack(spacing: 4) {
                Text("此任務已刪除")
                    .txt(15, .semibold)
                    .foregroundStyle(Palette.text)
                Text("任務已刪除或移至垃圾桶")
                    .txt(13)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            Button {
                closeWindow()
            } label: {
                Text("關閉視窗")
                    .txt(13, .medium)
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(closeButtonHovered ? Palette.stickySeparator : Palette.stickyControl)
                    )
            }
            .buttonStyle(.plain)
            .onHover { closeButtonHovered = $0 }
            .accessibilityIdentifier("stickyNote.closeDeletedButton")
        }
        .padding(16)
    }

    private func loadTask() async {
        guard model.ready else { return }
        if !model.isSignedIn {
            task = nil
            hasLoaded = true
            closeWindow()
            return
        }
        guard let taskId, !taskId.isEmpty else {
            task = nil
            hasLoaded = true
            return
        }
        let fetched = try? await model.api.getTask(id: taskId)
        guard !Task.isCancelled else { return }
        task = fetched
        hasLoaded = true
    }

    private func openInMainWindow(_ id: String) {
        MacWindowCoordinator.shared.registerOpenWindow(openWindow)
        model.openTaskFromStickyNote(id)
    }

    private func closeWindow() {
        if let scene = hostScene {
            MacWindowCoordinator.shared.closeScene(scene)
        } else {
            dismiss()
        }
    }
}

/// Bridges the sticky-note window's `UIWindowScene` into `MacWindowCoordinator`,
/// applies its Mac size restrictions/titlebar, and keeps its appearance aligned with `model.appearance`.
private struct StickyNoteWindowBridge: UIViewRepresentable {
    var taskId: String?
    var title: String
    var onSceneResolved: @MainActor (UIWindowScene) -> Void

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.taskId = taskId
        view.windowTitle = title
        view.onSceneResolved = onSceneResolved
        return view
    }

    func updateUIView(_ uiView: BridgeView, context: Context) {
        uiView.taskId = taskId
        uiView.windowTitle = title
        uiView.onSceneResolved = onSceneResolved
        uiView.syncScene()
    }

    static func dismantleUIView(_ uiView: BridgeView, coordinator: ()) {
        uiView.detachScene()
    }

    final class BridgeView: UIView {
        var taskId: String?
        var windowTitle = "便利貼"
        var onSceneResolved: (@MainActor (UIWindowScene) -> Void)?
        private weak var registeredScene: UIWindowScene?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            syncScene()
        }

        func syncScene() {
            guard let scene = window?.windowScene else { return }
            if registeredScene !== scene {
                detachScene()
                registeredScene = scene
            }
            MacWindowCoordinator.shared.registerStickyNoteScene(scene, taskId: taskId)
            onSceneResolved?(scene)
            AppearanceApplier.applyCurrentStyle(to: scene)
            if Platform.isMac {
                let applyInitialFrame = MacWindowCoordinator.shared.consumeInitialStickyGeometryFlag(for: scene)
                Platform.configureMacStickyNoteWindow(
                    in: scene,
                    title: windowTitle,
                    minimumSize: StickyNoteMetrics.minimumSize,
                    defaultSize: StickyNoteMetrics.defaultSize,
                    applyInitialFrame: applyInitialFrame
                )
            }
        }

        func detachScene() {
            if let scene = registeredScene {
                MacWindowCoordinator.shared.unregisterStickyNoteScene(scene)
                registeredScene = nil
            }
        }
    }
}
