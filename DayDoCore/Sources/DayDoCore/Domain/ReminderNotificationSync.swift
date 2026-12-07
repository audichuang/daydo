import Foundation
#if canImport(UserNotifications)
import UserNotifications
#endif

/// Single source of truth for syncing upcoming DayDo reminders into
/// `UNUserNotificationCenter` across both the main app and widget extensions.
public enum ReminderNotificationSync {
    public struct RequestDescriptor: Equatable, Sendable {
        public var id: String
        public var taskId: String
        public var title: String
        public var body: String
        public var fireDate: Date

        public init(id: String, taskId: String, title: String, body: String, fireDate: Date) {
            self.id = id
            self.taskId = taskId
            self.title = title
            self.body = body
            self.fireDate = fireDate
        }
    }

    /// Loads up to 60 upcoming reminders (iOS caps pending requests at 64 per app)
    /// and converts them into notification request descriptors.
    public static func buildDescriptors(from api: any DayDoAPI, limit: Int = 60) async -> [RequestDescriptor]? {
        guard let upcoming = try? await api.upcomingReminders(limit: limit) else { return nil }
        return upcoming.map {
            RequestDescriptor(
                id: $0.id,
                taskId: $0.taskId,
                title: $0.title,
                body: $0.body,
                fireDate: $0.fireDate
            )
        }
    }

#if canImport(UserNotifications)
    /// Replaces all pending local notifications with the next upcoming reminders
    /// from `api`. Extensions pass `requestAuthorizationIfNeeded: false` so an
    /// interactive widget tap never prompts for permission.
    public static func reschedule(
        api: any DayDoAPI,
        requestAuthorizationIfNeeded: Bool
    ) async {
        guard let upcoming = await buildDescriptors(from: api) else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let allowed: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            allowed = true
        case .notDetermined:
            guard requestAuthorizationIfNeeded, !upcoming.isEmpty else { return }
            allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            allowed = false
        @unknown default:
            allowed = false
        }
        guard allowed else { return }
        center.removeAllPendingNotificationRequests()
        for r in upcoming {
            let content = UNMutableNotificationContent()
            content.title = r.title
            content.body = r.body
            content.sound = .default
            content.userInfo = ["taskId": r.taskId]
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: r.fireDate)
            let req = UNNotificationRequest(
                identifier: r.id,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            )
            try? await center.add(req)
        }
    }
#endif
}
