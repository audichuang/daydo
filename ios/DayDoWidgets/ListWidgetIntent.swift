import AppIntents
import DayDoCore
import WidgetKit

/// A list the 清單 widget can show: a smart list (`smart:<SmartView>`) or a project id.
struct ListWidgetEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "清單"
    static let defaultQuery = ListWidgetQuery()

    static let today = ListWidgetEntity(id: "smart:today", name: "今天")
    static let smartLists: [ListWidgetEntity] = [
        today,
        ListWidgetEntity(id: "smart:tomorrow", name: "明天"),
        ListWidgetEntity(id: "smart:next7", name: "最近7天"),
        ListWidgetEntity(id: "smart:assigned", name: "指派給我"),
    ]

    let id: String
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    var scope: TaskScope {
        if id.hasPrefix("smart:"), let smart = SmartView(rawValue: String(id.dropFirst(6))) {
            return .smart(smart)
        }
        return .project(id)
    }
}

struct ListWidgetQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ListWidgetEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    /// Smart lists first, then every non-archived list in sidebar order.
    func suggestedEntities() async throws -> [ListWidgetEntity] {
        let projects = (try? await WidgetStoreReader.openAPI()?.listProjects(includeArchived: false)) ?? []
        return ListWidgetEntity.smartLists + projects.map { ListWidgetEntity(id: $0.id, name: $0.name) }
    }

    func defaultResult() async -> ListWidgetEntity? { .today }
}

struct ListWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "清單"
    static let description = IntentDescription("選擇要在小工具顯示的清單。")

    @Parameter(title: "清單")
    var list: ListWidgetEntity?

    init() {}
}
