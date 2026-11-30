import SwiftUI
import DayDoCore

/// iPad search tab (regular width): results on the left, the tapped result in a right-side
/// detail pane opened through `AppModel.openTask`. Mac searches from a floating panel instead.
struct PadSearchColumns: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var path: NavigationPath

    private static let preferredDetailWidth: CGFloat = 380

    var body: some View {
        GeometryReader { geo in
            let layout = PadInlineDetailLayout.resolve(
                availableWidth: geo.size.width,
                preferredDetailWidth: min(Self.preferredDetailWidth, max(PadInlineDetailLayout.minDetailWidth, geo.size.width * 0.42)),
                hasSelection: model.inlineSearchTaskId != nil
            )
            ZStack(alignment: .trailing) {
                NavigationStack(path: $path) {
                    SearchScreen()
                }
                .padding(.trailing, layout.reservedTrailingWidth)
                .allowsHitTesting(layout.presentation != .fullWidth)
                .accessibilityHidden(layout.presentation == .fullWidth)

                if let id = model.inlineSearchTaskId {
                    InlineDetailPane(taskId: id, presentation: layout.presentation, width: layout.detailWidth) {
                        withAnimation(Motion.layout(reduceMotion)) {
                            model.closeInlineDetail(\.searchInspectorTaskId, showing: id)
                        }
                    }
                }
            }
        }
    }
}
