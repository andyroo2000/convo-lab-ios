import SwiftUI
import UIKit

/// Hiding the navigation bar also suppresses UIKit's edge swipe. Keep the
/// system interaction only while this lesson owns the top of the stack.
struct PracticeBackGesture: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    static func dismantleUIViewController(_ controller: Controller, coordinator: Void) {
        controller.restore()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private weak var gesture: UIGestureRecognizer?
        private weak var originalDelegate: UIGestureRecognizerDelegate?
        private var wasEnabled = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let edge = navigationController?.interactivePopGestureRecognizer,
                  edge.delegate !== self else { return }
            restore()
            gesture = edge
            wasEnabled = edge.isEnabled
            originalDelegate = edge.delegate
            edge.delegate = self
            edge.isEnabled = true
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let stack = navigationController, stack.viewControllers.count > 1,
                  let top = stack.topViewController?.viewIfLoaded else { return false }
            return stack.transitionCoordinator == nil && stack.presentedViewController == nil && view.isDescendant(of: top)
        }

        func restore() {
            if let gesture, gesture.delegate === self {
                gesture.delegate = originalDelegate
                gesture.isEnabled = wasEnabled
            }
            gesture = nil
            originalDelegate = nil
        }
    }
}
