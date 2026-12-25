import Foundation
import GoogleSignIn
import Network
import Observation
import SwiftUI
import UIKit
import UserNotifications
import WidgetKit
import DayDoCore

enum SyncConfig {
    static let baseURL = URL(string: "https://api.daydoapp.com")!

    static func accessHeaders(bundle: Bundle = .main) -> [String: String] {
        var headers: [String: String] = [:]
        if let id = bundle.object(forInfoDictionaryKey: "DayDoAccessClientId") as? String {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                headers["CF-Access-Client-Id"] = trimmed
            }
        }
        if let secret = bundle.object(forInfoDictionaryKey: "DayDoAccessClientSecret") as? String {
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                headers["CF-Access-Client-Secret"] = trimmed
            }
        }
        return headers
    }
}

struct PendingInvitePrompt: Identifiable, Equatable {
    var id: String { code }
    let code: String
    var info: InviteInfo?
    var isLoading: Bool
    var error: String?
    fileprivate let requestId = UUID()
}

/// App-wide state. Views read cached lookups (projects, tags, counts) from
/// here and send every write through `api` (the same `DayDoAPI` contract the
/// sync server and MCP will use).
@MainActor
@Observable
final class AppModel {
    private let store: DeviceStore
    let api: any DayDoAPI
    let syncEngine: SyncEngine
    let sharing: any ListSharing
    let tokenStore: any SyncTokenStore
    let syncEnabled: Bool
    private let clock: any Swift.Clock<Duration>
    private let reduceMotion: @MainActor () -> Bool
    private let isMac: Bool

    // Lookups shared by many screens
    var projects: [Project] = []
    var folders: [Folder] = []
    var tags: [Tag] = []
    var members: [Member] = []
    var subscriptionTasks: [TodoTask] = []
    private(set) var subscriptionTaskIds: Set<String> = []
    var counts = SmartCounts(today: 0, tomorrow: 0, next7Days: 0, inbox: 0, assignedToMe: 0, completed: 0, trash: 0)

    /// Bumped after every write or sync change; screens reload with `.task(id: revision)`.
    private(set) var revision = 0
    /// False until initial launch state is resolved.
    var ready = false
    private var hasStartedLaunch = false
    /// Invoked on Mac when an external open (notification or deep link) needs the main window forward.
    var onRevealMainWindow: (@MainActor () -> Void)?
    var isSignedIn = false
    var isSigningIn = false
    var isSyncing = false
    var linkedIdentities: [LinkedIdentity] = []
    var isLoadingIdentities = false
    var identitiesLoaded = false
    private var identitiesGeneration: UInt64 = 0
    var connections: [AccountConnection] = []
    var connectionsLoaded = false
    private var connectionsGeneration: UInt64 = 0
    private(set) var isConfirmingSignOut = false
    private var isSigningOut = false
    /// Blocks new local mutations while sign-out confirmation or sign-out is active so
    /// unsynced change counts stay accurate and writes cannot race database wipe.
    var isSignOutLocked: Bool { isConfirmingSignOut || isSigningOut }
    private(set) var duplicationLocks: [String: UUID] = [:]
    private var duplicationTasks: [UUID: Task<Void, Never>] = [:]
    private var retiredDuplicationTasks: [UUID: Task<Void, Never>] = [:]
    var errorMessage: String?

    // Invites
    var pendingInviteCode: String?
    var invitePrompt: PendingInvitePrompt?
    var showingMeNamePrompt = false

    // Navigation
    var tab: MainTab = .tasks {
        didSet {
            let previousWorkspace = workspaceTab(for: oldValue)
            if tab != .search {
                tabBehindSearch = tab
                // The iPad search pane is rebuilt empty on return; drop its detail with it.
                setInlineDetail(nil, in: .search)
            }
            if mountedWorkspaceTab != previousWorkspace {
                resetInlineDetailInteraction()
            }
        }
    }
    /// The last non-search tab; on Mac, the floating Search panel renders over this tab.
    private(set) var tabBehindSearch: MainTab = .tasks

    /// The tab whose workspace is currently mounted on screen.
    /// On Mac, Search floats over `tabBehindSearch`; on iPad and iPhone, `tab` itself is mounted.
    var mountedWorkspaceTab: MainTab { workspaceTab(for: tab) }

    private func workspaceTab(for tab: MainTab) -> MainTab {
        (isMac && tab == .search) ? tabBehindSearch : tab
    }
    /// Unsent quick-add titles per scope; kept here so switching list/kanban (which rebuilds TaskListScreen) does not drop them.
    var quickAddDrafts: [TaskScope: String] = [:]
    /// Dismissed date hint per scope, kept alongside the draft text across list switches.
    var quickAddHints: [TaskScope: QuickAddHintState] = [:]
    var scope: TaskScope = .smart(.today) {
        didSet {
            if oldValue != scope {
                setInlineDetail(nil, in: .tasks)
                visibleTaskRows = []
            }
        }
    }
    var drawerOpen = false
    var hasPushedNavigation = false
    // The shell reads its pane's editor ID and sends presentation intents; only this
    // model changes ownership, selection and editor interaction state.
    enum TaskDetailPane: CaseIterable {
        case tasks, calendar, search

        init?(tab: MainTab) {
            switch tab {
            case .tasks: self = .tasks
            case .calendar: self = .calendar
            case .search: self = .search
            case .settings, .subscriptions: return nil
            }
        }
    }

    private(set) var detailTaskId: String?
    private(set) var selectedTaskId: String?
    private(set) var selectedTask: TodoTask?
    private(set) var selectedTaskRow: TaskRowSelection?
    private var selectedTaskGeneration: UInt64 = 0
    private var selectedTaskLoadTask: Task<Void, Never>?
    private(set) var calendarInspectorTaskId: String?
    private(set) var searchInspectorTaskId: String?

    /// A remembered selection isn't necessarily an editor. Never mount a second
    /// editor for a task that is already open in the root sheet.
    var inlineTaskId: String? { inlineEditable(selectedTaskId) }
    var inlineCalendarTaskId: String? { inlineEditable(calendarInspectorTaskId) }
    var inlineSearchTaskId: String? { inlineEditable(searchInspectorTaskId) }

    private func inlineEditable(_ id: String?) -> String? {
        guard let id, detailTaskId != id else { return nil }
        return id
    }

    private func selection(in pane: TaskDetailPane) -> String? {
        switch pane {
        case .tasks: selectedTaskId
        case .calendar: calendarInspectorTaskId
        case .search: searchInspectorTaskId
        }
    }

    private func setInlineDetail(_ id: String?, in pane: TaskDetailPane, sectionId: String? = nil) {
        if pane == .tasks, let id, let sectionId {
            selectedTaskRow = TaskRowSelection(sectionId: sectionId, taskId: id)
        }
        guard selection(in: pane) != id else { return }
        // Clearing a remembered selection on another tab must not reset a live
        // editor's date-subpage or text-focus protection.
        if TaskDetailPane(tab: mountedWorkspaceTab) == pane {
            resetInlineDetailInteraction()
        }
        switch pane {
        case .tasks:
            selectedTaskId = id
            selectedTaskGeneration &+= 1
            selectedTaskLoadTask?.cancel()
            selectedTaskLoadTask = nil
            if let id {
                if selectedTask?.id != id {
                    selectedTask = nil
                }
                if selectedTaskRow?.taskId != id {
                    selectedTaskRow = visibleTaskRows.first { $0.taskId == id }
                }
                selectedTaskLoadTask = Task { [weak self] in
                    await self?.refreshSelectedTask()
                }
            } else {
                selectedTask = nil
                selectedTaskRow = nil
            }
        case .calendar:
            calendarInspectorTaskId = id
        case .search:
            searchInspectorTaskId = id
        }
    }

    private func clearInlineDetails() {
        for pane in TaskDetailPane.allCases {
            setInlineDetail(nil, in: pane)
        }
    }

    private(set) var visibleTaskRows: [TaskRowSelection] = []
    private(set) var selectionScrollTrigger = 0
    private(set) var inlineDetailSubpageTaskId: String?
    private(set) var inlineDetailFocusedTaskId: String?
    var searchFocusTrigger = 0
    var quickAddFocusTrigger = 0
    private(set) var pendingQuickAddFocus = false
    private(set) var detailFocusTrigger = 0

    func requestQuickAddFocus() {
        pendingQuickAddFocus = true
        quickAddFocusTrigger += 1
    }

    func consumePendingQuickAddFocus() -> Bool {
        guard pendingQuickAddFocus else { return false }
        pendingQuickAddFocus = false
        return true
    }

    func updateVisibleTaskRows(_ rows: [TaskRowSelection]) {
        visibleTaskRows = rows
    }

    private var mountedInlineDetailTaskId: String? {
        TaskDetailPane(tab: mountedWorkspaceTab).flatMap { inlineEditable(selection(in: $0)) }
    }

    func setInlineDetailSubpage(_ isShowing: Bool, taskId: String) {
        if isShowing {
            guard mountedInlineDetailTaskId == taskId else { return }
            inlineDetailSubpageTaskId = taskId
        } else if inlineDetailSubpageTaskId == taskId {
            inlineDetailSubpageTaskId = nil
        }
    }

    func setInlineDetailFocused(_ isFocused: Bool, taskId: String) {
        if isFocused {
            guard mountedInlineDetailTaskId == taskId else { return }
            inlineDetailFocusedTaskId = taskId
        } else if inlineDetailFocusedTaskId == taskId {
            inlineDetailFocusedTaskId = nil
        }
    }

    private func resetInlineDetailInteraction() {
        inlineDetailSubpageTaskId = nil
        inlineDetailFocusedTaskId = nil
    }

    func inlineDetailDidDisappear(taskId: String) {
        setInlineDetailSubpage(false, taskId: taskId)
        setInlineDetailFocused(false, taskId: taskId)
    }

    var inlineDetailAllowsSelectionShortcuts: Bool {
        if let selectedTaskId {
            return inlineDetailSubpageTaskId != selectedTaskId && inlineDetailFocusedTaskId != selectedTaskId
        }
        return isMac
    }

    /// Task opened from a notification while another detail sheet was open;
    /// shown after that sheet is dismissed so unsaved edits are not replaced.
    private(set) var pendingDetailTaskId: String?
    /// Compose request from a widget "+" tap while a root sheet was open;
    /// consumed by `flushPendingPresentations()` once the sheet dismisses.
    private(set) var pendingWidgetCompose = false
    /// List a queued widget compose targets (`daydo://compose/<projectId>`); nil = default list.
    private(set) var pendingWidgetComposeProjectId: String?
    var pendingWidgetDeepLink: WidgetDeepLink?
    var calendarNavigationDay: LocalDay?
    /// Set with every `calendarNavigationDay`: the "+N" deep link opens that day in the day view.
    var calendarNavigationOpensDayView = false
    var calendarNavigationTrigger = 0

    enum CalendarCommandAction: Equatable {
        case previous
        case next
        case today
        case setMode(CalMode)
        case closeArrange
    }
    var calendarCommandAction: CalendarCommandAction?
    var calendarCommandTrigger = 0

    func triggerCalendarCommand(_ action: CalendarCommandAction) {
        guard isSignedIn, !hasActiveRootSheet, tab == .calendar else { return }
        calendarCommandAction = action
        calendarCommandTrigger += 1
    }

    /// Whether the active window shell hosts the persistent inline/overlay task detail pane
    /// on the Tasks tab (Mac and regular-width iPad). Updated solely by `RootView`.
    private(set) var supportsInlineTaskDetail: Bool

    /// Updates whether the active window shell hosts inline/overlay detail panes (Tasks and Calendar).
    /// Leaving the regular shell (e.g. iPad resized down to compact Split View) clears inline
    /// selections so widening again can never spawn a second editor; if the user was actively
    /// viewing a task on the current tab, it hands off to the detail sheet.
    func setInlineTaskDetailSupported(_ supported: Bool) {
        let wasSupported = supportsInlineTaskDetail
        supportsInlineTaskDetail = supported
        guard wasSupported != supported else { return }
        if !supported {
            let activeId = TaskDetailPane(tab: tab).flatMap { selection(in: $0) }
            clearInlineDetails()
            if !hasActiveRootSheet {
                detailTaskId = activeId
            }
        }
    }

    /// Opens a task's detail through a single presentation rule based only on editors
    /// that are actually mounted and visible for the current shell (never leftover ids
    /// from unmounted tabs):
    /// - When the current shell supports inline detail (`supportsInlineTaskDetail`) and
    ///   `.calendar` is mounted (including behind Mac floating `.search`), only short-circuit
    ///   when `id` is already open in `calendarInspectorTaskId` (returning to `.calendar`
    ///   without stacking a sheet). Other external opens (notifications, widget deep links,
    ///   floating search) fall through to a sheet so an active calendar editor draft is preserved.
    /// - When the current shell supports inline/overlay detail (`supportsInlineTaskDetail`)
    ///   and the Tasks workspace is actually mounted (`mountedWorkspaceTab == .tasks`):
    ///   - On Mac floating `.search` over `.tasks`, only dismiss search back to `.tasks`
    ///     when `id` matches the live `selectedTaskId`; other results keep search's sheet.
    ///   - On `.tasks`, select `id` inline (or focus it if already selected).
    /// - On regular-width iPad `.search` (Mac search floats, so it never mounts `.search`),
    ///   open `id` in the search tab's right-side pane.
    /// - Otherwise, present `TaskDetailSheet` via `detailTaskId`.
    func openTask(_ id: String, sectionId: String? = nil, focusIfAlreadyInline: Bool = false) {
        guard !hasActiveRootSheet else { return }
        if isSubscriptionTask(id) {
            editingSubscription = .edit(taskId: id)
            return
        }
        let mountedTab = mountedWorkspaceTab
        if supportsInlineTaskDetail && mountedTab == .calendar && calendarInspectorTaskId == id {
            if tab == .search { tab = .calendar }
            return
        }
        if supportsInlineTaskDetail && mountedTab == .search {
            setInlineDetail(id, in: .search)
            return
        }
        if supportsInlineTaskDetail && mountedTab == .tasks {
            if tab == .search {
                if selectedTaskId == id {
                    tab = .tasks
                    return
                }
            } else {
                if selectedTaskId == id && focusIfAlreadyInline {
                    detailFocusTrigger += 1
                }
                setInlineDetail(id, in: .tasks, sectionId: sectionId)
                return
            }
        }
        detailTaskId = id
    }

    /// Callers holding the task use this: a trashed subscription is not in `subscriptionTaskIds`.
    func openTask(_ task: TodoTask, sectionId: String? = nil) {
        if task.isSubscription {
            openSubscriptionEditor(.edit(taskId: task.id))
        } else {
            openTask(task.id, sectionId: sectionId)
        }
    }

    /// Closes an inline detail pane only while it still shows `id`: an async delete of A that
    /// finishes after B was opened in the same pane must not close B.
    func closeInlineDetail(_ pane: TaskDetailPane, showing id: String) {
        guard selection(in: pane) == id else { return }
        setInlineDetail(nil, in: pane)
    }

    /// Bringing another calendar panel forward must not cancel an in-progress date subpage.
    func closeCalendarDetailForAdjacentPanel() {
        guard inlineDetailSubpageTaskId == nil else { return }
        setInlineDetail(nil, in: .calendar)
    }

    func handleSelectionEscape() {
        if tab == .calendar {
            if calendarInspectorTaskId != nil {
                setInlineDetail(nil, in: .calendar)
            } else {
                triggerCalendarCommand(.closeArrange)
            }
        } else if selectedTaskId != nil {
            setInlineDetail(nil, in: .tasks)
        }
    }

    /// SwiftUI sets the sheet binding to nil on dismissal; its onDismiss
    /// callback flushes pending presentations after the animation finishes.
    func dismissDetailSheet() {
        detailTaskId = nil
    }

    /// Opens a task tapped inside `CalendarScreen`: Mac and regular-width iPad open it in the
    /// right-side calendar inspector (`calendarInspectorTaskId`), while compact width opens a sheet.
    func openCalendarTask(_ id: String) {
        guard !hasActiveRootSheet else { return }
        if isSubscriptionTask(id) {
            editingSubscription = .edit(taskId: id)
            return
        }
        if isMac || supportsInlineTaskDetail {
            setInlineDetail(id, in: .calendar)
        } else {
            openTask(id)
        }
    }

    /// A tap that cold-starts the app waits for `launch`: until tasks load, a subscription looks like any task.
    func handleNotificationTap(_ id: String) {
        guard ready, isSignedIn else {
            pendingDetailTaskId = id
            return
        }
        openDetailFromNotification(id)
    }

    /// Opens a task's detail without replacing a sheet that is already open.
    func openDetailFromNotification(_ id: String) {
        onRevealMainWindow?()
        if detailTaskId == id || editingSubscription == .edit(taskId: id) { return }
        if hasActiveRootSheet {
            pendingDetailTaskId = id
        } else {
            openTask(id)
        }
    }

    /// Opens a task requested from a Mac sticky note in the main window using the
    /// existing single-editor presentation transitions (never mounting a second editor).
    func openTaskFromStickyNote(_ id: String) {
        guard isSignedIn else { return }
        onRevealMainWindow?()
        if detailTaskId == id || editingSubscription == .edit(taskId: id) { return }
        if hasActiveRootSheet {
            pendingDetailTaskId = id
            return
        }
        if isSubscriptionTask(id) {
            openTask(id)
            return
        }
        if isMac && tab == .calendar && calendarInspectorTaskId == nil {
            openCalendarTask(id)
            return
        }
        if isMac && tab == .settings {
            tab = .tasks
        }
        openTask(id, focusIfAlreadyInline: true)
    }

    var canComposeForCurrentScope: Bool {
        guard tab == .tasks else { return true }
        return canCompose(in: scope)
    }

    /// Whether a task list showing `scope` may create tasks (shared by the list FAB and ⌘N).
    func canCompose(in scope: TaskScope) -> Bool {
        switch scope {
        case .smart(.trash), .smart(.completed):
            return false
        case .project(let id):
            return !isViewer(projectId: id)
        default:
            return true
        }
    }

    /// Whether `scope` renders as a Kanban board (custom non-inbox lists with `viewMode == "kanban"`).
    func isKanbanScope(_ scope: TaskScope) -> Bool {
        guard case .project(let id) = scope,
              let proj = project(id),
              !proj.isInbox else { return false }
        return proj.viewMode == "kanban"
    }

    func composeRequest(for scope: TaskScope) -> ComposeRequest {
        var req = ComposeRequest()
        switch scope {
        case .project(let id):
            if !isViewer(projectId: id) { req.projectId = id }
        case .tag(let t): req.tag = t
        case .smart(.today): req.day = today
        case .smart(.tomorrow): req.day = today.adding(days: 1)
        default: break
        }
        return req
    }

    func resolvedProjectId(for req: ComposeRequest) -> String? {
        if let reqId = req.projectId, !isViewer(projectId: reqId) {
            return reqId
        }
        return inbox?.id ?? editableProjects.first?.id
    }

    func resolvedTags(for req: ComposeRequest) -> [String] {
        guard let t = req.tag else { return [] }
        return [tags.first { $0.name == t }?.label ?? t]
    }

    func openComposer(_ request: ComposeRequest) {
        guard !hasActiveRootSheet else { return }
        composing = request
    }

    func openComposerForCurrentScope() {
        if tab == .subscriptions {
            openSubscriptionEditor(.create())
            return
        }
        guard canComposeForCurrentScope else { return }
        openComposer(composeRequest(for: scope))
    }

    func openSubscriptionEditor(_ request: SubscriptionEditorRequest) {
        guard !hasActiveRootSheet else { return }
        editingSubscription = request
    }

    func dismissSubscriptionEditor() {
        editingSubscription = nil
    }

    @discardableResult
    func createSubscription(_ input: CreateTaskInput) async -> TodoTask? {
        await perform { try await $0.createTask(input) }
    }

    enum SubscriptionResumeResult: Equatable {
        case resumed
        case failed
        /// Charges were skipped while stopped: the old record stays as history and a new one starts today.
        case needsNew(SubscriptionEditorPrefill)
    }

    /// Stops renewals from today, saving `edits` still open in the editor with it. Reads the task again
    /// first, so a cycle another member just changed is not written back.
    @discardableResult
    func stopSubscription(_ edits: UpdateTaskInput) async -> Bool {
        let today = today
        return await perform { api in
            let task = try await api.getTask(id: edits.taskId)
            var patch = edits
            if let rule = edits.repeat.value ?? task.repeat,
               !SubscriptionSchedule.isStopped(rule, on: today),
               let stopped = SubscriptionSchedule.stoppedRRule(rule, on: today) {
                patch.repeat = .set(stopped)
            }
            return try await api.updateTask(patch)
        } != nil
    }

    /// Resumes in place, or hands back a prefilled new subscription. Reads the task again for the same
    /// reason as `stopSubscription`: a stale first charge day would count charges that never happened.
    func resumeSubscription(_ edits: UpdateTaskInput) async -> SubscriptionResumeResult {
        let today = today
        let result = await perform { api -> SubscriptionResumeResult in
            let task = try await api.getTask(id: edits.taskId)
            guard let sub = edits.subscription.value ?? task.subscription,
                  let start = edits.schedule.value?.startDay ?? task.schedule?.startDay,
                  let rule = edits.repeat.value ?? task.repeat,
                  let action = SubscriptionSchedule.resumeAction(start: start, rrule: rule, today: today) else {
                return .failed
            }
            switch action {
            case .removeUntil(let resumed):
                var patch = edits
                patch.repeat = .set(resumed)
                _ = try await api.updateTask(patch)
                return .resumed
            case .createNew(let startDay, let resumed):
                return .needsNew(SubscriptionEditorPrefill(
                    title: edits.title ?? task.title,
                    amount: sub.amount,
                    currency: sub.currency,
                    icon: sub.icon,
                    repeatRule: resumed,
                    firstChargeDay: startDay,
                    reminders: edits.reminders ?? task.reminders,
                    projectId: edits.projectId ?? task.projectId,
                    note: edits.content ?? task.content,
                    resumedFromStoppedNotice: true
                ))
            }
        }
        return result ?? .failed
    }

    func isSubscriptionTask(_ id: String) -> Bool {
        subscriptionTaskIds.contains(id)
    }

    func subscriptionCount(inProject projectId: String) -> Int {
        subscriptionTasks.filter { $0.projectId == projectId }.count
    }

    func deleteProjectConfirmationMessage(for project: Project) -> String {
        let subCount = subscriptionCount(inProject: project.id)
        if subCount > 0 {
            if project.activeCount > 0 {
                return "刪除「\(project.name)」？清單內的 \(project.activeCount) 項任務與 \(subCount) 項訂閱會移到垃圾桶。"
            }
            return "刪除「\(project.name)」？清單內的 \(subCount) 項訂閱會移到垃圾桶。"
        }
        return "刪除「\(project.name)」？清單內的任務會移到垃圾桶。"
    }

    func openEditProject(_ id: String) {
        guard !hasActiveRootSheet else { return }
        editingProjectId = id
    }

    func openShareProject(_ id: String) {
        guard !hasActiveRootSheet else { return }
        sharingProjectId = id
    }

    @discardableResult
    func createQuickTask(title: String, in scope: TaskScope, schedule: Schedule? = nil) async -> TodoTask? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, canCompose(in: scope) else { return nil }
        var req = composeRequest(for: scope)
        // The quick-add bar has no date/assignee fields, so keep the new task in the list it was typed into.
        switch scope {
        case .smart(.next7): req.day = today
        case .smart(.assigned): req.assigneeId = me?.id
        default: break
        }
        let input = CreateTaskInput(
            projectId: resolvedProjectId(for: req),
            title: trimmed,
            schedule: schedule ?? req.day.map { .allDay($0) },
            tags: resolvedTags(for: req),
            assigneeId: req.assigneeId
        )
        guard let created = await perform({ try await $0.createTask(input) }) else { return nil }
        await revealCreatedTaskInAll(created)
        return created
    }

    func moveTaskSelection(delta: Int) {
        let rows = visibleTaskRows
        guard !rows.isEmpty else { return }
        let currentIdx: Int?
        if let row = selectedTaskRow, let idx = rows.firstIndex(of: row) {
            currentIdx = idx
        } else if let id = selectedTaskId, let idx = rows.firstIndex(where: { $0.taskId == id }) {
            currentIdx = idx
        } else {
            currentIdx = nil
        }
        let target: TaskRowSelection
        if let idx = currentIdx {
            let next = max(0, min(rows.count - 1, idx + delta))
            target = rows[next]
        } else {
            target = delta >= 0 ? rows[0] : rows[rows.count - 1]
        }
        setInlineDetail(target.taskId, in: .tasks, sectionId: target.sectionId)
        selectionScrollTrigger += 1
    }

    func refreshSelectedTask() async {
        guard let id = selectedTaskId else {
            if selectedTask != nil { selectedTask = nil }
            return
        }
        // Keep the cached task while locked or when the read fails so the menu does not stay disabled.
        guard !isSignOutLocked else { return }
        let generation = selectedTaskGeneration
        let fetched = try? await api.getTask(id: id)
        guard !Task.isCancelled,
              !isSignOutLocked,
              selectedTaskGeneration == generation,
              selectedTaskId == id,
              let fetched else { return }
        if selectedTask != fetched {
            selectedTask = fetched
        }
    }

    /// Selected Tasks-tab task eligible for the Mac 「任務」 menu bar actions.
    /// Nil when signed out, locked for sign-out, a root sheet is active, the inline date/subpage is open, outside the
    /// Tasks tab, in Trash, nothing is selected, the task is soft-deleted, or the list
    /// is view-only.
    var selectedTaskForMenu: TodoTask? {
        guard isSignedIn,
              !isSignOutLocked,
              !hasActiveRootSheet,
              tab == .tasks,
              scope != .smart(.trash),
              let id = selectedTaskId,
              inlineDetailSubpageTaskId != id else {
            return nil
        }
        if case .project(let projectId) = scope, isViewer(projectId: projectId) {
            return nil
        }
        guard let task = selectedTask,
              task.id == id,
              task.deletedAt == nil,
              !isViewer(projectId: task.projectId) else {
            return nil
        }
        return task
    }

    func toggleSelectedTaskCompletion(id: String) {
        guard scope != .smart(.trash) else { return }
        Task {
            guard let task = await editableTask(id: id) else { return }
            toggleComplete(task)
        }
    }

    func deleteSelectedTask(id: String) {
        let inTrash = scope == .smart(.trash)
        Task {
            guard let task = try? await api.getTask(id: id) else {
                closeInlineDetail(.tasks, showing: id)
                return
            }
            if task.deletedAt != nil {
                if inTrash && scope == .smart(.trash) {
                    await purgeTask(id: id)
                } else {
                    closeInlineDetail(.tasks, showing: id)
                }
            } else if inTrash || scope == .smart(.trash) {
                closeInlineDetail(.tasks, showing: id)
            } else if !isViewer(projectId: task.projectId) {
                await deleteTask(id: id)
            }
        }
    }

    @discardableResult
    func deleteTask(id: String) async -> Bool {
        let deleted = await perform { try await $0.deleteTask(id: id) } != nil
        if deleted {
            deleteHapticTrigger += 1
            for pane in TaskDetailPane.allCases {
                closeInlineDetail(pane, showing: id)
            }
        }
        return deleted
    }

    @discardableResult
    func restoreTask(id: String) async -> Bool {
        let restored = await perform { try await $0.restoreTask(id: id) } != nil
        if restored {
            restoreHapticTrigger += 1
        }
        return restored
    }

    func purgeTask(id: String) async {
        guard scope == .smart(.trash),
              let task = try? await api.getTask(id: id),
              scope == .smart(.trash),
              !isViewer(projectId: task.projectId),
              task.deletedAt != nil else { return }
        if await perform({ try await $0.purgeTask(id: id) }) != nil {
            deleteHapticTrigger += 1
        }
        closeInlineDetail(.tasks, showing: id)
    }

    var hasActiveRootSheet: Bool {
        detailTaskId != nil
            || editingSubscription != nil
            || composing != nil
            || editingProjectId != nil
            || sharingProjectId != nil
            || invitePrompt != nil
            || showingMeNamePrompt
    }

    /// Presents the next queued root-level sheet once the current sheet has dismissed.
    func flushPendingPresentations() {
        guard !hasActiveRootSheet else { return }
        if isSignedIn, pendingInviteCode != nil {
            Task { [weak self] in
                await self?.processPendingInviteIfNeeded()
            }
            return
        }
        if let next = pendingDetailTaskId {
            pendingDetailTaskId = nil
            openTask(next)
            return
        }
        if pendingWidgetCompose {
            openComposeFromWidget(projectId: pendingWidgetComposeProjectId)
        }
    }
    private(set) var editingSubscription: SubscriptionEditorRequest?
    var composing: ComposeRequest?
    var editingProjectId: String?
    var sharingProjectId: String?

    // Preferences
    private static var defaultSharedDefaults: UserDefaults? {
        UserDefaults(suiteName: DayDoStorage.appGroup)
    }

    let defaults: UserDefaults
    private let sharedDefaults: UserDefaults?

    var accentHex: String {
        didSet {
            defaults.set(accentHex, forKey: "accent")
            sharedDefaults?.set(accentHex, forKey: "accent")
            scheduleWidgetReload()
        }
    }
    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: AppAppearance.defaultsKey)
            sharedDefaults?.set(appearance.rawValue, forKey: AppAppearance.defaultsKey)
            scheduleWidgetReload()
            AppearanceApplier.apply(appearance)
        }
    }
    var compact: Bool { didSet { defaults.set(compact, forKey: "compact") } }
    /// nil follows the system text size (the default when the key was never written).
    var textScale: Double? {
        didSet {
            if let textScale { defaults.set(textScale, forKey: "textScale") } else { defaults.removeObject(forKey: "textScale") }
        }
    }
    var openFolders: Set<String> { didSet { defaults.set(Array(openFolders), forKey: "openFolders") } }
    static let allMemberFilterKey = "allMemberFilter"
    private static let signedInProviderKey = "signedInProvider"
    var allMemberFilter: String? {
        didSet {
            if let allMemberFilter {
                defaults.set(allMemberFilter, forKey: Self.allMemberFilterKey)
            } else {
                defaults.removeObject(forKey: Self.allMemberFilterKey)
            }
        }
    }

    struct TaskOccurrence: Equatable {
        var startDay: LocalDay?
        var startMinute: Int?

        init(startDay: LocalDay?, startMinute: Int?) {
            self.startDay = startDay
            self.startMinute = startMinute
        }

        init(task: TodoTask) {
            self.startDay = task.schedule?.startDay
            self.startMinute = task.schedule?.startMinute
        }

        func matches(_ task: TodoTask) -> Bool {
            task.schedule?.startDay == startDay && task.schedule?.startMinute == startMinute
        }
    }

    struct CompletingOccurrence: Equatable {
        let token = UUID()
        var occurrence: TaskOccurrence
        var startDay: LocalDay? { occurrence.startDay }
        var startMinute: Int? { occurrence.startMinute }
    }

    struct PendingChecklistToggle: Equatable {
        let token = UUID()
        var isDone: Bool
        var isRepeating: Bool
        var occurrence: TaskOccurrence
    }

    static let completionCommitDelay: Duration = .milliseconds(350)

    /// Optimistic visual completion state keyed by task id -> clicked occurrence.
    private(set) var completingIds: [String: CompletingOccurrence] = [:]
    /// Write re-entry lock keyed by task id -> invocation token; released as soon as
    /// `completeTask` finishes for repeating tasks so the next occurrence can be tapped right away.
    private var completingLocks: [String: UUID] = [:]
    private var completionTasks: [UUID: Task<Void, Never>] = [:]
    /// Optimistic visual state for in-flight checklist item toggles, keyed by item id -> clicked occurrence.
    private(set) var togglingChecklistItems: [String: PendingChecklistToggle] = [:]
    private var checklistToggleLocks: [String: UUID] = [:]
    private var checklistToggleTasks: [UUID: Task<Void, Never>] = [:]
    var completionHapticTrigger = 0
    var uncompletionHapticTrigger = 0
    var deleteHapticTrigger = 0
    var postponeHapticTrigger = 0
    var restoreHapticTrigger = 0

    func displaysCompleted(_ task: TodoTask) -> Bool {
        task.isCompleted || isCompleting(task)
    }

    private func isCompleting(_ task: TodoTask) -> Bool {
        guard let occ = completingIds[task.id] else { return false }
        if task.repeat != nil {
            return occ.occurrence.matches(task)
        }
        return true
    }

    func waitForCompletions() async {
        while !completionTasks.isEmpty {
            for task in Array(completionTasks.values) {
                await task.value
            }
        }
    }

    func displaysChecklistItemDone(_ item: ChecklistItem, in task: TodoTask) -> Bool {
        guard let pending = togglingChecklistItems[item.id] else { return item.isDone }
        if pending.isRepeating || task.repeat != nil {
            return pending.occurrence.matches(task) ? pending.isDone : item.isDone
        }
        return pending.isDone
    }

    func waitForChecklistToggles() async {
        while !checklistToggleTasks.isEmpty {
            for task in Array(checklistToggleTasks.values) {
                await task.value
            }
        }
    }

    /// Toggles a checklist item optimistically (scoped to the clicked occurrence for repeating
    /// tasks) and re-reads the latest task from the API before writing so concurrent edits,
    /// recurrence advances, deletions, sign-out locks, or permission changes are respected.
    func toggleChecklistItem(_ item: ChecklistItem, in task: TodoTask) {
        guard !isSignOutLocked, task.deletedAt == nil, !isViewer(projectId: task.projectId) else { return }
        let taskId = task.id
        let itemId = item.id
        guard checklistToggleLocks[itemId] == nil else { return }
        let clickedRepeat = task.repeat
        let occ = TaskOccurrence(task: task)
        let targetDone = !displaysChecklistItemDone(item, in: task)
        let pending = PendingChecklistToggle(
            isDone: targetDone,
            isRepeating: clickedRepeat != nil,
            occurrence: occ
        )
        checklistToggleLocks[itemId] = pending.token
        togglingChecklistItems[itemId] = pending
        let work = Task {
            defer {
                checklistToggleTasks.removeValue(forKey: pending.token)
                if checklistToggleLocks[itemId] == pending.token {
                    checklistToggleLocks.removeValue(forKey: itemId)
                }
                if togglingChecklistItems[itemId]?.token == pending.token {
                    togglingChecklistItems.removeValue(forKey: itemId)
                }
            }
            guard !Task.isCancelled, !isSignOutLocked else { return }
            guard let current = try? await api.getTask(id: taskId),
                  !Task.isCancelled,
                  !isSignOutLocked,
                  current.deletedAt == nil,
                  !isViewer(projectId: current.projectId) else {
                return
            }
            if clickedRepeat != nil || current.repeat != nil {
                guard occ.matches(current) else { return }
            }
            guard let latestItem = current.items.first(where: { $0.id == itemId }),
                  latestItem.isDone != targetDone else {
                return
            }
            _ = await perform { try await $0.updateChecklistItem(id: itemId, title: nil, done: targetDone) }
        }
        checklistToggleTasks[pending.token] = work
    }

    let reminders = ReminderScheduler()
    let notificationDelegate = NotificationDelegate()

#if DEBUG
    var debugAccountPreview = false
    var debugInviteAppearCount = 0
#endif

    private var debounceSyncTask: Task<Void, Never>?
    private var retrySyncTask: Task<Void, Never>?
    private var notificationObserverTask: Task<Void, Never>?
    private var widgetReloadTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var pathSatisfied: Bool?
    private var didAttemptGoogleAvatarSyncOnLaunch = false

    private static var defaultSyncEnabled: Bool {
#if DEBUG
        !ProcessInfo.processInfo.arguments.contains("-DayDoSkipLogin")
#else
        true
#endif
    }

    init(
        store: DeviceStore,
        tokenStore: any SyncTokenStore = KeychainSyncTokenStore(),
        syncEnabled: Bool = AppModel.defaultSyncEnabled,
        transport: (any SyncTransport)? = nil,
        clock: any Swift.Clock<Duration> = ContinuousClock(),
        reduceMotion: @escaping @MainActor () -> Bool = { UIAccessibility.isReduceMotionEnabled },
        defaults: UserDefaults = .standard,
        sharedDefaults: UserDefaults? = AppModel.defaultSharedDefaults,
        arguments: [String] = ProcessInfo.processInfo.arguments,
        isMac: Bool = Platform.isMac
    ) {
        self.store = store
        self.api = store.api
        self.tokenStore = tokenStore
        self.syncEnabled = syncEnabled
        self.clock = clock
        self.reduceMotion = reduceMotion
        self.isMac = isMac
        self.supportsInlineTaskDetail = isMac
        self.defaults = defaults
        self.sharedDefaults = sharedDefaults
        let resolvedTransport: any SyncTransport = transport ?? HTTPSyncTransport(
            baseURL: SyncConfig.baseURL,
            extraHeaders: SyncConfig.accessHeaders()
        )
        let engine = store.makeSyncEngine(
            transport: resolvedTransport,
            tokenStore: syncEnabled ? tokenStore : InMemorySyncTokenStore(),
            attachToAPI: syncEnabled,
            deviceName: isMac ? "Mac" : UIDevice.current.model
        )
        self.syncEngine = engine
        self.sharing = syncEnabled
            ? RemoteListSharing(syncEngine: engine)
            : store.makeLocalSharing()
        let initialAccent = defaults.string(forKey: "accent") ?? "#FF8A1E"
        accentHex = initialAccent
        sharedDefaults?.set(initialAccent, forKey: "accent")
        let initialAppearance = AppAppearance.override(from: arguments) ?? AppAppearance.from(defaults: defaults)
        appearance = initialAppearance
        sharedDefaults?.set(initialAppearance.rawValue, forKey: AppAppearance.defaultsKey)
        AppearanceApplier.apply(initialAppearance)
        let initialShowCompleted = defaults.object(forKey: "calendarShowCompleted") as? Bool ?? true
        sharedDefaults?.set(initialShowCompleted, forKey: "calendarShowCompleted")
        compact = defaults.bool(forKey: "compact")
        textScale = defaults.object(forKey: "textScale") as? Double
        openFolders = Set(defaults.stringArray(forKey: "openFolders") ?? [])
        allMemberFilter = defaults.string(forKey: Self.allMemberFilterKey)
        notificationDelegate.model = self
    }

    /// Members eligible for filter chips (`me` + members sharing an active list).
    var filterMembers: [Member] {
        MemberFilter.filterableMembers(members: members, projects: projects)
    }

    /// Member filter applied to 「全部」; drops back to `nil` (全部) unless
    /// multiple filterable members exist and the stored id still belongs to one of them.
    var effectiveAllMemberFilter: String? {
        MemberFilter.effectiveFilter(allMemberFilter, among: filterMembers)
    }

    /// A task just added on 「全部」 that the active member filter would hide
    /// (e.g. adding to the inbox while 「小安的」 is selected) switches the
    /// filter back to 全部, so the new task doesn't seem to vanish.
    func revealCreatedTaskInAll(_ task: TodoTask) async {
        guard scope == .smart(.all), let memberId = effectiveAllMemberFilter else { return }
        guard let owned = try? await api.listTasks(TaskQuery(memberId: memberId)) else { return }
        if !owned.contains(where: { $0.id == task.id }) { allMemberFilter = nil }
    }

    var accent: AccentTheme { AccentTheme(hex: accentHex) }
    var me: Member? { members.first(where: \.isMe) }
    var now: Date { store.now }
    var timeZone: TimeZone { store.timeZone }
    var today: LocalDay { store.today }
    var tomorrow: LocalDay { today.adding(days: 1) }
    var nextMonday: LocalDay { today.nextMonday }
    static let priorityMenuOrder: [Priority] = [.high, .medium, .low, .none]
    var editableProjects: [Project] { projects.filter { !$0.isViewer } }

    func project(_ id: String?) -> Project? { projects.first { $0.id == id } }
    func isViewer(projectId: String?) -> Bool { project(projectId)?.isViewer ?? false }
    func editableTaskIds(in tasks: [TodoTask]) -> [String] {
        tasks.filter { !isViewer(projectId: $0.projectId) }.map(\.id)
    }

    /// 「全部延到今天」 shows on the overdue section outside view-only lists when it has a task the user may edit.
    func canPostponeOverdue(_ section: TaskSection, viewerScope: Bool) -> Bool {
        section.kind == .overdue && !viewerScope && !editableTaskIds(in: section.tasks).isEmpty
    }

    func postponeOverdue(tasks: [TodoTask]) {
        let ids = editableTaskIds(in: tasks)
        guard !ids.isEmpty else { return }
        Task {
            if let count = await perform({ try await $0.postponeOverdue(taskIds: ids) }), count > 0 {
                postponeHapticTrigger += 1
            }
        }
    }
    var inbox: Project? { projects.first(where: \.isInbox) }

    func launch() async {
        guard !hasStartedLaunch else { return }
        hasStartedLaunch = true
        if !syncEnabled {
            try? await store.bootstrap()
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-DayDoDemo") {
                try? await DemoData.load(into: api, today: today)
            }
#endif
            await reloadData()
            isSignedIn = true
            ready = true
            await DebugLaunch.apply(to: self)
            flushPendingLaunchRequests()
            await processPendingInviteIfNeeded()
            return
        }

#if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-DayDoDebugStub"), !args.contains("-DayDoDebugSignedOut") {
            if !((try? await syncEngine.isSignedIn) ?? false) {
                try? await syncEngine.signIn(with: .apple(identityToken: "debug", nonce: "debug"))
            }
            if !args.contains("-DayDoDebugKeepDefaultName"),
               let currentMe = (try? await api.listMembers())?.first(where: \.isMe),
               currentMe.name == "我" {
                _ = try? await api.updateMe(name: "測試者", color: nil)
                try? await syncEngine.syncNow()
            }
            if args.contains("-DayDoDemo") {
                try? await DemoData.load(into: api, today: today)
            }
            if args.contains("-DayDoDebugForcedSignOut") {
                _ = try? await api.createTask(CreateTaskInput(title: "舊帳號未同步任務", start: today.description, allDay: true))
                tokenStore.accessToken = nil
                tokenStore.refreshToken = nil
                await handleSyncError(.signedOut)
            }
        }
#endif

        let signedIn = (try? await syncEngine.isSignedIn) ?? false
        if signedIn {
            isSignedIn = true
            await reloadData()
            if me?.name == "我" {
                showingMeNamePrompt = true
            }
            ready = true
            startSyncObservers()
            await DebugLaunch.apply(to: self)
            flushPendingLaunchRequests()
            await processPendingInviteIfNeeded()
            triggerSyncNow()
            syncGoogleAvatarOnLaunchIfNeeded()
        } else {
            isSignedIn = false
            ready = true
            await DebugLaunch.apply(to: self)
        }
    }

    func refreshLookups() async {
        do {
            async let p = api.listProjects(includeArchived: false)
            async let f = api.listFolders()
            async let t = api.listTags()
            async let m = api.listMembers()
            async let c = api.smartCounts()
            async let active = api.listTasks(TaskQuery(includeCompleted: false))
            let (newProjects, newFolders, newTags, newMembers, newCounts, activeTasks) = try await (p, f, t, m, c, active)
            let newSubs = activeTasks.filter(\.isSubscription)
            let newSubIds = Set(newSubs.map(\.id))
            if projects != newProjects { projects = newProjects }
            if folders != newFolders { folders = newFolders }
            if tags != newTags { tags = newTags }
            if members != newMembers { members = newMembers }
            if counts != newCounts { counts = newCounts }
            if subscriptionTasks != newSubs { subscriptionTasks = newSubs }
            if subscriptionTaskIds != newSubIds { subscriptionTaskIds = newSubIds }
            await refreshSelectedTask()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Runs a write, then refreshes lookups, bumps the revision and
    /// reschedules local notifications. Blocked while sign-out confirmation or sign-out is active.
    @discardableResult
    func perform<T>(_ work: @escaping @Sendable (any DayDoAPI) async throws -> T) async -> T? {
        guard !isSignOutLocked else { return nil }
        do {
            let result = try await work(api)
            await didWrite()
            return result
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// Deletes a list; a screen showing it falls back to 今天.
    func deleteProject(id: String) async {
        await perform { try await $0.deleteProject(id: id) }
        leaveScope(ofProject: id)
    }

    /// The list is gone (deleted, left, or no longer visible): stop showing it.
    func leaveScope(ofProject id: String) {
        if scope == .project(id) { scope = .smart(.today) }
    }

    func isDuplicatingProject(_ id: String) -> Bool {
        duplicationLocks[id] != nil
    }

    /// Duplicates a list through `DayDoAPI`, ignoring re-entry for the same list until it finishes
    /// or while sign-out confirmation / sign-out is active.
    func duplicateProject(id: String) {
        guard !isConfirmingSignOut, !isSigningOut, duplicationLocks[id] == nil else { return }
        let token = UUID()
        duplicationLocks[id] = token
        let task = Task {
            defer {
                duplicationTasks.removeValue(forKey: token)
                retiredDuplicationTasks.removeValue(forKey: token)
                if duplicationLocks[id] == token {
                    duplicationLocks.removeValue(forKey: id)
                }
            }
            do {
                let copy = try await api.duplicateProject(id: id)
                guard !Task.isCancelled, duplicationLocks[id] == token else { return }
                await didWrite()
                guard !Task.isCancelled, duplicationLocks[id] == token else { return }
                if scope == .project(id) {
                    scope = .project(copy.id)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, duplicationLocks[id] == token else { return }
                if await handleErrorIfSignedOut(error) {
                    return
                }
                errorMessage = error.localizedDescription
            }
        }
        duplicationTasks[token] = task
    }

    func prepareSignOutConfirmation() async -> Int {
        isConfirmingSignOut = true
        await cancelAndWaitProjectDuplications()
        await cancelAndWaitPendingOptimisticWrites()
        return await unsyncedChangeCount()
    }

    func cancelSignOutConfirmation() {
        isConfirmingSignOut = false
        Task { await refreshSelectedTask() }
    }

    func cancelAndWaitPendingOptimisticWrites() async {
        for task in completionTasks.values {
            task.cancel()
        }
        for task in checklistToggleTasks.values {
            task.cancel()
        }
        await waitForCompletions()
        await waitForChecklistToggles()
    }

    func cancelAndWaitProjectDuplications() async {
        cancelProjectDuplications()
        await waitForRetiredProjectDuplications()
    }

    func waitForProjectDuplications() async {
        while !duplicationTasks.isEmpty || !retiredDuplicationTasks.isEmpty {
            for task in Array(duplicationTasks.values) + Array(retiredDuplicationTasks.values) {
                await task.value
            }
        }
    }

    func waitForRetiredProjectDuplications() async {
        while !retiredDuplicationTasks.isEmpty {
            for task in Array(retiredDuplicationTasks.values) {
                await task.value
            }
        }
    }

    private func cancelProjectDuplications() {
        for (token, task) in duplicationTasks {
            task.cancel()
            retiredDuplicationTasks[token] = task
        }
        duplicationTasks.removeAll()
        duplicationLocks.removeAll()
    }

    /// Convenience for partial task updates from views.
    func updateTask(_ id: String, _ edit: (inout UpdateTaskInput) -> Void) {
        var u = UpdateTaskInput(taskId: id)
        edit(&u)
        let input = u
        Task { await perform { try await $0.updateTask(input) } }
    }

    /// Moves a task to another day; a successful move to a later day counts as postponing.
    func moveTask(_ task: TodoTask, to schedule: Schedule) async {
        let postponed = task.schedule.map { schedule.startDay > $0.startDay } ?? false
        var input = UpdateTaskInput(taskId: task.id)
        input.schedule = .set(schedule)
        let request = input
        if await perform({ try await $0.updateTask(request) }) != nil, postponed {
            postponeHapticTrigger += 1
        }
    }

    /// Fresh task for quick actions; nil when locked for sign-out, missing, soft-deleted or view-only.
    private func editableTask(id: String) async -> TodoTask? {
        guard !isSignOutLocked,
              let task = try? await api.getTask(id: id),
              !isSignOutLocked,
              task.deletedAt == nil,
              !isViewer(projectId: task.projectId) else { return nil }
        return task
    }

    /// Moves a task to `day`, preserving any existing time/duration (or creating an all-day schedule).
    /// Shared by `TaskContextMenu` and the Mac 「任務」 menu bar.
    @discardableResult
    func setTaskDay(id: String, _ day: LocalDay) -> Task<Void, Never> {
        Task {
            guard let task = await editableTask(id: id) else { return }
            let schedule = Schedule.moved(task.schedule, to: day)
            await moveTask(task, to: schedule)
        }
    }

    /// Clears a task's schedule (and any repeat rule via `DayDoAPI.updateTask`).
    /// Shared by `TaskContextMenu` and the Mac 「任務」 menu bar.
    @discardableResult
    func clearTaskDate(id: String) -> Task<Void, Never> {
        Task {
            guard await editableTask(id: id) != nil else { return }
            var input = UpdateTaskInput(taskId: id)
            input.schedule = .clear
            let request = input
            _ = await perform { try await $0.updateTask(request) }
        }
    }

    /// Updates a task's priority. Shared by `TaskContextMenu` and the Mac 「任務」 menu bar.
    @discardableResult
    func setTaskPriority(id: String, _ priority: Priority) -> Task<Void, Never> {
        Task {
            guard await editableTask(id: id) != nil else { return }
            var input = UpdateTaskInput(taskId: id)
            input.priority = priority
            let request = input
            _ = await perform { try await $0.updateTask(request) }
        }
    }

    /// Manually reorders a task between two optional neighbor tasks in the same section.
    func reorderTask(id: String, afterTaskId: String?, beforeTaskId: String?) {
        Task {
            await perform { try await $0.reorderTask(id: id, afterTaskId: afterTaskId, beforeTaskId: beforeTaskId) }
        }
    }

    /// Completes or uncompletes a task while preventing double-tap re-entry.
    func toggleComplete(_ task: TodoTask) {
        guard !isSignOutLocked, !task.isSubscription, task.deletedAt == nil, !isViewer(projectId: task.projectId) else { return }
        let id = task.id
        guard completingLocks[id] == nil else { return }
        if task.isCompleted {
            let token = UUID()
            completingLocks[id] = token
            uncompletionHapticTrigger += 1
            let work = Task {
                defer {
                    completionTasks.removeValue(forKey: token)
                    if completingLocks[id] == token {
                        completingLocks.removeValue(forKey: id)
                    }
                }
                guard !Task.isCancelled, !isSignOutLocked else { return }
                _ = await perform { try await $0.uncompleteTask(id: id) }
            }
            completionTasks[token] = work
            return
        }
        let clickedRepeat = task.repeat
        let occ = CompletingOccurrence(occurrence: TaskOccurrence(task: task))
        completingLocks[id] = occ.token
        completingIds[id] = occ
        completionHapticTrigger += 1
        let work = Task {
            defer {
                completionTasks.removeValue(forKey: occ.token)
                if completingLocks[id] == occ.token {
                    completingLocks.removeValue(forKey: id)
                }
                if completingIds[id]?.token == occ.token {
                    completingIds.removeValue(forKey: id)
                }
            }
            try? await clock.sleep(for: Self.completionCommitDelay)
            guard !Task.isCancelled, !isSignOutLocked else { return }
            guard let current = try? await api.getTask(id: id),
                  !Task.isCancelled,
                  !isSignOutLocked,
                  current.deletedAt == nil,
                  !current.isCompleted else {
                return
            }
            if clickedRepeat != nil || current.repeat != nil {
                guard occ.occurrence.matches(current) else {
                    return
                }
            }
            let updated = await perform { try await $0.completeTask(id: id, ifUpdatedAt: current.updatedAt) }
            if updated != nil {
                if clickedRepeat != nil || current.repeat != nil {
                    if completingLocks[id] == occ.token {
                        completingLocks.removeValue(forKey: id)
                    }
                }
                // Hold optimistic visual state past the list removal animation so fading rows
                // stay checked, while repeating tasks' next occurrence already renders unchecked.
                try? await clock.sleep(for: Motion.layoutSettle(reduceMotion()))
            }
        }
        completionTasks[occ.token] = work
    }

    /// Reloads UI state and reminders without triggering sync. Used for remote
    /// change notifications, scene foreground, and date boundary refreshes.
    func reloadData() async {
        await refreshLookups()
        if showingMeNamePrompt, let currentMe = me, currentMe.name != "我" {
            showingMeNamePrompt = false
        }
        revision += 1
        scheduleWidgetReload()
        // Never block the UI on the notification permission prompt.
        let scheduler = reminders, api = api
        Task.detached { await scheduler.reschedule(api: api) }
    }

    /// Called after local writes: reloads UI and schedules a ~1s debounced sync.
    func didWrite() async {
        await reloadData()
        scheduleDebouncedSync()
    }

    // MARK: - Auth & Sync

    func startEmailSignIn(email: String) async throws {
        try await syncEngine.startEmailSignIn(email: email)
    }

    @discardableResult
    func loadLinkedIdentities() async throws -> [LinkedIdentity] {
        guard syncEnabled, isSignedIn else { return [] }
        identitiesGeneration &+= 1
        let generation = identitiesGeneration
        isLoadingIdentities = true
        defer {
            if identitiesGeneration == generation {
                isLoadingIdentities = false
            }
        }
        do {
            let list = try await syncEngine.listIdentities()
            guard identitiesGeneration == generation else {
                return linkedIdentities
            }
            linkedIdentities = list
            identitiesLoaded = true
            return list
        } catch {
            _ = await handleErrorIfSignedOut(error)
            guard identitiesGeneration == generation else {
                return linkedIdentities
            }
            throw error
        }
    }

    @discardableResult
    func linkIdentity(with credential: SyncAuthCredential) async throws -> [LinkedIdentity] {
        do {
            let list = try await syncEngine.linkIdentity(with: credential)
            identitiesGeneration &+= 1
            linkedIdentities = list
            identitiesLoaded = true
            return list
        } catch let AuthError.linkUnconfirmed(refreshed) {
            identitiesGeneration &+= 1
            linkedIdentities = refreshed
            identitiesLoaded = true
            throw AuthError.linkUnconfirmed(refreshed)
        } catch {
            _ = await handleErrorIfSignedOut(error)
            throw error
        }
    }

    @discardableResult
    func loadConnections() async throws -> [AccountConnection] {
        guard syncEnabled, isSignedIn else { return [] }
        connectionsGeneration &+= 1
        let generation = connectionsGeneration
        do {
            let list = try await syncEngine.listConnections()
            guard connectionsGeneration == generation, isSignedIn else {
                return connections
            }
            connections = list
            connectionsLoaded = true
            return list
        } catch {
            _ = await handleErrorIfSignedOut(error)
            guard connectionsGeneration == generation else {
                return connections
            }
            throw error
        }
    }

    func revokeConnection(id: String) async throws {
        guard syncEnabled, isSignedIn else { return }
        do {
            try await syncEngine.revokeConnection(id: id)
        } catch {
            if await handleErrorIfSignedOut(error) { throw error }
            // The response may have been lost after the server revoked it, so ask before reporting a failure.
            guard let list = try? await loadConnections(), !list.contains(where: { $0.id == id }) else { throw error }
            return
        }
        // Drop the row before reloading, so a failed reload is not reported as a failed revoke.
        // The bump discards a list that was requested before the revoke.
        connectionsGeneration &+= 1
        connections.removeAll { $0.id == id }
        _ = try? await loadConnections()
    }

    func signIn(with credential: SyncAuthCredential, displayName: String? = nil, avatarUrl: String? = nil) async throws {
        try await runSignInFlow(credential: credential, displayName: displayName, avatarUrl: avatarUrl) {
            try await self.syncEngine.signIn(with: credential)
        }
    }

    private func runSignInFlow(
        credential: SyncAuthCredential,
        displayName: String?,
        avatarUrl: String?,
        perform: () async throws -> SyncSummary
    ) async throws {
        isSigningIn = true
        defer { isSigningIn = false }
        startSyncObservers()
        do {
            _ = try await perform()
            connectionsGeneration &+= 1
            recordSignedInProvider(for: credential)
            isSignedIn = true
            await reloadData()
            await resolveMeProfileAfterSignIn(suggestedName: displayName)
            flushPendingLaunchRequests()
            await processPendingInviteIfNeeded()
            syncGoogleAvatarAfterSignIn(credential: credential, explicitAvatarUrl: avatarUrl)
        } catch {
            let stillSignedIn = (try? await syncEngine.isSignedIn) ?? false
            if !stillSignedIn {
                stopSyncObservers()
            } else if let syncError = error as? SyncError, case .retryable = syncError {
                connectionsGeneration &+= 1
                recordSignedInProvider(for: credential)
                isSignedIn = true
                await reloadData()
                await resolveMeProfileAfterSignIn(suggestedName: displayName)
                await handleSyncError(syncError)
                flushPendingLaunchRequests()
                await processPendingInviteIfNeeded()
                syncGoogleAvatarAfterSignIn(credential: credential, explicitAvatarUrl: avatarUrl)
                return
            }
            throw error
        }
    }

    private func recordSignedInProvider(for credential: SyncAuthCredential) {
        let provider: AuthProvider
        switch credential {
        case .apple: provider = .apple
        case .google: provider = .google
        case .email: provider = .email
        }
        defaults.set(provider.rawValue, forKey: Self.signedInProviderKey)
    }

    private func syncGoogleAvatarOnLaunchIfNeeded() {
        guard syncEnabled, isSignedIn, !didAttemptGoogleAvatarSyncOnLaunch else { return }
        guard defaults.string(forKey: Self.signedInProviderKey) == AuthProvider.google.rawValue else {
            return
        }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-DayDoDebugStub") {
            return
        }
#endif
        didAttemptGoogleAvatarSyncOnLaunch = true
        Task { [weak self] in
            guard let self else { return }
            let googleUser: GIDGoogleUser?
            if let current = GIDSignIn.sharedInstance.currentUser {
                googleUser = current
            } else if GIDSignIn.sharedInstance.hasPreviousSignIn() {
                googleUser = try? await GIDSignIn.sharedInstance.restorePreviousSignIn()
            } else {
                googleUser = nil
            }
            guard let avatarUrl = self.googleProfileAvatarURL(from: googleUser) else { return }
            await self.syncGoogleAvatarIfNeeded(avatarUrl)
        }
    }

    private func syncGoogleAvatarAfterSignIn(credential: SyncAuthCredential, explicitAvatarUrl: String?) {
        guard case .google = credential else { return }
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-DayDoDebugStub") {
            return
        }
#endif
        let resolvedAvatarUrl = explicitAvatarUrl ?? googleProfileAvatarURL(from: GIDSignIn.sharedInstance.currentUser)
        guard let resolvedAvatarUrl else { return }
        Task { [weak self] in
            await self?.syncGoogleAvatarIfNeeded(resolvedAvatarUrl)
        }
    }

    private func googleProfileAvatarURL(from user: GIDGoogleUser?) -> String? {
        guard let profile = user?.profile,
              profile.hasImage,
              let url = profile.imageURL(withDimension: 256),
              url.scheme?.lowercased() == "https" else {
            return nil
        }
        return url.absoluteString
    }

    private func syncGoogleAvatarIfNeeded(_ avatarUrl: String) async {
        guard syncEnabled, isSignedIn else { return }
        // A nil stored value is the case this sync exists for (accounts signed in before avatars), so only
        // a failed read or an identical URL skips the upload.
        let storedAvatarUrl: String?
        do { storedAvatarUrl = try await syncEngine.meAvatarUrl } catch { return }
        guard storedAvatarUrl != avatarUrl else { return }
        _ = try? await syncEngine.updateMeAvatar(avatarUrl)
    }

    private func resolveMeProfileAfterSignIn(suggestedName: String?) async {
        guard let currentMe = me else { return }
        let legacyColorFix = currentMe.color == Member.legacyDefaultColor
            ? Member.defaultColor(for: currentMe.id)
            : nil

        if currentMe.name == "我" {
            let cleaned = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cleaned, !cleaned.isEmpty, cleaned != "我" {
                if (try? await api.updateMe(name: cleaned, color: legacyColorFix)) != nil {
                    await didWrite()
                }
                showingMeNamePrompt = false
            } else {
                showingMeNamePrompt = true
            }
        } else {
            if let legacyColorFix {
                if (try? await api.updateMe(name: currentMe.name, color: legacyColorFix)) != nil {
                    await didWrite()
                }
            }
            showingMeNamePrompt = false
        }
    }

    func unsyncedChangeCount() async -> Int {
        (try? await store.unsyncedChangeCount()) ?? 0
    }

    func signOut() async {
        isSigningOut = true
        defer { isSigningOut = false }
        cancelProjectDuplications()
        await cancelAndWaitPendingOptimisticWrites()
        stopSyncObservers()
        GIDSignIn.sharedInstance.signOut()
        if syncEnabled {
            do {
                try await syncEngine.signOut()
            } catch {
                isConfirmingSignOut = false
                errorMessage = error.localizedDescription
                return
            }
        }
        resetLocalUIState()
    }

    func replaceAccountAndSignIn(
        with auth: AuthLoginResponse,
        credential: SyncAuthCredential,
        displayName: String? = nil,
        avatarUrl: String? = nil
    ) async throws {
        isSigningIn = true
        isSigningOut = true
        defer {
            isSigningIn = false
            isSigningOut = false
        }
        // Fetch fresh hasData/inboxProjectId/meMemberId and rotated tokens before wiping local data.
        // If refresh fails, existing local data stays untouched.
        let freshAuth = syncEnabled ? try await syncEngine.refreshLoginState(for: auth) : auth
        cancelProjectDuplications()
        await cancelAndWaitPendingOptimisticWrites()
        stopSyncObservers()
        if case .google = credential {
            // Keep the newly authenticated Google session for avatar lookup.
        } else {
            GIDSignIn.sharedInstance.signOut()
        }
        if syncEnabled {
            try await syncEngine.signOut()
        }
        resetLocalUIState()
        try await runSignInFlow(credential: credential, displayName: displayName, avatarUrl: avatarUrl) {
            try await self.syncEngine.completeSignIn(with: freshAuth, refreshFirst: false)
        }
    }

    private func resetLocalUIState() {
        if !DayDoApp.isMacDebug {
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        }
        projects = []
        folders = []
        tags = []
        members = []
        subscriptionTasks = []
        subscriptionTaskIds = []
        counts = SmartCounts(today: 0, tomorrow: 0, next7Days: 0, inbox: 0, assignedToMe: 0, completed: 0, trash: 0)
        scope = .smart(.today)
        tab = .tasks
        drawerOpen = false
        hasPushedNavigation = false
        detailTaskId = nil
        editingSubscription = nil
        clearInlineDetails()
        togglingChecklistItems.removeAll()
        visibleTaskRows = []
        pendingDetailTaskId = nil
        pendingWidgetCompose = false
        pendingWidgetComposeProjectId = nil
        pendingWidgetDeepLink = nil
        pendingQuickAddFocus = false
        calendarNavigationDay = nil
        calendarNavigationOpensDayView = false
        composing = nil
        editingProjectId = nil
        sharingProjectId = nil
        invitePrompt = nil
        pendingInviteCode = nil
        showingMeNamePrompt = false
        allMemberFilter = nil
        isConfirmingSignOut = false
        cancelProjectDuplications()
        defaults.removeObject(forKey: Self.signedInProviderKey)
        identitiesGeneration &+= 1
        linkedIdentities = []
        isLoadingIdentities = false
        identitiesLoaded = false
        connectionsGeneration &+= 1
        connections = []
        connectionsLoaded = false
        isSignedIn = false
        revision += 1
        scheduleWidgetReload()
    }

    // MARK: - Widgets

    func syncCalendarShowCompletedToWidget(_ showCompleted: Bool) {
        sharedDefaults?.set(showCompleted, forKey: "calendarShowCompleted")
        scheduleWidgetReload()
    }

    func scheduleWidgetReload() {
        widgetReloadTask?.cancel()
        widgetReloadTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func handleWidgetDeepLink(_ link: WidgetDeepLink) {
        guard ready, isSignedIn else {
            pendingWidgetDeepLink = link
            return
        }
        applyWidgetDeepLink(link)
    }

    func flushPendingLaunchRequests() {
        guard ready, isSignedIn else { return }
        if let link = pendingWidgetDeepLink {
            pendingWidgetDeepLink = nil
            applyWidgetDeepLink(link)
        }
        if !hasActiveRootSheet, let id = pendingDetailTaskId {
            pendingDetailTaskId = nil
            openDetailFromNotification(id)
        }
    }

    private func applyWidgetDeepLink(_ link: WidgetDeepLink) {
        onRevealMainWindow?()
        switch link {
        case .today:
            drawerOpen = false
            tab = .tasks
            scope = .smart(.today)
        case .compose:
            openComposeFromWidget()
        case .composeInList(let projectId):
            openComposeFromWidget(projectId: projectId)
        case .project(let id):
            drawerOpen = false
            tab = .tasks
            scope = project(id) != nil ? .project(id) : .smart(.today)
        case .task(let id):
            openDetailFromNotification(id)
        case .calendar(let day):
            showCalendarFromWidget(day: day, dayView: false)
        case .dayView(let day):
            showCalendarFromWidget(day: day, dayView: true)
        }
    }

    /// `projectId` nil = default list. A newer request replaces a queued one, list included.
    private func openComposeFromWidget(projectId: String? = nil) {
        drawerOpen = false
        if hasActiveRootSheet {
            if composing == nil {
                pendingWidgetCompose = true
                pendingWidgetComposeProjectId = projectId
            }
            return
        }
        pendingWidgetCompose = false
        pendingWidgetComposeProjectId = nil
        if isMac {
            tab = .tasks
            scope = projectId.flatMap { project($0) }.map { .project($0.id) } ?? .smart(.today)
            requestQuickAddFocus()
        } else if let projectId {
            openComposer(ComposeRequest(projectId: projectId))
        } else {
            openComposer(ComposeRequest(day: today))
        }
    }

    private func showCalendarFromWidget(day: LocalDay?, dayView: Bool) {
        drawerOpen = false
        // iPad: drop an inspector left over from an earlier calendar visit so it can't cover the
        // requested day; one open on screen right now may hold an unconfirmed draft and stays.
        if !isMac && tab != .calendar {
            setInlineDetail(nil, in: .calendar)
        }
        tab = .calendar
        if let day {
            calendarNavigationDay = day
            calendarNavigationOpensDayView = dayView
            calendarNavigationTrigger += 1
        }
    }

    func scheduleDebouncedSync() {
        guard syncEnabled, isSignedIn else { return }
        debounceSyncTask?.cancel()
        debounceSyncTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            await self.runSyncNow()
        }
    }

    func triggerSyncNow() {
        guard syncEnabled, isSignedIn else { return }
        Task { [weak self] in
            await self?.runSyncNow()
        }
    }

    func runSyncNow() async {
        guard syncEnabled, isSignedIn else { return }
        retrySyncTask?.cancel()
        retrySyncTask = nil
        isSyncing = true
        defer { isSyncing = false }
        do {
            try await syncEngine.syncNow()
        } catch is CancellationError {
            return
        } catch let error as SyncError {
            await handleSyncError(error)
        } catch {
            // Unexpected error; keep local state intact.
        }
    }

    /// Runs a single background sync (pull + push) and reloads all widget timelines.
    /// The caller (`AppLifecycleCoordinator`) owns DB resume/re-suspend around this call.
    func backgroundRefresh(
        reloadWidgets: @MainActor () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) async {
        guard syncEnabled else { return }
        // On cold background launch, `launch()` has not run yet so `isSignedIn` is still false;
        // verify persisted session state while DB access is resumed.
        if !ready && !isSignedIn {
            let signedIn = (try? await syncEngine.isSignedIn) ?? false
            guard signedIn else { return }
            isSignedIn = true
        }
        guard isSignedIn else { return }
        guard !Task.isCancelled else { return }

        await runSyncNow()
        guard !Task.isCancelled else { return }

        reloadWidgets()
    }

    func cancelPendingBackgroundSyncTasks() {
        retrySyncTask?.cancel()
        retrySyncTask = nil
        widgetReloadTask?.cancel()
        widgetReloadTask = nil
    }

    func handleErrorIfSignedOut(_ error: Error) async -> Bool {
        if case SyncError.signedOut = error {
            await handleSyncError(.signedOut)
            return true
        }
        return false
    }

    private func handleSyncError(_ error: SyncError) async {
        switch error {
        case .signedOut:
            cancelProjectDuplications()
            stopSyncObservers()
            isSignedIn = false
        case let .retryable(retryAfter, _, _):
            retrySyncTask?.cancel()
            let delay = max(0.5, retryAfter)
            retrySyncTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                await self.runSyncNow()
            }
        case .protocolError:
            break
        }
    }

    private func startSyncObservers() {
        guard syncEnabled else { return }
        if notificationObserverTask == nil {
            notificationObserverTask = Task { [weak self] in
                guard let self else { return }
                let stream = await self.syncEngine.changeNotifications()
                for await _ in stream {
                    if Task.isCancelled { break }
                    await self.reloadData()
                }
            }
        }
        if pathMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                let satisfied = path.status == .satisfied
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let previous = self.pathSatisfied
                    self.pathSatisfied = satisfied
                    if previous == false && satisfied && self.syncEnabled && self.isSignedIn {
                        self.triggerSyncNow()
                    }
                }
            }
            monitor.start(queue: DispatchQueue(label: "com.audichuang.daydo.network"))
            pathMonitor = monitor
        }
    }

    private func stopSyncObservers() {
        debounceSyncTask?.cancel()
        debounceSyncTask = nil
        retrySyncTask?.cancel()
        retrySyncTask = nil
        notificationObserverTask?.cancel()
        notificationObserverTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        pathSatisfied = nil
    }

    // MARK: - Invites

    func handleIncomingInvite(code: String) {
        pendingInviteCode = code
        guard ready, isSignedIn else { return }
        Task { [weak self] in
            await self?.processPendingInviteIfNeeded()
        }
    }

    func processPendingInviteIfNeeded() async {
        guard isSignedIn, !hasActiveRootSheet, pendingInviteCode != nil else { return }
        guard isSignedIn, !hasActiveRootSheet, let code = pendingInviteCode else { return }
        pendingInviteCode = nil
        let prompt = PendingInvitePrompt(code: code, info: nil, isLoading: true, error: nil)
        invitePrompt = prompt
        do {
            let info = try await sharing.inviteInfo(code: code)
            guard invitePrompt?.requestId == prompt.requestId else { return }
            invitePrompt?.info = info
            invitePrompt?.isLoading = false
            invitePrompt?.error = nil
        } catch let error as SyncError {
            if case .signedOut = error {
                if invitePrompt?.requestId == prompt.requestId {
                    invitePrompt = nil
                }
                pendingInviteCode = code
                await handleSyncError(.signedOut)
            } else {
                guard invitePrompt?.requestId == prompt.requestId else { return }
                invitePrompt?.isLoading = false
                invitePrompt?.error = error.localizedDescription
            }
        } catch {
            guard invitePrompt?.requestId == prompt.requestId else { return }
            invitePrompt?.isLoading = false
            invitePrompt?.error = error.localizedDescription
        }
    }

    func acceptPendingInvite(code: String) async throws {
        do {
            let accepted = try await sharing.acceptInvite(code: code)
            await reloadData()
            scope = .project(accepted.projectId)
            tab = .tasks
            drawerOpen = false
            dismissDetailSheet()
            setInlineDetail(nil, in: .tasks)
            invitePrompt = nil
        } catch let error as SyncError {
            if case .signedOut = error {
                invitePrompt = nil
                pendingInviteCode = code
                await handleSyncError(.signedOut)
            }
            throw error
        }
    }

    func scopeTitle(_ scope: TaskScope) -> String {
        switch scope {
        case .smart(let v):
            switch v {
            case .today: "今天"
            case .tomorrow: "明天"
            case .next7: "未來 7 天"
            case .all: "全部"
            case .inbox: "收件匣"
            case .assigned: "指派給我"
            case .completed: "已完成"
            case .trash: "垃圾桶"
            }
        case .project(let id): project(id)?.name ?? "清單"
        case .tag(let name): "# " + (tags.first { $0.name == name }?.label ?? name)
        }
    }
}

enum MainTab: Hashable { case tasks, calendar, subscriptions, search, settings }

struct TaskRowSelection: Hashable {
    var sectionId: String
    var taskId: String
}

/// Opening the composer with defaults (e.g. the day selected in the calendar).
struct ComposeRequest: Identifiable {
    let id = UUID()
    var projectId: String?
    var day: LocalDay?
    /// Start minute when created from a time slot in the week/day grid.
    var minute: Int?
    /// Optional end minute (minutes from `day` 00:00) when dragged on the time grid.
    var endMinute: Int?
    var tag: String?
    var assigneeId: String?
}
