#if canImport(UIKit)
import SwiftUI
import Observation

/// A navigation stack whose pages change with a turnstile. Use it in place of `NavigationStack`:
///
///     TurnstileStack(path: $path) {
///         Inbox()
///     } destination: { (id: Message.ID) in
///         MessageView(id: id)
///     }
///
/// Push with a `TurnstileLink`, with `@Environment(\.turnstile)`, or by changing `path`.
/// Mark the views that swing one by one with `.turnstileItem()`; a page with none swings as one piece.
/// Pages underneath stay alive, so they keep their state and scroll position.
public struct TurnstileStack<Route: Hashable & Sendable, Root: View, Destination: View>: View {
    @Binding private var path: [Route]
    private let timing: TurnstileTiming
    private let backSwipe: Bool
    private let root: Root
    private let destination: (Route) -> Destination
    @State private var engine = TurnstileEngine()

    public init(
        path: Binding<[Route]>, timing: TurnstileTiming = .standard, backSwipe: Bool = true,
        @ViewBuilder root: () -> Root, @ViewBuilder destination: @escaping (Route) -> Destination
    ) {
        _path = path
        self.timing = timing
        self.backSwipe = backSwipe
        self.root = root()
        self.destination = destination
    }

    public var body: some View {
        let context = TurnstileContext(size: engine.size, space: engine.space)
        ZStack {
            ForEach(engine.levels) { level in
                ScreenHost(screen: level.screen, context: context) {
                    if let route = level.route?.base as? Route { destination(route) } else { root }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named(engine.space))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            if engine.size != $0.size { engine.size = $0.size }
            engine.origin = $0.origin
        }
        .background(TurnstileHooks(engine: engine, backSwipe: backSwipe))
        .allowsHitTesting(!engine.isTurning)
        .environment(\.turnstileContext, context)
        .environment(\.turnstile, TurnstileNavigator(engine: engine))
        .onAppear {
            engine.timing = timing
            engine.setPath = { [$path] in $path.wrappedValue = $0.compactMap { $0.base as? Route } }
            engine.begin(with: path.map(AnyHashable.init))
        }
        .onChange(of: timing) { engine.timing = timing }
        .onChange(of: path) { engine.follow(path.map(AnyHashable.init)) }
    }
}

/// Pushes `value` onto the surrounding `TurnstileStack`. It swings as one item and, when tapped, leaves last.
public struct TurnstileLink<Label: View>: View {
    @Environment(\.turnstile) private var turnstile
    private let value: AnyHashable
    private let label: Label

    public init(value: some Hashable, @ViewBuilder label: () -> Label) {
        self.value = AnyHashable(value)
        self.label = label()
    }

    public var body: some View {
        Button { turnstile.push(value) } label: { label }
            .turnstileItem()
    }
}

/// Moves around the surrounding `TurnstileStack`. Requests made while a page is turning are ignored,
/// like taps; changing the stack's `path` yourself always works and waits its turn.
public struct TurnstileNavigator {
    fileprivate weak var engine: TurnstileEngine?

    public init() {}
    fileprivate init(engine: TurnstileEngine) { self.engine = engine }

    @MainActor public var isTurning: Bool { engine?.isTurning ?? false }
    @MainActor public var depth: Int { engine?.target.count ?? 0 }

    @MainActor public func push(_ value: some Hashable) {
        guard let engine, !engine.isTurning else { return }
        engine.setPath(engine.target + [AnyHashable(value)])
    }

    @MainActor public func pop() {
        guard let engine, !engine.isTurning, !engine.target.isEmpty else { return }
        engine.setPath(Array(engine.target.dropLast()))
    }

    @MainActor public func popToRoot() {
        guard let engine, !engine.isTurning, !engine.target.isEmpty else { return }
        engine.setPath([])
    }
}

extension EnvironmentValues {
    @Entry public var turnstile = TurnstileNavigator()
    @Entry var turnstileContext = TurnstileContext()
}

struct TurnstileContext: Equatable {
    var size: CGSize = .zero
    var space: UUID?
}

// MARK: - engine

/// Runs the stack: which pages exist, which one shows, and the two phases of each turn.
@MainActor @Observable
final class TurnstileEngine {
    struct Level: Identifiable {
        let id = UUID()
        let route: AnyHashable?
        let screen: TurnstileScreen
    }

    private(set) var levels = [Level(route: nil, screen: TurnstileScreen(isShown: true))]
    private(set) var isTurning = false
    var size: CGSize = .zero
    @ObservationIgnored let space = UUID()
    @ObservationIgnored var origin: CGPoint = .zero
    @ObservationIgnored var timing = TurnstileTiming.standard
    @ObservationIgnored let touches = TouchLog()
    @ObservationIgnored var setPath: @MainActor ([AnyHashable]) -> Void = { _ in }
    @ObservationIgnored private(set) var target: [AnyHashable] = []
    @ObservationIgnored private var started = false

    private var shown: [AnyHashable] { levels.dropFirst().compactMap(\.route) }

    func begin(with path: [AnyHashable]) {
        guard !started else { return }
        started = true
        target = path
        levels += path.map { Level(route: $0, screen: TurnstileScreen(isShown: false)) }
        for (i, level) in levels.enumerated() { level.screen.isShown = i == levels.count - 1 }
    }

    func follow(_ path: [AnyHashable]) {
        target = path
        guard !isTurning, shown != path else { return }
        isTurning = true
        Task {
            while shown != target { await turn(to: target) }
            isTurning = false
        }
    }

    func swipeBack() {
        if !isTurning, !target.isEmpty { setPath(Array(target.dropLast())) }
    }

    private func turn(to path: [AnyHashable]) async {
        let old = shown
        var common = 0
        while common < min(old.count, path.count), old[common] == path[common] { common += 1 }
        let direction: TurnstileDirection = path.count < old.count && common == path.count ? .back : .forward

        let outgoing = levels[levels.count - 1].screen
        let kept = Array(levels.prefix(common + 1)), dropped = Array(levels.dropFirst(common + 1))
        let added = path.dropFirst(common).map { Level(route: $0, screen: TurnstileScreen(isShown: false)) }
        let incoming = (added.last ?? kept[kept.count - 1]).screen
        incoming.prepareToArrive(direction)
        levels = kept + dropped + added

        // build and lay out the new page first: SwiftUI drives the motion on the main thread, which must stay free
        await wait(1 / 60)
        let touch = touches.recent.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        await wait(outgoing.start(.out, direction, tapped: touch, in: size, timing: timing) + timing.gap / timing.speed)
        outgoing.isShown = false
        levels = kept + added
        await wait(incoming.start(.in, direction, tapped: nil, in: size, timing: timing))
        incoming.settle()
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// One page of the stack and where it is in its turn. A page at rest is "out, at 0", which looks the same
/// as "in, at 1", so every phase can start from where the last one left off.
@MainActor @Observable
final class TurnstileScreen {
    private(set) var phase: TurnstilePhase = .out
    private(set) var progress: Double = 0
    private(set) var direction: TurnstileDirection = .forward
    /// Changes when a phase starts; items animate only then.
    private(set) var token = 0
    var isShown: Bool
    private(set) var hasItems = false
    @ObservationIgnored private(set) var timing = TurnstileTiming.standard
    @ObservationIgnored private(set) var frames: [UUID: CGRect] = [:]
    @ObservationIgnored private(set) var snapshot: [UUID: CGRect] = [:]
    @ObservationIgnored private var delays: [UUID: Double] = [:]

    init(isShown: Bool) { self.isShown = isShown }

    func register(_ id: UUID, frame: CGRect?) {
        frames[id] = frame
        if hasItems == frames.isEmpty { hasItems = !frames.isEmpty }
    }

    func prepareToArrive(_ direction: TurnstileDirection) {
        phase = .in
        progress = 0
        self.direction = direction
        isShown = false
    }

    /// Starts a phase and returns how long it takes.
    func start(_ phase: TurnstilePhase, _ direction: TurnstileDirection, tapped: CGPoint?, in size: CGSize, timing: TurnstileTiming) -> Double {
        var timing = timing
        if UIAccessibility.isReduceMotionEnabled { timing.angle = 0; timing.style = .wholePage }
        let visible = frames.filter { $0.value.intersects(CGRect(origin: .zero, size: size).insetBy(dx: 0, dy: 1)) }
        let ids = Array(visible.keys), rects = ids.map { visible[$0]! }
        let hit = tapped.flatMap { point in
            rects.indices.filter { rects[$0].contains(point) }.min { rects[$0].width * rects[$0].height < rects[$1].width * rects[$1].height }
        }
        let order = TurnstileMotion.order(rects, tapped: hit)
        let times = TurnstileMotion.delays(count: order.count, tappedLast: hit != nil, timing: timing)
        delays = Dictionary(uniqueKeysWithValues: zip(order.map { ids[$0] }, times))
        snapshot = frames
        self.timing = timing
        self.direction = direction
        self.phase = phase
        progress = 1
        token += 1
        isShown = true
        return TurnstileMotion.length(phase, delays: times, timing: timing)
    }

    /// Back to rest once the page has landed; it looks exactly the same.
    func settle() {
        phase = .out
        progress = 0
    }

    /// The animation for one item, or for the whole page when `id` is nil.
    func animation(for id: UUID?) -> Animation {
        let c = timing.curve(phase)
        return .timingCurve(c.x1, c.y1, c.x2, c.y2, duration: timing.duration(phase)).delay(id.flatMap { delays[$0] } ?? 0)
    }
}

// MARK: - views

struct ScreenHost<Content: View>: View {
    let screen: TurnstileScreen
    let context: TurnstileContext
    @ViewBuilder let content: Content

    var body: some View {
        // with no items marked, the whole page swings
        let whole = !screen.hasItems
        content
            .environment(screen)
            .modifier(TurnstileEffect(
                progress: whole ? screen.progress : 0, phase: whole ? screen.phase : .out, direction: screen.direction,
                frame: CGRect(origin: .zero, size: context.size), container: context.size, timing: screen.timing))
            .animation(whole ? screen.animation(for: nil) : nil, value: screen.token)
            .opacity(screen.isShown ? 1 : 0)
            .allowsHitTesting(screen.isShown)
            .accessibilityHidden(!screen.isShown)
    }
}

struct TurnstileItemModifier: ViewModifier {
    @Environment(TurnstileScreen.self) private var screen: TurnstileScreen?
    @Environment(\.turnstileContext) private var context
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let screen, let space = context.space {
            content
                .modifier(TurnstileEffect(
                    progress: screen.progress, phase: screen.phase, direction: screen.direction,
                    frame: screen.snapshot[id] ?? .zero, container: context.size, timing: screen.timing))
                .animation(screen.animation(for: id), value: screen.token)
                // read outside the effect, so the turning never feeds back into the layout frame
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { screen.register(id, frame: $0) }
                .onDisappear { screen.register(id, frame: nil) }
        } else {
            content
        }
    }
}

extension View {
    /// Makes this view swing as its own element when its `TurnstileStack` page turns.
    /// Don't nest items: mark rows, tiles and headers, not their containers.
    public func turnstileItem() -> some View { modifier(TurnstileItemModifier()) }
}

/// Angle and opacity at eased progress; SwiftUI interpolates `progress` along the phase's curve.
struct TurnstileEffect: ViewModifier, Animatable {
    var progress: Double
    let phase: TurnstilePhase
    let direction: TurnstileDirection
    let frame: CGRect
    let container: CGSize
    let timing: TurnstileTiming

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let look = TurnstileMotion.look(phase, direction, progress: progress, timing: timing)
        content
            .projectionEffect(ProjectionTransform(
                TurnstileMotion.projection(of: frame, angle: look.angle, in: container, timing: timing)))
            .opacity(look.opacity)
    }
}

// MARK: - touches and the back swipe

/// Puts the touch log and the back swipe on the window, and takes them off when the stack leaves it.
struct TurnstileHooks: UIViewRepresentable {
    let engine: TurnstileEngine
    let backSwipe: Bool

    func makeUIView(context: Context) -> HookView { HookView(engine: engine) }
    func updateUIView(_ view: HookView, context: Context) { view.backSwipe = backSwipe }

    final class HookView: UIView {
        private let engine: TurnstileEngine
        private let edge = UIScreenEdgePanGestureRecognizer()
        private lazy var gate = Gate(hook: self)
        var backSwipe = true

        init(engine: TurnstileEngine) {
            self.engine = engine
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            edge.edges = .left
            edge.delegate = gate
            edge.addTarget(self, action: #selector(swiped))
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            engine.touches.view?.removeGestureRecognizer(engine.touches)
            edge.view?.removeGestureRecognizer(edge)
            window?.addGestureRecognizer(engine.touches)
            window?.addGestureRecognizer(edge)
        }

        /// Only when the swipe lands on this stack's screen, not on a sheet above it.
        fileprivate func accepts(_ gesture: UIGestureRecognizer) -> Bool {
            guard backSwipe, let window, let hit = window.hitTest(gesture.location(in: window), with: nil) else { return false }
            return Self.controller(of: hit) === Self.controller(of: self)
        }

        private final class Gate: NSObject, UIGestureRecognizerDelegate {
            weak var hook: HookView?
            init(hook: HookView) { self.hook = hook }
            func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool { hook?.accepts(gesture) ?? false }
        }

        @objc private func swiped(_ gesture: UIScreenEdgePanGestureRecognizer) {
            if gesture.state == .began { engine.swipeBack() }
        }

        private static func controller(of view: UIView) -> UIViewController? {
            var responder: UIResponder? = view
            while let next = responder {
                if let controller = next as? UIViewController { return controller }
                responder = next.next
            }
            return nil
        }
    }
}
#endif
