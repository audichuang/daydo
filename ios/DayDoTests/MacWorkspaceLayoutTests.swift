import XCTest
import SwiftUI
@testable import DayDo

final class MacWorkspaceLayoutTests: XCTestCase {
    func testTaskColumnsReserveDividerAndMainWidthWhenRoomAllows() {
        // 900pt window without sidebar: keep the entire 360pt list.
        let available: CGFloat = 900 - MacWorkspaceLayout.railWidth
        let range = MacWorkspaceLayout.taskDetailRange(availableWidth: available)
        XCTAssertEqual(range.lowerBound, 320)
        XCTAssertEqual(range.upperBound, available - 360 - 9)
        XCTAssertEqual(MacWorkspaceLayout.clamped(720, to: range), range.upperBound)
        XCTAssertEqual(MacWorkspaceLayout.clamped(320, to: range), 320)

        // At 1400pt without the sidebar the original stored preference fits again.
        XCTAssertEqual(MacWorkspaceLayout.clamped(720, to: MacWorkspaceLayout.taskDetailRange(availableWidth: 1344)), 720)
    }

    func testNarrowWindowWithSidebarSharesWidthRatherThanForcingTheDetailMinimum() {
        let available: CGFloat = 900 - 56 - 196
        let range = MacWorkspaceLayout.taskDetailRange(availableWidth: available)
        let detail = MacWorkspaceLayout.clamped(720, to: range)
        let list = available - MacWorkspaceLayout.taskDivider - detail
        XCTAssertEqual(range.lowerBound, range.upperBound)
        XCTAssertLessThan(detail, 320)
        XCTAssertGreaterThan(list, 319)
        XCTAssertEqual(list / detail, 360 / 320, accuracy: 0.001)
    }

    func testCalendarSidebarUsesSameBreakpointAsTasks() {
        for window: CGFloat in [900, 1099, 1100, 1400] {
            let workspace = window - MacWorkspaceLayout.railWidth
            XCTAssertEqual(MacWorkspaceLayout.isWide(workspaceWidth: workspace), window >= 1100)
            XCTAssertEqual(MacWorkspaceLayout.calendarSidebarVisible(requested: true, workspaceWidth: workspace, hasTrailingPane: true), window >= 1100)
            XCTAssertTrue(MacWorkspaceLayout.calendarSidebarVisible(requested: true, workspaceWidth: workspace, hasTrailingPane: false))
            XCTAssertFalse(MacWorkspaceLayout.calendarSidebarVisible(requested: false, workspaceWidth: workspace, hasTrailingPane: false))
        }
    }

    func testCalendarPanesReserveTheGridAtOrdinaryWindowSizes() {
        for window: CGFloat in [900, 1100, 1400] {
            let workspace = window - MacWorkspaceLayout.railWidth
            let sidebar = MacWorkspaceLayout.calendarSidebarVisible(requested: true, workspaceWidth: workspace, hasTrailingPane: true)
            let available = workspace - (sidebar ? MacWorkspaceLayout.calendarSidebarWidth + MacWorkspaceLayout.calendarDivider : 0)
            for preferred: CGFloat in [320, 420, 720] {
                let detail = MacWorkspaceLayout.calendarColumns(
                    workspaceWidth: workspace, sidebarVisible: sidebar, detailOpen: true, arrangeOpen: false,
                    preferredDetailWidth: preferred
                )
                XCTAssertEqual(detail.arrangeWidth, 0)
                XCTAssertGreaterThanOrEqual(detail.detailWidth, 300)
                XCTAssertGreaterThanOrEqual(available - detail.detailWidth - MacWorkspaceLayout.calendarDivider, 420)
                let arrange = MacWorkspaceLayout.calendarColumns(
                    workspaceWidth: workspace, sidebarVisible: sidebar, detailOpen: false, arrangeOpen: true,
                    preferredDetailWidth: preferred
                )
                XCTAssertEqual(arrange.detailWidth, 0)
                XCTAssertEqual(arrange.arrangeWidth, 300)
                XCTAssertGreaterThanOrEqual(available - arrange.arrangeWidth, 420)
            }
        }
    }

    func testCalendarDateDraftAndArrangePanelCanFitTogether() {
        let layout = MacWorkspaceLayout.calendarColumns(
            workspaceWidth: 844, sidebarVisible: false, detailOpen: true, arrangeOpen: true,
            preferredDetailWidth: 420
        )
        XCTAssertGreaterThan(layout.detailWidth, 0)
        XCTAssertGreaterThan(layout.arrangeWidth, 0)
        XCTAssertLessThan(layout.detailWidth + layout.arrangeWidth + MacWorkspaceLayout.calendarDivider, 844)
    }

    func testSearchPanelFitsShortAndNarrowWindows() {
        let wide = MacWorkspaceLayout.searchPanel(in: CGSize(width: 1344, height: 900))
        XCTAssertEqual(wide.width, 640)
        XCTAssertEqual(wide.height, 560)
        XCTAssertEqual(wide.top, 72)
        let narrow = MacWorkspaceLayout.searchPanel(in: CGSize(width: 550, height: 350))
        XCTAssertEqual(narrow.width, 518)
        XCTAssertEqual(narrow.top, 25)
        XCTAssertEqual(narrow.height + narrow.top + 16, 350)
    }
}
