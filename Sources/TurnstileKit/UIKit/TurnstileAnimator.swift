#if canImport(UIKit)
import UIKit

/// The turnstile for any UIKit views. Each element swings on a hinge at the container's left edge,
/// and all of them share one camera at the container's centre, wherever they sit in the hierarchy.
///
/// Everything is handed to Core Animation up front with absolute start times, so the render server
/// plays it on its own and nothing on the main thread can drop a frame.
@MainActor
public enum TurnstileAnimator {
    /// One scheduled phase. Coming in, the elements are tidied up when they land.
    /// Going out, they stay hidden until you call `reset()`: do that once their page is hidden or gone.
    @MainActor
    public final class Swing {
        public let items: [UIView]
        /// Media time at which the last element lands.
        public let end: CFTimeInterval
        private var saved: [(UIView, CGPoint, Bool, CGFloat, Bool)] = []
        private var parents: [(CALayer, CATransform3D)] = []

        init(items: [UIView], end: CFTimeInterval) {
            self.items = items
            self.end = end
        }

        /// Removes the animations and puts every element and its parent back exactly as they were.
        public func reset() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (item, anchor, rasterized, scale, antialiased) in saved {
                let layer = item.layer
                layer.removeAnimation(forKey: "turnstile.spin")
                layer.removeAnimation(forKey: "turnstile.fade")
                let frame = item.frame
                layer.anchorPoint = anchor
                layer.position = CGPoint(x: frame.minX + anchor.x * frame.width, y: frame.minY + anchor.y * frame.height)
                layer.shouldRasterize = rasterized
                layer.rasterizationScale = scale
                layer.allowsEdgeAntialiasing = antialiased
            }
            for (layer, transform) in parents { layer.sublayerTransform = transform }
            CATransaction.commit()
            saved = []
            parents = []
        }

        fileprivate func remember(_ item: UIView) {
            let layer = item.layer
            saved.append((item, layer.anchorPoint, layer.shouldRasterize, layer.rasterizationScale, layer.allowsEdgeAntialiasing))
        }

        fileprivate func remember(parent layer: CALayer) {
            if !parents.contains(where: { $0.0 === layer }) { parents.append((layer, layer.sublayerTransform)) }
        }
    }

    /// Schedules one phase. Only the elements that are on screen swing; they go top to bottom,
    /// with `tapped` last. With Reduce Motion on they fade without turning.
    @discardableResult
    public static func swing(
        _ items: [UIView], in container: UIView, _ phase: TurnstilePhase, _ direction: TurnstileDirection,
        tapped: UIView? = nil, at start: CFTimeInterval = CACurrentMediaTime(),
        timing: TurnstileTiming = .standard, completion: @escaping @MainActor (Swing) -> Void = { _ in }
    ) -> Swing {
        let bounds = container.bounds.insetBy(dx: 0, dy: 1)
        let shown = items.filter { !$0.isHidden && $0.convert($0.bounds, to: container).intersects(bounds) }
        let frames = shown.map { $0.convert($0.bounds, to: container) }
        let order = TurnstileMotion.order(frames, tapped: tapped.flatMap { shown.firstIndex(of: $0) }).map { shown[$0] }
        let still = UIAccessibility.isReduceMotionEnabled
        let delays = still
            ? Array(repeating: 0, count: order.count)
            : TurnstileMotion.delays(count: order.count, tappedLast: tapped.map(order.contains) ?? false, timing: timing)
        let (from, to) = still ? (0, 0) : TurnstileMotion.angles(phase, direction, timing: timing)
        let swing = Swing(items: order, end: start + TurnstileMotion.length(phase, delays: delays, timing: timing))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                if phase == .in { swing.reset() }
                completion(swing)
            }
        }
        for (item, delay) in zip(order, delays) {
            hinge(item, on: container, swing: swing, timing: timing)
            let begin = item.layer.convertTime(start, from: nil) + delay

            let spin = CABasicAnimation(keyPath: "transform.rotation.y")
            spin.fromValue = from * .pi / 180
            spin.toValue = to * .pi / 180
            // offsets count in eased progress, exactly like CSS keyframes under one easing
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = phase == .in ? [0, 1, 1] : [1, 1, 0]
            fade.keyTimes = phase == .in ? [0, 0.2, 1] : [0, 0.6, 1]

            for (key, animation) in [("turnstile.spin", spin), ("turnstile.fade", fade)] as [(String, CAPropertyAnimation)] {
                animation.beginTime = begin
                animation.duration = timing.duration(phase)
                animation.timingFunction = timing.timingFunction(phase)
                animation.fillMode = .both
                animation.isRemovedOnCompletion = false
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
                item.layer.add(animation, forKey: key)
            }
        }
        CATransaction.commit()
        return swing
    }

    /// Puts the element's pivot on the container's left edge without moving it, gives its parent the
    /// shared camera, and flattens it to one bitmap so the GPU only turns a single textured quad.
    private static func hinge(_ item: UIView, on container: UIView, swing: Swing, timing: TurnstileTiming) {
        guard let parent = item.superview else { return }
        swing.remember(item)
        swing.remember(parent: parent.layer)

        let frame = item.frame, layer = item.layer
        let hingeX = container.convert(CGPoint(x: container.bounds.minX, y: 0), to: parent).x
        layer.anchorPoint = CGPoint(x: (hingeX - frame.minX) / frame.width, y: 0.5)
        layer.position = CGPoint(x: hingeX, y: frame.midY)
        layer.allowsEdgeAntialiasing = true
        layer.rasterizationScale = item.traitCollection.displayScale
        layer.shouldRasterize = true

        // sublayerTransform works around the parent's anchor point, so shift to the camera and back
        let camera = container.convert(CGPoint(x: container.bounds.midX, y: container.bounds.midY), to: parent)
        let pivot = CGPoint(
            x: parent.bounds.minX + parent.layer.anchorPoint.x * parent.bounds.width,
            y: parent.bounds.minY + parent.layer.anchorPoint.y * parent.bounds.height)
        let dx = camera.x - pivot.x, dy = camera.y - pivot.y
        var lens = CATransform3DIdentity
        lens.m34 = -1 / timing.distance(forWidth: container.bounds.width)
        parent.layer.sublayerTransform = CATransform3DConcat(
            CATransform3DConcat(CATransform3DMakeTranslation(-dx, -dy, 0), lens),
            CATransform3DMakeTranslation(dx, dy, 0))
    }
}
#endif
