// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TurnstileKit",
    // macOS only so the motion maths can be tested with `swift test`; the views are iOS only
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "TurnstileKit", targets: ["TurnstileKit"])],
    targets: [
        .target(name: "TurnstileKit"),
        .testTarget(name: "TurnstileKitTests", dependencies: ["TurnstileKit"]),
    ]
)
