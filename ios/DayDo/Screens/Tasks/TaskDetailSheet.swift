import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import DayDoCore

/// 3a / 3b · Task detail as a half-height sheet that expands to full on iPhone,
/// or as an inline editor pane on iPad. Title and description edits are buffered
/// and committed with 儲存 (which lights up once something changed); toggles apply immediately.
struct TaskDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var taskId: String

    @State private var detent: PresentationDetent = .fraction(0.56)
    @State private var dirty = false

    var body: some View {
        TaskDetailContent(
            taskId: taskId,
            isInline: false,
            isLargeDetent: detent == .large,
            onToggleDetent: {
                withAnimation(Motion.toggle(reduceMotion)) { detent = detent == .large ? .fraction(0.56) : .large }
            },
            onExpandForDate: {
                withAnimation(Motion.toggle(reduceMotion)) { detent = .large }
            },
            onDirtyChange: { dirty = $0 },
            onClose: { dismiss() }
        )
        .interactiveDismissDisabled(dirty)
        .adaptiveSheet(detents: [.fraction(0.56), .large], selection: $detent, dragIndicator: .visible, macSize: CGSize(width: 500, height: 580))
    }
}

struct TaskDetailEmptyState: View {
    var body: some View {
        ZStack {
            Palette.card.ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "checkmark.square")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(Palette.textFaint)
                Text("選擇一項任務查看詳情")
                    .txt(15)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// Coordinates buffered title/description saves for one `TaskDetailContent` instance.
/// Serializes overlapping saves so edits made while an async save is in flight are
/// still committed after the running save completes (including after the editor disappears),
/// while keeping drafts intact if a save fails.
@MainActor
@Observable
final class TaskTextSaveCoordinator {
    enum Trigger {
        case manual
        case auto
    }

    var title = ""
    private(set) var titleBaseline = ""
    var content = ""
    private(set) var contentBaseline = ""
    private(set) var savedFlash = false
    private(set) var isSaving = false
    var isDeleting = false

    private var inFlightTitle = false
    private var inFlightContent = false
    private var pendingTrigger: Trigger?
    private var saveTask: Task<Void, Never>?

    var titleDirty: Bool { title != titleBaseline }
    var contentDirty: Bool { content != contentBaseline }
    var isDirty: Bool { titleDirty || contentDirty }

    func applyLoaded(title loadedTitle: String, content loadedContent: String, force: Bool) {
        if force || (!inFlightTitle && !titleDirty) {
            title = loadedTitle
            titleBaseline = loadedTitle
        }
        if force || (!inFlightContent && !contentDirty) {
            content = loadedContent
            contentBaseline = loadedContent
        }
    }

    func requestSave(
        taskId: String,
        isDeleted: Bool,
        canEdit: @escaping @MainActor () -> Bool,
        auto: Bool,
        checkNotDeleted: @escaping @MainActor () async -> Bool,
        commit: @escaping @MainActor (UpdateTaskInput) async -> Bool
    ) {
        guard !isDeleting, canEdit() else { return }
        if auto && isDeleted { return }
        let trigger: Trigger = auto ? .auto : .manual

        if isSaving {
            if pendingTrigger != .manual {
                pendingTrigger = trigger
            }
            return
        }

        guard nextInput(taskId: taskId, auto: auto) != nil else { return }

        isSaving = true
        saveTask = Task { [self] in
            defer {
                inFlightTitle = false
                inFlightContent = false
                isSaving = false
                pendingTrigger = nil
                saveTask = nil
            }
            var activeTrigger: Trigger? = trigger
            while let current = activeTrigger {
                activeTrigger = nil
                guard !isDeleting, canEdit() else { return }
                let isAuto = current == .auto
                guard let (input, savedTitle, savedContent) = nextInput(taskId: taskId, auto: isAuto) else {
                    if let queued = pendingTrigger {
                        pendingTrigger = nil
                        activeTrigger = queued
                    }
                    continue
                }
                if isAuto {
                    guard await checkNotDeleted() else {
                        pendingTrigger = nil
                        return
                    }
                    guard !isDeleting, canEdit() else { return }
                }
                inFlightTitle = savedTitle != nil
                inFlightContent = savedContent != nil
                let succeeded = await commit(input)
                inFlightTitle = false
                inFlightContent = false
                if succeeded {
                    if let savedTitle { titleBaseline = savedTitle }
                    if let savedContent { contentBaseline = savedContent }
                    savedFlash = true
                }
                if let queued = pendingTrigger {
                    pendingTrigger = nil
                    activeTrigger = queued
                }
            }
        }
    }

    func waitForIdle() async {
        while let task = saveTask {
            await task.value
        }
    }

    private func nextInput(taskId: String, auto: Bool) -> (input: UpdateTaskInput, title: String?, content: String?)? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let saveTitle = titleDirty && (!auto || !trimmedTitle.isEmpty)
        let saveContent = contentDirty
        guard saveTitle || saveContent else { return nil }
        var input = UpdateTaskInput(taskId: taskId)
        if saveTitle { input.title = title }
        if saveContent { input.content = content }
        return (input, saveTitle ? title : nil, saveContent ? content : nil)
    }
}

struct TaskDetailContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var taskId: String
    var isInline: Bool = false
    var showCloseButton: Bool = false
    var showBackButton: Bool = false
    var isLargeDetent: Bool = false
    var onToggleDetent: (() -> Void)? = nil
    var onExpandForDate: (() -> Void)? = nil
    var onDirtyChange: ((Bool) -> Void)? = nil
    var onClose: () -> Void

    enum Page { case detail, date, time }

    @State private var task: TodoTask?
    @State private var textSaver = TaskTextSaveCoordinator()
    @State private var editingContent = false
    @State private var page: Page = .detail
    // Unconfirmed date-panel drafts apply only on 確定; leaving the editor (tab switch,
    // task switch, compact switch, or close) intentionally cancels them.
    @State private var draft = DateDraft()
    @State private var newItem = ""
    @State private var showRaw = false
    @State private var addingTag = false
    @State private var tagText = ""
    private enum AttachmentDownloadError {
        case notUploaded
        case failed
    }

    @State private var importing = false
    @State private var preview: URL?
    @State private var downloadingAttachmentIds: Set<String> = []
    @State private var attachmentErrors: [String: AttachmentDownloadError] = [:]
    @State private var attachmentError: String?
    @State private var padPendingSaveFlash = false
    @State private var padShowingSaved = false
    @State private var padSavedFlashToken = 0
    @FocusState private var focus: Field?
    enum Field { case title, content, item }

    private struct SavedTextKey: Equatable {
        var title: String
        var content: String
        var flashed: Bool
    }

    private var savedTextKey: SavedTextKey {
        SavedTextKey(title: textSaver.titleBaseline, content: textSaver.contentBaseline, flashed: textSaver.savedFlash)
    }

    private var isPadInline: Bool {
        isInline && !Platform.isMac
    }

    var dirty: Bool {
        guard let task, !model.isViewer(projectId: task.projectId) else { return false }
        return textSaver.isDirty
    }

    var body: some View {
        ZStack {
            Palette.card.ignoresSafeArea()
            switch page {
            case .detail: detail
            case .date, .time:
                DateEditorFlow(draft: $draft, today: model.today, title: task?.title ?? "", excludeTaskId: task?.id,
                               cancel: { page = .detail }, confirm: commitDate)
            }
        }
        .onChange(of: dirty) { _, newValue in
            onDirtyChange?(newValue)
            if newValue {
                padShowingSaved = false
            }
        }
        .onChange(of: savedTextKey) { _, key in
            guard isPadInline, padPendingSaveFlash, key.flashed, !dirty else { return }
            padPendingSaveFlash = false
            padShowingSaved = true
            padSavedFlashToken += 1
        }
        .task(id: padSavedFlashToken) {
            guard padSavedFlashToken > 0, padShowingSaved else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.toggle(reduceMotion)) {
                padShowingSaved = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if isInline && phase == .background {
                saveText(auto: true)
            }
        }
        .onDisappear {
            saveText(auto: true)
            if isInline {
                if model.inlineDetailSubpageTaskId == taskId {
                    model.inlineDetailSubpageTaskId = nil
                }
                if model.inlineDetailFocusedTaskId == taskId {
                    model.inlineDetailFocusedTaskId = nil
                }
            }
        }
        .onChange(of: page, initial: true) { _, newPage in
            guard isInline else { return }
            if newPage == .detail {
                if model.inlineDetailSubpageTaskId == taskId {
                    model.inlineDetailSubpageTaskId = nil
                }
            } else {
                model.inlineDetailSubpageTaskId = taskId
            }
        }
        .onChange(of: focus, initial: true) { oldFocus, newFocus in
            if newFocus != .content && (oldFocus == .content || newFocus != nil) {
                editingContent = false
            }
            guard isInline else { return }
            if newFocus == nil {
                if model.inlineDetailFocusedTaskId == taskId {
                    model.inlineDetailFocusedTaskId = nil
                }
            } else {
                model.inlineDetailFocusedTaskId = taskId
            }
        }
        .onChange(of: model.detailFocusTrigger) { _, _ in
            guard isInline, page == .detail, let task, !model.isViewer(projectId: task.projectId) else { return }
            focus = .title
        }
        .task(id: model.revision) { await load() }
        .quickLookPreview($preview)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case let .success(urls) = result else { return }
            addFiles(urls)
        }
        .alert("新增標籤", isPresented: $addingTag) {
            TextField("標籤名稱", text: $tagText)
            Button("取消", role: .cancel) {}
            Button("新增") { addTag(tagText) }
        } message: {
            Text("輸入新標籤，或從下方既有標籤選擇")
        }
        .alert("無法加入附件", isPresented: Binding(get: { attachmentError != nil }, set: { if !$0 { attachmentError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(attachmentError ?? "")
        }
    }

    // MARK: Detail page

    @ViewBuilder var detail: some View {
        @Bindable var textSaver = textSaver
        if let task {
            let readOnly = model.isViewer(projectId: task.projectId)
            let isDone = model.displaysCompleted(task)
            VStack(spacing: 0) {
                header(task, readOnly: readOnly)
                ScrollView {
                    VStack(alignment: .leading, spacing: isPadInline ? 14 : 16) {
                        statusRow(task, readOnly: readOnly, isDone: isDone)
                        TextField("任務標題", text: $textSaver.title, axis: .vertical)
                            .txt(isPadInline ? 20 : 22, isPadInline ? .semibold : .bold)
                            .foregroundStyle(isDone ? Palette.done : Palette.text)
                            .strikethrough(isDone, color: Palette.done)
                            .lineLimit(1...6)
                            .focused($focus, equals: .title)
                            .disabled(readOnly)
                            .accessibilityIdentifier("taskTitleField")
                        tagsRow(task, readOnly: readOnly)
                        if task.schedule != nil {
                            countdownRow(task, readOnly: readOnly)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("描述").txt(isPadInline ? 13 : 12, .semibold).foregroundStyle(Palette.textTertiary)
                            descriptionField(readOnly: readOnly)
                        }
                        checklist(task, readOnly: readOnly)
                        attachments(task, readOnly: readOnly)
                        if task.importNote != nil || task.sourceRaw != nil { importCard(task) }
                        Text(footer(task)).txt(12).foregroundStyle(Palette.textDisabled)
                    }
                    .padding(.horizontal, isPadInline ? 18 : 20)
                    .padding(.top, 6)
                    .padding(.bottom, 48)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        } else {
            ProgressView().tint(Palette.textSecondary)
        }
    }

    @ViewBuilder
    private func descriptionField(readOnly: Bool) -> some View {
        @Bindable var textSaver = textSaver
        let currentContent = textSaver.content
        // Plain-text descriptions stay a TextField so keyboard (Tab) navigation can still reach them.
        let linked: AttributedString? = !currentContent.isEmpty && (readOnly || (!editingContent && focus != .content))
            ? DescriptionLinks.linkified(currentContent) : nil
        if let linked, linked.runs.contains(where: { $0.link != nil }) {
            let text = Text(linked)
                .txt(15)
                .lineSpacing(6)
                .foregroundStyle(Palette.textBody)
                .tint(accent.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
                .accessibilityIdentifier("taskContentField")
                .accessibilityValue(currentContent)
            if readOnly {
                text
            } else {
                text.onTapGesture {
                    editingContent = true
                }
            }
        } else {
            TextField("新增描述", text: $textSaver.content, axis: .vertical)
                .txt(15)
                .lineSpacing(6)
                .foregroundStyle(Palette.textBody)
                .lineLimit(2...30)
                .focused($focus, equals: .content)
                .disabled(readOnly)
                .accessibilityIdentifier("taskContentField")
                .onAppear {
                    if editingContent {
                        focus = .content
                    }
                }
        }
    }

    func header(_ task: TodoTask, readOnly: Bool) -> some View {
        HStack(spacing: isPadInline ? 2 : 8) {
            if showBackButton {
                Button(action: onClose) {
                    if isPadInline {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    } else {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.textDay)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Palette.control))
                    }
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .help("返回")
                .accessibilityLabel("返回列表")
                .accessibilityIdentifier("taskDetailBack")
            }

            if let onToggleDetent {
                Button(action: onToggleDetent) {
                    Image(systemName: isLargeDetent ? "chevron.down" : "chevron.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.textDay)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Palette.control))
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .accessibilityLabel(isLargeDetent ? "收合為半屏" : "展開為全屏")
            }

            Menu {
                ForEach(model.editableProjects) { p in
                    Button(p.name) {
                        let id = task.id
                        Task { await model.perform { try await $0.moveTask(id: id, toProjectId: p.id) } }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    ListDot(color: model.project(task.projectId)?.color, size: 9)
                    Text(model.project(task.projectId)?.name ?? "清單").txt(15, .semibold).lineLimit(1)
                    if !readOnly {
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(Palette.textDay)
                .padding(.leading, isPadInline && !showBackButton ? 6 : 0)
                .frame(height: isPadInline ? 44 : 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .plainMenuOnMac()
            .hoverEffect(.highlight)
            .disabled(readOnly)
            .accessibilityLabel("所屬清單：\(model.project(task.projectId)?.name ?? "")" + (readOnly ? "" : "，點擊更換"))

            if !readOnly {
                if !isPadInline || dirty || padShowingSaved {
                    let showingSaved = isPadInline ? (!dirty && padShowingSaved) : (!dirty && textSaver.savedFlash)
                    PillButton(title: showingSaved ? "已儲存" : "儲存", kind: dirty ? .primary : .disabled) {
                        if isPadInline && dirty {
                            padPendingSaveFlash = true
                        }
                        saveText()
                    }
                    .padding(.trailing, isPadInline ? 4 : 0)
                }

                Menu {
                    Menu("優先級", systemImage: "flag") {
                        ForEach([Priority.high, .medium, .low, .none], id: \.self) { p in
                            Button(p.label) { model.updateTask(task.id) { $0.priority = p } }
                        }
                    }
                    Button("複製任務", systemImage: "plus.square.on.square") { duplicate(task) }
                    Button("刪除", systemImage: "trash", role: .destructive) {
                        let id = task.id
                        textSaver.isDeleting = true
                        Task {
                            let deleted = await model.deleteTask(id: id)
                            if deleted {
                                onClose()
                            } else {
                                textSaver.isDeleting = false
                            }
                        }
                    }
                } label: {
                    if isPadInline {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    } else {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Palette.textDay)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Palette.control))
                    }
                }
                .hoverEffect(.highlight)
                .accessibilityLabel("更多選項")
            }

            if showCloseButton {
                Button(action: onClose) {
                    if isPadInline {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    } else {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.textDay)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Palette.control))
                    }
                }
                .buttonStyle(.press)
                .hoverEffect(.highlight)
                .help("關閉")
                .accessibilityLabel("關閉詳情")
                .accessibilityIdentifier("taskDetailClose")
            }
        }
        .padding(.horizontal, isPadInline ? 12 : 14)
        .padding(.vertical, isPadInline ? 3 : 0)
        .padding(.top, isPadInline ? 0 : (isInline ? 4 : 16))
        .frame(height: isPadInline ? nil : (isInline ? 44 : 68))
        .frame(minHeight: isPadInline ? 50 : nil)
    }

    func statusRow(_ task: TodoTask, readOnly: Bool, isDone: Bool) -> some View {
        HStack(spacing: 4) {
            Button { toggleDone(task) } label: {
                TaskCheckbox(done: isDone, priority: task.priority, size: 22).frame(width: 44, height: 44)
            }
            .buttonStyle(.press(scale: 0.9, opacity: 0.85))
            .hoverEffect(.highlight)
            .disabled(readOnly)
            .accessibilityLabel(isDone ? "取消完成" : "完成任務")

            Button { openDate(task) } label: {
                HStack(spacing: 8) {
                    Text(dateSummary(task)).txt(15, .semibold).foregroundStyle(dateColor(task)).lineLimit(1)
                    if !task.reminders.isEmpty { Image(systemName: "bell").font(.system(size: 13)).foregroundStyle(Palette.textSecondary) }
                    if task.repeat != nil { Image(systemName: "repeat").font(.system(size: 13)).foregroundStyle(Palette.textSecondary) }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press(scale: 0.985, opacity: 0.92))
            .hoverEffect(.highlight)
            .disabled(readOnly)
            .accessibilityLabel("設定日期與時間：\(dateSummary(task))")

            Menu {
                ForEach([Priority.high, .medium, .low, .none], id: \.self) { p in
                    Button(p.label + "優先") { model.updateTask(task.id) { $0.priority = p } }
                }
            } label: {
                Image(systemName: task.priority == .none ? "flag" : "flag.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.priority(task.priority))
                    .frame(width: 36, height: 36)
            }
            .hoverEffect(.highlight)
            .disabled(readOnly)
            .accessibilityLabel("優先級：\(task.priority.label)")
        }
        .padding(.leading, -12)
    }

    @ViewBuilder
    func countdownRow(_ task: TodoTask, readOnly: Bool) -> some View {
        let disabled = readOnly || task.deletedAt != nil
        let row = HStack(spacing: 12) {
            Image(systemName: "timer")
                .font(.system(size: 16))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 24)
            Text("倒數")
                .txt(15, .medium)
                .foregroundStyle(Palette.text)
            Spacer()
            Toggle("倒數", isOn: Binding(
                get: { task.countdown },
                set: { newValue in
                    let previousValue = task.countdown
                    var updated = task
                    updated.countdown = newValue
                    self.task = updated
                    var input = UpdateTaskInput(taskId: task.id)
                    input.countdown = newValue
                    let finalInput = input
                    Task {
                        if await model.perform({ try await $0.updateTask(finalInput) }) == nil,
                           self.task?.id == finalInput.taskId,
                           self.task?.countdown == newValue {
                            self.task?.countdown = previousValue
                        }
                    }
                }
            ))
            .labelsHidden()
            .tint(accent.color)
            .disabled(disabled)
            .accessibilityIdentifier("countdownToggle")
        }
        .frame(minHeight: 44)

        if isPadInline {
            row
                .overlay(alignment: .top) { Rectangle().fill(Palette.separatorSoft).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.separatorSoft).frame(height: 1) }
        } else {
            row
                .padding(.horizontal, 14)
                .card(14, color: Palette.raised)
        }
    }

    func tagsRow(_ task: TodoTask, readOnly: Bool) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(task.tags, id: \.self) { name in
                let tag = model.tags.first { $0.name == name }
                Menu {
                    if !readOnly {
                        Button("移除標籤", systemImage: "xmark", role: .destructive) {
                            let rest = task.tags.filter { $0 != name }
                            model.updateTask(task.id) { $0.tags = rest }
                        }
                    }
                    Button("查看此標籤的任務", systemImage: "number") {
                        model.scope = .tag(name); model.tab = .tasks
                        if !isInline { onClose() }
                    }
                } label: {
                    TagChip(name: name, label: tag?.label ?? name, color: tag?.color)
                }
            }
            if !readOnly {
                Menu {
                    Button("新標籤…", systemImage: "plus") { tagText = ""; addingTag = true }
                    let others = model.tags.filter { !task.tags.contains($0.name) }
                    if !others.isEmpty {
                        Section("既有標籤") {
                            ForEach(others) { t in Button("# " + t.label) { addTag(t.label) } }
                        }
                    }
                } label: {
                    Text("＋ 標籤").txt(12).foregroundStyle(Palette.textSecondary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(Palette.handle, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                }
            }
        }
    }

    @ViewBuilder
    func checklist(_ task: TodoTask, readOnly: Bool) -> some View {
        let content = VStack(spacing: 0) {
            HStack {
                Text("子任務").txt(isPadInline ? 13 : 12, .semibold)
                Spacer()
                if !task.items.isEmpty {
                    if isPadInline {
                        Text("\(task.completedItemCount) / \(task.items.count)")
                            .txt(13, .semibold)
                            .monospacedDigit()
                    } else {
                        Text("\(task.completedItemCount) / \(task.items.count)")
                            .txt(12, .semibold)
                    }
                }
            }
            .foregroundStyle(Palette.textTertiary)
            .padding(.top, isPadInline ? 12 : 8).padding(.bottom, 4)
            ForEach(Array(task.items.enumerated()), id: \.element.id) { i, item in
                HStack(spacing: isPadInline ? 0 : 12) {
                    Button {
                        let id = item.id, done = !item.isDone
                        Task { await model.perform { try await $0.updateChecklistItem(id: id, title: nil, done: done) } }
                    } label: {
                        Circle()
                            .strokeBorder(item.isDone ? accent.color : Palette.checkboxMuted, lineWidth: 2)
                            .background(Circle().fill(item.isDone ? accent.color : .clear))
                            .frame(width: 18, height: 18)
                            .frame(width: isPadInline ? 44 : 30, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press(scale: 0.9, opacity: 0.85))
                    .hoverEffect(.highlight)
                    .disabled(readOnly)
                    .accessibilityLabel((item.isDone ? "取消完成：" : "完成：") + item.title)
                    .padding(.leading, isPadInline ? -13 : 0)
                    Text(item.title).txt(15).foregroundStyle(item.isDone ? Palette.done : Palette.text)
                        .strikethrough(item.isDone, color: Palette.done)
                    Spacer()
                }
                .frame(minHeight: Platform.isMac ? 34 : 44)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Palette.separatorSoft).frame(height: 1) } }
                .contextMenu {
                    if !readOnly {
                        Button("刪除子任務", systemImage: "trash", role: .destructive) {
                            let id = item.id
                            Task { await model.perform { try await $0.deleteChecklistItem(id: id) } }
                        }
                    }
                }
            }
            if !readOnly {
                HStack(spacing: isPadInline ? 0 : 12) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                        .frame(width: isPadInline ? 44 : 30, height: isPadInline ? 44 : nil)
                        .padding(.leading, isPadInline ? -13 : 0)
                    TextField("新增子任務", text: $newItem)
                        .txt(15)
                        .foregroundStyle(Palette.text)
                        .focused($focus, equals: .item)
                        .submitLabel(.next)
                        .onSubmit { addItem(task) }
                }
                .frame(minHeight: Platform.isMac ? 34 : 44)
                .overlay(alignment: .top) { if !task.items.isEmpty { Rectangle().fill(Palette.separatorSoft).frame(height: 1) } }
            }
        }

        if isPadInline {
            content
                .overlay(alignment: .top) { Rectangle().fill(Palette.separatorSoft).frame(height: 1) }
        } else {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .card(14, color: Palette.raised)
        }
    }

    func attachments(_ task: TodoTask, readOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(task.attachments.isEmpty ? "附件" : "附件 \(task.attachments.count)").txt(isPadInline ? 13 : 12, .semibold).foregroundStyle(Palette.textTertiary)
                Spacer()
                if !readOnly {
                    Button { importing = true } label: {
                        Label("加入", systemImage: "paperclip").txt(12, .semibold).foregroundStyle(accent.text)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                }
            }
            ForEach(task.attachments) { a in
                let isDownloading = downloadingAttachmentIds.contains(a.id)
                let downloadError = attachmentErrors[a.id]
                Button { openAttachment(a) } label: {
                    HStack(spacing: 12) {
                        let ext = (a.fileName as NSString).pathExtension.uppercased()
                        Text(ext.isEmpty ? "FILE" : String(ext.prefix(4)))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Palette.onLightFill)
                            .frame(width: 34, height: 40, alignment: .bottom)
                            .padding(.bottom, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(fileColor(ext)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.fileName).txt(14, .semibold).foregroundStyle(Palette.text).lineLimit(1)
                            if let downloadError {
                                let msg = downloadError == .notUploaded ? "檔案還沒上傳" : "下載失敗，點一下重試"
                                Text(msg).txt(12).foregroundStyle(Palette.danger).lineLimit(1)
                            } else if isDownloading {
                                Text("下載中…").txt(12).foregroundStyle(Palette.textTertiary).lineLimit(1)
                            } else if let p = a.originalPath {
                                Text(p).txt(12).foregroundStyle(Palette.textTertiary).lineLimit(1).truncationMode(.head)
                            }
                        }
                        Spacer()
                        if isDownloading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Palette.textTertiary)
                        } else {
                            Text(a.size.byteText).txt(12).foregroundStyle(Palette.textTertiary)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .card(12, color: Palette.raised)
                }
                .buttonStyle(.press(scale: 0.985, opacity: 0.92))
                .hoverEffect(.highlight)
                .disabled(isDownloading)
                .contextMenu {
                    if !readOnly {
                        Button("移除附件", systemImage: "trash", role: .destructive) {
                            let id = a.id
                            Task { await model.perform { try await $0.deleteAttachment(id: id) } }
                        }
                    }
                }
            }
        }
    }

    func importCard(_ task: TodoTask) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = task.importNote {
                Text(note).txt(13).foregroundStyle(Palette.textMuted).lineSpacing(3)
            }
            if let raw = task.sourceRaw {
                Button(showRaw ? "收合原文" : "查看原文") { withAnimation(Motion.toggle(reduceMotion)) { showRaw.toggle() } }
                    .txt(13, .semibold).foregroundStyle(accent.text)
                    .padding(.horizontal, 12).frame(height: 34)
                    .overlay(Capsule().strokeBorder(Palette.border))
                    .buttonStyle(.plain)
                if showRaw {
                    ScrollView {
                        Text(raw).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.textNav)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    .frame(maxHeight: 180)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .card(10, color: Palette.codeWell)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(14, color: Palette.raised)
    }

    // MARK: Behaviour

    func load() async {
        let t: TodoTask
        do {
            t = try await model.api.getTask(id: taskId)
        } catch is CancellationError {
            return
        } catch DayDoError.notFound {
            onClose()
            return
        } catch {
            model.errorMessage = error.localizedDescription
            return
        }
        guard !Task.isCancelled else { return }
        let first = task == nil
        task = t
        if first, let p = model.defaults.string(forKey: "debugDetailPage") {
            model.defaults.removeObject(forKey: "debugDetailPage")
            openDate(t)
            if p == "time" { page = .time }
        }
        textSaver.applyLoaded(title: t.title, content: t.content, force: first)
    }

    func saveText(auto: Bool = false) {
        guard let task else { return }
        let id = task.id
        let projectId = task.projectId
        let isDeleted = task.deletedAt != nil
        if !auto && !model.isViewer(projectId: projectId) {
            focus = nil
        }
        textSaver.requestSave(
            taskId: id,
            isDeleted: isDeleted,
            canEdit: { !model.isViewer(projectId: projectId) },
            auto: auto,
            checkNotDeleted: {
                guard let current = try? await model.api.getTask(id: id),
                      current.deletedAt == nil else { return false }
                return true
            },
            commit: { input in
                await model.perform { try await $0.updateTask(input) } != nil
            }
        )
    }

    func toggleDone(_ task: TodoTask) {
        model.toggleComplete(task)
    }

    func addItem(_ task: TodoTask) {
        let text = newItem.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        newItem = ""
        let id = task.id
        Task {
            await model.perform { try await $0.addChecklistItem(taskId: id, title: text) }
            focus = .item
        }
    }

    func addTag(_ label: String) {
        guard let task else { return }
        let tags = task.tags + [label]
        model.updateTask(task.id) { $0.tags = tags }
    }

    func duplicate(_ task: TodoTask) {
        let input = CreateTaskInput(projectId: task.projectId, title: task.title, content: task.content, priority: task.priority,
                                    schedule: task.schedule, reminders: task.reminders, repeat: task.repeat,
                                    subtasks: task.items.map(\.title), tags: task.tags, countdown: task.countdown)
        Task {
            guard let copy = await model.perform({ try await $0.createTask(input) }) else { return }
            await model.revealCreatedTaskInAll(copy)
        }
    }

    func openAttachment(_ attachment: Attachment) {
        guard !downloadingAttachmentIds.contains(attachment.id) else { return }
        if let url = model.api.attachmentURL(attachment),
           FileManager.default.fileExists(atPath: url.path) {
            attachmentErrors.removeValue(forKey: attachment.id)
            preview = url
            return
        }
        attachmentErrors.removeValue(forKey: attachment.id)
        downloadingAttachmentIds.insert(attachment.id)
        Task {
            defer { downloadingAttachmentIds.remove(attachment.id) }
            do {
                let url = try await model.api.attachmentFile(attachment)
                guard !Task.isCancelled else { return }
                await load()
                preview = url
            } catch is CancellationError {
                return
            } catch DayDoError.attachmentNotUploaded {
                guard !Task.isCancelled else { return }
                attachmentErrors[attachment.id] = .notUploaded
            } catch {
                guard !Task.isCancelled else { return }
                attachmentErrors[attachment.id] = .failed
            }
        }
    }

    func addFiles(_ urls: [URL]) {
        guard let task else { return }
        let id = task.id
        Task {
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                   let fileSize = values.fileSize,
                   fileSize > Attachment.maxBytes {
                    attachmentError = "檔案超過 20 MB"
                    continue
                }
                guard let data = try? Data(contentsOf: url) else { continue }
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                let name = url.lastPathComponent
                let path = url.path
                do {
                    _ = try await model.api.uploadAttachment(taskId: id, fileName: name, data: data, mimeType: mime, originalPath: path)
                    await model.didWrite()
                } catch {
                    attachmentError = error.localizedDescription
                }
            }
        }
    }

    func openDate(_ task: TodoTask) {
        draft = DateDraft(task: task, today: model.today)
        onExpandForDate?()
        withAnimation(Motion.toggle(reduceMotion)) {
            page = .date
        }
    }

    func commitDate() {
        guard let task else { return }
        let d = draft
        model.updateTask(task.id) { u in
            d.applyChanges(from: task, to: &u)
        }
        page = .detail
    }

    func dateSummary(_ task: TodoTask) -> String {
        guard let s = task.schedule else { return "設定日期" }
        let day = DateText.relative(s.startDay, today: model.today)
        if s.isAllDay {
            if s.isMultiDay { return "\(DateText.monthDay(s.startDay)) – \(DateText.monthDay(s.lastDay))・全天" }
            return day + "・全天"
        }
        return day + " " + DateText.range(s)
    }

    func dateColor(_ task: TodoTask) -> Color {
        guard task.schedule != nil else { return Palette.textSecondary }
        return TaskGrouping.isOverdue(task, today: model.today) ? Palette.overdue : accent.text
    }

    func footer(_ task: TodoTask) -> String {
        func fmt(_ ms: EpochMillis) -> String {
            let d = Date(epochMillis: ms)
            let day = LocalDay(date: d, in: .current)
            let hm = DateText.hm(Calendar.current.component(.hour, from: d) * 60 + Calendar.current.component(.minute, from: d))
            return (day == model.today ? "今天" : DateText.monthDay(day)) + " " + hm
        }
        var s = "建立於 \(fmt(task.createdAt))・最後修改 \(fmt(task.updatedAt))"
        if let c = task.completedAt { s += "・完成於 \(fmt(c))" }
        return s
    }

    func fileColor(_ ext: String) -> Color {
        switch ext {
        case "PDF": Color(hex: "#E98A5B")
        case "KEY", "PPT", "PPTX": Color(hex: "#4AA8E8")
        case "PNG", "JPG", "JPEG", "HEIC", "GIF": Color(hex: "#4FC3A1")
        case "DOC", "DOCX", "PAGES", "TXT", "MD": Color(hex: "#9BB8FF")
        default: Color(hex: "#C9CFCC")
        }
    }
}
