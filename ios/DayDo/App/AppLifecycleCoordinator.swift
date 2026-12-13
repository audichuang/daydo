#if os(iOS) && !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif
import Foundation
import os
import SwiftUI
import UIKit
import WidgetKit

/// App-level lifecycle coordinator owned once by `DayDoApp` (not tied to any window).
/// Keeps database background suspension, foreground refresh/sync, background app refresh,
/// and midnight/time-change reloads active on Mac even when the main window is closed
/// and only sticky notes stay open.
@MainActor
final class AppLifecycleCoordinator {
    typealias BackgroundRefreshScheduler = @MainActor () -> Void

    static let backgroundRefreshTaskIdentifier = "com.audichuang.daydo.refresh"
    /// Earliest begin date offset for the next BGAppRefreshTaskRequest (30 minutes; iOS decides actual timing).
    static let backgroundRefreshInterval: TimeInterval = 30 * 60

#if os(iOS) && !targetEnvironment(macCatalyst)
    private static let logger = Logger(subsystem: "com.audichuang.daydo", category: "BackgroundRefresh")
#endif

    private let model: AppModel
    private let suspensionCoordinator: DatabaseSuspensionCoordinator
    private let notificationCenter: NotificationCenter
    private let scheduleBackgroundRefresh: BackgroundRefreshScheduler
    private var isInBackground: Bool
    private var observers: [NSObjectProtocol] = []

    init(
        model: AppModel,
        suspensionCoordinator: DatabaseSuspensionCoordinator,
        notificationCenter: NotificationCenter = .default,
        scheduleBackgroundRefresh: @escaping BackgroundRefreshScheduler = AppLifecycleCoordinator.defaultScheduleBackgroundRefresh
    ) {
        self.model = model
        self.suspensionCoordinator = suspensionCoordinator
        self.notificationCenter = notificationCenter
        self.scheduleBackgroundRefresh = scheduleBackgroundRefresh
        self.isInBackground = suspensionCoordinator.isBackgrounded
    }

    static func defaultScheduleBackgroundRefresh() {
#if os(iOS) && !targetEnvironment(macCatalyst)
        let request = BGAppRefreshTaskRequest(identifier: backgroundRefreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: backgroundRefreshInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            logger.debug("Failed to submit BGAppRefreshTaskRequest: \(error.localizedDescription, privacy: .public)")
        }
#endif
    }

    func start() {
        guard observers.isEmpty else { return }

        observe(UIApplication.didEnterBackgroundNotification) { coordinator in
            coordinator.handleDidEnterBackground()
        }
        observe(UIApplication.willEnterForegroundNotification) { coordinator in
            coordinator.handleWillEnterForeground()
        }
        observe(UIApplication.didBecomeActiveNotification) { coordinator in
            coordinator.handleDidBecomeActive()
        }
        observe(UIApplication.significantTimeChangeNotification) { coordinator in
            coordinator.handleTimeOrDayChange()
        }
        observe(.NSCalendarDayChanged) { coordinator in
            coordinator.handleTimeOrDayChange()
        }
    }

    func stop() {
        for token in observers {
            notificationCenter.removeObserver(token)
        }
        observers.removeAll()
    }

    /// Executes an iOS/iPadOS background app refresh: resumes DB access, runs pull+push sync and
    /// reloads widgets, then re-suspends DB access before completing. On system expiration (task
    /// cancellation), cancels the sync and immediately re-suspends DB access to prevent 0xdead10cc.
    func performBackgroundRefresh(
        reloadWidgets: @escaping @MainActor () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) async {
        // Fast-path when sync is disabled or a warm session is already signed out: avoid waking
        // SQLite if already suspended, while still suspending if cold-launched in background.
        if !model.syncEnabled || (model.ready && !model.isSignedIn) {
            suspensionCoordinator.suspendIfIdleInBackground()
            return
        }

        let token = suspensionCoordinator.beginBackgroundWork()
        let suspensionCoordinator = self.suspensionCoordinator
        let model = self.model
        let scheduleBackgroundRefresh = self.scheduleBackgroundRefresh
        let handle = BackgroundRefreshHandle {
            if suspensionCoordinator.isBackgrounded {
                model.cancelPendingBackgroundSyncTasks()
            }
            suspensionCoordinator.endBackgroundWork(token)
            if suspensionCoordinator.isBackgrounded && model.syncEnabled && model.isSignedIn {
                scheduleBackgroundRefresh()
            }
        }

        let workTask = Task { @MainActor [weak self] in
            guard let self else {
                handle.finish()
                return
            }
            await self.model.backgroundRefresh(reloadWidgets: reloadWidgets)
            handle.finish()
        }

        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                handle.attach(continuation)
            }
        } onCancel: {
            workTask.cancel()
            Task { @MainActor in
                handle.finish()
            }
        }
    }

    private func observe(
        _ name: Notification.Name,
        handler: @escaping @MainActor (AppLifecycleCoordinator) -> Void
    ) {
        let token = notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
            Self.runOnMain {
                guard let self else { return }
                handler(self)
            }
        }
        observers.append(token)
    }

    private func handleDidEnterBackground() {
        isInBackground = true
        DayDoApp.handleScenePhaseChange(
            from: .active,
            to: .background,
            model: model,
            coordinator: suspensionCoordinator,
            scheduleBackgroundRefresh: scheduleBackgroundRefresh
        )
    }

    private func handleWillEnterForeground() {
        guard isInBackground || suspensionCoordinator.isBackgrounded else { return }
        isInBackground = false
        DayDoApp.handleScenePhaseChange(
            from: .background,
            to: .inactive,
            model: model,
            coordinator: suspensionCoordinator,
            scheduleBackgroundRefresh: scheduleBackgroundRefresh
        )
    }

    private func handleDidBecomeActive() {
        let previous: ScenePhase = (isInBackground || suspensionCoordinator.isBackgrounded) ? .background : .inactive
        isInBackground = false
        DayDoApp.handleScenePhaseChange(
            from: previous,
            to: .active,
            model: model,
            coordinator: suspensionCoordinator,
            scheduleBackgroundRefresh: scheduleBackgroundRefresh
        )
    }

    private func handleTimeOrDayChange() {
        guard model.ready && model.isSignedIn else { return }
        Task { await model.reloadData() }
    }

    private nonisolated static func runOnMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            Task { @MainActor in work() }
        }
    }
}

@MainActor
private final class BackgroundRefreshHandle {
    private var finished = false
    private var continuation: CheckedContinuation<Void, Never>?
    private let onFinish: @MainActor () -> Void

    init(onFinish: @escaping @MainActor () -> Void) {
        self.onFinish = onFinish
    }

    func attach(_ continuation: CheckedContinuation<Void, Never>) {
        if finished {
            continuation.resume()
        } else {
            self.continuation = continuation
        }
    }

    func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
        let cont = continuation
        continuation = nil
        cont?.resume()
    }
}
