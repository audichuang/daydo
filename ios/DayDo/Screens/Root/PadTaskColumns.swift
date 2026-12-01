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

/// iPad tasks tab content: full-width task list (or kanban) with a left slide-in
/// list sidebar (hidden by default in both orientations) and the shared right
/// slide-in task detail panel. Neither panel reserves width from the list.
struct PadTaskColumns: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sidebarOpen = false

    var body: some View {
        let hasOverlay = sidebarOpen || model.inlineTaskId != nil

        PadModalWorkspace(isObscured: hasOverlay) {
            TaskListScreen(scope: model.scope)
                .environment(\.padSidebarToggle, PadSidebarToggle(isVisible: sidebarOpen) {
                    toggleSidebar()
                })
        } overlays: {
            PadSidebarPanel(isOpen: sidebarOpen, onClose: closeSidebar)

            PadDetailPanel(taskId: model.inlineTaskId) { taskId in
                model.closeInlineDetail(\.selectedTaskId, showing: taskId)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: sidebarOpen)
        .onChange(of: model.selectedTaskId) { _, newId in
            if newId != nil && sidebarOpen {
                closeSidebar()
            }
        }
    }

    private func toggleSidebar() {
        withAnimation(Motion.drawer(reduceMotion)) {
            sidebarOpen.toggle()
        }
    }

    private func closeSidebar() {
        withAnimation(Motion.drawer(reduceMotion)) {
            sidebarOpen = false
        }
    }
}

/// Left slide-in list sidebar overlay for iPad Tasks; choosing a list, tapping
/// the dimmed scrim, or swiping left slides it out.
private struct PadSidebarPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isOpen: Bool
    var onClose: () -> Void

    @State private var rowDragging = false
    @State private var drag = PadPanelDragState()

    var body: some View {
        GeometryReader { geo in
            let sidebarWidth = PadPanelLayout.sidebarWidth(for: geo.size.width)
            let dragX: CGFloat = reduceMotion ? 0 : drag.offset
            let exposedScrimWidth = max(0, geo.size.width - sidebarWidth - dragX)
            let scrimProgress: CGFloat = sidebarWidth > 0
                ? max(0, min(1, 1 + dragX / sidebarWidth))
                : 1

            ZStack(alignment: .leading) {
                if isOpen {
                    Palette.scrim
                        .opacity(scrimProgress)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                        .zIndex(1)

                    if exposedScrimWidth >= 1 {
                        Color.clear
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .frame(width: exposedScrimWidth)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                            .onTapGesture { dismiss() }
                            .accessibilityLabel("關閉側邊欄")
                            .accessibilityIdentifier("pad.sidebarScrim")
                            .accessibilityAddTraits(.isButton)
                            .zIndex(1.5)
                    }

                    DrawerView(close: dismiss, rowDragging: $rowDragging, isSidebar: true)
                        .frame(width: sidebarWidth)
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(Palette.separator)
                                .frame(width: PadPanelLayout.dividerWidth)
                                .ignoresSafeArea()
                        }
                        .shadow(color: Palette.navShadow, radius: 20, x: 4, y: 0)
                        .offset(x: dragX)
                        .padPanelSwipeDismiss(
                            drag, direction: .left, panelWidth: sidebarWidth,
                            canDismiss: { !rowDragging },
                            onDismiss: dismiss
                        )
                        .transition(reduceMotion ? .opacity : .move(edge: .leading))
                        .zIndex(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .animation(Motion.drawer(reduceMotion), value: isOpen)
        }
        .allowsHitTesting(isOpen)
        .onChange(of: isOpen) { _, open in
            if open {
                drag.reset()
                rowDragging = false
            }
        }
    }

    private func dismiss() {
        rowDragging = false
        onClose()
    }
}
