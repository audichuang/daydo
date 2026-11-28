import SwiftUI
import UIKit
import DayDoCore

/// iPad shell (regular width): far-left icon rail plus each tab's workspace.
/// The Mac shell is `MacRootView`; keep Mac branches out of here.
struct RegularSplitView: View {
    @Environment(AppModel.self) private var model
    @State private var calendarPath = NavigationPath()
    @State private var searchPath = NavigationPath()

    var body: some View {
        HStack(spacing: 0) {
            PadIconRail()
            tabContent(model.tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: model.tab) { _, tab in
            if tab != .calendar { calendarPath = NavigationPath() }
            if tab != .search { searchPath = NavigationPath() }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: MainTab) -> some View {
        switch tab {
        case .tasks:
            PadTaskColumns()
        case .calendar:
            NavigationStack(path: $calendarPath) {
                CalendarScreen()
            }
        case .search:
            NavigationStack(path: $searchPath) {
                SearchScreen()
            }
        case .settings:
            SettingsScreen()
        }
    }
}

/// Default `NavigationSplitViewVisibility` used by `MacRootView`'s two-column tasks split.
enum RegularSplitVisibility {
    static func defaultVisibility(
        wide: Bool,
        isTasks: Bool,
        isKanban: Bool
    ) -> NavigationSplitViewVisibility {
        if wide { return .all }
        return (isTasks && !isKanban) ? .doubleColumn : .detailOnly
    }
}
