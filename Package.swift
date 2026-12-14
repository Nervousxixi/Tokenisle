// swift-tools-version: 5.10
import PackageDescription
import Foundation

// Source directories still carry the pre-rename names (Sources/FocusIsland*, Tests/FocusIsland*);
// the targets and modules are Tokenisle*. The `path:` values are the only place that knows.
let package = Package(
    name: "Tokenisle",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "TokenisleCore",
            targets: ["TokenisleCore"]
        ),
        .executable(
            name: "Tokenisle",
            targets: ["Tokenisle"]
        )
    ],
    targets: [
        .target(
            name: "TokenisleCore",
            path: "Sources/FocusIslandCore"
        ),
        .executableTarget(
            name: "Tokenisle",
            dependencies: ["TokenisleCore"],
            path: "Sources/FocusIsland"
        ),
        .target(
            name: "TokenisleTestSuite",
            dependencies: ["TokenisleCore"],
            path: "Tests/FocusIslandTestSuite"
        ),
        .executableTarget(
            name: "TokenisleTestRunner",
            dependencies: ["TokenisleTestSuite"],
            path: "Tests/FocusIslandTestRunner"
        ),
        .testTarget(
            name: "TokenisleXCTests",
            dependencies: ["TokenisleTestSuite"],
            path: "Tests/FocusIslandXCTests"
        )
    ]
)
