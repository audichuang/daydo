import MachO
import os
import GoogleSignIn
import SwiftUI
import UIKit
import UserNotifications
import DayDoCore

/// Schedules local notifications for the next reminders (iOS keeps at most
/// 64 pending requests per app, so only the nearest ones are registered).
actor ReminderScheduler {
    private var isRescheduling = false
    private var dirty = false

    func reschedule(api: any DayDoAPI) async {
        // Mac Debug shares bundle id & UNUserNotificationCenter with the Release app.
        if DayDoApp.isMacDebug { return }
        if isRescheduling {
            dirty = true
            return
        }
        isRescheduling = true
        defer { isRescheduling = false }
        repeat {
            dirty = false
            await performReschedule(api: api)
        } while dirty
    }

    private func performReschedule(api: any DayDoAPI) async {
        await ReminderNotificationSync.reschedule(api: api, requestAuthorizationIfNeeded: true)
    }
}

@MainActor
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    weak var model: AppModel?

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let id = response.notification.request.content.userInfo["taskId"] as? String else { return }
        let actionId = response.actionIdentifier
        await MainActor.run {
            guard let model else { return }
            // Never allow complete/postpone notification actions to act on a subscription task.
            if actionId != UNNotificationDefaultActionIdentifier, model.isSubscriptionTask(id) {
                return
            }
            if actionId == UNNotificationDefaultActionIdentifier {
                model.openDetailFromNotification(id)
            }
        }
    }
}
