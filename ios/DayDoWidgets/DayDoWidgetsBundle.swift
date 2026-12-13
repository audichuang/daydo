import SwiftUI
import WidgetKit
import DayDoCore

enum WidgetStoreReader {
    static func openAPI(clock: Clock = .system) -> (any DayDoAPI)? {
        try? DayDoStorage.openReadOnly(in: WidgetStorage.directory(), clock: clock)
    }
}

private struct SendableBox<T>: @unchecked Sendable {
    let call: (T) -> Void
}

// MARK: - 今日任務

struct TodayEntry: TimelineEntry {
    let date: Date
    let data: WidgetTodayData?
    let accent: WidgetAccent
    let appearance: AppAppearance
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        let today = LocalDay(date: Date(), in: .current)
        return TodayEntry(date: Date(), data: WidgetTodayData(today: today, overdueItems: [], todayItems: [], completedItems: []), accent: WidgetAccent.fromSharedDefaults(), appearance: WidgetAppearance.fromSharedDefaults())
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        let now = Date()
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let finish = SendableBox(call: completion)
        Task {
            let data = await loadCurrent(now: now)
            finish.call(TodayEntry(date: now, data: data, accent: accent, appearance: appearance))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date()
        let tz = TimeZone.current
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let finish = SendableBox(call: completion)
        Task {
            guard let api = WidgetStoreReader.openAPI() else {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                let entry = TodayEntry(date: now, data: nil, accent: accent, appearance: appearance)
                finish.call(Timeline(entries: [entry], policy: .after(nextRefresh)))
                return
            }
            do {
                let snapshots = try await WidgetTodayData.loadTimeline(from: api, now: now, timeZone: tz)
                let entries = snapshots.map { TodayEntry(date: $0.date, data: $0.data, accent: accent, appearance: appearance) }
                finish.call(Timeline(entries: entries, policy: .atEnd))
            } catch {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                finish.call(Timeline(entries: [TodayEntry(date: now, data: nil, accent: accent, appearance: appearance)], policy: .after(nextRefresh)))
            }
        }
    }

    private func loadCurrent(now: Date) async -> WidgetTodayData? {
        guard let api = WidgetStoreReader.openAPI() else { return nil }
        let today = LocalDay(date: now, in: .current)
        return try? await WidgetTodayData.load(from: api, today: today)
    }
}

private struct TodayEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: TodayEntry

    var body: some View {
        let view = TodayWidgetView(data: entry.data, family: family, accent: entry.accent)
        Group {
            if family.isAccessory {
                view
            } else {
                view.widgetAppearance(entry.appearance)
            }
        }
        .containerBackground(for: .widget) {
            if family.isAccessory {
                Color.clear
            } else {
                WidgetPalette.background
                    .widgetAppearance(entry.appearance)
            }
        }
    }
}

struct DayDoTodayWidget: Widget {
    let kind = "DayDoTodayWidget"

    private static var families: [WidgetFamily] {
#if os(iOS) && !targetEnvironment(macCatalyst)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
#else
        [.systemSmall, .systemMedium, .systemLarge]
#endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayProvider()) { entry in
            TodayEntryView(entry: entry)
        }
        .configurationDisplayName("今日任務")
        .description("今天要做什麼。逾期永遠排最前面。")
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }
}

// MARK: - 今日（依清單）

struct TodayByListEntry: TimelineEntry {
    let date: Date
    let data: WidgetTodayByListData?
    let accent: WidgetAccent
    let appearance: AppAppearance
}

struct TodayByListProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayByListEntry {
        let today = LocalDay(date: Date(), in: .current)
        return TodayByListEntry(
            date: Date(),
            data: WidgetTodayByListData(today: today, groups: []),
            accent: WidgetAccent.fromSharedDefaults(),
            appearance: WidgetAppearance.fromSharedDefaults()
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayByListEntry) -> Void) {
        let now = Date()
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let finish = SendableBox(call: completion)
        Task {
            let data = await loadCurrent(now: now)
            finish.call(TodayByListEntry(date: now, data: data, accent: accent, appearance: appearance))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayByListEntry>) -> Void) {
        let now = Date()
        let tz = TimeZone.current
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let finish = SendableBox(call: completion)
        Task {
            guard let api = WidgetStoreReader.openAPI() else {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                let entry = TodayByListEntry(date: now, data: nil, accent: accent, appearance: appearance)
                finish.call(Timeline(entries: [entry], policy: .after(nextRefresh)))
                return
            }
            do {
                let snapshots = try await WidgetTodayByListData.loadTimeline(from: api, now: now, timeZone: tz)
                let entries = snapshots.map { TodayByListEntry(date: $0.date, data: $0.data, accent: accent, appearance: appearance) }
                finish.call(Timeline(entries: entries, policy: .atEnd))
            } catch {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                finish.call(Timeline(entries: [TodayByListEntry(date: now, data: nil, accent: accent, appearance: appearance)], policy: .after(nextRefresh)))
            }
        }
    }

    private func loadCurrent(now: Date) async -> WidgetTodayByListData? {
        guard let api = WidgetStoreReader.openAPI() else { return nil }
        let today = LocalDay(date: now, in: .current)
        return try? await WidgetTodayByListData.load(from: api, today: today)
    }
}

private struct TodayByListEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: TodayByListEntry

    var body: some View {
        TodayByListWidgetView(data: entry.data, family: family, accent: entry.accent)
            .widgetAppearance(entry.appearance)
            .containerBackground(for: .widget) {
                WidgetPalette.background
                    .widgetAppearance(entry.appearance)
            }
    }
}

struct DayDoTodayByListWidget: Widget {
    let kind = "DayDoTodayByListWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TodayByListProvider()) { entry in
            TodayByListEntryView(entry: entry)
        }
        .configurationDisplayName("今日（依清單）")
        .description("依清單分格顯示今天的任務，可直接勾選完成。")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - 清單（可設定）

struct ListEntry: TimelineEntry {
    let date: Date
    let data: WidgetTodayData?
    let title: String
    let scope: TaskScope
    let canCompose: Bool
    let accent: WidgetAccent
    let appearance: AppAppearance
}

struct ListProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListEntry {
        let today = LocalDay(date: Date(), in: .current)
        return ListEntry(
            date: Date(),
            data: WidgetTodayData(today: today, overdueItems: [], todayItems: []),
            title: ListWidgetEntity.today.name,
            scope: .smart(.today),
            canCompose: true,
            accent: WidgetAccent.fromSharedDefaults(),
            appearance: WidgetAppearance.fromSharedDefaults()
        )
    }

    func snapshot(for configuration: ListWidgetIntent, in context: Context) async -> ListEntry {
        await entries(for: configuration, now: Date(), timeZone: .current)[0]
    }

    func timeline(for configuration: ListWidgetIntent, in context: Context) async -> Timeline<ListEntry> {
        let now = Date()
        let tz = TimeZone.current
        let entries = await entries(for: configuration, now: now, timeZone: tz)
        if entries.count > 1 {
            return Timeline(entries: entries, policy: .atEnd)
        }
        let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
        return Timeline(entries: entries, policy: .after(nextRefresh))
    }

    /// Today plus the midnight rollover; a single unavailable entry when the DB or the configured list is gone.
    private func entries(for configuration: ListWidgetIntent, now: Date, timeZone: TimeZone) async -> [ListEntry] {
        let list = configuration.list ?? .today
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        func entry(_ date: Date, _ data: WidgetTodayData?, title: String, canCompose: Bool) -> ListEntry {
            ListEntry(date: date, data: data, title: title, scope: list.scope, canCompose: canCompose, accent: accent, appearance: appearance)
        }
        guard let api = WidgetStoreReader.openAPI(),
              let projects = try? await api.listProjects(includeArchived: false) else {
            return [entry(now, nil, title: list.name, canCompose: false)]
        }
        var title = list.name
        var canCompose = true
        if case .project(let id) = list.scope {
            // Live name and role: the stored entity keeps the name it had when configured.
            guard let project = projects.first(where: { $0.id == id }) else {
                return [entry(now, nil, title: list.name, canCompose: false)]
            }
            title = project.name
            canCompose = !project.isViewer
        }
        guard let snapshots = try? await WidgetTodayData.loadTimeline(
            from: api,
            now: now,
            timeZone: timeZone,
            projects: projects,
            scope: list.scope
        ) else {
            return [entry(now, nil, title: title, canCompose: false)]
        }
        return snapshots.map { entry($0.date, $0.data, title: title, canCompose: canCompose) }
    }
}

private struct ListEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ListEntry

    var body: some View {
        let projectId: String? = if case .project(let id) = entry.scope { id } else { nil }
        // TODO: smart lists other than 今天 have no deep link yet, so their background tap opens 今天.
        TodayWidgetView(
            data: entry.data,
            family: family,
            accent: entry.accent,
            title: entry.title,
            link: projectId.map(WidgetDeepLink.project) ?? .today,
            composeProjectId: projectId,
            canCompose: entry.canCompose
        )
        .widgetAppearance(entry.appearance)
        .containerBackground(for: .widget) {
            WidgetPalette.background
                .widgetAppearance(entry.appearance)
        }
    }
}

struct DayDoListWidget: Widget {
    let kind = "DayDoListWidget"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: ListWidgetIntent.self, provider: ListProvider()) { entry in
            ListEntryView(entry: entry)
        }
        .configurationDisplayName("清單")
        .description("選一個清單或今天、明天、最近7天、指派給我，可直接勾選完成。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - 下一個行程

struct NextEntry: TimelineEntry {
    let date: Date
    let data: WidgetNextData?
    let accent: WidgetAccent
    let appearance: AppAppearance
}

struct NextProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextEntry {
        let now = Date()
        let empty = WidgetNextData.build(tasks: [], projectsById: [:], now: now, timeZone: .current)
        return NextEntry(date: now, data: empty, accent: WidgetAccent.fromSharedDefaults(), appearance: WidgetAppearance.fromSharedDefaults())
    }

    func getSnapshot(in context: Context, completion: @escaping (NextEntry) -> Void) {
        let now = Date()
        let tz = TimeZone.current
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let finish = SendableBox(call: completion)
        Task {
            guard let api = WidgetStoreReader.openAPI() else {
                finish.call(NextEntry(date: now, data: nil, accent: accent, appearance: appearance))
                return
            }
            let data = try? await WidgetNextData.loadTimeline(from: api, now: now, timeZone: tz).first?.data
            finish.call(NextEntry(date: now, data: data, accent: accent, appearance: appearance))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextEntry>) -> Void) {
        let now = Date()
        let tz = TimeZone.current
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let finish = SendableBox(call: completion)
        Task {
            guard let api = WidgetStoreReader.openAPI() else {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                finish.call(Timeline(entries: [NextEntry(date: now, data: nil, accent: accent, appearance: appearance)], policy: .after(nextRefresh)))
                return
            }
            do {
                let snapshots = try await WidgetNextData.loadTimeline(from: api, now: now, timeZone: tz)
                let entries = snapshots.map { NextEntry(date: $0.date, data: $0.data, accent: accent, appearance: appearance) }
                finish.call(Timeline(entries: entries, policy: .atEnd))
            } catch {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                finish.call(Timeline(entries: [NextEntry(date: now, data: nil, accent: accent, appearance: appearance)], policy: .after(nextRefresh)))
            }
        }
    }
}

private struct NextEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: NextEntry

    var body: some View {
        let view = NextWidgetView(data: entry.data, family: family, accent: entry.accent)
        Group {
            if family.isAccessory {
                view
            } else {
                view.widgetAppearance(entry.appearance)
            }
        }
        .containerBackground(for: .widget) {
            if family.isAccessory {
                Color.clear
            } else {
                WidgetPalette.background
                    .widgetAppearance(entry.appearance)
            }
        }
    }
}

struct DayDoNextWidget: Widget {
    let kind = "DayDoNextWidget"

    private static var families: [WidgetFamily] {
#if os(iOS) && !targetEnvironment(macCatalyst)
        [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline]
#else
        [.systemSmall, .systemMedium, .systemLarge]
#endif
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextProvider()) { entry in
            NextEntryView(entry: entry)
        }
        .configurationDisplayName("下一個行程")
        .description("接下來要去哪裡。只看有時間的項目。")
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }
}

// MARK: - 日曆

struct CalendarEntry: TimelineEntry {
    let date: Date
    let data: WidgetCalendarData?
    let accent: WidgetAccent
    let appearance: AppAppearance
}

struct CalendarProvider: TimelineProvider {
    private static func showCompletedPreference() -> Bool {
        let defaults = WidgetStorage.sharedDefaults()
        if let value = defaults?.object(forKey: "calendarShowCompleted") as? Bool {
            return value
        }
        return true
    }

    func placeholder(in context: Context) -> CalendarEntry {
        let now = Date()
        let today = LocalDay(date: now, in: .current)
        let empty = WidgetCalendarData.build(tasks: [], projectsById: [:], today: today)
        return CalendarEntry(date: now, data: empty, accent: WidgetAccent.fromSharedDefaults(), appearance: WidgetAppearance.fromSharedDefaults())
    }

    func getSnapshot(in context: Context, completion: @escaping (CalendarEntry) -> Void) {
        let now = Date()
        let tz = TimeZone.current
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let includeCompleted = Self.showCompletedPreference()
        let finish = SendableBox(call: completion)
        Task {
            guard let api = WidgetStoreReader.openAPI() else {
                finish.call(CalendarEntry(date: now, data: nil, accent: accent, appearance: appearance))
                return
            }
            let data = try? await WidgetCalendarData.loadTimeline(
                from: api,
                now: now,
                timeZone: tz,
                includeCompleted: includeCompleted
            ).first?.data
            finish.call(CalendarEntry(date: now, data: data, accent: accent, appearance: appearance))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalendarEntry>) -> Void) {
        let now = Date()
        let tz = TimeZone.current
        let accent = WidgetAccent.fromSharedDefaults()
        let appearance = WidgetAppearance.fromSharedDefaults()
        let includeCompleted = Self.showCompletedPreference()
        let finish = SendableBox(call: completion)
        Task {
            guard let api = WidgetStoreReader.openAPI() else {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                finish.call(Timeline(entries: [CalendarEntry(date: now, data: nil, accent: accent, appearance: appearance)], policy: .after(nextRefresh)))
                return
            }
            do {
                let snapshots = try await WidgetCalendarData.loadTimeline(
                    from: api,
                    now: now,
                    timeZone: tz,
                    includeCompleted: includeCompleted
                )
                let entries = snapshots.map { CalendarEntry(date: $0.date, data: $0.data, accent: accent, appearance: appearance) }
                finish.call(Timeline(entries: entries, policy: .atEnd))
            } catch {
                let nextRefresh = LocalDay(date: now, in: tz).adding(days: 1).date(minute: 0, in: tz)
                finish.call(Timeline(entries: [CalendarEntry(date: now, data: nil, accent: accent, appearance: appearance)], policy: .after(nextRefresh)))
            }
        }
    }
}

private struct CalendarEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: CalendarEntry

    var body: some View {
        CalendarWidgetView(data: entry.data, family: family, accent: entry.accent)
            .widgetAppearance(entry.appearance)
            .containerBackground(for: .widget) {
                WidgetPalette.background
                    .widgetAppearance(entry.appearance)
            }
    }
}

struct DayDoCalendarWidget: Widget {
    let kind = "DayDoCalendarWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalendarProvider()) { entry in
            CalendarEntryView(entry: entry)
        }
        .configurationDisplayName("日曆")
        .description("這個月排了什麼。事件名稱、跨日長條與＋N。")
        // Extra large is iPad-only: same month grid, twice as wide so titles stay readable.
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - 本週

private struct WeekEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: CalendarEntry

    var body: some View {
        WeekWidgetView(data: entry.data, family: family, accent: entry.accent)
            .widgetAppearance(entry.appearance)
            .containerBackground(for: .widget) {
                WidgetPalette.background
                    .widgetAppearance(entry.appearance)
            }
    }
}

struct DayDoWeekWidget: Widget {
    let kind = "DayDoWeekWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalendarProvider()) { entry in
            WeekEntryView(entry: entry)
        }
        .configurationDisplayName("本週")
        .description("這一週排了什麼。每天行程與時間一眼看完。")
        .supportedFamilies([.systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

// MARK: - 月曆＋今天

private struct MonthAgendaEntryView: View {
    var entry: CalendarEntry

    var body: some View {
        MonthAgendaWidgetView(data: entry.data, accent: entry.accent)
            .widgetAppearance(entry.appearance)
            .containerBackground(for: .widget) {
                WidgetPalette.background
                    .widgetAppearance(entry.appearance)
            }
    }
}

struct DayDoMonthAgendaWidget: Widget {
    let kind = "DayDoMonthAgendaWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CalendarProvider()) { entry in
            MonthAgendaEntryView(entry: entry)
        }
        .configurationDisplayName("月曆＋今天")
        .description("左邊看整月，右邊看今天的行程。")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - 快速記錄

struct QuickCaptureEntry: TimelineEntry {
    let date: Date
    let accent: WidgetAccent
    let appearance: AppAppearance
}

struct QuickCaptureProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(
            date: Date(),
            accent: WidgetAccent.fromSharedDefaults(),
            appearance: WidgetAppearance.fromSharedDefaults()
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickCaptureEntry) -> Void) {
        completion(QuickCaptureEntry(
            date: Date(),
            accent: WidgetAccent.fromSharedDefaults(),
            appearance: WidgetAppearance.fromSharedDefaults()
        ))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickCaptureEntry>) -> Void) {
        let entry = QuickCaptureEntry(
            date: Date(),
            accent: WidgetAccent.fromSharedDefaults(),
            appearance: WidgetAppearance.fromSharedDefaults()
        )
        completion(Timeline(entries: [entry], policy: .never))
    }
}

private struct QuickCaptureEntryView: View {
    var entry: QuickCaptureEntry

    var body: some View {
        QuickCaptureWidgetView(accent: entry.accent)
            .widgetAppearance(entry.appearance)
            .containerBackground(for: .widget) {
                QuickCaptureBackground(accent: entry.accent)
                    .widgetAppearance(entry.appearance)
            }
    }
}

struct DayDoQuickCaptureWidget: Widget {
    let kind = "DayDoQuickCaptureWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: QuickCaptureProvider()) { entry in
            QuickCaptureEntryView(entry: entry)
        }
        .configurationDisplayName("快速記錄")
        .description("點一下立刻記下想法或計畫。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

// MARK: - 控制中心

#if os(iOS) && !targetEnvironment(macCatalyst)
struct DayDoQuickAddControlWidget: ControlWidget {
    let kind = "DayDoQuickAddControlWidget"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind) {
            ControlWidgetButton(action: OpenQuickAddIntent()) {
                Label("新增任務", systemImage: "plus")
            }
        }
        .displayName("新增任務")
        .description("快速開啟 DayDo 新增一筆任務。")
    }
}

struct DayDoTodayControlWidget: ControlWidget {
    let kind = "DayDoTodayControlWidget"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind) {
            ControlWidgetButton(action: OpenQuickAddIntent(target: .today)) {
                Label("今天", systemImage: "checkmark.circle")
            }
        }
        .displayName("今天")
        .description("快速開啟 DayDo 的今天。")
    }
}

struct DayDoCalendarControlWidget: ControlWidget {
    let kind = "DayDoCalendarControlWidget"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind) {
            ControlWidgetButton(action: OpenQuickAddIntent(target: .calendar)) {
                Label("日曆", systemImage: "calendar")
            }
        }
        .displayName("日曆")
        .description("快速開啟 DayDo 的日曆。")
    }
}
#endif

// MARK: - Bundle

@main
struct DayDoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        DayDoTodayWidget()
        DayDoTodayByListWidget()
        DayDoListWidget()
        DayDoNextWidget()
        DayDoCalendarWidget()
        DayDoMonthAgendaWidget()
        DayDoWeekWidget()
        DayDoQuickCaptureWidget()
#if os(iOS) && !targetEnvironment(macCatalyst)
        DayDoQuickAddControlWidget()
        DayDoTodayControlWidget()
        DayDoCalendarControlWidget()
#endif
    }
}
