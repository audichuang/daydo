import MachO
import os
import GoogleSignIn
import SwiftUI
import UIKit
import UserNotifications
import DayDoCore

/// Observes a Darwin notification posted by another process (such as the
/// widget extension) and invokes `onReceive` on delivery.
final class DarwinNotificationObserver: @unchecked Sendable {
    private let name: CFString
    private let onReceive: @Sendable () -> Void

    init(name: String, onReceive: @escaping @Sendable () -> Void) {
        self.name = name as CFString
        self.onReceive = onReceive
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observer,
            { _, observer, _, _, _ in
                guard let observer else { return }
                let instance = Unmanaged<DarwinNotificationObserver>.fromOpaque(observer).takeUnretainedValue()
                instance.onReceive()
            },
            self.name,
            nil,
            .deliverImmediately
        )
    }

    deinit {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observer,
            CFNotificationName(name),
            nil
        )
    }
}

@main
struct DayDoApp: App {
    @State private var model: AppModel
    @State private var lifecycleCoordinator: AppLifecycleCoordinator
    private let appDefaults: UserDefaults
    private let widgetMutationObserver: DarwinNotificationObserver

    init() {
        let (store, tokenStore, defaults, sharedDefaults) = Self.makeStorage()
        self.appDefaults = defaults
#if DEBUG
        let useStub = ProcessInfo.processInfo.arguments.contains("-DayDoDebugStub")
        let effectiveTokenStore: any SyncTokenStore = useStub ? InMemorySyncTokenStore() : tokenStore
        let m = AppModel(
            store: store,
            tokenStore: effectiveTokenStore,
            transport: useStub ? DebugStubTransport() : nil,
            defaults: defaults,
            sharedDefaults: sharedDefaults
        )
#else
        let m = AppModel(
            store: store,
            tokenStore: tokenStore,
            defaults: defaults,
            sharedDefaults: sharedDefaults
        )
#endif
        let suspension = DatabaseSuspensionCoordinator()
        let lifecycle = AppLifecycleCoordinator(model: m, suspensionCoordinator: suspension)
        lifecycle.start()
        _model = State(initialValue: m)
        _lifecycleCoordinator = State(initialValue: lifecycle)
#if os(iOS) && !targetEnvironment(macCatalyst)
        WidgetControlRouter.shared.register { [weak m] link in
            m?.handleWidgetDeepLink(link)
        }
#endif
        let notificationName = Self.isMacDebug
            ? DayDoStorage.macDebugWidgetDidMutateNotification
            : DayDoStorage.widgetDidMutateNotification
        self.widgetMutationObserver = DarwinNotificationObserver(name: notificationName) { [weak m, weak suspension] in
            Task { @MainActor in
                guard let m, let suspension else { return }
                Self.handleWidgetMutation(model: m, coordinator: suspension)
            }
        }
        MacWindowCoordinator.shared.installObserversIfNeeded()
        m.onRevealMainWindow = {
            MacWindowCoordinator.shared.bringMainWindowToFront()
        }
        // Match the always-dark LaunchBackground (#0E0F10) on the connecting main scene before the
        // first frame; RootView switches to `model.appearance` once SplashOverlay finishes dismissing.
        AppearanceApplier.beginSplashDark(appStyle: m.appearance.userInterfaceStyle)
        UNUserNotificationCenter.current().delegate = m.notificationDelegate
        if let clientID = Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String,
           !clientID.isEmpty {
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        }
    }

    @MainActor
    static func handleWidgetMutation(
        model: AppModel,
        coordinator: DatabaseSuspensionCoordinator
    ) {
        guard !coordinator.isBackgrounded, model.ready, model.isSignedIn else { return }
        Task { await model.reloadData() }
        model.triggerSyncNow()
    }

    @MainActor
    static func handleScenePhaseChange(
        from oldPhase: ScenePhase,
        to phase: ScenePhase,
        model: AppModel,
        coordinator: DatabaseSuspensionCoordinator,
        scheduleBackgroundRefresh: @MainActor () -> Void = AppLifecycleCoordinator.defaultScheduleBackgroundRefresh
    ) {
        if phase == .background {
            coordinator.enterBackground()
            if model.syncEnabled && model.isSignedIn {
                scheduleBackgroundRefresh()
            }
            return
        }
        if oldPhase == .background {
            coordinator.leaveBackground()
        }
        if phase == .active && model.ready && model.isSignedIn {
            Task { await model.reloadData() }
            model.triggerSyncNow()
        }
    }

    nonisolated static let isMacDebug: Bool = {
#if DEBUG
        Platform.isMac
#else
        false
#endif
    }()

    static func makeStorage() -> (DeviceStore, KeychainSyncTokenStore, UserDefaults, UserDefaults?) {
        let isMacDebug = Self.isMacDebug
        let dir: URL = isMacDebug
            ? DayDoStorage.macDebugDirectory()
            : DayDoStorage.defaultDirectory()
        let tokenStore = KeychainSyncTokenStore()
        let defaultsSuite: String? = isMacDebug
            ? (Bundle.main.bundleIdentifier ?? "com.audichuang.daydo") + ".debug"
            : nil
        let defaults: UserDefaults = defaultsSuite.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        let sharedDefaults: UserDefaults? = isMacDebug ? nil : UserDefaults(suiteName: DayDoStorage.appGroup)

#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-DayDoReset") {
            try? FileManager.default.removeItem(at: dir)
            if let suite = defaultsSuite {
                defaults.removePersistentDomain(forName: suite)
            } else if let bundle = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: bundle)
            }
            tokenStore.clearAll()
        }
#endif
        do {
            let store = try DayDoStorage.openForApp(in: dir)
            return (store, tokenStore, defaults, sharedDefaults)
        } catch {
            fatalError("Cannot open database: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup(id: DayDoWindowID.main) {
            RootView(skipSplash: model.ready)
                .environment(model)
                .environment(\.accent, model.accent)
                .appTextScale(model.textScale)
                .defaultAppStorage(appDefaults)
                .tint(model.accent.color)
                .task {
                    await model.launch()
                }
                .onOpenURL { url in
                    if GIDSignIn.sharedInstance.handle(url) { return }
                    MacWindowCoordinator.shared.activateExistingMainWindowIfPresent()
                    if let code = SyncEngine.parseInviteCode(from: url) {
                        model.handleIncomingInvite(code: code)
                        return
                    }
                    if let link = WidgetDeepLink(url: url) {
                        model.handleWidgetDeepLink(link)
                    }
                }
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        }
        .dayDoBackgroundRefresh(identifier: AppLifecycleCoordinator.backgroundRefreshTaskIdentifier) { [lifecycleCoordinator] in
            await lifecycleCoordinator.performBackgroundRefresh()
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新增任務") {
                    guard model.isSignedIn, !model.hasActiveRootSheet, model.canComposeForCurrentScope else { return }
                    model.openComposerForCurrentScope()
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet || !model.canComposeForCurrentScope)
            }
            CommandMenu("前往") {
                Button("任務") {
                    guard model.isSignedIn, !model.hasActiveRootSheet else { return }
                    model.tab = .tasks
                }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet)
                Button("日曆") {
                    guard model.isSignedIn, !model.hasActiveRootSheet else { return }
                    model.tab = .calendar
                }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet)
                Button("搜尋") {
                    guard model.isSignedIn, !model.hasActiveRootSheet else { return }
                    model.tab = .search
                    model.searchFocusTrigger += 1
                }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet)
                Button("搜尋任務") {
                    guard model.isSignedIn, !model.hasActiveRootSheet else { return }
                    model.tab = .search
                    model.searchFocusTrigger += 1
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet)
                Button("設定") {
                    guard model.isSignedIn, !model.hasActiveRootSheet else { return }
                    model.tab = .settings
                }
                .keyboardShortcut("4", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet)
                Button("訂閱") {
                    guard model.isSignedIn, !model.hasActiveRootSheet else { return }
                    model.tab = .subscriptions
                }
                .keyboardShortcut("5", modifiers: .command)
                .disabled(!model.isSignedIn || model.hasActiveRootSheet)
                if Platform.isMac {
                    Divider()
                    Button("上一頁") {
                        model.triggerCalendarCommand(.previous)
                    }
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .disabled(!model.isSignedIn || model.hasActiveRootSheet || model.tab != .calendar)
                    Button("下一頁") {
                        model.triggerCalendarCommand(.next)
                    }
                    .keyboardShortcut(.rightArrow, modifiers: .command)
                    .disabled(!model.isSignedIn || model.hasActiveRootSheet || model.tab != .calendar)
                    Button("回到今天") {
                        model.triggerCalendarCommand(.today)
                    }
                    .keyboardShortcut("t", modifiers: .command)
                    .disabled(!model.isSignedIn || model.hasActiveRootSheet || model.tab != .calendar)
                }
            }
            if Platform.isMac {
                CommandMenu("任務") {
                    let selectedTask = model.selectedTaskForMenu
                    let canAct = selectedTask != nil
                    let isDone = selectedTask.map { model.displaysCompleted($0) } ?? false
                    // Space/Return/Delete remain owned by SelectionShortcutBridge (respecting text input and Zhuyin IME).
                    Button(isDone ? "取消完成" : "完成") {
                        guard let id = model.selectedTaskForMenu?.id else { return }
                        model.toggleSelectedTaskCompletion(id: id)
                    }
                    .disabled(!canAct)
                    Divider()
                    Button("今天") {
                        guard let id = model.selectedTaskForMenu?.id else { return }
                        model.setTaskDay(id: id, model.today)
                    }
                    .disabled(!canAct)
                    Button("明天") {
                        guard let id = model.selectedTaskForMenu?.id else { return }
                        model.setTaskDay(id: id, model.tomorrow)
                    }
                    .disabled(!canAct)
                    Button("下週一") {
                        guard let id = model.selectedTaskForMenu?.id else { return }
                        model.setTaskDay(id: id, model.nextMonday)
                    }
                    .disabled(!canAct)
                    Button("清除日期") {
                        guard let id = model.selectedTaskForMenu?.id else { return }
                        model.clearTaskDate(id: id)
                    }
                    .disabled(!canAct)
                    Divider()
                    Menu("優先級") {
                        ForEach(AppModel.priorityMenuOrder, id: \.self) { priority in
                            Button(priority.label) {
                                guard let id = model.selectedTaskForMenu?.id else { return }
                                model.setTaskPriority(id: id, priority)
                            }
                        }
                    }
                    .disabled(!canAct)
                    Divider()
                    Button("刪除", role: .destructive) {
                        guard let id = model.selectedTaskForMenu?.id else { return }
                        model.deleteSelectedTask(id: id)
                    }
                    .disabled(!canAct)
                }
            }
        }

#if targetEnvironment(macCatalyst)
        WindowGroup(id: DayDoWindowID.stickyNote, for: String.self) { $taskId in
            MacStickyNoteView(taskId: taskId)
                .environment(model)
                .environment(\.accent, model.accent)
                .appTextScale(model.textScale)
                .defaultAppStorage(appDefaults)
                .tint(model.accent.color)
                .task {
                    await model.launch()
                }
                .handlesExternalEvents(preferring: [], allowing: [])
        }
        .defaultSize(
            width: StickyNoteMetrics.defaultSize.width,
            height: StickyNoteMetrics.defaultSize.height
        )
        .handlesExternalEvents(matching: [])
#endif
    }
}

private extension Scene {
    func dayDoBackgroundRefresh(
        identifier: String,
        action: @escaping @Sendable () async -> Void
    ) -> some Scene {
#if os(iOS) && !targetEnvironment(macCatalyst)
        backgroundTask(.appRefresh(identifier), action: action)
#else
        self
#endif
    }
}
