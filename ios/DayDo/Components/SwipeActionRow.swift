import SwiftUI
import UIKit

/// One circular pill action revealed by a horizontal swipe on `SwipeActionRow`.
struct SwipeAction: Identifiable {
    let id: String
    let label: String
    let systemName: String
    let background: Color
    let foreground: Color
    let role: ButtonRole?
    let action: () -> Void

    init(
        id: String? = nil,
        label: String,
        systemName: String,
        background: Color,
        foreground: Color = Palette.swipeForeground,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) {
        self.id = id ?? label
        self.label = label
        self.systemName = systemName
        self.background = background
        self.foreground = foreground
        self.role = role
        self.action = action
    }
}

enum SwipeRowShiftStyle {
    /// Slides the row horizontally without resizing it (prevents multiline reflow on task rows).
    case slide
    /// Shrinks the row's leading/trailing padding (keeps leading icons & pill highlights visible in drawers).
    case compress
}

/// Shared progressive horizontal swipe row for iPhone/iPad lists and the list drawer.
/// Coordinates one open row at a time via `swipedId`, uses UIKit pan recognition with
/// horizontal dominance + minimumDistance so vertical ScrollView scrolling, taps, long-press
/// context menus, C6 drag-reorder, and edge drawer swipes pass through cleanly.
struct SwipeActionRow<ID: Hashable, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var id: ID
    @Binding var swipedId: ID?
    var activeDrag: Binding<Bool>? = nil
    var leadingActions: [SwipeAction] = []
    var trailingActions: [SwipeAction] = []
    var shiftStyle: SwipeRowShiftStyle = .slide
    var excludeLeadingEdgeWidth: CGFloat = 0
    var minimumDistance: CGFloat = 10
    var minHeight: CGFloat? = nil
    @ViewBuilder var content: (_ isSwiped: Bool) -> Content

    @State private var baseOffset: CGFloat = 0
    @State private var dragDelta: CGFloat = 0
    @State private var passedMinimumDistance = false

    private let btnSize: CGFloat = 46
    private let btnSpacing: CGFloat = 8
    private let edgePad: CGFloat = 6

    private func stopWidth(for count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return btnSize * CGFloat(count) + btnSpacing * CGFloat(count - 1) + edgePad * 2
    }

    private var maxLeading: CGFloat { stopWidth(for: leadingActions.count) }
    private var maxTrailing: CGFloat { stopWidth(for: trailingActions.count) }

    private var offset: CGFloat {
        var raw = baseOffset + dragDelta
        // Never overshoot across 0 when closing an already-open side.
        if baseOffset < 0 && raw > 0 { raw = 0 }
        if baseOffset > 0 && raw < 0 { raw = 0 }
        if raw > 0 {
            guard maxLeading > 0 else { return 0 }
            if raw > maxLeading { return maxLeading + (raw - maxLeading) * 0.25 }
            return raw
        } else if raw < 0 {
            guard maxTrailing > 0 else { return 0 }
            if raw < -maxTrailing { return -maxTrailing + (raw + maxTrailing) * 0.25 }
            return raw
        }
        return 0
    }

    private var leadingReveal: CGFloat { max(0, offset) }
    private var trailingReveal: CGFloat { max(0, -offset) }
    private var isSwiped: Bool { leadingReveal > 2 || trailingReveal > 2 }

    private func revealThreshold(edgeIndex: Int) -> CGFloat {
        // Matches DrawerView's original 24 / 76 / 126 progressive pop-in thresholds.
        24 + CGFloat(edgeIndex) * 51
    }

    private func settleDistance(projected: CGFloat, actionCount: Int) -> CGFloat {
        guard actionCount > 0, projected >= 32 else { return 0 }
        for count in 1..<actionCount {
            let currentStop = stopWidth(for: count)
            let nextStop = stopWidth(for: count + 1)
            let midpoint = (currentStop + nextStop) * 0.5
            if projected < midpoint {
                return currentStop
            }
        }
        return stopWidth(for: actionCount)
    }

    var body: some View {
        ZStack {
            if !leadingActions.isEmpty && leadingReveal > 0 {
                HStack(spacing: btnSpacing) {
                    ForEach(Array(leadingActions.enumerated()), id: \.element.id) { idx, item in
                        actionButton(item, visible: leadingReveal > revealThreshold(edgeIndex: idx))
                    }
                }
                .padding(.leading, edgePad)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: leadingReveal)
                }
            }

            if !trailingActions.isEmpty && trailingReveal > 0 {
                HStack(spacing: btnSpacing) {
                    ForEach(Array(trailingActions.enumerated()), id: \.element.id) { idx, item in
                        let edgeIndex = trailingActions.count - 1 - idx
                        actionButton(item, visible: trailingReveal > revealThreshold(edgeIndex: edgeIndex))
                    }
                }
                .padding(.trailing, edgePad)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .mask(alignment: .trailing) {
                    Rectangle().frame(width: trailingReveal)
                }
            }

            shiftedContent
        }
        // Reserve the action buttons' height up front so revealing them never grows the row.
        .frame(minHeight: max(minHeight ?? 0, btnSize))
        .contentShape(Rectangle())
        .clipped()
        .gesture(
            HorizontalPanGesture(
                shouldBegin: { vx in
                    if baseOffset != 0 { return true }
                    if vx < 0 { return !trailingActions.isEmpty }
                    if vx > 0 { return !leadingActions.isEmpty }
                    return false
                },
                isClosed: { baseOffset == 0 },
                excludeLeadingEdgeWidth: excludeLeadingEdgeWidth,
                onBegan: { tx in
                    activeDrag?.wrappedValue = true
                    if abs(tx) >= minimumDistance {
                        passedMinimumDistance = true
                        if swipedId != id { swipedId = id }
                        dragDelta = tx
                    }
                },
                onChanged: { tx in
                    if activeDrag?.wrappedValue == false {
                        activeDrag?.wrappedValue = true
                    }
                    if !passedMinimumDistance {
                        guard abs(tx) >= minimumDistance else { return }
                        passedMinimumDistance = true
                        if swipedId != id { swipedId = id }
                    }
                    dragDelta = tx
                },
                onEnded: { tx, vx, cancelled in
                    activeDrag?.wrappedValue = false
                    let engaged = passedMinimumDistance || abs(tx) >= minimumDistance
                    passedMinimumDistance = false
                    guard engaged, !cancelled else {
                        withAnimation(Motion.rowSwipe(reduceMotion)) {
                            dragDelta = 0
                        }
                        if baseOffset == 0 && swipedId == id {
                            swipedId = nil
                        }
                        return
                    }
                    let flick = abs(vx) > 800 ? vx * 0.04 : 0
                    var rawProjected = baseOffset + tx + flick
                    if baseOffset < 0 && rawProjected > 0 { rawProjected = 0 }
                    if baseOffset > 0 && rawProjected < 0 { rawProjected = 0 }
                    let target: CGFloat
                    if rawProjected > 0 && !leadingActions.isEmpty {
                        target = settleDistance(projected: rawProjected, actionCount: leadingActions.count)
                    } else if rawProjected < 0 && !trailingActions.isEmpty {
                        target = -settleDistance(projected: -rawProjected, actionCount: trailingActions.count)
                    } else {
                        target = 0
                    }
                    withAnimation(Motion.rowSwipeSettle(reduceMotion)) {
                        baseOffset = target
                        dragDelta = 0
                    }
                    if target == 0 && swipedId == id {
                        swipedId = nil
                    } else if target != 0 && swipedId != id {
                        swipedId = id
                    }
                }
            )
        )
        .onChange(of: swipedId) { _, newValue in
            if newValue != id && (baseOffset != 0 || dragDelta != 0) {
                withAnimation(Motion.rowSwipe(reduceMotion)) {
                    baseOffset = 0
                    dragDelta = 0
                }
            }
        }
        .onDisappear {
            if activeDrag?.wrappedValue == true {
                activeDrag?.wrappedValue = false
            }
        }
    }

    @ViewBuilder
    private var shiftedContent: some View {
        switch shiftStyle {
        case .slide:
            content(isSwiped)
                .offset(x: offset)
        case .compress:
            content(isSwiped)
                .padding(.leading, leadingReveal)
                .padding(.trailing, trailingReveal)
        }
    }

    private func close() {
        withAnimation(Motion.rowSwipe(reduceMotion)) {
            baseOffset = 0
            dragDelta = 0
            if swipedId == id { swipedId = nil }
        }
    }

    private func actionButton(_ item: SwipeAction, visible: Bool) -> some View {
        ZStack {
            if visible {
                Button(role: item.role) {
                    close()
                    item.action()
                } label: {
                    Image(systemName: item.systemName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(item.foreground)
                        .frame(width: btnSize, height: btnSize)
                        .background(Circle().fill(item.background))
                        .contentShape(Circle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(item.label)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .frame(width: btnSize, height: btnSize)
        .animation(Motion.popup(reduceMotion), value: visible)
    }
}

/// UIKit pan recognizer that only begins on horizontally dominant drags outside the
/// left-edge drawer zone, so vertical ScrollView scrolling, taps, long-press drag/menus,
/// and phone edge-drawer swipes pass through cleanly.
private struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    var shouldBegin: (CGFloat) -> Bool
    var isClosed: () -> Bool
    var excludeLeadingEdgeWidth: CGFloat
    var onBegan: (CGFloat) -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat, Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(
            shouldBegin: shouldBegin,
            isClosed: isClosed,
            excludeLeadingEdgeWidth: excludeLeadingEdgeWidth
        )
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.shouldBegin = shouldBegin
        context.coordinator.isClosed = isClosed
        context.coordinator.excludeLeadingEdgeWidth = excludeLeadingEdgeWidth
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let tx = recognizer.translation(in: recognizer.view).x
        let vx = recognizer.velocity(in: recognizer.view).x
        switch recognizer.state {
        case .began:
            onBegan(tx)
        case .changed:
            onChanged(tx)
        case .ended:
            onEnded(tx, vx, false)
        case .cancelled, .failed:
            onEnded(tx, vx, true)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var shouldBegin: (CGFloat) -> Bool
        var isClosed: () -> Bool
        var excludeLeadingEdgeWidth: CGFloat

        init(
            shouldBegin: @escaping (CGFloat) -> Bool,
            isClosed: @escaping () -> Bool,
            excludeLeadingEdgeWidth: CGFloat
        ) {
            self.shouldBegin = shouldBegin
            self.isClosed = isClosed
            self.excludeLeadingEdgeWidth = excludeLeadingEdgeWidth
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            let t = pan.translation(in: pan.view)
            let horizontalVelocity = abs(v.x) > abs(v.y) * 1.15
            let horizontalTranslation = (t.x == 0 && t.y == 0) || abs(t.x) > abs(t.y) * 1.15
            guard horizontalVelocity && horizontalTranslation else { return false }
            if v.x > 0 && excludeLeadingEdgeWidth > 0 && isClosed() {
                let startX = pan.location(in: nil).x - pan.translation(in: nil).x
                if startX <= excludeLeadingEdgeWidth {
                    return false
                }
            }
            return shouldBegin(v.x)
        }
    }
}
