import Observation
import SwiftUI
import DayDoCore

/// Pure sizing and swipe-dismiss rules for iPad slide-in overlay panels
/// (right-side task detail and left-side list sidebar), plus the calendar arrange panel.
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

    /// Width of the right arrange-tasks panel beside the calendar.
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

    static func shouldDismiss(
        direction: PadPanelDismissDirection,
        translationX: CGFloat,
        predictedEndTranslationX: CGFloat,
        panelWidth: CGFloat
    ) -> Bool {
        let distance = direction.outwardDistance(translationX)
        let predictedDistance = direction.outwardDistance(predictedEndTranslationX)
        guard panelWidth > 0, distance > 16 else { return false }
        return distance > panelWidth * 0.35 || predictedDistance > panelWidth * 0.5
    }
}

enum PadPanelDismissDirection {
    case left, right

    fileprivate func outwardDistance(_ translationX: CGFloat) -> CGFloat {
        self == .right ? translationX : -translationX
    }

    fileprivate func offset(for translationX: CGFloat) -> CGFloat {
        self == .right ? max(0, translationX) : min(0, translationX)
    }
}

/// Holds per-frame drag state outside the workspace's view state. Axis locking
/// survives subsequent changes in finger direction until the gesture ends/cancels.
@Observable
final class PadPanelDragState {
    private(set) var offset: CGFloat = 0
    @ObservationIgnored private var isHorizontal: Bool?

    func update(direction: PadPanelDismissDirection, translation: CGSize) {
        if isHorizontal == nil {
            isHorizontal = direction.outwardDistance(translation.width) > abs(translation.height) * 1.2
        }
        if isHorizontal == true {
            offset = direction.offset(for: translation.width)
        }
    }

    func finish(
        direction: PadPanelDismissDirection,
        translationX: CGFloat,
        predictedEndTranslationX: CGFloat,
        panelWidth: CGFloat,
        enabled: Bool
    ) -> Bool {
        let wasHorizontal = isHorizontal == true
        isHorizontal = nil
        return wasHorizontal && enabled && PadPanelLayout.shouldDismiss(
            direction: direction,
            translationX: translationX,
            predictedEndTranslationX: predictedEndTranslationX,
            panelWidth: panelWidth
        )
    }

    /// GestureState also becomes inactive after a successful onEnded callback.
    /// Do not snap an already-dismissing panel back before its exit transition.
    func cancelIfTracking() {
        if isHorizontal != nil { reset() }
    }

    func reset() {
        isHorizontal = nil
        offset = 0
    }
}

/// The three iPad slide-in panels share gesture mechanics, not their layout.
/// A live predicate disables recognition and is rechecked at gesture callbacks,
/// because task text focus, a subpage, or row dragging can change during a swipe.
private struct PadPanelSwipeDismiss: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDragging = false

    var drag: PadPanelDragState
    var direction: PadPanelDismissDirection
    var panelWidth: CGFloat
    var canDismiss: () -> Bool
    var onDismiss: () -> Void

    func body(content: Content) -> some View {
        let enabled = canDismiss()
        content
            .simultaneousGesture(swipeGesture, isEnabled: enabled)
            .onChange(of: enabled) { _, enabled in
                if !enabled { resetDrag() }
            }
            .onChange(of: isDragging) { _, active in
                if !active {
                    withAnimation(Motion.rowSwipe(reduceMotion)) {
                        drag.cancelIfTracking()
                    }
                }
            }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard canDismiss() else { return }
                drag.update(direction: direction, translation: value.translation)
            }
            .onEnded { value in
                if drag.finish(
                    direction: direction,
                    translationX: value.translation.width,
                    predictedEndTranslationX: value.predictedEndTranslation.width,
                    panelWidth: panelWidth,
                    enabled: canDismiss()
                ) {
                    onDismiss()
                } else {
                    resetDrag()
                }
            }
    }

    private func resetDrag() {
        withAnimation(Motion.rowSwipe(reduceMotion)) {
            drag.reset()
        }
    }
}

extension View {
    func padPanelSwipeDismiss(
        _ drag: PadPanelDragState,
        direction: PadPanelDismissDirection,
        panelWidth: CGFloat,
        canDismiss: @escaping () -> Bool,
        onDismiss: @escaping () -> Void
    ) -> some View {
        modifier(PadPanelSwipeDismiss(
            drag: drag, direction: direction, panelWidth: panelWidth,
            canDismiss: canDismiss, onDismiss: onDismiss
        ))
    }
}

/// Hosts the iPad-only modal workspace and its sibling slide-in overlays.
/// UIKit controls inside NavigationStack need their own accessibility bridge;
/// applying only the outside modifiers does not hide all descendants. Do not apply
/// accessibilityHidden(false) when the workspace is visible: it can unhide clipped
/// descendants such as collapsed calendar weeks.
struct PadModalWorkspace<Workspace: View, Overlays: View>: View {
    var isObscured: Bool
    var path: Binding<NavigationPath>?
    @ViewBuilder var workspace: () -> Workspace
    @ViewBuilder var overlays: () -> Overlays

    init(
        isObscured: Bool,
        path: Binding<NavigationPath>? = nil,
        @ViewBuilder workspace: @escaping () -> Workspace,
        @ViewBuilder overlays: @escaping () -> Overlays
    ) {
        self.isObscured = isObscured
        self.path = path
        self.workspace = workspace
        self.overlays = overlays
    }

    var body: some View {
        ZStack {
            navigation
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(!isObscured)
                .accessibilityElement(children: isObscured ? .ignore : .contain)
                .accessibilityHidden(true, isEnabled: isObscured)
            overlays()
        }
    }

    @ViewBuilder
    private var navigation: some View {
        if let path {
            NavigationStack(path: path) { isolatedWorkspace }
        } else {
            NavigationStack { isolatedWorkspace }
        }
    }

    private var isolatedWorkspace: some View {
        workspace()
            .enclosingNavigationAccessibilityHidden(isObscured)
            .accessibilityElement(children: isObscured ? .ignore : .contain)
            .accessibilityHidden(true, isEnabled: isObscured)
    }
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

    var body: some View {
        let isPresented = taskId != nil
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
                    .padPanelSwipeDismiss(
                        drag, direction: .right, panelWidth: panelWidth,
                        canDismiss: {
                            PadPanelLayout.allowsDetailSwipeDismiss(
                                taskId: taskId,
                                focusedTaskId: model.inlineDetailFocusedTaskId,
                                subpageTaskId: model.inlineDetailSubpageTaskId
                            )
                        },
                        onDismiss: { dismiss(taskId) }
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
            if newId != nil { drag.reset() }
        }
    }

    private func dismiss(_ taskId: String) {
        withAnimation(Motion.drawer(reduceMotion)) {
            onClose(taskId)
        }
    }
}
