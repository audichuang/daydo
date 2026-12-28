@testable import DayDoCore
import Foundation
import GRDB
import Testing

/// Source-text architecture guards (mirrors server/tests/architecture.test.ts).
/// Each guard: the regex must match `bad` (not hollow), and the set of matching files must equal
/// `allow` exactly. Allow lists may only shrink.
private struct Guard {
    let name: String
    let directories: [String]
    let pattern: String
    let allow: [String]
    /// One violating snippet per alternative of the pattern.
    let bad: [String]
}

private let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

private func swiftFiles(in dirs: [String]) -> [String] {
    var out: [String] = []
    for dir in dirs {
        let base = repoRoot.appendingPathComponent(dir)
        var found = 0
        if let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) {
            for case let url as URL in walker where url.pathExtension == "swift" {
                out.append(String(url.path.dropFirst(repoRoot.path.count + 1)))
                found += 1
            }
        }
        #expect(found > 0, "directory \(dir) is missing or has no Swift files; renamed?")
    }
    return out.sorted()
}

/// Source text with whole-line `//` comments removed.
private func codeLines(_ rel: String) throws -> String {
    let text = try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
    return text.split(separator: "\n", omittingEmptySubsequences: false)
        .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        .joined(separator: "\n")
}

private func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
}

private let guards: [Guard] = [
    Guard(
        name: "UI targets never import GRDB or SQLite3; they go through DayDoAPI/DayDoStorage",
        directories: ["ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"^\s*(@\w+\s+)*((public|internal|package|private|fileprivate)\s+)?import\s+((class|struct|enum|protocol|func|var|let|typealias)\s+)?(GRDB|SQLite3)\b"#,
        allow: [],
        bad: [
            "@testable import GRDB",
            "import SQLite3",
            "@preconcurrency import GRDB",
            "public import GRDB",
            "internal import SQLite3",
            "package import GRDB",
            "@_exported public import GRDB",
            "import class GRDB.DatabaseQueue",
            "import func SQLite3.sqlite3_open",
        ]
    ),
    Guard(
        name: "DatabaseQueue/DatabasePool are opened only in Storage/AppDatabase.swift",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"\b(DatabaseQueue|DatabasePool)\("#,
        allow: ["DayDoCore/Sources/DayDoCore/Storage/AppDatabase.swift"],
        bad: ["let q = try DatabaseQueue(path: p)", "let p = try DatabasePool(path: p)"]
    ),
    Guard(
        name: "UI resolves quick-add dates through QuickAddHintState, never QuickAddParser directly (hint and submit share one rule)",
        directories: ["ios/DayDo"],
        pattern: #"\bQuickAddParser\.parse\("#,
        allow: [],
        bad: ["let p = QuickAddParser.parse(text, today: today)"]
    ),
    Guard(
        name: "no unconditional .numberPad; on iPad it is a floating popover that covers buttons and eats the first tap",
        directories: ["ios/DayDo"],
        pattern: #"\.keyboardType\(\s*\.numberPad\b"#,
        allow: [],
        bad: [".keyboardType(.numberPad)"]
    ),
    Guard(
        name: "next Monday is computed only by LocalDay.nextMonday",
        directories: ["DayDoCore/Sources", "ios/DayDo"],
        pattern: #"\(8 - (\w+\.)?weekday\)"#,
        allow: ["DayDoCore/Sources/DayDoCore/Support/LocalDay.swift"],
        bad: ["t.adding(days: (8 - t.weekday) % 7)"]
    ),
    Guard(
        name: "no startOfDay( ; wall-clock times come from time zone date components (DST-safe)",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"\bstartOfDay\("#,
        allow: [],
        bad: ["let d = calendar.startOfDay(for: date)"]
    ),
    Guard(
        name: "no disclaimer literals in the app target",
        directories: ["ios/DayDo"],
        pattern: #"尚未開放|僅存於這台裝置"#,
        allow: [],
        bad: [#"Text("尚未開放")"#, #"Text("僅存於這台裝置")"#]
    ),
    Guard(
        name: "animation curves are centralized in ios/DayDo/Components/Motion.swift",
        directories: ["ios/DayDo"],
        pattern: #"(?:\bAnimation)?\.(spring|snappy|bouncy|smooth|easeOut|easeIn|easeInOut|linear|timingCurve|interpolatingSpring|interactiveSpring)\b|\bwithAnimation\s*\{|\bAnimation\.default\b|(?:withAnimation|\.animation)\s*\(\s*\.default\b"#,
        allow: ["ios/DayDo/Components/Motion.swift"],
        bad: [
            "withAnimation(.snappy) {",
            ".animation(.spring(response: 0.3, dampingFraction: 0.8), value: x)",
            ".easeOut(duration: 0.15)",
            "withAnimation(.smooth)",
            "withAnimation(.bouncy) {",
            "withAnimation(.easeIn(duration: 0.2)) {",
            "withAnimation(.easeInOut(duration: 0.2)) {",
            "withAnimation(.linear(duration: 0.2)) {",
            "withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.3)) {",
            "withAnimation(.interpolatingSpring(stiffness: 170, damping: 15)) {",
            "withAnimation(Animation.spring(response: 0.3, dampingFraction: 0.8)) {",
            "withAnimation(Animation.default) {",
            "withAnimation { open = true }",
            "withAnimation(.interactiveSpring()) {",
            ".animation(.default, value: x)",
            "withAnimation(.default) {",
        ]
    ),
    Guard(
        name: "hard-coded colors in screens/components are centralized in ios/DayDo/Theme/Theme.swift",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        // Hex string literals are covered by the stricter no-allowlist guard below; this one covers hex from variables.
        pattern: #"\bColor\(\s*hex:\s*(?!\s*")|\bColor\.(white|black)\b|(?<![A-Za-z0-9_])\.(white|black)\b"#,
        allow: [
            // List color picker swatch circles (Palette.listColors).
            "ios/DayDo/Screens/Lists/EditListSheet.swift",
            // Member avatar color picker swatches (Member.avatarColors).
            "ios/DayDo/Screens/Account/MeProfileSheet.swift",
            // Accent color picker swatches (Palette.accentOptions).
            "ios/DayDo/Screens/Settings/AppearanceSettingsView.swift",
            // Sign in with Apple button style (.black in light mode, .white in dark mode).
            "ios/DayDo/Screens/Account/SignInView.swift",
            // White drag handle capsule inside accent-bordered TimeBlockEditor handles.
            "ios/DayDo/Screens/Tasks/TimeBlockEditor.swift",
        ],
        bad: [
            "Color(hex: project.color)",
            "Color.white.opacity(0.08)",
            "Color.black.opacity(0.45)",
            ".foregroundStyle(.white)",
            ".shadow(color: .black.opacity(0.35), radius: 10)",
        ]
    ),
    Guard(
        name: "appearance is applied only through AppearanceApplier (window overrideUserInterfaceStyle)",
        directories: ["ios/DayDo", "ios/DayDoWidgets"],
        // .preferredColorScheme(nil) leaves already-presented sheets in the old scheme
        // when switching back to 跟隨系統.
        pattern: #"\.preferredColorScheme\("#,
        allow: [],
        bad: [
            ".preferredColorScheme(.dark)",
            ".preferredColorScheme(model.appearance.colorScheme)",
        ]
    ),
    // Guards against reintroducing the old membership-count member filter (`m.count <= 1`)
    // that treated shared-list membership as visibility instead of task ownership.
    Guard(
        name: "no membership-count member filter",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"SELECT projectId, memberId FROM projectMember WHERE deletedAt IS NULL["']|if\s+[A-Za-z_][A-Za-z0-9_]*\.count\s*<=\s*1\s*\{\s*return\s+mid\s*==\s*meId\s*\}"#,
        allow: [],
        bad: [
            #"let rows = try Row.fetchAll(db, sql: "SELECT projectId, memberId FROM projectMember WHERE deletedAt IS NULL")"#,
            "if m.count <= 1 { return mid == meId }",
        ]
    ),
    // Guards that task ownership (assignee ?? list owner from projectMember role='owner' ?? ownerId ?? me)
    // is implemented in a single place (LocalDayDoAPI) and not duplicated in another module or UI screen.
    Guard(
        name: "task ownership rule lives solely in LocalDayDoAPI",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"\btaskOwnerId\s*\(|\btaskOwnerIds\s*\(|\bfilterTasks\([^)]*ownedBy:|role\s*=\s*'owner'"#,
        allow: ["DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift"],
        bad: [
            "Self.taskOwnerId(assigneeId: t.assigneeId, projectId: t.projectId, projectOwners: projectOwners, meId: meId)",
            "try taskOwnerIds(recs, in: db)",
            "filterTasks(recs, ownedBy: mid, ownerIds: ownerIds)",
            #"sql: "SELECT projectId, memberId FROM projectMember WHERE deletedAt IS NULL AND role = 'owner'""#,
        ]
    ),
    // Guards that member filter UI and effective-filter logic use AppModel.filterMembers
    // (or MemberFilter) rather than raw model.members / members.count > 1.
    Guard(
        name: "per-frame drag offsets live in a small observed object, not a screen's @State (CalendarScreen re-rendered every frame of a month swipe)",
        directories: ["ios/DayDo/Screens"],
        pattern: #"@State\s+(private\s+)?var\s+\w*[dD]rag\w*\s*:\s*CGFloat"#,
        allow: [
            // Light views: the drawer overlay and the root edge-drag handle.
            "ios/DayDo/Screens/Drawer/DrawerView.swift",
            "ios/DayDo/Screens/Root/RootView.swift",
        ],
        bad: [
            "@State private var hDragOffset: CGFloat = 0",
        ]
    ),
    Guard(
        name: "member filter chips use filterMembers, never raw members",
        directories: ["ios/DayDo"],
        pattern: #"MemberFilterChips\s*\(\s*members:\s*(?:\w+\.)?members\b|\bmembers\.count\s*>\s*1|selection:\s*\$(?:model\.allMemberFilter|memberFilter)\b"#,
        allow: [],
        bad: [
            "MemberFilterChips(members: model.filterMembers, selection: $model.allMemberFilter)",
            "MemberFilterChips(members: model.filterMembers, selection: $memberFilter)",
            "MemberFilterChips(members: model.members, selection: $model.allMemberFilter)",
            "MemberFilterChips(members: members, selection: $memberFilter)",
            "if model.members.count > 1 {",
        ]
    ),
    Guard(
        name: "screens duplicate lists through AppModel.duplicateProject (in-progress guard)",
        directories: ["ios/DayDo/Screens"],
        pattern: #"(?:\$0|api)\.duplicateProject\s*\("#,
        allow: [],
        bad: [
            "await model.perform { try await $0.duplicateProject(id: id) }",
            "try await model.api.duplicateProject(id: id)",
        ]
    ),
    Guard(
        name: "timed draft zone-stamping uses DateDraft.stampTimeZoneIfFloating",
        directories: ["ios/DayDo"],
        pattern: #"\.timeZone\s*=\s*TimeZone\.current"#,
        allow: [],
        bad: [
            "draft.timeZone = TimeZone.current.identifier",
            "if draft.timeZone == nil { draft.timeZone = TimeZone.current.identifier }",
        ]
    ),
    Guard(
        name: "updateTask ignores schedules equal to the localized stored schedule",
        directories: ["DayDoCore/Sources/DayDoCore/API"],
        pattern: #"case\s+let\s+\.set\(\s*(\w+)\s*\)\s*:\s*t\.schedule\s*=\s*\1\b|case\s+\.set\(\s*let\s+(\w+)\s*\)\s*:\s*t\.schedule\s*=\s*\2\b"#,
        allow: [],
        bad: [
            "case let .set(s): t.schedule = s",
            "case .set(let s):\n    t.schedule = s",
        ]
    ),
    Guard(
        name: "start-of-week arithmetic uses LocalDay.startOfWeek",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"adding\(days:\s*-[^)]*\.weekday\)"#,
        allow: ["DayDoCore/Sources/DayDoCore/Support/LocalDay.swift"],
        bad: [
            "let start = first.adding(days: -first.weekday)",
            "let start = sel.adding(days: -sel.weekday)",
        ]
    ),
    Guard(
        name: "column lane packing lives solely in Domain/Grouping.swift",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"lanes\[lane\]"#,
        allow: ["DayDoCore/Sources/DayDoCore/Domain/Grouping.swift"],
        bad: [
            "while lane < lanes.count, lanes[lane].contains(where: { $0.overlaps(range) }) { lane += 1 }",
            "lanes[lane].append(a...b)",
        ]
    ),
    Guard(
        name: "calendar day-span loops live in DayDoCore CalendarProjection, not CalendarScreen",
        directories: ["ios/DayDo/Screens"],
        pattern: #"while\s+\w+\s*<=\s*end\b"#,
        allow: [],
        bad: [
            "while d <= end {",
            "while day <= end {",
        ]
    ),
    Guard(
        name: "time-block editor drag snap and clamp live in DayDoCore TimeGridDrag, not TimeBlockEditor",
        directories: ["ios/DayDo/Screens"],
        pattern: #"\.rounded\(\)\)\s*\*|min\(1440"#,
        allow: [],
        bad: [
            "let dm = Int((drag.translation.height / Self.pxPerMinute / 5).rounded()) * 5",
            "let ns = max(0, min(1440 - 5, s0 + dm))",
        ]
    ),
    Guard(
        name: "time-block editor lane layout uses DayDoCore DayLayout.blocks, not a local lane layout",
        directories: ["ios/DayDo/Screens"],
        pattern: #"\bstruct\s+Laid\b|\blane\s*==\s*0\b"#,
        allow: [],
        bad: [
            "struct Laid { var task: TodoTask; var start: Int; var end: Int; var lane: Int }",
            "let lane = out.contains { $0.lane == 0 && $0.start < end && $0.end > start } ? 1 : 0",
        ]
    ),
    Guard(
        name: "resident-tab loader bookkeeping lives in ios/DayDo/App/ResidentQuery.swift, not Screens",
        directories: ["ios/DayDo/Screens"],
        pattern: #"@State\s+(?:private\s+)?var\s+loaded(?:Reload|Query|Key|Scope)\b|!=\s*loaded(?:Reload|Key)\b"#,
        allow: [],
        bad: [
            "@State private var loadedReload: TaskReload?",
            "@State private var loadedQuery: CalQueryKey?",
            "@State private var loadedKey: SearchKey?",
            "@State private var loadedScope: TaskScope?",
            "guard let reload = activeReload, reload != loadedReload else { return }",
            "guard let key = activeSearchKey, key != loadedKey else { return }",
        ]
    ),
    Guard(
        name: "section classification uses TaskSection.Kind, not raw section-id string comparisons",
        directories: ["ios/DayDo"],
        pattern: #"(?:==|!=)\s*"(?:overdue|today|tomorrow|later|nodate|completed|trash)"|\bhasPrefix\(\s*"day:"\s*\)|\bcase\s+[^:\n]*"(?:overdue|today|tomorrow|later|nodate|completed|trash)""#,
        allow: [],
        bad: [
            #"visibleSections.first(where: { $0.id == "overdue" })"#,
            #"$0.id != "completed""#,
            #"$0.id != "trash""#,
            #"if sectionId == "tomorrow" { return model.today.adding(days: 1) }"#,
            #"if sectionId.hasPrefix("day:") { return LocalDay(String(sectionId.dropFirst(4))) }"#,
            #"case "overdue": Palette.overdue"#,
            #"case "completed", "trash": Palette.textSecondary"#,
        ]
    ),
    Guard(
        name: "screens and components read the current time through DayDoCore Clock (AppModel.now / today), not Date()",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"\bDate\(\)"#,
        allow: [],
        bad: [
            "let c = Calendar.current.dateComponents([.hour, .minute], from: Date())",
            "LocalDay(date: Date(), in: .current).year",
            "ISO8601DateFormatter().string(from: Date())",
        ]
    ),
    Guard(
        name: "screen platform branches use Platform.isMac, not #if targetEnvironment(macCatalyst)",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"targetEnvironment\s*\(\s*macCatalyst\s*\)"#,
        allow: [],
        bad: [
            "#if !targetEnvironment(macCatalyst)",
            "#if targetEnvironment(macCatalyst)",
        ]
    ),
    Guard(
        name: "layout branches on horizontalSizeClass and Mac on Platform.isMac, not userInterfaceIdiom (an iPad in narrow split view must get the phone layout)",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"userInterfaceIdiom"#,
        allow: [
            // Keyboard type follows the device, not the width: the iPad floating number pad hides the buttons.
            "ios/DayDo/Screens/Account/EmailCodeSheet.swift",
        ],
        bad: ["if UIDevice.current.userInterfaceIdiom == .pad {"]
    ),
    Guard(
        name: "Mac windows are always regular width, so `Platform.isMac || isRegular` is just `isRegular` (the calendar month view carried one with dead phone ternaries)",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"Platform\.isMac\s*\|\|\s*isRegular|isRegular\w*\s*\|\|\s*Platform\.isMac"#,
        allow: [],
        bad: ["if Platform.isMac || isRegular {", "isRegularWindow || Platform.isMac"]
    ),
    Guard(
        name: "Esc goes through SelectionShortcutBridge (skips active text input); .keyboardShortcut(.cancelAction) also steals Esc mid Zhuyin composition",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"\.keyboardShortcut\(\s*(KeyboardShortcut)?\.(cancelAction|escape)"#,
        allow: [
            // Unresolved risk, not a reason: Esc closes the Mac search panel while its field may be composing Zhuyin.
            "ios/DayDo/Screens/Root/MacRootView.swift",
            // Unresolved risk, not a reason: Esc on the Mac email-code step while a field may be composing.
            "ios/DayDo/Screens/Account/SignInView.swift",
        ],
        bad: [
            ".keyboardShortcut(.cancelAction)",
            ".keyboardShortcut(KeyboardShortcut.cancelAction)",
            ".keyboardShortcut(.escape)",
        ]
    ),
    Guard(
        name: "event bar fills come from Palette/WidgetPalette.eventBar*, never inline listColor(...).opacity(",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components", "ios/DayDoWidgets/Views"],
        pattern: #"(?:Widget)?Palette\.listColor\([^\n]*\.opacity\(|WidgetPalette\.tintedListText\("#,
        allow: [
            // WidgetTheme defines WidgetPalette.tintedListText and uses it for WidgetAccent.text.
            "ios/DayDoWidgets/Views/WidgetTheme.swift",
        ],
        bad: [
            "WidgetPalette.listColor(hex).opacity(0.22)",
            "WidgetPalette.listColor(event.projectColorHex).opacity(0.22)",
            "WidgetPalette.listColor(chip.projectColorHex).opacity(0.20)",
            "Palette.listColor(model.project(t.projectId)?.color).opacity(0.28)",
            "WidgetPalette.tintedListText(hex)",
        ]
    ),
    Guard(
        name: "widget bars go through .widgetBarFill (accented-aware); WidgetPalette.eventBarFill/eventBarStripe/listColor only inside WidgetTheme",
        directories: ["ios/DayDoWidgets/Views"],
        pattern: #"WidgetPalette\.(?:eventBarFill|eventBarStripe|listColor)\("#,
        allow: ["ios/DayDoWidgets/Views/WidgetTheme.swift"],
        bad: [
            ".fill(WidgetPalette.eventBarFill(hex, completed: done))",
            ".fill(WidgetPalette.eventBarStripe(hex, completed: done))",
            ".fill(WidgetPalette.listColor(next.projectColorHex))",
        ]
    ),
    Guard(
        name: "small widget month grid uses WidgetCalendarData.miniWeeks (one rule for week grouping, in-month and event dots)",
        directories: ["ios/DayDoWidgets"],
        pattern: #"\bdaysWithEvents\.contains\(|stride\(from: 0, to: data\.miniDays\.count"#,
        allow: [],
        bad: [
            "let hasEvent = inMonth && data.daysWithEvents.contains(day)",
            "let weeks = stride(from: 0, to: data.miniDays.count, by: 7).map { idx in",
        ]
    ),
    Guard(
        name: "app and widget text on the accent fill comes from DayDoCore AccentColors.onAccentHex",
        directories: ["ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"pow\(\(c \+ 0\.055\) / 1\.055"#,
        allow: [],
        bad: [
            "let lin = { (c: Double) in c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }",
        ]
    ),
    Guard(
        name: "the 「全部延到今天」 condition lives solely in AppModel.canPostponeOverdue",
        directories: ["ios/DayDo/Screens"],
        pattern: #"\beditableTaskIds\(in:|\.overdue\s*,\s*!isViewerScope"#,
        allow: [],
        bad: [
            "!model.editableTaskIds(in: section.tasks).isEmpty {",
            "if section.kind == .overdue,\n   !isViewerScope,",
        ]
    ),
    Guard(
        name: "event-bar RGB contrast math lives solely in DayDoCore EventBarColors",
        directories: ["ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"\b(?:mixedForContrast|relativeLuminance)\s*\("#,
        allow: [],
        bad: [
            "private static func mixedForContrast(base: (Double, Double, Double))",
            "private static func relativeLuminance(_ rgb: (Double, Double, Double))",
        ]
    ),
    Guard(
        name: "the empty-detail placeholder stays deleted; Mac's empty detail column shows the today timeline",
        directories: ["ios/DayDo"],
        pattern: #"\bTaskDetailEmptyState\b"#,
        allow: [],
        bad: ["TaskDetailEmptyState()"]
    ),
    Guard(
        name: "MacTodayTimeline is mounted only by MacTaskColumns; the iPad shell and shared screens never reference it",
        directories: ["ios/DayDo"],
        pattern: #"\bMacTodayTimeline\s*\("#,
        allow: ["ios/DayDo/Screens/Root/MacTaskColumns.swift"],
        bad: ["MacTodayTimeline()"]
    ),
    Guard(
        name: "font sizes in screens/components use the 8-step type scale (30/22/17/15/14/13/12/11) or a named constant; see ios/DESIGN.md",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"(?:\.txt\(|\.font\(\s*\.system\(\s*size:)[^,)\n]*?(?<![\w.])(?!(?:30|22|17|15|14|13|12|11)(?![\d.]))\d"#,
        allow: [],
        bad: [
            ".txt(16, .semibold)",
            ".txt(isRegular ? 16 : 15)",
            ".font(.system(size: 9, weight: .bold))",
        ]
    ),
    Guard(
        name: "corner radii in screens/components are 4/6/8/12/16/28 or a named constant; see ios/DESIGN.md",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: #"(?:\bcornerRadius:|\.card\()[^,)\n]*?(?<![\w.])(?<!/\s?)(?!(?:4|6|8|12|16|28)(?![\d.]))\d"#,
        allow: [],
        bad: [
            "RoundedRectangle(cornerRadius: 10, style: .continuous)",
            ".card(18, color: Palette.raised)",
        ]
    ),
    Guard(
        name: "hex color literals live in Palette (ios/DayDo/Theme/Theme.swift), never in screens/components",
        directories: ["ios/DayDo/Screens", "ios/DayDo/Components"],
        pattern: ##"\bColor\(\s*hex:\s*"#"##,
        allow: [],
        bad: [##"Color(hex: "#F7B500")"##]
    ),
    Guard(
        name: "DragGesture in screens specifies an explicit stable coordinateSpace (default .local fights .offset on slide-in panels)",
        directories: ["ios/DayDo/Screens"],
        pattern: #"\bDragGesture\s*\((?![^)]*coordinateSpace:)[^)]*\)"#,
        allow: [
            // Existing iPhone drawer overlay; do not add new local-space drag gestures.
            "ios/DayDo/Screens/Drawer/DrawerView.swift",
        ],
        bad: [
            "DragGesture(minimumDistance: 24)",
            "DragGesture()",
        ]
    ),
    Guard(
        name: "local notification trigger scheduling lives solely in DayDoCore ReminderNotificationSync",
        directories: ["DayDoCore/Sources", "ios/DayDo", "ios/DayDoWidgets"],
        pattern: #"\bUNCalendarNotificationTrigger\s*\("#,
        allow: ["DayDoCore/Sources/DayDoCore/Domain/ReminderNotificationSync.swift"],
        bad: [
            "let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)",
        ]
    ),
]

@Suite struct ArchitectureTests {
    @Test(arguments: guards.map(\.name))
    func guardHolds(name: String) throws {
        let g = try #require(guards.first { $0.name == name })
        let regex = try NSRegularExpression(pattern: g.pattern, options: [.anchorsMatchLines])
        for sample in g.bad {
            #expect(matches(regex, sample), "guard is hollow: regex misses bad sample \(sample)")
        }
        let files = swiftFiles(in: g.directories)
        #expect(!files.isEmpty, "scanned no files; directories moved?")
        var hits: [String] = []
        for rel in files where matches(regex, try codeLines(rel)) {
            hits.append(rel)
        }
        #expect(hits == g.allow.sorted(), "\(g.name)")
    }

    @Test func macWorkspaceGeometryHasOneSourceOfTruth() throws {
        let tasks = try codeLines("ios/DayDo/Screens/Root/MacTaskColumns.swift")
        let calendar = try codeLines("ios/DayDo/Screens/Calendar/CalendarScreen.swift")
        let root = try codeLines("ios/DayDo/Screens/Root/MacRootView.swift")
        let sidebar = try codeLines("ios/DayDo/Screens/Calendar/CalendarMacSidebar.swift")
        let layout = try codeLines("ios/DayDo/Screens/Root/MacWorkspaceLayout.swift")
        let datePanel = try codeLines("ios/DayDo/Screens/Tasks/DatePanel.swift")
        let tasksCheck: (String) -> Bool = {
            $0.contains("MacWorkspaceLayout.taskDetailRange(availableWidth:") &&
            $0.contains("MacWorkspaceLayout.detailPreferenceKey") &&
            $0.contains("MacWorkspaceLayout.taskDivider")
        }
        let calendarCheck: (String) -> Bool = {
            $0.contains("MacWorkspaceLayout.calendarSidebarVisible(") &&
            $0.contains("MacWorkspaceLayout.calendarColumns(") &&
            $0.contains("MacWorkspaceLayout.detailPreferenceKey")
        }
        let rootCheck: (String) -> Bool = {
            $0.contains("MacWorkspaceLayout.isWide(workspaceWidth:") &&
            $0.contains("MacWorkspaceLayout.searchPanel(in:") &&
            $0.contains("MacWorkspaceLayout.defaultTaskSidebarVisibility(")
        }
        #expect(tasksCheck(tasks))
        #expect(calendarCheck(calendar))
        let sidebarToggleCheck: (String) -> Bool = {
            $0.range(of: #"showMacSidebar = true\s+if !macSidebarVisible \{\s+showArrangePanel = false\s+model\.closeCalendarDetailForAdjacentPanel\(\)"#, options: .regularExpression) != nil
        }
        #expect(sidebarToggleCheck(calendar), "Reveal the calendar sidebar in one click when the geometry permits it")
        #expect(!sidebarToggleCheck("if !macSidebarVisible && showMacSidebar { showArrangePanel = false } else { showMacSidebar.toggle() }"))
        #expect(rootCheck(root))
        #expect(sidebar.contains("MacWorkspaceLayout.calendarSidebarWidth"))
        #expect(layout.contains("private static func paneRange("))
        let dateHeaderCheck: (String) -> Bool = {
            $0.contains(".frame(width: Platform.isMac ? 32 : 44, height: Platform.isMac ? 32 : 44)") &&
            $0.contains(".padding(.horizontal, Platform.isMac ? 6 : 18)") &&
            $0.contains(".frame(height: Platform.isMac ? 28 : 36)")
        }
        #expect(dateHeaderCheck(datePanel), "Mac date header must fit the narrow editor without shrinking touch controls")
        #expect(!dateHeaderCheck(datePanel.replacingOccurrences(of: "Platform.isMac ? 6 : 18", with: "18")))
        #expect(!tasksCheck(tasks.replacingOccurrences(of: "MacWorkspaceLayout.taskDetailRange(availableWidth:", with: "oldColumnRange(")))
        #expect(!calendarCheck(calendar.replacingOccurrences(of: "MacWorkspaceLayout.calendarColumns(", with: "oldCalendarWidths(")))
        #expect(!rootCheck(root.replacingOccurrences(of: "MacWorkspaceLayout.searchPanel(in:", with: "fixedSearchPanel(")))
    }

    /// Guards that even inside LocalDayDoAPI there is only one call site computing task ownership
    /// (`taskOwnerIds(_:in:)` -> `taskOwnerId(...)`), shared by `TodoTask.ownerId` (`tasks(_:_:)`),
    /// calendar (`listTasks(TaskQuery)`), and 「全部」 (`listSections(.smart(.all), ...)`).
    @Test func singleTaskOwnershipRuleCallSite() throws {
        let code = try codeLines("DayDoCore/Sources/DayDoCore/API/LocalDayDoAPI.swift")
        let filterCalls = code.components(separatedBy: "filterTasks(").count - 1
        let ownerIdsCalls = code.components(separatedBy: "taskOwnerIds(").count - 1
        let ownerCalls = code.components(separatedBy: "taskOwnerId(").count - 1
        #expect(filterCalls == 2, "Expected 1 definition + 1 call site in fetchActive for filterTasks(, found \(filterCalls)")
        #expect(ownerIdsCalls == 3, "Expected 1 definition + 2 call sites (fetchActive & tasks) for taskOwnerIds(, found \(ownerIdsCalls)")
        #expect(ownerCalls == 2, "Expected 1 definition + 1 call site in taskOwnerIds for taskOwnerId(, found \(ownerCalls)")
        #expect(code.contains("TaskQuery(memberId: memberId)"), "Expected listSections(.smart(.all)) to delegate to fetchActive via TaskQuery(memberId:)")
    }

    /// RootView picks one shell per platform; the iPad shell files are iPad-only, so a
    /// `Platform.isMac` there is dead code or a Mac block in the wrong file (the Mac
    /// shell once lived inside RegularSplitView with iPad-only dead ternaries).
    /// Also guards that iPad tab navigation stays in PadIconRail and never returns to DrawerView.
    @Test func regularSplitViewHasNoMacBranches() throws {
        let noMacCheck: (String) -> Bool = { !$0.contains("Platform.isMac") }
        #expect(!noMacCheck("if Platform.isMac { EmptyView() }"), "negative example passed: iPad shell must reject Platform.isMac")
        for rel in [
            "ios/DayDo/Screens/Root/RegularSplitView.swift",
            "ios/DayDo/Screens/Root/PadIconRail.swift",
            "ios/DayDo/Screens/Root/PadTaskColumns.swift",
            "ios/DayDo/Screens/Root/PadSearchColumns.swift",
            "ios/DayDo/Screens/Root/PadDetailPanel.swift",
        ] {
            let code = try codeLines(rel)
            #expect(!code.isEmpty, "\(rel) moved or empty; re-point this guard")
            #expect(noMacCheck(code), "\(rel) is iPad-only; Mac layout belongs in MacRootView")
        }
        let regular = try codeLines("ios/DayDo/Screens/Root/RegularSplitView.swift")
        #expect(regular.contains("struct RegularSplitView"), "RegularSplitView moved; re-point this guard")
        #expect(!regular.contains("MacWorkspaceLayout"), "Mac-only geometry belongs in MacWorkspaceLayout, not RegularSplitView")
        let macRoot = try codeLines("ios/DayDo/Screens/Root/MacRootView.swift")
        #expect(macRoot.contains("MacWorkspaceLayout.defaultTaskSidebarVisibility("), "MacRootView must delegate default sidebar visibility")
        #expect(!macRoot.contains(".doubleColumn"), "Mac tasks split has no unreachable .doubleColumn branch")
        let drawer = try codeLines("ios/DayDo/Screens/Drawer/DrawerView.swift")
        #expect(drawer.contains("struct DrawerView"), "DrawerView moved; re-point this guard")
        #expect(!drawer.contains("sidebar.calendar"), "iPad tab navigation lives in PadIconRail, not DrawerView")
        #expect(!drawer.contains("func tabRow("), "Old iPad drawer tabRow helper must stay removed")
        let root = try codeLines("ios/DayDo/Screens/Root/RootView.swift")
        #expect(root.contains("MacRootView("), "RootView must route Mac to MacRootView")
    }

    @Test func ipadModalWorkspaceAndPanelSwipeStayCentralized() throws {
        let hostFile = "ios/DayDo/Screens/Root/PadDetailPanel.swift"
        let task = "ios/DayDo/Screens/Root/PadTaskColumns.swift"
        let search = "ios/DayDo/Screens/Root/PadSearchColumns.swift"
        let calendar = "ios/DayDo/Screens/Calendar/CalendarScreen.swift"
        let arrange = "ios/DayDo/Screens/Calendar/CalendarArrangePanel.swift"
        let host = try codeLines(hostFile)

        let workspaceCheck: (String) -> Bool = {
            $0.contains("struct PadModalWorkspace")
                && $0.contains(".enclosingNavigationAccessibilityHidden(isObscured)")
                && $0.contains(".allowsHitTesting(!isObscured)")
                && $0.components(separatedBy: ".accessibilityElement(children: isObscured ? .ignore : .contain)").count - 1 == 2
                && $0.components(separatedBy: ".accessibilityHidden(true, isEnabled: isObscured)").count - 1 == 2
        }
        #expect(workspaceCheck(host))
        #expect(!workspaceCheck(host.replacingOccurrences(
            of: ".accessibilityHidden(true, isEnabled: isObscured)",
            with: ".accessibilityHidden(isObscured)"
        )), "A visible workspace must not force previously hidden children back into accessibility")
        for token in [
            ".enclosingNavigationAccessibilityHidden(isObscured)",
            ".allowsHitTesting(!isObscured)",
            ".accessibilityElement(children: isObscured ? .ignore : .contain)",
            ".accessibilityHidden(true, isEnabled: isObscured)",
        ] {
            #expect(!workspaceCheck(host.replacingOccurrences(of: token, with: "")), "Removing the inner/outer isolation rule must fail: \(token)")
        }

        let swipeCheck: (String) -> Bool = {
            $0.contains("struct PadPanelSwipeDismiss")
                && $0.contains("DragGesture(minimumDistance: 24, coordinateSpace: .global)")
                && $0.contains(".simultaneousGesture(swipeGesture, isEnabled: enabled)")
                && $0.contains("guard canDismiss() else { return }")
                && $0.contains("enabled: canDismiss()")
                && $0.contains("if !enabled { resetDrag() }")
                && $0.contains("drag.cancelIfTracking()")
                && $0.contains("drag.reset()")
        }
        #expect(swipeCheck(host))
        for token in [
            "DragGesture(minimumDistance: 24, coordinateSpace: .global)",
            ".simultaneousGesture(swipeGesture, isEnabled: enabled)",
            "guard canDismiss() else { return }",
            "enabled: canDismiss()",
            "if !enabled { resetDrag() }",
            "drag.cancelIfTracking()",
            "drag.reset()",
        ] {
            #expect(!swipeCheck(host.replacingOccurrences(of: token, with: "")), "Removing a shared gesture mechanic must fail: \(token)")
        }

        let adapterCheck: (String, String, String?) -> Bool = { code, call, swipe in
            code.contains(call)
                && !code.contains(".enclosingNavigationAccessibilityHidden(")
                && !code.contains("DragGesture(minimumDistance: 24")
                && (swipe.map { code.contains($0) } ?? true)
        }
        let adapters: [(String, String, String?)] = [
            (task, "PadModalWorkspace(isObscured: hasOverlay)", ".padPanelSwipeDismiss("),
            (search, "PadModalWorkspace(isObscured: hasDetail, path: $path)", nil),
            (calendar, "PadModalWorkspace(isObscured: padHasDetail)", nil),
            (arrange, ".padPanelSwipeDismiss(", "canDismiss: { !Platform.isMac }"),
        ]
        for (file, call, swipe) in adapters {
            let code = try codeLines(file)
            #expect(adapterCheck(code, call, swipe), "Use shared modal/gesture seam: \(file)")
            #expect(!adapterCheck(code.replacingOccurrences(of: call, with: ""), call, swipe))
            #expect(!adapterCheck(code + "\n.enclosingNavigationAccessibilityHidden(true)", call, swipe))
            #expect(!adapterCheck(code + "\nDragGesture(minimumDistance: 24)", call, swipe))
        }
    }

    /// Guards that iPad task detail stays a single shared slide-in overlay (`PadDetailPanel`)
    /// that does not reserve width from the list/calendar/search underneath, while Mac's
    /// `MacTaskColumns` stays an untouched side-by-side column layout:
    /// - `PadTaskColumns` mounts `PadDetailPanel(taskId: model.inlineTaskId)` (never `selectedTaskId`),
    ///   never reserves trailing width, and hides its left slide-in sidebar by default (`sidebarOpen = false`).
    /// - `MacTaskColumns` mounts its inline editor from `model.inlineTaskId` only and never uses `PadDetailPanel`.
    /// - Old fixed-column iPad layout helpers (`PadInlineDetailLayout`, `PadTasksLayout`, `InlineDetailPane`) stay deleted.
    /// - `AppModel.setInlineTaskDetailSupported` is driven solely by `RootView`, and views do not
    ///   carry a parallel `inlineTaskDetailAvailable` environment key.
    @Test func padTaskDetailPresentationStaysSingleSourceOfTruth() throws {
        struct Rule {
            var file: String
            var check: (String) -> Bool
            var bad: String
            var message: String
        }

        let rules = [
            Rule(
                file: "ios/DayDo/Screens/Root/PadTaskColumns.swift",
                check: {
                    $0.contains("PadDetailPanel(taskId: model.inlineTaskId)")
                        && !$0.contains("PadDetailPanel(taskId: model.selectedTaskId)")
                        && !$0.contains(".padding(.trailing")
                        && !$0.contains("reservedTrailingWidth")
                        && !$0.contains("showDockedSidebar")
                        && $0.contains("@State private var sidebarOpen = false")
                        && $0.contains("PadModalWorkspace(isObscured: hasOverlay)")
                        && $0.contains(".padPanelSwipeDismiss(")
                        && $0.contains("canDismiss: { !rowDragging }")
                },
                bad: """
                @State private var sidebarOpen = true
                NavigationStack { TaskListScreen(scope: model.scope) }.padding(.trailing, 420)
                PadDetailPanel(taskId: model.selectedTaskId) { _ in }
                DragGesture(minimumDistance: 24)
                """,
                message: "PadTaskColumns must overlay PadDetailPanel from model.inlineTaskId without reserving list width, keep sidebar hidden by default, use global drag coordinates, and isolate background accessibility"
            ),
            Rule(
                file: "ios/DayDo/Screens/Root/PadTaskColumns.swift",
                check: {
                    $0.components(separatedBy: "model.closeInlineDetail(.tasks, showing: taskId)").count - 1 == 1
                        && !$0.contains("model.selectedTaskId = nil")
                },
                bad: "onChange(of: width) { model.selectedTaskId = nil }",
                message: "PadTaskColumns may only clear selectedTaskId through closeInlineDetail, never on width changes"
            ),
            Rule(
                file: "ios/DayDo/Screens/Root/PadDetailPanel.swift",
                check: {
                    $0.contains("struct PadDetailPanel")
                        && $0.contains("PadPanelLayout.detailWidth(for:")
                        && $0.contains("PadPanelLayout.allowsDetailSwipeDismiss(")
                        && $0.contains("focusedTaskId: model.inlineDetailFocusedTaskId")
                        && $0.contains("subpageTaskId: model.inlineDetailSubpageTaskId")
                        && $0.contains(".padPanelSwipeDismiss(")
                        && $0.contains("Motion.drawer(reduceMotion)")
                        && $0.contains("reduceMotion ? .opacity : .move(edge: .trailing)")
                        && !$0.contains("Platform.isMac")
                },
                bad: """
                struct PadDetailPanel {
                    var body: some View {
                        EmptyView().gesture(DragGesture(minimumDistance: 24))
                    }
                }
                """,
                message: "PadDetailPanel must disable swipe-dismiss before recognition during text focus/subpages, use global drag coordinates, flush active text saves on dismiss, and stay iPad-only"
            ),
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
                check: {
                    $0.contains("PadModalWorkspace(isObscured: padHasDetail)")
                },
                bad: """
                .allowsHitTesting(!padHasDetail)
                .accessibilityHidden(padHasDetail)
                """,
                message: "CalendarScreen regularBody must use the shared iPad modal workspace to isolate the background when PadDetailPanel is open"
            ),
            Rule(
                file: "ios/DayDo/Screens/Root/MacTaskColumns.swift",
                check: {
                    $0.contains("HStack(spacing: 0)")
                        && $0.contains("if let taskId = model.inlineTaskId")
                        && $0.contains("TaskDetailContent(")
                        && $0.contains("MacTodayTimeline()")
                        && !$0.contains("PadDetailPanel")
                        && !$0.contains("PadPanelLayout")
                },
                bad: "HStack(spacing: 0) { PadDetailPanel(taskId: model.inlineTaskId) { _ in } }",
                message: "MacTaskColumns must remain untouched by the iPad PadDetailPanel overlay"
            ),
        ]
        for rule in rules {
            let code = try codeLines(rule.file)
            #expect(rule.check(code), "\(rule.file): \(rule.message)")
            #expect(!rule.check(rule.bad), "negative example passed: \(rule.message)")
        }

        let iosFiles = swiftFiles(in: ["ios/DayDo"])
        var setSupportFiles: [String] = []
        var envKeyFiles: [String] = []
        var obsoleteColumnFiles: [String] = []
        for rel in iosFiles {
            let code = try codeLines(rel)
            if code.contains("setInlineTaskDetailSupported(") {
                setSupportFiles.append(rel)
            }
            if code.contains("inlineTaskDetailAvailable") {
                envKeyFiles.append(rel)
            }
            if code.contains("CalendarInspectorLayout")
                || code.contains("PadInlineDetailLayout")
                || code.contains("PadTasksLayout")
                || code.contains("InlineDetailPane") {
                obsoleteColumnFiles.append(rel)
            }
        }
        #expect(
            setSupportFiles.sorted() == [
                "ios/DayDo/App/AppModel.swift",
                "ios/DayDo/Screens/Root/RootView.swift",
            ],
            "Only RootView may sync AppModel.setInlineTaskDetailSupported; found: \(setSupportFiles)"
        )
        #expect(
            envKeyFiles.isEmpty,
            "Presentation decision lives in AppModel/RootView, not an inlineTaskDetailAvailable environment key: \(envKeyFiles)"
        )
        #expect(
            obsoleteColumnFiles.isEmpty,
            "Obsolete iPad fixed-column detail types must stay removed: \(obsoleteColumnFiles)"
        )
    }

    /// Guards that TaskDetailContent serializes overlapping text saves through
    /// `TaskTextSaveCoordinator` so edits made while an async save is in flight
    /// are not dropped when closing or switching tasks.
    @Test func taskDetailTextSaveSerializesInFlightEdits() throws {
        let detail = try codeLines("ios/DayDo/Screens/Tasks/TaskDetailSheet.swift")
        #expect(detail.contains("final class TaskTextSaveCoordinator"), "TaskTextSaveCoordinator missing or renamed")
        let saveBody = try functionBody(named: "saveText", in: detail)
        #expect(saveBody.contains("textSaver.requestSave("), "TaskDetailContent.saveText must delegate to TaskTextSaveCoordinator")
        #expect(!saveBody.contains("!isSavingText"), "saveText must not early-return on !isSavingText while a save is in flight")
    }

    @Test func taskDetailPresentationMutationsAreCentralized() throws {
        let model = try codeLines("ios/DayDo/App/AppModel.swift")
        let selectionFields = ["selectedTaskId", "calendarInspectorTaskId", "searchInspectorTaskId"]
        let protectedFields = selectionFields + [
            "detailTaskId", "selectedTaskRow", "visibleTaskRows", "selectionScrollTrigger",
            "inlineDetailFocusedTaskId", "inlineDetailSubpageTaskId", "detailFocusTrigger", "pendingDetailTaskId",
        ]
        let hasPrivateSetter: (String, String) -> Bool = { source, field in
            source.contains("private(set) var \(field):") || source.contains("private(set) var \(field) =")
        }
        for field in protectedFields {
            #expect(hasPrivateSetter(model, field), "\(field) must be read-only outside AppModel")
            #expect(!hasPrivateSetter("var \(field): String?", field), "negative example: \(field) is writable")
        }

        let transition = try functionBody(named: "setInlineDetail", in: model)
        let mountedOnlyReset: (String) -> Bool = {
            $0.contains("if TaskDetailPane(tab: mountedWorkspaceTab) == pane {\n            resetInlineDetailInteraction()")
        }
        #expect(mountedOnlyReset(transition), "Clearing remembered selections cannot unlock a mounted editor")
        #expect(!mountedOnlyReset(transition.replacingOccurrences(
            of: "if TaskDetailPane(tab: mountedWorkspaceTab) == pane",
            with: "if true"
        )))
        for name in ["setInlineDetailFocused", "setInlineDetailSubpage"] {
            let report = try functionBody(named: name, in: model)
            let validReport: (String) -> Bool = {
                $0.contains("guard mountedInlineDetailTaskId == taskId else { return }")
            }
            #expect(validReport(report), "Outgoing editor callbacks must not re-lock a different editor")
            #expect(!validReport(report.replacingOccurrences(
                of: "guard mountedInlineDetailTaskId == taskId else { return }", with: ""
            )))
        }
        for field in selectionFields {
            let pattern = try NSRegularExpression(pattern: #"\b"# + field + #"\s*=(?!=)"#)
            let writes: (String) -> Int = { source in
                pattern.numberOfMatches(in: source, range: NSRange(source.startIndex..., in: source))
            }
            #expect(writes(transition) == 1, "\(field) has one transition in setInlineDetail")
            #expect(writes(model) == writes(transition), "\(field) assignment bypasses setInlineDetail")
            let negative = model + "\nfunc bypass() { \(field) = nil }"
            #expect(writes(negative) != writes(transition), "negative example: \(field) may not be written outside transition")
        }
    }

    /// Guards that `AppModel.openTask` routes only to editors that are actually mounted
    /// and visible (`mountedWorkspaceTab`) and that `MacRootView` shares `AppModel.tabBehindSearch`
    /// instead of duplicating floating-search state.
    @Test func openTaskRoutesOnlyToMountedEditors() throws {
        let model = try codeLines("ios/DayDo/App/AppModel.swift")
        let openTaskBody = try functionBody(named: "openTask", in: model)
        #expect(openTaskBody.contains("mountedWorkspaceTab"), "openTask must route based on mountedWorkspaceTab, not leftover unmounted ids")
        #expect(!openTaskBody.contains("selectedTaskId != nil"), "openTask must not force-switch to Tasks from floating search when a leftover selectedTaskId exists")

        let macRoot = try codeLines("ios/DayDo/Screens/Root/MacRootView.swift")
        #expect(macRoot.contains("model.mountedWorkspaceTab"), "MacRootView must read model.mountedWorkspaceTab")
        #expect(macRoot.contains("model.tabBehindSearch"), "MacRootView must read model.tabBehindSearch")
        #expect(!macRoot.contains("@State private var behindSearch"), "MacRootView must not duplicate behindSearch state")
    }

    /// Subscriptions show on calendars only; the Mac today timeline is a "today" surface built on the
    /// calendar query, so it has to drop them itself.
    @Test func macTodayTimelineExcludesSubscriptions() throws {
        let timeline = try codeLines("ios/DayDo/Screens/Root/MacTodayTimeline.swift")
        #expect(try functionBody(named: "load", in: timeline).contains("!$0.isSubscription"))
        let blockEditor = try codeLines("ios/DayDo/Screens/Tasks/TimeBlockEditor.swift")
        #expect(try functionBody(named: "loadDay", in: blockEditor).contains("!$0.isSubscription"))
    }

    /// Stopping and resuming read the task again first, so they live in AppModel only; rows hand over the
    /// task itself, because a trashed subscription is not in the active id set.
    @Test func subscriptionStopResumeAndRowRoutingHaveOnePath() throws {
        for name in ["SubscriptionEditorSheet", "SubscriptionsScreen"] {
            let code = try codeLines("ios/DayDo/Screens/Subscriptions/\(name).swift")
            #expect(!code.contains("stoppedRRule("), "\(name) must stop through AppModel")
            #expect(!code.contains("resumeAction("), "\(name) must resume through AppModel")
        }
        let editor = try codeLines("ios/DayDo/Screens/Subscriptions/SubscriptionEditorSheet.swift")
        #expect(!editor.contains("amountText = sub.amount"), "stored amounts must go through amountInputText")
        #expect(try !codeLines("ios/DayDo/Screens/Tasks/TaskRow.swift").contains("openTask(task.id"))
        #expect(try codeLines("ios/DayDo/App/ReminderScheduler.swift").contains("handleNotificationTap("))
    }

    /// A swipe cut short leaves the months between two pages, so whatever takes the month grid away must end it.
    @Test func leavingMonthModeEndsTheMonthSlide() throws {
        let code = try codeLines("ios/DayDo/Screens/Calendar/CalendarScreen.swift")
        for exit in [".onChange(of: modeRaw)", ".onDisappear {", "private func shiftPage(", "private func applyPendingCalendarDay()", "private func resetForTabEntry()"] {
            let after = try #require(code.components(separatedBy: exit).dropFirst().first, "\(exit) is gone; update this list")
            #expect(after.prefix(1200).contains("monthSlide.cancel()"), "\(exit) must cancel monthSlide")
        }
    }

    /// Big-screen T1: iPad settings shares the Mac two-column layout (one implementation, gated
    /// on regular width), and iPad search opens results through `AppModel.openTask` into the
    /// search tab's own inline pane (mounted from the single-editor `inlineSearchTaskId`).
    @Test func iPadSettingsAndSearchShareBigScreenPaths() throws {
        struct Rule {
            var file: String
            var check: (String) -> Bool
            var bad: String
            var message: String
        }
        // Inline panes close only while still showing their task, so an async delete of A that
        // finishes after B was opened cannot close B.
        for (file, call) in [
            ("ios/DayDo/Screens/Root/PadTaskColumns.swift", "model.closeInlineDetail(.tasks, showing: taskId)"),
            ("ios/DayDo/Screens/Root/MacTaskColumns.swift", "model.closeInlineDetail(.tasks, showing: taskId)"),
            ("ios/DayDo/Screens/Root/PadSearchColumns.swift", "model.closeInlineDetail(.search, showing: id)"),
            ("ios/DayDo/Screens/Calendar/CalendarScreen.swift", "model.closeInlineDetail(.calendar, showing: id)"),
        ] {
            let code = try codeLines(file)
            #expect(code.contains(call), "\(file): inline detail close must go through \(call)")
        }
        let model = try codeLines("ios/DayDo/App/AppModel.swift")
        let closeBody = try functionBody(named: "closeInlineDetail", in: model)
        let closeRule: (String) -> Bool = { $0.contains("guard selection(in: pane) == id else { return }") && $0.contains("setInlineDetail(nil, in: pane)") }
        #expect(closeRule(closeBody), "closeInlineDetail must check the pane still shows the closing task")
        #expect(!closeRule("func closeInlineDetail(_ pane: TaskDetailPane, showing id: String) { setInlineDetail(nil, in: pane) }"))

        let rules = [
            Rule(
                file: "ios/DayDo/Screens/Settings/SettingsScreen.swift",
                check: { $0.contains("if isRegular {\n                NavigationSplitView(") && $0.components(separatedBy: "NavigationSplitView(").count == 2 },
                bad: "if Platform.isMac {\n                NavigationSplitView(",
                message: "iPad regular settings must reuse the Mac NavigationSplitView branch (one copy, gated on isRegular)"
            ),
            Rule(
                file: "ios/DayDo/Screens/Settings/SettingsScreen.swift",
                check: { $0.contains(".navigationDestination(for: SettingsRoute.self) { splitDetail($0) }") && $0.contains("splitDetail(.appearance)") },
                bad: ".navigationDestination(for: SettingsRoute.self) { routeView($0) }\nAppearanceSettingsView()",
                message: "Two-column settings pages must go through splitDetail (leading title, no centered nav bar)"
            ),
            Rule(
                file: "ios/DayDo/App/AppModel.swift",
                check: { (try? self.functionBody(named: "openTask", in: $0))?.contains("if supportsInlineTaskDetail && mountedTab == .search {\n            setInlineDetail(id, in: .search)") ?? false },
                bad: "func openTask(_ id: String) { detailTaskId = id }",
                message: "AppModel.openTask must route iPad search results to searchInspectorTaskId"
            ),
            Rule(
                file: "ios/DayDo/App/AppModel.swift",
                check: { $0.contains("var inlineSearchTaskId: String? { inlineEditable(searchInspectorTaskId) }") },
                bad: "var inlineSearchTaskId: String? { searchInspectorTaskId }",
                message: "inlineSearchTaskId must share the inlineEditable single-editor rule"
            ),
            Rule(
                file: "ios/DayDo/Screens/Root/PadSearchColumns.swift",
                check: {
                    $0.contains("PadDetailPanel(taskId: model.inlineSearchTaskId)")
                        && $0.contains("SearchScreen(isObscured: hasDetail)")
                        && $0.contains("PadModalWorkspace(isObscured: hasDetail, path: $path)")
                        && !$0.contains("PadDetailPanel(taskId: model.searchInspectorTaskId)")
                        && !$0.contains(".padding(.trailing")
                        && !$0.contains("searchInspectorTaskId = id")
                },
                bad: "SearchScreen()\n.accessibilityHidden(hasDetail)\nPadDetailPanel(taskId: model.inlineSearchTaskId) { _ in }",
                message: "PadSearchColumns must overlay PadDetailPanel from model.inlineSearchTaskId, pass isObscured to drop search focus, and isolate background accessibility"
            ),
            Rule(
                file: "ios/DayDo/Screens/Search/SearchScreen.swift",
                check: {
                    !$0.contains("searchInspectorTaskId")
                        && !$0.contains(".sheet(")
                        && !$0.contains("TaskDetailContent(")
                        && $0.contains("var isObscured: Bool = false")
                        && $0.contains(".accessibilityHidden(!isActive || isObscured)")
                        && $0.contains(".onChange(of: isObscured)")
                },
                bad: "TextField(\"搜尋\", text: $text).accessibilityHidden(!isActive)",
                message: "SearchScreen opens tasks only through TaskRow -> model.openTask, drops focus without clearing results when isObscured, and hides its TextField from accessibility while obscured"
            ),
        ]
        for rule in rules {
            let code = try codeLines(rule.file)
            #expect(rule.check(code), "\(rule.file): \(rule.message)")
            #expect(!rule.check(rule.bad), "negative example passed: \(rule.message)")
        }
        let regular = try codeLines("ios/DayDo/Screens/Root/RegularSplitView.swift")
        #expect(regular.contains("PadSearchColumns(") && regular.contains("SettingsScreen()"), "iPad shell must host PadSearchColumns and the shared SettingsScreen")
    }

    /// The generated pbxproj is committed; restoring it as noise once dropped the DayDoTests target,
    /// and those tests silently never ran.
    @Test func xcodeProjectListsEveryTargetAndSwiftFile() throws {
        let pbx = try String(contentsOf: repoRoot.appendingPathComponent("ios/DayDo.xcodeproj/project.pbxproj"), encoding: .utf8)
        let yml = try String(contentsOf: repoRoot.appendingPathComponent("ios/project.yml"), encoding: .utf8)
        let targetSection = try #require(yml.firstMatch(of: /\ntargets:\n([\s\S]*?)\nschemes:/)).output.1
        let declared = Set(targetSection.matches(of: /(?m)^  (\w+):$/).map { String($0.output.1) })
        let built = Set(pbx.matches(of: /isa = PBXNativeTarget;[\s\S]*?\n\t\t\tname = (\w+);/).map { String($0.output.1) })
        #expect(declared.contains("DayDoTests"))
        #expect(declared == built, "run xcodegen generate and commit the pbxproj")
        let missing = swiftFiles(in: declared.sorted().map { "ios/\($0)" })
            .filter { !pbx.contains("/* \(($0 as NSString).lastPathComponent) in Sources */") }
        #expect(missing.isEmpty, "not in the Xcode project (run xcodegen generate): \(missing)")
    }

    /// Editors send only edited fields; a whole draft overwrites newer edits from another device.
    @Test func listEditorSavesOnlyChanges() throws {
        let editor = try codeLines("ios/DayDo/Screens/Lists/EditListSheet.swift")
        #expect(editor.contains("draft(o.id).changes(from: $0)"))
        #expect(editor.components(separatedBy: "UpdateProjectInput(projectId:").count - 1 == 2, "only draft() and archive build an UpdateProjectInput")
    }

    /// A UIUserInterfaceStyle key in the generated Info.plist pins the app to one appearance and
    /// silently breaks the 淺色／跟隨系統 settings (appearance goes only through AppearanceApplier).
    @Test func infoPlistDoesNotPinInterfaceStyle() throws {
        let yml = try String(contentsOf: repoRoot.appendingPathComponent("ios/project.yml"), encoding: .utf8)
        #expect(yml.contains("UIStatusBarStyleLightContent"), "project.yml moved or lost its info keys; re-point this guard")
        #expect(!yml.contains("UIUserInterfaceStyle"), "ios/project.yml must not set UIUserInterfaceStyle")
        let plists = (FileManager.default.enumerator(at: repoRoot.appendingPathComponent("ios/DayDo"), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "plist" }
        for url in plists {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.contains("<key>UIUserInterfaceStyle</key>"), "\(url.lastPathComponent) must not set UIUserInterfaceStyle")
        }
    }

    /// Every screen that creates a task must hand the result to
    /// `revealCreatedTaskInAll`, or a task added while 「全部」 is filtered to
    /// another member silently disappears (the duplicate action once did).
    /// Every compact calendar cell that shows an owner avatar (sized badges in
    /// TimeGrid) must gate it on the shared title-first width, or a narrow cell
    /// truncates titles like 學校接小安／學校接小明 to the same prefix (review
    /// rounds 2 and 3 each found one cell that skipped the rule).
    @Test func compactOwnerAvatarsKeepTitleFirst() throws {
        let code = try codeLines("ios/DayDo/Screens/Calendar/TimeGrid.swift")
        let sizedBadges = code.components(separatedBy: "OwnerAvatarBadge(member: owner, size:").count - 1
        let gates = code.components(separatedBy: "Self.ownerAvatarMinTitleWidth").count - 1
        #expect(sizedBadges > 0, "no sized owner badges found; renamed?")
        #expect(gates >= sizedBadges, "\(sizedBadges) sized owner badges but only \(gates) title-width gates")
    }

    /// TimeGrid hour rows must use a dedicated scroll-id type: plain Int ids collided with the
    /// week columns' `id: \.offset` (0...6), so opening 週 between 05:00 and 09:00 scrolled to
    /// a day column at 00:00 instead of the hour row.
    @Test func timeGridScrollTargetsHourRowID() throws {
        let code = try codeLines("ios/DayDo/Screens/Calendar/TimeGrid.swift")
        #expect(code.contains(".id(HourRowID(hour: h))"), "hour rows lost their HourRowID; renamed?")
        #expect(code.contains("proxy.scrollTo(HourRowID(hour: initialHour)"), "initial scroll must target HourRowID")
        #expect(!code.contains(".id(h)"), "hour rows must not use plain Int ids (collide with column offsets)")
    }

    @Test func screensRevealCreatedTasksInAllFilter() throws {
        let files = swiftFiles(in: ["ios/DayDo/Screens"])
        var offenders: [String] = []
        for rel in files {
            let code = try codeLines(rel)
            let creates = code.components(separatedBy: ".createTask(").count - 1
            let reveals = code.components(separatedBy: "revealCreatedTaskInAll(").count - 1
            if creates > reveals { offenders.append(rel) }
        }
        #expect(offenders.isEmpty, "createTask without revealCreatedTaskInAll in \(offenders)")
    }

    private func functionBody(named name: String, in code: String) throws -> String {
        let marker = "func \(name)("
        let startRange = try #require(code.range(of: marker), "Function \(name) not found")
        // Advance past the balanced parameter list so closure defaults like `{ $0.status == 401 }`
        // are not mistaken for the function body's opening brace.
        var parenDepth = 0
        var scan = code.index(before: startRange.upperBound)
        while scan < code.endIndex {
            let ch = code[scan]
            if ch == "(" { parenDepth += 1 }
            else if ch == ")" {
                parenDepth -= 1
                if parenDepth == 0 {
                    scan = code.index(after: scan)
                    break
                }
            }
            scan = code.index(after: scan)
        }
        let openBrace = try #require(code[scan...].firstIndex(of: "{"), "Opening brace for \(name) not found")
        var depth = 0
        var idx = openBrace
        while idx < code.endIndex {
            let ch = code[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return String(code[startRange.lowerBound...idx])
                }
            }
            idx = code.index(after: idx)
        }
        Issue.record("Unclosed brace in \(name)")
        return ""
    }

    @Test func attachmentSyncStaysDecoupledFromTaskSyncLoopAndBackoff() throws {
        let code = try codeLines("DayDoCore/Sources/DayDoCore/Sync/SyncEngine.swift")
        let runSyncLoopBody = try functionBody(named: "runSyncLoop", in: code)
        let performSyncCycleBody = try functionBody(named: "performSyncCycle", in: code)

        let uploadAwaitRegex = try NSRegularExpression(
            pattern: #"\bawait\s+(?:self\.)?(?:uploadPendingAttachments|waitForAttachmentUploads|runAttachmentUploadLoop|triggerAttachmentUpload|attachmentUploadTask)\b"#
        )
        #expect(!matches(uploadAwaitRegex, runSyncLoopBody), "runSyncLoop must not await attachment upload work")
        #expect(!matches(uploadAwaitRegex, performSyncCycleBody), "performSyncCycle must not await attachment upload work")

        let retryableCallsTotal = code.components(separatedBy: "nextRetryableError(").count - 1
        let retryableCallsInCycle = performSyncCycleBody.components(separatedBy: "nextRetryableError(").count - 1
        #expect(retryableCallsTotal == 2, "Expected 1 definition + 1 call site in performSyncCycle for nextRetryableError(, found \(retryableCallsTotal)")
        #expect(retryableCallsInCycle == 1, "nextRetryableError( may only be called inside performSyncCycle")

        let backoffIncrements = code.components(separatedBy: "consecutiveRetryableFailures +=").count - 1
        #expect(backoffIncrements == 1, "Expected consecutiveRetryableFailures += only inside nextRetryableError")
        #expect(!code.contains("maxAttachmentUploadsPerCycle"), "Per-cycle upload cap must stay removed")
    }

    /// Guards that authorized requests (including `/auth/link`) share `sendAuthorizedRequest`
    /// rather than maintaining a second refresh/retry copy that can drift on generation guards.
    @Test func authorizedRequestsShareSingleRefreshPath() throws {
        let code = try codeLines("DayDoCore/Sources/DayDoCore/Sync/SyncEngine.swift")
        let sendAuthorizedBody = try functionBody(named: "sendAuthorizedRequest", in: code)
        let totalRefreshCalls = code.components(separatedBy: "refreshAccessToken(").count - 1
        let refreshCallsInSendAuthorized = sendAuthorizedBody.components(separatedBy: "refreshAccessToken(").count - 1
        // 1 definition + 2 calls inside sendAuthorizedRequest (missing access token + 401 retry)
        #expect(totalRefreshCalls == 3, "Expected refreshAccessToken( only in sendAuthorizedRequest, found \(totalRefreshCalls) total")
        #expect(refreshCallsInSendAuthorized == 2, "Expected 2 refreshAccessToken( calls in sendAuthorizedRequest")
    }

    /// Guards that `SyncApplier.specs` stays in sync with `ENTITY_NAMES` in
    /// `server/src/sync/entities.ts`. Unregistered entities are silently skipped
    /// while advancing the pull cursor, causing silent data loss.
    /// First-login remap rewrites each member-id column in two places: the table UPDATEs and the
    /// unacked outbox rows (meKeys). completedBy was once added to neither.
    @Test func firstLoginMemberRemapCoversSameColumnsInRowsAndOutbox() throws {
        let src = try String(contentsOf: repoRoot.appendingPathComponent("DayDoCore/Sources/DayDoCore/Sync/SyncEngine.swift"), encoding: .utf8)
        func pairs(_ pattern: String) throws -> Set<String> {
            let re = try NSRegularExpression(pattern: pattern)
            var out = Set<String>()
            for m in re.matches(in: src, range: NSRange(src.startIndex..., in: src)) {
                let entity = String(src[Range(m.range(at: 1), in: src)!])
                let cols = String(src[Range(m.range(at: 2), in: src)!])
                for col in cols.split(separator: ",") {
                    out.insert("\(entity).\(col.trimmingCharacters(in: CharacterSet(charactersIn: " \"")))")
                }
            }
            return out
        }
        let updated = try pairs(#"UPDATE (\w+) SET (\w+) = \? WHERE \w+ = \?", arguments: \[remapMe\.to, remapMe\.from\]"#)
        let outbox = try pairs(#"case "(\w+)": meKeys = \[([^\]]*)\]"#)
        #expect(updated.contains("task.completedBy"), "remap UPDATE pattern no longer matches; guard is hollow")
        #expect(updated == outbox)
    }

    @Test func syncApplierSpecsMatchServerEntityNames() throws {
        let source = try codeLines("server/src/sync/entities.ts")
        let arrayRegex = try NSRegularExpression(
            pattern: #"ENTITY_NAMES\s*=\s*\[([^\]]*)\]\s*as\s+const"#
        )
        let arrayMatch = try #require(
            arrayRegex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
            "Could not find `ENTITY_NAMES = [ ... ] as const` in server/src/sync/entities.ts"
        )
        let bodyRange = try #require(Range(arrayMatch.range(at: 1), in: source))
        let arrayBody = source[bodyRange]
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                if let commentStart = line.range(of: "//") {
                    return line[..<commentStart.lowerBound]
                }
                return line
            }
            .joined(separator: "\n")

        let quoteRegex = try NSRegularExpression(pattern: #"['"]([^'"]+)['"]"#)
        let parsedNames = quoteRegex.matches(
            in: arrayBody,
            range: NSRange(arrayBody.startIndex..., in: arrayBody)
        ).compactMap { match -> String? in
            Range(match.range(at: 1), in: arrayBody).map { String(arrayBody[$0]) }
        }
        #expect(!parsedNames.isEmpty, "Parsed zero entity names from server/src/sync/entities.ts; parser is hollow")

        let serverEntities = Set(parsedNames)
        #expect(serverEntities.count == parsedNames.count, "Duplicate entity names in server/src/sync/entities.ts ENTITY_NAMES")

        let appEntities = Set(SyncApplier.specFieldNamesByEntity.keys)
        let missingInApp = serverEntities.subtracting(appEntities).sorted()
        let extraInApp = appEntities.subtracting(serverEntities).sorted()
        #expect(
            appEntities == serverEntities,
            "SyncApplier.specs entity mismatch vs server/src/sync/entities.ts ENTITY_NAMES: missing=\(missingInApp), extra=\(extraInApp)"
        )
    }

    /// Destructive/test launch flags (`-DayDoReset`, `-DayDoSkipLogin`, `-DayDoDemo`)
    /// must only be honored inside `#if DEBUG` so Release builds ignore them.
    @Test func destructiveTestLaunchArgsRequireDebugBuild() throws {
        let flags = ["-DayDoReset", "-DayDoSkipLogin", "-DayDoDemo"]

        func requiresDebug(_ condition: String) -> Bool {
            let trimmed = condition.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                .first.map(String.init) ?? condition
            guard !trimmed.contains("||") else { return false }
            return trimmed
                .components(separatedBy: "&&")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .contains("DEBUG")
        }

        func unguardedHits(in source: String) -> [(line: Int, flag: String)] {
            enum Branch { case debugActive, other }
            var stack: [Branch] = []
            var violations: [(Int, String)] = []
            let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, raw) in lines.enumerated() {
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                if trimmed.hasPrefix("#if ") {
                    let cond = String(trimmed.dropFirst(4))
                    stack.append(requiresDebug(cond) ? .debugActive : .other)
                    continue
                }
                if trimmed.hasPrefix("#elseif ") {
                    if !stack.isEmpty {
                        let cond = String(trimmed.dropFirst(8))
                        stack[stack.count - 1] = requiresDebug(cond) ? .debugActive : .other
                    }
                    continue
                }
                if trimmed == "#else" || trimmed.hasPrefix("#else ") || trimmed.hasPrefix("#else/") {
                    if !stack.isEmpty {
                        stack[stack.count - 1] = .other
                    }
                    continue
                }
                if trimmed == "#endif" || trimmed.hasPrefix("#endif ") || trimmed.hasPrefix("#endif/") {
                    if !stack.isEmpty {
                        stack.removeLast()
                    }
                    continue
                }
                let inDebug = stack.contains(.debugActive)
                if !inDebug {
                    for flag in flags where trimmed.contains("\"\(flag)\"") {
                        violations.append((index + 1, flag))
                    }
                }
            }
            return violations
        }

        // Verify the guard is non-hollow against synthetic violations and valid samples.
        for flag in flags {
            #expect(!unguardedHits(in: "if args.contains(\"\(flag)\") {}").isEmpty, "guard misses unguarded \(flag)")
            #expect(!unguardedHits(in: "#if DEBUG\n#else\nif args.contains(\"\(flag)\") {}\n#endif").isEmpty, "guard misses #else \(flag)")
            #expect(!unguardedHits(in: "#if DEBUG\n#endif\nif args.contains(\"\(flag)\") {}").isEmpty, "guard misses post-#endif \(flag)")
            #expect(!unguardedHits(in: "#if DEBUG || RELEASE\nif args.contains(\"\(flag)\") {}\n#endif").isEmpty, "guard misses OR condition \(flag)")
            #expect(unguardedHits(in: "#if DEBUG\nif args.contains(\"\(flag)\") {}\n#endif").isEmpty, "false positive inside #if DEBUG for \(flag)")
            #expect(unguardedHits(in: "#if DEBUG && targetEnvironment(macCatalyst)\nif args.contains(\"\(flag)\") {}\n#endif").isEmpty, "false positive inside #if DEBUG && ... for \(flag)")
        }

        let files = swiftFiles(in: ["ios/DayDo"])
        var offenses: [String] = []
        var sawFlags: Set<String> = []
        for rel in files {
            let source = try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)
            for flag in flags where source.contains("\"\(flag)\"") {
                sawFlags.insert(flag)
            }
            for hit in unguardedHits(in: source) {
                offenses.append("\(rel):\(hit.line) (\(hit.flag))")
            }
        }
        #expect(sawFlags == Set(flags), "Expected all destructive test flags to exist in ios/DayDo; renamed? saw=\(sawFlags.sorted())")
        #expect(offenses.isEmpty, "Destructive test launch args outside #if DEBUG: \(offenses.joined(separator: ", "))")
    }

    /// Catches the indirect form of ad-hoc event fills (`let color = Palette.listColor(...)`
    /// followed later by `color.opacity(...)`) used by the old CalendarMonth, TimeGrid, and
    /// WeekAgendaGrid copies.
    @Test func eventBarFillsDoNotDeriveOpacityFromListColorVariables() throws {
        let assignRegex = try NSRegularExpression(
            pattern: #"\b(?:let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(?:Widget)?Palette\.listColor\("#
        )

        func violatingVars(in source: String) throws -> [String] {
            var hits: [String] = []
            let matches = assignRegex.matches(in: source, range: NSRange(source.startIndex..., in: source))
            for m in matches {
                guard let nameRange = Range(m.range(at: 1), in: source) else { continue }
                let varName = String(source[nameRange])
                let useRegex = try NSRegularExpression(pattern: #"\b"# + NSRegularExpression.escapedPattern(for: varName) + #"\.opacity\("#)
                if useRegex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) != nil {
                    hits.append(varName)
                }
            }
            return hits
        }

        // Verify the guard is non-hollow against the old CalendarMonth, TimeGrid, and WeekAgendaGrid copies.
        let badSamples = [
            "let color = Palette.listColor(bar.colorHex)\n.fill(color.opacity(done ? 0.1 : 0.28))",
            "let color = Palette.listColor(model.project(t.projectId)?.color)\n.fill(color.opacity(0.28))",
            "let c = WidgetPalette.listColor(hex)\n.fill(c.opacity(0.22))",
        ]
        for sample in badSamples {
            #expect(!(try violatingVars(in: sample)).isEmpty, "guard misses indirect listColor opacity sample: \(sample)")
        }
        #expect(try violatingVars(in: "let iconColor = Palette.listColor(color)\nImage(systemName: \"list.bullet\").foregroundStyle(iconColor)").isEmpty)

        let allow = [
            // List-icon preview badge in EditListSheet (not an event bar/chip/block).
            "ios/DayDo/Screens/Lists/EditListSheet.swift",
        ]
        let files = swiftFiles(in: ["ios/DayDo/Screens", "ios/DayDo/Components", "ios/DayDoWidgets/Views"])
        var offenses: [String] = []
        for rel in files where rel != "ios/DayDoWidgets/Views/WidgetTheme.swift" {
            let vars = try violatingVars(in: try codeLines(rel))
            if !vars.isEmpty {
                offenses.append(rel)
            }
        }
        #expect(offenses.sorted() == allow.sorted(), "Event fills must use Palette/WidgetPalette.eventBar* instead of listColor + .opacity(: \(offenses.joined(separator: ", "))")
    }

    /// Requires every migrated app and widget event-bar component to use the shared
    /// `Palette`/`WidgetPalette.eventBar*` roles (including `eventBarSecondaryText` for time text),
    /// catching reverts to non-opacity styles such as origin/main's `columnEventRow` and
    /// `WidgetAgendaEventRow`.
    @Test func migratedEventBarComponentsUseEventBarRoles() throws {
        struct ComponentSpec {
            let file: String
            let anchor: String
            let palette: String
            let requiredRoles: [String]
            let forbidListColor: Bool
            let forbidTextSecondary: Bool
            var forbiddenTokens: [String] = []
        }

        func extractBlock(startingAt anchor: String, in source: String) -> String? {
            guard let anchorRange = source.range(of: anchor) else { return nil }
            guard let openBrace = source[anchorRange.lowerBound...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openBrace
            while idx < source.endIndex {
                let ch = source[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(source[anchorRange.lowerBound...idx])
                        }
                    }
                }
                idx = source.index(after: idx)
            }
            return nil
        }

        func violations(in block: String, spec: ComponentSpec) -> [String] {
            var issues: [String] = []
            for role in spec.requiredRoles {
                // Widget bars go through WidgetBarFill (accented-aware); the Palette roles are called only inside it.
                let token: String
                switch (spec.palette, role) {
                case ("WidgetPalette", "eventBarFill"): token = ".widgetBarFill(.chip"
                case ("WidgetPalette", "eventBarStripe"): token = ".widgetBarFill(.stripe"
                default: token = "\(spec.palette).\(role)("
                }
                if !block.contains(token) {
                    issues.append("missing \(token)")
                }
            }
            if spec.forbidListColor && block.contains("\(spec.palette).listColor(") {
                issues.append("uses \(spec.palette).listColor(")
            }
            if spec.forbidTextSecondary && block.contains("\(spec.palette).textSecondary") {
                issues.append("uses \(spec.palette).textSecondary instead of eventBarSecondaryText")
            }
            for token in spec.forbiddenTokens where block.contains(token) {
                issues.append("uses \(token)")
            }
            return issues
        }

        // Negative cases using the real pre-migration origin/main widget snippets.
        let oldColumnEventRow = """
        private func columnEventRow(_ event: WidgetCalendarData.DayAgenda.Event) -> some View {
            let done = event.task.isCompleted
            let barColor = done ? WidgetPalette.doneText : WidgetPalette.listColor(event.projectColorHex)
            return Link(destination: WidgetDeepLink.task(event.task.id).url) {
                HStack(alignment: .top, spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(barColor)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        if let time = event.timeText {
                            Text(time)
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(WidgetPalette.textSecondary)
                                .lineLimit(1)
                        }
                        Text(event.task.title)
                            .font(.system(size: 11))
                            .foregroundStyle(done ? WidgetPalette.doneText : WidgetPalette.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        """

        let oldWidgetAgendaEventRow = """
        struct WidgetAgendaEventRow: View {
            var event: WidgetCalendarData.DayAgenda.Event
            var titleSize: CGFloat = 12
            var timeSize: CGFloat = 11.5

            var body: some View {
                let done = event.task.isCompleted
                let dotColor = done ? WidgetPalette.doneText : WidgetPalette.listColor(event.projectColorHex)
                let titleColor = done ? WidgetPalette.doneText : WidgetPalette.text

                Link(destination: WidgetDeepLink.task(event.task.id).url) {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(dotColor)
                            .frame(width: 4, height: titleSize)
                        if let time = event.timeText {
                            Text(time)
                                .font(.system(size: timeSize))
                                .monospacedDigit()
                                .foregroundStyle(WidgetPalette.textSecondary)
                                .lineLimit(1)
                                .fixedSize()
                                .layoutPriority(1)
                        }
                        Text(event.task.title)
                            .font(.system(size: titleSize))
                            .foregroundStyle(titleColor)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        """

        let columnSpec = ComponentSpec(
            file: "ios/DayDoWidgets/Views/WeekWidgetView.swift",
            anchor: "private func columnEventRow(",
            palette: "WidgetPalette",
            requiredRoles: ["eventBarFill", "eventBarText", "eventBarSecondaryText", "eventBarStripe"],
            forbidListColor: true,
            forbidTextSecondary: true
        )
        let agendaSpec = ComponentSpec(
            file: "ios/DayDoWidgets/Views/WeekWidgetView.swift",
            anchor: "struct WidgetAgendaEventRow: View",
            palette: "WidgetPalette",
            requiredRoles: ["eventBarFill", "eventBarText", "eventBarSecondaryText", "eventBarStripe"],
            forbidListColor: true,
            forbidTextSecondary: true
        )

        let extractedOldColumn = try #require(extractBlock(startingAt: columnSpec.anchor, in: oldColumnEventRow))
        #expect(!violations(in: extractedOldColumn, spec: columnSpec).isEmpty, "guard misses origin/main columnEventRow")

        let extractedOldAgenda = try #require(extractBlock(startingAt: agendaSpec.anchor, in: oldWidgetAgendaEventRow))
        #expect(!violations(in: extractedOldAgenda, spec: agendaSpec).isEmpty, "guard misses origin/main WidgetAgendaEventRow")

        let missingSecondarySample = """
        private func columnEventRow(_ event: WidgetCalendarData.DayAgenda.Event) -> some View {
            HStack {
                Rectangle().fill(WidgetPalette.eventBarStripe(hex, completed: done))
                Text(time).foregroundStyle(WidgetPalette.textSecondary)
                Text(title).foregroundStyle(WidgetPalette.eventBarText(hex, completed: done))
            }
            .background(WidgetPalette.eventBarFill(hex, completed: done))
        }
        """
        let extractedMissingSec = try #require(extractBlock(startingAt: columnSpec.anchor, in: missingSecondarySample))
        #expect(!violations(in: extractedMissingSec, spec: columnSpec).isEmpty, "guard misses textSecondary on event bar")

        // The Next widget's primary block once used raw accent fill/text (3.9–4.2:1 for blue/purple accents).
        let nextLargeSpec = ComponentSpec(
            file: "ios/DayDoWidgets/Views/NextWidgetView.swift",
            anchor: "private func large(",
            palette: "WidgetPalette",
            requiredRoles: ["eventBarFill", "eventBarText", "eventBarSecondaryText", "eventBarStripe"],
            forbidListColor: true,
            forbidTextSecondary: false,
            forbiddenTokens: ["accent.color", "accent.onAccent"]
        )
        let oldNextPrimary = """
        private func large(_ data: WidgetNextData) -> some View {
            let bg = block.isPrimary ? accent.color : WidgetPalette.eventBarFill(hex, completed: done)
            let fg = block.isPrimary ? accent.onAccent : WidgetPalette.eventBarText(hex, completed: done)
            Rectangle().fill(WidgetPalette.eventBarStripe(hex, completed: done))
            Text(time).foregroundStyle(block.isPrimary ? fg.opacity(0.85) : WidgetPalette.eventBarSecondaryText(hex, completed: done))
        }
        """
        let extractedOldNext = try #require(extractBlock(startingAt: nextLargeSpec.anchor, in: oldNextPrimary))
        #expect(!violations(in: extractedOldNext, spec: nextLargeSpec).isEmpty, "guard misses raw accent on the Next primary block")

        // Drag-to-create preview in the time grid once used accent.color.opacity(0.24) with accent text (~2.8:1 in light mode).
        let timeGridCreateSpec = ComponentSpec(
            file: "ios/DayDo/Screens/Calendar/TimeGrid.swift",
            anchor: "case .create(_, let colIdx, _, let range):",
            palette: "Palette",
            requiredRoles: ["eventBarFill", "eventBarText", "eventBarSecondaryText"],
            forbidListColor: true,
            forbidTextSecondary: true,
            forbiddenTokens: ["accent.color.opacity(", "accent.text"]
        )
        let oldCreatePreview = """
        case .create(_, let colIdx, _, let range):
            ZStack(alignment: .topLeading) {
                Text("新任務").foregroundStyle(accent.text)
                Text(timeText).foregroundStyle(accent.text.opacity(0.85))
                    .background(RoundedRectangle(cornerRadius: 4).fill(accent.color.opacity(0.24)))
            }
        """
        let extractedOldCreate = try #require(extractBlock(startingAt: timeGridCreateSpec.anchor, in: oldCreatePreview))
        #expect(!violations(in: extractedOldCreate, spec: timeGridCreateSpec).isEmpty, "guard misses the old drag-create preview colors")

        // Time-grid blocks: one branch (Mac) once kept `done ? Palette.done : Palette.text` while the other used roles.
        let blockContentSpec = ComponentSpec(
            file: "ios/DayDo/Screens/Calendar/TimeGrid.swift",
            anchor: "private func blockContent(",
            palette: "Palette",
            requiredRoles: ["eventBarText", "eventBarSecondaryText", "eventBarStripe"],
            forbidListColor: true,
            forbidTextSecondary: true,
            forbiddenTokens: ["Palette.done", "Palette.text)", "Palette.text :"]
        )
        let oldMacBranch = """
        private func blockContent(task: TodoTask) -> some View {
            let titleColor = Palette.eventBarText(colorHex, completed: done)
            let timeColor = Palette.eventBarSecondaryText(colorHex, completed: done)
            Rectangle().fill(Palette.eventBarStripe(colorHex, completed: done))
            if Platform.isMac {
                Text(task.title).foregroundStyle(done ? Palette.done : Palette.text)
            } else {
                Text(task.title).foregroundStyle(titleColor)
                Text(range).foregroundStyle(timeColor)
            }
        }
        """
        let extractedOldMac = try #require(extractBlock(startingAt: blockContentSpec.anchor, in: oldMacBranch))
        #expect(!violations(in: extractedOldMac, spec: blockContentSpec).isEmpty, "guard misses one platform branch reverting to Palette.done/text")

        // Date panel time block once used accent.color.opacity(0.8) with accent.onAccent text (2.5–2.6:1 for blue/purple).
        let timeBlockEditorSpec = ComponentSpec(
            file: "ios/DayDo/Screens/Tasks/TimeBlockEditor.swift",
            anchor: "func block(width: CGFloat)",
            palette: "Palette",
            requiredRoles: ["eventBarFill", "eventBarText", "eventBarSecondaryText"],
            forbidListColor: true,
            forbidTextSecondary: true,
            forbiddenTokens: ["accent.onAccent", "accent.color.opacity("]
        )
        let oldTimeBlock = """
        func block(width: CGFloat) -> some View {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(accent.color.opacity(0.8))
                Text(title).foregroundStyle(accent.onAccent)
            }
        }
        """
        let extractedOldBlock = try #require(extractBlock(startingAt: timeBlockEditorSpec.anchor, in: oldTimeBlock))
        #expect(!violations(in: extractedOldBlock, spec: timeBlockEditorSpec).isEmpty, "guard misses the old time block editor colors")

        let specs: [ComponentSpec] = [
            ComponentSpec(
                file: "ios/DayDo/Screens/Calendar/CalendarMonth.swift",
                anchor: "struct WeekRow: View, Equatable",
                palette: "Palette",
                requiredRoles: ["eventBarFill", "eventBarText", "eventBarStripe"],
                forbidListColor: true,
                forbidTextSecondary: false
            ),
            ComponentSpec(
                file: "ios/DayDo/Screens/Calendar/TimeGrid.swift",
                anchor: "func allDayChip(",
                palette: "Palette",
                requiredRoles: ["eventBarFill", "eventBarText", "eventBarStripe"],
                forbidListColor: true,
                forbidTextSecondary: true
            ),
            ComponentSpec(
                file: "ios/DayDo/Screens/Calendar/TimeGrid.swift",
                anchor: "func block(",
                palette: "Palette",
                requiredRoles: ["eventBarFill"],
                forbidListColor: true,
                forbidTextSecondary: true
            ),
            blockContentSpec,
            timeBlockEditorSpec,
            ComponentSpec(
                file: "ios/DayDo/Screens/Calendar/WeekAgendaGrid.swift",
                anchor: "private func taskRow(",
                palette: "Palette",
                requiredRoles: ["eventBarFill", "eventBarText", "eventBarSecondaryText", "eventBarStripe"],
                forbidListColor: true,
                forbidTextSecondary: true
            ),
            ComponentSpec(
                file: "ios/DayDoWidgets/Views/CalendarWidgetView.swift",
                anchor: "private struct WidgetCalendarWeekView: View",
                palette: "WidgetPalette",
                requiredRoles: ["eventBarFill", "eventBarText", "eventBarStripe"],
                forbidListColor: true,
                forbidTextSecondary: false
            ),
            ComponentSpec(
                file: "ios/DayDoWidgets/Views/CalendarWidgetView.swift",
                anchor: "private struct WidgetTwoWeekRowView: View",
                palette: "WidgetPalette",
                requiredRoles: ["eventBarFill", "eventBarText", "eventBarStripe"],
                forbidListColor: true,
                forbidTextSecondary: false
            ),
            ComponentSpec(
                file: "ios/DayDoWidgets/Views/WeekWidgetView.swift",
                anchor: "private func large(",
                palette: "WidgetPalette",
                requiredRoles: ["eventBarFill", "eventBarText", "eventBarStripe"],
                forbidListColor: true,
                forbidTextSecondary: false
            ),
            columnSpec,
            agendaSpec,
            nextLargeSpec,
            timeGridCreateSpec,
        ]

        var offenses: [String] = []
        for spec in specs {
            let source = try codeLines(spec.file)
            guard let block = extractBlock(startingAt: spec.anchor, in: source) else {
                offenses.append("\(spec.file): missing component anchor '\(spec.anchor)'")
                continue
            }
            let issues = violations(in: block, spec: spec)
            if !issues.isEmpty {
                offenses.append("\(spec.file) [\(spec.anchor)]: \(issues.joined(separator: ", "))")
            }
        }
        #expect(offenses.isEmpty, "Migrated event-bar components must use eventBar* roles:\n\(offenses.joined(separator: "\n"))")
    }

    /// The accented branch of WidgetBarFill must stay the only fork: full-color mode delegates to the original WidgetPalette roles.
    @Test func widgetBarFillDelegatesFullColorToWidgetPalette() throws {
        let source = try codeLines("ios/DayDoWidgets/Views/WidgetTheme.swift")
        for token in [
            "case .stripe: shape.fill(WidgetPalette.eventBarStripe(hex, completed: completed))",
            "case .chip: shape.fill(WidgetPalette.eventBarFill(hex, completed: completed))",
            "case .listBar: shape.fill(WidgetPalette.listColor(hex))",
        ] {
            #expect(source.contains(token), "WidgetBarFill full-color branch lost: \(token)")
        }
    }

    /// Guards the T3 iPad task-list redesign rules using ComponentSpec block checks:
    /// - `SectionCard.body` gates rounded card wrapping on `isRegular`, and the `if isRegular`
    ///   branch itself must not wrap sections in `.card(`.
    /// - `TaskRow.body` dispatches regular non-Mac windows to `padBody`.
    /// - `TaskRow.padBody` uses flat hairline dividers (`Palette.separatorSoft`), 8pt `isSelected ? accent.soft`
    ///   fill, contrast-checked `Palette.flatRow*` roles, no whole-row `.opacity(` dimming, and no dead `Platform.isMac`.
    /// - `TaskRow.phoneBody` has no dead `Platform.isMac` branches, and `TaskRow` has only one overdue classifier.
    /// - `ComposeFAB` uses `Palette.fabForeground` (white "+") instead of `accent.onAccent`.
    @Test func iPadTaskListFlatSectionsAndRowRules() throws {
        struct FlatListSpec {
            let file: String
            let anchor: String
            let innerAnchor: String?
            let requiredTokens: [String]
            let forbiddenTokens: [String]

            init(
                file: String,
                anchor: String,
                innerAnchor: String? = nil,
                requiredTokens: [String],
                forbiddenTokens: [String]
            ) {
                self.file = file
                self.anchor = anchor
                self.innerAnchor = innerAnchor
                self.requiredTokens = requiredTokens
                self.forbiddenTokens = forbiddenTokens
            }
        }

        func extractBlock(startingAt anchor: String, in source: String) -> String? {
            guard let anchorRange = source.range(of: anchor) else { return nil }
            guard let openBrace = source[anchorRange.lowerBound...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openBrace
            while idx < source.endIndex {
                let ch = source[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(source[anchorRange.lowerBound...idx])
                        }
                    }
                }
                idx = source.index(after: idx)
            }
            return nil
        }

        func violations(in source: String, spec: FlatListSpec) -> [String] {
            guard let outer = extractBlock(startingAt: spec.anchor, in: source) else {
                return ["missing anchor '\(spec.anchor)'"]
            }
            let block: String
            if let inner = spec.innerAnchor {
                guard let nested = extractBlock(startingAt: inner, in: outer) else {
                    return ["missing inner anchor '\(inner)'"]
                }
                block = nested
            } else {
                block = outer
            }
            var issues: [String] = []
            for token in spec.requiredTokens where !block.contains(token) {
                issues.append("missing \(token)")
            }
            for token in spec.forbiddenTokens where block.contains(token) {
                issues.append("uses \(token)")
            }
            return issues
        }

        let sectionCardSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/SectionCard.swift",
            anchor: "var body: some View",
            requiredTokens: ["if isRegular"],
            forbiddenTokens: ["if Platform.isMac"]
        )
        let sectionCardRegularBranchSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/SectionCard.swift",
            anchor: "var body: some View",
            innerAnchor: "if isRegular",
            requiredTokens: ["content"],
            forbiddenTokens: [".card(", "RoundedRectangle("]
        )
        let taskRowBodySpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "var body: some View",
            requiredTokens: ["if Platform.isMac", "macBody", "else if isRegular", "padBody", "phoneBody"],
            forbiddenTokens: []
        )
        let padRowSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "private var padBody: some View",
            requiredTokens: [
                "Palette.separatorSoft",
                "RoundedRectangle(cornerRadius: 8",
                ".fill(isSelected ? accent.soft : .clear)",
                "Palette.flatRowDone",
                "Palette.flatRowSecondary",
                "Palette.flatRowTertiary",
            ],
            forbiddenTokens: [".opacity(", "Platform.isMac"]
        )
        let padMetaSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "@ViewBuilder private var padMeta: some View",
            requiredTokens: ["resolvedDateColor(flat: true)", "Palette.flatRowTertiary"],
            forbiddenTokens: [".foregroundStyle(dateColor)", "Palette.textTertiary"]
        )
        let phoneRowSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "private var phoneBody: some View",
            requiredTokens: [],
            forbiddenTokens: ["Platform.isMac"]
        )
        let fabSpec = FlatListSpec(
            file: "ios/DayDo/Components/Components.swift",
            anchor: "struct ComposeFAB: View",
            requiredTokens: ["Palette.fabForeground"],
            forbiddenTokens: ["accent.onAccent"]
        )

        // Negative examples mirroring pre-T3 code and concrete mutations must fail each guard.
        let oldSectionCardBody = """
        var body: some View {
            if Platform.isMac {
                content
            } else {
                content
                    .card(16)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        """
        #expect(!violations(in: oldSectionCardBody, spec: sectionCardSpec).isEmpty, "guard misses SectionCard gating on Platform.isMac")

        let cardInRegularBranch = """
        var body: some View {
            if isRegular {
                content
                    .card(16)
            } else {
                content
                    .card(16)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        """
        #expect(!violations(in: cardInRegularBranch, spec: sectionCardRegularBranchSpec).isEmpty, "guard misses .card(16) re-added in SectionCard's regular branch")

        let droppedPadBodyDispatch = """
        var body: some View {
            if Platform.isMac {
                macBody
            } else {
                phoneBody
            }
        }
        """
        #expect(!violations(in: droppedPadBodyDispatch, spec: taskRowBodySpec).isEmpty, "guard misses TaskRow.body dropping the padBody branch")

        let oldOpacityPadRow = """
        private var padBody: some View {
            VStack {
                Text(task.title).foregroundStyle(Palette.flatRowDone)
                Text(task.content).foregroundStyle(Palette.flatRowSecondary)
                Text(project.name).foregroundStyle(Palette.flatRowTertiary)
            }
            .opacity(isDone ? 0.75 : 1)
            .overlay(alignment: .top) { Rectangle().fill(Palette.separatorSoft).frame(height: 1) }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isSelected ? accent.soft : .clear))
        }
        """
        #expect(!violations(in: oldOpacityPadRow, spec: padRowSpec).isEmpty, "guard misses whole-row opacity for done in TaskRow.padBody")

        let removedSelectedFillPadRow = """
        private var padBody: some View {
            VStack {
                Text(task.title).foregroundStyle(Palette.flatRowDone)
                Text(task.content).foregroundStyle(Palette.flatRowSecondary)
                Text(project.name).foregroundStyle(Palette.flatRowTertiary)
            }
            .overlay(alignment: .top) { Rectangle().fill(Palette.separatorSoft).frame(height: 1) }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.clear))
        }
        """
        #expect(!violations(in: removedSelectedFillPadRow, spec: padRowSpec).isEmpty, "guard misses removed selected fill in TaskRow.padBody")

        let revertedPadMetaDateColor = """
        @ViewBuilder private var padMeta: some View {
            HStack {
                Text(line).foregroundStyle(dateColor)
                Text(project.name).foregroundStyle(Palette.flatRowTertiary)
            }
        }
        """
        #expect(!violations(in: revertedPadMetaDateColor, spec: padMetaSpec).isEmpty, "guard misses padMeta reverting resolvedDateColor(flat: true) to dateColor")

        let revertedPadMetaListColor = """
        @ViewBuilder private var padMeta: some View {
            HStack {
                Text(line).foregroundStyle(resolvedDateColor(flat: true))
                Text(project.name).foregroundStyle(Palette.textTertiary)
            }
        }
        """
        #expect(!violations(in: revertedPadMetaListColor, spec: padMetaSpec).isEmpty, "guard misses padMeta list name reverting to Palette.textTertiary")

        let deadMacPhoneRow = """
        private var phoneBody: some View {
            let pad: CGFloat = Platform.isMac ? 6 : 12
            Text(task.title).padding(.vertical, pad)
        }
        """
        #expect(!violations(in: deadMacPhoneRow, spec: phoneRowSpec).isEmpty, "guard misses dead Platform.isMac ternary in TaskRow.phoneBody")

        let oldFab = """
        struct ComposeFAB: View {
            var body: some View {
                Image(systemName: "plus").foregroundStyle(accent.onAccent)
            }
        }
        """
        #expect(!violations(in: oldFab, spec: fabSpec).isEmpty, "guard misses ComposeFAB using accent.onAccent")

        // Flat rows color dates by the section's day via the shared FlatTaskRowColors.dateRole rule:
        // a multi-day task under 明天 is a future date.
        let dateColorSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "private func resolvedDateColor(flat: Bool) -> Color",
            requiredTokens: ["Palette.flatRowDateColor(", "displayDay: sectionDay"],
            forbiddenTokens: []
        )
        let flatDateRoleSpec = FlatListSpec(
            file: "DayDoCore/Sources/DayDoCore/Support/FlatTaskRowColors.swift",
            anchor: "public static func dateRole(",
            requiredTokens: ["(displayDay ?? today) == today"],
            forbiddenTokens: []
        )
        let wholeTaskDateColor = """
        private func resolvedDateColor(flat: Bool) -> Color {
            if flat {
                return Palette.flatRowDateColor(for: task, isDone: isDone, today: model.today, accent: accent)
            }
        }
        """
        #expect(!violations(in: wholeTaskDateColor, spec: dateColorSpec).isEmpty, "guard misses TaskRow omitting displayDay: sectionDay")
        let wholeRoleDateColor = """
        public static func dateRole(for task: TodoTask, isDone: Bool, today: LocalDay, displayDay: LocalDay? = nil) -> DateRole {
            if schedule.occurs(on: today) { return .today }
            return .secondary
        }
        """
        #expect(!violations(in: wholeRoleDateColor, spec: flatDateRoleSpec).isEmpty, "guard misses FlatTaskRowColors.dateRole ignoring displayDay")
        // Only SectionCard's lists opt into the flat row; search results and Kanban sit on cards.
        let flatOptInSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "struct TaskRow: View",
            requiredTokens: ["var flatPadStyle = false"],
            forbiddenTokens: ["var flatPadStyle = true"]
        )
        let sectionOptInSpec = FlatListSpec(
            file: "ios/DayDo/Screens/Tasks/SectionCard.swift",
            anchor: "struct SectionCard: View",
            requiredTokens: ["flatPadStyle: true"],
            forbiddenTokens: []
        )
        let defaultOnRow = """
        struct TaskRow: View {
            var flatPadStyle = true
        }
        """
        #expect(!violations(in: defaultOnRow, spec: flatOptInSpec).isEmpty, "guard misses flat rows defaulting on for search")
        let sectionWithoutOptIn = """
        struct SectionCard: View {
            TaskRow(task: t, separator: true)
        }
        """
        #expect(!violations(in: sectionWithoutOptIn, spec: sectionOptInSpec).isEmpty, "guard misses SectionCard not opting into flat rows")

        let specs = [
            dateColorSpec,
            flatDateRoleSpec,
            flatOptInSpec,
            sectionOptInSpec,
            sectionCardSpec,
            sectionCardRegularBranchSpec,
            taskRowBodySpec,
            padRowSpec,
            padMetaSpec,
            phoneRowSpec,
            fabSpec,
        ]
        var offenses: [String] = []
        for spec in specs {
            let source = try codeLines(spec.file)
            let issues = violations(in: source, spec: spec)
            if !issues.isEmpty {
                let label = spec.innerAnchor.map { "\(spec.anchor) -> \($0)" } ?? spec.anchor
                offenses.append("\(spec.file) [\(label)]: \(issues.joined(separator: ", "))")
            }
        }
        #expect(offenses.isEmpty, "iPad task-list flat sections / row / FAB guards failed:\n\(offenses.joined(separator: "\n"))")

        // Ensure TaskRow has a single date classification (no parallel padDateColor rule).
        let taskRowCode = try codeLines("ios/DayDo/Screens/Tasks/TaskRow.swift")
        let overdueChecks = taskRowCode.components(separatedBy: "TaskGrouping.isOverdue(").count - 1
        #expect(overdueChecks == 1, "TaskRow must classify overdue/today dates in one place, found \(overdueChecks)")
        #expect(!taskRowCode.contains("padDateColor"), "TaskRow must extend dateColor instead of keeping a parallel padDateColor")
    }

    /// Guards T4 regular-width month calendar and inline-editor rules, with independent
    /// single-mutation negative examples proving each rule fails on its own:
    /// - `WeekRow` splits fill-height from Mac cell style (`MonthGridStyle`), and iPad's
    ///   `padDayCell` never calls `macDayCell` or checks `Platform.isMac`.
    /// - Event bars put time before the title (`leadingTimePrefix`), with no trailing time column.
    /// - Calendar event taps route through `model.openCalendarTask(id)` into the right-side
    ///   inspector mounted via `model.inlineCalendarTaskId` and shared `InlineDetailPane`.
    /// - `AppModel.openTask` keeps Mac external opens on the sheet path (only short-circuiting
    ///   when `calendarInspectorTaskId == id`) while iPad regular replaces the calendar inspector.
    /// - `MacTaskColumns` mounts its inline editor from `model.inlineTaskId`, never `selectedTaskId`.
    @Test func regularMonthGridStyleBarsAndInspectorGuards() throws {
        struct MonthSpec {
            var file: String
            var anchor: String
            var requiredTokens: [String]
            var forbiddenTokens: [String]
        }

        func extractBlock(startingAt anchor: String, in source: String) -> String? {
            guard let anchorRange = source.range(of: anchor) else { return nil }
            guard let openBrace = source[anchorRange.lowerBound...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openBrace
            while idx < source.endIndex {
                let ch = source[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(source[anchorRange.lowerBound...idx])
                        }
                    }
                }
                idx = source.index(after: idx)
            }
            return nil
        }

        func violations(in source: String, spec: MonthSpec) -> [String] {
            guard let block = extractBlock(startingAt: spec.anchor, in: source) else {
                return ["missing anchor '\(spec.anchor)'"]
            }
            var issues: [String] = []
            for token in spec.requiredTokens where !block.contains(token) {
                issues.append("missing \(token)")
            }
            for token in spec.forbiddenTokens where block.contains(token) {
                issues.append("uses \(token)")
            }
            return issues
        }

        let weekRowBodySpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarMonth.swift",
            anchor: "var body: some View",
            requiredTokens: [
                "switch style",
                "macDayCell(",
                "padDayCell(",
                "phoneDayCell(",
                "bar.leadingTimePrefix",
                "style == .phone ? \"\" : bar.leadingTimePrefix",
                "week.overflowBadges",
            ],
            forbiddenTokens: [
                // Compact (phone) month bars show the title only; the time prefix ate the width.
                "timedPrefix",
                "if fillHeight",
                "showTrailingTime",
                "eventBarSecondaryText",
                "startTimeText",
                "hasTrailingOverflowBadge",
            ]
        )
        let padDayCellSpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarMonth.swift",
            anchor: "private func padDayCell(",
            requiredTokens: [
                "CalendarMonthMetrics.padDateFontSize",
                "CalendarMonthMetrics.padDateCircleSize",
                ".accessibilityHint(",
            ],
            forbiddenTokens: ["macDayCell(", "Platform.isMac"]
        )
        let openCalendarTaskSpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private func openCalendarTask(",
            requiredTokens: ["model.openCalendarTask(id)"],
            forbiddenTokens: ["Platform.isMac", "calendarInspectorTaskId ="]
        )
        let calendarBodyDispatchSpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "var body: some View",
            requiredTokens: [
                "if isRegular",
                "regularBody",
                "compactBody",
            ],
            forbiddenTokens: [
                ".accessibilityHidden(",
                ".allowsHitTesting(",
                "macColumns",
                "PadDetailPanel(",
                "PadModalWorkspace(",
                "ToolbarItem(placement: .topBarLeading)",
            ]
        )
        let calendarBodyInspectorSpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private var regularBody: some View",
            requiredTokens: [
                "if Platform.isMac, let id = model.inlineCalendarTaskId",
                "if !Platform.isMac",
                "PadDetailPanel(taskId: model.inlineCalendarTaskId)",
                "padHeader",
            ],
            forbiddenTokens: [
                "if Platform.isMac, let id = model.calendarInspectorTaskId",
                "if isRegular, let id = model.calendarInspectorTaskId",
                "PadDetailPanel(taskId: model.calendarInspectorTaskId)",
                "reservedTrailingWidth",
                "PadInlineDetailLayout",
                "ToolbarItem(placement: .topBarLeading)",
            ]
        )
        let calendarCompactBodySpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private var compactBody: some View",
            requiredTokens: [
                "header",
                "ComposeFAB",
            ],
            forbiddenTokens: [
                ".accessibilityHidden(",
                ".allowsHitTesting(",
                "macColumns",
                "PadDetailPanel(",
                "PadModalWorkspace(",
                "Platform.isMac",
            ]
        )
        let openTaskCalendarSpec = MonthSpec(
            file: "ios/DayDo/App/AppModel.swift",
            anchor: "func openTask(",
            requiredTokens: [
                "if supportsInlineTaskDetail && mountedTab == .calendar && calendarInspectorTaskId == id",
            ],
            forbiddenTokens: [
                "if !isMac && supportsInlineTaskDetail && mountedTab == .calendar",
                "calendarInspectorTaskId = id",
                "setInlineDetail(id, in: .calendar)",
            ]
        )
        let fullHeightEventMonthSpec = MonthSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private func fullHeightEventMonth(",
            requiredTokens: [
                "inlineOverflow: true",
                "CalendarMonthMetrics.maxLanes(",
            ],
            forbiddenTokens: ["inlineOverflow: false"]
        )
        let widgetDayDeepLinkSpec = MonthSpec(
            file: "ios/DayDo/App/AppModel.swift",
            anchor: "private func showCalendarFromWidget(",
            requiredTokens: [
                "if !isMac && tab != .calendar",
                "setInlineDetail(nil, in: .calendar)",
                "calendarNavigationOpensDayView = dayView",
            ],
            forbiddenTokens: []
        )
        let openCalendarTaskModelSpec = MonthSpec(
            file: "ios/DayDo/App/AppModel.swift",
            anchor: "func openCalendarTask(",
            requiredTokens: [
                "guard !hasActiveRootSheet else { return }",
                "if isMac || supportsInlineTaskDetail",
                "setInlineDetail(id, in: .calendar)",
            ],
            forbiddenTokens: []
        )
        let inlineCalendarIdSpec = MonthSpec(
            file: "ios/DayDo/App/AppModel.swift",
            // inlineTaskId and inlineCalendarTaskId share this one rule (checked below).
            anchor: "private func inlineEditable(_ id: String?) -> String?",
            requiredTokens: ["guard let id, detailTaskId != id"],
            forbiddenTokens: []
        )
        let macTaskColumnsSpec = MonthSpec(
            file: "ios/DayDo/Screens/Root/MacTaskColumns.swift",
            anchor: "var body: some View",
            requiredTokens: [
                "showsTimeline || model.inlineTaskId != nil",
                "if let taskId = model.inlineTaskId",
            ],
            forbiddenTokens: [
                "showsTimeline || model.selectedTaskId != nil",
                "if let taskId = model.selectedTaskId",
            ]
        )

        // Independent single-mutation negative examples: each starts from a valid baseline
        // and reverts exactly ONE fix, proving every rule fails on its own.
        let goodWeekRow = """
        var body: some View {
            switch style {
            case .mac: macDayCell(d)
            case .pad: padDayCell(d)
            case .phone: phoneDayCell(d)
            }
            let p = style == .phone ? "" : bar.leadingTimePrefix
            ForEach(week.overflowBadges, id: \\.column) { _ in }
        }
        """
        #expect(violations(in: goodWeekRow, spec: weekRowBodySpec).isEmpty)
        // 1a: only reverts switch style -> if fillHeight
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "switch style", with: "if fillHeight"), spec: weekRowBodySpec).isEmpty)
        // 1b: only re-adds showTrailingTime
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "let p =", with: "let showTrailingTime = true\nlet p ="), spec: weekRowBodySpec).isEmpty)
        // 1c: only re-adds eventBarSecondaryText
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "let p =", with: "_ = Palette.eventBarSecondaryText(nil)\nlet p ="), spec: weekRowBodySpec).isEmpty)
        // 1d: only drops bar.leadingTimePrefix
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "bar.leadingTimePrefix", with: "\"\""), spec: weekRowBodySpec).isEmpty)
        // 1e: only drops week.overflowBadges
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "week.overflowBadges", with: "[]"), spec: weekRowBodySpec).isEmpty)
        // 1g: only drops the phone branch (phone bars would get "10:00 " back)
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "style == .phone ? \"\" : bar.leadingTimePrefix", with: "bar.leadingTimePrefix"), spec: weekRowBodySpec).isEmpty)
        // 1f: only brings back a time prefix on compact (phone) bars
        #expect(!violations(in: goodWeekRow.replacingOccurrences(of: "style == .phone ? \"\"", with: "style == .phone ? bar.timedPrefix"), spec: weekRowBodySpec).isEmpty)
        #expect(!(try codeLines("ios/DayDo/Screens/Calendar/CalendarMonth.swift")).contains("timedPrefix"), "WeekRowBar must not carry a phone time prefix again")

        let goodPadDayCell = """
        private func padDayCell(_ d: LocalDay) -> some View {
            Text("\\(d.day)")
                .font(.system(size: CalendarMonthMetrics.padDateFontSize))
                .frame(width: CalendarMonthMetrics.padDateCircleSize)
                .accessibilityHint("hint")
        }
        """
        #expect(violations(in: goodPadDayCell, spec: padDayCellSpec).isEmpty)
        // 2a: only calls macDayCell(
        #expect(!violations(in: goodPadDayCell.replacingOccurrences(of: "Text(", with: "macDayCell(d); Text("), spec: padDayCellSpec).isEmpty)
        // 2b: only checks Platform.isMac
        #expect(!violations(in: goodPadDayCell.replacingOccurrences(of: "Text(", with: "_ = Platform.isMac; Text("), spec: padDayCellSpec).isEmpty)
        // 2c: only drops accessibilityHint
        #expect(!violations(in: goodPadDayCell.replacingOccurrences(of: ".accessibilityHint(\"hint\")", with: ""), spec: padDayCellSpec).isEmpty)

        let goodOpenCalTask = """
        private func openCalendarTask(_ id: String) {
            model.openCalendarTask(id)
        }
        """
        #expect(violations(in: goodOpenCalTask, spec: openCalendarTaskSpec).isEmpty)
        // 3a: only adds Platform.isMac split
        #expect(!violations(in: "private func openCalendarTask(_ id: String) { if Platform.isMac { model.openCalendarTask(id) } }", spec: openCalendarTaskSpec).isEmpty)
        // 3b: only assigns calendarInspectorTaskId directly
        #expect(!violations(in: "private func openCalendarTask(_ id: String) { model.calendarInspectorTaskId = id }", spec: openCalendarTaskSpec).isEmpty)

        let goodCalDispatch = """
        var body: some View {
            Group {
                if isRegular { regularBody } else { compactBody }
            }
        }
        """
        #expect(violations(in: goodCalDispatch, spec: calendarBodyDispatchSpec).isEmpty)
        // 4-dispatch-a: only drops compactBody split (merges compact back into shared inspector body)
        #expect(!violations(in: "var body: some View { Group { if isRegular { regularBody } else { regularBody } } }", spec: calendarBodyDispatchSpec).isEmpty)
        // 4-dispatch-b: only attaches inspector .accessibilityHidden(...) to the shared outer Group
        #expect(!violations(in: goodCalDispatch.replacingOccurrences(of: "Group {", with: "Group {\n.accessibilityHidden(false)"), spec: calendarBodyDispatchSpec).isEmpty)

        let goodCalBody = """
        private var regularBody: some View {
            padHeader
            if Platform.isMac, let id = model.inlineCalendarTaskId {
                TaskDetailContent(taskId: id, isInline: true, showCloseButton: true) {}
            }
            if !Platform.isMac {
                PadDetailPanel(taskId: model.inlineCalendarTaskId) { _ in }
            }
        }
        """
        #expect(violations(in: goodCalBody, spec: calendarBodyInspectorSpec).isEmpty)
        // 4a: only drops iPad PadDetailPanel overlay
        #expect(!violations(in: goodCalBody.replacingOccurrences(of: "PadDetailPanel(taskId: model.inlineCalendarTaskId) { _ in }", with: "EmptyView()"), spec: calendarBodyInspectorSpec).isEmpty)
        // 4b: only mounts iPad overlay directly from calendarInspectorTaskId
        #expect(!violations(in: goodCalBody.replacingOccurrences(of: "PadDetailPanel(taskId: model.inlineCalendarTaskId)", with: "PadDetailPanel(taskId: model.calendarInspectorTaskId)"), spec: calendarBodyInspectorSpec).isEmpty)
        // 4c: only mounts Mac inspector directly from calendarInspectorTaskId
        #expect(!violations(in: goodCalBody.replacingOccurrences(of: "if Platform.isMac, let id = model.inlineCalendarTaskId", with: "if Platform.isMac, let id = model.calendarInspectorTaskId"), spec: calendarBodyInspectorSpec).isEmpty)
        // 4d: only re-adds old iPad navigationBar toolbar
        #expect(!violations(in: goodCalBody.replacingOccurrences(of: "padHeader", with: "padHeader\nToolbarItem(placement: .topBarLeading) {}"), spec: calendarBodyInspectorSpec).isEmpty)

        let goodCompactBody = """
        private var compactBody: some View {
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) { header; content }
                ComposeFAB {}
            }
        }
        """
        #expect(violations(in: goodCompactBody, spec: calendarCompactBodySpec).isEmpty)
        // 4e: only adds .accessibilityHidden(false) to compactBody (overrides CompactTabContent hiding)
        #expect(!violations(in: goodCompactBody.replacingOccurrences(of: "ComposeFAB {}", with: "ComposeFAB {}.accessibilityHidden(false)"), spec: calendarCompactBodySpec).isEmpty)
        // 4f: only adds inspector .allowsHitTesting to compactBody
        #expect(!violations(in: goodCompactBody.replacingOccurrences(of: "ComposeFAB {}", with: "ComposeFAB {}.allowsHitTesting(true)"), spec: calendarCompactBodySpec).isEmpty)

        let goodOpenTask = """
        func openTask(_ id: String) {
            if supportsInlineTaskDetail && mountedTab == .calendar && calendarInspectorTaskId == id { return }
            detailTaskId = id
        }
        """
        #expect(violations(in: goodOpenTask, spec: openTaskCalendarSpec).isEmpty)
        // 5a: only drops the calendarInspectorTaskId == id short-circuit (would stack a duplicate sheet)
        #expect(!violations(in: "func openTask(_ id: String) { detailTaskId = id }", spec: openTaskCalendarSpec).isEmpty)
        // 5b: only replaces calendarInspectorTaskId unconditionally on iPad (would clobber an active draft)
        #expect(!violations(in: goodOpenTask.replacingOccurrences(of: "detailTaskId = id", with: "if !isMac && supportsInlineTaskDetail && mountedTab == .calendar { setInlineDetail(id, in: .calendar); return }\ndetailTaskId = id"), spec: openTaskCalendarSpec).isEmpty)

        let goodFullHeightMonth = """
        private func fullHeightEventMonth(availableHeight: CGFloat, style: MonthGridStyle) -> some View {
            let maxLanes = CalendarMonthMetrics.maxLanes(forCellHeight: 100, style: style)
            let weeks = cache.monthWeeks(maxLanes: maxLanes, inlineOverflow: true)
            EmptyView()
        }
        """
        #expect(violations(in: goodFullHeightMonth, spec: fullHeightEventMonthSpec).isEmpty)
        // 5c: only drops inlineOverflow: true from CalendarScreen.fullHeightEventMonth
        #expect(!violations(in: goodFullHeightMonth.replacingOccurrences(of: ", inlineOverflow: true", with: ""), spec: fullHeightEventMonthSpec).isEmpty)

        let goodWidgetDeepLink = """
        private func showCalendarFromWidget(day: LocalDay?, dayView: Bool) {
            if !isMac && tab != .calendar { setInlineDetail(nil, in: .calendar) }
            calendarNavigationOpensDayView = dayView
        }
        """
        #expect(violations(in: goodWidgetDeepLink, spec: widgetDayDeepLinkSpec).isEmpty)
        // clearing unconditionally would drop the draft of an inspector the user is editing now
        #expect(!violations(in: goodWidgetDeepLink.replacingOccurrences(of: "if !isMac && tab != .calendar", with: "if !isMac"), spec: widgetDayDeepLinkSpec).isEmpty)
        // 5e: only drops clearing calendarInspectorTaskId on iPad widget day deep link
        #expect(!violations(in: goodWidgetDeepLink.replacingOccurrences(of: "if !isMac && tab != .calendar { setInlineDetail(nil, in: .calendar) }", with: "tab = .calendar"), spec: widgetDayDeepLinkSpec).isEmpty)
        // a plain date link must reset the day-view intent, or a stale "+N" would leak into it
        #expect(!violations(in: goodWidgetDeepLink.replacingOccurrences(of: "calendarNavigationOpensDayView = dayView", with: "if dayView { calendarNavigationOpensDayView = true }"), spec: widgetDayDeepLinkSpec).isEmpty)

        let goodOpenCalModel = """
        func openCalendarTask(_ id: String) {
            guard !hasActiveRootSheet else { return }
            if isMac || supportsInlineTaskDetail { setInlineDetail(id, in: .calendar) }
        }
        """
        #expect(violations(in: goodOpenCalModel, spec: openCalendarTaskModelSpec).isEmpty)
        // 6a: only drops active-sheet guard
        #expect(!violations(in: goodOpenCalModel.replacingOccurrences(of: "guard !hasActiveRootSheet else { return }", with: ""), spec: openCalendarTaskModelSpec).isEmpty)
        // 6b: only gates on isMac (dropping iPad regular)
        #expect(!violations(in: goodOpenCalModel.replacingOccurrences(of: "if isMac || supportsInlineTaskDetail", with: "if isMac"), spec: openCalendarTaskModelSpec).isEmpty)

        let goodInlineCalId = """
        private func inlineEditable(_ id: String?) -> String? {
            guard let id, detailTaskId != id else { return nil }
            return id
        }
        """
        #expect(violations(in: goodInlineCalId, spec: inlineCalendarIdSpec).isEmpty)
        // 7a: only drops detailTaskId != id guard
        #expect(!violations(in: "private func inlineEditable(_ id: String?) -> String? { id }", spec: inlineCalendarIdSpec).isEmpty)
        let appModel = try codeLines("ios/DayDo/App/AppModel.swift")
        #expect(appModel.contains("var inlineCalendarTaskId: String? { inlineEditable(calendarInspectorTaskId) }"))
        #expect(appModel.contains("var inlineTaskId: String? { inlineEditable(selectedTaskId) }"))

        let goodMacCols = """
        var body: some View {
            if showsTimeline || model.inlineTaskId != nil {
                if let taskId = model.inlineTaskId { _ = taskId }
            }
        }
        """
        #expect(violations(in: goodMacCols, spec: macTaskColumnsSpec).isEmpty)
        // 8a: only mounts editor from selectedTaskId
        #expect(!violations(in: goodMacCols.replacingOccurrences(of: "if let taskId = model.inlineTaskId", with: "if let taskId = model.selectedTaskId"), spec: macTaskColumnsSpec).isEmpty)
        // 8b: only checks selectedTaskId in outer visibility condition
        #expect(!violations(in: goodMacCols.replacingOccurrences(of: "model.inlineTaskId != nil", with: "model.selectedTaskId != nil"), spec: macTaskColumnsSpec).isEmpty)

        let specs = [
            weekRowBodySpec,
            padDayCellSpec,
            openCalendarTaskSpec,
            calendarBodyDispatchSpec,
            calendarBodyInspectorSpec,
            calendarCompactBodySpec,
            openTaskCalendarSpec,
            fullHeightEventMonthSpec,
            widgetDayDeepLinkSpec,
            openCalendarTaskModelSpec,
            inlineCalendarIdSpec,
            macTaskColumnsSpec,
        ]
        var offenses: [String] = []
        for spec in specs {
            let source = try codeLines(spec.file)
            let issues = violations(in: source, spec: spec)
            if !issues.isEmpty {
                offenses.append("\(spec.file) [\(spec.anchor)]: \(issues.joined(separator: ", "))")
            }
        }
        #expect(offenses.isEmpty, "Regular month calendar / inspector guards failed:\n\(offenses.joined(separator: "\n"))")
    }

    /// Guards T5 iPad regular list mode (full-width top mini-month + flat agenda),
    /// TimeGrid/WeekAgenda proportions and eventBar roles, Year weekday headers on regular width,
    /// shared TimeGridDrag visual block sizing, Viewport mode-switch alignment, and shared
    /// flat date-role / PadDayMarker helpers.
    @Test func regularCalendarListModesAndYearGuards() throws {
        struct ModeSpec {
            var file: String
            var anchor: String
            var innerAnchor: String? = nil
            var requiredTokens: [String]
            var forbiddenTokens: [String]
        }

        func extractBlock(startingAt anchor: String, in source: String) -> String? {
            guard let anchorRange = source.range(of: anchor) else { return nil }
            guard let openBrace = source[anchorRange.lowerBound...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openBrace
            while idx < source.endIndex {
                let ch = source[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(source[anchorRange.lowerBound...idx])
                        }
                    }
                }
                idx = source.index(after: idx)
            }
            return nil
        }

        func extractCaseSlice(startingAt marker: String, endingAt endMarker: String, in source: String) -> String? {
            guard let start = source.range(of: marker)?.lowerBound else { return nil }
            guard let end = source[start...].range(of: endMarker)?.lowerBound else { return nil }
            return String(source[start..<end])
        }

        func violations(in source: String, spec: ModeSpec) -> [String] {
            guard var block = extractBlock(startingAt: spec.anchor, in: source) else {
                return ["missing anchor '\(spec.anchor)'"]
            }
            if spec.anchor == "@ViewBuilder var content: some View", let inner = spec.innerAnchor {
                if inner == "case .week, .threeDay, .day:" {
                    guard let start = block.range(of: inner)?.lowerBound else {
                        return ["missing slice '\(inner)' inside content"]
                    }
                    block = String(block[start...])
                } else {
                    guard let slice = extractCaseSlice(startingAt: "case .list:", endingAt: "case .year:", in: block) else {
                        return ["missing case .list: slice inside content"]
                    }
                    guard let nested = extractBlock(startingAt: inner, in: slice) else {
                        return ["missing inner anchor '\(inner)'"]
                    }
                    block = nested
                }
            } else if let inner = spec.innerAnchor {
                guard let nested = extractBlock(startingAt: inner, in: block) else {
                    return ["missing inner anchor '\(inner)'"]
                }
                block = nested
            }
            var issues: [String] = []
            for token in spec.requiredTokens where !block.contains(token) {
                issues.append("missing \(token)")
            }
            for token in spec.forbiddenTokens where block.contains(token) {
                issues.append("uses \(token)")
            }
            return issues
        }

        let listRegularBranchSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "@ViewBuilder var content: some View",
            innerAnchor: "if isRegular",
            requiredTokens: ["padList"],
            forbiddenTokens: ["stackedList", "geo.size.width >= 720", ".frame(width: 360)"]
        )
        let listCompactBranchSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "@ViewBuilder var content: some View",
            innerAnchor: "} else {",
            requiredTokens: ["stackedList"],
            forbiddenTokens: ["padList"]
        )
        let padListSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private var padList: some View",
            requiredTokens: ["dateGrid", "Palette.separator", "ScrollView", "padAgenda"],
            forbiddenTokens: ["HStack(", "cardAgenda", ".frame(width: 360)"]
        )
        let padAgendaSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private var padAgenda: some View",
            requiredTokens: ["AgendaRow(", "flatPadStyle: true"],
            forbiddenTokens: ["Palette.card", "RoundedRectangle(", ".card("]
        )
        let modeSwitchSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private func setMode(",
            requiredTokens: ["viewport.switchingMode(to: targetMode)"],
            forbiddenTokens: []
        )
        // Widget "+N" deep link must reach the day view: the pending day lands through Viewport.landing with the intent flag.
        let deepLinkLandingSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "private func applyPendingCalendarDay(",
            requiredTokens: [
                "viewport.landing(on: day, dayView: model.calendarNavigationOpensDayView",
                "modeRaw = next.mode.rawValue",
            ],
            forbiddenTokens: []
        )
        let timeGridCacheCallSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
            anchor: "@ViewBuilder var content: some View",
            innerAnchor: "case .week, .threeDay, .day:",
            requiredTokens: [
                "TimeGrid.blockMinDuration(isRegular: isRegular)",
                "minDuration: timeGridMinDuration",
                "tapDay: openDayView",
            ],
            forbiddenTokens: []
        )
        let agendaPadRowSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarAgenda.swift",
            anchor: "private var padBody: some View",
            requiredTokens: [
                "Palette.flatRowDone",
                "Palette.flatRowSecondary",
                "Palette.flatRowTertiary",
                "Palette.separatorSoft",
                "AgendaText.color(",
                "flat: true",
                "frame(width: 3)",
                "size: 18",
            ],
            forbiddenTokens: [".opacity(", "Platform.isMac", ".card(", "Palette.card", "flat: false"]
        )
        let agendaTextSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarAgenda.swift",
            anchor: "enum AgendaText",
            requiredTokens: ["Palette.flatRowDateColor(", "displayDay: day"],
            forbiddenTokens: ["Palette.flatRowOverdue", "Palette.flatRowAccentText("]
        )
        let dateGridSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarDateGrid.swift",
            anchor: "var body: some View",
            requiredTokens: [
                "minHeight: 44",
                "if progress == 0 && idx / 7 != selectedRow {",
                "Color.clear",
                ".frame(height: rowH)",
                ".allowsHitTesting(false)",
                ".accessibilityHidden(true)",
                "CalendarDayCell(",

            ],
            forbiddenTokens: ["let rowH: CGFloat = 50"]
        )
        let dateCellSharedMarkerSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarDateGrid.swift",
            anchor: "struct CalendarDayCell: View, Equatable",
            requiredTokens: ["PadDayMarker("],
            forbiddenTokens: ["Circle().strokeBorder(accent.color"]
        )
        let monthSharedMarkerSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarMonth.swift",
            anchor: "private func padDayCell(",
            requiredTokens: ["PadDayMarker("],
            forbiddenTokens: ["Circle().strokeBorder(accent.color"]
        )
        let timeGridSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/TimeGrid.swift",
            anchor: "struct TimeGrid: View",
            requiredTokens: [
                "static func hourHeight(isRegular: Bool) -> CGFloat { isRegular ? 52 : 56 }",
                "static func blockMinDuration(isRegular: Bool) -> Int",
                "isRegular && !Platform.isMac",
                "TimeGridDrag.stepMinutes",
                "TimeGridDrag.blockHeight(",
                "TimeGridDrag.minVisualDuration(",
                "minDuration: blockMinDuration",
                "DateText.range(s, separator: \"-\")",
                "Palette.eventBarFill",
                "Palette.eventBarText",
                "Palette.eventBarSecondaryText",
                "Palette.eventBarStripe",
            ],
            forbiddenTokens: ["isRegular ? 64", "Palette.listColor(", "TimeGridDrag.minBlockHeight"]
        )
        let timeGridHitTestSpec = ModeSpec(
            file: "DayDoCore/Sources/DayDoCore/Domain/TimeGridDrag.swift",
            anchor: "public static func hitTestBlock(",
            requiredTokens: [
                "minDuration: Int = stepMinutes",
                "DayLayout.blocks(for: tasks, on: day, minDuration: minDuration)",
                "blockHeight(durationMinutes: b.end - b.start, hourHeight: hourHeight)",
            ],
            forbiddenTokens: ["DayLayout.blocks(for: tasks, on: day)"]
        )
        let weekAgendaSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/WeekAgendaGrid.swift",
            anchor: "struct WeekAgendaGrid: View",
            requiredTokens: [
                "let bottomPad: CGFloat = Platform.isMac ? 96 : (isRegular ? 84 : 170)",
                "Palette.eventBarFill",
                "Palette.eventBarText",
                "Palette.eventBarSecondaryText",
                "Palette.eventBarStripe",
            ],
            forbiddenTokens: [
                "let bottomPad: CGFloat = isRegular ? 12",
                "let bottomPad: CGFloat = isRegular ? 96",
                "Palette.listColor(",
            ]
        )
        let yearGridSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarYear.swift",
            anchor: "struct YearGrid: View",
            requiredTokens: ["alignment: isRegular ? .top : .center"],
            forbiddenTokens: ["Platform.isMac"]
        )
        let yearCellSpec = ModeSpec(
            file: "ios/DayDo/Screens/Calendar/CalendarYear.swift",
            anchor: "struct YearMonthCell: View, Equatable",
            requiredTokens: ["if isRegular"],
            forbiddenTokens: ["Platform.isMac"]
        )

        // Independent single-mutation negative examples: each starts from a valid baseline
        // and reverts one rule so every guard is proven non-hollow.
        let goodListCase = """
        @ViewBuilder var content: some View {
            switch mode {
            case .list:
                if isRegular {
                    padList
                } else {
                    ScrollView { stackedList }
                }
            case .year:
                EmptyView()
            }
        }
        """
        #expect(violations(in: goodListCase, spec: listRegularBranchSpec).isEmpty)
        #expect(violations(in: goodListCase, spec: listCompactBranchSpec).isEmpty)
        // Branch swap (regular gets stackedList, compact gets padList) fails BOTH branch specs.
        let swappedListCase = """
        @ViewBuilder var content: some View {
            switch mode {
            case .list:
                if isRegular {
                    ScrollView { stackedList }
                } else {
                    padList
                }
            case .year:
                EmptyView()
            }
        }
        """
        #expect(!violations(in: swappedListCase, spec: listRegularBranchSpec).isEmpty)
        #expect(!violations(in: swappedListCase, spec: listCompactBranchSpec).isEmpty)
        // Re-adding side-by-side 720 / 360 in regular branch fails.
        #expect(!violations(in: goodListCase.replacingOccurrences(of: "padList", with: "if geo.size.width >= 720 { padList }"), spec: listRegularBranchSpec).isEmpty)
        #expect(!violations(in: goodListCase.replacingOccurrences(of: "padList", with: "dateGrid.frame(width: 360); padList"), spec: listRegularBranchSpec).isEmpty)

        let goodPadList = "private var padList: some View { VStack { dateGrid; Rectangle().fill(Palette.separator); ScrollView { padAgenda } } }"
        #expect(violations(in: goodPadList, spec: padListSpec).isEmpty)
        #expect(!violations(in: goodPadList.replacingOccurrences(of: "VStack {", with: "HStack(spacing: 20) {"), spec: padListSpec).isEmpty)
        #expect(!violations(in: goodPadList.replacingOccurrences(of: "padAgenda", with: "cardAgenda"), spec: padListSpec).isEmpty)

        let goodPadAgenda = "private var padAgenda: some View { VStack { AgendaRow(task: t, day: sel, flatPadStyle: true) } }"
        #expect(violations(in: goodPadAgenda, spec: padAgendaSpec).isEmpty)
        #expect(!violations(in: goodPadAgenda.replacingOccurrences(of: "VStack {", with: "VStack { }.background(Palette.card); VStack {"), spec: padAgendaSpec).isEmpty)
        #expect(!violations(in: goodPadAgenda.replacingOccurrences(of: "flatPadStyle: true", with: "flatPadStyle: false"), spec: padAgendaSpec).isEmpty)

        let goodModeSwitch = "private func setMode(_ targetMode: CalMode) { let next = viewport.switchingMode(to: targetMode); modeRaw = next.mode.rawValue }"
        #expect(violations(in: goodModeSwitch, spec: modeSwitchSpec).isEmpty)
        #expect(!violations(in: "private func setMode(_ targetMode: CalMode) { modeRaw = targetMode.rawValue }", spec: modeSwitchSpec).isEmpty)

        let goodDeepLinkLanding = "private func applyPendingCalendarDay() { let next = viewport.landing(on: day, dayView: model.calendarNavigationOpensDayView, overview: Self.overviewMode); if next.mode != mode { modeRaw = next.mode.rawValue } }"
        #expect(violations(in: goodDeepLinkLanding, spec: deepLinkLandingSpec).isEmpty)
        #expect(!violations(in: goodDeepLinkLanding.replacingOccurrences(of: "dayView: model.calendarNavigationOpensDayView", with: "dayView: false"), spec: deepLinkLandingSpec).isEmpty)

        let goodTimeGridCacheCall = """
        @ViewBuilder var content: some View {
            switch mode {
            case .week, .threeDay, .day:
                let timeGridMinDuration = TimeGrid.blockMinDuration(isRegular: isRegular)
                let _ = cache.timeGridData(days: days, tasks: tasks, minDuration: timeGridMinDuration)
                TimeGrid(tapDay: openDayView)
            }
        }
        """
        #expect(violations(in: goodTimeGridCacheCall, spec: timeGridCacheCallSpec).isEmpty)
        #expect(!violations(in: goodTimeGridCacheCall.replacingOccurrences(of: ", minDuration: timeGridMinDuration", with: ""), spec: timeGridCacheCallSpec).isEmpty)
        #expect(!violations(in: goodTimeGridCacheCall.replacingOccurrences(of: "tapDay: openDayView", with: "tapDay: { d in selected = d }"), spec: timeGridCacheCallSpec).isEmpty)

        let goodAgendaPadRow = """
        private var padBody: some View {
            TaskCheckbox(done: isDone, priority: task.priority, size: 18)
            Text(task.title).foregroundStyle(Palette.flatRowDone)
            Text(task.content).foregroundStyle(Palette.flatRowSecondary)
            Text(time).foregroundStyle(AgendaText.color(task, on: day, today: model.today, accent: accent, flat: true, isDone: isDone))
            Text(project.name).foregroundStyle(Palette.flatRowTertiary)
            Rectangle().fill(Palette.separatorSoft)
            Rectangle().frame(width: 3)
        }
        """
        #expect(violations(in: goodAgendaPadRow, spec: agendaPadRowSpec).isEmpty)
        #expect(!violations(in: goodAgendaPadRow.replacingOccurrences(of: "flat: true", with: "flat: false"), spec: agendaPadRowSpec).isEmpty)
        #expect(!violations(in: goodAgendaPadRow.replacingOccurrences(of: "Rectangle().frame(width: 3)", with: "Rectangle().frame(width: 3).opacity(0.75)"), spec: agendaPadRowSpec).isEmpty)
        #expect(!violations(in: goodAgendaPadRow.replacingOccurrences(of: "Palette.flatRowTertiary", with: "Palette.textTertiary"), spec: agendaPadRowSpec).isEmpty)

        let goodAgendaText = """
        enum AgendaText {
            static func color() {
                _ = Palette.flatRowDateColor(for: t, isDone: done, today: today, displayDay: day, accent: accent)
            }
        }
        """
        #expect(violations(in: goodAgendaText, spec: agendaTextSpec).isEmpty)
        #expect(!violations(in: goodAgendaText.replacingOccurrences(of: "displayDay: day, ", with: ""), spec: agendaTextSpec).isEmpty)
        #expect(!violations(in: "enum AgendaText { static func color() { _ = Palette.flatRowDateColor(displayDay: day); _ = Palette.flatRowOverdue } }", spec: agendaTextSpec).isEmpty)

        let goodDateGrid = """
        var body: some View {
            let rowH: CGFloat = isRegular ? 44 : 50
            if progress == 0 && idx / 7 != selectedRow {
                Color.clear
                    .frame(height: rowH)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                CalendarDayCell()
            }
            EmptyView().frame(maxWidth: .infinity, minHeight: 44)
        }
        """
        #expect(violations(in: goodDateGrid, spec: dateGridSpec).isEmpty)
        #expect(!violations(in: goodDateGrid.replacingOccurrences(of: "if progress == 0 && idx / 7 != selectedRow {", with: "if false {"), spec: dateGridSpec).isEmpty)
        #expect(!violations(in: goodDateGrid.replacingOccurrences(of: "Color.clear", with: "EmptyView()"), spec: dateGridSpec).isEmpty)
        #expect(!violations(in: goodDateGrid.replacingOccurrences(of: ".allowsHitTesting(false)", with: ".allowsHitTesting(true)"), spec: dateGridSpec).isEmpty)
        #expect(!violations(in: goodDateGrid.replacingOccurrences(of: ".accessibilityHidden(true)", with: ".accessibilityHidden(false)"), spec: dateGridSpec).isEmpty)
        #expect(!violations(in: goodDateGrid.replacingOccurrences(of: "minHeight: 44", with: "minHeight: 22"), spec: dateGridSpec).isEmpty)
        #expect(!violations(in: goodDateGrid.replacingOccurrences(of: "let rowH: CGFloat = isRegular ? 44 : 50", with: "let rowH: CGFloat = 50"), spec: dateGridSpec).isEmpty)

        let goodDateCell = "struct CalendarDayCell: View, Equatable { var body: some View { PadDayMarker(day: day.day, isSelected: isSelected, isToday: isToday) } }"
        #expect(violations(in: goodDateCell, spec: dateCellSharedMarkerSpec).isEmpty)
        #expect(!violations(in: "struct CalendarDayCell: View, Equatable { var body: some View { Circle().strokeBorder(accent.color, lineWidth: 1.5) } }", spec: dateCellSharedMarkerSpec).isEmpty)

        let goodMonthCell = "private func padDayCell(_ d: LocalDay) -> some View { PadDayMarker(day: d.day, isSelected: isSelected, isToday: isToday) }"
        #expect(violations(in: goodMonthCell, spec: monthSharedMarkerSpec).isEmpty)
        #expect(!violations(in: "private func padDayCell(_ d: LocalDay) -> some View { Circle().strokeBorder(accent.color, lineWidth: 1.5) }", spec: monthSharedMarkerSpec).isEmpty)

        let goodTimeGrid = """
        struct TimeGrid: View {
            static func hourHeight(isRegular: Bool) -> CGFloat { isRegular ? 52 : 56 }
            static func blockMinDuration(isRegular: Bool) -> Int {
                (isRegular && !Platform.isMac) ? TimeGridDrag.minVisualDuration(hourHeight: 52) : TimeGridDrag.stepMinutes
            }
            var body: some View {
                _ = TimeGridDrag.hitTestBlock(minDuration: blockMinDuration)
                _ = TimeGridDrag.blockHeight(durationMinutes: 15, hourHeight: 52)
                _ = DateText.range(s, separator: "-")
                _ = Palette.eventBarFill(nil)
                _ = Palette.eventBarText(nil)
                _ = Palette.eventBarSecondaryText(nil)
                _ = Palette.eventBarStripe(nil)
            }
        }
        """
        #expect(violations(in: goodTimeGrid, spec: timeGridSpec).isEmpty)
        #expect(!violations(in: goodTimeGrid.replacingOccurrences(of: "isRegular ? 52 : 56", with: "isRegular ? 64 : 56"), spec: timeGridSpec).isEmpty)
        #expect(!violations(in: goodTimeGrid.replacingOccurrences(of: "isRegular && !Platform.isMac", with: "isRegular"), spec: timeGridSpec).isEmpty)
        #expect(!violations(in: goodTimeGrid.replacingOccurrences(of: "minDuration: blockMinDuration", with: ""), spec: timeGridSpec).isEmpty)
        #expect(!violations(in: goodTimeGrid.replacingOccurrences(of: "TimeGridDrag.blockHeight(durationMinutes: 15, hourHeight: 52)", with: "TimeGridDrag.minBlockHeight"), spec: timeGridSpec).isEmpty)
        #expect(!violations(in: goodTimeGrid.replacingOccurrences(of: "Palette.eventBarFill(nil)", with: "Palette.listColor(nil).opacity(0.3)"), spec: timeGridSpec).isEmpty)

        let goodHitTest = """
        public static func hitTestBlock(hourHeight: Double, minDuration: Int = stepMinutes) -> BlockHit? {
            let blocks = DayLayout.blocks(for: tasks, on: day, minDuration: minDuration)
            let bh = blockHeight(durationMinutes: b.end - b.start, hourHeight: hourHeight)
            return nil
        }
        """
        #expect(violations(in: goodHitTest, spec: timeGridHitTestSpec).isEmpty)
        #expect(!violations(in: goodHitTest.replacingOccurrences(of: ", minDuration: minDuration", with: ""), spec: timeGridHitTestSpec).isEmpty)

        let goodWeekAgenda = """
        struct WeekAgendaGrid: View {
            var body: some View {
                let bottomPad: CGFloat = Platform.isMac ? 96 : (isRegular ? 84 : 170)
                _ = Palette.eventBarFill(nil)
                _ = Palette.eventBarText(nil)
                _ = Palette.eventBarSecondaryText(nil)
                _ = Palette.eventBarStripe(nil)
            }
        }
        """
        #expect(violations(in: goodWeekAgenda, spec: weekAgendaSpec).isEmpty)
        #expect(!violations(in: goodWeekAgenda.replacingOccurrences(of: "Platform.isMac ? 96 : (isRegular ? 84 : 170)", with: "isRegular ? 12 : 170"), spec: weekAgendaSpec).isEmpty)
        #expect(!violations(in: goodWeekAgenda.replacingOccurrences(of: "Platform.isMac ? 96 : (isRegular ? 84 : 170)", with: "isRegular ? 96 : 170"), spec: weekAgendaSpec).isEmpty)
        #expect(!violations(in: goodWeekAgenda.replacingOccurrences(of: "Platform.isMac ? 96", with: "Platform.isMac ? 84"), spec: weekAgendaSpec).isEmpty)
        #expect(!violations(in: goodWeekAgenda.replacingOccurrences(of: "isRegular ? 84", with: "isRegular ? 12"), spec: weekAgendaSpec).isEmpty)
        #expect(!violations(in: goodWeekAgenda.replacingOccurrences(of: "Palette.eventBarFill(nil)", with: "Palette.listColor(nil).opacity(0.16)"), spec: weekAgendaSpec).isEmpty)

        let goodYearGrid = "struct YearGrid: View { var body: some View { let a = alignment: isRegular ? .top : .center } }"
        #expect(violations(in: goodYearGrid, spec: yearGridSpec).isEmpty)
        #expect(!violations(in: goodYearGrid.replacingOccurrences(of: "isRegular", with: "Platform.isMac"), spec: yearGridSpec).isEmpty)

        let goodYearCell = "struct YearMonthCell: View, Equatable { var body: some View { if isRegular { EmptyView() } } }"
        #expect(violations(in: goodYearCell, spec: yearCellSpec).isEmpty)
        #expect(!violations(in: goodYearCell.replacingOccurrences(of: "if isRegular", with: "if Platform.isMac"), spec: yearCellSpec).isEmpty)

        let specs = [
            listRegularBranchSpec,
            listCompactBranchSpec,
            padListSpec,
            padAgendaSpec,
            modeSwitchSpec,
            deepLinkLandingSpec,
            timeGridCacheCallSpec,
            agendaPadRowSpec,
            agendaTextSpec,
            dateGridSpec,
            dateCellSharedMarkerSpec,
            monthSharedMarkerSpec,
            timeGridSpec,
            timeGridHitTestSpec,
            weekAgendaSpec,
            yearGridSpec,
            yearCellSpec,
        ]
        var offenses: [String] = []
        for spec in specs {
            let source = try codeLines(spec.file)
            let issues = violations(in: source, spec: spec)
            if !issues.isEmpty {
                let label = spec.innerAnchor.map { "\(spec.anchor) -> \($0)" } ?? spec.anchor
                offenses.append("\(spec.file) [\(label)]: \(issues.joined(separator: ", "))")
            }
        }
        #expect(offenses.isEmpty, "Regular calendar list/modes/year guards failed:\n\(offenses.joined(separator: "\n"))")
    }

    /// Guards T7 Mac density: Mac text renders at real size (the old global 0.86 factor made
    /// task titles 12pt); the Mac task row uses real-size text and gives the title the width
    /// before date / countdown / list name (fixedSize metadata hid titles at 130%); Mac
    /// list-column and calendar-sidebar rows are 36pt with the neutral navSelection fill; the
    /// Mac sidebar mini month reuses the iPhone CalendarDayCell (with event dots and the
    /// `yearDay.` handles the verify skill drives) without changing the iPhone cell size.
    @Test func macRealSizeTextAndDensityGuards() throws {
        struct Rule {
            var file: String
            var anchor: String
            var end: String?
            var required: [String]
            var forbidden: [String]
            /// Single reverts that must each break the rule: (original, reverted).
            var reverts: [(String, String)]
        }
        func slice(_ source: String, _ rule: Rule) -> String? {
            guard let start = source.range(of: rule.anchor)?.lowerBound else { return nil }
            let end = rule.end.flatMap { source[start...].range(of: $0)?.lowerBound } ?? source.endIndex
            return String(source[start..<end])
        }
        func violations(_ source: String, _ rule: Rule) -> [String] {
            guard let block = slice(source, rule) else { return ["missing anchor '\(rule.anchor)'"] }
            return rule.required.filter { !block.contains($0) }.map { "missing \($0)" }
                + rule.forbidden.filter { block.contains($0) }.map { "uses \($0)" }
        }

        let rules = [
            Rule(
                file: "ios/DayDo/App/DayDoApp.swift",
                anchor: ".appTextScale(",
                end: "\n",
                required: [".appTextScale(model.textScale)"],
                forbidden: ["0.86", "Platform.isMac"],
                reverts: [(".appTextScale(model.textScale)", ".appTextScale(model.textScale.map { $0 * (Platform.isMac ? 0.86 : 1) })")]
            ),
            Rule(
                file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
                anchor: "private var macBody: some View",
                end: "private var padBody: some View",
                required: [
                    "TitleTrailingRowLayout(spacing: 12)",
                    "systemImage: \"list.bullet\").labelStyle(MetaLabel()).fixedSize()",
                    ".txt(15, isSelected ? .medium : .regular)",
                    "Text(firstLine(task.content)).txt(13)",
                    "Text(line).txt(13).monospacedDigit()",
                    "Text(project.name).txt(12)",
                    "isSelected ? Palette.navSelection : .clear",
                ],
                forbidden: [".fixedSize(horizontal: true", "isSelected ? accent.soft"],
                reverts: [
                    ("TitleTrailingRowLayout(spacing: 12)", "HStack(alignment: .top, spacing: 12)"),
                    ("labelStyle(MetaLabel()).fixedSize()", "labelStyle(MetaLabel())"),
                    (".txt(15, isSelected ? .medium : .regular)", ".txt(14, .medium)"),
                    ("Text(firstLine(task.content)).txt(13)", "Text(firstLine(task.content)).txt(12)"),
                    ("Text(line).txt(13).monospacedDigit()", "Text(line).txt(12, .medium)"),
                    ("Text(line).txt(13).monospacedDigit()", "Text(line).txt(13)"),
                    ("Text(project.name).txt(12)", "Text(project.name).txt(11)"),
                ]
            ),
            Rule(
                file: "ios/DayDo/Screens/Drawer/DrawerView.swift",
                anchor: "func row(icon: some View",
                end: "func folderRow(",
                required: ["minHeight: Platform.isMac ? 36 : 46", "Platform.isMac ? Palette.navSelection : accent.soft"],
                forbidden: [],
                reverts: [
                    ("minHeight: Platform.isMac ? 36 : 46", "minHeight: Platform.isMac ? 32 : 46"),
                    ("Platform.isMac ? Palette.navSelection : accent.soft", "accent.soft"),
                ]
            ),
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarMacSidebar.swift",
                anchor: "struct CalendarMacSidebar: View",
                end: nil,
                required: [
                    "CalendarDayCell(",
                    "metrics: .macSidebar",
                    "dotColors: dayDotColors[d]",
                    ".accessibilityIdentifier(\"yearDay.",
                    ".frame(height: 36)",
                    "on ? Palette.navSelection : .clear",
                ],
                forbidden: ["YearMonthCell(", ".frame(height: 28)", "accent.soft"],
                reverts: [
                    ("CalendarDayCell(", "YearMonthCell("),
                    ("dotColors: dayDotColors[d]", "dotColors: []"),
                    (".accessibilityIdentifier(\"yearDay.", ".accessibilityLabel(\"day."),
                    (".frame(height: 36)", ".frame(height: 28)"),
                    ("on ? Palette.navSelection : .clear", "on ? accent.soft : .clear"),
                ]
            ),
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
                anchor: "CalendarMacSidebar(",
                end: "openMonth:",
                required: ["selected: sel", "dayDotColors: cache.dayDotColors("],
                forbidden: [],
                reverts: [("dayDotColors: cache.dayDotColors(", "dayDotColors: [:], unused: cache.dayDotColors(")]
            ),
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarDateGrid.swift",
                anchor: "struct CalendarDayCell: View, Equatable",
                end: "var body: some View",
                required: [
                    "static let phone = Metrics(numberSize: 17, circleSize: 38, dotSpacing: 3, rowHeight: 50)",
                    "var metrics: Metrics = .phone",
                ],
                forbidden: [],
                reverts: [("numberSize: 17, circleSize: 38", "numberSize: 15, circleSize: 38")]
            ),
        ]

        var offenses: [String] = []
        for rule in rules {
            let source = try codeLines(rule.file)
            let issues = violations(source, rule)
            if !issues.isEmpty { offenses.append("\(rule.file): \(issues.joined(separator: ", "))") }

            // Each single revert, applied to the real source, must break the rule on its own.
            for (original, reverted) in rule.reverts {
                let mutated = source.replacingOccurrences(of: original, with: reverted)
                #expect(mutated != source, "\(rule.file): revert '\(original)' did not apply; update this guard")
                #expect(!violations(mutated, rule).isEmpty, "\(rule.file): guard misses revert '\(original)' -> '\(reverted)'")
            }
        }
        #expect(offenses.isEmpty, "Mac real-size text / density guards failed:\n\(offenses.joined(separator: "\n"))")
    }

    /// Guards T6 home-screen calendar widgets: Large/XL month widget uses MonthLayout's
    /// inline overflow (never reserves a separate footer row or hides multi-day bars under +N)
    /// and WidgetPalette.eventBar roles; the medium 月曆＋今天 widget reuses WidgetCalendarData
    /// builders, WidgetPalette.eventBarStripe, and registers as `.systemMedium` on CalendarProvider.
    @Test func calendarWidgetInlineOverflowAndEventBarRoleGuards() throws {
        struct WidgetSpec {
            var file: String
            var anchor: String
            var requiredTokens: [String]
            var forbiddenTokens: [String]
        }

        func extractBlock(startingAt anchor: String, in source: String) -> String? {
            guard let anchorRange = source.range(of: anchor) else { return nil }
            guard let openBrace = source[anchorRange.lowerBound...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var inString = false
            var escaped = false
            var idx = openBrace
            while idx < source.endIndex {
                let ch = source[idx]
                if inString {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inString = false
                    }
                } else {
                    if ch == "\"" {
                        inString = true
                    } else if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            return String(source[anchorRange.lowerBound...idx])
                        }
                    }
                }
                idx = source.index(after: idx)
            }
            return nil
        }

        func violations(in source: String, spec: WidgetSpec) -> [String] {
            guard let block = extractBlock(startingAt: spec.anchor, in: source) else {
                return ["missing anchor '\(spec.anchor)'"]
            }
            var issues: [String] = []
            for token in spec.requiredTokens where !block.contains(token) {
                issues.append("missing \(token)")
            }
            for token in spec.forbiddenTokens where block.contains(token) {
                issues.append("uses \(token)")
            }
            return issues
        }

        let monthGridSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/CalendarWidgetView.swift",
            anchor: "private func monthGrid(",
            requiredTokens: [
                "CalendarMonthWidgetMetrics.resolve(",
                "metrics.fittingLanes(containerHeight: containerGeo.size.height, weekCount: weekCount)",
                "data.monthLayout(maxLanes: maxLanes, inlineOverflow: true)",
            ],
            forbiddenTokens: [
                "inlineOverflow: false",
                "fittingTwoWeekLanes(",
            ]
        )
        let monthWeekSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/CalendarWidgetView.swift",
            anchor: "private struct WidgetCalendarWeekView: View",
            requiredTokens: [
                "week.overflowBadges",
                "WidgetDeepLink.calendar(day).url",
                "WidgetDeepLink.dayView(day).url",
                ".widgetBarFill(.chip",
                "WidgetPalette.eventBarText(",
                ".widgetBarFill(.stripe",
            ],
            forbiddenTokens: [
                "week.overflow.keys",
                "WidgetPalette.listColor(",
                "WidgetPalette.tintedListText(",
            ]
        )
        // Each "+N" entry of the month widget (date header badge, inline lane badge) opens the day view on its own.
        let headerOverflowSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/CalendarWidgetView.swift",
            anchor: "if let headerBadge {",
            requiredTokens: ["WidgetDeepLink.dayView(day).url"],
            forbiddenTokens: ["WidgetDeepLink.calendar(day).url"]
        )
        let laneOverflowSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/CalendarWidgetView.swift",
            anchor: "ForEach(week.overflowBadges, id: \\.column) { badge in",
            requiredTokens: ["WidgetDeepLink.dayView(day).url"],
            forbiddenTokens: ["WidgetDeepLink.calendar(day).url"]
        )
        let monthAgendaMiniMonthSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/MonthAgendaWidgetView.swift",
            anchor: "private func miniMonthPane(",
            requiredTokens: [".frame(height: metrics.dayRowHeight)"],
            forbiddenTokens: ["Spacer("]
        )
        let monthAgendaPaneSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/MonthAgendaWidgetView.swift",
            anchor: "private func todayAgendaPane(",
            requiredTokens: [
                "data.todayEvents.prefix(Metrics.agendaRows)",
                ".frame(height: metrics.itemRowHeight)",
            ],
            // < 4.5:1 on the dark widget background
            forbiddenTokens: ["WidgetPalette.textMuted"]
        )
        let monthAgendaViewSpec = WidgetSpec(
            file: "ios/DayDoWidgets/Views/MonthAgendaWidgetView.swift",
            anchor: "struct MonthAgendaWidgetView: View",
            requiredTokens: [
                "data.miniWeeks",
                "data.todayEvents",
                ".widgetBarFill(.stripe",
                "WidgetPalette.eventBarText(hex, completed: done)",
                "WidgetDeepLink.calendar(cell.day).url",
                "WidgetDeepLink.dayView(data.today).url",
                "WidgetDeepLink.task(event.task.id).url",
            ],
            forbiddenTokens: [
                "WidgetPalette.listColor(",
                "WidgetPalette.tintedListText(",
                // < 4.5:1 on the widget background; completed rows use the contrast-checked event-bar role
                "WidgetPalette.doneText",
            ]
        )
        let monthAgendaRegistrationSpec = WidgetSpec(
            file: "ios/DayDoWidgets/DayDoWidgetsBundle.swift",
            anchor: "struct DayDoMonthAgendaWidget: Widget",
            requiredTokens: [
                "let kind = \"DayDoMonthAgendaWidget\"",
                "CalendarProvider()",
                ".configurationDisplayName(\"月曆＋今天\")",
                ".supportedFamilies([.systemMedium])",
            ],
            forbiddenTokens: [
                "\"DayDoCalendarWidget\"",
                ".systemSmall",
                ".systemLarge",
                ".systemExtraLarge",
            ]
        )
        // D2 = a: existing widgets keep their kind (a changed kind drops widgets already on the
        // home screen) and the new widget stays registered in the bundle.
        let existingKindSpecs = ["DayDoTodayWidget", "DayDoNextWidget", "DayDoCalendarWidget", "DayDoWeekWidget"].map { kind in
            WidgetSpec(
                file: "ios/DayDoWidgets/DayDoWidgetsBundle.swift",
                anchor: "struct \(kind): Widget",
                requiredTokens: ["let kind = \"\(kind)\""],
                forbiddenTokens: []
            )
        }
        let widgetBundleSpec = WidgetSpec(
            file: "ios/DayDoWidgets/DayDoWidgetsBundle.swift",
            anchor: "struct DayDoWidgetsBundle: WidgetBundle",
            requiredTokens: [
                "DayDoTodayWidget()",
                "DayDoNextWidget()",
                "DayDoCalendarWidget()",
                "DayDoMonthAgendaWidget()",
                "DayDoWeekWidget()",
            ],
            forbiddenTokens: []
        )

        // Independent single-mutation negative examples: each starts from a valid baseline
        // and reverts exactly ONE fix, proving every rule fails on its own.
        let goodMonthGrid = """
        private func monthGrid(_ data: WidgetCalendarData) -> some View {
            let metrics = CalendarMonthWidgetMetrics.resolve(containerSize: .zero, family: family)
            let maxLanes = metrics.fittingLanes(containerHeight: containerGeo.size.height, weekCount: weekCount)
            let layout = data.monthLayout(maxLanes: maxLanes, inlineOverflow: true)
            EmptyView()
        }
        """
        #expect(violations(in: goodMonthGrid, spec: monthGridSpec).isEmpty)
        #expect(!violations(in: goodMonthGrid.replacingOccurrences(of: ", inlineOverflow: true", with: ""), spec: monthGridSpec).isEmpty)
        #expect(!violations(in: goodMonthGrid.replacingOccurrences(of: "inlineOverflow: true", with: "inlineOverflow: false"), spec: monthGridSpec).isEmpty)
        #expect(!violations(in: goodMonthGrid.replacingOccurrences(of: "CalendarMonthWidgetMetrics.resolve(containerSize: .zero, family: family)", with: "Self.fittingTwoWeekLanes(rowHeight: 40, cap: 3)"), spec: monthGridSpec).isEmpty)
        // lanes from a per-row height the snapshot capacity test never exercises
        #expect(!violations(in: goodMonthGrid.replacingOccurrences(of: "metrics.fittingLanes(containerHeight: containerGeo.size.height, weekCount: weekCount)", with: "metrics.fittingLanes(rowHeight: gridGeo.size.height / CGFloat(weekCount))"), spec: monthGridSpec).isEmpty)

        let goodMonthWeek = """
        private struct WidgetCalendarWeekView: View {
            var body: some View {
                _ = WidgetDeepLink.calendar(day).url
                _ = WidgetDeepLink.dayView(day).url
                _ = Rectangle().widgetBarFill(.chip, hex, completed: done)
                _ = WidgetPalette.eventBarText(hex, completed: done)
                _ = Rectangle().widgetBarFill(.stripe, hex, completed: done)
                ForEach(week.overflowBadges, id: \\.column) { _ in }
            }
        }
        """
        #expect(violations(in: goodMonthWeek, spec: monthWeekSpec).isEmpty)
        #expect(!violations(in: goodMonthWeek.replacingOccurrences(of: "week.overflowBadges", with: "week.overflow.keys.sorted()"), spec: monthWeekSpec).isEmpty)
        #expect(!violations(in: goodMonthWeek.replacingOccurrences(of: "Rectangle().widgetBarFill(.chip, hex, completed: done)", with: "WidgetPalette.listColor(hex)"), spec: monthWeekSpec).isEmpty)
        #expect(!violations(in: goodMonthWeek.replacingOccurrences(of: "WidgetPalette.eventBarText(hex, completed: done)", with: "WidgetPalette.tintedListText(hex)"), spec: monthWeekSpec).isEmpty)
        #expect(!violations(in: goodMonthWeek.replacingOccurrences(of: "Rectangle().widgetBarFill(.stripe, hex, completed: done)", with: "Color.clear"), spec: monthWeekSpec).isEmpty)
        #expect(!violations(in: goodMonthWeek.replacingOccurrences(of: "WidgetDeepLink.calendar(day).url", with: "WidgetDeepLink.calendar(nil).url"), spec: monthWeekSpec).isEmpty)
        // "+N" back on the plain date link keeps month view, where the hidden items still don't show
        #expect(!violations(in: goodMonthWeek.replacingOccurrences(of: "WidgetDeepLink.dayView(day).url", with: "WidgetDeepLink.calendar(day).url"), spec: monthWeekSpec).isEmpty)

        let goodHeaderOverflow = """
        if let headerBadge {
            Link(destination: WidgetDeepLink.dayView(day).url) { Text("+\\(headerBadge.count)") }
        }
        """
        #expect(violations(in: goodHeaderOverflow, spec: headerOverflowSpec).isEmpty)
        #expect(!violations(in: goodHeaderOverflow.replacingOccurrences(of: "WidgetDeepLink.dayView(day).url", with: "WidgetDeepLink.calendar(day).url"), spec: headerOverflowSpec).isEmpty)
        let goodLaneOverflow = """
        ForEach(week.overflowBadges, id: \\.column) { badge in
            Link(destination: WidgetDeepLink.dayView(day).url) { Text("+\\(badge.count)") }
        }
        """
        #expect(violations(in: goodLaneOverflow, spec: laneOverflowSpec).isEmpty)
        #expect(!violations(in: goodLaneOverflow.replacingOccurrences(of: "WidgetDeepLink.dayView(day).url", with: "WidgetDeepLink.calendar(day).url"), spec: laneOverflowSpec).isEmpty)

        let goodMiniMonth = """
        private func miniMonthPane(data: WidgetCalendarData, weeks: [[WidgetCalendarData.MiniDay]], metrics: Metrics) -> some View {
            ForEach(weeks.indices, id: \\.self) { _ in HStack { }.frame(height: metrics.dayRowHeight) }
        }
        """
        #expect(violations(in: goodMiniMonth, spec: monthAgendaMiniMonthSpec).isEmpty)
        // fixed rows spread with Spacers: the grid grows past the canvas instead of fitting the row budget
        #expect(!violations(in: goodMiniMonth.replacingOccurrences(of: ".frame(height: metrics.dayRowHeight)", with: "; Spacer(minLength: 0)"), spec: monthAgendaMiniMonthSpec).isEmpty)

        let goodAgendaPane = """
        private func todayAgendaPane(data: WidgetCalendarData, metrics: Metrics) -> some View {
            let visible = Array(data.todayEvents.prefix(Metrics.agendaRows))
            Text("今天沒有行程").foregroundStyle(WidgetPalette.textSecondary)
            agendaRow(event, metrics: metrics).frame(height: metrics.itemRowHeight)
        }
        """
        #expect(violations(in: goodAgendaPane, spec: monthAgendaPaneSpec).isEmpty)
        #expect(!violations(in: goodAgendaPane.replacingOccurrences(of: "WidgetPalette.textSecondary", with: "WidgetPalette.textMuted"), spec: monthAgendaPaneSpec).isEmpty)
        #expect(!violations(in: goodAgendaPane.replacingOccurrences(of: "prefix(Metrics.agendaRows)", with: "prefix(4)"), spec: monthAgendaPaneSpec).isEmpty)

        let goodMonthAgenda = """
        struct MonthAgendaWidgetView: View {
            var body: some View {
                _ = data.miniWeeks
                _ = data.todayEvents
                _ = Rectangle().widgetBarFill(.stripe, hex, completed: done)
                _ = WidgetPalette.eventBarText(hex, completed: done)
                _ = WidgetDeepLink.calendar(cell.day).url
                _ = WidgetDeepLink.dayView(data.today).url
                _ = WidgetDeepLink.task(event.task.id).url
            }
        }
        """
        #expect(violations(in: goodMonthAgenda, spec: monthAgendaViewSpec).isEmpty)
        #expect(!violations(in: goodMonthAgenda.replacingOccurrences(of: "Rectangle().widgetBarFill(.stripe, hex, completed: done)", with: "WidgetPalette.listColor(hex)"), spec: monthAgendaViewSpec).isEmpty)
        #expect(!violations(in: goodMonthAgenda.replacingOccurrences(of: "data.todayEvents", with: "[]"), spec: monthAgendaViewSpec).isEmpty)
        #expect(!violations(in: goodMonthAgenda.replacingOccurrences(of: "WidgetDeepLink.task(event.task.id).url", with: "WidgetDeepLink.today.url"), spec: monthAgendaViewSpec).isEmpty)
        #expect(!violations(in: goodMonthAgenda.replacingOccurrences(of: "WidgetDeepLink.dayView(data.today).url", with: "WidgetDeepLink.calendar(data.today).url"), spec: monthAgendaViewSpec).isEmpty)
        #expect(!violations(in: goodMonthAgenda.replacingOccurrences(of: "WidgetPalette.eventBarText(hex, completed: done)", with: "done ? WidgetPalette.doneText : WidgetPalette.text"), spec: monthAgendaViewSpec).isEmpty)

        let goodRegistration = """
        struct DayDoMonthAgendaWidget: Widget {
            var body: some WidgetConfiguration {
                let kind = "DayDoMonthAgendaWidget"
                StaticConfiguration(kind: kind, provider: CalendarProvider()) { _ in EmptyView() }
                    .configurationDisplayName("月曆＋今天")
                    .supportedFamilies([.systemMedium])
            }
        }
        """
        #expect(violations(in: goodRegistration, spec: monthAgendaRegistrationSpec).isEmpty)
        #expect(!violations(in: goodRegistration.replacingOccurrences(of: "[.systemMedium]", with: "[.systemMedium, .systemLarge]"), spec: monthAgendaRegistrationSpec).isEmpty)
        #expect(!violations(in: goodRegistration.replacingOccurrences(of: "CalendarProvider()", with: "TodayProvider()"), spec: monthAgendaRegistrationSpec).isEmpty)
        #expect(!violations(in: goodRegistration.replacingOccurrences(of: "\"月曆＋今天\"", with: "\"日曆\""), spec: monthAgendaRegistrationSpec).isEmpty)
        // D2: reusing the calendar widget's kind would replace the 日曆 widget already on the home screen
        #expect(!violations(in: goodRegistration.replacingOccurrences(of: "let kind = \"DayDoMonthAgendaWidget\"", with: "let kind = \"DayDoCalendarWidget\""), spec: monthAgendaRegistrationSpec).isEmpty)

        let goodWeekKind = """
        struct DayDoWeekWidget: Widget {
            let kind = "DayDoWeekWidget"
            var body: some WidgetConfiguration { EmptyConfiguration() }
        }
        """
        let weekKindSpec = try #require(existingKindSpecs.first { $0.anchor == "struct DayDoWeekWidget: Widget" })
        #expect(violations(in: goodWeekKind, spec: weekKindSpec).isEmpty)
        #expect(!violations(in: goodWeekKind.replacingOccurrences(of: "let kind = \"DayDoWeekWidget\"", with: "let kind = \"DayDoWeekWidgetV2\""), spec: weekKindSpec).isEmpty)

        let goodBundle = """
        struct DayDoWidgetsBundle: WidgetBundle {
            var body: some Widget {
                DayDoTodayWidget()
                DayDoNextWidget()
                DayDoCalendarWidget()
                DayDoMonthAgendaWidget()
                DayDoWeekWidget()
            }
        }
        """
        #expect(violations(in: goodBundle, spec: widgetBundleSpec).isEmpty)
        #expect(!violations(in: goodBundle.replacingOccurrences(of: "DayDoMonthAgendaWidget()\n", with: ""), spec: widgetBundleSpec).isEmpty)

        let specs = [
            monthGridSpec,
            monthWeekSpec,
            monthAgendaViewSpec,
            monthAgendaRegistrationSpec,
            widgetBundleSpec,
            headerOverflowSpec,
            laneOverflowSpec,
            monthAgendaMiniMonthSpec,
            monthAgendaPaneSpec,
        ] + existingKindSpecs
        var offenses: [String] = []
        for spec in specs {
            let source = try codeLines(spec.file)
            let issues = violations(in: source, spec: spec)
            if !issues.isEmpty {
                offenses.append("\(spec.file) [\(spec.anchor)]: \(issues.joined(separator: ", "))")
            }
        }
        #expect(offenses.isEmpty, "Calendar widget guards failed:\n\(offenses.joined(separator: "\n"))")
    }

    /// iPhone rows keep cards but use TickTick's regular weights (colour, not weight, marks the date);
    /// app accent-fill text shares the widgets' rule.
    @Test func phoneTypeWeightsAndAppOnAccentGuards() throws {
        struct Spec {
            let file: String
            let anchor: String
            let required: [String]
            let forbidden: [String]
        }

        func block(startingAt anchor: String, in source: String) -> String? {
            guard let start = source.range(of: anchor),
                  let open = source[start.lowerBound...].firstIndex(of: "{") else { return nil }
            var depth = 0
            var idx = open
            while idx < source.endIndex {
                if source[idx] == "{" { depth += 1 }
                if source[idx] == "}" {
                    depth -= 1
                    if depth == 0 { return String(source[start.lowerBound...idx]) }
                }
                idx = source.index(after: idx)
            }
            return nil
        }

        func violations(in source: String, spec: Spec) -> [String] {
            guard let body = block(startingAt: spec.anchor, in: source) else { return ["missing anchor '\(spec.anchor)'"] }
            return spec.required.filter { !body.contains($0) }.map { "missing \($0)" }
                + spec.forbidden.filter { body.contains($0) }.map { "uses \($0)" }
        }

        let phoneRow = Spec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "private var phoneBody: some View",
            required: ["Text(task.title)\n                            .txt(17)\n"],
            forbidden: [".txt(17, .medium)"]
        )
        let phoneMeta = Spec(
            file: "ios/DayDo/Screens/Tasks/TaskRow.swift",
            anchor: "@ViewBuilder var meta: some View",
            required: ["Text(line).txt(14).foregroundStyle(dateColor)"],
            forbidden: [".semibold)"]
        )
        let phoneAgenda = Spec(
            file: "ios/DayDo/Screens/Calendar/CalendarAgenda.swift",
            anchor: "private var phoneBody: some View",
            required: ["Text(task.title).txt(17)."],
            forbidden: [".medium)"]
        )
        let timelineAgenda = Spec(
            file: "ios/DayDo/Screens/Calendar/CalendarAgenda.swift",
            anchor: "struct TimelineAgendaRow: View",
            required: ["Text(task.title).txt(17)."],
            forbidden: [".medium)"]
        )
        let appOnAccent = Spec(
            file: "ios/DayDo/Theme/Theme.swift",
            anchor: "struct AccentTheme: Equatable",
            required: ["var onAccent: Color { Color(hex: AccentColors.onAccentHex(hex)) }"],
            forbidden: []
        )

        let goodMeta = """
        @ViewBuilder var meta: some View {
            HStack { Text(line).txt(14).foregroundStyle(dateColor).lineLimit(1) }
        }
        """
        #expect(violations(in: goodMeta, spec: phoneMeta).isEmpty)
        #expect(!violations(in: goodMeta.replacingOccurrences(of: ".txt(14)", with: ".txt(14, .semibold)"), spec: phoneMeta).isEmpty)
        let goodAccent = """
        struct AccentTheme: Equatable {
            var onAccent: Color { Color(hex: AccentColors.onAccentHex(hex)) }
        }
        """
        #expect(violations(in: goodAccent, spec: appOnAccent).isEmpty)
        #expect(!violations(in: goodAccent.replacingOccurrences(of: "AccentColors.onAccentHex(hex)", with: "\"#1A1206\""), spec: appOnAccent).isEmpty)

        var offenses: [String] = []
        for spec in [phoneRow, phoneMeta, phoneAgenda, timelineAgenda, appOnAccent] {
            let issues = violations(in: try codeLines(spec.file), spec: spec)
            if !issues.isEmpty {
                offenses.append("\(spec.file) [\(spec.anchor)]: \(issues.joined(separator: ", "))")
            }
        }
        #expect(offenses.isEmpty, "Phone type / onAccent guards failed:\n\(offenses.joined(separator: "\n"))")
    }

    /// Big-screen T3 guards:
    /// 1. The 「安排任務」 panel is one shared SwiftUI component (`CalendarArrangePanel`)
    ///    mounted once in `CalendarScreen.regularBody` (shared by iPad regular & Mac, never iPhone),
    ///    with iPad's visible top-bar button and Mac's 「⋯」 menu entry.
    /// 2. Calendar pinch (`CalendarPinchGesture` / `IPadCalendarPinchModifier`) is gated strictly
    ///    to iPad regular (`isRegular && !Platform.isMac`) and emits at most one step per gesture.
    /// 3. Dropping a task onto a time-grid slot builds its timed schedule via `TimeGridDrag.timedSlotSchedule`
    ///    using explicit `DateComponents` in the device time zone (never `startOfDay` or midnight + offset).
    @Test func calendarArrangePanelAndIPadPinchGuards() throws {
        struct Rule {
            var file: String
            var check: (String) -> Bool
            var bad: String
            var message: String
        }

        let arrangePanelFiles = swiftFiles(in: ["ios/DayDo"]).filter { rel in
            (try? codeLines(rel).contains("struct CalendarArrangePanel")) == true
        }
        #expect(
            arrangePanelFiles == ["ios/DayDo/Screens/Calendar/CalendarArrangePanel.swift"],
            "Expected exactly one shared CalendarArrangePanel component; found: \(arrangePanelFiles)"
        )

        let duplicatePanelNames = swiftFiles(in: ["ios/DayDo"]).filter { rel in
            let code = (try? codeLines(rel)) ?? ""
            return code.contains("struct MacArrangePanel")
                || code.contains("struct PadArrangePanel")
                || code.contains("struct MacCalendarArrangePanel")
                || code.contains("struct PadCalendarArrangePanel")
        }
        #expect(
            duplicatePanelNames.isEmpty,
            "Arrange panel must remain one shared component for iPad and Mac, not platform duplicates: \(duplicatePanelNames)"
        )

        let calCode = try codeLines("ios/DayDo/Screens/Calendar/CalendarScreen.swift")
        let regularBody = try propertyBody(named: "regularBody", in: calCode)
        let compactBody = try propertyBody(named: "compactBody", in: calCode)
        let padHeader = try propertyBody(named: "padHeader", in: calCode)
        let moreMenu = try propertyBody(named: "moreMenuContent", in: calCode)

        let regularCheck: (String) -> Bool = {
            $0.components(separatedBy: "CalendarArrangePanel(").count - 1 == 1
                && $0.contains("PadPanelLayout.arrangeWidth(for:")
                && $0.contains("Motion.drawer(reduceMotion)")
        }
        #expect(regularCheck(regularBody), "CalendarScreen.regularBody must mount the shared CalendarArrangePanel once with PadPanelLayout")

        // The panel must take its width from the calendar (HStack beside `content`), not sit in an
        // overlay on top of it: an overlay covered Saturday's month cells and time-grid column.
        let besideCheck: (String) -> Bool = {
            $0.range(of: #"HStack\(spacing: 0\) \{\s*content\b[\s\S]*?if showArrangePanel \{\s*CalendarArrangePanel\("#, options: .regularExpression) != nil
                && $0.range(of: #"\.overlay\([^)]*\)\s*\{\s*if showArrangePanel"#, options: .regularExpression) == nil
        }
        #expect(besideCheck(regularBody), "CalendarScreen.regularBody must lay the arrange panel out beside the calendar content, never in an overlay over it")
        #expect(!besideCheck("""
            content
                .overlay(alignment: .trailing) {
                    if showArrangePanel {
                        CalendarArrangePanel(tasks: arrangeTasks, panelWidth: 300, onClose: {})
                    }
                }
            """), "negative example passed: arrange panel beside-content guard")
        #expect(!regularCheck("if Platform.isMac { MacArrangePanel() } else { PadArrangePanel() }"), "negative example passed: regularBody arrange panel guard")

        let compactCheck: (String) -> Bool = {
            !$0.contains("CalendarArrangePanel") && !$0.contains("showArrangePanel")
        }
        #expect(compactCheck(compactBody), "CalendarScreen.compactBody (iPhone) must never mount CalendarArrangePanel")
        #expect(!compactCheck("CalendarArrangePanel(tasks: [], panelWidth: 300, onClose: {})"), "negative example passed: compactBody arrange panel guard")

        let entryCheck: (String, String) -> Bool = { header, menu in
            header.contains("calendarArrange")
                && header.contains("安排任務")
                && menu.contains("if Platform.isMac")
                && menu.contains("安排任務")
        }
        #expect(entryCheck(padHeader, moreMenu), "iPad padHeader must expose calendarArrange button and Mac moreMenuContent must gate 安排任務 behind Platform.isMac")
        #expect(!entryCheck("Text(\"今天\")", "Button(\"安排任務\") {}"), "negative example passed: entry point guard")

        let rules = [
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarArrangePanel.swift",
                check: {
                    $0.contains("struct CalendarArrangePanel")
                        && $0.contains("PadPanelDragState")
                        && $0.contains(".padPanelSwipeDismiss(")
                        && $0.contains("canDismiss: { !Platform.isMac }")
                        && $0.contains("!model.isViewer(projectId: task.projectId)")
                        && $0.contains(".arrangeDraggable(")
                },
                bad: "struct CalendarArrangePanel { var body: some View { Text(\"x\").draggable(payload) } }",
                message: "CalendarArrangePanel must reuse PadPanelLayout/PadPanelDragState, gate dragging on !isViewer, and use global drag coordinates"
            ),
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarPinchGesture.swift",
                check: {
                    $0.contains("if isRegular && !Platform.isMac")
                        && $0.contains("CalendarProjection.pinchDirection(forScale:")
                        && $0.contains("hasStepped = true")
                        && $0.contains("guard !context.coordinator.hasStepped")
                },
                bad: """
                struct IPadCalendarPinchModifier {
                    func body(content: Content) -> some View {
                        if isRegular { content.simultaneousGesture(CalendarPinchGesture()) }
                    }
                }
                """,
                message: "Calendar pinch must be gated strictly to isRegular && !Platform.isMac and emit at most one step per gesture"
            ),
            Rule(
                file: "ios/DayDo/Screens/Calendar/CalendarScreen.swift",
                check: {
                    $0.contains("IPadCalendarPinchModifier(")
                        && $0.contains("CalendarProjection.pinchTarget(from: mode, direction: direction)")
                        && $0.contains("TaskGrouping.undatedTasks(")
                        && $0.contains("TimeGridDrag.allDaySchedule(on: day)")
                        && $0.contains("TimeGridDrag.timedSlotSchedule(on: day, startMinute: startMinute, in: model.timeZone)")
                },
                bad: """
                func dropArrangedTask(_ id: String, onto day: LocalDay, startMinute: Int) {
                    let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(startMinute * 60))
                }
                """,
                message: "CalendarScreen must delegate undated query, pinch stepping, and drop schedule construction to DayDoCore"
            ),
            Rule(
                file: "DayDoCore/Sources/DayDoCore/Domain/TimeGridDrag.swift",
                check: { code in
                    guard let body = try? self.functionBody(named: "timedSlotSchedule", in: code) else { return false }
                    // Start resolves through LocalDay.date(minute:in:); end is elapsed time from the
                    // resolved start (a second wall-clock end built from the unresolved start gave a
                    // 30-minute block in Lord_Howe's 30-minute DST gap).
                    return body.contains("day.date(minute: clampedStart, in: timeZone)")
                        && body.contains("startDate.addingTimeInterval(TimeInterval(clampedDuration * 60))")
                        && body.contains("!= elapsedEnd")
                        && !body.contains("startOfDay(")
                        && !body.contains("endComps")
                },
                bad: """
                public static func timedSlotSchedule(on day: LocalDay, startMinute: Int, durationMinutes: Int = 60, in timeZone: TimeZone) -> Schedule {
                    let startDate = cal.date(from: startComps)!
                    let endComps = DateComponents(year: day.year, month: day.month, day: day.day, hour: (startMinute + 60) / 60)
                    var endDate = cal.date(from: endComps)!
                    if endDate <= startDate { endDate = cal.date(byAdding: .minute, value: 60, to: startDate)! }
                }
                """,
                message: "TimeGridDrag.timedSlotSchedule must resolve the start via LocalDay.date(minute:in:) and end durationMinutes of elapsed time later, never midnight + offset or a separately built wall-clock end"
            ),
        ]

        for rule in rules {
            let code = try codeLines(rule.file)
            #expect(rule.check(code), "\(rule.file): \(rule.message)")
            #expect(!rule.check(rule.bad), "negative example passed: \(rule.message)")
        }
    }

    /// Mac tasks tab today timeline (big-screen T4):
    /// - `MacTaskColumns` shows `MacTodayTimeline()` while no task is selected and always offers × on the detail.
    /// - The timeline reuses `TimeGrid` and schedules drops with DayDoCore's `TimeGridDrag.timedSlotSchedule`
    ///   (wall-clock components), not a second date rule.
    /// - List rows become drag sources only on Mac and only when the list is editable.
    @Test func macTodayTimelineGuards() throws {
        struct Rule {
            var file: String
            var check: (String) -> Bool
            var bad: String
            var message: String
        }

        let rules = [
            Rule(
                file: "ios/DayDo/Screens/Root/MacTaskColumns.swift",
                check: {
                    $0.contains("} else {\n                            MacTodayTimeline()")
                        && $0.contains("showCloseButton: true")
                        && !$0.contains("TaskDetailEmptyState")
                },
                bad: """
                if let taskId = model.inlineTaskId {
                    TaskDetailContent(taskId: taskId, isInline: true, showCloseButton: !showsTimeline) {}
                } else {
                    TaskDetailEmptyState()
                }
                """,
                message: "MacTaskColumns must show MacTodayTimeline in the empty detail column and keep × to return to it"
            ),
            Rule(
                file: "ios/DayDo/Screens/Root/MacTodayTimeline.swift",
                check: {
                    $0.contains("TimeGrid(days: [today]")
                        && $0.contains("onDropTask: dropTask")
                        && $0.contains("TimeGridDrag.timedSlotSchedule(on: day, startMinute: startMinute, in: model.timeZone)")
                        && !$0.contains("startOfDay(")
                        && !$0.contains("addingTimeInterval(")
                },
                bad: """
                private func dropTask(_ taskId: String, day: LocalDay, startMinute: Int) -> Bool {
                    let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(startMinute * 60))
                    return true
                }
                """,
                message: "MacTodayTimeline must reuse TimeGrid and build dropped schedules with TimeGridDrag.timedSlotSchedule"
            ),
            Rule(
                file: "ios/DayDo/Screens/Root/MacTodayTimeline.swift",
                check: {
                    $0.contains("ResidentQuery<Reload, [TodoTask]>")
                        && $0.contains("await query.run(activeKey: key)")
                        && !$0.contains("@State private var tasks")
                },
                bad: """
                @State private var tasks: [TodoTask] = []
                private func load(_ key: Reload) async {
                    tasks = try await model.api.listTasks(TaskQuery(from: key.day, to: key.day))
                }
                """,
                message: "MacTodayTimeline must load through one ResidentQuery so a stale fetch cannot overwrite a newer schedule"
            ),
            Rule(
                file: "ios/DayDo/Screens/Tasks/SectionCard.swift",
                check: {
                    $0.contains(".arrangeDraggable(")
                        && $0.contains("scope != .smart(.trash) && !model.displaysCompleted(t) && !model.isViewer(projectId: t.projectId)")
                        && $0.contains("Platform.isMac || canReorderSection")
                        && $0.contains("TaskGrouping.allowsManualReorder(section.kind)")
                        && $0.contains("TaskGrouping.reorderNeighbors(")
                        && $0.contains("model.reorderTask(")
                },
                bad: ".arrangeDraggable(payload, enabled: scope != .smart(.trash) && !model.isViewer(projectId: t.projectId))",
                message: "Task list rows may be dragged only when editable and not completed/trash (all sections on Mac for today timeline, allowed sections on iPhone/iPad), and drops must go through TaskGrouping.reorderNeighbors and model.reorderTask"
            ),
        ]

        for rule in rules {
            let code = try codeLines(rule.file)
            #expect(rule.check(code), "\(rule.file): \(rule.message)")
            #expect(!rule.check(rule.bad), "negative example passed: \(rule.message)")
        }
    }

    @Test func postponeOverdueIsOneComponentAndTimelineViewIsGone() throws {
        let files = swiftFiles(in: ["ios/DayDo/Screens"])
        let withLiteral = try files.filter { try codeLines($0).contains("全部延到今天") }
        #expect(withLiteral == ["ios/DayDo/Screens/Tasks/SectionCard.swift"], "「全部延到今天」 must live only in PostponeOverdueButton: \(withLiteral)")
        for f in ["ios/DayDo/Screens/Tasks/TaskListScreen.swift", "ios/DayDo/Screens/Lists/EditListSheet.swift"] {
            #expect(!(try codeLines(f)).contains("\"timeline\""), "\(f): timeline is no longer a list view mode")
        }
    }

    /// CalendarScreen and MacTodayTimeline project the same kind of optimistic schedule
    /// override. The write-and-reload lifecycle belongs to one module, not to the hosts.
    @Test func calendarScheduleEditsAreShared() throws {
        let stateCheck: (String) -> Bool = { code in
            code.contains("@State private var scheduleEdits = CalendarScheduleEdits()")
                && code.contains("scheduleEdits.pendingMove")
        }
        let editCheck: (String, String) -> Bool = { code, method in
            code.contains("scheduleEdits.\(method)(")
                && !code.contains("PendingBlockMove(")
                && !code.contains(".updateTask(")
        }
        for (host, dropFunction) in [
            ("ios/DayDo/Screens/Calendar/CalendarScreen.swift", "assignArrangedTask"),
            ("ios/DayDo/Screens/Root/MacTodayTimeline.swift", "dropTask"),
        ] {
            let code = try codeLines(host)
            #expect(stateCheck(code), "\(host) must observe the shared edit lifecycle")
            #expect(editCheck(try functionBody(named: "moveTask", in: code), "move"))
            #expect(editCheck(try functionBody(named: dropFunction, in: code), "assign"))
        }
        #expect(!stateCheck("@State private var pendingMove: PendingBlockMove?"))
        #expect(!editCheck("localMove(task, to: draft)", "move"))
        #expect(!editCheck("localDrop(id, to: schedule)", "assign"))
        let sharedCall = "scheduleEdits.move(task, to: draft, model: model) { await load() }"
        #expect(editCheck(sharedCall, "move"))
        #expect(!editCheck(sharedCall + "\nTask { await model.perform { try await $0.updateTask(input) } }", "move"))
        #expect(!editCheck(sharedCall + "\nlet move = PendingBlockMove(scheduleOverride: override)", "move"))
    }

    /// Guards interactive widget fixes:
    /// - ToggleTaskCompletionIntent delegates to WidgetTaskCompletion.apply (guarded by expected state & occurrence)
    ///   and reschedules reminders via ReminderNotificationSync (skipping Mac Debug).
    /// - WidgetTaskCheckboxButton suppresses Button(intent:) when isViewer is true.
    /// - AppModel routes widget .compose through openComposeFromWidget + flushPendingPresentations so active sheets
    ///   never drop the request; only the flush re-applies the queued list, so a newer default compose isn't
    ///   redirected into it.
    @Test func interactiveWidgetSafetyAndQueueingGuards() throws {
        let intents = try codeLines("ios/DayDoWidgets/Views/WidgetIntents.swift")
        let intentCheck: (String) -> Bool = {
            $0.contains("WidgetTaskCompletion.apply(")
                && !$0.contains(".completeTask(")
                && !$0.contains(".uncompleteTask(")
                && $0.contains("if !WidgetStorage.isMacDebug")
                && $0.contains("ReminderNotificationSync.reschedule(")
        }
        #expect(intentCheck(intents), "ToggleTaskCompletionIntent must use guarded WidgetTaskCompletion.apply and shared ReminderNotificationSync")
        #expect(!intentCheck("let _ = try await api.completeTask(id: taskId, ifUpdatedAt: task.updatedAt)"))
        #expect(!intentCheck(intents.replacingOccurrences(of: "ReminderNotificationSync.reschedule(", with: "")))

        let theme = try codeLines("ios/DayDoWidgets/Views/WidgetTheme.swift")
        let checkboxCheck: (String) -> Bool = {
            $0.contains("if isViewer {") && $0.contains("Button(intent: ToggleTaskCompletionIntent(task: task))")
        }
        #expect(checkboxCheck(theme), "WidgetTaskCheckboxButton must render a static box for viewer lists")
        #expect(!checkboxCheck("Button(intent: ToggleTaskCompletionIntent(task: task)) { WidgetPriorityBox() }"))

        let appModel = try codeLines("ios/DayDo/App/AppModel.swift")
        let composeCheck: (String) -> Bool = {
            $0.contains("case .compose:\n            openComposeFromWidget()")
                && $0.contains("if pendingWidgetCompose {\n            openComposeFromWidget(projectId: pendingWidgetComposeProjectId)")
                && !$0.contains("?? pendingWidgetComposeProjectId")
        }
        #expect(composeCheck(appModel), "Widget .compose deep link must queue via pendingWidgetCompose and flushPendingPresentations")
        #expect(!composeCheck("case .compose:\n            openComposer(ComposeRequest(day: today))"))
        #expect(!composeCheck(appModel + "\nlet projectId = requested ?? pendingWidgetComposeProjectId"))
    }

    /// Mac sticky notes must never mount a second text editor for the same task (single-editor rule),
    /// must share the app's single AppModel / DeviceStore and checklist toggle flow, and must meet
    /// sticky-note contrast/date-role rules.
    @Test func macStickyNoteIsReadOnlyAndSharesSingleAppModel() throws {
        let code = try codeLines("ios/DayDo/Screens/Tasks/MacStickyNoteView.swift")
        let check: (String) -> Bool = { src in
            src.contains("struct MacStickyNoteView")
                && src.contains("model.openTaskFromStickyNote(")
                && src.contains("model.toggleComplete(")
                && src.contains("model.toggleChecklistItem(")
                && src.contains("FlatTaskRowColors.dateRole(")
                && !src.contains("Palette.done")
                && !src.contains("updateTask(")
                && !src.contains("TextField(")
                && !src.contains("TextEditor(")
                && !src.contains("DeviceStore")
                && !src.contains("DayDoStorage")
        }
        #expect(check(code), "MacStickyNoteView must stay read-only, use FlatTaskRowColors.dateRole, avoid low-contrast Palette.done, and share AppModel")
        #expect(!check(code + "\nmodel.updateTask(id) { $0.title = \"x\" }"))
        #expect(!check(code + "\nTextField(\"標題\", text: $title)"))
        #expect(!check(code + "\nTextEditor(text: $content)"))
        #expect(!check(code + "\nlet store = try DeviceStore.inMemory()"))
        #expect(!check(code + "\n.foregroundStyle(Palette.done)"))
        #expect(!check(code.replacingOccurrences(of: "FlatTaskRowColors.dateRole(", with: "TaskGrouping.isOverdue(")))

        // All checklist toggles (main detail + sticky note) must share AppModel.toggleChecklistItem.
        let screenFiles = swiftFiles(in: ["ios/DayDo/Screens"])
        var directChecklistMutators: [String] = []
        for rel in screenFiles where try codeLines(rel).contains(".updateChecklistItem(") {
            directChecklistMutators.append(rel)
        }
        #expect(directChecklistMutators.isEmpty, "Screens must toggle checklist items via AppModel.toggleChecklistItem, not directly: \(directChecklistMutators)")
    }

    /// Multi-window Info.plist configuration comes from a single Info.plist plus a Mac Catalyst-only
    /// SDK build setting, so iPad never gains multi-scene support; external events prefer the single
    /// main window, and app lifecycle observers live at the App level rather than inside RootView.
    @Test func multiSceneSupportIsMacOnlyAndIsolated() throws {
        let yml = try String(contentsOf: repoRoot.appendingPathComponent("ios/project.yml"), encoding: .utf8)
        let iosPlistData = try Data(contentsOf: repoRoot.appendingPathComponent("ios/DayDo/Info.plist"))
        let iosPlist = try #require(
            PropertyListSerialization.propertyList(from: iosPlistData, format: nil) as? [String: Any]
        )

        #expect(
            !FileManager.default.fileExists(atPath: repoRoot.appendingPathComponent("ios/DayDo/Info-mac.plist").path),
            "Info-mac.plist must stay deleted so ios/DayDo/Info.plist remains the single source of truth"
        )
        #expect(!yml.contains("UIApplicationSupportsMultipleScenes"), "ios/project.yml shared info must not enable multiple scenes")
        #expect(!yml.contains("UIApplicationSceneManifest:"), "ios/project.yml shared info must not define a scene manifest")
        #expect(!yml.contains("INFOPLIST_KEY_UIApplicationSceneManifest_Generation:"), "UIApplicationSceneManifest generation must be scoped to [sdk=macosx*]")
        #expect(yml.contains("GENERATE_INFOPLIST_FILE: YES"), "DayDo target must enable GENERATE_INFOPLIST_FILE to merge Mac-only INFOPLIST_KEY_* settings")
        #expect(
            yml.contains("INFOPLIST_KEY_UIApplicationSceneManifest_Generation[sdk=macosx*]: YES"),
            "Mac Catalyst must enable UIApplicationSceneManifest generation via [sdk=macosx*]"
        )
        #expect(iosPlist["UIApplicationSceneManifest"] == nil, "iOS/iPadOS Info.plist must not declare UIApplicationSceneManifest")

        let appCode = try codeLines("ios/DayDo/App/DayDoApp.swift")
        let appCheck: (String) -> Bool = { src in
            guard let macBlockRange = src.range(of: "#if targetEnvironment(macCatalyst)") else { return false }
            let macBlock = String(src[macBlockRange.lowerBound...])
            return src.contains("AppLifecycleCoordinator(")
                && !src.contains(".onChange(of: scenePhase)")
                && !src.contains("significantTimeChangeNotification")
                && src.contains("WindowGroup(id: DayDoWindowID.main)")
                && src.contains(".handlesExternalEvents(preferring: [\"*\"], allowing: [\"*\"])")
                && !src.contains(".handlesExternalEvents(matching: [\"*\"])")
                && macBlock.contains("WindowGroup(id: DayDoWindowID.stickyNote, for: String.self)")
                && macBlock.contains(".handlesExternalEvents(matching: [])")
                && macBlock.contains(".handlesExternalEvents(preferring: [], allowing: [])")
                && !macBlock.contains(".onOpenURL")
        }
        #expect(appCheck(appCode), "DayDoApp must keep lifecycle at App level, prefer existing main window for external events, and isolate sticky-note scenes")
        #expect(!appCheck(appCode.replacingOccurrences(of: "#if targetEnvironment(macCatalyst)", with: "")))
        #expect(!appCheck(appCode.replacingOccurrences(of: ".handlesExternalEvents(preferring: [\"*\"], allowing: [\"*\"])", with: "")))
        #expect(!appCheck(appCode.replacingOccurrences(of: ".handlesExternalEvents(matching: [])", with: "")))
        #expect(!appCheck(appCode.replacingOccurrences(of: "AppLifecycleCoordinator(", with: "OldCoordinator(")))
        #expect(!appCheck(appCode + "\n.onChange(of: scenePhase) { _, _ in }"))
        #expect(!appCheck(appCode.replacingOccurrences(of: "MacStickyNoteView(taskId: taskId)", with: "MacStickyNoteView(taskId: taskId).onOpenURL { _ in }")))

        let taskRowCode = try codeLines("ios/DayDo/Screens/Tasks/TaskRow.swift")
        #expect(taskRowCode.contains("if Platform.isMac"), "TaskRow context menu must gate Mac-only actions with Platform.isMac")
        #expect(taskRowCode.contains("\"以便利貼開啟\""), "TaskRow context menu must expose 以便利貼開啟")
    }

    /// The v10 backfill runs synchronously at launch over an un-pruned change history: it must scan
    /// change once (uncorrelated IN) instead of once per attachment (correlated EXISTS).
    @Test func v10BackfillScansChangeOnce() throws {
        let code = try codeLines("DayDoCore/Sources/DayDoCore/Storage/AppDatabase.swift")
        let start = try #require(code.range(of: "registerMigration(\"v10\")"))
        let body = String(code[start.lowerBound...])
        let normalized = body.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        #expect(normalized.contains("id IN ( SELECT entityId FROM \"change\""), "v10 backfill must use an uncorrelated IN subquery")
        #expect(!normalized.contains("entityId = attachment.id"), "v10 backfill must not correlate change with attachment")
    }

    /// Guards outbox performance & hygiene invariants introduced in migration v10:
    /// `AttachmentRecord.pendingUploadWhereClause` relies on `fileUploadFailed = 0` rather than
    /// scanning rejected change rows with `json_each`, the v10 partial indexes exist on `change`,
    /// and `performPush` prunes acked `change` rows older than the retention window.
    @Test func outboxPartialIndexesAndPendingUploadClause() throws {
        let clause = AttachmentRecord.pendingUploadWhereClause
        let rejectedRegex = try NSRegularExpression(pattern: #"result\s*=\s*'rejected'|\bjson_each\b"#)
        #expect(clause.contains("fileUploadFailed = 0"), "pendingUploadWhereClause must filter by fileUploadFailed = 0")
        #expect(!matches(rejectedRegex, clause), "pendingUploadWhereClause must not scan change for result='rejected' or json_each")
        #expect(matches(rejectedRegex, "AND result = 'rejected'"))
        #expect(matches(rejectedRegex, "AND result='rejected'"))
        #expect(matches(rejectedRegex, "EXISTS (SELECT 1 FROM json_each(fields) WHERE value = 'id')"))

        let db = try AppDatabase.inMemory()
        let indexSQLByName = try db.writer.read { db -> [String: String] in
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT name, sql FROM sqlite_master WHERE type = 'index' AND tbl_name = 'change' AND sql IS NOT NULL"
            )
            var map: [String: String] = [:]
            for row in rows {
                if let name: String = row["name"], let sql: String = row["sql"] {
                    map[name] = sql
                }
            }
            return map
        }

        let entityIdxSQL = try #require(
            indexSQLByName["change_unacked_entity"],
            "v10 partial index change_unacked_entity must exist on change"
        )
        let seqIdxSQL = try #require(
            indexSQLByName["change_unacked_seq"],
            "v10 partial index change_unacked_seq must exist on change"
        )
        let normalizedEntitySQL = entityIdxSQL.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let normalizedSeqSQL = seqIdxSQL.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        #expect(normalizedEntitySQL.contains("(entity, entityId, seq)"))
        #expect(normalizedEntitySQL.contains("WHERE ackedAt IS NULL"))
        #expect(normalizedSeqSQL.contains("(seq)"))
        #expect(normalizedSeqSQL.contains("WHERE ackedAt IS NULL"))

        let syncEngineCode = try codeLines("DayDoCore/Sources/DayDoCore/Sync/SyncEngine.swift")
        let performPushBody = try functionBody(named: "performPush", in: syncEngineCode)
        let pruneCheck: (String) -> Bool = { src in
            src.contains("DELETE FROM change WHERE ackedAt IS NOT NULL AND ackedAt <")
        }
        #expect(pruneCheck(performPushBody), "performPush must prune acked change rows older than the retention window")
        #expect(!pruneCheck(performPushBody.replacingOccurrences(of: "DELETE FROM change WHERE ackedAt IS NOT NULL AND ackedAt <", with: "")))
    }

    /// Guards U8: DrawerView and TaskRow share one SwipeActionRow component;
    /// swipe is opt-in via swipedId (SectionCard enables it outside trash; Kanban/Search do not),
    /// disabled for trash and viewers, absent from Mac, and uses horizontal dominance + edge exclusion.
    @Test func swipeActionRowSharedBetweenDrawerAndTaskRows() throws {
        let swipeCode = try codeLines("ios/DayDo/Components/SwipeActionRow.swift")
        let drawerCode = try codeLines("ios/DayDo/Screens/Drawer/DrawerView.swift")
        let taskRowCode = try codeLines("ios/DayDo/Screens/Tasks/TaskRow.swift")
        let sectionCode = try codeLines("ios/DayDo/Screens/Tasks/SectionCard.swift")
        let kanbanCode = try codeLines("ios/DayDo/Screens/Tasks/Kanban.swift")
        let searchCode = try codeLines("ios/DayDo/Screens/Search/SearchScreen.swift")

        let swipeCheck: (String) -> Bool = { src in
            src.contains("struct SwipeActionRow")
                && src.contains("Motion.rowSwipe(reduceMotion)")
                && src.contains("Motion.rowSwipeSettle(reduceMotion)")
                && src.contains("excludeLeadingEdgeWidth")
                && src.contains("minimumDistance")
                && src.contains("abs(v.x) > abs(v.y)")
        }
        #expect(swipeCheck(swipeCode), "SwipeActionRow must centralize swipe physics, edge exclusion, minimumDistance, and horizontal dominance")
        #expect(!swipeCheck(swipeCode.replacingOccurrences(of: "excludeLeadingEdgeWidth", with: "")))
        #expect(!swipeCheck(swipeCode.replacingOccurrences(of: "abs(v.x) > abs(v.y)", with: "true")))

        let drawerCheck: (String) -> Bool = { src in
            src.contains("SwipeActionRow(")
                && !src.contains("struct SwipeableListRow")
                && !src.contains("struct HorizontalPanGesture")
        }
        #expect(drawerCheck(drawerCode), "DrawerView must reuse SwipeActionRow instead of keeping private SwipeableListRow/HorizontalPanGesture")
        #expect(!drawerCheck(drawerCode + "\nprivate struct SwipeableListRow {}"))

        let macBody = try propertyBody(named: "macBody", in: taskRowCode)
        let padBody = try propertyBody(named: "padBody", in: taskRowCode)
        let phoneBody = try propertyBody(named: "phoneBody", in: taskRowCode)

        let taskRowCheck: (String, String, String, String) -> Bool = { full, mac, pad, phone in
            full.contains("var swipedId: Binding<String?>? = nil")
                && full.contains("swipedId != nil && !inTrash && !model.isViewer(projectId: task.projectId)")
                && full.contains("SwipeActionRow(")
                && !mac.contains(".taskSwipeRow(")
                && !mac.contains("SwipeActionRow(")
                && pad.contains(".taskSwipeRow(")
                && phone.contains(".taskSwipeRow(")
                && phone.contains("DrawerMetrics.edgeWidth")
        }
        #expect(taskRowCheck(taskRowCode, macBody, padBody, phoneBody), "TaskRow must opt in via swipedId, skip trash/viewer/Mac, and exclude the phone edge-drawer zone")
        #expect(!taskRowCheck(taskRowCode, macBody + "\n.taskSwipeRow()", padBody, phoneBody))
        #expect(!taskRowCheck(taskRowCode.replacingOccurrences(of: "!inTrash && ", with: ""), macBody, padBody, phoneBody))
        #expect(!taskRowCheck(taskRowCode, macBody, padBody, phoneBody.replacingOccurrences(of: "DrawerMetrics.edgeWidth", with: "0")))

        let containerCheck: (String, String, String) -> Bool = { section, kanban, search in
            section.contains("swipedId: inTrash ? nil : $swipedId")
                && !kanban.contains("swipedId:")
                && !search.contains("swipedId:")
        }
        #expect(containerCheck(sectionCode, kanbanCode, searchCode), "Only SectionCard (outside trash) opts TaskRow into swipe; Kanban and Search stay non-swipeable")
        #expect(!containerCheck(sectionCode, kanbanCode + "\nTaskRow(swipedId: $s)", searchCode))
        #expect(!containerCheck(sectionCode.replacingOccurrences(of: "inTrash ? nil : $swipedId", with: "$swipedId"), kanbanCode, searchCode))
    }

    /// Guards U1 (W6/W3): WidgetData delegates smart-list filtering and today/tomorrow
    /// grouping to `DayDoAPI.listSections(.smart(.today), today:)` instead of re-implementing
    /// `showInSmart == "all"` or calling `TaskGrouping.sections(for: .smart(.today)` directly,
    /// and completed checkboxes in Today widgets preserve the `isViewer` guard.
    @Test func widgetTodayDelegatesSmartRulesToListSections() throws {
        let widgetData = try codeLines("DayDoCore/Sources/DayDoCore/Domain/WidgetData.swift")
        let dataCheck: (String) -> Bool = { src in
            !src.contains(#"showInSmart == "all""#)
                && !src.contains("TaskGrouping.sections(for: .smart(.today)")
                && src.contains("api.listSections(scope, today: tomorrow)")
                && src.contains("scope: TaskScope = .smart(.today)")
        }
        #expect(dataCheck(widgetData), "WidgetData.swift must delegate midnight rollover to api.listSections(scope, today:) (default .smart(.today)) without duplicating showInSmart or TaskGrouping.sections")
        #expect(!dataCheck(widgetData + "\nlet _ = projects.filter { $0.showInSmart == \"all\" }"))
        #expect(!dataCheck(widgetData + "\nlet _ = TaskGrouping.sections(for: .smart(.today), tasks: [], completed: [], today: tomorrow)"))
        #expect(!dataCheck(widgetData.replacingOccurrences(of: "api.listSections(scope, today: tomorrow)", with: "api.listSections(scope)")))

        // Completed checkboxes live in the one shared WidgetTaskCheckboxButton; Today views must not fork a second copy.
        let themeView = try codeLines("ios/DayDoWidgets/Views/WidgetTheme.swift")
        let todayView = try codeLines("ios/DayDoWidgets/Views/TodayWidgetView.swift")
        let completedCheckboxCheck: (String, String) -> Bool = { theme, today in
            theme.contains("struct WidgetTaskCheckboxButton")
                && theme.contains("if isViewer {")
                && theme.contains("if task.isCompleted {")
                && theme.contains("Button(intent: ToggleTaskCompletionIntent(task: task))")
                && !today.contains("CheckboxButton: View")
        }
        #expect(completedCheckboxCheck(themeView, todayView), "WidgetTaskCheckboxButton must own the isViewer guard and checked box for Today widgets")
        #expect(!completedCheckboxCheck(themeView.replacingOccurrences(of: "if isViewer {", with: "if false {"), todayView))
        #expect(!completedCheckboxCheck(themeView, todayView + "\nstruct TodayTaskCheckboxButton: View {}"))
    }

    /// Guards U5 (L4): Mac 「任務」 CommandMenu lives under `if Platform.isMac`, delegates all
    /// date/priority/complete/delete logic to AppModel alongside `TaskContextMenu` (no second copy),
    /// respects viewer/trash/signed-out/root-sheet guards via `selectedTaskForMenu`, and keeps
    /// Space/Return/Delete owned by SelectionShortcutBridge without colliding with Cmd-T.
    @Test func macTaskCommandMenuAndSharedTaskActions() throws {
        let appCode = try codeLines("ios/DayDo/App/DayDoApp.swift")
        let taskRowCode = try codeLines("ios/DayDo/Screens/Tasks/TaskRow.swift")
        let appModelCode = try codeLines("ios/DayDo/App/AppModel.swift")

        let taskMenuRange = try #require(appCode.range(of: #"CommandMenu("任務")"#), "DayDoApp must define CommandMenu(\"任務\")")
        let menuTail = String(appCode[taskMenuRange.lowerBound...])
        let menuEnd = menuTail.range(of: "#if targetEnvironment(macCatalyst)")?.lowerBound ?? menuTail.endIndex
        let taskMenuBlock = String(menuTail[..<menuEnd])

        let appMenuCheck: (String, String) -> Bool = { full, block in
            full.contains("if Platform.isMac {\n                CommandMenu(\"任務\")")
                && block.contains("model.selectedTaskForMenu")
                && block.contains("model.toggleSelectedTaskCompletion(id: id)")
                && block.contains("model.setTaskDay(id: id, model.today)")
                && block.contains("model.setTaskDay(id: id, model.tomorrow)")
                && block.contains("model.setTaskDay(id: id, model.nextMonday)")
                && block.contains("model.clearTaskDate(id: id)")
                && block.contains("model.setTaskPriority(id: id,")
                && block.contains("model.deleteSelectedTask(id: id)")
                && !block.contains("Schedule.moved(")
                && !block.contains("$0.schedule = .clear")
                && !block.contains("$0.priority =")
                && !block.contains(".keyboardShortcut(\"t\"")
                && !block.contains(".keyboardShortcut(.space")
                && !block.contains(".keyboardShortcut(.delete")
                && !block.contains(".keyboardShortcut(.return")
        }
        #expect(appMenuCheck(appCode, taskMenuBlock), "DayDoApp CommandMenu(\"任務\") must be Mac-gated, share AppModel actions, and avoid duplicate shortcut ownership")
        #expect(!appMenuCheck(appCode.replacingOccurrences(of: "if Platform.isMac {\n                CommandMenu(\"任務\")", with: "CommandMenu(\"任務\")"), taskMenuBlock))
        #expect(!appMenuCheck(appCode, taskMenuBlock + "\n.keyboardShortcut(\"t\", modifiers: .command)"))
        #expect(!appMenuCheck(appCode, taskMenuBlock + "\n.keyboardShortcut(.space, modifiers: [])"))
        #expect(!appMenuCheck(appCode, taskMenuBlock.replacingOccurrences(of: "model.clearTaskDate(id: id)", with: "model.updateTask(id) { $0.schedule = .clear }")))

        let contextMenuRange = try #require(taskRowCode.range(of: "struct TaskContextMenu: View"), "TaskContextMenu not found")
        let contextMenuBlock = String(taskRowCode[contextMenuRange.lowerBound...])
        let contextMenuCheck: (String) -> Bool = { src in
            src.contains("model.setTaskDay(id: id, model.today)")
                && src.contains("model.setTaskDay(id: id, model.tomorrow)")
                && src.contains("model.setTaskDay(id: id, model.nextMonday)")
                && src.contains("model.clearTaskDate(id: id)")
                && src.contains("model.setTaskPriority(id: id, p)")
                && !src.contains("func setDay(")
                && !src.contains("Schedule.moved(")
                && !src.contains("$0.schedule = .clear")
                && !src.contains("$0.priority =")
        }
        #expect(contextMenuCheck(contextMenuBlock), "TaskContextMenu must delegate date and priority actions to AppModel without view-local copies")
        #expect(!contextMenuCheck(contextMenuBlock + "\nfunc setDay(_ d: LocalDay) {}"))
        #expect(!contextMenuCheck(contextMenuBlock.replacingOccurrences(of: "model.setTaskPriority(id: id, p)", with: "model.updateTask(id) { $0.priority = p }")))

        let modelCheck: (String) -> Bool = { src in
            src.contains("private(set) var selectedTask: TodoTask?")
                && src.contains("var selectedTaskForMenu: TodoTask?")
                && src.contains("inlineDetailSubpageTaskId != id")
                && src.contains("private func editableTask(id: String)")
                && src.components(separatedBy: "task.deletedAt == nil,\n              !isViewer(projectId: task.projectId) else { return nil }").count == 2
                && src.contains("func setTaskDay(id: String, _ day: LocalDay)")
                && src.contains("func clearTaskDate(id: String)")
                && src.contains("func setTaskPriority(id: String, _ priority: Priority)")
        }
        #expect(modelCheck(appModelCode), "AppModel must be the single home for task quick actions and menu selection state")
        #expect(!modelCheck(appModelCode.replacingOccurrences(of: "private(set) var selectedTask: TodoTask?", with: "var selectedTask: TodoTask?")))
        #expect(!modelCheck(appModelCode.replacingOccurrences(of: "func clearTaskDate(id: String)", with: "")))
        #expect(!modelCheck(appModelCode.replacingOccurrences(of: "inlineDetailSubpageTaskId != id", with: "true")))
    }

    private func propertyBody(named name: String, in code: String) throws -> String {
        let marker = "var \(name): some View"
        let startRange = try #require(code.range(of: marker), "Property \(name) not found")
        let openBrace = try #require(code[startRange.upperBound...].firstIndex(of: "{"), "Opening brace for \(name) not found")
        var depth = 0
        var idx = openBrace
        while idx < code.endIndex {
            let ch = code[idx]
            if ch == "{" { depth += 1 }
            else if ch == "}" {
                depth -= 1
                if depth == 0 {
                    return String(code[startRange.lowerBound...idx])
                }
            }
            idx = code.index(after: idx)
        }
        Issue.record("Unclosed brace in property \(name)")
        return ""
    }
}
