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

/// Interactive widget intent that applies the widget's expected completion
/// action for a specific task occurrence through `DayDoAPI`, reschedules
/// reminders via `ReminderNotificationSync`, refreshes widgets, and notifies
/// a running DayDo app process.
struct ToggleTaskCompletionIntent: AppIntent {
    static let title: LocalizedStringResource = "完成任務"
    static let description = IntentDescription("從小工具完成或取消完成任務。")
    static let isDiscoverable = false

    @Parameter(title: "任務 ID")
    var taskId: String

    @Parameter(title: "設為已完成")
    var targetCompleted: Bool

    @Parameter(title: "為重複任務")
    var wasRepeating: Bool

    @Parameter(title: "發生日期")
    var occurrenceStartDay: String?

    @Parameter(title: "發生分鐘")
    var occurrenceStartMinute: Int?

    init() {
        self.taskId = ""
        self.targetCompleted = true
        self.wasRepeating = false
        self.occurrenceStartDay = nil
        self.occurrenceStartMinute = nil
    }

    init(task: TodoTask) {
        self.taskId = task.id
        self.targetCompleted = !task.isCompleted
        self.wasRepeating = task.repeat != nil
        self.occurrenceStartDay = task.schedule?.startDay.description
        self.occurrenceStartMinute = task.schedule?.startMinute
    }

    func perform() async throws -> some IntentResult {
        guard !taskId.isEmpty else { return .result() }
        let api: any DayDoAPI
        do {
            api = try DayDoStorage.openForExtensionWrite(in: WidgetStorage.directory())
        } catch {
            // Missing or unmigrated DB: no-op without crashing.
            return .result()
        }
        do {
            let mutated = try await WidgetTaskCompletion.apply(
                api: api,
                taskId: taskId,
                targetCompleted: targetCompleted,
                wasRepeating: wasRepeating,
                occurrenceStartDay: occurrenceStartDay,
                occurrenceStartMinute: occurrenceStartMinute
            )
            WidgetCenter.shared.reloadAllTimelines()
            if mutated {
                if !WidgetStorage.isMacDebug {
                    await ReminderNotificationSync.reschedule(api: api, requestAuthorizationIfNeeded: false)
                }
                WidgetStorage.postDidMutateNotification()
            }
        } catch DayDoError.notFound {
            // Task was already purged; refresh stale widget timelines.
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // Viewer-only list or transient error: no-op without crashing.
        }
        return .result()
    }
}
