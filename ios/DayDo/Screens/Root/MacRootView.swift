import SwiftUI
import DayDoCore

/// Mac shell: icon rail, tasks as list + resizable detail, and search as a floating panel.
/// iPad lives in `RegularSplitView`; the two share screens, not layout code.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var columnVisibility: NavigationSplitViewVisibility
    @State private var isWide = false
    @State private var calendarPath = NavigationPath()

    var body: some View {
        HStack(spacing: 0) {
            MacIconRail()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: model.tab) { _, tab in
            if tab != .calendar { calendarPath = NavigationPath() }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            MacWorkspaceLayout.isWide(workspaceWidth: proxy.size.width - MacIconRail.width)
        } action: { wide in
            isWide = wide
            syncColumnVisibility()
        }
        .onChange(of: shownTab == .tasks) { _, _ in
            syncColumnVisibility()
        }
    }

    /// The tab actually on screen: the search panel floats over the previous tab.
    private var shownTab: MainTab { model.mountedWorkspaceTab }

    /// Desktop apps search from a panel, not a page; the tab underneath keeps its
    /// identity while the panel is open.
    private var content: some View {
        let shown = shownTab
        return ZStack(alignment: .top) {
            Group {
                switch shown {
                case .tasks: tasksColumns
                case .calendar: NavigationStack(path: $calendarPath) { CalendarScreen() }
                case .settings: SettingsScreen()
                case .search: EmptyView()
                }
            }
            .allowsHitTesting(model.tab != .search)
            .accessibilityHidden(model.tab == .search)

            if model.tab == .search {
                Palette.scrim.ignoresSafeArea()
                    .onTapGesture { model.tab = model.tabBehindSearch }
                    .accessibilityLabel("關閉搜尋")
                    .accessibilityAddTraits(.isButton)
                GeometryReader { geo in
                    let panel = MacWorkspaceLayout.searchPanel(in: geo.size)
                    SearchScreen()
                        .frame(width: panel.width)
                        .frame(maxHeight: panel.height)
                        .background(Palette.background)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.separator, lineWidth: 1)
                        }
                        .shadow(color: Palette.navShadow, radius: 24, y: 8)
                        .padding(.top, panel.top)
                        .frame(maxWidth: .infinity, alignment: .top)
                        .background {
                            // Esc closes the panel even while the search field has focus.
                            Button("關閉搜尋") { model.tab = model.tabBehindSearch }
                                .keyboardShortcut(.cancelAction)
                                .hidden()
                        }
                }
                .transition(.opacity)
            }
        }
    }

    /// The list is the main column and the detail a resizable side pane, in both list and
    /// kanban mode (one shape, so a half-edited detail survives the switch).
    private var tasksColumns: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            DrawerView(close: {}, rowDragging: .constant(false), isSidebar: true)
                .navigationBarTitleDisplayMode(.inline)
                .navigationSplitViewColumnWidth(min: 196, ideal: 220, max: 260)
                .toolbar(.hidden, for: .navigationBar)
        } detail: {
            MacTaskColumns(showsTimeline: !model.isKanbanScope(model.scope))
                .toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        .environment(\.macSidebarToggle) {
            withAnimation(Motion.layout(reduceMotion)) {
                columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
            }
        }
    }

    /// Tasks are always two columns (sidebar + list/detail); the sidebar folds away when narrow.
    private func syncColumnVisibility() {
        guard shownTab == .tasks else { return }
        columnVisibility = RegularSplitVisibility.defaultVisibility(isWide: isWide)
    }
}

/// Default `NavigationSplitViewVisibility` used by `MacRootView`'s tasks split.
enum RegularSplitVisibility {
    static func defaultVisibility(isWide: Bool) -> NavigationSplitViewVisibility {
        isWide ? .all : .detailOnly
    }
}
