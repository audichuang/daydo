#if os(iOS) && !targetEnvironment(macCatalyst)
import AppIntents
import DayDoCore

/// In-process handoff from foreground App Intents (such as Control Center controls)
/// to `DayDoApp` / `AppModel`. Buffers any link dispatched before `DayDoApp.init()`
/// registers its handler so cold launches still open the requested destination.
@MainActor
final class WidgetControlRouter {
    static let shared = WidgetControlRouter()

    private var handler: (@MainActor (WidgetDeepLink) -> Void)?
    private var pendingLink: WidgetDeepLink?

    func register(_ handler: @escaping @MainActor (WidgetDeepLink) -> Void) {
        self.handler = handler
        if let link = pendingLink {
            pendingLink = nil
            handler(link)
        }
    }

    func dispatch(_ link: WidgetDeepLink) {
        if let handler {
            handler(link)
        } else {
            pendingLink = link
        }
    }

#if DEBUG
    func resetForTesting() {
        handler = nil
        pendingLink = nil
    }
#endif
}

/// Control Center button intent that launches DayDo in the foreground and opens
/// the quick-add composer. Uses `supportedModes = .foreground` (the iOS 26 API
/// replacing deprecated `openAppWhenRun`) and compiles into both the app and
/// widget extension targets so iOS runs `perform()` inside the app process.
/// (`OpenURLIntent` only supports Universal Links, not DayDo's `daydo://` scheme.)
struct OpenQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "新增任務"
    static let description = IntentDescription("開啟 DayDo 並快速新增任務。")
    static let supportedModes: IntentModes = .foreground
    static let isDiscoverable = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            WidgetControlRouter.shared.dispatch(.compose)
        }
        return .result()
    }
}
#endif
