import MachO
import os
import GoogleSignIn
import SwiftUI
import UIKit
import UserNotifications
import DayDoCore

@MainActor
final class DatabaseSuspensionCoordinator {
    typealias ExpirationHandler = @MainActor @Sendable () -> Void
    typealias BeginBackgroundTask = (_ name: String?, _ expirationHandler: @escaping ExpirationHandler) -> UIBackgroundTaskIdentifier
    typealias EndBackgroundTask = (_ identifier: UIBackgroundTaskIdentifier) -> Void

    struct BackgroundWorkToken: Hashable, Sendable {
        fileprivate let id: UUID
    }

    private let beginBackgroundTask: BeginBackgroundTask
    private let endBackgroundTask: EndBackgroundTask
    private let suspend: () -> Void
    private let resume: () -> Void

    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var activeBackgroundWork: Set<UUID> = []
    private var isSuspended = false
    private(set) var isBackgrounded: Bool

    init(
        isInitiallyBackgrounded: Bool = UIApplication.shared.applicationState == .background,
        beginBackgroundTask: @escaping BeginBackgroundTask = { name, handler in
            UIApplication.shared.beginBackgroundTask(withName: name) {
                MainActor.assumeIsolated {
                    handler()
                }
            }
        },
        endBackgroundTask: @escaping EndBackgroundTask = { id in
            UIApplication.shared.endBackgroundTask(id)
        },
        suspend: @escaping () -> Void = DayDoStorage.suspendDatabaseAccess,
        resume: @escaping () -> Void = DayDoStorage.resumeDatabaseAccess
    ) {
        self.isBackgrounded = isInitiallyBackgrounded
        self.beginBackgroundTask = beginBackgroundTask
        self.endBackgroundTask = endBackgroundTask
        self.suspend = suspend
        self.resume = resume
    }

    func enterBackground() {
        isBackgrounded = true
        guard backgroundTaskID == .invalid, !isSuspended else { return }
        var finishedDuringBegin = false
        var returnedID: UIBackgroundTaskIdentifier = .invalid
        let taskID = beginBackgroundTask("DayDo.DatabaseSuspension") { [weak self] in
            guard let self else { return }
            if self.backgroundTaskID != .invalid {
                self.finishExpiration(taskID: self.backgroundTaskID)
            } else if returnedID == .invalid {
                finishedDuringBegin = true
                self.suspendIfIdleInBackground()
            }
        }
        returnedID = taskID
        if finishedDuringBegin {
            if taskID != .invalid {
                endBackgroundTask(taskID)
            }
            return
        }
        if taskID == .invalid {
            suspendIfIdleInBackground()
            return
        }
        backgroundTaskID = taskID
    }

    func leaveBackground() {
        isBackgrounded = false
        if backgroundTaskID != .invalid {
            let taskID = backgroundTaskID
            backgroundTaskID = .invalid
            endBackgroundTask(taskID)
        }
        if isSuspended {
            isSuspended = false
            resume()
        }
    }

    /// Resumes database access (if suspended) for a background task such as BGAppRefresh.
    /// Keeps `isBackgrounded` intact so foreground-only guards (like `handleWidgetMutation`) stay active.
    /// Every token returned must be passed to `endBackgroundWork(_:)`; repeated ends with the same token are no-ops.
    @discardableResult
    func beginBackgroundWork() -> BackgroundWorkToken {
        let token = BackgroundWorkToken(id: UUID())
        activeBackgroundWork.insert(token.id)
        if isSuspended {
            isSuspended = false
            resume()
        }
        return token
    }

    /// Marks a background work unit finished (or expired) and re-suspends SQLite if the app is still
    /// backgrounded with no other active background work or foreground-transition task.
    func endBackgroundWork(_ token: BackgroundWorkToken) {
        guard activeBackgroundWork.remove(token.id) != nil else { return }
        suspendIfIdleInBackground()
    }

    /// Ensures SQLite is suspended when the app is idle in the background (e.g. cold background launch
    /// where a refresh exits early without calling `beginBackgroundWork()`).
    func suspendIfIdleInBackground() {
        guard isBackgrounded, activeBackgroundWork.isEmpty, backgroundTaskID == .invalid else { return }
        suspendIfNeeded()
    }

    private func finishExpiration(taskID: UIBackgroundTaskIdentifier) {
        backgroundTaskID = .invalid
        suspendIfIdleInBackground()
        endBackgroundTask(taskID)
    }

    private func suspendIfNeeded() {
        guard !isSuspended else { return }
        isSuspended = true
        suspend()
    }
}
