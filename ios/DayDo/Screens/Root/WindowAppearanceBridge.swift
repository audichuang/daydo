import SwiftUI
import UIKit
import DayDoCore

struct WindowAppearanceBridge: UIViewRepresentable {
    var appStyle: UIUserInterfaceStyle
    var holdSplashDark: Bool

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.appStyle = appStyle
        view.holdSplashDark = holdSplashDark
        return view
    }

    func updateUIView(_ uiView: BridgeView, context: Context) {
        uiView.appStyle = appStyle
        uiView.holdSplashDark = holdSplashDark
        uiView.syncScene()
    }

    static func dismantleUIView(_ uiView: BridgeView, coordinator: ()) {
        uiView.detachScene()
    }

    final class BridgeView: UIView {
        var appStyle: UIUserInterfaceStyle = .dark
        var holdSplashDark = true
        private weak var registeredScene: UIWindowScene?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            syncScene()
        }

        func syncScene() {
            if let scene = window?.windowScene {
                if registeredScene !== scene {
                    detachScene()
                    guard MacWindowCoordinator.shared.registerMainScene(scene) else {
                        return
                    }
                    registeredScene = scene
                }
                if Platform.isMac, !MacWindowCoordinator.shared.isStickyNoteScene(scene) {
                    Platform.hideMacWindowTitle(in: scene)
                }
            }
            if holdSplashDark {
                AppearanceApplier.beginSplashDark(appStyle: appStyle)
            } else {
                AppearanceApplier.endSplashDark(appStyle: appStyle)
            }
        }

        func detachScene() {
            if let scene = registeredScene {
                MacWindowCoordinator.shared.unregisterMainScene(scene)
                registeredScene = nil
            }
        }
    }
}
