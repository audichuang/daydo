#if os(iOS) && !targetEnvironment(macCatalyst)
import AppIntents
import DayDoCore

/// Target destination for `OpenQuickAddIntent`, satisfying `OpenIntent`'s `AppValue` requirement.
enum QuickAddTarget: String, AppEnum {
    case compose
    case today
    case calendar

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "快速新增")
    static let caseDisplayRepresentations: [QuickAddTarget: DisplayRepresentation] = [
        .compose: DisplayRepresentation(title: "新增任務"),
        .today: DisplayRepresentation(title: "今天"),
        .calendar: DisplayRepresentation(title: "日曆"),
    ]

    var deepLink: WidgetDeepLink {
        switch self {
        case .compose:
            return .compose
        case .today:
            return .today
        case .calendar:
            return .calendar(nil)
        }
    }
}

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
/// the quick-add composer. Conforms to `OpenIntent` (Apple's Control Center open-app
/// protocol with a dedicated `ControlWidgetButton` initializer) and compiles into
/// both `DayDo` and `DayDoWidgets` so iOS launches and runs `perform()` in the main
/// app process. On iOS 27+, `allowedExecutionTargets = .main` additionally enforces
/// main-app-only execution at runtime.
struct OpenQuickAddIntent: OpenIntent {
    static let title: LocalizedStringResource = "新增任務"
    static let description = IntentDescription("開啟 DayDo 並快速新增任務。")
    static let supportedModes: IntentModes = .foreground
    static let isDiscoverable = true

    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "目標", default: .compose)
    var target: QuickAddTarget

    init() {
        self.target = .compose
    }

    init(target: QuickAddTarget) {
        self.target = target
    }

    func perform() async throws -> some IntentResult {
        let link = target.deepLink
        await MainActor.run {
            WidgetControlRouter.shared.dispatch(link)
        }
        return .result()
    }
}
#endif
