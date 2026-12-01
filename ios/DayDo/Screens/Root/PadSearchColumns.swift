import SwiftUI
import DayDoCore

/// iPad search tab (regular width): full-width results with the shared right slide-in
/// detail panel opened through `AppModel.openTask`. Mac searches from a floating panel instead.
struct PadSearchColumns: View {
    @Environment(AppModel.self) private var model
    @Binding var path: NavigationPath

    var body: some View {
        let hasDetail = model.inlineSearchTaskId != nil
        PadModalWorkspace(isObscured: hasDetail, path: $path) {
            SearchScreen(isObscured: hasDetail)
        } overlays: {
            PadDetailPanel(taskId: model.inlineSearchTaskId) { id in
                model.closeInlineDetail(\.searchInspectorTaskId, showing: id)
            }
        }
    }
}
