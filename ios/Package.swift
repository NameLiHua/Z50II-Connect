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
        .library(name: "AppCore", targets: ["AppCore"]),
    ],
    targets: [
        .target(name: "PTPCore", path: "Sources/PTPCore"),
        .target(
            name: "AppCore",
            dependencies: ["PTPCore"],
            path: "Sources/AppCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(name: "PTPCoreTests", dependencies: ["PTPCore"], path: "Tests/PTPCoreTests"),
        .testTarget(name: "AppCoreTests", dependencies: ["AppCore", "PTPCore"], path: "Tests/AppCoreTests"),
    ]
)