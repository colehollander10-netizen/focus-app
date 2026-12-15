// swift-tools-version:5.10
// Focus — personal macOS focus timer.
// Language mode 5 (tools 5.10) keeps Swift 6 strict-concurrency errors out of the
// AppKit/Carbon glue; UI types are still annotated @MainActor.
import PackageDescription

let package = Package(
    name: "Focus",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Focus", targets: ["Focus"]),
        .library(name: "FocusCore", targets: ["FocusCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .target(name: "FocusCore"),
        .executableTarget(
            name: "Focus",
            dependencies: ["FocusCore", .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS]))]
        ),
        .testTarget(name: "FocusCoreTests", dependencies: ["FocusCore"]),
    ]
)
