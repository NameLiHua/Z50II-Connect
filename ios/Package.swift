// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PTPCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(name: "PTPCore", targets: ["PTPCore"]),
    ],
    targets: [
        .target(name: "PTPCore", path: "Sources/PTPCore"),
        .testTarget(name: "PTPCoreTests", dependencies: ["PTPCore"], path: "Tests/PTPCoreTests"),
    ]
)