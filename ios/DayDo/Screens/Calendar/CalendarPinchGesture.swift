import SwiftUI
import UIKit
import DayDoCore

/// UIKit pinch recognizer for iPad regular calendar mode stepping
/// (spread: month -> week -> day; pinch-in: day -> week -> month), emitting at most
/// one step per gesture while staying compatible with single-finger horizontal paging
/// and time-grid vertical scrolling.
struct CalendarPinchGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var canBegin: () -> Bool = { true }
    var onStep: (CalendarProjection.PinchDirection) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled, canBegin: canBegin, onStep: onStep)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.isEnabled = isEnabled
        pinch.delegate = context.coordinator
        return pinch
    }

    func updateUIGestureRecognizer(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.canBegin = canBegin
        context.coordinator.onStep = onStep
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began:
            context.coordinator.hasStepped = false
        case .changed:
            guard !context.coordinator.hasStepped else { return }
            if let direction = CalendarProjection.pinchDirection(forScale: Double(recognizer.scale)) {
                context.coordinator.hasStepped = true
                onStep(direction)
            }
        case .ended, .cancelled, .failed:
            context.coordinator.hasStepped = false
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var canBegin: () -> Bool
        var onStep: (CalendarProjection.PinchDirection) -> Void
        var hasStepped = false

        init(
            isEnabled: Bool,
            canBegin: @escaping () -> Bool,
            onStep: @escaping (CalendarProjection.PinchDirection) -> Void
        ) {
            self.isEnabled = isEnabled
            self.canBegin = canBegin
            self.onStep = onStep
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            isEnabled && canBegin()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// Attaches `CalendarPinchGesture` strictly on iPad regular width (`isRegular && !Platform.isMac`).
/// Mac and compact (iPhone / narrow split) never attach a pinch recognizer.
struct IPadCalendarPinchModifier: ViewModifier {
    var isRegular: Bool
    var isEnabled: Bool
    var canBegin: () -> Bool
    var onStep: (CalendarProjection.PinchDirection) -> Void

    func body(content: Content) -> some View {
        if isRegular && !Platform.isMac {
            content.gesture(
                CalendarPinchGesture(
                    isEnabled: isEnabled,
                    canBegin: canBegin,
                    onStep: onStep
                )
            )
        } else {
            content
        }
    }
}
