import SwiftUI

/// Desktop column and floating-panel sizing. Widths are measured inside the icon rail.
enum MacWorkspaceLayout {
    static let railWidth: CGFloat = 56
    static let detailPreferenceKey = "macDetailWidth"
    static let defaultDetailWidth: CGFloat = 420
    static let taskDivider: CGFloat = 9
    static let calendarDivider: CGFloat = 1
    static let calendarSidebarWidth: CGFloat = 236
    static let minListWidth: CGFloat = 360
    // Leave enough width for all seven day columns, even with the inspector open.
    static let minCalendarWidth: CGFloat = 420
    private static let maxDetailWidth: CGFloat = 720
    private static let taskMinDetail: CGFloat = 320
    private static let calendarMinDetail: CGFloat = 300
    private static let arrangePreferredWidth: CGFloat = 300

    static func isWide(workspaceWidth: CGFloat) -> Bool {
        workspaceWidth + railWidth >= 1100
    }

    static func defaultTaskSidebarVisibility(isWide: Bool) -> NavigationSplitViewVisibility {
        isWide ? .all : .detailOnly
    }

    static func calendarSidebarVisible(
        requested: Bool, workspaceWidth: CGFloat, detailOpen: Bool, arrangeOpen: Bool
    ) -> Bool {
        guard requested else { return false }
        guard detailOpen || arrangeOpen else { return true }
        guard isWide(workspaceWidth: workspaceWidth) else { return false }
        // The date editor must not shrink just because crossing the ordinary wide
        // breakpoint brought the sidebar back while Arrange is also open.
        if detailOpen && arrangeOpen {
            let required = calendarSidebarWidth + calendarDivider + minCalendarWidth
                + calendarMinDetail + calendarDivider + arrangePreferredWidth
            return workspaceWidth >= required
        }
        return true
    }

    static func taskDetailRange(availableWidth: CGFloat) -> ClosedRange<CGFloat> {
        paneRange(
            availableWidth: availableWidth,
            primaryMinimum: minListWidth,
            paneMinimum: taskMinDetail,
            paneMaximum: maxDetailWidth,
            dividerWidth: taskDivider
        )
    }

    struct CalendarColumns {
        var detailWidth: CGFloat
        var arrangeWidth: CGFloat
    }

    static func calendarColumns(
        workspaceWidth: CGFloat,
        sidebarVisible: Bool,
        detailOpen: Bool,
        arrangeOpen: Bool,
        preferredDetailWidth: CGFloat
    ) -> CalendarColumns {
        let available = max(0, workspaceWidth - (sidebarVisible ? calendarSidebarWidth + calendarDivider : 0))
        // Arrangement and the grid share space left by the protected editor minimum.
        // In 900pt windows both trailing panes can be open during an unconfirmed date draft.
        let reserveForDetail = detailOpen ? min(available, calendarMinDetail + calendarDivider) : 0
        let gridAndArrange = available - reserveForDetail
        let arrange = arrangeOpen
            ? min(arrangePreferredWidth, gridAndArrange * arrangePreferredWidth / (minCalendarWidth + arrangePreferredWidth))
            : 0
        let detail = detailOpen ? clamped(preferredDetailWidth, to: paneRange(
            availableWidth: available - arrange,
            primaryMinimum: minCalendarWidth,
            paneMinimum: calendarMinDetail,
            paneMaximum: min(maxDetailWidth, max(calendarMinDetail, workspaceWidth * 0.34)),
            dividerWidth: calendarDivider
        )) : 0
        return CalendarColumns(detailWidth: detail, arrangeWidth: arrange)
    }

    /// Keep editable controls at their known minimum where possible. If the user
    /// explicitly opens a sidebar in a narrow window, the list/grid yields rather
    /// than shrinking an editor below the width of its fixed date controls.
    private static func paneRange(
        availableWidth: CGFloat,
        primaryMinimum: CGFloat,
        paneMinimum: CGFloat,
        paneMaximum: CGFloat,
        dividerWidth: CGFloat
    ) -> ClosedRange<CGFloat> {
        let usable = max(0, availableWidth - dividerWidth)
        let minimum = min(paneMinimum, usable)
        return minimum...max(minimum, min(paneMaximum, usable - primaryMinimum))
    }

    static func clamped(_ preferred: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(preferred, range.lowerBound), range.upperBound)
    }

    struct SearchPanel {
        var width: CGFloat
        var height: CGFloat
        var top: CGFloat
    }

    static func searchPanel(in size: CGSize) -> SearchPanel {
        let top = min(72, max(0, (size.height - 300) / 2))
        return SearchPanel(
            width: min(640, max(0, size.width - 32)),
            height: min(560, max(0, size.height - top - 16)),
            top: top
        )
    }
}
