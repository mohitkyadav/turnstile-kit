#if canImport(UIKit)
import UIKit

/// A view controller that says which of its views swing one by one.
/// Without it, a page's visible table or collection cells swing, or else the whole page as one piece.
@MainActor
public protocol TurnstileFeathering: AnyObject {
    var turnstileItems: [UIView] { get }
}

/// A navigation controller whose pushes and pops are turnstiles. The element you tapped leaves last,
/// taps are ignored while a page is turning, and a swipe from the left edge goes back.
///
/// It is its own delegate: don't replace `delegate`.
open class TurnstileNavigationController: UINavigationController, UINavigationControllerDelegate {
    public var timing = TurnstileTiming.standard
    public var backSwipeEnabled = true
    public private(set) var isTurning = false

    private let touches = TouchLog()
    private let edgeSwipe = UIScreenEdgePanGestureRecognizer()
    private var source: UIView?

    open override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        view.addGestureRecognizer(touches)
        // the system swipe would run UIKit's slide; this one runs the turnstile
        interactivePopGestureRecognizer?.isEnabled = false
        edgeSwipe.edges = .left
        edgeSwipe.addTarget(self, action: #selector(swipedBack))
        view.addGestureRecognizer(edgeSwipe)
    }

    /// Pushes with `source` as the tapped element, for pushes that don't come straight from a touch.
    public func pushViewController(_ controller: UIViewController, from source: UIView) {
        self.source = source
        pushViewController(controller, animated: true)
    }

    open override func pushViewController(_ controller: UIViewController, animated: Bool) {
        guard !isTurning else { return }
        super.pushViewController(controller, animated: animated)
        watchTransition()
    }

    @discardableResult
    open override func popViewController(animated: Bool) -> UIViewController? {
        guard !isTurning else { return nil }
        defer { watchTransition() }
        return super.popViewController(animated: animated)
    }

    @discardableResult
    open override func popToRootViewController(animated: Bool) -> [UIViewController]? {
        guard !isTurning else { return nil }
        defer { watchTransition() }
        return super.popToRootViewController(animated: animated)
    }

    @discardableResult
    open override func popToViewController(_ controller: UIViewController, animated: Bool) -> [UIViewController]? {
        guard !isTurning else { return nil }
        defer { watchTransition() }
        return super.popToViewController(controller, animated: animated)
    }

    private func watchTransition() {
        source = nil
        guard let coordinator = transitionCoordinator else { return }
        isTurning = true
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.isTurning = false }
    }

    @objc private func swipedBack(_ swipe: UIScreenEdgePanGestureRecognizer) {
        if swipe.state == .began, backSwipeEnabled, viewControllers.count > 1 { popViewController(animated: true) }
    }

    public func navigationController(
        _ navigationController: UINavigationController, animationControllerFor operation: UINavigationController.Operation,
        from: UIViewController, to: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        guard operation != .none else { return nil }
        return TurnstileTransition(
            direction: operation == .push ? .forward : .back, timing: timing, source: source, touch: touches.recent)
    }

    /// The views of a page that swing.
    static func items(of controller: UIViewController, view: UIView, timing: TurnstileTiming) -> [UIView] {
        guard timing.style == .feather else { return [view] }
        if let feathering = controller as? TurnstileFeathering {
            let items = feathering.turnstileItems
            return items.isEmpty ? [view] : items
        }
        var queue = [view]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let table = next as? UITableView {
                let headers = (table.indexPathsForVisibleRows ?? []).map(\.section).reduce(into: [Int]()) {
                    if !$0.contains($1) { $0.append($1) }
                }.compactMap(table.headerView(forSection:))
                let items = [table.tableHeaderView].compactMap { $0 } + headers + table.visibleCells
                if !items.isEmpty { return items }
            }
            if let collection = next as? UICollectionView {
                let items = collection.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
                    + collection.visibleCells
                if !items.isEmpty { return items }
            }
            queue += next.subviews
        }
        return [view]
    }
}

@MainActor
final class TurnstileTransition: NSObject, UIViewControllerAnimatedTransitioning {
    private let direction: TurnstileDirection
    private let timing: TurnstileTiming
    private let source: UIView?
    private let touch: CGPoint?

    init(direction: TurnstileDirection, timing: TurnstileTiming, source: UIView?, touch: CGPoint?) {
        self.direction = direction
        self.timing = timing
        self.source = source
        self.touch = touch
    }

    func transitionDuration(using context: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        (timing.outDuration + timing.gap + timing.inDuration + 0.2) / timing.speed
    }

    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        guard let fromController = context.viewController(forKey: .from),
              let toController = context.viewController(forKey: .to) else { return context.completeTransition(false) }
        let container = context.containerView
        let fromView = context.view(forKey: .from) ?? fromController.view!
        let toView = context.view(forKey: .to) ?? toController.view!
        toView.frame = context.finalFrame(for: toController)
        container.insertSubview(toView, belowSubview: fromView)
        toView.layoutIfNeeded()
        // laid out, but kept out of sight until the old page has gone
        toView.isHidden = true

        let leaving = TurnstileNavigationController.items(of: fromController, view: fromView, timing: timing)
        let arriving = TurnstileNavigationController.items(of: toController, view: toView, timing: timing)
        let tapped = source ?? touch.flatMap { point in
            leaving.filter { $0.convert($0.bounds, to: nil).contains(point) }
                .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        }

        let exit = TurnstileAnimator.swing(leaving, in: container, .out, direction, tapped: tapped, timing: timing) { swing in
            fromView.isHidden = true
            swing.reset()
            toView.isHidden = false
        }
        // the exit is on its way to the render server; the entrance is scheduled straight after it
        CATransaction.flush()
        TurnstileAnimator.swing(arriving, in: container, .in, direction, at: exit.end + timing.gap / timing.speed, timing: timing) { _ in
            fromView.isHidden = false
            toView.isHidden = false
            context.completeTransition(!context.transitionWasCancelled)
        }
    }
}
#endif
