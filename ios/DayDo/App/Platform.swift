import Foundation
import UIKit

enum Platform {
    static let isMac = ProcessInfo.processInfo.isMacCatalystApp

    @MainActor
    static func ensureMacWindowMinimumSize(_ minimumSize: CGSize, in scene: UIWindowScene) {
#if targetEnvironment(macCatalyst)
        let frame = scene.effectiveGeometry.systemFrame
        guard !frame.isNull, !frame.isEmpty,
              frame.width > 0, frame.height > 0,
              frame.width < minimumSize.width || frame.height < minimumSize.height else {
            return
        }
        let target = CGRect(
            x: frame.origin.x,
            y: frame.origin.y,
            width: max(frame.width, minimumSize.width),
            height: max(frame.height, minimumSize.height)
        )
        scene.requestGeometryUpdate(.Mac(systemFrame: target))
#endif
    }

    @MainActor
    static func hideMacWindowTitle(in scene: UIWindowScene) {
#if targetEnvironment(macCatalyst)
        scene.titlebar?.titleVisibility = .hidden
#endif
    }

    @MainActor
    static func configureMacStickyNoteWindow(
        in scene: UIWindowScene,
        title: String,
        minimumSize: CGSize,
        defaultSize: CGSize,
        applyInitialFrame: Bool
    ) {
#if targetEnvironment(macCatalyst)
        scene.title = title
        scene.titlebar?.titleVisibility = .hidden
        scene.titlebar?.separatorStyle = .none
        if let restrictions = scene.sizeRestrictions, restrictions.minimumSize != minimumSize {
            restrictions.minimumSize = minimumSize
        }
        guard applyInitialFrame else { return }
        let frame = scene.effectiveGeometry.systemFrame
        guard !frame.isNull, !frame.isEmpty else { return }
        // Guard against Mac Catalyst inheriting a full main-window frame for a brand-new sticky note.
        if frame.width > defaultSize.width * 1.8 || frame.height > defaultSize.height * 1.8 {
            let target = CGRect(origin: frame.origin, size: defaultSize)
            scene.requestGeometryUpdate(.Mac(systemFrame: target))
        }
#endif
    }
}
