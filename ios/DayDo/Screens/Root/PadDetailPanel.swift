import Observation
import SwiftUI
import DayDoCore

/// Pure sizing and swipe-dismiss rules for iPad slide-in overlay panels
/// (right-side task detail and left-side list sidebar). Panels overlay the
/// full-width workspace and never reserve width from the content underneath.
enum PadPanelLayout {
    static let railWidth: CGFloat = 52
    static let landscapeDetailWidth: CGFloat = 420
    static let portraitDetailWidth: CGFloat = 560
    static let sidebarWidth: CGFloat = 280
    static let arrangeWidth: CGFloat = 300
    static let dividerWidth: CGFloat = 1

    /// Width of the right slide-in detail panel for the workspace beside `PadIconRail`:
    /// 420pt in landscape, 560pt in portrait, never wider than the workspace itself.
    static func detailWidth(for workspaceSize: CGSize) -> CGFloat {
        let isLandscape = workspaceSize.width > workspaceSize.height
        let preferred = isLandscape ? landscapeDetailWidth : portraitDetailWidth
        return max(0, min(preferred, workspaceSize.width))
    }

    /// Width of the left slide-in list sidebar, never wider than the workspace itself.
    static func sidebarWidth(for availableWidth: CGFloat) -> CGFloat {
        max(0, min(sidebarWidth, availableWidth))
    }

    /// Width of the right slide-in arrange-tasks panel over the calendar.
    static func arrangeWidth(for availableWidth: CGFloat) -> CGFloat {
        max(0, min(arrangeWidth, availableWidth))
    }

    static func allowsDetailSwipeDismiss(
        taskId: String,
        focusedTaskId: String?,
        subpageTaskId: String?
    ) -> Bool {
        focusedTaskId != taskId && subpageTaskId != taskId
    }

    static func shouldDismissRightPanel(
        translationX: CGFloat,
        predictedEndTranslationX: CGFloat,
        panelWidth: CGFloat
    ) -> Bool {
        guard panelWidth > 0, translationX > 16 else { return false }
        return translationX > panelWidth * 0.35 || predictedEndTranslationX > panelWidth * 0.5
    }

    static func shouldDismissLeftPanel(
        translationX: CGFloat,
        predictedEndTranslationX: CGFloat,
        panelWidth: CGFloat
    ) -> Bool {
        guard panelWidth > 0, translationX < -16 else { return false }
        return translationX < -panelWidth * 0.35 || predictedEndTranslationX < -panelWidth * 0.5
    }
}

/// Per-frame horizontal drag offset for iPad slide-in panels so drag updates do not
/// re-render the underlying workspace.
@Observable
final class PadPanelDragState {
    var offset: CGFloat = 0
}

/// Shared right slide-in task detail panel for iPad regular width (Tasks, Calendar, Search).
/// Overlays the full-width workspace with a dimmed scrim; closes via ×, scrim tap, or right swipe.
struct PadDetailPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var taskId: String?
    var onClose: (String) -> Void

    @State private var fullWorkspaceSize: CGSize = .zero
    @State private var drag = PadPanelDragState()
    @State private var dragAxis: DragAxis?
    @GestureState private var isDragging = false

    private enum DragAxis { case horizontal, vertical }

    var body: some View {
        let isPresented = taskId != nil
        let swipeDismissEnabled = taskId.map {
            PadPanelLayout.allowsDetailSwipeDismiss(
                taskId: $0,
                focusedTaskId: model.inlineDetailFocusedTaskId,
                subpageTaskId: model.inlineDetailSubpageTaskId
            )
        } ?? false
        GeometryReader { geo in
            let workspaceSize = fullWorkspaceSize.width > 0 ? fullWorkspaceSize : geo.size
            let panelWidth = PadPanelLayout.detailWidth(for: workspaceSize)
            let dragX: CGFloat = reduceMotion ? 0 : drag.offset
            let exposedWidth = max(0, workspaceSize.width - panelWidth + dragX)
            let scrimProgress: CGFloat = panelWidth > 0
                ? max(0, min(1, 1 - dragX / panelWidth))
                : 1

            ZStack(alignment: .trailing) {
                if let taskId {
                    Palette.scrim
                        .opacity(scrimProgress)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                        .zIndex(1)

                    if exposedWidth >= 1 {
                        Color.clear
                            .contentShape(Rectangle())
                            .ignoresSafeArea()
                            .frame(width: exposedWidth)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .onTapGesture { dismiss(taskId) }
                            .accessibilityLabel("關閉詳情")
                            .accessibilityIdentifier("pad.detailScrim")
                            .accessibilityAddTraits(.isButton)
                            .zIndex(1.5)
                    }

                    TaskDetailContent(
                        taskId: taskId,
                        isInline: true,
                        showCloseButton: true,
                        onClose: { dismiss(taskId) }
                    )
                    .id(taskId)
                    .frame(width: panelWidth)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Palette.separator)
                            .frame(width: PadPanelLayout.dividerWidth)
                            .ignoresSafeArea()
                    }
                    .shadow(color: Palette.navShadow, radius: 20, x: -4, y: 0)
                    .offset(x: dragX)
                    .simultaneousGesture(
                        rightSwipeGesture(taskId: taskId, panelWidth: panelWidth),
                        isEnabled: swipeDismissEnabled
                    )
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .animation(Motion.drawer(reduceMotion), value: isPresented)
        }
        .allowsHitTesting(isPresented)
        .background {
            // Measure the keyboard-invariant workspace bounds so raising the software keyboard
            // in portrait does not make width > height and shrink the 560pt panel to 420pt.
            Color.clear
                .ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { fullWorkspaceSize = $0 }
        }
        .onChange(of: taskId) { _, newId in
            if newId != nil {
                drag.offset = 0
                dragAxis = nil
            }
        }
        .onChange(of: swipeDismissEnabled) { _, enabled in
            if !enabled && drag.offset != 0 {
                dragAxis = nil
                withAnimation(Motion.rowSwipe(reduceMotion)) {
                    drag.offset = 0
                }
            }
        }
        .onChange(of: isDragging) { _, active in
            if !active && drag.offset != 0 && taskId != nil {
                dragAxis = nil
                withAnimation(Motion.rowSwipe(reduceMotion)) {
                    drag.offset = 0
                }
            }
        }
    }

    private func rightSwipeGesture(taskId: String, panelWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($isDragging) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard PadPanelLayout.allowsDetailSwipeDismiss(
                    taskId: taskId,
                    focusedTaskId: model.inlineDetailFocusedTaskId,
                    subpageTaskId: model.inlineDetailSubpageTaskId
                ) else { return }
                if dragAxis == nil {
                    if value.translation.width > 0 && value.translation.width > abs(value.translation.height) * 1.2 {
                        dragAxis = .horizontal
                    } else {
                        dragAxis = .vertical
                    }
                }
                if dragAxis == .horizontal {
                    drag.offset = max(0, value.translation.width)
                }
            }
            .onEnded { value in
                let wasHorizontal = dragAxis == .horizontal
                dragAxis = nil
                guard wasHorizontal,
                      PadPanelLayout.allowsDetailSwipeDismiss(
                          taskId: taskId,
                          focusedTaskId: model.inlineDetailFocusedTaskId,
                          subpageTaskId: model.inlineDetailSubpageTaskId
                      ) else {
                    if drag.offset != 0 {
                        withAnimation(Motion.rowSwipe(reduceMotion)) {
                            drag.offset = 0
                        }
                    }
                    return
                }
                if PadPanelLayout.shouldDismissRightPanel(
                    translationX: value.translation.width,
                    predictedEndTranslationX: value.predictedEndTranslation.width,
                    panelWidth: panelWidth
                ) {
                    dismiss(taskId)
                } else {
                    withAnimation(Motion.rowSwipe(reduceMotion)) {
                        drag.offset = 0
                    }
                }
            }
    }

    private func dismiss(_ taskId: String) {
        withAnimation(Motion.drawer(reduceMotion)) {
            onClose(taskId)
        }
    }
}
