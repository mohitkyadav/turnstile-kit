#if canImport(UIKit)
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Remembers where the last finger came down, so the element that was tapped can leave last.
/// It never recognises anything, so it cannot get in the way of buttons, lists or scrolling.
@MainActor
final class TouchLog: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var point: CGPoint?
    private var time: CFTimeInterval = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    /// Where the last touch began, in window coordinates, if it was within the last second.
    var recent: CGPoint? { CACurrentMediaTime() - time < 1 ? point : nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, let window = view?.window {
            point = touch.location(in: window)
            time = CACurrentMediaTime()
        }
        state = .failed
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
#endif
