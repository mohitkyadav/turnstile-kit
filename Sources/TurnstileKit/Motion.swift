import CoreGraphics
import QuartzCore

/// Which way the gate turns. Going deeper swings forward; going back swings the other way.
public enum TurnstileDirection: Sendable { case forward, back }

/// A page swings out, then the next one swings in.
public enum TurnstilePhase: Sendable { case out, `in` }

/// Every number that shapes the turnstile. The defaults are Windows Phone's.
public struct TurnstileTiming: Sendable, Equatable {
    public enum Style: Sendable { case feather, wholePage }

    /// `.feather` swings each element a little after the one above it;
    /// `.wholePage` swings the page as one piece.
    public var style: Style = .feather
    public var outDuration: Double = 0.260
    public var inDuration: Double = 0.380
    /// Time between one element and the next.
    public var stagger: Double = 0.040
    /// Extra wait before the tapped element leaves, so it goes last.
    public var tapExtra: Double = 0.070
    /// Pause between the old page leaving and the new one arriving.
    public var gap: Double = 0.040
    /// Degrees an element is turned when it is out of sight.
    public var angle: Double = 80
    /// Camera distance for a screen `referenceWidth` wide. It grows with the actual width,
    /// so the effect looks the same on every phone.
    public var perspective: Double = 1000
    public var referenceWidth: Double = 360
    /// 1 is normal; 0.2 plays at a fifth of the speed, for looking closely.
    public var speed: Double = 1

    public init() {}

    public static let standard = TurnstileTiming()

    public func duration(_ phase: TurnstilePhase) -> Double {
        (phase == .out ? outDuration : inDuration) / speed
    }

    /// The cubic-bezier control points of a phase: ease-in going out, a long ease-out coming in.
    public func curve(_ phase: TurnstilePhase) -> (x1: Double, y1: Double, x2: Double, y2: Double) {
        phase == .out ? (0.7, 0, 0.84, 0) : (0.1, 0.9, 0.2, 1)
    }

    public func timingFunction(_ phase: TurnstilePhase) -> CAMediaTimingFunction {
        let c = curve(phase)
        return CAMediaTimingFunction(controlPoints: Float(c.x1), Float(c.y1), Float(c.x2), Float(c.y2))
    }

    /// Camera distance for a container this wide.
    public func distance(forWidth width: CGFloat) -> CGFloat {
        CGFloat(perspective) * width / CGFloat(referenceWidth)
    }
}

/// The turnstile as plain maths, shared by the UIKit and SwiftUI versions.
public enum TurnstileMotion {
    /// Start and end angle of a phase, in degrees.
    public static func angles(
        _ phase: TurnstilePhase, _ direction: TurnstileDirection, timing: TurnstileTiming = .standard
    ) -> (from: Double, to: Double) {
        let a = timing.angle
        switch (phase, direction) {
        case (.out, .forward): return (0, -a)
        case (.in, .forward): return (a, 0)
        case (.out, .back): return (0, a)
        case (.in, .back): return (-a, 0)
        }
    }

    /// The order elements swing in: top to bottom, then left to right, with the tapped one moved to the end.
    /// Returns indices into `frames`.
    public static func order(_ frames: [CGRect], tapped: Int? = nil) -> [Int] {
        var sorted = frames.indices.sorted {
            let a = frames[$0], b = frames[$1]
            return a.minY.rounded() == b.minY.rounded() ? a.minX < b.minX : a.minY < b.minY
        }
        if let tapped, let i = sorted.firstIndex(of: tapped) { sorted.append(sorted.remove(at: i)) }
        return sorted
    }

    /// When each element in swing order starts, from the start of the phase.
    public static func delays(count: Int, tappedLast: Bool, timing: TurnstileTiming = .standard) -> [Double] {
        guard timing.style == .feather else { return Array(repeating: 0, count: count) }
        return (0..<count).map { i in
            (Double(i) * timing.stagger + (tappedLast && i == count - 1 && count > 1 ? timing.tapExtra : 0)) / timing.speed
        }
    }

    /// How long a whole phase takes, from its first element starting to its last one landing.
    public static func length(_ phase: TurnstilePhase, delays: [Double], timing: TurnstileTiming = .standard) -> Double {
        (delays.max() ?? 0) + timing.duration(phase)
    }

    /// Angle and opacity at eased progress `p` (0...1), with the CSS keyframes: coming in, the element is
    /// fully opaque by 20% of the way; going out, it stays opaque until 60% of the way.
    public static func look(
        _ phase: TurnstilePhase, _ direction: TurnstileDirection, progress p: Double, timing: TurnstileTiming = .standard
    ) -> (angle: Double, opacity: Double) {
        let (from, to) = angles(phase, direction, timing: timing)
        let angle = from + (to - from) * p
        let opacity = phase == .in ? min(1, p / 0.2) : (p < 0.6 ? 1 : max(0, (1 - p) / 0.4))
        return (angle, opacity)
    }

    /// The cubic-bezier curve of a phase at time fraction `t` (0...1).
    public static func eased(_ phase: TurnstilePhase, _ t: Double, timing: TurnstileTiming = .standard) -> Double {
        let c = timing.curve(phase)
        func bezier(_ a: Double, _ b: Double, _ s: Double) -> Double {
            3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s
        }
        var low = 0.0, high = 1.0
        for _ in 0..<50 {
            let mid = (low + high) / 2
            if bezier(c.x1, c.x2, mid) < t { low = mid } else { high = mid }
        }
        return bezier(c.y1, c.y2, (low + high) / 2)
    }

    /// The 3D transform that turns an element sitting at `frame` in a container of size `container`:
    /// a hinge at the container's left edge and one camera at its centre, in the element's own coordinates
    /// (origin at its top-left corner).
    public static func projection(
        of frame: CGRect, angle degrees: Double, in container: CGSize, timing: TurnstileTiming = .standard
    ) -> CATransform3D {
        guard degrees != 0 else { return CATransform3DIdentity }
        let centre = CGPoint(x: container.width / 2, y: container.height / 2)
        var lens = CATransform3DIdentity
        lens.m34 = -1 / timing.distance(forWidth: container.width)
        let steps = [
            CATransform3DMakeTranslation(frame.minX, frame.minY, 0),
            CATransform3DMakeRotation(degrees * .pi / 180, 0, 1, 0),
            CATransform3DMakeTranslation(-centre.x, -centre.y, 0),
            lens,
            CATransform3DMakeTranslation(centre.x, centre.y, 0),
            CATransform3DMakeTranslation(-frame.minX, -frame.minY, 0),
        ]
        return steps.dropFirst().reduce(steps[0], CATransform3DConcat)
    }
}
