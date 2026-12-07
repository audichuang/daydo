import SwiftUI
import UIKit

enum DayDoWindowID {
    static let main = "main"
    static let stickyNote = "sticky-note"
}

enum StickyNoteMetrics {
    static let defaultSize = CGSize(width: 280, height: 300)
    static let minimumSize = CGSize(width: 200, height: 160)
}

/// Pure scene-routing state for Mac multi-window sticky notes (unit-tested in DayDoTests).
struct StickyNoteWindowRouter: Equatable {
    enum WindowAction: Equatable {
        case activateScene(sessionID: String)
        case openWindow(id: String, value: String?)
        case ignore
    }

    private(set) var mainSceneIDs: [String] = []
    private(set) var isOpeningMainWindow = false
    private(set) var secondarySceneIDs: Set<String> = []
    private(set) var stickyNoteSceneByTaskID: [String: String] = [:]
    private(set) var stickyNoteTaskBySceneID: [String: String] = [:]

    mutating func registerMainScene(_ sessionID: String) {
        guard !sessionID.isEmpty else { return }
        isOpeningMainWindow = false
        if !mainSceneIDs.contains(sessionID) {
            mainSceneIDs.append(sessionID)
        }
        unregisterStickyNote(sessionID: sessionID)
    }

    mutating func markMainWindowOpening(_ opening: Bool) {
        isOpeningMainWindow = opening
    }

    mutating func unregisterMainScene(_ sessionID: String) {
        mainSceneIDs.removeAll { $0 == sessionID }
    }

    mutating func registerStickyNote(taskId: String?, sessionID: String) {
        guard !sessionID.isEmpty else { return }
        secondarySceneIDs.insert(sessionID)
        mainSceneIDs.removeAll { $0 == sessionID }
        if let previousTask = stickyNoteTaskBySceneID[sessionID], previousTask != taskId {
            if stickyNoteSceneByTaskID[previousTask] == sessionID {
                stickyNoteSceneByTaskID.removeValue(forKey: previousTask)
            }
            stickyNoteTaskBySceneID.removeValue(forKey: sessionID)
        }
        if let taskId, !taskId.isEmpty {
            stickyNoteSceneByTaskID[taskId] = sessionID
            stickyNoteTaskBySceneID[sessionID] = taskId
        }
    }

    mutating func unregisterStickyNote(sessionID: String) {
        secondarySceneIDs.remove(sessionID)
        if let taskId = stickyNoteTaskBySceneID.removeValue(forKey: sessionID) {
            if stickyNoteSceneByTaskID[taskId] == sessionID {
                stickyNoteSceneByTaskID.removeValue(forKey: taskId)
            }
        }
    }

    mutating func unregisterScene(_ sessionID: String) {
        unregisterMainScene(sessionID)
        unregisterStickyNote(sessionID: sessionID)
    }

    func isStickyNoteScene(_ sessionID: String) -> Bool {
        secondarySceneIDs.contains(sessionID)
    }

    func actionForOpeningStickyNote(
        taskId: String,
        isMac: Bool,
        isSignedIn: Bool,
        connectedSessionIDs: Set<String>? = nil
    ) -> WindowAction {
        guard isMac, isSignedIn, !taskId.isEmpty else { return .ignore }
        if let existing = stickyNoteSceneByTaskID[taskId],
           connectedSessionIDs == nil || connectedSessionIDs!.contains(existing) {
            return .activateScene(sessionID: existing)
        }
        return .openWindow(id: DayDoWindowID.stickyNote, value: taskId)
    }

    func actionForBringingMainWindowToFront(
        isMac: Bool,
        connectedSessionIDs: Set<String>? = nil
    ) -> WindowAction {
        guard isMac else { return .ignore }
        if let existing = mainSceneIDs.first(where: { connectedSessionIDs == nil || connectedSessionIDs!.contains($0) }) {
            return .activateScene(sessionID: existing)
        }
        if isOpeningMainWindow {
            return .ignore
        }
        return .openWindow(id: DayDoWindowID.main, value: nil)
    }
}

/// Coordinates main and sticky-note UIWindowScenes on Mac Catalyst so duplicate sticky notes
/// activate the existing window, main-window presentation never spawns a second main window,
/// and secondary sticky-note scenes stay isolated from main-window appearance/size hooks.
@MainActor
final class MacWindowCoordinator {
    static let shared = MacWindowCoordinator()

    private(set) var router = StickyNoteWindowRouter()
    private var configuredStickySceneIDs: Set<String> = []
    private var openWindowAction: OpenWindowAction?
    private var installedDisconnectObserver = false

    private init() {}

    func installObserversIfNeeded() {
        guard !installedDisconnectObserver else { return }
        installedDisconnectObserver = true
        AppearanceApplier.isSecondaryScene = { [weak self] scene in
            self?.isStickyNoteScene(scene) ?? false
        }
        NotificationCenter.default.addObserver(
            forName: UIScene.didDisconnectNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let scene = notification.object as? UIWindowScene
            MainActor.assumeIsolated {
                guard let scene else { return }
                let sessionID = scene.session.persistentIdentifier
                self?.router.unregisterScene(sessionID)
                self?.configuredStickySceneIDs.remove(sessionID)
            }
        }
    }

    func registerOpenWindow(_ action: OpenWindowAction) {
        installObserversIfNeeded()
        openWindowAction = action
    }

    func registerMainScene(_ scene: UIWindowScene) {
        installObserversIfNeeded()
        router.registerMainScene(scene.session.persistentIdentifier)
    }

    func unregisterMainScene(_ scene: UIWindowScene) {
        router.unregisterMainScene(scene.session.persistentIdentifier)
    }

    func registerStickyNoteScene(_ scene: UIWindowScene, taskId: String?) {
        installObserversIfNeeded()
        router.registerStickyNote(taskId: taskId, sessionID: scene.session.persistentIdentifier)
    }

    func unregisterStickyNoteScene(_ scene: UIWindowScene) {
        let sessionID = scene.session.persistentIdentifier
        router.unregisterStickyNote(sessionID: sessionID)
        configuredStickySceneIDs.remove(sessionID)
    }

    func isStickyNoteScene(_ scene: UIWindowScene) -> Bool {
        router.isStickyNoteScene(scene.session.persistentIdentifier)
    }

    /// Returns `true` the first time a sticky-note scene connects so initial default geometry
    /// is applied at most once and never fights user resizing.
    func consumeInitialStickyGeometryFlag(for scene: UIWindowScene) -> Bool {
        configuredStickySceneIDs.insert(scene.session.persistentIdentifier).inserted
    }

    func openStickyNote(taskId: String, isSignedIn: Bool, openWindow: OpenWindowAction) {
        installObserversIfNeeded()
        openWindowAction = openWindow
        let connected = connectedWindowScenesBySessionID()
        let action = router.actionForOpeningStickyNote(
            taskId: taskId,
            isMac: Platform.isMac,
            isSignedIn: isSignedIn,
            connectedSessionIDs: Set(connected.keys)
        )
        perform(action, connected: connected, openWindow: openWindow)
    }

    func bringMainWindowToFront(openWindow: OpenWindowAction? = nil) {
        installObserversIfNeeded()
        if let openWindow {
            openWindowAction = openWindow
        }
        let connected = connectedWindowScenesBySessionID()
        let action = router.actionForBringingMainWindowToFront(
            isMac: Platform.isMac,
            connectedSessionIDs: Set(connected.keys)
        )
        if case .openWindow(DayDoWindowID.main, nil) = action {
            router.markMainWindowOpening(true)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.router.markMainWindowOpening(false)
            }
        }
        perform(action, connected: connected, openWindow: openWindow ?? openWindowAction)
    }

    func activateExistingMainWindowIfPresent() {
        guard Platform.isMac else { return }
        let connected = connectedWindowScenesBySessionID()
        if case let .activateScene(sessionID) = router.actionForBringingMainWindowToFront(
            isMac: true,
            connectedSessionIDs: Set(connected.keys)
        ), let scene = connected[sessionID] {
            activate(scene)
        }
    }

    func closeScene(_ scene: UIWindowScene) {
        UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil) { _ in }
    }

    private func connectedWindowScenesBySessionID() -> [String: UIWindowScene] {
        var map: [String: UIWindowScene] = [:]
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            map[windowScene.session.persistentIdentifier] = windowScene
        }
        return map
    }

    private func perform(
        _ action: StickyNoteWindowRouter.WindowAction,
        connected: [String: UIWindowScene],
        openWindow: OpenWindowAction?
    ) {
        switch action {
        case .ignore:
            break
        case .activateScene(let sessionID):
            if let scene = connected[sessionID] {
                activate(scene)
            }
        case .openWindow(let id, let value):
            guard let openWindow else { return }
            if let value {
                openWindow(id: id, value: value)
            } else {
                openWindow(id: id)
            }
        }
    }

    private func activate(_ scene: UIWindowScene) {
        let options = UIScene.ActivationRequestOptions()
        UIApplication.shared.requestSceneSessionActivation(
            scene.session,
            userActivity: nil,
            options: options,
            errorHandler: nil
        )
    }
}
