import SwiftUI
import UIKit
import DayDoCore

extension View {
    @ViewBuilder
    func matchedGeometryIfPresent<ID: Hashable>(id: ID, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Sets `UIScrollView.scrollsToTop` on the enclosing scroll view so hidden
    /// resident tabs do not compete with the active tab's status-bar scroll-to-top.
    func enclosingScrollsToTop(_ enabled: Bool) -> some View {
        background(
            ScrollsToTopBridge(enabled: enabled)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }

    /// Sets `accessibilityElementsHidden` on the enclosing `UINavigationController.view`
    /// so dimmed background workspaces (including UIKit controls and navigation bars) are
    /// completely isolated from VoiceOver while a sibling slide-in panel is open.
    func enclosingNavigationAccessibilityHidden(_ hidden: Bool) -> some View {
        background(
            NavigationAccessibilityBridge(hidden: hidden)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        )
    }
}

struct NavigationAccessibilityBridge: UIViewRepresentable {
    var hidden: Bool

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.elementsHidden = hidden
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.elementsHidden = hidden
        uiView.apply()
    }

    final class ProbeView: UIView {
        var elementsHidden = false

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            apply()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            var responder: UIResponder? = next
            while let current = responder {
                if let vc = current as? UIViewController {
                    vc.view.accessibilityElementsHidden = elementsHidden
                    if let nav = vc as? UINavigationController ?? vc.navigationController {
                        nav.view.accessibilityElementsHidden = elementsHidden
                        nav.navigationBar.accessibilityElementsHidden = elementsHidden
                        return
                    }
                }
                responder = current.next
            }
        }
    }
}

struct ScrollsToTopBridge: UIViewRepresentable {
    var enabled: Bool

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.scrollsToTopEnabled = enabled
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.scrollsToTopEnabled = enabled
        uiView.apply()
    }

    final class ProbeView: UIView {
        var scrollsToTopEnabled = true

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            apply()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            enclosingScrollView?.scrollsToTop = scrollsToTopEnabled
        }
    }
}
