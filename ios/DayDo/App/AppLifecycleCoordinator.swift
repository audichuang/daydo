import Foundation
import SwiftUI
import UIKit

/// App-level lifecycle coordinator owned once by `DayDoApp` (not tied to any window).
/// Keeps database background suspension, foreground refresh/sync, and midnight/time-change
/// reloads active on Mac even when the main window is closed and only sticky notes stay open.
@MainActor
final class AppLifecycleCoordinator {
    private let model: AppModel
    private let suspensionCoordinator: DatabaseSuspensionCoordinator
    private let notificationCenter: NotificationCenter
    private var isInBackground = false
    private var observers: [NSObjectProtocol] = []

    init(
        model: AppModel,
        suspensionCoordinator: DatabaseSuspensionCoordinator,
        notificationCenter: NotificationCenter = .default
    ) {
        self.model = model
        self.suspensionCoordinator = suspensionCoordinator
        self.notificationCenter = notificationCenter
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
            coordinator: suspensionCoordinator
        )
    }

    private func handleWillEnterForeground() {
        guard isInBackground else { return }
        isInBackground = false
        DayDoApp.handleScenePhaseChange(
            from: .background,
            to: .inactive,
            model: model,
            coordinator: suspensionCoordinator
        )
    }

    private func handleDidBecomeActive() {
        let previous: ScenePhase = isInBackground ? .background : .inactive
        isInBackground = false
        DayDoApp.handleScenePhaseChange(
            from: previous,
            to: .active,
            model: model,
            coordinator: suspensionCoordinator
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
