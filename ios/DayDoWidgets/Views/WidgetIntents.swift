import AppIntents
import DayDoCore
import Foundation
import WidgetKit

/// Storage and cross-process notification helpers shared by widget timeline
/// providers and interactive widget intents.
enum WidgetStorage {
    /// Mirrors `DayDoApp.isMacDebug`: Mac Debug builds isolate data and
    /// preferences from the Homebrew release app (which shares the same bundle id).
    static let isMacDebug: Bool = {
#if DEBUG && targetEnvironment(macCatalyst)
        true
#else
        false
#endif
    }()

    static func directory() -> URL {
        isMacDebug ? DayDoStorage.macDebugDirectory() : DayDoStorage.defaultDirectory()
    }

    static func sharedDefaults() -> UserDefaults? {
        isMacDebug
            ? UserDefaults(suiteName: "com.audichuang.daydo.debug")
            : UserDefaults(suiteName: DayDoStorage.appGroup)
    }

    static var didMutateNotificationName: String {
        isMacDebug
            ? DayDoStorage.macDebugWidgetDidMutateNotification
            : DayDoStorage.widgetDidMutateNotification
    }

    static func postDidMutateNotification() {
        let name = CFNotificationName(didMutateNotificationName as CFString)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            name,
            nil,
            nil,
            true
        )
    }
}

/// Interactive widget intent that completes an active task or uncompletes a
/// completed task through `DayDoAPI`, then refreshes widgets and notifies a
/// running DayDo app process.
struct ToggleTaskCompletionIntent: AppIntent {
    static let title: LocalizedStringResource = "完成任務"
    static let description = IntentDescription("從小工具完成或取消完成任務。")
    static let isDiscoverable = false

    @Parameter(title: "任務 ID")
    var taskId: String

    init() {
        self.taskId = ""
    }

    init(taskId: String) {
        self.taskId = taskId
    }

    func perform() async throws -> some IntentResult {
        guard !taskId.isEmpty else { return .result() }
        do {
            let api = try DayDoStorage.openForExtensionWrite(in: WidgetStorage.directory())
            let task = try await api.getTask(id: taskId)
            guard task.deletedAt == nil else { return .result() }
            if task.isCompleted {
                _ = try await api.uncompleteTask(id: taskId)
            } else {
                _ = try await api.completeTask(id: taskId, ifUpdatedAt: task.updatedAt)
            }
            WidgetCenter.shared.reloadAllTimelines()
            WidgetStorage.postDidMutateNotification()
        } catch {
            // Missing or unmigrated DB, viewer-only list, or deleted task: no-op without crashing.
        }
        return .result()
    }
}
