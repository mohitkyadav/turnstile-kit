import XCTest
import TurnstileKit

final class MotionTests: XCTestCase {
    /// What a browser computes for the same element: rotateY about x = 0, then perspective(1000px) around the centre.
    private func css(_ x: Double, _ y: Double, degrees: Double, width: Double = 360, height: Double = 600) -> CGPoint {
        let a = degrees * .pi / 180, d = 1000 * width / 360, z = -x * sin(a), k = 1 / (1 - z / d)
        return CGPoint(x: width / 2 + (x * cos(a) - width / 2) * k, y: height / 2 + (y - height / 2) * k)
    }

    func testProjectionMatchesCSSPerspective() {
        let frame = CGRect(x: 184, y: 40, width: 164, height: 164)
        for degrees in [-80.0, -45, -10, 10, 45, 80] {
            let m = TurnstileMotion.projection(of: frame, angle: degrees, in: CGSize(width: 360, height: 600))
            for (lx, ly) in [(0.0, 0.0), (164.0, 0.0), (164.0, 164.0), (40.0, 90.0)] {
                let x = lx * m.m11 + ly * m.m21 + m.m41, y = lx * m.m12 + ly * m.m22 + m.m42
                let w = lx * m.m14 + ly * m.m24 + m.m44
                let expected = css(lx + 184, ly + 40, degrees: degrees)
                XCTAssertEqual(x / w + 184, expected.x, accuracy: 0.001)
                XCTAssertEqual(y / w + 40, expected.y, accuracy: 0.001)
            }
        }
    }

    func testOrderIsTopToBottomWithTheTappedOneLast() {
        let frames = [
            CGRect(x: 184, y: 10, width: 164, height: 164), CGRect(x: 12, y: 10, width: 164, height: 164),
            CGRect(x: 12, y: 182, width: 336, height: 164), CGRect(x: 12, y: 354, width: 78, height: 78),
        ]
        XCTAssertEqual(TurnstileMotion.order(frames), [1, 0, 2, 3])
        XCTAssertEqual(TurnstileMotion.order(frames, tapped: 1), [0, 2, 3, 1])
    }

    func testDelaysFeatherAndTheTappedOneWaits() {
        XCTAssertEqual(TurnstileMotion.delays(count: 3, tappedLast: false), [0, 0.04, 0.08])
        let tapped = TurnstileMotion.delays(count: 3, tappedLast: true)
        XCTAssertEqual(tapped[2], 0.15, accuracy: 1e-12)
        var page = TurnstileTiming(); page.style = .wholePage
        XCTAssertEqual(TurnstileMotion.delays(count: 3, tappedLast: true, timing: page), [0, 0, 0])
        var slow = TurnstileTiming(); slow.speed = 0.5
        XCTAssertEqual(TurnstileMotion.delays(count: 2, tappedLast: false, timing: slow)[1], 0.08, accuracy: 1e-12)
        XCTAssertEqual(TurnstileMotion.length(.out, delays: tapped), 0.41, accuracy: 1e-12)
    }

    func testKeyframes() {
        XCTAssertEqual(TurnstileMotion.look(.in, .forward, progress: 0).angle, 80)
        XCTAssertEqual(TurnstileMotion.look(.in, .forward, progress: 0).opacity, 0)
        XCTAssertEqual(TurnstileMotion.look(.in, .forward, progress: 0.1).opacity, 0.5, accuracy: 1e-12)
        XCTAssertEqual(TurnstileMotion.look(.in, .back, progress: 1).angle, 0)
        XCTAssertEqual(TurnstileMotion.look(.out, .forward, progress: 0.5).opacity, 1)
        XCTAssertEqual(TurnstileMotion.look(.out, .forward, progress: 0.8).opacity, 0.5, accuracy: 1e-12)
        XCTAssertEqual(TurnstileMotion.look(.out, .back, progress: 1).angle, 80)
        // ease-out arrives fast, ease-in leaves slowly
        XCTAssertGreaterThan(TurnstileMotion.eased(.in, 0.1), 0.5)
        XCTAssertLessThan(TurnstileMotion.eased(.out, 0.5), 0.15)
        XCTAssertEqual(TurnstileMotion.eased(.out, 1), 1, accuracy: 1e-9)
    }
}
