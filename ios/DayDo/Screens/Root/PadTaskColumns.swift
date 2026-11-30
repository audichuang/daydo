import SwiftUI
import DayDoCore

struct PadSidebarToggle {
    var isVisible: Bool
    var toggle: () -> Void
}

extension EnvironmentValues {
    /// iPad only: shows/hides the list sidebar from the task list's top bar.
    @Entry var padSidebarToggle: PadSidebarToggle? = nil
}

/// Shared width rule for iPad regular inline detail panes (Tasks and Calendar):
/// side-by-side when content (>= 360pt) + 1pt divider + detail (>= 320pt) fit,
/// otherwise full-width overlay so mounted editors preserve drafts across resizing.
enum PadInlineDetailLayout {
    static let minDetailWidth: CGFloat = 320
    static let minContentWidth: CGFloat = 360
    static let dividerWidth: CGFloat = 1

    enum Presentation: Equatable {
        /// No task selected.
        case none
        /// Window fits content (>= 360pt) + divider + detail (>= 320pt) side by side.
        case sideBySide
        /// Window is too narrow for content + detail side by side: keep the same detail view
        /// mounted as a full-width overlay so drafts survive resizing.
        case fullWidth
    }

    struct Metrics: Equatable {
        let canShowSideBySide: Bool
        let presentation: Presentation
        let detailWidth: CGFloat
        /// Trailing space reserved on the base workspace for a side-by-side detail pane + divider.
        let reservedTrailingWidth: CGFloat
    }

    static func canShowSideBySide(availableWidth: CGFloat) -> Bool {
        availableWidth >= minContentWidth + dividerWidth + minDetailWidth
    }

    static func resolve(
        availableWidth: CGFloat,
        preferredDetailWidth: CGFloat,
        hasSelection: Bool
    ) -> Metrics {
        let fitsSideBySide = canShowSideBySide(availableWidth: availableWidth)
        guard hasSelection else {
            return Metrics(
                canShowSideBySide: fitsSideBySide,
                presentation: .none,
                detailWidth: preferredDetailWidth,
                reservedTrailingWidth: 0
            )
        }
        if fitsSideBySide {
            let maxDetail = max(minDetailWidth, availableWidth - minContentWidth - dividerWidth)
            let detailWidth = min(preferredDetailWidth, maxDetail)
            return Metrics(
                canShowSideBySide: true,
                presentation: .sideBySide,
                detailWidth: detailWidth,
                reservedTrailingWidth: detailWidth + dividerWidth
            )
        }
        return Metrics(
            canShowSideBySide: false,
            presentation: .fullWidth,
            detailWidth: availableWidth,
            reservedTrailingWidth: 0
        )
    }
}

/// Shared right-side / full-width inline detail pane wrapper used by iPad Tasks
/// (`PadTaskColumns`) and regular-width Calendar (`CalendarScreen`).
struct InlineDetailPane: View {
    var taskId: String
    var presentation: PadInlineDetailLayout.Presentation
    var width: CGFloat
    var onClose: () -> Void

    var body: some View {
        TaskDetailContent(
            taskId: taskId,
            isInline: true,
            showCloseButton: true,
            showBackButton: presentation == .fullWidth,
            onClose: onClose
        )
        .id(taskId)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .padding(.leading, presentation == .sideBySide ? PadInlineDetailLayout.dividerWidth : 0)
        .overlay(alignment: .leading) {
            if presentation == .sideBySide {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(width: PadInlineDetailLayout.dividerWidth)
                    .ignoresSafeArea()
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// Pure column-width budget for the iPad Tasks tab (rail + collapsible sidebar +
/// list + on-demand inline detail), delegating inline-detail sizing to `PadInlineDetailLayout`.
enum PadTasksLayout {
    static let railWidth: CGFloat = 52
    static let defaultSidebarWidth: CGFloat = 272
    static let wideSidebarWidth: CGFloat = 280
    static let defaultDetailWidth: CGFloat = 380
    static let wideDetailWidth: CGFloat = 400
    static let minDetailWidth: CGFloat = PadInlineDetailLayout.minDetailWidth
    static let minListWidth: CGFloat = PadInlineDetailLayout.minContentWidth
    static let wideThreshold: CGFloat = 1280
    static let dividerWidth: CGFloat = PadInlineDetailLayout.dividerWidth

    typealias DetailPresentation = PadInlineDetailLayout.Presentation

    struct Metrics: Equatable {
        /// True when the window can host list + side-by-side detail (collapsing the sidebar first).
        let inlineDetailAvailable: Bool
        /// How the selected task's detail is presented without tearing down its view tree.
        let detailPresentation: DetailPresentation
        /// True when the list sidebar fits side-by-side without pushing list below `minListWidth`.
        let canDockSidebar: Bool
        let showDockedSidebar: Bool
        let showOverlaySidebar: Bool
        let sidebarWidth: CGFloat
        let detailWidth: CGFloat
        /// Trailing space reserved on the base workspace for a side-by-side detail pane + divider.
        let detailReservedTrailingWidth: CGFloat
    }

    static func canShowInlineDetail(totalWidth: CGFloat) -> Bool {
        PadInlineDetailLayout.canShowSideBySide(availableWidth: max(0, totalWidth - railWidth))
    }

    static func resolve(
        totalWidth: CGFloat,
        sidebarPreferredOpen: Bool,
        overlaySidebarOpen: Bool,
        hasSelection: Bool
    ) -> Metrics {
        let contentWidth = max(0, totalWidth - railWidth)
        let sidebarWidth = totalWidth >= wideThreshold ? wideSidebarWidth : defaultSidebarWidth
        let preferredDetail = totalWidth >= wideThreshold ? wideDetailWidth : defaultDetailWidth
        let inlineDetailAvailable = canShowInlineDetail(totalWidth: totalWidth)

        if hasSelection {
            if inlineDetailAvailable {
                let fitsAllThree = (contentWidth - sidebarWidth - dividerWidth) >= minListWidth + dividerWidth + preferredDetail
                let canDockSidebar = fitsAllThree
                let showDocked = sidebarPreferredOpen && canDockSidebar
                let remainingForListAndDetail = contentWidth - (showDocked ? sidebarWidth + dividerWidth : 0)
                let detail = PadInlineDetailLayout.resolve(
                    availableWidth: remainingForListAndDetail,
                    preferredDetailWidth: preferredDetail,
                    hasSelection: true
                )
                return Metrics(
                    inlineDetailAvailable: true,
                    detailPresentation: detail.presentation,
                    canDockSidebar: canDockSidebar,
                    showDockedSidebar: showDocked,
                    showOverlaySidebar: !canDockSidebar && overlaySidebarOpen,
                    sidebarWidth: sidebarWidth,
                    detailWidth: detail.detailWidth,
                    detailReservedTrailingWidth: detail.reservedTrailingWidth
                )
            } else {
                let detail = PadInlineDetailLayout.resolve(
                    availableWidth: contentWidth,
                    preferredDetailWidth: preferredDetail,
                    hasSelection: true
                )
                return Metrics(
                    inlineDetailAvailable: false,
                    detailPresentation: detail.presentation,
                    canDockSidebar: false,
                    showDockedSidebar: false,
                    showOverlaySidebar: false,
                    sidebarWidth: sidebarWidth,
                    detailWidth: detail.detailWidth,
                    detailReservedTrailingWidth: detail.reservedTrailingWidth
                )
            }
        } else {
            let canDockSidebar = contentWidth >= sidebarWidth + dividerWidth + minListWidth
            let showDocked = sidebarPreferredOpen && canDockSidebar
            return Metrics(
                inlineDetailAvailable: inlineDetailAvailable,
                detailPresentation: .none,
                canDockSidebar: canDockSidebar,
                showDockedSidebar: showDocked,
                showOverlaySidebar: !canDockSidebar && overlaySidebarOpen,
                sidebarWidth: sidebarWidth,
                detailWidth: preferredDetail,
                detailReservedTrailingWidth: 0
            )
        }
    }
}

/// iPad tasks tab content: collapsible list sidebar, flexible task list (list or kanban),
/// and a single persistent detail pane that switches between side-by-side and full-width
/// overlay across width changes without tearing down unsaved drafts.
struct PadTaskColumns: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sidebarPreferredOpen = true
    @State private var overlaySidebarOpen = false

    var body: some View {
        GeometryReader { geo in
            let totalWidth = geo.size.width + PadIconRail.width
            let layout = PadTasksLayout.resolve(
                totalWidth: totalWidth,
                sidebarPreferredOpen: sidebarPreferredOpen,
                overlaySidebarOpen: overlaySidebarOpen,
                hasSelection: model.inlineTaskId != nil
            )
            let isSidebarVisible = layout.showDockedSidebar || layout.showOverlaySidebar

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if layout.showDockedSidebar {
                        DrawerView(close: {}, rowDragging: .constant(false), isSidebar: true)
                            .frame(width: layout.sidebarWidth)
                        Rectangle()
                            .fill(Palette.separator)
                            .frame(width: PadTasksLayout.dividerWidth)
                            .ignoresSafeArea()
                    }

                    NavigationStack {
                        TaskListScreen(scope: model.scope)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.padSidebarToggle, PadSidebarToggle(isVisible: isSidebarVisible) {
                        toggleSidebar(canDock: layout.canDockSidebar)
                    })
                }
                .padding(.trailing, layout.detailReservedTrailingWidth)
                .allowsHitTesting(!layout.showOverlaySidebar && layout.detailPresentation != .fullWidth)
                .accessibilityHidden(layout.showOverlaySidebar || layout.detailPresentation == .fullWidth)

                if let taskId = model.inlineTaskId {
                    InlineDetailPane(taskId: taskId, presentation: layout.detailPresentation, width: layout.detailWidth) {
                        withAnimation(Motion.layout(reduceMotion)) {
                            model.closeInlineDetail(\.selectedTaskId, showing: taskId)
                        }
                    }
                    .allowsHitTesting(!layout.showOverlaySidebar)
                    .accessibilityHidden(layout.showOverlaySidebar)
                }

                if layout.showOverlaySidebar {
                    Palette.scrim
                        .ignoresSafeArea()
                        .onTapGesture { closeOverlaySidebar() }
                        .accessibilityLabel("關閉側邊欄")
                        .accessibilityAddTraits(.isButton)

                    HStack(spacing: 0) {
                        DrawerView(close: closeOverlaySidebar, rowDragging: .constant(false), isSidebar: true)
                            .frame(width: layout.sidebarWidth)
                        Rectangle()
                            .fill(Palette.separator)
                            .frame(width: PadTasksLayout.dividerWidth)
                            .ignoresSafeArea()
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .leading))
                }
            }
            .onChange(of: layout.canDockSidebar) { _, canDock in
                if canDock && overlaySidebarOpen {
                    overlaySidebarOpen = false
                }
            }
            .onChange(of: layout.detailPresentation) { _, presentation in
                if presentation == .fullWidth && overlaySidebarOpen {
                    overlaySidebarOpen = false
                }
            }
            .onChange(of: model.selectedTaskId) { _, _ in
                if overlaySidebarOpen {
                    overlaySidebarOpen = false
                }
            }
        }
    }

    private func toggleSidebar(canDock: Bool) {
        if canDock {
            withAnimation(Motion.layout(reduceMotion)) {
                sidebarPreferredOpen.toggle()
            }
        } else {
            withAnimation(Motion.drawer(reduceMotion)) {
                overlaySidebarOpen.toggle()
            }
        }
    }

    private func closeOverlaySidebar() {
        withAnimation(Motion.drawer(reduceMotion)) {
            overlaySidebarOpen = false
        }
    }
}
