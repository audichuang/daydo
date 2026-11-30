import SwiftUI
import DayDoCore

/// iPad search tab (regular width): full-width results with the shared right slide-in
/// detail panel opened through `AppModel.openTask`. Mac searches from a floating panel instead.
struct PadSearchColumns: View {
    @Environment(AppModel.self) private var model
    @Binding var path: NavigationPath

    var body: some View {
        let hasDetail = model.inlineSearchTaskId != nil
        ZStack {
            NavigationStack(path: $path) {
                SearchScreen(isObscured: hasDetail)
                    .enclosingNavigationAccessibilityHidden(hasDetail)
                    .accessibilityElement(children: hasDetail ? .ignore : .contain)
                    .accessibilityHidden(hasDetail)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(!hasDetail)
            .accessibilityElement(children: hasDetail ? .ignore : .contain)
            .accessibilityHidden(hasDetail)

            PadDetailPanel(taskId: model.inlineSearchTaskId) { id in
                model.closeInlineDetail(\.searchInspectorTaskId, showing: id)
            }
        }
    }
}
