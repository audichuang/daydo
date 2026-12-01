import SwiftUI
import UIKit
import DayDoCore

extension EnvironmentValues {
    /// Mac only: shows/hides the list sidebar from the list column's own top bar (the
    /// navigation bar that hosted the system toggle is hidden on Mac).
    @Entry var macSidebarToggle: (() -> Void)? = nil
}

/// Mac tasks tab content: list (or kanban) taking the free width, detail pane on the right
/// with a draggable divider. List mode keeps the pane open, showing today's timeline until a
/// task is selected; kanban opens it only for a selected card.
struct MacTaskColumns: View {
    @Environment(AppModel.self) private var model
    var showsTimeline: Bool
    @AppStorage(MacWorkspaceLayout.detailPreferenceKey) private var detailWidth: Double = Double(MacWorkspaceLayout.defaultDetailWidth)
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let widthRange = MacWorkspaceLayout.taskDetailRange(availableWidth: geo.size.width)
            let width = MacWorkspaceLayout.clamped(CGFloat(detailWidth), to: widthRange)
            HStack(spacing: 0) {
                TaskListScreen(scope: model.scope)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsTimeline || model.inlineTaskId != nil {
                    divider(width: width, range: widthRange)
                    Group {
                        if let taskId = model.inlineTaskId {
                            TaskDetailContent(taskId: taskId, isInline: true, showCloseButton: true) {
                                model.closeInlineDetail(\.selectedTaskId, showing: taskId)
                            }
                            .id(taskId)
                        } else {
                            MacTodayTimeline()
                        }
                    }
                    .frame(width: width)
                }
            }
        }
    }

    private func divider(width: CGFloat, range: ClosedRange<CGFloat>) -> some View {
        Rectangle().fill(Palette.separator).frame(width: 1)
            .frame(width: MacWorkspaceLayout.taskDivider)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        guard range.lowerBound < range.upperBound else { return }
                        let start = dragStart ?? Double(width)
                        if dragStart == nil { dragStart = start }
                        detailWidth = Double(MacWorkspaceLayout.clamped(CGFloat(start) - v.translation.width, to: range))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityHidden(true)
            .ignoresSafeArea()
    }
}
